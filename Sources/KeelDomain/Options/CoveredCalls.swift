import Foundation

extension StrategyCalculator {
    /// The shares of `symbol` that no call needs which was sold already or waits to be sold. A new short call can count on
    /// these and on no others. `strategy` is what is being built: a call it buys back needs its shares no more.
    public static func freeShares(
        of symbol: String,
        positions: [Position],
        workingOrders: [Order] = [],
        strategy: [StrategyLeg] = []
    ) -> Int {
        guard let cover = sharesBehindCalls(of: symbol, positions: positions, workingOrders: workingOrders, strategy: strategy) else { return 0 }
        return max(0, cover.held - cover.needed)
    }

    /// The shares held of `symbol`, and how many of them the calls need that were sold or wait to be sold. `nil` without shares.
    public static func sharesBehindCalls(
        of symbol: String,
        positions: [Position],
        workingOrders: [Order] = [],
        strategy: [StrategyLeg] = []
    ) -> SharesBehindCalls? {
        let ours = positions.filter { $0.contract.symbol == symbol }
        let shares = ours.filter { $0.contract.kind != .option }.reduce(Decimal.zero) { $0 + $1.quantity }.wholeShares
        guard shares > 0 else { return nil }

        var calls: [String: (contract: Contract, quantity: Int)] = [:]
        func add(_ contract: Contract?, _ quantity: Int) {
            guard let contract, contract.symbol == symbol, contract.option?.right == .call else { return }
            calls[contract.id, default: (contract, 0)].quantity += quantity
        }
        for position in ours { add(position.contract, position.quantity.wholeShares) }
        for order in workingOrders where !order.status.isTerminal && order.contract.symbol == symbol {
            // An order that buys a call covers nothing before it fills.
            if order.isCombo {
                for leg in order.comboLegs where leg.side == .sell { add(leg.contract, -leg.ratio * order.remainingQuantity.wholeShares) }
            } else if order.side == .sell {
                add(order.contract, -order.remainingQuantity.wholeShares)
            }
        }
        for leg in strategy where leg.right == .call && leg.quantity > 0 {
            for (id, call) in calls where call.quantity < 0 {
                guard let option = call.contract.option, option.expiry == leg.expiryId,
                      abs(option.strike - (leg.strike ?? 0)) < 1e-6 else { continue }
                calls[id]?.quantity = min(0, call.quantity + leg.quantity)
            }
        }
        let legs = calls.values.compactMap { call in
            call.contract.option.map { option in
                StrategyLeg.option(
                    right: .call, strike: option.strike, quantity: call.quantity, expiryId: option.expiry,
                    symbol: symbol, multiplier: option.multiplier
                )
            }
        }
        return SharesBehindCalls(held: shares, needed: sharesNeededToCover(legs, dte: 0))
    }
}

/// Shares and the sold calls that count on them.
public struct SharesBehindCalls: Sendable, Hashable {
    public let held: Int
    public let needed: Int

    public init(held: Int, needed: Int) {
        self.held = held
        self.needed = needed
    }

    /// How many calls that have their shares now would have none after this sale. A contract is 100 shares.
    public func callsLeftNaked(selling quantity: Int) -> Int {
        func covered(_ shares: Int) -> Int { max(0, min(needed, shares)) / 100 }
        return covered(held) - covered(held - quantity)
    }
}
