import Foundation

// What an order still does with a contract (A105): the one question that closing a position, its preview, the line about working orders
// and the cover of a strategy ask.

/// The side and the size that an order still has on one contract.
public struct OrderEffect: Sendable, Hashable {
    public let side: OrderSide
    public let quantity: Decimal
    /// `false` for a leg whose contract IBKR has not named yet: it may be this one.
    public let isCertain: Bool

    public init(side: OrderSide, quantity: Decimal, isCertain: Bool = true) {
        self.side = side
        self.quantity = quantity
        self.isCertain = isCertain
    }
}

extension Contract {
    /// What is held of a contract, whichever way it was named: an ETF comes as a stock until IBKR has said what it is, and shares of one
    /// symbol are the same shares.
    package var holdingKey: String { kind == .stock || kind == .etf ? "shares:\(symbol)" : id }
}

extension Order {
    /// What is left of this order on `contract`: a single order by its contract, a strategy by its legs. The contract of a strategy is the
    /// stock and says nothing by itself. `comboLegs` has the sides that are really traded, so the side of the order turns none of them.
    public func effects(on contract: Contract) -> [OrderEffect] {
        guard status.isWorking, remainingQuantity > 0 else { return [] }
        guard isCombo else { return self.contract.holdingKey == contract.holdingKey ? [OrderEffect(side: side, quantity: remainingQuantity)] : [] }
        return comboLegs.compactMap { leg in
            guard let isThis = leg.trades(contract, ofSymbol: self.contract.symbol) else {
                return OrderEffect(side: leg.side, quantity: Decimal(leg.ratio) * remainingQuantity, isCertain: false)
            }
            return isThis ? OrderEffect(side: leg.side, quantity: Decimal(leg.ratio) * remainingQuantity) : nil
        }
    }

    /// Whether this order can still change what is held of `contract`.
    public func works(on contract: Contract) -> Bool { !effects(on: contract).isEmpty }

    /// How much this order can still buy or sell of `contract`, the legs that may be this contract included.
    public func remaining(_ side: OrderSide, of contract: Contract) -> Decimal {
        effects(on: contract).reduce(Decimal.zero) { $1.side == side ? $0 + $1.quantity : $0 }
    }
}

extension ComboOrderLeg {
    /// `nil` when nobody can tell: IBKR has not named the contract of the leg, and its number says nothing either.
    fileprivate func trades(_ other: Contract, ofSymbol symbol: String) -> Bool? {
        if let contract { return contract.holdingKey == other.holdingKey }
        if conId > 0, let number = other.conId, number > 0 { return conId == number }
        return symbol == other.symbol ? nil : false
    }
}
