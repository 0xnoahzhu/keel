import Foundation

/// The date of a candle beside the pointer and in the line above the chart (`PLAN.md` `A102`, point 1): with its year as soon as that is not
/// the year of now, and for a candle of a month or longer the month, the quarter or the year itself.
public enum CandleDateWords {
    /// `nil` where the short form with the weekday (`"Fri, Dec 4"`) says enough. Without a `localeIdentifier` the words are English.
    public static func text(for day: TradeDate, interval: BarInterval, yearOfNow: Int, localeIdentifier: String? = nil) -> String? {
        let isEnglish = localeIdentifier.map { $0.hasPrefix("en") } ?? true
        let noon = day.easternDate(hour: 12, minute: 0)
        var style = Date.FormatStyle(locale: Locale(identifier: localeIdentifier ?? "en_US"))
        style.timeZone = TradeDate.easternTimeZone
        switch interval {
        case .year1:
            return String(day.year)
        case .quarter1:
            return isEnglish ? "Q\((day.month - 1) / 3 + 1) \(day.year)" : noon.formatted(style.year().quarter(.abbreviated))
        case .month1:
            return isEnglish ? "\(monthName(day)) \(day.year)" : noon.formatted(style.year().month(.abbreviated))
        default:
            guard day.year != yearOfNow else { return nil }
            return isEnglish ? "\(day.label), \(day.year)" : noon.formatted(style.year().month(.abbreviated).day().weekday(.abbreviated))
        }
    }

    /// `"Dec 4, 2025"`, for one date on the time axis.
    static func dateAndYear(_ day: TradeDate) -> String { "\(day.shortLabel), \(day.year)" }

    static func monthName(_ day: TradeDate) -> String { day.shortLabel.split(separator: " ").first.map(String.init) ?? "" }
}
