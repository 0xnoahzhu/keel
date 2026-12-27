import Foundation
import KeelDomain
import KeelStorage

// MARK: - Catalog Texts with Named Slots

/// A catalog text with named slots in braces, such as `"{sym} rises above {v}"`.
///
/// `Localizer.format` needs its `%@` in the same order in every language. Named slots let each language put the
/// symbol, the price and the time where its grammar wants them, and they can be read back out of a finished text.
public struct SlotTemplate: Sendable, Hashable {
    public enum Piece: Sendable, Hashable {
        case literal(String)
        case slot(String)
    }

    public let pieces: [Piece]

    public init(_ text: String) {
        var built: [Piece] = []
        var literal = ""
        var rest = text[...]
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            literal += rest[..<open]
            if !literal.isEmpty {
                built.append(.literal(literal))
                literal = ""
            }
            built.append(.slot(String(rest[rest.index(after: open)..<close])))
            rest = rest[rest.index(after: close)...]
        }
        literal += rest
        if !literal.isEmpty {
            built.append(.literal(literal))
        }
        pieces = built
    }

    public func filled(_ values: [String: String]) -> String {
        var text = ""
        for piece in pieces {
            switch piece {
            case .literal(let literal): text += literal
            case .slot(let name): text += values[name] ?? ""
            }
        }
        return text
    }

    /// Reads the slots back out of a finished text, or returns `nil` when the text was not made from this template.
    ///
    /// The fixed words may also occur inside a value (`"."` in `"180.00."`, `" "` in `"BRK B"`), so every place where a
    /// value can end is tried until the rest of the text fits. `accepts` narrows a slot that takes only certain words.
    public func slots(
        in text: String,
        accepts: (_ slot: String, _ value: String) -> Bool = { _, _ in true }
    ) -> [String: String]? {
        Self.read(text[...], pieces[...], accepts)
    }

    private static func read(
        _ text: Substring,
        _ pieces: ArraySlice<Piece>,
        _ accepts: (_ slot: String, _ value: String) -> Bool
    ) -> [String: String]? {
        guard let piece = pieces.first else {
            return text.isEmpty ? [:] : nil
        }
        let following = pieces.dropFirst()
        switch piece {
        case .literal(let literal):
            guard text.hasPrefix(literal) else { return nil }
            return read(text.dropFirst(literal.count), following, accepts)
        case .slot(let name):
            guard case .literal(let literal)? = following.first else {
                return following.isEmpty && !text.isEmpty && accepts(name, String(text)) ? [name: String(text)] : nil
            }
            var searched = text.startIndex
            while let range = text.range(of: literal, range: searched..<text.endIndex) {
                let value = String(text[..<range.lowerBound])
                if !value.isEmpty, accepts(name, value),
                   let others = read(text[range.upperBound...], following.dropFirst(), accepts),
                   others[name] == nil || others[name] == value {
                    return others.merging([name: value]) { given, _ in given }
                }
                searched = text.index(after: range.lowerBound)
            }
            return nil
        }
    }
}

extension Localizer {
    /// Fills the named slots of a catalog text.
    public func slotted(_ key: String, _ values: [String: String] = [:]) -> String {
        SlotTemplate(string(key)).filled(values)
    }

    /// Picks the singular or the plural text and fills `{n}`.
    public func counted(_ count: Int, one: String, many: String, _ values: [String: String] = [:]) -> String {
        slotted(count == 1 ? one : many, values.merging(["n": KeelFormat.integer(count)]) { given, _ in given })
    }
}

// MARK: - Dates in the User's Language

/// Day names and dates in the user's language, always with the digits 0 to 9.
public struct WorkspaceDayNames: Sendable, Hashable {
    public let language: SupportedLanguage

    public init(language: SupportedLanguage) {
        self.language = language
    }

    /// `"Dec 4"`.
    public func date(_ day: TradeDate) -> String {
        guard language != .english else { return day.shortLabel }
        return day.easternDate(hour: 12, minute: 0).formatted(baseStyle.month(.abbreviated).day())
    }

    /// `"Dec 26"` / `"12\u{6708}26\u{65E5}"` via localized templates with zero `Calendar` or `DateFormatter` work (`A196`).
    public func shortChartDate(_ day: TradeDate) -> String {
        guard language != .english else { return day.shortLabel }
        return Localizer(language: language).format("chart.day.short", String(day.month), String(day.day))
    }

    /// Weekend range on an intraday chart (`A196`): `"Dec 26\u{2013}27"`, `"Oct 31\u{2013}Nov 1"`,
    /// or short form `"Dec 26"`, localized via `Localizable.strings` without `DateFormatter`.
    public func weekendRange(saturday: TradeDate, sunday: TradeDate, year: Int? = nil, short: Bool = false) -> String {
        let loc = Localizer(language: language)
        if short {
            if let year {
                if language == .english { return "\(saturday.shortLabel), \(year)" }
                return "\(year)\(Self.localizedYearUnit(using: loc))\(shortChartDate(saturday))"
            }
            return shortChartDate(saturday)
        }
        if saturday.month == sunday.month {
            let monthArg = language == .english ? Self.englishMonths[saturday.month - 1] : String(saturday.month)
            if let year {
                return loc.format("chart.weekend.sameMonthYear", monthArg, String(saturday.day), String(sunday.day), String(year))
            }
            return loc.format("chart.weekend.sameMonth", monthArg, String(saturday.day), String(sunday.day))
        }
        let satText = shortChartDate(saturday)
        let sunText = shortChartDate(sunday)
        if let year {
            return loc.format("chart.weekend.crossMonthYear", satText, sunText, String(year))
        }
        return loc.format("chart.weekend.crossMonth", satText, sunText)
    }

    /// Single localized chart block formatter used across Trade, Charts, Peek, Alert preview, and Lock screen (`A196`).
    public func chartBlock(_ block: ChartDayBlock, short: Bool = false, referenceYear: Int? = nil) -> String {
        switch block {
        case .tradeDate(let day):
            if let referenceYear, day.year != referenceYear {
                if language == .english { return "\(day.shortLabel) \(day.year)" }
                return day.easternDate(hour: 12, minute: 0).formatted(baseStyle.year().month(.abbreviated).day())
            }
            return shortChartDate(day)
        case .weekend(let saturday, let sunday, _):
            let year: Int? = referenceYear.flatMap { saturday.year != $0 ? saturday.year : nil }
            return weekendRange(saturday: saturday, sunday: sunday, year: year, short: short)
        }
    }

    /// Translates an English weekend range string from `ChartDayBlock` (e.g. `"Dec 26\u{2013}27"`, `"Oct 31\u{2013}Nov 1"`)
    /// into the user's language (`A196`). Returns `nil` when `english` is not a weekend range.
    public func translatedChartRange(_ english: String, short: Bool = false) -> String? {
        guard let parsed = ChartDayBlock.parseWeekendRange(english) else { return nil }
        return weekendRange(saturday: parsed.saturday, sunday: parsed.sunday, year: parsed.year, short: short)
    }

    /// Canonical day-section heading for Portfolio > Filled and Trade > Activity during a weekend session (`A198`).
    ///
    /// Asks `ChartDayBlock.of`: while the weekend session of `tradeDate` lasts, returns `"Weekend, Dec 26\u{2013}27"`
    /// (localized via `dayHeading.weekend` and A196's range keys). Outside the weekend session (all weekdays,
    /// weekday evenings after 8:00 PM, and Sunday from 9:00 PM on), returns `nil` so callers keep their weekday heading.
    public func weekendDayHeading(
        for tradeDate: TradeDate,
        at now: Date,
        schedule: SessionSchedule,
        referenceYear: Int? = nil
    ) -> String? {
        let block = ChartDayBlock.of(wallTime: EasternWallTime(date: now), schedule: schedule)
        guard case .weekend(let saturday, let sunday, let owningTradeDate) = block,
              owningTradeDate == tradeDate else {
            return nil
        }
        let year: Int? = referenceYear.flatMap { saturday.year != $0 ? saturday.year : nil }
        let range = weekendRange(saturday: saturday, sunday: sunday, year: year)
        return Localizer(language: language).format("dayHeading.weekend", range)
    }

    private static func localizedYearUnit(using localizer: Localizer) -> String {
        // Extract the localized year suffix from `chart.weekend.sameMonthYear` (`"%4$@<unit>%1$@..."`) with zero hardcoded CJK.
        let template = localizer.string("chart.weekend.sameMonthYear")
        guard let range = template.range(of: "%4$@"),
              let next = template.range(of: "%1$@", range: range.upperBound..<template.endIndex) else {
            return " "
        }
        return String(template[range.upperBound..<next.lowerBound])
    }

    /// `"Fri"`.
    public func weekday(_ day: TradeDate) -> String {
        guard language != .english else { return day.weekday.shortName }
        return day.easternDate(hour: 12, minute: 0).formatted(baseStyle.weekday(.abbreviated))
    }

    /// `"Friday"`.
    public func longWeekday(_ day: TradeDate) -> String {
        guard language != .english else { return day.weekday.fullName }
        return day.easternDate(hour: 12, minute: 0).formatted(baseStyle.weekday(.wide))
    }

    /// `"Fri, Dec 4"`.
    public func weekdayAndDate(_ day: TradeDate) -> String {
        guard language != .english else { return day.label }
        return day.easternDate(hour: 12, minute: 0)
            .formatted(baseStyle.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// `"Friday, December 4"`.
    public func longWeekdayAndDate(_ day: TradeDate) -> String {
        day.easternDate(hour: 12, minute: 0).formatted(baseStyle.weekday(.wide).month(.wide).day())
    }

    /// `"December 2026"`.
    public func monthAndYear(year: Int, month: Int) -> String {
        let clampedMonth = min(12, max(1, month))
        guard language != .english else {
            return "\(Self.englishWideMonths[clampedMonth - 1]) \(year)"
        }
        return TradeDate(year: year, month: clampedMonth, day: 15)
            .easternDate(hour: 12, minute: 0)
            .formatted(baseStyle.year().month(.wide))
    }

    /// Reads the English day names of the engine (`"Mon"`, `"Dec 18"`, `"Fri, Dec 4"`, `"Dec 18 2026"`) and writes them in
    /// the chosen language.
    public func translated(_ english: String) -> String {
        guard language != .english else { return english }
        let words = english.replacingOccurrences(of: ",", with: "").split(separator: " ").map(String.init)
        if words.count == 1, let day = Self.dayOfReferenceWeek(named: words[0]) {
            return weekday(day)
        }
        if words.count == 3,
           let month = Self.englishMonths.firstIndex(of: words[0]),
           let day = Int(words[1]), (1...31).contains(day),
           let year = Int(words[2]) {
            return TradeDate(year: year, month: month + 1, day: day).easternDate(hour: 12, minute: 0)
                .formatted(baseStyle.year().month(.abbreviated).day())
        }
        // `"Wed, Mar 10 2027"`: a day of another year.
        if words.count == 4, Self.dayOfReferenceWeek(named: words[0]) != nil,
           let month = Self.englishMonths.firstIndex(of: words[1]),
           let day = Int(words[2]), (1...31).contains(day), let year = Int(words[3]) {
            return TradeDate(year: year, month: month + 1, day: day).easternDate(hour: 12, minute: 0)
                .formatted(baseStyle.year().month(.abbreviated).day().weekday(.abbreviated))
        }
        let tail = Array(words.suffix(2))
        guard tail.count == 2,
              let month = Self.englishMonths.firstIndex(of: tail[0]),
              let day = Int(tail[1]),
              (1...31).contains(day) else {
            return english
        }
        guard words.count == 3 else {
            // The year is not written; a leap year lets February 29 be read.
            return date(TradeDate(year: 2_028, month: month + 1, day: day))
        }
        // The year is not written, so any year will do in which that day falls on that weekday: one of 28 in a row does.
        let sameDays = (2_001...2_028).lazy.map { TradeDate(year: $0, month: month + 1, day: day) }
        guard let match = sameDays.first(where: { $0.month == month + 1 && $0.weekday.shortName == words[0] }) else {
            return english
        }
        return weekdayAndDate(match)
    }

    private var baseStyle: Date.FormatStyle {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TradeDate.easternTimeZone
        return Date.FormatStyle(
            locale: Locale(identifier: "\(language.localeIdentifier)@numbers=latn"),
            calendar: calendar,
            timeZone: TradeDate.easternTimeZone
        )
    }

    private static let englishMonths = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"
    ]

    private static let englishWideMonths = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December"
    ]

    private static func dayOfReferenceWeek(named name: String) -> TradeDate? {
        // Any seven days in a row hold every weekday once.
        (1...7).map { TradeDate(year: 2_028, month: 1, day: $0) }.first { $0.weekday.shortName == name }
    }
}

// MARK: - The Engine's English Lines in the User's Language

/// Shows the lines that Keel's own engine and stores keep in English (alert sentences and states, stored notifications,
/// notes with Undo, position risks) in the user's language.
///
/// The disk and the log keep English. Every such line is made from a text of the English catalog, so it is read back with
/// that text and filled into the same text of the chosen language. A line that matches none of them came from IB or from
/// the person, and is shown as it is (`ANSWERS.md`: headlines, articles, bulletins, error messages, company names).
public struct EngineText: Sendable, Hashable {
    public let localizer: Localizer
    /// The calendar day the user reads this on: dates of another year show their year.
    public let today: TradeDate
    /// Exact instant for DST-aware time zone conversion (`TIME.md`, step A161).
    public let referenceInstant: Date

    public init(localizer: Localizer, now: Date) {
        self.localizer = localizer
        self.today = EasternWallTime(date: now).calendarDate
        self.referenceInstant = now
    }

    /// Re-anchors this converter at a specific historical instant (e.g. a stored notification's timestamp).
    public func at(_ moment: Date) -> EngineText {
        EngineText(localizer: localizer, now: moment)
    }

    private var needsConversion: Bool {
        localizer.language != .english || !localizer.clock.isDefault
    }

    public var dayNames: WorkspaceDayNames {
        WorkspaceDayNames(language: localizer.language)
    }

    /// Reads `text` with the first English text of `keys` that made it. Returns `nil` when none did.
    public func translated(_ text: String, from keys: [String]) -> String? {
        guard needsConversion else { return text }
        for key in keys {
            guard let slots = Self.englishTemplate(key).slots(in: text, accepts: Self.accepts) else { continue }
            if !localizer.clock.isDefault, let custom = translatedClockTemplate(key: key, slots: slots) {
                return custom
            }
            var values: [String: String] = [:]
            for (name, value) in slots {
                values[name] = slotText(name: name, value: value)
            }
            return localizer.slotted(key, values)
        }
        return nil
    }

    // MARK: Alerts

    /// The sentence of a stored alert, such as `"NVDA rises above 190.00"`.
    public func alertSentence(_ rule: AlertRule) -> String {
        var text = rule.summaryText
        // A reminder of an earlier version does not say of which stock.
        if rule.condition.kind == .reminderAtTime, let symbol = rule.subject.underlyingSymbol, text.hasPrefix("Reminder ") {
            text = "\(symbol): r\(text.dropFirst())"
        }
        return alertSentence(text, kinds: [rule.condition.kind])
    }

    /// The sentence of an alert that may be deleted already.
    public func alertSentence(_ text: String, kinds: [AlertKindId]? = nil) -> String {
        // The words of an earlier version for the price of an option.
        let text = text.replacingOccurrences(of: " mid above ", with: " midpoint rises above ")
            .replacingOccurrences(of: " mid below ", with: " midpoint falls below ")
        let keys = ["alerts.text.rangeThrough", "alerts.text.timeOf"] + (kinds ?? Self.kindsMostSpecificFirst).map { "alerts.text.\($0.rawValue)" }
        return translated(text, from: keys + ["alerts.text.expiryOne"]) ?? text
    }

    /// What an alert measured when it sounded. Most are numbers; a halt and the days before an expiry are words.
    public func value(_ english: String) -> String {
        translated(english, from: Self.valueKeys) ?? english
    }

    /// The state line of an alert, such as `"Sounded 1:53 PM at 185.02 · off"`.
    public func alertStatus(_ english: String) -> String {
        translated(english, from: Self.statusKeys) ?? english
    }

    // MARK: Stored Notifications

    /// The title of a notification that Keel wrote itself. IB's bulletins and their titles stay as they are.
    public func title(of item: NotificationItem) -> String {
        guard needsConversion, !item.hasBrokersTitle else { return item.title }
        if let order = item.order { return TradingPhrases(localizer: localizer, now: item.timestamp).title(of: order) }
        let scoped = at(item.timestamp)
        let known = scoped.knownTitle(of: item)
        // The note of an alert is the person's own text and is never rewritten.
        let hasNote = item.kind == .priceAlert && !item.lead.isEmpty && item.title.hasSuffix(item.lead)
        // An order without its values is one of an earlier version: read back word by word it would be half translated.
        guard !hasNote, item.kind != .order else { return known }
        let phrases = TradingPhrases(localizer: localizer, now: item.timestamp)
        return known == item.title ? phrases.line(known) : phrases.line(phrases.withDays(ofContractsIn: known))
    }

    private func knownTitle(of item: NotificationItem) -> String {
        switch item.kind {
        case .priceAlert:
            return alertTitle(item)
        case .fill:
            return translated(item.title, from: Self.fillTitleKeys) ?? lockedTitle(item)
        case .reject:
            return translated(item.title, from: Self.rejectTitleKeys) ?? lockedTitle(item)
        case .connection, .system:
            return translated(item.title, from: Self.systemTitleKeys) ?? lockedTitle(item)
        case .optionRisk:
            return translated(item.title, from: Self.riskTitleKeys + ["notifications.text.riskOutside"]) ?? lockedTitle(item)
        case .order:
            return exerciseTitle(item) ?? lockedTitle(item)
        }
    }

    /// An exercise is no order and has no values of its own: its title ends with what is exercised.
    private func exerciseTitle(_ item: NotificationItem) -> String? {
        for key in Self.exerciseTitleKeys {
            let start = Localizer.english.string(key).replacingOccurrences(of: "%@", with: "")
            guard item.title.hasPrefix(start) else { continue }
            let phrases = TradingPhrases(localizer: localizer, now: item.timestamp)
            return localizer.format(key, phrases.withDays(ofContractsIn: String(item.title.dropFirst(start.count))))
        }
        return nil
    }

    /// The second line of a notification. The reason IB gives for a rejection stays in IB's words.
    public func body(of item: NotificationItem) -> String {
        guard needsConversion, !item.isBulletin, item.brokerWrote == nil else { return item.body }
        if let order = item.order, order.hasText { return TradingPhrases(localizer: localizer, now: item.timestamp).body(of: order, at: item.timestamp) }
        let scoped = at(item.timestamp)
        let known = scoped.knownBody(of: item)
        // An alert starts with the person's own note.
        let hasNote = item.kind == .priceAlert && !item.lead.isEmpty && item.body.hasPrefix(item.lead)
        return known == item.body && !hasNote ? explained(known, in: item) : known
    }

    /// What Keel itself explains around IB's words. A bulletin of IB stays as IB wrote it.
    private func explained(_ english: String, in item: NotificationItem) -> String {
        TradingPhrases(localizer: localizer, now: item.timestamp).line(english)
    }

    private func knownBody(of item: NotificationItem) -> String {
        if let locked = translated(item.body, from: ["notifications.text.lockedBody"]) {
            return locked
        }
        switch item.kind {
        case .priceAlert:
            return alertBody(item)
        case .fill:
            return translated(item.body, from: ["notifications.text.filledOn"]) ?? item.body
        case .connection, .system:
            return translated(item.body, from: Self.systemBodyKeys)
                ?? item.body.components(separatedBy: "\n").map { translated($0, from: Self.filesBodyKeys) ?? $0 }.joined(separator: "\n")
        case .optionRisk:
            return translated(item.body, from: Self.riskTextKeys + ["notifications.text.riskOutsideBody"]) ?? item.body
        case .order, .reject:
            return Self.exerciseBodyKeys.first { Localizer.english.string($0) == item.body }.map { localizer.string($0) } ?? item.body
        }
    }

    /// The text above the quoted line: the note of an alert as it was typed, or the whole report of missed alerts.
    public func lead(of item: NotificationItem) -> String {
        guard item.lead != item.body else { return body(of: item) }
        guard item.lead != item.typedNote else { return item.lead }
        // A sentence of Keel ends with a full stop; anything else is the person's own note.
        return item.lead.hasSuffix(".") ? explained(item.lead, in: item) : item.lead
    }

    public func guidance(of item: NotificationItem) -> String {
        translated(item.actionGuidance, from: Self.guidanceKeys) ?? explained(item.actionGuidance, in: item)
    }

    /// One line of `Details`.
    public func fact(_ written: NotificationFact) -> NotificationFact {
        // Also what was written down before: the number of the account is masked everywhere outside of Settings.
        let fact = NotificationFact(label: written.label, value: AccountNumber.masked(in: written.value))
        guard needsConversion else { return fact }
        let label = localizer.language == .english
            ? fact.label
            : (translated(fact.label, from: ["notifications.fact.sound", "notifications.fact.silent"] + Self.factLabelKeys) ?? fact.label)
        let value: String
        switch fact.label {
        case "Alert":
            let sentence = alertSentence(fact.value)
            value = sentence == fact.value ? explained(sentence) : sentence
        case "Gap":
            value = translated(fact.value, from: ["notifications.window"]) ?? fact.value
        case NotificationFact.noteLabel, "Kept as":
            // The person's own words, and the name of a file.
            value = fact.value
        case "IBKR said":
            let phrases = TradingPhrases(localizer: localizer, now: referenceInstant)
            let parts = fact.value.components(separatedBy: " \u{00B7} ")
            value = parts.enumerated().map { $0.offset == 0 && parts.count > 1 ? phrases.line($0.element) : phrases.reason($0.element) }
                .joined(separator: " \u{00B7} ")
        default:
            let isSound = fact.label == "Triggered" || fact.label.hasPrefix("Sound ") || fact.label.hasPrefix("Silent ")
            value = translated(
                fact.value,
                from: Self.factValueKeys
                    + (isSound ? ["notifications.fact.soundAtPlain", "notifications.fact.eventAt", "notifications.fact.eventAtPlain"] : [])
                    + Self.missedClauseKeys
            ) ?? TradingPhrases(localizer: localizer, now: referenceInstant).line(fact.value)
        }
        return NotificationFact(label: label, value: value)
    }

    private func alertTitle(_ item: NotificationItem) -> String {
        // "NVDA rises above 190.00 · <note>": the note is the person's own text.
        let noteSuffix = " \u{00B7} \(item.lead)"
        guard !item.lead.isEmpty, item.title.hasSuffix(noteSuffix) else {
            return translated(item.title, from: Self.alertTitleKeys) ?? alertSentence(item.title)
        }
        let sentence = String(item.title.dropLast(noteSuffix.count))
        return localizer.slotted("notifications.title.note", [
            "alert": translated(sentence, from: Self.alertTitleKeys) ?? alertSentence(sentence),
            "note": item.lead
        ])
    }

    private func alertBody(_ item: NotificationItem) -> String {
        if let known = translated(item.body, from: Self.missedBodyKeys + Self.systemAlertBodyKeys) {
            return known
        }
        // "<note> · 185.02 at 1:53 PM ET. Now off." The note is the person's own text.
        let notePrefix = item.lead.isEmpty ? "" : "\(item.lead) \u{00B7} "
        let hasNote = !notePrefix.isEmpty && item.body.hasPrefix(notePrefix)
        var sentence = hasNote ? String(item.body.dropFirst(notePrefix.count)) : item.body
        // Notices from before A81 called every value a last price.
        if sentence.hasPrefix("Last ") { sentence.removeFirst(5) }
        if let known = translated(sentence, from: Self.alertBodyKeys) {
            return hasNote ? notePrefix + known : known
        }
        // What no key knows stays as it was written, with its own commas.
        let parts = item.body.components(separatedBy: ", "), shown = parts.map { alertSentence($0) }
        return shown == parts ? item.body : localizer.list(shown)
    }

    /// `"Keel · Fills"`: what macOS shows while Keel is locked.
    private func lockedTitle(_ item: NotificationItem) -> String {
        guard localizer.language != .english, item.title == "Keel \u{00B7} \(item.kind.label)" else { return item.title }
        return "\(localizer.string("app.name")) \u{00B7} \(localizer.string("notifications.category.\(item.kind.rawValue)"))"
    }

    /// An explanation of the domain that stands outside a notification.
    public func explained(_ english: String) -> String {
        TradingPhrases(localizer: localizer, now: referenceInstant).line(english)
    }

    /// `"TSLA Dec 18 340 P"` with the day in the user's language.
    public func contractLabel(_ contract: Contract) -> String {
        TradingPhrases(localizer: localizer, now: referenceInstant).contractLabel(contract)
    }

    // MARK: Position Risks

    /// Title and text of a warning that `OptionRiskEvaluator` made from a position.
    public func risk(_ alert: RiskAlert) -> (title: String, text: String) {
        let phrases = TradingPhrases(localizer: localizer, today: today)
        return (
            phrases.withDays(ofContractsIn: translated(alert.title, from: Self.riskTitleKeys) ?? alert.title),
            phrases.withDays(ofContractsIn: translated(alert.text, from: Self.riskTextKeys) ?? alert.text)
        )
    }

    // MARK: Notes with Undo

    /// A note about a column of the positions, with its name as the head of the table has it: `Unrl. P&L is hidden.` is one sentence (A123).
    public func columnNote(_ english: String) -> String {
        guard localizer.language != .english else { return english }
        for column in PortfolioColumnId.allCases {
            let name = column.localizedLabel(using: localizer)
            if english == "Moved \(column.label)." { return localizer.format("watchlist.fact.note.moved", name) }
            if english == "\(column.label) is hidden." { return localizer.format("watchlist.fact.note.hidden", name) }
            if english == "\(column.label) is back to its default width." { return localizer.format("portfolio.fact.note.defaultWidth", name) }
            if let width = english.wholeMatch(of: #/(.+) is (\d+) px wide\./#), width.1 == column.label {
                return localizer.format("portfolio.fact.note.wide", name, String(width.2))
            }
        }
        return note(english)
    }

    /// The note that a change leaves behind, such as `"Text size: Large."`.
    public func note(_ english: String) -> String {
        guard needsConversion else { return english }
        if let known = translated(english, from: Self.noteKeys) {
            return known
        }
        // "<label>: <value>." of a setting. The label is a text of the settings catalog; a value may be a number or a symbol.
        let phrases = TradingPhrases(localizer: localizer, now: referenceInstant)
        guard localizer.language != .english else { return phrases.text(english) }
        guard english.hasSuffix("."), let colon = english.range(of: ": ") else { return phrases.text(english) }
        let label = String(english[..<colon.lowerBound])
        let value = String(english[colon.upperBound...].dropLast())
        guard let shownLabel = settingText(label) ?? channelText(label) else { return phrases.text(english) }
        return localizer.slotted("settings.note.changed", ["label": shownLabel, "value": settingText(value) ?? value])
    }

    private func settingText(_ english: String) -> String? {
        Self.settingKeysByEnglish[english].map { localizer.string($0) }
    }

    /// `"Fills in Keel"`, `"Fills as macOS notifications"`, `"Fills sound"`: one switch of the notification table.
    private func channelText(_ english: String) -> String? {
        for key in Self.channelNoteKeys {
            guard let kind = Self.englishTemplate(key).slots(in: english)?["kind"],
                  let shownKind = settingText(kind) else {
                continue
            }
            return localizer.slotted(key, ["kind": shownKind])
        }
        return nil
    }

    // MARK: Slots

    /// Converts catalog templates whose English version hardcodes `" ET"` next to `{t}` (`TIME.md`, step A161).
    private func translatedClockTemplate(key: String, slots: [String: String]) -> String? {
        switch key {
        case "notifications.moment.plain":
            guard let t = slots["t"] else { return nil }
            return convertEasternSlot(t, includeZone: true)
        case "notifications.moment.delayed":
            guard let t = slots["t"] else { return nil }
            return localizer.slotted("time.notifications.moment.delayed", ["t": convertEasternSlot(t, includeZone: true)])
        case "notifications.moment.gap":
            guard let t = slots["t"], let gap = slots["gap"] else { return nil }
            return localizer.slotted("time.notifications.moment.gap", [
                "t": convertEasternSlot(t, includeZone: true),
                "gap": slotText(name: "gap", value: gap)
            ])
        case "notifications.moment.gapDelayed":
            guard let t = slots["t"], let gap = slots["gap"] else { return nil }
            return localizer.slotted("time.notifications.moment.gapDelayed", [
                "t": convertEasternSlot(t, includeZone: true),
                "gap": slotText(name: "gap", value: gap)
            ])
        case "notifications.fact.soundAt":
            guard let t = slots["t"], let v = slots["v"] else { return nil }
            return localizer.slotted("time.notifications.fact.soundAt", [
                "t": convertEasternSlot(t, includeZone: true),
                "v": slotText(name: "v", value: v)
            ])
        case "notifications.fact.eventAt":
            guard let t = slots["t"], let event = slots["event"] else { return nil }
            return localizer.slotted("time.notifications.fact.eventAt", [
                "t": convertEasternSlot(t, includeZone: true),
                "event": slotText(name: "event", value: event)
            ])
        default:
            return nil
        }
    }

    /// Converts an English NY clock slot (`"1:52 PM"`, `"1:52 PM ET"`, `"Tue 10:45 AM"`, `"Dec 15 10:45 AM"`, `"Dec 3, 1:52 PM ET"`).
    private func convertEasternSlot(_ raw: String, includeZone: Bool) -> String {
        let phrases = TradingPhrases(localizer: localizer, now: referenceInstant)
        if includeZone {
            let withET = raw.hasSuffix(" ET") ? raw : "\(raw) ET"
            if let converted = phrases.clock(withET) { return converted }
            // Handle "Dec 3, 1:52 PM ET" (with comma)
            let noComma = withET.replacingOccurrences(of: ", ", with: " ")
            if let converted = phrases.clock(noComma) { return converted }
        }
        if raw.hasSuffix(" ET") {
            let noComma = raw.replacingOccurrences(of: ", ", with: " ")
            if let converted = phrases.clock(noComma) { return converted }
        }
        if let converted = phrases.convertedClockWord(raw) {
            return includeZone ? localizer.clock.withZone(converted, isChinese: localizer.isChinese) : converted
        }
        return whenText(raw)
    }

    /// Slots whose value is itself a text of the engine are translated too; clock slots convert to `localizer.clock`.
    private func slotText(name: String, value: String) -> String {
        switch name {
        case "when", "until":
            return whenText(value)
        case "day":
            return dayNames.translated(value)
        case "window", "gap":
            return translated(value, from: ["notifications.window"]) ?? value
        case "clause":
            return translated(value, from: Self.missedClauseKeys) ?? value
        case "clauses":
            return localizer.sentenceList(value.components(separatedBy: "; ").map { translated($0, from: Self.missedClauseKeys) ?? $0 })
        case "dip":
            return translated(value, from: Self.rearmKeys) ?? localizer.string("alerts.rearm.back")
        case "alert":
            return alertSentence(value)
        case "alerts":
            return localizer.list(value.components(separatedBy: ", ").map { alertSentence($0) })
        case "files":
            return localizer.list(value.components(separatedBy: ", "))
        case "moment":
            return translated(value, from: Self.momentKeys) ?? value
        case "timing" where value == "at 3:30 PM ET":
            return localizer.formattedReminderAt1530(on: today)
        case "timing" where value.hasPrefix("at ") && value.hasSuffix(" ET"):
            let inner = String(value.dropFirst(3).dropLast(3))
            if let minuteET = TypedTime.minuteOfDay(inner) {
                return localizer.formattedReminderAtMinuteET(minuteET, on: today)
            }
            return value
        case "d", "iv", "w", "timing":
            return Self.wordKeysByEnglish[value].map { localizer.string($0) } ?? value
        case "v":
            return self.value(value)
        // What an alert sounded for: a halt, a resumption, or a headline, which stays as it came.
        case "event":
            return translated(value, from: ["alerts.value.halted", "alerts.value.resumed"]) ?? value
        case "t", "u", "from":
            if !localizer.clock.isDefault {
                return convertEasternSlot(value, includeZone: value.hasSuffix(" ET"))
            }
            if value.hasSuffix(" ET") {
                return whenText(value)
            }
            if value.first?.isNumber == false {
                let words = value.split(separator: " ")
                guard words.count > 2 else { return value }
                return "\(dayNames.translated(words.dropLast(2).joined(separator: " "))) \(words.suffix(2).joined(separator: " "))"
            }
            return value
        // An alert on an option has its contract where an alert on a stock has the symbol.
        case "opt", "label", "sym":
            return withDays(ofContractsIn: value)
        default:
            return value
        }
    }

    /// `"TSLA Dec 18 340 P"` in a line of the engine, with the day in the user's language.
    public func withDays(ofContractsIn text: String) -> String {
        TradingPhrases(localizer: localizer, today: today).withDays(ofContractsIn: text)
    }

    /// The slots for a word of an alert sentence take only the words that the catalog of alert kinds uses.
    private static func accepts(slot: String, value: String) -> Bool {
        switch slot {
        case "d", "iv": wordKeysByEnglish[value] != nil
        case "timing":
            wordKeysByEnglish[value] != nil
                || (value.hasPrefix("at ") && value.hasSuffix(" ET") && TypedTime.minuteOfDay(String(value.dropFirst(3).dropLast(3))) != nil)
        case "w": wordKeysByEnglish[value] != nil || value.allSatisfy(\.isNumber)
        default: true
        }
    }

    /// `"Mon 4:00 AM ET"` with the weekday and clock in the user's language and zone.
    func whenText(_ value: String) -> String {
        // A moment in Eastern Time is written as everywhere else; only a day with a time alone is left for the lines below.
        let moment = explained(value)
        guard moment == value else { return moment }
        if !localizer.clock.isDefault,
           let converted = TradingPhrases(localizer: localizer, now: referenceInstant).convertedClockWord(value) {
            return converted
        }
        guard let space = value.firstIndex(of: " ") else { return moment }
        let first = String(value[..<space])
        // "Dec 22 2:04 PM", an end of a stretch that was longer than a week.
        let words = value.split(separator: " ")
        if words.count == 4, words[1].allSatisfy(\.isNumber) {
            return "\(dayNames.translated(words.prefix(2).joined(separator: " "))) \(words.suffix(2).joined(separator: " "))"
        }
        let named = dayNames.translated(first)
        return named == first ? value : named + String(value[space...])
    }

    // MARK: Keys

    /// The English texts that lines are read back with, taken apart once.
    private static let englishTemplates: [String: SlotTemplate] = {
        let areas = ["alerts.", "alertwin.", "notifications.", "settings.", "about."]
        let keys = Localizer.allKeys(for: .english).filter { key in areas.contains { key.hasPrefix($0) } }
        return Dictionary(uniqueKeysWithValues: keys.map { ($0, SlotTemplate(Localizer.english.string($0))) })
    }()

    static func englishTemplate(_ key: String) -> SlotTemplate {
        englishTemplates[key] ?? SlotTemplate(Localizer.english.string(key))
    }

    /// Order in which the sentences of unknown alerts are tried: a longer fixed text comes before a shorter one that also fits.
    static let kindsMostSpecificFirst: [AlertKindId] = {
        let first: [AlertKindId] = [
            .rsi, .macd, .bollinger, .kdj, .movingAverage, .exponentialMovingAverage,
            .volumeAbove, .usualFiveMinVolume, .turnoverAbove, .bidSizeAbove, .askSizeAbove,
            .positionPnLAbove, .positionPnLBelow, .losesMoreThanToday,
            .deltaBeyond, .impliedVolAbove, .impliedVolBelow, .daysBeforeExpiry,
            .optionPriceAbove, .optionPriceBelow,
            .accountDayPnLAbove, .accountDayPnLBelow, .marginCushionBelow,
            .haltedOrResumed, .newHeadline, .reminderAtTime,
            .backToMyCost, .nearMyStop, .stockNearStrike, .stockCrossesBreakeven,
            .bidRisesAbove, .askFallsBelow
        ]
        return first + AlertKindId.allCases.filter { !first.contains($0) }
    }()

    static let statusKeys: [String] = [
        "endedExpired", "endedClosed", "silencedAtOff", "silencedOff", "soundedAtOff", "soundedOff", "off",
        "noConnectionSince", "noConnection", "noLine", "noNews", "unreadable", "noPosition", "noStop", "whileClosed", "notToday",
        "optionsRegularOnly", "outsideHours", "waitingForLive", "startsIn",
        "mixedTimesAgainAfter", "mixedTimesQuietUntil", "mixedTimesWatching",
        "silencedTimesAgainAfter", "silencedTimesQuietUntil", "silencedTimesWatching",
        "timesAgainAfter", "timesQuietUntil", "timesWatching",
        "silencedAgainFrom", "silencedAgainAfter", "silencedQuietUntil", "silencedWatching",
        "soundedAgainFrom", "soundedAgainAfter", "soundedQuietUntil", "soundedWatching",
        "crossedWhileClosed", "crossedSoundsAfter", "aboveNow", "belowNow", "trueAlready",
        "aboveMarketDelayed", "belowMarketDelayed", "aboveMarket", "belowMarket",
        "watchingDelayed", "watching", "notLookedUp", "noHistory", "keelWaits", "optionNotChecked", "notChecked"
    ].map { "alerts.status.\($0)" }

    static let rearmKeys: [String] = [
        "dip", "rise", "past", "leaves", "nextDay", "under", "back",
        "pullback", "bounce", "nearHigh", "nearLow", "quieter", "size",
        "rsi", "macd", "band", "kdj",
        "todayPnL", "dayPnL", "pnl", "strike", "delta", "iv", "cushion",
        "resumes", "halts", "headline", "never"
    ].map { "alerts.rearm.\($0)" }

    static let valueKeys: [String] = ["halted", "resumed", "days", "oneDay"].map { "alerts.value.\($0)" }

    static let momentKeys: [String] = ["gapDelayed", "gap", "delayed", "plain"].map { "notifications.moment.\($0)" }

    /// A longer fixed text comes before a shorter one that also fits.
    static let alertTitleKeys: [String] = [
        "missed.closed.many", "missed.closed.one", "missed.down.many", "missed.down.one", "missed.away.many", "missed.away.one",
        "text.moreAlert", "text.moreAlerts",
        "text.lockedAlert", "text.optionAlert", "text.costAlert", "text.positionAlert", "text.accountAlert",
        "title.headlinesTimes", "title.headlines", "title.times"
    ].map { "notifications.\($0)" }

    static let alertBodyKeys: [String] = ["halted", "resumed", "news"].flatMap { event in ["Off", "From", "After"].map { event + $0 } }
        .map { "notifications.body.\($0)" } + ["lastOff", "lastFrom", "lastAfter", "atOff", "atFrom", "atAfter"]
        .map { "notifications.body.\($0)" }

    static let systemAlertBodyKeys: [String] = ["lockedAlertBody", "positionAlertBody", "accountAlertBody", "costAlertBody"]
        .map { "notifications.text.\($0)" }

    static let missedBodyKeys: [String] = ["closed", "down", "away"].map { "notifications.missed.\($0).body" }

    static let missedClauseKeys: [String] = [
        "pnlRose", "pnlFell", "lost", "cost", "stop", "headlines", "headline",
        "pnlRoseOn", "pnlFellOn", "lostOn", "costOn", "stopOn",
        "rose", "fell", "crossed", "entered", "wasUp", "wasDown", "reminder",
        "roseOn", "fellOn", "crossedOn", "enteredOn", "wasUpOn", "wasDownOn"
    ]
        .map { "notifications.missed.\($0)" }

    static let factLabelKeys: [String] = [
        "alert", "note", "triggered", "data", "gap", "order", "lastThen", "ibkrSaid", "account", "position", "underlying",
        "delta", "assignmentCost", "fill", "commission", "realized", "watchedBy", "lost", "restored", "retries",
        "backfilled", "orderId", "restart", "reconnected", "keptAs"
    ].map { "notifications.fact.\($0)" }

    static let factValueKeys: [String] = ["soundAt", "delayed15"].map { "notifications.fact.\($0)" }

    static let riskTitleKeys: [String] = ["pin", "assigned", "expiresToday", "expiresThisWeek", "expiresIn", "share"]
        .map { "notifications.risk.\($0)" }

    static let riskTextKeys: [String] = [
        "pinToday", "pinOneDay", "pinDays",
        "outDelta", "inDelta", "out", "in",
        "closeRoll", "closeExercise", "shareText"
    ].map { "notifications.risk.\($0)" }

    static let noteKeys: [String] = [
        "notifications.note.dismissed", "notifications.note.handled",
        "alerts.note.added", "alerts.note.changed", "alerts.note.moved", "alerts.note.deleted", "alerts.note.defaults",
        "alertwin.notSaved",
        "settings.lock.noteAdded", "settings.lock.noteRemoved", "settings.pin.changed", "settings.pin.needed"
    ]

    private static let wordKeysByEnglish: [String: String] = [
        "crosses above": "alerts.word.crossesAbove",
        "crosses below": "alerts.word.crossesBelow",
        "rises above": "alerts.word.risesAbove",
        "falls below": "alerts.word.fallsBelow",
        "golden cross": "alerts.word.goldenCross",
        "death cross": "alerts.word.deathCross",
        "upper": "alerts.word.upper",
        "lower": "alerts.word.lower",
        "5-minute": "alerts.word.bars5min",
        "1-hour": "alerts.word.bars1hour",
        "5 min": "alerts.word.bars5min",
        "1 hour": "alerts.word.bars1hour",
        "5 minutes": "alerts.word.minutes5",
        "3 minutes": "alerts.word.minutes3",
        "15 minutes before the close": "alerts.word.close15",
        "30 minutes before the close": "alerts.word.close30",
        "5 minutes before the open": "alerts.word.open5",
        "at 3:30 PM ET": "alerts.word.at1530",
        "cannot be read": "alerts.word.unreadable",
        "15 min before the close": "alerts.word.close15",
        "30 min before the close": "alerts.word.close30",
        "5 min before the open": "alerts.word.open5"
    ]

    /// The key of a fixed word of an alert sentence (`"crosses above"`, `"1-hour"`), by its English text.
    static func wordKey(forEnglish word: String) -> String? {
        wordKeysByEnglish[word]
    }

    static let channelNoteKeys: [String] = ["inKeel", "macOS", "sound"].map { "settings.notify.note.\($0)" }

    /// Labels and values of the Settings window by their English text, for the notes that `SettingsStore` writes.
    private static let settingKeysByEnglish: [String: String] = {
        var keys: [String: String] = [:]
        let sorted = Localizer.allKeys(for: .english)
            .filter { key in ["settings.", "hours.choice.", "page."].contains { key.hasPrefix($0) } }
            .sorted()
        for key in sorted {
            let english = Localizer.english.string(key)
            if keys[english] == nil {
                keys[english] = key
            }
        }
        return keys
    }()
}

// MARK: - The Same for What the Store Shows

/// Where a note with Undo stands (`KeelStore.place(of:)`).
public enum InlineNotePlace: Sendable, Hashable {
    case chart
    /// In the popover or the sheet that the change was made in.
    case popover
    /// In the bar under the toolbar, in the list or in the window that the change was made in.
    case page
}

extension KeelStore {
    /// The words of the engine in the user's language, read at the store's clock.
    public var engineText: EngineText { EngineText(localizer: localizer, now: clock.now) }

    /// An explanation that the domain or a store gives in English (`TradingPhrases.text`), in the user's language and clock.
    public func explained(_ english: String) -> String {
        explained(english, at: clock.now)
    }

    /// An explanation converted at a specific historical instant.
    public func explained(_ english: String, at moment: Date) -> String {
        guard localizer.language != .english || !localizer.clock.isDefault else { return english }
        return TradingPhrases(localizer: localizer, now: moment).line(english)
    }

    /// The note with Undo of one area, in the user's language and clock.
    public func shownNote(for area: UndoArea) -> InlineNote? {
        guard let note = undoSnapshot.note(for: area),
              localizer.language != .english || !localizer.clock.isDefault else {
            return undoSnapshot.note(for: area)
        }
        return InlineNote(
            area: note.area,
            text: area == .columns ? engineText.columnNote(note.text) : engineText.note(note.text),
            detail: note.detail.map { engineText.note($0) },
            kind: note.kind,
            undoEntryId: note.undoEntryId,
            undoLabel: note.undoLabel.map(explained),
            origin: note.origin,
            atBell: note.atBell,
            isOutsideWindow: note.isOutsideWindow
        )
    }

    /// The one place where a note stands now. It is said once: on the chart, in the popover it was made in, or on the page.
    public func place(of note: InlineNote) -> InlineNotePlace {
        let isBellOpen = overlays.popover?.id == NotificationsViewModel.popoverId
        if note.area == .columns {
            return overlays.popover?.id == PortfolioColumnChooserViewModel.popoverId ? .popover : .page
        }
        if note.area == .lists, overlays.sheet?.id == "watchlist.lists" { return .popover }
        if isBellOpen, note.area == .notifications || note.origin == .bell { return .popover }
        if case .chart = note.origin, navigation.page == .trade { return .chart }
        return .page
    }
}

extension EarningsTiming {
    public func localizedLabel(using localizer: Localizer) -> String {
        localizer.string(self == .beforeOpen ? "tradeDetail.earn.beforeOpen" : "tradeDetail.earn.afterClose")
    }
}
