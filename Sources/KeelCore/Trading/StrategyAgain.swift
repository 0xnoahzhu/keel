import Foundation
import KeelDomain

/// A combination that came to nothing, as a strategy for the builder beside the option chain. The order window knows one contract: a
/// combination in it would show the price, the book and the position of the stock.
public struct StrategyAgain: Sendable, Hashable {
    public let symbol: String
    public let draft: StrategyDraft
    /// The option the chain opens at.
    let option: Contract?

    /// What was left of `order`. `nil` when it is no combination, when IBKR has not named one of its legs, and with an adjusted contract,
    /// which the builder does not take.
    init?(_ order: Order) {
        guard order.isCombo else { return nil }
        let count = max(1, order.remainingQuantity.wholeShares)
        var legs: [StrategyLeg] = []
        for leg in order.comboLegs {
            guard let contract = leg.contract, contract.symbol == order.contract.symbol, !contract.isAdjustedOption else { return nil }
            let quantity = (leg.side == .buy ? 1 : -1) * leg.ratio * count
            if let option = contract.option {
                legs.append(.option(
                    right: option.right, strike: option.strike, quantity: quantity, expiryId: option.expiry, symbol: contract.symbol,
                    multiplier: option.multiplier
                ))
            } else {
                legs.append(.stock(quantity: quantity, symbol: contract.symbol))
            }
        }
        symbol = order.contract.symbol
        option = order.comboLegs.lazy.compactMap(\.contract).first { $0.kind == .option }
        let limit = order.limitPrice.flatMap { $0 != 0 ? $0 : nil }
        draft = StrategyDraft(
            legs: legs,
            netText: limit.map { KeelFormat.decimal(abs($0), decimals: 2) } ?? "",
            // `SELL` above zero brings money in, and so does `BUY` below it.
            isNetCredit: limit.map { (order.side == .sell) != ($0 < 0) },
            tif: order.tif == .gtc ? .gtc : .day
        )
    }
}

extension Order {
    /// A combination whose legs the builder cannot take: it cannot be placed again from here.
    var isUnknownCombination: Bool { isCombo && StrategyAgain(self) == nil }
}

extension KeelStore {
    /// An order that is over, cancelled or refused, by its id.
    func endedOrder(id: String) -> Order? {
        (liveCompletedOrders.first { $0.order.id == id } ?? rejectedOrdersToday.first { $0.order.id == id })?.order
    }

    /// `Place Again\u{2026}` and `Fix and Send Again\u{2026}` of a combination: its legs, its price and its time in force stand in the builder. Nothing is sent.
    func openStrategy(_ again: StrategyAgain) async -> Bool {
        let gate = currentTradeGate(forSymbol: again.symbol)
        guard gate.isAllowed else {
            raiseTradeGateDeniedAlert(reason: gate.reason)
            return false
        }
        closeOrderWindowParkingDraft()
        trading.strategyAgain = again
        await openOptionChain(of: again.symbol, at: again.option)
        return true
    }

    /// The strategy that `symbol` was asked to open with, once.
    public func takeStrategyAgain(of symbol: String) -> StrategyAgain? {
        guard let wanted = trading.strategyAgain, wanted.symbol == symbol else { return nil }
        trading.strategyAgain = nil
        return wanted
    }
}

extension StrategyBuilderViewModel {
    /// The strategy stands here in place of the legs that were there; its note brings those back.
    public mutating func open(_ again: StrategyAgain) -> StrategyNote {
        let before = draft
        restore(again.draft)
        return StrategyNote(text: environment.localizer.format("options.note.again", name), undoLabel: name, before: before)
    }
}
