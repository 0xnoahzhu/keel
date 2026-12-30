import Foundation

/// One cash dividend, withholding tax or payment in lieu of a dividend from an IBKR activity statement (`docs/dev/STATEMENT-CSV.md`).
/// Money is exact, so that sums are.
public struct RecordedDividend: Sendable, Hashable, Codable, Identifiable {
    public enum Kind: String, Sendable, Hashable, Codable, CaseIterable {
        case dividend
        case withholdingTax
        case paymentInLieu
    }

    /// The same payment has the same one in every statement; equal payments of one day in one statement differ by `number`.
    public struct ID: Sendable, Hashable, Codable {
        public let account: AccountNumber
        public let kind: Kind
        public let symbol: String
        public let day: TradeDate
        public let amount: Decimal
        public let number: Int
    }

    public let account: AccountNumber
    public let kind: Kind
    /// Always a stock (never an option).
    public let contract: RecordedContract
    public let day: TradeDate
    /// Above zero for money received, below zero for tax, a reversal, or a payment in lieu on a short position.
    public let amount: Decimal
    /// 1, or more when equal payments of the same stock and kind fall on the same day in one statement.
    public let number: Int

    public init(
        account: AccountNumber,
        kind: Kind,
        contract: RecordedContract,
        day: TradeDate,
        amount: Decimal,
        number: Int = 1
    ) {
        self.account = account
        self.kind = kind
        self.contract = contract
        self.day = day
        self.amount = amount
        self.number = number
    }

    public var id: ID {
        ID(account: account, kind: kind, symbol: contract.symbol, day: day, amount: amount, number: number)
    }

    /// The same payment across overlapping statements; two equal payments of one day in one statement have different numbers.
    public func isSame(as other: RecordedDividend) -> Bool {
        account == other.account && kind == other.kind && day == other.day && amount == other.amount
            && contract.isSame(as: other.contract)
    }

    /// This payment as the n-th of those that are alike.
    public func numbered(_ number: Int) -> RecordedDividend {
        RecordedDividend(account: account, kind: kind, contract: contract, day: day, amount: amount, number: number)
    }
}
