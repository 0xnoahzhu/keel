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
        for order in workingOrders.fillingTogether(of: symbol) {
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
}

/// The calls of one stock that were sold or wait to be sold, and what stands behind them: shares, and long calls that live at least as long.
public struct SoldCallCover: Sendable, Hashable {
    /// Shares and calls, each contract once. What working orders still sell is taken off, but for those on `contract`, the one that is about
    /// to be sold: a closing order takes their place.
    private let legs: [StrategyLeg]
    /// The options that the orders left out of `legs` sell.
    private let alsoSold: [StrategyLeg]

    /// `nil` when no call was sold.
    public init?(of symbol: String, positions: [Position], workingOrders: [Order] = [], beside contracts: [Contract] = []) {
        var held: [String: StrategyLeg] = [:]
        func add(_ contract: Contract?, _ quantity: Int) {
            guard let contract, contract.symbol == symbol else { return }
            if contract.kind != .option {
                let leg = StrategyLeg.stock(quantity: quantity + (held["shares"]?.quantity ?? 0), price: nil, symbol: symbol)
                held["shares"] = leg
            } else if let option = contract.option, option.right == .call {
                held[contract.id] = .option(
                    right: .call, strike: option.strike, quantity: quantity + (held[contract.id]?.quantity ?? 0), expiryId: option.expiry,
                    symbol: symbol, multiplier: option.multiplier
                )
            }
        }
        /// An order that buys a call covers nothing before it fills, and shares that wait to be sold are still there.
        func addSales(of order: Order) {
            if order.isCombo {
                for leg in order.comboLegs where leg.side == .sell && leg.contract?.kind == .option && order.status.isWorking {
                    add(leg.contract, -leg.ratio * order.remainingQuantity.wholeShares)
                }
            } else if order.contract.kind == .option, order.side == .sell, !order.status.isTerminal {
                add(order.contract, -order.remainingQuantity.wholeShares)
            }
        }
        for position in positions { add(position.contract, position.quantity.wholeShares) }
        let ours = workingOrders.fillingTogether(of: symbol)
        let isBeside = { (order: Order) in contracts.contains { order.remaining(.sell, of: $0) > 0 } }
        for order in ours where !isBeside(order) { addSales(of: order) }
        guard held.values.contains(where: { $0.kind == .option && $0.quantity < 0 }) else { return nil }
        legs = held.sorted { $0.key < $1.key }.map(\.value)
        held = [:]
        for order in ours where isBeside(order) { addSales(of: order) }
        alsoSold = held.sorted { $0.key < $1.key }.map(\.value)
    }

    /// How many calls that have something behind them now would have nothing once `trades` have filled. Calls that `trades` sell anew are not
    /// among them: the strategy speaks of those itself. An order that works on the same call goes for a closing order; beside any other one
    /// it stays, and both can fill.
    public func callsLeftNaked(after trades: [StrategyLeg], besideOthers: Bool = false) -> Int {
        let alone = Self.callsLeftNaked(of: legs, after: trades)
        guard besideOthers, !alsoSold.isEmpty else { return alone }
        return max(alone, Self.callsLeftNaked(of: Self.legs(legs, after: alsoSold), after: trades))
    }

    private static func callsLeftNaked(of legs: [StrategyLeg], after trades: [StrategyLeg]) -> Int {
        func naked(_ legs: [StrategyLeg]) -> Int { StrategyCalculator.sharesNeededToCover(legs, dte: 0) }
        return max(0, naked(Self.legs(legs, after: trades)) - naked(legs)) / 100
    }

    /// What is left of `legs` once `trades` have ended as much of them as they can.
    private static func legs(_ legs: [StrategyLeg], after trades: [StrategyLeg]) -> [StrategyLeg] {
        var left = legs
        for trade in trades where !trade.isHeld {
            guard let place = left.firstIndex(where: { $0.mergeKey == trade.mergeKey && $0.multiplier == trade.multiplier }) else { continue }
            let leg = left[place]
            guard leg.quantity != 0, (leg.quantity > 0) != (trade.quantity > 0) else { continue }
            let ending = min(abs(leg.quantity), abs(trade.quantity))
            left[place] = StrategyLeg(
                kind: leg.kind, symbol: leg.symbol, right: leg.right, strike: leg.strike, expiryId: leg.expiryId,
                quantity: leg.quantity > 0 ? leg.quantity - ending : leg.quantity + ending, multiplier: leg.multiplier
            )
        }
        return left
    }
}

extension [Order] {
    /// The orders on `symbol` that work and can all fill (A118). Of a group that cancels itself only one can, so the target and the stop of
    /// one long call sell it once; and what waits for its entry has nothing to sell before that has filled.
    func fillingTogether(of symbol: String) -> [Order] {
        let ours = filter { !$0.status.isTerminal && $0.contract.symbol == symbol }
        let entries = Set(ours.map(\.orderId).filter { $0 != 0 })
        var largest: [String: Order] = [:]
        for order in ours where order.side == .sell || order.isCombo {
            guard let group = order.ocaGroup, !group.isEmpty else { continue }
            if order.remainingQuantity > largest[group]?.remainingQuantity ?? -1 { largest[group] = order }
        }
        return ours.filter { order in
            if let parent = order.parentId, entries.contains(parent) { return false }
            guard let group = order.ocaGroup, let one = largest[group] else { return true }
            return one.id == order.id
        }
    }
}
