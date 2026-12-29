import Foundation
import KeelDomain

// MARK: - What the Preview of a Notification Says (A108)

/// The words of one notification in the user's language, for its preview. They come from where the bell and the page `Notifications` have
/// theirs (`EngineText`), and what happened comes from the order behind it, never from its category.
struct PeekNoticeWords: Sendable {
    let title: String
    let body: String
    let lead: String
    let guidance: String
    let facts: [NotificationFact]
    /// The title in few words, for the large line when the whole title does not fit there.
    let shortTitle: String
    /// The key of what stands on the mark on the chart: `Placed %@`, `Not changed %@`.
    let markKey: String

    init(_ item: NotificationItem, engine: EngineText) {
        title = engine.title(of: item)
        body = engine.body(of: item)
        lead = item.lead.isEmpty ? "" : engine.lead(of: item)
        guidance = item.actionGuidance.isEmpty ? "" : engine.guidance(of: item)
        facts = item.facts.map(engine.at(item.timestamp).fact)
        let localizer = engine.localizer
        if let order = item.order {
            shortTitle = localizer.string("peek.notice.short.\(order.news.rawValue)")
            markKey = switch order.news {
            case .placed: "peek.fact.w.placedN"
            case .rejected: "peek.fact.n.rejectedAt"
            default: "peek.notice.mark.\(order.news.rawValue)"
            }
            return
        }
        let titleKey = EngineText.titleKey(of: item)
        shortTitle = titleKey.flatMap { Self.shortTitles[$0] }.map { localizer.string($0) }
            ?? Self.kindTitles[item.kind].map { localizer.string($0) }
            ?? (title.components(separatedBy: " \u{00B7} ").first ?? title)
        markKey = switch item.kind {
        case .fill: item.title.hasPrefix("Sold ") ? "peek.fact.o.soldTime" : "peek.fact.o.boughtTime"
        case .priceAlert: "peek.fact.x.triggeredAt"
        case .reject: "peek.fact.n.rejectedAt"
        case .connection: EngineText.isBackSince(item) ? "peek.notice.mark.restored" : "peek.fact.x.lostAt"
        case .system where titleKey.map(EngineText.restartTitleKeys.contains) == true: "peek.fact.x.restartAt"
        case .order, .optionRisk, .system: "peek.fact.x.noticedAt"
        }
    }

    /// The large words: the first part of the title when it fits into `limit` characters, else the short title, cut when even that is too long.
    func answer(fitting limit: Int) -> (text: String, isWholeTitle: Bool) {
        let first = title.components(separatedBy: " \u{00B7} ").first ?? title
        guard first.count > limit else { return (first, true) }
        return (Self.cut(shortTitle, to: limit), false)
    }

    static func cut(_ text: String, to limit: Int) -> String {
        guard text.count > limit, limit > 1 else { return text }
        let head = text.prefix(limit - 1)
        // English is cut between two words, Chinese anywhere.
        let end = head.lastIndex(of: " ").map { head[..<$0] }
        let words = end.map { $0.count * 2 > limit ? $0 : head } ?? head
        return words.trimmingCharacters(in: .whitespaces) + "\u{2026}"
    }

    /// Titles of Keel's own that are longer than the large line, by the text they are made from.
    static let shortTitles: [String: String] = [
        "notifications.text.belowZero": "peek.notice.short.belowZero",
        "notifications.text.noLine": "peek.notice.short.noLine",
        "notifications.text.files": "peek.notice.short.files",
        "notifications.text.restarted": "peek.notice.short.restarted",
        "notifications.fact.sample.restart": "peek.notice.short.restarted",
        "notifications.text.lost": "peek.fact.n.connectionLost",
        "notifications.text.lostFor": "peek.fact.n.connectionLost",
        "notifications.text.lostTimes": "peek.fact.n.connectionLost",
        "notifications.text.serversLost": "peek.fact.n.connectionLost",
        "notifications.text.serversLostFor": "peek.fact.n.connectionLost",
        "notifications.text.serversLostTimes": "peek.fact.n.connectionLost",
        "notifications.fact.exerciseLost": "peek.notice.short.unconfirmed",
        "notifications.fact.lapseLost": "peek.notice.short.unconfirmed",
        "notifications.fact.exerciseSent": "peek.notice.short.exerciseSent",
        "notifications.fact.lapseSent": "peek.notice.short.exerciseSent",
        "notifications.fact.exerciseWords": "peek.notice.short.message",
        "notifications.fact.lapseWords": "peek.notice.short.message"
    ]

    /// Where the category alone is true whatever happened. An order, a connection and a notice of Keel are not among them.
    static let kindTitles: [NotificationKind: String] = [
        .fill: "notifications.kind.fill",
        .priceAlert: "notifications.kind.price",
        .optionRisk: "notifications.kind.opt"
    ]
}

extension NotificationItem {
    /// The price of the stock itself that the notice tells of. The premium of an option, a percentage and a volume are none.
    var stockLevel: Double? {
        switch kind {
        case .fill, .priceAlert:
            return alertedLevel.flatMap { $0.optionContract == nil ? $0.price : nil }
        case .order:
            guard let order, !order.draft.isCombo, order.draft.contract.kind != .option else { return nil }
            // An order that is gone or never came stands nowhere.
            switch order.news {
            case .cancelled, .expired, .endedUnseen, .stopGone, .leftWithoutStop, .stopsCoverPart, .notArrived, .rejected: return nil
            default: break
            }
            switch order.draft.orderType.uppercased() {
            case "LMT": return order.draft.limitPrice
            case "STP", "STP LMT": return order.draft.stopPrice
            default: return nil
            }
        case .optionRisk:
            // The strike, from the fact "Position": "Short 2 \u{00B7} TSLA Dec 18 340 P".
            let parts = (facts.first { $0.label == "Position" }?.value ?? "").split(separator: " ").map(String.init)
            guard parts.count >= 2, let right = parts.last, ["P", "C", "Put", "Call"].contains(right) else { return nil }
            return Double(parts[parts.count - 2].replacingOccurrences(of: ",", with: ""))
        case .reject, .connection, .system:
            return nil
        }
    }

    /// The stop on shares that IBKR refused: its preview shows how far it was from the price.
    var refusedStop: (side: String, quantity: Int, stopPrice: Double)? {
        guard kind == .reject, let order, order.news == .rejected, !order.draft.isCombo, order.draft.contract.kind != .option,
              ["STP", "STP LMT"].contains(order.draft.orderType.uppercased()), let price = order.draft.stopPrice, price > 0 else { return nil }
        return (order.draft.side.label, order.draft.quantity, price)
    }

    /// What IBKR said about it, in its own words, with the number of the error when the notice has it.
    func refusal(in engine: EngineText) -> (code: String?, words: String) {
        let phrases = TradingPhrases(localizer: engine.localizer, today: engine.today)
        if let fact = facts.first(where: { $0.label == "IBKR said" })?.value {
            let parts = fact.components(separatedBy: " \u{00B7} ")
            guard parts.count > 1 else { return (nil, phrases.reason(fact)) }
            return (parts[0], phrases.reason(parts.dropFirst().joined(separator: " \u{00B7} ")))
        }
        let said = order?.brokerWords ?? order?.detail ?? ""
        let words = said.hasPrefix("IBKR: ") ? String(said.dropFirst(6)) : said
        return (nil, words.isEmpty ? engine.body(of: self) : phrases.reason(words))
    }
}
