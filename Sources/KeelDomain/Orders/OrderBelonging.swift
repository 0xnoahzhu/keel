import Foundation

// What an order stands on, and which fills are its own (A87).

extension Order {
    /// An order on the shares themselves. That of a strategy names the stock too, but its price is the net price of its legs and has
    /// nothing to do with the price of the stock.
    public var isOnShares: Bool { !isCombo && contract.kind != .option }

    /// What one dollar of the order's price stands for: 1 for shares, 100 for an ordinary option. The contract of a strategy is the
    /// stock, so there its option legs count.
    public var priceMultiplier: Int {
        guard isCombo else { return contract.kind == .option ? contract.multiplier : 1 }
        let ofLegs = comboLegs.compactMap(\.contract).first { $0.kind == .option }?.multiplier
        return ofLegs ?? max(100, contract.multiplier)
    }

    /// Whether this is the order that a fill belongs to: by IBKR's own number of the order where both have one, else by the number and
    /// the client together. Every order of TWS has the number 0 and says nothing by it, and the numbers of two clients repeat.
    public func isOrder(of fill: OrderExecution) -> Bool {
        guard contract.symbol == fill.contract.symbol else { return false }
        if let mine = permId, mine != 0, let other = fill.permId, other != 0 { return mine == other }
        return orderId != 0 && orderId == fill.orderId && clientId == fill.clientId
    }
}
