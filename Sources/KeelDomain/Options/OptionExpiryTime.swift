import Foundation

/// How long an option still lives: the one place that counts the days and the time to an expiry (`A75`).
///
/// Both come from the moment, never from the trade date: from 8 PM on, and from Friday evening to Monday, the trade date is a day
/// that has not begun, and an option would look as many days shorter.
public enum OptionExpiryTime: Sendable {
    static let secondsPerYear = 365.0 * 86_400

    /// The days from the date in New York at `now` to `expiry`; `0` on the day itself and after it.
    public static func daysLeft(until expiry: TradeDate, at now: Date) -> Int { max(0, days(until: expiry, at: now)) }

    /// The same, below zero for an expiry that has passed.
    public static func days(until expiry: TradeDate, at now: Date) -> Int {
        expiry.calendarDays(from: TradeDate(easternCalendarDateOf: now))
    }

    /// The regular close of the day of expiry, 1:00 PM on a half day. An expiry on a day without trading ends with the day before it.
    public static func close(of expiry: TradeDate, schedule: SessionSchedule = .usEquities) -> Date {
        if let minute = schedule.regularCloseMinute(on: expiry) { return expiry.easternDate(minuteOfDay: minute) }
        let last = schedule.previousTradingDay(before: expiry)
        return last.easternDate(minuteOfDay: schedule.regularCloseMinute(on: last) ?? 960)
    }

    /// The seconds from `now` to the close of the day of expiry; `0` once it has passed.
    public static func secondsLeft(until expiry: TradeDate, at now: Date, schedule: SessionSchedule = .usEquities) -> TimeInterval {
        max(0, close(of: expiry, schedule: schedule).timeIntervalSince(now))
    }

    /// The same as a part of a year of 365 days, as a price by Black-Scholes takes it.
    public static func yearsLeft(until expiry: TradeDate, at now: Date, schedule: SessionSchedule = .usEquities) -> Double {
        secondsLeft(until: expiry, at: now, schedule: schedule) / secondsPerYear
    }

    /// How far the price is expected to move by the expiry (one standard deviation), in dollars and in percent of the price.
    public static func expectedMove(spot: Double, volatility: Double, years: Double) -> (dollars: Double, percent: Double) {
        guard spot > 0, volatility > 0, years > 0, spot.isFinite, volatility.isFinite, years.isFinite else { return (0, 0) }
        let share = volatility * years.squareRoot()
        return ((spot * share * 100).rounded() / 100, (share * 10_000).rounded() / 100)
    }
}
