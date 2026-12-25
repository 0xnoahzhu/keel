import Foundation
import KeelDomain

// The words for a price that stands still, the same in every place that shows one (`PLAN.md` `A98`).

extension Localizer {
    /// "10:48 AM ET", and with its day when that is not today.
    public func standingTime(_ since: Date, now: Date) -> String {
        let then = EasternWallTime(date: since)
        let time = format("ticket.when.time", KeelFormat.timeOfDay(minute: then.minuteOfDay))
        guard then.calendarDate != EasternWallTime(date: now).calendarDate else { return time }
        let day = WorkspaceDayNames(language: language).translated(then.calendarDate.shortLabel)
        return language == .simplifiedChinese ? "\(day)\(time)" : "\(day), \(time)"
    }

    /// The whole sentence, for the help tag and for VoiceOver: since when, and why.
    public func standingHelp(_ standing: QuoteStanding, now: Date) -> String {
        let reason = string("standing.reason.\(standing.reason.rawValue)")
        return standing.since.map { format("standing.help", standingTime($0, now: now), reason) } ?? format("standing.helpNoTime", reason)
    }

    /// "Frozen since 10:48 AM ET", or "Frozen" where no time is known (`A140`: the one formatter used everywhere).
    public func frozenSince(_ since: Date?, now: Date) -> String {
        since.map { format("phrase.frozenSince", standingTime($0, now: now)) } ?? string("phrase.frozen")
    }

    /// The few words of a mark: "Frozen since 10:48 AM ET", or "Frozen" where no time is known.
    public func standingMark(_ standing: QuoteStanding, now: Date) -> String {
        frozenSince(standing.since, now: now)
    }
}

// The words for a stock that has not traded today: its price is the close of the last trading day, and there is no change (`A116`).
extension Localizer {
    /// "Close —": what stands beside such a price in the place of the change; `nil` for a quote with a trade.
    public func closeInPlaceOfChange(_ quote: Quote?) -> String? {
        quote?.closeWithoutTrade.map { _ in "\(string("quote.close")) \(KeelFormat.emDash)" }
    }

    /// The same as a sentence, for the help tag.
    public func closeHelp(_ quote: Quote?, symbol: String) -> String? {
        quote?.closeWithoutTrade.map { format("quote.close.help", symbol, KeelFormat.price($0)) }
    }
}

extension KeelStore {
    /// Why this price stands still, as a sentence; `nil` for a live one, for none, and while a past day is replayed.
    public func standingHelp(_ quote: Quote?) -> String? {
        guard !replayEngine.isReplaying, let standing = quote?.standstill else { return nil }
        return localizer.standingHelp(standing, now: clock.now)
    }

    /// The same of a position's own price.
    func standingHelp(of row: PositionRow) -> String? { standingHelp(quote(for: row.contract)) }

    /// What is reckoned from the prices of these positions stands still when all of them do: since the last one stopped.
    func standingOfAll(_ rows: [PositionRow]) -> QuoteStanding? {
        guard !replayEngine.isReplaying else { return nil }
        let quotes = rows.compactMap { quote(for: $0.contract) }.filter(\.hasPrice)
        let standing = quotes.compactMap(\.standstill)
        guard !standing.isEmpty, standing.count == quotes.count else { return nil }
        return standing.max { ($0.since ?? .distantPast) < ($1.since ?? .distantPast) }
    }

    /// Of the symbol on show: without a connection nothing is live, whatever is known of its price.
    public var shownPriceStanding: QuoteStanding? {
        guard !replayEngine.isReplaying else { return nil }
        if let quote = equityOrIndexQuote(forSymbol: navigation.activeSymbol), quote.hasPrice, let standing = quote.standstill { return standing }
        return connectionState.isConnected ? nil : QuoteStanding(since: lastDisconnectedAt, reason: isOnlyIBKRAway ? .servers : .connection)
    }
}
