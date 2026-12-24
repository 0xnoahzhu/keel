import Foundation

/// What is known on one trade date of the strikes of one expiry (`PLAN.md` `A113`).
///
/// IBKR names the strikes of all expiries of a stock together, and a question for the contracts of a whole expiry can hang for more
/// than a minute (`GATEWAY-FACTS.md`). So each strike is asked for by itself, and the answer is kept until the next trade date.
public struct OptionListing: Sendable, Hashable {
    public let symbol: String
    /// `YYYYMMDD`.
    public let expiry: String
    /// The answers are those of this trade date.
    public let tradeDate: TradeDate
    /// The strikes the expiry may have.
    public var strikes: [Double]
    /// Those IBKR has given an answer about. One that is in here and has no contract does not exist.
    public private(set) var answered: Set<Double> = []
    /// The contracts IBKR has named.
    public private(set) var contracts: [Contract] = []

    public init(symbol: String, expiry: String, tradeDate: TradeDate, strikes: [Double] = []) {
        self.symbol = symbol
        self.expiry = expiry
        self.tradeDate = tradeDate
        self.strikes = strikes
    }

    /// The strikes nobody knows about yet, from the lowest to the highest.
    public var open: [Double] { strikes.filter { !answered.contains($0) } }

    public var isWhole: Bool { !strikes.isEmpty && strikes.allSatisfy(answered.contains) }

    /// IBKR has named every contract at `strike`; none says that there is no such strike.
    public mutating func learn(_ found: [Contract], at strike: Double) {
        answered.insert(strike)
        for contract in found { add(contract) }
    }

    /// A contract known from elsewhere, such as one that is held. It says nothing about the others at its strike.
    public mutating func add(_ contract: Contract) {
        if let place = contracts.firstIndex(where: { $0.id == contract.id }) {
            if contracts[place].conId == nil { contracts[place] = contract }
        } else {
            contracts.append(contract)
        }
    }

    /// Whether IBKR has said that there is no such option.
    public func lacks(_ contract: Contract) -> Bool {
        guard let strike = contract.option?.strike, answered.contains(strike) else { return false }
        return !contracts.contains { $0.id == contract.id }
    }
}

/// The contracts of an expiry differ in strike, right and number alone: they are written as numbers behind one of them.
extension OptionListing: Codable {
    private struct Group: Codable {
        let like: Contract
        /// Strike, 0 for a call and 1 for a put, and the number at IBKR or 0.
        let rows: [[Double]]
    }

    private enum CodingKeys: String, CodingKey { case symbol, expiry, tradeDate, strikes, answered, groups }

    private struct Likeness: Hashable {
        let tradingClass: String?
        let multiplier: Int?
        let minTick: Double
        let rules: [Int]
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        symbol = try container.decode(String.self, forKey: .symbol)
        expiry = try container.decode(String.self, forKey: .expiry)
        let day = try container.decode(String.self, forKey: .tradeDate)
        guard let tradeDate = TradeDate(yyyymmdd: day) else {
            throw DecodingError.dataCorruptedError(forKey: .tradeDate, in: container, debugDescription: "No trade date.")
        }
        self.tradeDate = tradeDate
        strikes = try container.decode([Double].self, forKey: .strikes)
        answered = Set(try container.decode([Double].self, forKey: .answered))
        contracts = try container.decode([Group].self, forKey: .groups).flatMap { group in
            try group.rows.map { row in
                guard row.count == 3, let made = try group.like.option(at: row[0], row[1] == 0 ? .call : .put, conId: Int(row[2])) else {
                    throw DecodingError.dataCorruptedError(forKey: .groups, in: container, debugDescription: "No contract.")
                }
                return made
            }
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(symbol, forKey: .symbol)
        try container.encode(expiry, forKey: .expiry)
        try container.encode(tradeDate.yyyymmdd, forKey: .tradeDate)
        try container.encode(strikes, forKey: .strikes)
        try container.encode(answered.sorted(), forKey: .answered)
        let groups = Dictionary(grouping: contracts) {
            Likeness(tradingClass: $0.option?.tradingClass, multiplier: $0.option?.multiplier, minTick: $0.minTick, rules: $0.marketRuleIds)
        }
        try container.encode(groups.values.compactMap { alike in
            alike.first.map { first in
                Group(like: first, rows: alike.compactMap { contract in
                    contract.option.map { [$0.strike, $0.right == .call ? 0 : 1, Double(contract.conId ?? 0)] }
                })
            }
        }, forKey: .groups)
    }
}

extension Contract {
    /// The same option at another strike, or its other side.
    fileprivate func option(at strike: Double, _ right: OptionRight, conId: Int) throws(DomainScopeError) -> Contract? {
        guard let option else { return nil }
        return try Contract(
            conId: conId > 0 ? conId : nil, symbol: symbol, name: name, kind: kind, currency: currency, exchange: exchange,
            primaryExchange: primaryExchange,
            option: OptionSpec(
                expiry: option.expiry, strike: strike, right: right, multiplier: option.multiplier, tradingClass: option.tradingClass,
                settlement: option.settlement
            ),
            minTick: minTick, marketRuleIds: marketRuleIds, tradingHours: tradingHours, liquidHours: liquidHours,
            supportedOrderTypes: supportedOrderTypes, industry: industry, category: category, subcategory: subcategory
        )
    }
}

/// Where the listings of a trade date are kept over a new start: `OptionListingStore` in `KeelStorage`. Neither call fails: what cannot be
/// read is asked for again.
public protocol OptionListingKeeper: Sendable {
    func listing(of symbol: String, expiry: String, on tradeDate: TradeDate) async -> OptionListing?
    func keep(_ listing: OptionListing) async
}
