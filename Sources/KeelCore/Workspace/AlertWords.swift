import Foundation
import KeelDomain

extension String {
    /// A sign stays on the line of its amount: `"-$500.00"` is never broken after the minus (`A103`).
    var withSignsKept: String {
        ["-$", "+$", "\u{2212}$"].reduce(self) { $0.replacingOccurrences(of: $1, with: "\($1.dropLast())\u{2060}$") }
    }
}

extension Sequence where Element == String {
    /// The parts of what VoiceOver says of a row, joined as the language of the row joins a list: with the comma of a Chinese list as soon
    /// as a part is Chinese, and with a comma and a space otherwise. For views that know their words and not the language.
    public func spokenList() -> String {
        let parts = Array(self)
        let isChinese = parts.contains { $0.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } }
        return parts.joined(separator: isChinese ? "\u{3001}" : ", ")
    }
}

extension EngineText {
    /// `"Mon 4:00 AM ET"`, the moment at which the hours of an alert begin.
    func momentOfHours(_ english: String) -> String {
        (localizer.language == .english && localizer.clock.isDefault) ? english : whenText(english)
    }
}

extension KeelStore {
    /// What New Alert says when the condition is true already (`AlertEvaluator.alreadyTrueText`).
    func alreadyTrueText(subject: AlertSubject, condition: AlertCondition, hours: AlertHoursChoice, context: AlertSubjectContext) -> String? {
        guard let rule = try? AlertRule(
            id: "new", subject: subject, condition: condition, summaryText: "", repeatRule: .onlyOnce, hours: hours, createdAt: clock.now
        ) else { return nil }
        // The candles that the window has read: those of the alerts are asked for when there is one (`A121`).
        let symbol = subject.underlyingSymbol ?? ""
        var bars = [AlertBarSeriesKey(symbol: symbol, interval: .day1): context.dailyBars]
        let isByHour = context.fiveMinuteBars.first?.interval == .hour1
        bars[AlertBarSeriesKey(symbol: symbol, interval: isByHour ? .hour1 : .minute5)] = context.fiveMinuteBars
        return AlertEvaluator.alreadyTrueText(
            for: rule, snapshot: makeCurrentAlertMarketSnapshot(bars: bars), fastMoveWindows: alertEngineState.fastMoveWindows
        )
    }
}

extension KeelStore {
    /// The day of IBKR's `Realized today` when it is not the one of `Filled` and `Cancelled`: between midnight and the regular open, and on
    /// a day without trading, IBKR still reports what was realized before. It is the day of the last fill that realized something, and the
    /// trading day before when Keel knows none. `nil` when a fill of today has realized something, and for zero.
    func dayOfRealizedProfit(_ amount: Double) -> TradeDate? {
        let now = clock.now, wall = EasternWallTime(date: now), today = wall.calendarDate
        guard !replayEngine.isReplaying, abs(amount) >= 0.005,
              wall.minuteOfDay < 9 * 60 + 30 || !SessionSchedule.usEquities.isTradingDay(today),
              !todaysFills.contains(where: { $0.realizedPnL != nil }) else { return nil }
        let last = liveExecutions.filter { $0.realizedPnL != nil }.map(\.timestamp).max()
        return last.map { EasternWallTime(date: $0).calendarDate } ?? SessionSchedule.usEquities.previousTradingDay(before: today)
    }
}

/// A bulletin of IBKR in the list, in the bell and in the notice of macOS: under the name of IBKR, its sentence once (`A103`).
enum BulletinNotice {
    static let title = "Bulletin from IBKR"
    private static let prefix = "bul-"

    static func isBulletin(_ item: NotificationItem) -> Bool { item.id.hasPrefix(prefix) }

    static func item(for bulletin: ExchangeBulletin) -> NotificationItem {
        let text = bulletin.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let head = bulletin.title.trimmingCharacters(in: .whitespacesAndNewlines)
        // The Gateway sends no title: Keel's is the beginning of the text, or the exchange.
        let isOfText = head.isEmpty || head == bulletin.originatingExchange
            || text.hasPrefix(head.trimmingCharacters(in: CharacterSet(charactersIn: ".\u{2026}")))
        let hasTitle = !isOfText && !text.isEmpty
        return NotificationItem(
            id: "\(prefix)\(bulletin.id)", timestamp: bulletin.timestamp, kind: .system,
            title: hasTitle ? head : title, body: text.isEmpty ? head : text, isUnread: true, brokerWrote: hasTitle ? .all : .body
        )
    }

    /// What a row says: the sentence itself, for the kind beside it names IBKR. `nil` for one with a title of its own.
    static func sentence(of item: NotificationItem) -> String? {
        isBulletin(item) && item.title == title && !item.body.isEmpty ? item.body : nil
    }

    /// The title and the text for macOS, where no kind stands beside them.
    static func macOSWords(of item: NotificationItem, localizer: Localizer) -> (title: String, body: String)? {
        guard isBulletin(item) else { return nil }
        let isNamed = item.title == title
        return (localizer.string("notifications.text.bulletin"), isNamed ? item.body : "\(item.title)\n\(item.body)")
    }
}
