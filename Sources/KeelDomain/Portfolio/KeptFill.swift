import Foundation

/// One fill kept in `history.sqlite` as soon as Keel hears of it on a real connection (`A247`).
///
/// Quantity, price, commission and realized result are exact `Decimal` values so sums match `RecordedTrade`.
/// `commission` is below zero for a cost, above for a rebate, and `nil` until IBKR sends the commission report.
public struct KeptFill: Sendable, Hashable, Codable {
    public let account: AccountNumber
    /// Full IBKR execution number, including any `.NN` revision suffix (e.g. `0000e1a7.67501234.01.02`).
    public let execId: String
    /// Order number used by `TradeSums.joined` to match partial fills of one order against a statement line.
    public let orderId: Int
    public let contract: RecordedContract
    /// To the second.
    public let time: Date
    public let tradeDate: TradeDate
    /// Below zero for a sale.
    public let signedQuantity: Decimal
    /// Execution price per share or contract.
    public let price: Decimal
    /// Below zero for a cost; above for a rebate; `nil` while unknown.
    public let commission: Decimal?
    /// After commission; `nil` for an opening fill or while unknown.
    public let realizedProfit: Decimal?

    public init(
        account: AccountNumber,
        execId: String,
        orderId: Int,
        contract: RecordedContract,
        time: Date,
        tradeDate: TradeDate,
        signedQuantity: Decimal,
        price: Decimal,
        commission: Decimal? = nil,
        realizedProfit: Decimal? = nil
    ) {
        self.account = account
        self.execId = execId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.orderId = orderId
        self.contract = contract
        let seconds = time.timeIntervalSince1970
        self.time = Date(timeIntervalSince1970: seconds.isFinite ? min(max(seconds.rounded(), -1e11), 1e11) : 0)
        self.tradeDate = tradeDate
        self.signedQuantity = signedQuantity == 0 ? 0 : signedQuantity
        self.price = price == 0 ? 0 : price
        self.commission = commission.map { $0 == 0 ? 0 : $0 }
        self.realizedProfit = realizedProfit.flatMap { $0 == 0 ? nil : $0 }
    }

    /// Converts a stock, ETF or option execution from the broker into a `KeptFill`.
    /// Returns `nil` for non-tradable or incomplete contracts, non-finite numbers or empty execution ids.
    public init?(execution: OrderExecution, marketSchedule: SessionSchedule = .usEquities) {
        guard [.stock, .etf, .option].contains(execution.contract.kind) else { return nil }
        let trimmedExecId = execution.execId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedExecId.isEmpty else { return nil }
        guard let price = Self.exact(execution.price), price > 0 else { return nil }
        guard execution.quantity > 0, execution.quantity.isFinite else { return nil }

        let option: RecordedContract.Option?
        if execution.contract.kind == .option {
            guard let spec = execution.contract.option,
                  let expiry = TradeDate(yyyymmdd: spec.expiry),
                  let strike = Self.exact(spec.strike), strike > 0,
                  spec.multiplier > 0 else {
                return nil
            }
            option = RecordedContract.Option(expiry: expiry, strike: strike, right: spec.right, multiplier: spec.multiplier)
        } else {
            option = nil
        }

        let ownSchedule = execution.contract.sessionSchedule()
        let schedule = ownSchedule.profile == .usEquities ? marketSchedule : ownSchedule
        let signed = execution.side == .sell ? -abs(execution.quantity) : abs(execution.quantity)
        let commission: Decimal? = execution.commission.flatMap(Self.exact).map { $0 == 0 ? .zero : -$0 }
        let realized: Decimal? = execution.realizedPnL.flatMap { $0 == 0 ? nil : Self.exact($0) }

        self.init(
            account: execution.accountId,
            execId: trimmedExecId,
            orderId: execution.orderId,
            contract: RecordedContract(symbol: execution.contract.symbol, conId: execution.contract.conId, option: option),
            time: execution.timestamp,
            tradeDate: schedule.tradeDate(at: execution.timestamp),
            signedQuantity: signed,
            price: price,
            commission: commission,
            realizedProfit: realized
        )
    }

    private static func exact(_ value: Double) -> Decimal? {
        guard value.isFinite else { return nil }
        return Decimal(string: String(value), locale: Locale(identifier: "en_US_POSIX"))
    }

    /// Execution identity without the `.NN` correction revision suffix.
    public var fillId: String { OrderExecution.fillIdentity(of: execId).fillId }

    /// Correction revision number from the `.NN` suffix (`0` when absent).
    public var revision: Int { OrderExecution.fillIdentity(of: execId).revision }

    /// Unique key across accounts (`<account>|<fillId>`).
    public var key: String { "\(account.text)|\(fillId)" }

    public var side: OrderSide { signedQuantity < 0 ? .sell : .buy }
    public var quantity: Decimal { abs(signedQuantity) }
    public var amount: Decimal { -signedQuantity * price * Decimal(contract.multiplier) }

    /// Whether every field is valid for storage and export (`MacFile` leaves out broken fills).
    public var isWhole: Bool {
        guard !execId.isEmpty, !fillId.isEmpty,
              !contract.symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              signedQuantity != 0, signedQuantity.isFinite,
              price > 0, price.isFinite,
              commission.map(\.isFinite) ?? true,
              realizedProfit.map(\.isFinite) ?? true,
              time.timeIntervalSince1970.isFinite else {
            return false
        }
        if let option = contract.option {
            guard option.strike > 0, option.strike.isFinite, option.multiplier > 0 else { return false }
        }
        return true
    }

    /// This fill as a `RecordedTrade` for History, Diluted Cost, Peek and Result Cards.
    public var recordedTrade: RecordedTrade {
        RecordedTrade(
            account: account,
            contract: contract,
            time: time,
            tradeDate: tradeDate,
            signedQuantity: signedQuantity,
            price: price,
            amount: amount,
            commission: commission ?? 0,
            realizedProfit: realizedProfit,
            codes: [realizedProfit == nil ? "O" : "C"]
        )
    }

    /// Commutative, associative and idempotent merge of two reports of the same `(account, fillId)`.
    /// Later revision wins; on the same revision, the one that knows the commission wins.
    public func joined(with other: KeptFill) -> KeptFill {
        guard self != other else { return self }
        if revision != other.revision { return revision > other.revision ? self : other }
        if (commission != nil) != (other.commission != nil) { return commission != nil ? self : other }
        if (realizedProfit != nil) != (other.realizedProfit != nil) { return realizedProfit != nil ? self : other }
        if (contract.conId != nil) != (other.contract.conId != nil) { return contract.conId != nil ? self : other }
        if (orderId != 0) != (other.orderId != 0) { return orderId != 0 ? self : other }
        return Self.tieBreakKey(self) >= Self.tieBreakKey(other) ? self : other
    }

    private static func tieBreakKey(_ fill: KeptFill) -> String {
        [
            fill.execId,
            String(Int64(fill.time.timeIntervalSince1970.rounded())),
            NSDecimalNumber(decimal: fill.price).stringValue,
            NSDecimalNumber(decimal: fill.signedQuantity).stringValue,
            fill.commission.map { NSDecimalNumber(decimal: $0).stringValue } ?? "",
            fill.realizedProfit.map { NSDecimalNumber(decimal: $0).stringValue } ?? "",
            String(fill.orderId)
        ].joined(separator: "|")
    }
}
