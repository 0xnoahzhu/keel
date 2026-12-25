import Foundation

/// Instrument categories permitted inside Keel: US stocks, US ETFs, their listed US equity options, and read-only US market indices.
public enum AssetKind: String, Sendable, Hashable, Codable, CaseIterable {
    case stock
    case etf
    case option
    case index

    /// Indices are read-only context and never carry orders.
    public var isTradable: Bool {
        self != .index
    }

    /// Indices never appear as held positions.
    public var canHoldPosition: Bool {
        self != .index
    }

    /// Indices cannot carry price or indicator alerts.
    public var canCarryAlert: Bool {
        self != .index
    }

    /// Indices do not have an order book.
    public var hasOrderBook: Bool {
        self != .index
    }

    /// IB wire `secType` string for this asset kind (`STK` for both stocks and ETFs).
    public var ibSecType: String {
        switch self {
        case .stock, .etf:
            return "STK"
        case .option:
            return "OPT"
        case .index:
            return "IND"
        }
    }

    /// Maps IB `secType` and `ContractDetails.stockType` into `AssetKind`, rejecting out-of-scope products.
    public static func fromIB(secType: String, stockType: String? = nil) throws(DomainScopeError) -> AssetKind {
        let normalizedSecType = secType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let normalizedStockType = stockType?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch normalizedSecType {
        case "STK":
            if normalizedStockType == "ETF" {
                return .etf
            }
            return .stock
        case "ETF":
            return .etf
        case "OPT":
            return .option
        case "IND":
            return .index
        default:
            throw .unsupportedAssetClass(normalizedSecType.isEmpty ? secType : normalizedSecType)
        }
    }
}

/// Option contract right (Call or Put).
public enum OptionRight: String, Sendable, Hashable, Codable, CaseIterable {
    case call = "C"
    case put = "P"

    public init?(parsing raw: String) {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "C", "CALL":
            self = .call
        case "P", "PUT":
            self = .put
        default:
            return nil
        }
    }

    public var label: String {
        switch self {
        case .call: return "Call"
        case .put: return "Put"
        }
    }

    public var shortCode: String { rawValue }
}

/// What an option turns into when it is exercised or expires in the money: shares that change hands, or money.
public enum OptionSettlement: String, Sendable, Hashable, Codable, CaseIterable {
    case delivery
    case cash

    /// Reads the broker's word for it. `nil` when it says nothing or something Keel does not know.
    public init?(brokerText: String?) {
        let text = brokerText?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if text == "c" || text.contains("cash") {
            self = .cash
        } else if text == "p" || text == "d" || text.contains("physical") || text.contains("deliver") {
            self = .delivery
        } else {
            return nil
        }
    }
}

/// Option-specific contract attributes required when `Contract.kind == .option`.
public struct OptionSpec: Sendable, Hashable, Codable {
    private static let monthAbbreviations = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun",
        "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"
    ]

    /// Eight-digit expiration date in `YYYYMMDD` format (e.g. `"20261218"`).
    public let expiry: String
    /// Strike price per share in USD.
    public let strike: Double
    /// Call or Put right.
    public let right: OptionRight
    /// Shares per contract (100 for standard US equity options).
    public let multiplier: Int
    /// Optional IB trading class when non-standard or distinguished from underlying symbol.
    public let tradingClass: String?
    /// Delivery of shares or cash, when the broker said which.
    public let settlement: OptionSettlement?

    public init(
        expiry: String,
        strike: Double,
        right: OptionRight,
        multiplier: Int = 100,
        tradingClass: String? = nil,
        settlement: OptionSettlement? = nil
    ) throws(DomainScopeError) {
        let normalizedExpiry = try Self.normalizeExpiry(expiry)
        guard strike.isFinite, strike > 0 else {
            throw .invalidOptionSpecification("Strike must be finite and greater than zero (got \(strike)).")
        }
        guard multiplier > 0 else {
            throw .invalidOptionSpecification("Multiplier must be greater than zero (got \(multiplier)).")
        }
        let trimmedClass = tradingClass?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.expiry = normalizedExpiry
        self.strike = strike
        self.right = right
        self.multiplier = multiplier
        self.tradingClass = (trimmedClass?.isEmpty == true) ? nil : trimmedClass?.uppercased()
        self.settlement = settlement
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let expiry = try container.decode(String.self, forKey: .expiry)
        let strike = try container.decode(Double.self, forKey: .strike)
        let right = try container.decode(OptionRight.self, forKey: .right)
        let multiplier = try container.decode(Int.self, forKey: .multiplier)
        let tradingClass = try container.decodeIfPresent(String.self, forKey: .tradingClass)
        try self.init(
            expiry: expiry,
            strike: strike,
            right: right,
            multiplier: multiplier,
            tradingClass: tradingClass,
            settlement: try container.decodeIfPresent(OptionSettlement.self, forKey: .settlement)
        )
    }

    /// Short expiration label such as `"Dec 18"`.
    public var shortExpiryLabel: String {
        guard let parts = parsedExpiryComponents else { return expiry }
        return "\(Self.monthAbbreviations[parts.month - 1]) \(parts.day)"
    }

    /// Long expiration label such as `"Dec 18 2026"`.
    public var longExpiryLabel: String {
        guard let parts = parsedExpiryComponents else { return expiry }
        return "\(Self.monthAbbreviations[parts.month - 1]) \(parts.day) \(parts.year)"
    }

    /// Formatted strike omitting `.00` for whole-dollar strikes and retaining significant decimals up to 4 places (e.g. `340`, `182.5`, or `182.125`).
    public var strikeLabel: String {
        let formatted = KeelFormat.decimal(strike, decimals: 4).replacingOccurrences(of: ",", with: "")
        guard formatted.contains(".") else { return formatted }
        var trimmed = formatted
        while trimmed.hasSuffix("0") {
            trimmed.removeLast()
        }
        if trimmed.hasSuffix(".") {
            trimmed.removeLast()
        }
        return trimmed
    }

    /// The strike as an order names it: whole, or with the cents (`340`, `182.50`, `182.125`).
    public var strikeInFull: String {
        let label = strikeLabel
        return label.split(separator: ".").last?.count == 1 && label.contains(".") ? label + "0" : label
    }

    private var parsedExpiryComponents: (year: Int, month: Int, day: Int)? {
        guard expiry.count == 8,
              let year = Int(expiry.prefix(4)),
              let month = Int(expiry.dropFirst(4).prefix(2)),
              let day = Int(expiry.suffix(2)),
              (1...12).contains(month) else {
            return nil
        }
        return (year, month, day)
    }

    /// Fast check for an already-validated 8-digit `YYYYMMDD` expiration string.
    package static func isAlreadyNormalizedExpiry(_ raw: String) -> Bool {
        let utf8 = raw.utf8
        guard utf8.count == 8 else { return false }
        var year = 0
        var month = 0
        var day = 0
        var idx = 0
        for byte in utf8 {
            guard byte >= 48 && byte <= 57 else { return false }
            let digit = Int(byte - 48)
            if idx < 4 {
                year = year * 10 + digit
            } else if idx < 6 {
                month = month * 10 + digit
            } else {
                day = day * 10 + digit
            }
            idx += 1
        }
        return (1990...2100).contains(year)
            && (1...12).contains(month)
            && (1...Self.daysInMonth(month: month, year: year)).contains(day)
    }

    /// Normalizes IB expiration strings (`"20261218"` or `"20261218 16:00:00 US/Eastern"`) to validated `"YYYYMMDD"`.
    public static func normalizeExpiry(_ raw: String) throws(DomainScopeError) -> String {
        if isAlreadyNormalizedExpiry(raw) {
            return raw
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let dateToken = trimmed.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        guard dateToken.utf8.count == 8, dateToken.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) else {
            throw .invalidOptionSpecification("Expiry must begin with YYYYMMDD (got '\(raw)').")
        }
        guard isAlreadyNormalizedExpiry(dateToken) else {
            throw .invalidOptionSpecification("Expiry '\(dateToken)' is not a valid calendar date.")
        }
        return dateToken
    }

    private static func daysInMonth(month: Int, year: Int) -> Int {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12:
            return 31
        case 4, 6, 9, 11:
            return 30
        case 2:
            let isLeap = (year.isMultiple(of: 4) && !year.isMultiple(of: 100)) || year.isMultiple(of: 400)
            return isLeap ? 29 : 28
        default:
            return 0
        }
    }
}

/// Estimated dividend facts from IB generic tick 456 (`tickString` 59).
public struct DividendInfo: Sendable, Hashable, Codable {
    public let trailingTwelveMonths: Double
    public let nextTwelveMonths: Double
    public let nextExDate: String
    public let nextExTradeDate: TradeDate?
    public let nextAmount: Double

    public init(
        trailingTwelveMonths: Double,
        nextTwelveMonths: Double,
        nextExDate: String,
        nextExTradeDate: TradeDate? = nil,
        nextAmount: Double
    ) {
        self.trailingTwelveMonths = trailingTwelveMonths
        self.nextTwelveMonths = nextTwelveMonths
        self.nextExDate = nextExDate
        self.nextExTradeDate = nextExTradeDate ?? KeelLabelRawParser.parseTradeDate(from: nextExDate)
        self.nextAmount = nextAmount
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            trailingTwelveMonths: try container.decode(Double.self, forKey: .trailingTwelveMonths),
            nextTwelveMonths: try container.decode(Double.self, forKey: .nextTwelveMonths),
            nextExDate: try container.decode(String.self, forKey: .nextExDate),
            nextExTradeDate: try container.decodeIfPresent(TradeDate.self, forKey: .nextExTradeDate),
            nextAmount: try container.decode(Double.self, forKey: .nextAmount)
        )
    }
}

/// Timing of an estimated earnings announcement relative to the regular US session.
public enum EarningsTiming: String, Sendable, Hashable, Codable, CaseIterable {
    case beforeOpen = "before open"
    case afterClose = "after close"
}

/// Estimated earnings date entry for a US stock.
public struct EarningsEstimate: Sendable, Hashable, Codable {
    public let tradeDate: TradeDate?
    public let dateLabel: String
    public let shortLabel: String
    public let daysToEarnings: Int
    /// Missing when only the day is known.
    public let timing: EarningsTiming?
    public let isEstimated: Bool

    public init(
        tradeDate: TradeDate? = nil,
        dateLabel: String,
        shortLabel: String,
        daysToEarnings: Int,
        timing: EarningsTiming?,
        isEstimated: Bool = true
    ) {
        self.tradeDate = tradeDate
            ?? KeelLabelRawParser.parseTradeDate(from: dateLabel)
            ?? KeelLabelRawParser.parseTradeDate(from: shortLabel)
        self.dateLabel = dateLabel
        self.shortLabel = shortLabel
        self.daysToEarnings = daysToEarnings
        self.timing = timing
        self.isEstimated = isEstimated
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            tradeDate: try container.decodeIfPresent(TradeDate.self, forKey: .tradeDate),
            dateLabel: try container.decode(String.self, forKey: .dateLabel),
            shortLabel: try container.decode(String.self, forKey: .shortLabel),
            daysToEarnings: try container.decode(Int.self, forKey: .daysToEarnings),
            timing: try container.decodeIfPresent(EarningsTiming.self, forKey: .timing),
            isEstimated: try container.decodeIfPresent(Bool.self, forKey: .isEstimated) ?? true
        )
    }
}

/// One tier of an IB `MarketRule` price-increment table.
public struct PriceIncrementBand: Sendable, Hashable, Codable {
    public let lowEdge: Double
    public let increment: Double

    public init(lowEdge: Double, increment: Double) throws(DomainScopeError) {
        guard lowEdge.isFinite,
              lowEdge >= 0,
              lowEdge < Double.greatestFiniteMagnitude / 2,
              increment.isFinite,
              increment > 0,
              increment < Double.greatestFiniteMagnitude / 2 else {
            throw .invalidPriceIncrement(increment)
        }
        self.lowEdge = lowEdge
        self.increment = increment
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            lowEdge: try container.decode(Double.self, forKey: .lowEdge),
            increment: try container.decode(Double.self, forKey: .increment)
        )
    }
}

/// IB `MarketRule` table mapping price tiers to valid tick increments.
public struct PriceIncrementRule: Sendable, Hashable, Codable {
    public let ruleId: Int
    public let bands: [PriceIncrementBand]

    public init(ruleId: Int, bands: [PriceIncrementBand]) throws(DomainScopeError) {
        guard !bands.isEmpty else {
            throw .invalidPriceIncrement(0)
        }
        self.ruleId = ruleId
        self.bands = bands.sorted { $0.lowEdge < $1.lowEdge }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            ruleId: try container.decode(Int.self, forKey: .ruleId),
            bands: try container.decode([PriceIncrementBand].self, forKey: .bands)
        )
    }

    public func increment(forPrice price: Double) -> Double {
        let magnitude = abs(price)
        var chosen = bands[0].increment
        for band in bands where magnitude >= band.lowEdge - 1e-9 {
            chosen = band.increment
        }
        return chosen
    }

    public func snap(_ price: Double) -> Double {
        guard price.isFinite else { return price }
        let step = increment(forPrice: price)
        let snapped = OrderPriceGrid.snap(price, increment: step)
        let postStep = increment(forPrice: snapped)
        if postStep != step {
            return OrderPriceGrid.snap(snapped, increment: postStep)
        }
        return snapped
    }
}

/// Immutable US instrument contract enforcing Keel's scope (US stocks, US ETFs, their listed options, and read-only US indices in USD).
public struct Contract: Sendable, Hashable, Codable, Identifiable {
    private static let pennyPilotOptionRoots: Set<String> = ["SPY", "QQQ", "IWM"]

    private static let knownReadOnlyIndexRoots: Set<String> = [
        "SPX", "SPXW", "NDX", "NDXP", "RUT", "RUTW", "VIX", "VIXW",
        "DJX", "OEX", "XSP", "TICK-NYSE", "TRIN-NYSE", "AD-NYSE", "VOL-NYSE"
    ]

    private static let knownNonUSExchanges: Set<String> = [
        "AEB", "ASX", "BM", "BVME", "EBS", "FWB", "HKFE", "IBIS", "KSE", "KRX",
        "LSE", "LSEETF", "MEXI", "NSE", "OSE.JPN", "SBF", "SEHK", "SGX", "SNFE",
        "SWB", "TSE", "TSEJ", "TSX", "VENTURE", "VSE"
    ]

    public let conId: Int?
    public let symbol: String
    public let name: String?
    public let kind: AssetKind
    public let currency: String
    public let exchange: String
    public let primaryExchange: String?
    public let option: OptionSpec?
    public let minTick: Double
    public let marketRuleIds: [Int]
    public let tradingHours: String?
    public let liquidHours: String?
    public let supportedOrderTypes: [String]
    public let industry: String?
    public let category: String?
    public let subcategory: String?
    public internal(set) var dividend: DividendInfo?
    public internal(set) var earnings: EarningsEstimate?
    public let proxyETFSymbol: String?
    /// Local symbol, class, stock type and last hour, as soon as the details of the contract have come (`A123`).
    public internal(set) var particulars: ContractParticulars?

    public init(
        conId: Int? = nil,
        symbol: String,
        name: String? = nil,
        kind: AssetKind,
        currency: String = "USD",
        exchange: String? = nil,
        primaryExchange: String? = nil,
        option: OptionSpec? = nil,
        minTick: Double = 0.01,
        marketRuleIds: [Int] = [],
        tradingHours: String? = nil,
        liquidHours: String? = nil,
        supportedOrderTypes: [String] = [],
        industry: String? = nil,
        category: String? = nil,
        subcategory: String? = nil,
        dividend: DividendInfo? = nil,
        earnings: EarningsEstimate? = nil,
        proxyETFSymbol: String? = nil
    ) throws(DomainScopeError) {
        let normalizedSymbol = try Self.normalizeUSSymbol(symbol)
        let normalizedCurrency = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard normalizedCurrency == "USD" else {
            throw .unsupportedCurrency(normalizedCurrency.isEmpty ? currency : normalizedCurrency)
        }
        guard minTick.isFinite, minTick > 0 else {
            throw .invalidPriceIncrement(minTick)
        }

        let resolvedExchange = try Self.validateExchange(
            exchange ?? (kind == .index ? "CBOE" : "SMART"),
            allowEmpty: false
        ) ?? "SMART"
        let resolvedPrimaryExchange = try Self.validateExchange(primaryExchange, allowEmpty: true)

        switch kind {
        case .option:
            guard let option else {
                throw .invalidOptionSpecification("An option contract requires expiry, strike, and right.")
            }
            if Self.knownReadOnlyIndexRoots.contains(normalizedSymbol)
                || (option.tradingClass.map { Self.knownReadOnlyIndexRoots.contains($0) } == true) {
                throw .indexNotTradable(symbol: normalizedSymbol)
            }
        case .stock, .etf, .index:
            if option != nil {
                throw .invalidOptionSpecification("A \(kind.rawValue) contract must not carry option expiry/strike/right.")
            }
        }

        let normalizedProxy: String?
        if let proxyETFSymbol, !proxyETFSymbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            normalizedProxy = try Self.normalizeUSSymbol(proxyETFSymbol)
        } else {
            normalizedProxy = nil
        }

        self.conId = conId
        self.symbol = normalizedSymbol
        self.name = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.kind = kind
        self.currency = "USD"
        self.exchange = resolvedExchange
        self.primaryExchange = resolvedPrimaryExchange
        self.option = option
        self.minTick = minTick
        self.marketRuleIds = marketRuleIds
        self.tradingHours = tradingHours
        self.liquidHours = liquidHours
        self.supportedOrderTypes = supportedOrderTypes
        self.industry = industry
        self.category = category
        self.subcategory = subcategory
        self.dividend = dividend
        self.earnings = (kind == .stock) ? earnings : nil
        self.proxyETFSymbol = normalizedProxy
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            conId: try container.decodeIfPresent(Int.self, forKey: .conId),
            symbol: try container.decode(String.self, forKey: .symbol),
            name: try container.decodeIfPresent(String.self, forKey: .name),
            kind: try container.decode(AssetKind.self, forKey: .kind),
            currency: try container.decode(String.self, forKey: .currency),
            exchange: try container.decodeIfPresent(String.self, forKey: .exchange),
            primaryExchange: try container.decodeIfPresent(String.self, forKey: .primaryExchange),
            option: try container.decodeIfPresent(OptionSpec.self, forKey: .option),
            minTick: try container.decodeIfPresent(Double.self, forKey: .minTick) ?? 0.01,
            marketRuleIds: try container.decodeIfPresent([Int].self, forKey: .marketRuleIds) ?? [],
            tradingHours: try container.decodeIfPresent(String.self, forKey: .tradingHours),
            liquidHours: try container.decodeIfPresent(String.self, forKey: .liquidHours),
            supportedOrderTypes: try container.decodeIfPresent([String].self, forKey: .supportedOrderTypes) ?? [],
            industry: try container.decodeIfPresent(String.self, forKey: .industry),
            category: try container.decodeIfPresent(String.self, forKey: .category),
            subcategory: try container.decodeIfPresent(String.self, forKey: .subcategory),
            dividend: try container.decodeIfPresent(DividendInfo.self, forKey: .dividend),
            earnings: try container.decodeIfPresent(EarningsEstimate.self, forKey: .earnings),
            proxyETFSymbol: try container.decodeIfPresent(String.self, forKey: .proxyETFSymbol)
        )
        particulars = try container.decodeIfPresent(ContractParticulars.self, forKey: .particulars)
    }

    /// Stable canonical identifier usable across collections and storage keys.
    ///
    /// An option that a corporate action has adjusted shares symbol, expiration, strike and right with the standard one: its
    /// trading class (`AAPL1`) and its shares per contract tell them apart, and stand in the id only then.
    public var id: String {
        guard let option else {
            return "\(kind.rawValue):\(symbol)"
        }
        var id = "\(symbol)-\(option.expiry)-\(option.strikeLabel)-\(option.right.shortCode)"
        if let tradingClass = option.tradingClass, tradingClass != symbol, tradingClass != symbol.filter({ $0 != " " }) {
            id += "-\(tradingClass)"
        }
        if option.multiplier != 100 {
            id += "-m\(option.multiplier)"
        }
        return id
    }

    /// Whether this is the `id` of an option: those of stocks, ETFs and indices begin with their kind (`"stock:NVDA"`).
    package static func isOptionId(_ id: String) -> Bool {
        !id.contains(":")
    }

    public var isTradable: Bool { kind.isTradable }
    public var canHoldPosition: Bool { kind.canHoldPosition }
    public var canCarryAlert: Bool { kind.canCarryAlert }
    public var multiplier: Int { option?.multiplier ?? 1 }

    /// Short human-readable label (e.g. `"NVDA"` or `"TSLA Dec 18 340 P"`).
    public var displayLabel: String {
        guard let option else { return symbol }
        return "\(symbol) \(option.shortExpiryLabel) \(option.strikeLabel) \(option.right.shortCode)"
    }

    /// Long human-readable label (e.g. `"TSLA Dec 18 2026 340 Put"`).
    public var longDisplayLabel: String {
        guard let option else { return name.map { "\(symbol) · \($0)" } ?? symbol }
        return "\(symbol) \(option.longExpiryLabel) \(option.strikeLabel) \(option.right.label)"
    }

    /// Default tick step when IB's `MarketRule` table has not arrived yet.
    public func defaultPriceIncrement(forPrice price: Double) -> Double {
        guard kind == .option else { return minTick }
        if Self.pennyPilotOptionRoots.contains(symbol) || abs(price) < 3.0 {
            return 0.01
        }
        return 0.05
    }

    /// Convenience factory for a US common stock or ADR.
    public static func stock(
        _ symbol: String,
        conId: Int? = nil,
        name: String? = nil,
        exchange: String = "SMART",
        primaryExchange: String = "NASDAQ",
        currency: String = "USD",
        minTick: Double = 0.01,
        tradingHours: String? = nil,
        liquidHours: String? = nil,
        dividend: DividendInfo? = nil,
        earnings: EarningsEstimate? = nil
    ) throws(DomainScopeError) -> Contract {
        try Contract(
            conId: conId,
            symbol: symbol,
            name: name,
            kind: .stock,
            currency: currency,
            exchange: exchange,
            primaryExchange: primaryExchange,
            minTick: minTick,
            tradingHours: tradingHours,
            liquidHours: liquidHours,
            dividend: dividend,
            earnings: earnings
        )
    }

    /// Convenience factory for a US-listed ETF.
    public static func etf(
        _ symbol: String,
        conId: Int? = nil,
        name: String? = nil,
        exchange: String = "SMART",
        primaryExchange: String = "ARCA",
        currency: String = "USD",
        minTick: Double = 0.01,
        tradingHours: String? = nil,
        liquidHours: String? = nil,
        dividend: DividendInfo? = nil
    ) throws(DomainScopeError) -> Contract {
        try Contract(
            conId: conId,
            symbol: symbol,
            name: name,
            kind: .etf,
            currency: currency,
            exchange: exchange,
            primaryExchange: primaryExchange,
            minTick: minTick,
            tradingHours: tradingHours,
            liquidHours: liquidHours,
            dividend: dividend
        )
    }

    /// Convenience factory for a listed US equity/ETF option.
    public static func option(
        underlying: String,
        expiry: String,
        strike: Double,
        right: OptionRight,
        multiplier: Int = 100,
        conId: Int? = nil,
        exchange: String = "SMART",
        tradingClass: String? = nil,
        currency: String = "USD",
        minTick: Double = 0.01,
        tradingHours: String? = nil,
        liquidHours: String? = nil
    ) throws(DomainScopeError) -> Contract {
        let spec = try OptionSpec(
            expiry: expiry,
            strike: strike,
            right: right,
            multiplier: multiplier,
            tradingClass: tradingClass
        )
        return try Contract(
            conId: conId,
            symbol: underlying,
            kind: .option,
            currency: currency,
            exchange: exchange,
            option: spec,
            minTick: minTick,
            tradingHours: tradingHours,
            liquidHours: liquidHours
        )
    }

    /// Convenience factory for a read-only US market index (such as `SPX`, `NDX`, `RUT`, `VIX`).
    public static func index(
        _ symbol: String,
        conId: Int? = nil,
        name: String? = nil,
        exchange: String = "CBOE",
        primaryExchange: String? = nil,
        proxyETFSymbol: String? = nil,
        currency: String = "USD",
        minTick: Double = 0.01
    ) throws(DomainScopeError) -> Contract {
        try Contract(
            conId: conId,
            symbol: symbol,
            name: name,
            kind: .index,
            currency: currency,
            exchange: exchange,
            primaryExchange: primaryExchange ?? exchange,
            minTick: minTick,
            proxyETFSymbol: proxyETFSymbol
        )
    }

    /// True for the one index whose rise is bad news: a rising VIX is red wherever its change is colored (`PANEL.md` §5).
    public static func risesWithFear(_ symbol: String) -> Bool { symbol == "VIX" }

    /// Whether this is one of the indexes that Keel shows.
    public static func isBuiltInIndex(_ symbol: String) -> Bool { builtInIndices.contains { $0.symbol == symbol } }

    /// Keel's own read-only US market index catalog (`SPX`, `NDX`, `RUT`, `VIX`; `ANSWERS.md` Q5, `PLAN.md` T23 §6).
    ///
    /// Symbol search takes index matches strictly from this list and never from IB `reqMatchingSymbols`
    /// (which mixes in prediction-market `IND` contracts on `KALSHI` and `FORECASTX`).
    public static let builtInIndices: [Contract] = {
        let specs: [(symbol: String, conId: Int, name: String, exchange: String, proxy: String?)] = [
            ("SPX", 416_904, "S&P 500 Index", "CBOE", "SPY"),
            ("NDX", 416_843, "Nasdaq 100 Index", "NASDAQ", "QQQ"),
            ("RUT", 416_888, "Russell 2000 Index", "RUSSELL", "IWM"),
            ("VIX", 13_455_763, "CBOE Volatility Index", "CBOE", nil)
        ]
        return specs.compactMap { spec in
            try? Contract.index(
                spec.symbol,
                conId: spec.conId,
                name: spec.name,
                exchange: spec.exchange,
                primaryExchange: spec.exchange,
                proxyETFSymbol: spec.proxy
            )
        }
    }()

    /// Constructs a validated `Contract` from raw IB wire fields, rejecting futures, forex, bonds, crypto, funds, and non-USD currencies.
    public static func fromIB(
        conId: Int? = nil,
        symbol: String,
        secType: String,
        stockType: String? = nil,
        name: String? = nil,
        currency: String,
        exchange: String? = nil,
        primaryExchange: String? = nil,
        lastTradeDateOrContractMonth: String? = nil,
        strike: Double? = nil,
        right: String? = nil,
        multiplier: String? = nil,
        tradingClass: String? = nil,
        minTick: Double = 0.01
    ) throws(DomainScopeError) -> Contract {
        let kind = try AssetKind.fromIB(secType: secType, stockType: stockType)
        let optionSpec: OptionSpec?
        if kind == .option {
            guard let expiry = lastTradeDateOrContractMonth, !expiry.isEmpty else {
                throw .invalidOptionSpecification("Missing option expiration date.")
            }
            guard let strike else {
                throw .invalidOptionSpecification("Missing option strike price.")
            }
            guard let rightString = right, let parsedRight = OptionRight(parsing: rightString) else {
                throw .invalidOptionSpecification("Invalid or missing option right '\(right ?? "")'.")
            }
            let parsedMultiplier: Int
            if let multiplier, !multiplier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard let intMult = Int(multiplier.trimmingCharacters(in: .whitespacesAndNewlines)), intMult > 0 else {
                    throw .invalidOptionSpecification("Invalid option multiplier '\(multiplier)'.")
                }
                parsedMultiplier = intMult
            } else {
                parsedMultiplier = 100
            }
            optionSpec = try OptionSpec(
                expiry: expiry,
                strike: strike,
                right: parsedRight,
                multiplier: parsedMultiplier,
                tradingClass: tradingClass
            )
        } else {
            optionSpec = nil
        }

        return try Contract(
            conId: conId,
            symbol: symbol,
            name: name,
            kind: kind,
            currency: currency,
            exchange: exchange,
            primaryExchange: primaryExchange,
            option: optionSpec,
            minTick: minTick
        )
    }

    private static let uppercaseAlphanumericScalars: CharacterSet = CharacterSet.uppercaseLetters.union(.decimalDigits)

    /// Zero-allocation fast check for an already-normalized US ticker (`"NVDA"`, `"BRK B"`, `"TICK-NYSE"`).
    package static func isAlreadyNormalizedUSSymbol(_ raw: String) -> Bool {
        let utf8 = raw.utf8
        let total = utf8.count
        guard total >= 1 && total <= 25 else { return false }
        var tokenIndex = 0
        var tokenLength = 0
        var separatorByte: UInt8 = 0
        for byte in utf8 {
            if (byte == 32 || byte == 45) && separatorByte == 0 && tokenIndex == 0 && tokenLength >= 1 {
                separatorByte = byte
                tokenIndex = 1
                tokenLength = 0
                continue
            }
            let isUpper = (byte >= 65 && byte <= 90)
            let isDigit = (byte >= 48 && byte <= 57)
            if tokenLength == 0 {
                guard isUpper else { return false }
            } else {
                guard isUpper || isDigit else { return false }
            }
            tokenLength += 1
            if tokenLength > 12 {
                return false
            }
        }
        if tokenIndex == 0 {
            return tokenLength >= 1
        }
        if separatorByte == 45 {
            return tokenLength >= 2
        }
        return tokenLength >= 1
    }

    /// Normalizes a US stock/ETF/index symbol, converting share-class separators (`BRK.B`, `BRK-B`, `BRK/B`) to IB space notation (`BRK B`).
    public static func normalizeUSSymbol(_ raw: String) throws(DomainScopeError) -> String {
        if isAlreadyNormalizedUSSymbol(raw) {
            return raw
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !trimmed.isEmpty else {
            throw .emptySymbol
        }
        if isAlreadyNormalizedUSSymbol(trimmed) {
            return trimmed
        }
        let alphanumeric = Self.uppercaseAlphanumericScalars
        func isValidTickerToken(_ token: String) -> Bool {
            guard !token.isEmpty,
                  token.count <= 12,
                  let first = token.unicodeScalars.first,
                  CharacterSet.uppercaseLetters.contains(first),
                  token.unicodeScalars.allSatisfy({ alphanumeric.contains($0) }) else {
                return false
            }
            return true
        }
        func isSingleUppercaseLetter(_ token: String) -> Bool {
            token.count == 1 && token.unicodeScalars.allSatisfy({ CharacterSet.uppercaseLetters.contains($0) })
        }

        let whitespaceParts = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        if whitespaceParts.count == 2 {
            guard isValidTickerToken(whitespaceParts[0]), isValidTickerToken(whitespaceParts[1]) else {
                throw .invalidSymbol(raw)
            }
            return "\(whitespaceParts[0]) \(whitespaceParts[1])"
        }
        guard whitespaceParts.count == 1 else {
            throw .invalidSymbol(raw)
        }

        let single = whitespaceParts[0]
        if single.contains(".") || single.contains("/") {
            let separator: Character = single.contains(".") ? "." : "/"
            if (separator == "." && single.contains("/")) || single.contains("-") {
                throw .invalidSymbol(raw)
            }
            let subparts = single.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
            guard subparts.count == 2,
                  isValidTickerToken(subparts[0]),
                  isSingleUppercaseLetter(subparts[1]) else {
                throw .invalidSymbol(raw)
            }
            return "\(subparts[0]) \(subparts[1])"
        }

        if single.contains("-") {
            let subparts = single.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
            guard subparts.count == 2, isValidTickerToken(subparts[0]) else {
                throw .invalidSymbol(raw)
            }
            if isSingleUppercaseLetter(subparts[1]) {
                return "\(subparts[0]) \(subparts[1])"
            }
            guard subparts[1].count >= 2, isValidTickerToken(subparts[1]) else {
                throw .invalidSymbol(raw)
            }
            return "\(subparts[0])-\(subparts[1])"
        }

        guard isValidTickerToken(single) else {
            throw .invalidSymbol(raw)
        }
        return single
    }

    /// Normalizes a symbol search query before querying IB `reqMatchingSymbols` or local search (`GATEWAY-FACTS.md` §Search):
    /// turns `.`, `/` and `-` before a single-letter share class (`BRK.B`, `BRK/B`, `BRK-B`) into a space (`BRK B`),
    /// while leaving non-share-class punctuation (such as `Amazon.com` or `Coca-Cola`) intact.
    public static func normalizeSymbolSearchQuery(_ rawQuery: String) -> String {
        let collapsed = rawQuery
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
        guard !collapsed.isEmpty else { return "" }

        let transformed = collapsed.map { token -> String in
            let separators = token.filter { $0 == "." || $0 == "/" || $0 == "-" }
            guard separators.count == 1,
                  let sep = separators.first,
                  let sepIdx = token.firstIndex(of: sep) else {
                return token
            }
            let root = String(token[..<sepIdx])
            let suffix = String(token[token.index(after: sepIdx)...])
            guard !root.isEmpty,
                  root.count <= 12,
                  suffix.count == 1,
                  let firstScalar = root.unicodeScalars.first,
                  CharacterSet.letters.contains(firstScalar),
                  root.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) }),
                  suffix.unicodeScalars.allSatisfy({ CharacterSet.letters.contains($0) }) else {
                return token
            }
            return "\(root) \(suffix)"
        }
        return transformed.joined(separator: " ")
    }

    private static func validateExchange(_ raw: String?, allowEmpty: Bool) throws(DomainScopeError) -> String? {
        guard let raw else {
            if allowEmpty { return nil }
            throw .nonUSExchange("")
        }
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if normalized.isEmpty {
            if allowEmpty { return nil }
            throw .nonUSExchange(raw)
        }
        if knownNonUSExchanges.contains(normalized) {
            throw .nonUSExchange(normalized)
        }
        return normalized
    }
}

extension Dictionary where Key == String {
    /// What a table keeps for a stock, an ETF or an index, whether it is keyed by symbol or by `Contract.id`, the name every broker event uses.
    package func value(forUnderlying symbol: String) -> Value? {
        if let value = self[symbol] {
            return value
        }
        let normalized = Contract.isAlreadyNormalizedUSSymbol(symbol)
            ? symbol
            : ((try? Contract.normalizeUSSymbol(symbol)) ?? symbol.uppercased())
        if normalized != symbol, let value = self[normalized] {
            return value
        }
        if let value = self["stock:\(normalized)"] {
            return value
        }
        if let value = self["etf:\(normalized)"] {
            return value
        }
        return self["index:\(normalized)"]
    }
}
