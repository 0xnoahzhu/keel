import Foundation

/// Errors thrown when a domain value violates Keel's US stocks, ETFs, and listed options scope or invariants.
public enum DomainScopeError: Error, Sendable, Hashable, Codable, CustomStringConvertible {
    case emptySymbol
    case invalidSymbol(String)
    case unsupportedAssetClass(String)
    case unsupportedCurrency(String)
    case nonUSExchange(String)
    case invalidOptionSpecification(String)
    case indexNotTradable(symbol: String)
    case indexCannotCarryAlert(symbol: String)
    case invalidQuantity(String)
    case invalidPrice(String)
    case invalidPriceIncrement(Double)
    case invalidAccountIdentifier(String)

    public var description: String {
        switch self {
        case .emptySymbol:
            return "Symbol must not be empty."
        case .invalidSymbol(let raw):
            return "Invalid US ticker symbol: \(raw)."
        case .unsupportedAssetClass(let secType):
            return "Unsupported asset class '\(secType)'. Keel supports US stocks, ETFs, and their listed options only."
        case .unsupportedCurrency(let currency):
            return "Unsupported currency '\(currency)'. Keel supports USD only."
        case .nonUSExchange(let exchange):
            return "Unsupported non-US exchange '\(exchange)'. Keel supports US markets only."
        case .invalidOptionSpecification(let reason):
            return "Invalid option contract specification: \(reason)"
        case .indexNotTradable:
            return "An index cannot be traded. Trade its ETF."
        case .indexCannotCarryAlert(let symbol):
            return "Index \(symbol) cannot carry an alert."
        case .invalidQuantity(let reason):
            return "Invalid quantity: \(reason)"
        case .invalidPrice(let reason):
            return "Invalid price: \(reason)"
        case .invalidPriceIncrement(let tick):
            return "Price increment must be finite and positive (got \(tick))."
        case .invalidAccountIdentifier(let reason):
            return "Invalid account identifier: \(reason)"
        }
    }
}

/// Whether the connected IB Gateway session is paper trading or live trading.
public enum AccountMode: String, Sendable, Hashable, Codable, CaseIterable {
    case paper = "PAPER"
    case live = "LIVE"

    /// Infers paper or live mode strictly from an IB account identifier (`GATEWAY-FACTS.md` §Account: paper account numbers start with `D`, never inferred from the port).
    public static func inferred(fromAccountId accountId: String) -> AccountMode {
        let normalized = accountId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return normalized.hasPrefix("D") ? .paper : .live
    }

    /// Validates and normalizes an account identifier, rejecting empty, punctuation-only, whitespace-containing, or email/path strings.
    public static func validateAccountId(_ raw: String) throws(DomainScopeError) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw .invalidAccountIdentifier("Account identifier must not be empty.")
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              trimmed.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }),
              trimmed.count <= 32 else {
            throw .invalidAccountIdentifier("Account identifier contains invalid characters.")
        }
        return trimmed
    }

    /// Produces a redacted token suitable for diagnostic logs without leaking account digits.
    public static func redactAccountId(_ accountId: String) -> String {
        let trimmed = accountId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "[REDACTED]" }
        let letterPrefix = String(
            trimmed.unicodeScalars
                .prefix(while: { CharacterSet.letters.contains($0) })
                .prefix(2)
        ).uppercased()
        guard !letterPrefix.isEmpty else { return "[REDACTED]" }
        return "\(letterPrefix)•••••••"
    }
}

/// IB market data feed classification (`reqMarketDataType` 1..4).
public enum MarketDataFeedKind: String, Sendable, Hashable, Codable, CaseIterable {
    case live
    case frozen
    case delayed
    case delayedFrozen

    public init?(ibMarketDataType: Int) {
        switch ibMarketDataType {
        case 1: self = .live
        case 2: self = .frozen
        case 3: self = .delayed
        case 4: self = .delayedFrozen
        default: return nil
        }
    }

    public var ibMarketDataType: Int {
        switch self {
        case .live: return 1
        case .frozen: return 2
        case .delayed: return 3
        case .delayedFrozen: return 4
        }
    }

    public var isDelayed: Bool {
        self == .delayed || self == .delayedFrozen
    }

    public var isFrozen: Bool {
        self == .frozen || self == .delayedFrozen
    }
}

/// Shared list used identically by the Trade Watchlist and Charts multi-chart sets.
public struct Watchlist: Sendable, Hashable, Codable, Identifiable {
    public static let automaticAllId = "all"
    public static let automaticHeldId = "held"
    public static let automaticWithAlertsId = "alerts"

    public let id: String
    public let name: String
    public let symbols: [String]
    public let isAutomatic: Bool
    public let isHidden: Bool

    public init(
        id: String,
        name: String,
        symbols: [String],
        isAutomatic: Bool = false,
        isHidden: Bool = false
    ) {
        let trimmedId = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        var ordered: [String] = []
        for raw in symbols {
            let normalized = (try? Contract.normalizeUSSymbol(raw)) ?? raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !normalized.isEmpty, seen.insert(normalized).inserted else { continue }
            ordered.append(normalized)
        }
        self.id = trimmedId
        self.name = trimmedName
        self.symbols = ordered
        self.isAutomatic = isAutomatic || Self.isBuiltInAutomaticId(trimmedId)
        self.isHidden = isHidden
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            name: try container.decode(String.self, forKey: .name),
            symbols: try container.decode([String].self, forKey: .symbols),
            isAutomatic: try container.decodeIfPresent(Bool.self, forKey: .isAutomatic) ?? false,
            isHidden: try container.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false
        )
    }

    public var canRename: Bool { !isAutomatic }
    public var canDelete: Bool { !isAutomatic }

    private static func isBuiltInAutomaticId(_ id: String) -> Bool {
        id == automaticAllId || id == automaticHeldId || id == automaticWithAlertsId
    }
}

/// Category of an item in the bell popover and `⇧⌘N` Notifications reading page.
public enum NotificationKind: String, Sendable, Hashable, Codable, CaseIterable {
    case fill = "fill"
    case order = "order"
    case reject = "reject"
    case priceAlert = "price"
    case optionRisk = "opt"
    case connection = "conn"
    case system = "sys"

    public var label: String {
        switch self {
        case .fill: return "Fills"
        case .order: return "Orders"
        case .reject: return "Rejected"
        case .priceAlert: return "Price alerts"
        case .optionRisk: return "Option risk"
        case .connection: return "Connection"
        case .system: return "Keel"
        }
    }

    /// Notices about orders belong to the account of the order; those about prices, the connection and Keel stand in every account.
    public var belongsToAccount: Bool {
        switch self {
        case .fill, .order, .reject, .optionRisk: true
        case .priceAlert, .connection, .system: false
        }
    }
}

/// Key-value detail row inside a notification's reading view.
public struct NotificationFact: Sendable, Hashable, Codable {
    public let label: String
    public let value: String

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

/// The price at which an alert sounded, and the chart it belongs to.
public struct AlertedLevel: Sendable, Hashable, Codable {
    public let price: Double
    /// The option whose own price the alert watched; `nil` for a price of the stock.
    public let optionContract: Contract?
    /// The trade date on which the price was there; `nil` when it is the one of the notice.
    public let tradeDate: TradeDate?

    public init(price: Double, optionContract: Contract? = nil, tradeDate: TradeDate? = nil) {
        self.price = price
        self.optionContract = optionContract
        self.tradeDate = tradeDate
    }
}

/// The order that a notification tells of, with all that its title and its text are written from.
public struct OrderNotice: Sendable, Hashable, Codable {
    public enum News: String, Sendable, Hashable, Codable, CaseIterable {
        case placed, changed, cancelled, expired, changeRefused, rejected, notArrived, answerLost, cancelRefused, message, partsDiffer, unconfirmed, notWrittenDown
        /// The stop of an entry ended with it, and a closing order ended while nobody looked (A106).
        case stopGone, endedUnseen
        /// A stop was cancelled for a closing order that did not leave: the position has none (A109).
        case leftWithoutStop
        /// Remaining working stops cover only a part of the position after a stop went (A220).
        case stopsCoverPart
    }

    public let news: News
    public let draft: OrderDraft
    /// What the order was for when that is not whole shares: an order of another program. A draft has whole ones only.
    public let exactQuantity: Decimal?
    /// The quote of that moment: where a trailing stop stood and what a pegged order followed.
    public let quote: Quote?
    /// Whether the text begins with the whole order as a sentence.
    public let tellsOrder: Bool
    /// What follows it, in English: how the order ended, or what IBKR said.
    public private(set) var detail: String
    /// The protection that a refused closing order had already taken the place of.
    public var cancelledBefore: [OrderDraft]
    /// What IBKR said, in IBKR's words. It stands before `detail`.
    public let brokerWords: String?
    /// The entry whose stop or target this order was: the position that the entry opens stands without it.
    public var entry: OrderDraft?
    /// How much of an order that has ended had filled, when it was a part of it (A106).
    public var filled: Decimal?
    /// IBKR's permanent number of the order: the id of an order is another one after a start.
    public var permId: Int?
    /// The stops that went for this order or with it: the position has none.
    public var stopsGone: [OrderDraft]?
    /// How much of the position the remaining working stops still cover, and how large the position is (A220).
    public var stopsCover: Decimal?
    public var positionSize: Decimal?

    public init(
        _ news: News,
        _ draft: OrderDraft,
        quote: Quote? = nil,
        tellsOrder: Bool = true,
        detail: String = "",
        cancelledBefore: [OrderDraft] = [],
        orderQuantity: Decimal? = nil,
        brokerWords: String? = nil
    ) {
        self.exactQuantity = orderQuantity.flatMap { $0.isWholeShares ? nil : $0 }
        self.brokerWords = brokerWords
        self.news = news
        self.draft = draft
        self.quote = quote
        self.tellsOrder = tellsOrder
        self.detail = detail
        self.cancelledBefore = cancelledBefore
    }

    public var quantity: Decimal { exactQuantity ?? Decimal(draft.quantity) }

    /// The same, when an earlier Keel stored it (`WordsOfBefore`).
    var inWordsOfToday: OrderNotice {
        var notice = self
        notice.detail = WordsOfBefore.text(detail)
        return notice
    }

    /// Whether it says that a position stands without its stop. No switch of the settings is about that.
    public var tellsOfNoStop: Bool {
        news == .leftWithoutStop || news == .stopsCoverPart || news == .stopGone || stopsGone?.isEmpty == false
            || cancelledBefore.contains { $0.side == draft.side && Self.stopTypes.contains($0.orderType.uppercased()) }
    }

    /// Whether a closing order was not sent after others had been cancelled for it.
    public var isClosingNotSent: Bool { news == .notArrived && !cancelledBefore.isEmpty }

    private static let stopTypes: Set<String> = ["STP", "STP LMT", "TRAIL", "TRAIL LIMIT"]

    /// Whether the text comes from here too, and not the title alone.
    public var hasText: Bool { tellsOrder || !detail.isEmpty || !cancelledBefore.isEmpty || brokerWords != nil || entry != nil || filled != nil || stopsGone != nil }
}

extension NotificationItem {
    /// The sign it is drawn with. A position that a failed closing order left without its stop is as red as a refusal, though nothing was
    /// refused.
    public var sign: NotificationKind {
        guard kind == .order, let order,
              order.news == .leftWithoutStop || order.news == .stopsCoverPart || order.isClosingNotSent else { return kind }
        return .reject
    }
}

/// A persisted notification entry retained for up to 90 days.
public struct NotificationItem: Sendable, Hashable, Codable, Identifiable {
    /// The price a notification tells of: where an alert stood when it sounded, what a fill was paid. What becomes of the alert later does
    /// not change it.
    public let alertedLevel: AlertedLevel?
    /// What of it IBKR wrote. It is shown letter for letter in every language.
    public let brokerWrote: BrokerPart?

    public enum BrokerPart: String, Sendable, Hashable, Codable {
        /// The text below a title of Keel's own.
        case body
        /// A bulletin: title and text.
        case all
    }

    public let id: String
    public let timestamp: Date
    public let kind: NotificationKind
    public let symbol: String?
    public let title: String
    public let body: String
    public let lead: String
    public let actionGuidance: String
    public let destination: String
    public let actionLabel: String
    public let facts: [NotificationFact]
    public let needsAction: Bool
    public let isUnread: Bool
    /// The order it tells of. `title` and `body` are its English texts; another language is written from this one.
    public let order: OrderNotice?
    /// When the connection was away, for an entry about that: one entry can stand for several times (`A102`).
    public var interruptions: [DateInterval] = []

    public init(
        id: String,
        timestamp: Date,
        kind: NotificationKind,
        symbol: String? = nil,
        title: String,
        body: String,
        lead: String = "",
        actionGuidance: String = "",
        destination: String = "none",
        actionLabel: String = "",
        facts: [NotificationFact] = [],
        needsAction: Bool = false,
        isUnread: Bool = true,
        alertedLevel: AlertedLevel? = nil,
        order: OrderNotice? = nil,
        brokerWrote: BrokerPart? = nil,
        interruptions: [DateInterval] = []
    ) {
        self.interruptions = interruptions
        self.alertedLevel = alertedLevel
        self.brokerWrote = brokerWrote
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        if let rawSymbol = symbol?.trimmingCharacters(in: .whitespacesAndNewlines), !rawSymbol.isEmpty {
            self.symbol = (try? Contract.normalizeUSSymbol(rawSymbol)) ?? rawSymbol.uppercased()
        } else {
            self.symbol = nil
        }
        // What IBKR wrote stays letter for letter.
        self.title = brokerWrote == nil ? WordsOfBefore.title(title) : title
        self.body = brokerWrote == nil ? WordsOfBefore.text(body) : body
        self.lead = lead
        self.actionGuidance = actionGuidance
        self.destination = destination
        self.actionLabel = actionLabel
        self.facts = facts
        self.needsAction = needsAction
        self.isUnread = isUnread
        self.order = order
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            timestamp: try container.decode(Date.self, forKey: .timestamp),
            kind: try container.decode(NotificationKind.self, forKey: .kind),
            symbol: try container.decodeIfPresent(String.self, forKey: .symbol),
            title: try container.decode(String.self, forKey: .title),
            body: try container.decode(String.self, forKey: .body),
            lead: try container.decodeIfPresent(String.self, forKey: .lead) ?? "",
            actionGuidance: try container.decodeIfPresent(String.self, forKey: .actionGuidance) ?? "",
            destination: try container.decodeIfPresent(String.self, forKey: .destination) ?? "none",
            actionLabel: try container.decodeIfPresent(String.self, forKey: .actionLabel) ?? "",
            facts: try container.decodeIfPresent([NotificationFact].self, forKey: .facts) ?? [],
            needsAction: try container.decodeIfPresent(Bool.self, forKey: .needsAction) ?? false,
            isUnread: try container.decodeIfPresent(Bool.self, forKey: .isUnread) ?? true,
            alertedLevel: try container.decodeIfPresent(AlertedLevel.self, forKey: .alertedLevel),
            // The words of the notification are worth more than the order behind them.
            order: (try? container.decodeIfPresent(OrderNotice.self, forKey: .order))?.inWordsOfToday,
            brokerWrote: try? container.decodeIfPresent(BrokerPart.self, forKey: .brokerWrote),
            interruptions: (try? container.decodeIfPresent([DateInterval].self, forKey: .interruptions)) ?? []
        )
    }

    /// The same entry with another text.
    public func saying(_ newBody: String) -> NotificationItem {
        NotificationItem(
            id: id, timestamp: timestamp, kind: kind, symbol: symbol, title: title, body: newBody, lead: lead, actionGuidance: actionGuidance,
            destination: destination, actionLabel: actionLabel, facts: facts, needsAction: needsAction, isUnread: isUnread,
            alertedLevel: alertedLevel, order: order, brokerWrote: brokerWrote, interruptions: interruptions
        )
    }

    /// The same entry under another id.
    public func named(_ newId: String) -> NotificationItem {
        NotificationItem(
            id: newId, timestamp: timestamp, kind: kind, symbol: symbol, title: title, body: body, lead: lead, actionGuidance: actionGuidance,
            destination: destination, actionLabel: actionLabel, facts: facts, needsAction: needsAction, isUnread: isUnread,
            alertedLevel: alertedLevel, order: order, brokerWrote: brokerWrote, interruptions: interruptions
        )
    }

    /// Returns a lock-safe notification copy omitting symbols, prices, and detail facts while Keel is locked.
    public func redactedForLockedScreen() -> NotificationItem {
        NotificationItem(
            id: id,
            timestamp: timestamp,
            kind: kind,
            symbol: nil,
            title: "Keel · \(kind.label)",
            body: "Unlock Keel to read details.",
            lead: "",
            actionGuidance: "",
            destination: "none",
            actionLabel: "",
            facts: [],
            needsAction: needsAction,
            isUnread: isUnread
        )
    }
}
