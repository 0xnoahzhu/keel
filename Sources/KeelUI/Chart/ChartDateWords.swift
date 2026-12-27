import Foundation
import KeelCore
import KeelDomain
import Synchronization

/// Writes the dates that the chart geometry labels in English (`"Dec 4"`, `"Dec 26\u{2013}27"`, `"Oct 31\u{2013}Nov 1"`,
/// `"Dec 2026"`, `"Dec 4 \u{00B7} 3:25 AM"`) in the user's language. Times stay as they are: every clock in Keel shows `3:25 AM`.
public struct ChartDateWords: Sendable, Hashable {
    /// `nil` keeps the labels of the geometry.
    public let localeIdentifier: String?

    private static let cache = Mutex<[String: String]>([:])
    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    public init(localeIdentifier: String?) {
        self.localeIdentifier = localeIdentifier
    }

    private var supportedLanguage: SupportedLanguage {
        localeIdentifier.flatMap(SupportedLanguage.matchLanguageIdentifier) ?? .english
    }

    private static let zhShortWeekdays: [String: String] = [
        "Sun": "\u{5468}\u{65E5}",
        "Mon": "\u{5468}\u{4E00}",
        "Tue": "\u{5468}\u{4E8C}",
        "Wed": "\u{5468}\u{4E09}",
        "Thu": "\u{5468}\u{56DB}",
        "Fri": "\u{5468}\u{4E94}",
        "Sat": "\u{5468}\u{516D}"
    ]

    public func shown(_ label: String) -> String {
        guard let localeIdentifier, let first = label.first, first.isUppercase else { return label }
        // Fast translation for midnight-crossing axis ticks like `"Sat 12 AM"` or `"Sat 00:00"` (`A162`).
        if supportedLanguage == .simplifiedChinese, label.count >= 5 {
            let idx3 = label.index(label.startIndex, offsetBy: 3)
            if label[idx3] == " ", let zhDay = Self.zhShortWeekdays[String(label[..<idx3])] {
                let rest = label[label.index(after: idx3)...]
                if rest.first?.isNumber == true {
                    return "\(zhDay) \(rest)"
                }
            }
        }
        let key = "\(localeIdentifier)|\(label)"
        if let known = Self.cache.withLock({ $0[key] }) { return known }
        let text = written(label, locale: Locale(identifier: localeIdentifier))
        keep(text, for: key)
        return text
    }

    /// Short weekend form (`"Dec 26"` / `"12\u{6708}26\u{65E5}"`) for a weekend range label when only the short form fits (`A196`).
    /// Returns `nil` when `label` is not a weekend range.
    public func shortShown(_ label: String) -> String? {
        guard label.contains("\u{2013}") else { return nil }
        let lang = supportedLanguage
        let cacheKey = "short|\(lang.rawValue)|\(label)"
        if let known = Self.cache.withLock({ $0[cacheKey] }) { return known.isEmpty ? nil : known }
        let resolved: String?
        if let translated = WorkspaceDayNames(language: lang).translatedChartRange(label, short: true) {
            resolved = translated
        } else {
            resolved = ChartDayBlock.shortenedRange(label)
        }
        keep(resolved ?? "", for: cacheKey)
        return resolved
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
        if let weekend = WorkspaceDayNames(language: supportedLanguage).translatedChartRange(label) {
            return weekend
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
    /// The same chart with its dates in `localeIdentifier` and times in `clock`; English + New York 12-hour is the default.
    public func withDates(inLocale localeIdentifier: String, clock: ShownClock = .default) -> ChartCanvasModel {
        var copy = self
        if localeIdentifier != "en" {
            copy.dateLocaleIdentifier = localeIdentifier
        }
        copy.clock = clock
        return copy
    }
}
