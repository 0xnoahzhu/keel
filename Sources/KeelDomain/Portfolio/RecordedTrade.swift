import Foundation

/// What a trade of the history was made in, as the statement of IBKR names it (`PLAN.md` `A41`).
///
/// It is no `Contract`: the history also holds shares that are gone, renamed ones and options on an index, which Keel could
/// not trade or look up. `contract` is the one to ask the broker about, when there is one.
public struct RecordedContract: Sendable, Hashable, Codable {
    public struct Option: Sendable, Hashable, Codable {
        public let expiry: TradeDate
        public let strike: Decimal
        public let right: OptionRight
        public let multiplier: Int

        public init(expiry: TradeDate, strike: Decimal, right: OptionRight, multiplier: Int = 100) {
            self.expiry = expiry
            self.strike = strike
            self.right = right
            self.multiplier = multiplier
        }
    }

    /// The share, or what the option is on.
    public let symbol: String
    /// Every name the statement gives it, in capitals: more than one when it was renamed. `symbol` is always among them.
    public let names: [String]
    public let conId: Int?
    public let option: Option?

    public init(symbol: String, names: [String] = [], conId: Int? = nil, option: Option? = nil) {
        self.symbol = symbol
        self.names = Array(Set(names.map { $0.uppercased() } + [symbol.uppercased()])).sorted()
        self.conId = conId
        self.option = option
    }

    public var multiplier: Int { option?.multiplier ?? 1 }

    /// Whether both mean the same thing, although one statement may know its number or a newer name and the other not.
    public func isSame(as other: RecordedContract) -> Bool {
        if let conId, conId == other.conId { return true }
        return option == other.option && names.contains { other.names.contains($0) }
    }

    /// For charts and prices. `nil` when Keel does not deal in it (an option on an index, a symbol that is none).
    public var contract: Contract? {
        guard let option else { return try? Contract(conId: conId, symbol: symbol, kind: .stock) }
        return try? Contract.option(
            underlying: symbol,
            expiry: option.expiry.yyyymmdd,
            strike: NSDecimalNumber(decimal: option.strike).doubleValue,
            right: option.right,
            multiplier: option.multiplier,
            conId: conId
        )
    }
}

/// One trade of the history, from an activity statement of IBKR (`docs/dev/STATEMENT-CSV.md`).
/// Quantity, price and money are exact, so that sums are, and fractions of a share stay.
public struct RecordedTrade: Sendable, Hashable, Codable, Identifiable {
    /// How an option came to its end. A line of the shares that were delivered has the code too, but is no end.
    public enum OptionEnd: String, Sendable, Hashable, Codable, CaseIterable {
        case expired = "Ep"
        case assigned = "A"
        case exercised = "Ex"
    }

    /// The same trade has the same one in every statement.
    public struct ID: Sendable, Hashable, Codable {
        public let account: AccountNumber
        public let symbol: String
        public let option: RecordedContract.Option?
        public let time: Date
        public let signedQuantity: Decimal
        public let price: Decimal
        public let number: Int
    }

    public let account: AccountNumber
    public let contract: RecordedContract
    /// To the second.
    public let time: Date
    public let tradeDate: TradeDate
    /// Below zero for a sale.
    public let signedQuantity: Decimal
    /// Average price of the order's fills, for one share.
    public let price: Decimal
    /// What it brought before commission: below zero for a purchase.
    public let amount: Decimal
    /// Below zero for a cost; above for a rebate.
    public let commission: Decimal
    /// After commission. `nil` for a trade that only opened.
    public let realizedProfit: Decimal?
    /// The signs of IBKR (`O`, `C`, `Ep`, …) in their order; also those that Keel does not know.
    public let codes: [String]
    /// 1, or more when other trades are the same to the second, the quantity and the price.
    public let number: Int

    public init(
        account: AccountNumber,
        contract: RecordedContract,
        time: Date,
        tradeDate: TradeDate,
        signedQuantity: Decimal,
        price: Decimal,
        amount: Decimal,
        commission: Decimal = 0,
        realizedProfit: Decimal? = nil,
        codes: [String] = [],
        number: Int = 1
    ) {
        self.account = account
        self.contract = contract
        self.time = time
        self.tradeDate = tradeDate
        self.signedQuantity = signedQuantity
        self.price = price
        self.amount = amount
        self.commission = commission
        self.realizedProfit = realizedProfit
        self.codes = codes
        self.number = number
    }

    public var id: ID {
        ID(
            account: account, symbol: contract.symbol, option: contract.option, time: time,
            signedQuantity: signedQuantity, price: price, number: number
        )
    }

    public var side: OrderSide { signedQuantity < 0 ? .sell : .buy }
    public var quantity: Decimal { abs(signedQuantity) }

    public var opens: Bool { codes.contains("O") }
    public var closes: Bool { codes.contains("C") }

    public var optionEnd: OptionEnd? {
        guard contract.option != nil else { return nil }
        return [.exercised, .assigned, .expired].first { codes.contains($0.rawValue) }
    }

    /// The same trade, as `docs/dev/STATEMENT-CSV.md` defines it; two that are alike in one statement have different numbers.
    public func isSame(as other: RecordedTrade) -> Bool {
        account == other.account && time == other.time && signedQuantity == other.signedQuantity && price == other.price
            && contract.isSame(as: other.contract)
    }

    /// This trade as the n-th of those that are alike.
    public func numbered(_ number: Int) -> RecordedTrade {
        RecordedTrade(
            account: account, contract: contract, time: time, tradeDate: tradeDate, signedQuantity: signedQuantity, price: price,
            amount: amount, commission: commission, realizedProfit: realizedProfit, codes: codes, number: number
        )
    }
}
