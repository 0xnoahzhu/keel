import Foundation
import KeelDomain

/// What an activity statement of IBKR says about trades (`docs/dev/STATEMENT-CSV.md`). The name of the person is not in it.
public struct ActivityStatement: Sendable, Hashable {
    public let account: AccountNumber
    public let period: ClosedRange<TradeDate>
    /// When IBKR made it. A later one knows better.
    public let generatedAt: Date?
    /// In the order of the file, without those that a line with `Ca` in the same file takes back.
    public let trades: [RecordedTrade]
    /// The trades that a line with `Ca` takes back, as they were made. They may come from another statement.
    public let cancelled: [RecordedTrade]
    public let leftOut: [LeftOutLine]
    /// IBKR's own rate of return of the period (time weighted), in percent. `nil` when the statement does not have it.
    public let rateOfReturn: Decimal?
    /// Paid dividends, withholding tax and payments in lieu, in the order of the file (`A238`).
    public let dividends: [RecordedDividend]
    /// `false` only for a statement kept in an older database or older Mac file before A238, whose dividends were not read.
    public let hasDividends: Bool

    public init(
        account: AccountNumber,
        period: ClosedRange<TradeDate>,
        generatedAt: Date?,
        trades: [RecordedTrade],
        cancelled: [RecordedTrade] = [],
        leftOut: [LeftOutLine] = [],
        rateOfReturn: Decimal? = nil,
        dividends: [RecordedDividend] = [],
        hasDividends: Bool = true
    ) {
        self.account = account
        self.period = period
        self.generatedAt = generatedAt
        self.trades = trades
        self.cancelled = cancelled
        self.leftOut = leftOut
        self.rateOfReturn = rateOfReturn
        self.dividends = dividends
        self.hasDividends = hasDividends
    }
}

/// A line of the trades that is not in the history.
public struct LeftOutLine: Sendable, Hashable {
    public enum Reason: Sendable, Hashable {
        /// Not a share and not an option: the kind as the file names it.
        case otherKind(String)
        case otherCurrency(String)
        case unreadable
    }

    /// Counted from 1, as an editor shows it.
    public let line: Int
    public let reason: Reason

    public init(line: Int, reason: Reason) {
        self.line = line
        self.reason = reason
    }
}

/// Why a file is refused as a whole.
public enum ActivityStatementError: Error, Sendable, Hashable {
    /// The export of the page Transactions, which knows no time, no profit and no expired options.
    case transactionsExport
    /// Another report of IBKR, with its title.
    case otherStatement(title: String)
    case noStatement
    /// The named table is there, but not the words Keel knows. The same statement in English can be read.
    case unknownTable(name: String)
    case otherBaseCurrency(String)
    /// As far as the file says their numbers.
    case severalAccounts([AccountNumber])
}
