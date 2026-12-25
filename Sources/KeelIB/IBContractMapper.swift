import Foundation
import KeelDomain
import KeelWire

/// Translates contracts between IB's wire form and Keel's domain. Futures, currencies, bonds and everything that is not in US dollars
/// are refused by the domain itself (`DomainScopeError`).
public enum IBContractMapper {
    /// The contract behind a wire contract. `details` comes from `reqContractDetails`; without it a listing is taken for a stock,
    /// because orders, positions and fills do not say that something is an ETF.
    public static func contract(from wire: IBWireContract, details: IBWireContractDetails? = nil) throws(DomainScopeError) -> Contract {
        let secType = wire.secType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let kind = secType == "BAG" ? AssetKind.stock : try AssetKind.fromIB(secType: secType, stockType: details?.stockType)
        var option: OptionSpec?
        if kind == .option {
            guard let expiry = text(wire.lastTradeDate) ?? text(wire.lastTradeDateOrContractMonth) else {
                throw .invalidOptionSpecification("Missing option expiration date.")
            }
            guard let strike = wire.strike else { throw .invalidOptionSpecification("Missing option strike price.") }
            guard let right = wire.right.flatMap(OptionRight.init(parsing:)) else {
                throw .invalidOptionSpecification("Invalid or missing option right '\(wire.right ?? "")'.")
            }
            option = try OptionSpec(
                expiry: expiry, strike: strike, right: right, multiplier: wire.multiplier.flatMap { Int(exactly: $0) } ?? 100,
                tradingClass: text(wire.tradingClass), settlement: details?.settlementMethod.flatMap(OptionSettlement.init(brokerText:))
            )
        }
        let exchange = text(wire.exchange) ?? (kind == .index ? text(wire.primaryExch) : "SMART")
        let contract = try Contract(
            conId: secType == "BAG" ? nil : wire.conId.flatMap { $0 > 0 ? Int($0) : nil },
            symbol: wire.symbol,
            name: text(details?.longName),
            kind: kind,
            currency: text(wire.currency) ?? "USD",
            exchange: exchange,
            primaryExchange: text(wire.primaryExch),
            option: option,
            minTick: details?.minTickDouble ?? 0.01,
            marketRuleIds: details.map { marketRuleIds(in: $0, exchange: exchange ?? "SMART") } ?? [],
            // IBKR gives the hours of an index in the time of its exchange.
            tradingHours: HoursParser.inNewYorkTime(text(details?.tradingHours), timeZoneId: details?.timeZoneId),
            liquidHours: HoursParser.inNewYorkTime(text(details?.liquidHours), timeZoneId: details?.timeZoneId),
            supportedOrderTypes: details?.parsedOrderTypes ?? [],
            industry: text(details?.industry),
            category: text(details?.category),
            subcategory: text(details?.subcategory)
        )
        guard let details else { return contract }
        return contract.with(ContractParticulars(
            localSymbol: text(wire.localSymbol), tradingClass: text(wire.tradingClass), stockType: text(details.stockType),
            lastTradeMinute: kind == .option ? minute(ofLastTrade: wire.lastTradeDateOrContractMonth) : nil
        ))
    }

    /// The hour that IBKR writes behind the last day: `20261218 16:00:00 US/Eastern`, or with a `-` between them.
    static func minute(ofLastTrade day: String?) -> Int? {
        let words = (text(day) ?? "").split { $0 == " " || $0 == "-" }
        guard words.count > 1, words.count < 3 || words[2] == "US/Eastern" || words[2] == "America/New_York" else { return nil }
        let parts = words[1].split(separator: ":").compactMap { Int($0) }
        guard parts.count >= 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
        return parts[0] * 60 + parts[1]
    }

    /// The price rule of one exchange: IB lists the rules in the order of the exchanges, one for each (`GATEWAY-FACTS.md`: an
    /// option has rule 32 on SMART and 109 on every other exchange).
    public static func marketRuleIds(in details: IBWireContractDetails, exchange: String) -> [Int] {
        let rules = details.parsedMarketRuleIds
        let exchanges = list(details.validExchanges)
        if let place = exchanges.firstIndex(of: exchange.uppercased()), rules.indices.contains(place) { return [rules[place]] }
        return Array(rules.prefix(1))
    }

    /// Whether Keel shows such a contract at all: stocks and ETFs, options and combinations of them, in US dollars. Nothing is asked
    /// about the others. The legs of a combination do not say what they are.
    static func isInScope(_ wire: IBWireContract) -> Bool {
        let currency = wire.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return ["STK", "OPT", "BAG", ""].contains(wire.secType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
            && ["USD", ""].contains(currency)
    }

    public static func list(_ commaSeparated: String?) -> [String] {
        (commaSeparated ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty }
    }

    /// The wire form of a contract. Before 9:30 AM on the exchange EARLY alone, a stock or ETF is asked for on that exchange.
    public static func wire(_ contract: Contract, exchange: String? = nil) -> IBWireContract {
        var wire = IBWireContract(domainContract: contract)
        if let exchange { wire.exchange = exchange }
        return wire
    }

    /// The wire form of a combination: the symbol of the underlying, no number of its own, and the legs.
    public static func wire(combination legs: [ComboOrderLeg], on contract: Contract) -> IBWireContract {
        var wire = IBWireContract(domainContract: contract, comboLegs: legs)
        wire.conId = nil
        wire.exchange = "SMART"
        wire.primaryExch = nil
        return wire
    }

    static func text(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

/// Keeps the best description Keel has of every contract, so that an order, a position and a quote of the same instrument carry the
/// same contract with the same identity.
struct IBContractBook {
    private var byConId: [Int: Contract] = [:]
    private var listingBySymbol: [String: Contract] = [:]
    private var detailsByContractId: [String: IBWireContractDetails] = [:]
    private var optionConIds: [String: Int] = [:]

    /// Remembers what contract details said about a contract.
    mutating func learn(_ contract: Contract, details: IBWireContractDetails?) {
        if let conId = contract.conId { byConId[conId] = contract }
        if contract.kind == .option { optionConIds[contract.id] = contract.conId } else { listingBySymbol[contract.symbol] = contract }
        if let details { detailsByContractId[contract.id] = details }
    }

    func details(of contract: Contract) -> IBWireContractDetails? { detailsByContractId[contract.id] }

    func contract(conId: Int) -> Contract? { byConId[conId] }

    func listing(_ symbol: String) -> Contract? { listingBySymbol[symbol] }

    func conId(of contract: Contract) -> Int? {
        if let conId = contract.conId, conId > 0 { return conId }
        return contract.kind == .option ? optionConIds[contract.id] : listingBySymbol[contract.symbol]?.conId
    }

    /// The contract behind a wire contract: the one Keel already knows, or a new one built from the wire.
    func resolve(_ wire: IBWireContract) throws -> Contract {
        if wire.secType.uppercased() == "BAG" {
            let symbol = try Contract.normalizeUSSymbol(wire.symbol)
            if let known = listingBySymbol[symbol] { return known }
        } else if let conId = wire.conId, conId > 0, let known = byConId[Int(conId)] {
            return known
        }
        return try IBContractMapper.contract(from: wire)
    }

    /// Whether the kind of a listing (stock or ETF) is still a guess.
    func isGuess(_ contract: Contract) -> Bool {
        contract.kind == .stock && listingBySymbol[contract.symbol] == nil
    }
}
