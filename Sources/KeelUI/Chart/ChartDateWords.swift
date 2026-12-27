import Foundation
import KeelDomain
import Synchronization

/// Writes the dates that the chart geometry labels in English (`"Dec 4"`, `"Dec 2026"`, `"Dec 4 · 3:25 AM"`) in the
/// user's language. Times stay as they are: every clock in Keel shows `3:25 AM`.
public struct ChartDateWords: Sendable, Hashable {
    /// `nil` keeps the labels of the geometry.
    public let localeIdentifier: String?

    private static let cache = Mutex<[String: String]>([:])
    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    public init(localeIdentifier: String?) {
        self.localeIdentifier = localeIdentifier
    }

    public func shown(_ label: String) -> String {
        guard let localeIdentifier, let first = label.first, first.isUppercase else { return label }
        let key = "\(localeIdentifier)|\(label)"
        if let known = Self.cache.withLock({ $0[key] }) { return known }
        let text = written(label, locale: Locale(identifier: localeIdentifier))
        keep(text, for: key)
        return text
    }

    /// A day with its weekday, `Fri, Dec 4`, as the values line above the chart writes it.
    public func withWeekday(_ day: TradeDate) -> String {
        guard let localeIdentifier else { return day.label }
        let key = "\(localeIdentifier)|\(day.label)"
        if let known = Self.cache.withLock({ $0[key] }) { return known }
        var style = Date.FormatStyle(locale: Locale(identifier: localeIdentifier))
        style.timeZone = TradeDate.easternTimeZone
        let text = day.easternDate(hour: 12, minute: 0).formatted(style.month(.abbreviated).day().weekday(.abbreviated))
        keep(text, for: key)
        return text
    }

    private func keep(_ text: String, for key: String) {
        Self.cache.withLock { cache in
            if cache.count > 2_000 { cache.removeAll(keepingCapacity: true) }
            cache[key] = text
        }
    }

    private func written(_ label: String, locale: Locale) -> String {
        if let qMatch = label.wholeMatch(of: #/Q([1-4]) (\d{4})/#),
           let quarter = Int(qMatch.1),
           let year = Int(qMatch.2) {
            let day = TradeDate(year: year, month: (quarter - 1) * 3 + 1, day: 15)
            return CandleDateWords.text(for: day, interval: .quarter1, yearOfNow: year, localeIdentifier: locale.identifier) ?? label
        }
        guard let match = label.wholeMatch(of: #/([A-Z][a-z]{2}) (\d{1,2}|\d{4})(?:, (\d{4}))?( \x{00B7} .+)?/#),
              let month = Self.months.firstIndex(of: String(match.1)),
              let number = Int(match.2) else {
            return label
        }
        let isYear = number > 31
        let yearBehind = match.3.flatMap { Int($0) }
        // Without its year only the day and the month are written; a leap year has every day.
        let day = TradeDate(
            year: isYear ? number : yearBehind ?? 2_000,
            month: month + 1,
            day: isYear ? 15 : max(1, number)
        )
        var style = Date.FormatStyle(locale: locale)
        style.timeZone = TradeDate.easternTimeZone
        style = isYear ? style.year().month(.abbreviated) : style.month(.abbreviated).day()
        if yearBehind != nil { style = style.year() }
        return day.easternDate(hour: 12, minute: 0).formatted(style) + (match.4.map(String.init) ?? "")
    }
}

extension ChartCanvasModel {
    /// The same chart with its dates in the language of `localeIdentifier`; English is what the geometry writes.
    public func withDates(inLocale localeIdentifier: String) -> ChartCanvasModel {
        guard localeIdentifier != "en" else { return self }
        var copy = self
        copy.dateLocaleIdentifier = localeIdentifier
        return copy
    }
}
