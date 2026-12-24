import Foundation

/// From the least to the most that IBKR may take for an order, in USD.
public struct CommissionRange: Sendable, Hashable, Codable {
    public let low: Double
    public let high: Double

    public static let none = CommissionRange(low: 0, high: 0)

    public init(low: Double, high: Double) {
        self.low = low
        self.high = high
    }
}

/// What Keel itself works out about an order before IBKR has answered: the commission, the buying power that is left, the margin it
/// takes and the position it leads to. The order window, the review, the preview of an order and What-If all ask here (`A75`).
/// Every figure is an estimate, is called one on the screen, and gives way to IBKR's own as soon as that is there.
public enum OrderEstimates: Sendable {
    // MARK: Commission

    /// The SEC's fee on every sale, a share of its amount (since 2026-04-04).
    public static let secFeeRate = 0.0000206
    /// FINRA's fee on every share sold, and the most it takes for one order (2026). The recorded sales show no trace of it, so it
    /// widens a range and never lifts its low end.
    static let finraFeePerShare = 0.000195, finraFeeCap = 9.79
    /// What exchange and clearing take from a tiered account that removes liquidity: per share, and for a stock under a dollar a share
    /// of the amount.
    static let exchangeFeePerShare = 0.003, exchangeFeeOfAmount = 0.003, clearingFeePerShare = 0.0002

    /// The commission for shares. The interface does not say which plan the account has, so the range covers both of IBKR's: tiered,
    /// with the fees of the exchange at its high end, and fixed. A sale adds the fees that everybody pays.
    public static func stockCommission(shares: Int, price: Double, side: OrderSide) -> CommissionRange {
        guard shares > 0, price > 0, price.isFinite else { return .none }
        let count = Double(shares), amount = count * price, most = 0.01 * amount
        let tiered = min(max(0.35, 0.0035 * count), most)
        let fixed = min(max(1.00, 0.005 * count), most)
        let venue = min(exchangeFeePerShare * count, exchangeFeeOfAmount * amount) + clearingFeePerShare * count
        let sale = side == .sell ? secFeeRate * amount : 0
        let finra = side == .sell ? min(finraFeePerShare * count, finraFeeCap) : 0
        return CommissionRange(low: cents(tiered + sale), high: cents(max(fixed, tiered + venue) + sale + finra))
    }

    /// The commission for an option order of one contract, at a premium of `price`.
    public static func optionCommission(contracts: Int, price: Double, multiplier: Int, side: OrderSide) -> CommissionRange {
        let own = TicketCalculator.optionCommission(contracts: contracts)
        let sale = optionSaleFees(contracts: contracts, price: price, multiplier: multiplier, side: side)
        return CommissionRange(low: cents(own.low + sale), high: cents(own.high + sale))
    }

    /// What the SEC takes of a sale of options, beside the commission.
    public static func optionSaleFees(contracts: Int, price: Double, multiplier: Int, side: OrderSide) -> Double {
        side == .sell && price.isFinite ? secFeeRate * abs(price) * Double(contracts) * Double(multiplier) : 0
    }

    /// The commission for `units` shares, contracts or combinations of `draft` at `price`.
    public static func commission(for draft: OrderDraft, units: Int, price: Double, stockPrice: Double?) -> CommissionRange {
        guard units > 0, draft.contract.isTradable else { return .none }
        guard draft.isCombo else {
            return draft.isOption
                ? optionCommission(contracts: units, price: price, multiplier: draft.contract.multiplier, side: draft.side)
                : stockCommission(shares: units, price: price, side: draft.side)
        }
        var contracts = 0
        var ofShares = CommissionRange.none
        for leg in draft.comboLegs {
            let count = Int(clamping: Int64(leg.ratio) * Int64(units))
            guard leg.contract?.kind == .stock else {
                contracts += count
                continue
            }
            let side: OrderSide = (leg.side == .sell) == (draft.side == .sell) ? .buy : .sell
            let own = stockCommission(shares: count, price: stockPrice ?? 0, side: side)
            ofShares = CommissionRange(low: ofShares.low + own.low, high: ofShares.high + own.high)
        }
        let ofOptions = TicketCalculator.optionCommission(contracts: max(1, contracts))
        return CommissionRange(low: cents(ofOptions.low + ofShares.low), high: cents(ofOptions.high + ofShares.high))
    }

    // MARK: Buying Power

    /// How much buying power one dollar of available funds gives this account: 4 for most margin accounts, 1 for a cash account.
    /// Never less than 1, because an order takes at least what it costs. `nil` when nothing is available, because then nothing can be
    /// reckoned from it.
    public static func buyingPowerFactor(_ account: AccountFigures) -> Double? {
        guard account.availableFunds > 0, account.buyingPower >= 0 else { return nil }
        let factor = account.buyingPower / account.availableFunds
        return factor.isFinite ? max(1, factor) : nil
    }

    /// `true` for an account that lends nothing: every share is paid in full.
    public static func paysInFull(_ account: AccountFigures) -> Bool {
        buyingPowerFactor(account).map { $0 < 1.1 } ?? false
    }

    /// The buying power after an order that takes `funds` of what is available, or frees them when negative. `nil` while IBKR has not
    /// said what the account can buy for: then nobody can say what is left of it.
    public static func buyingPower(of account: AccountFigures, taking funds: Double) -> Double? {
        guard !account.missing.contains(.buyingPower) else { return nil }
        guard funds != 0 else { return account.buyingPower }
        return buyingPowerFactor(account).map { cents(account.buyingPower - $0 * funds) }
    }

    /// The buying power after an order as IBKR previewed it. `nil` when its preview had neither figure.
    public static func buyingPower(of account: AccountFigures, after preview: OrderWhatIfPreview) -> Double? {
        let equity = change(preview.equityWithLoanChange, preview.equityWithLoanBefore, preview.equityWithLoanAfter)
        let margin = change(preview.initMarginChange, preview.initMarginBefore, preview.initMarginAfter)
        guard equity != nil || margin != nil else { return nil }
        return buyingPower(of: account, taking: (margin ?? 0) - (equity ?? 0))
    }

    /// A change that IBKR sent as such, or as the two figures around it.
    public static func change(_ change: Double?, _ before: Double?, _ after: Double?) -> Double? {
        if let change { return change }
        guard let before, let after else { return nil }
        return after - before
    }

    /// The change of the initial margin by an order for shares: Keel's own rates, and the full price in a cash account.
    public static func stockMarginChange(
        contract: Contract, side: OrderSide, held: Decimal, quantity: Int, price: Double, account: AccountFigures
    ) -> Double {
        guard paysInFull(account) else {
            return TicketCalculator.stockInitialMarginChange(
                contract: contract, side: side, heldQuantity: held, orderQuantity: quantity, price: price
            )
        }
        let next = held + Decimal(side == .buy ? quantity : -quantity)
        return Double(abs(next) - abs(held)) * price
    }

    // MARK: Position

    /// The position and its average price after a fill of `quantity` at `price`. Nothing is left: no average, which stands as 0.
    public static func position(
        held: Decimal, averagePrice: Double, side: OrderSide, quantity: Decimal, price: Double
    ) -> ProjectedPosition {
        let after = held + (side == .buy ? quantity : -quantity)
        guard after != 0 else { return ProjectedPosition(quantity: 0, averagePrice: 0) }
        guard held != 0, (after > 0) == (held > 0) else { return ProjectedPosition(quantity: after, averagePrice: fourPlaces(price)) }
        guard abs(after) > abs(held) else { return ProjectedPosition(quantity: after, averagePrice: fourPlaces(averagePrice)) }
        let whole = averagePrice * Double(abs(held)) + price * Double(quantity)
        return ProjectedPosition(quantity: after, averagePrice: fourPlaces(whole / Double(abs(after))))
    }

    private static func cents(_ value: Double) -> Double { (value * 100).rounded() / 100 }
    private static func fourPlaces(_ value: Double) -> Double { (value * 10_000).rounded() / 10_000 }
}
