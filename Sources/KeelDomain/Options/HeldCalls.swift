import Foundation

// The long calls of an account behind the calls it sells (A118). IBKR takes a sold call as covered by a bought one of the same stock that
// expires on the same day or later. A bought one with the same or a lower strike leaves no further loss; with a higher one the difference
// of the strikes is what can be lost. One that expires earlier covers nothing, and shares count first.

/// The long calls that stand behind the calls that an order sells anew.
public struct LongCallCover: Sendable, Hashable {
    /// Some of one long call behind some of one sold call.
    public struct Part: Sendable, Hashable {
        /// The long call, held, with the contracts that are used here.
        public let long: StrategyLeg
        public let soldStrike: Double

        /// What the pair loses at most when the stock rises, in dollars, the premiums left out.
        public var loss: Double { max(0, (long.strike ?? 0) - soldStrike) * Double(long.quantity * long.multiplier) }
    }

    public let parts: [Part]
    /// How many calls the order sells anew.
    public let soldAnew: Int

    /// How many of them count on a long call of the account.
    public var covered: Int { parts.reduce(0) { $0 + $1.long.quantity } }
    public var largestLoss: Double { parts.reduce(0) { $0 + $1.loss } }

    /// The long calls that are used, each contract once.
    public var longs: [StrategyLeg] {
        var sums: [StrategyLeg] = []
        for part in parts {
            guard let place = sums.firstIndex(where: { $0.mergeKey == part.long.mergeKey }) else { sums.append(part.long); continue }
            sums[place] = part.long.holding(sums[place].quantity + part.long.quantity)
        }
        return sums
    }
}

/// The calls and the shares of one stock in an account, each contract once, and what covers what.
public struct HeldCalls: Sendable, Hashable {
    private struct Lot: Sendable, Hashable {
        var leg: StrategyLeg
        var expiry: String { String((leg.expiryId ?? "").prefix(8)) }
        var strike: Double { leg.strike ?? 0 }
        /// Contracts, always more than zero.
        var count: Int
    }

    /// More than zero is held or bought, less is sold or waits to be sold. What a working order still sells is taken off.
    private let calls: [StrategyLeg]
    private let shares: Int

    /// `nil` when the account has no call of `symbol`. Contracts of another size than 100 shares cover nothing here.
    public init?(of symbol: String, positions: [Position], workingOrders: [Order] = []) {
        var sums: [String: StrategyLeg] = [:]
        func add(_ contract: Contract?, _ quantity: Int) {
            guard let contract, contract.symbol == symbol, let option = contract.option, option.right == .call, !contract.isAdjustedOption else { return }
            let leg = StrategyLeg.option(
                right: .call, strike: option.strike, quantity: quantity, expiryId: option.expiry, symbol: symbol, multiplier: option.multiplier
            )
            sums[leg.mergeKey] = leg.with((sums[leg.mergeKey]?.quantity ?? 0) + quantity)
        }
        let ours = positions.filter { $0.contract.symbol == symbol }
        for position in ours { add(position.contract, position.quantity.wholeShares) }
        // An order that buys a call covers nothing before it fills.
        for order in workingOrders.fillingTogether(of: symbol) {
            if order.isCombo {
                for leg in order.comboLegs where leg.side == .sell { add(leg.contract, -leg.ratio * order.remainingQuantity.wholeShares) }
            } else if order.side == .sell {
                add(order.contract, -order.remainingQuantity.wholeShares)
            }
        }
        calls = sums.sorted { $0.key < $1.key }.map(\.value).filter { $0.quantity != 0 }
        guard !calls.isEmpty else { return nil }
        shares = ours.filter { $0.contract.kind != .option }.reduce(Decimal.zero) { $0 + $1.quantity }.wholeShares
    }

    /// The long calls behind the calls that `trades` sell anew. A sold leg that ends a long call opens nothing, and a leg that buys a sold
    /// call back frees what covered it. `nil` when none is needed, or none is there.
    public func covering(_ trades: [StrategyLeg]) -> LongCallCover? {
        var account = Dictionary(uniqueKeysWithValues: calls.map { ($0.mergeKey, $0) })
        var shares = shares
        var new: [Lot] = [], own: [Lot] = []
        for trade in trades where !trade.isHeld {
            guard trade.kind == .option else { shares += trade.quantity; continue }
            guard trade.right == .call, trade.quantity != 0 else { continue }
            let key = Self.key(trade), before = account[key]?.quantity ?? 0
            let ends = (before > 0) != (trade.quantity > 0) ? min(abs(before), abs(trade.quantity)) : 0
            if ends > 0 { account[key] = trade.with(before > 0 ? before - ends : before + ends) }
            guard abs(trade.quantity) > ends else { continue }
            let lot = Lot(leg: trade, count: abs(trade.quantity) - ends)
            if trade.quantity < 0 { new.append(lot) } else { own.append(lot) }
        }
        guard !new.isEmpty else { return nil }
        var longs = account.values.filter { $0.quantity > 0 }.map { Lot(leg: $0, count: $0.quantity) }
        let sold = account.values.filter { $0.quantity < 0 }.map { Lot(leg: $0, count: -$0.quantity) }
        // The calls that were sold before keep what covers them: long calls first, so that the most shares are left, as `freeShares` counts.
        _ = Self.match(sold, longs: &longs, shares: &shares, sharesFirst: false)
        var none = 0
        let open = Self.match(new, longs: &own, shares: &none, sharesFirst: false).naked
        let parts = Self.match(open, longs: &longs, shares: &shares, sharesFirst: true).parts
        return parts.isEmpty ? nil : LongCallCover(parts: parts, soldAnew: new.reduce(0) { $0 + $1.count })
    }

    /// The calls that were sold before and count on `long`, once `count` of it are gone and `sharesBought` shares have come instead: those
    /// that then have only shares behind them, and those that have nothing. Of each contract its number.
    public func soldCalls(without long: Contract, count: Int, sharesBought: Int = 0) -> (onShares: [StrategyLeg], naked: [StrategyLeg]) {
        guard let option = long.option, option.right == .call else { return ([], []) }
        let gone = StrategyLeg.option(right: .call, strike: option.strike, quantity: count, expiryId: option.expiry, symbol: long.symbol)
        func covers(_ calls: [StrategyLeg], _ held: Int) -> (naked: [String: Int], long: [String: Int]) {
            var longs = calls.filter { $0.quantity > 0 }.map { Lot(leg: $0, count: $0.quantity) }
            var shares = held
            let sold = calls.filter { $0.quantity < 0 }.map { Lot(leg: $0, count: -$0.quantity) }
            let result = Self.match(sold, longs: &longs, shares: &shares, sharesFirst: false)
            return (
                Dictionary(result.naked.map { ($0.leg.mergeKey, $0.count) }, uniquingKeysWith: +),
                Dictionary(result.used.map { ($0.leg.mergeKey, $0.count) }, uniquingKeysWith: +)
            )
        }
        let before = covers(calls, shares)
        let left = calls.map { $0.mergeKey == gone.mergeKey ? $0.with(max(0, $0.quantity - count)) : $0 }
        let after = covers(left, shares + sharesBought)
        var onShares: [StrategyLeg] = [], naked: [StrategyLeg] = []
        for call in calls where call.quantity < 0 {
            let key = call.mergeKey
            let bare = max(0, (after.naked[key] ?? 0) - (before.naked[key] ?? 0))
            let lost = max(0, (before.long[key] ?? 0) - (after.long[key] ?? 0))
            if bare > 0 { naked.append(call.with(-bare)) }
            if lost > bare { onShares.append(call.with(bare - lost)) }
        }
        return (onShares, naked)
    }

    private static func key(_ leg: StrategyLeg) -> String {
        StrategyLeg.option(right: .call, strike: leg.strike ?? 0, quantity: 1, expiryId: String((leg.expiryId ?? "").prefix(8))).mergeKey
    }

    /// Gives every sold call what covers it. The one that lives longest has the fewest long calls to choose from, so it comes first, and
    /// of one day the lowest strike, which loses most. A long call that leaves no loss goes before one that does, the nearest strike first.
    private static func match(
        _ sold: [Lot], longs: inout [Lot], shares: inout Int, sharesFirst: Bool
    ) -> (parts: [LongCallCover.Part], used: [Lot], naked: [Lot]) {
        var parts: [LongCallCover.Part] = [], used: [Lot] = [], naked: [Lot] = []
        for call in sold.sorted(by: { ($1.expiry, $0.strike) < ($0.expiry, $1.strike) }) {
            var open = call.count
            func takeShares() {
                let whole = min(open, max(0, shares) / 100)
                shares -= whole * 100
                open -= whole
            }
            if sharesFirst { takeShares() }
            let fitting = longs.indices.filter { longs[$0].expiry >= call.expiry }.sorted { one, other in
                func rank(_ lot: Lot) -> (Int, Double, String) { (lot.strike > call.strike ? 1 : 0, abs(lot.strike - call.strike), lot.expiry) }
                return rank(longs[one]) < rank(longs[other])
            }
            for place in fitting where open > 0 && longs[place].count > 0 {
                let part = min(open, longs[place].count)
                longs[place].count -= part
                open -= part
                parts.append(LongCallCover.Part(long: longs[place].leg.holding(part), soldStrike: call.strike))
                used.append(Lot(leg: call.leg, count: part))
            }
            if !sharesFirst { takeShares() }
            if open > 0 { naked.append(Lot(leg: call.leg, count: open)) }
        }
        return (parts, used, naked)
    }
}

extension StrategyLeg {
    /// The same leg with another number.
    func with(_ quantity: Int) -> StrategyLeg { copy(quantity, isHeld: isHeld) }

    /// `quantity` of this contract as a leg that the account holds.
    public func holding(_ quantity: Int) -> StrategyLeg { copy(quantity, isHeld: true) }

    private func copy(_ quantity: Int, isHeld: Bool) -> StrategyLeg {
        StrategyLeg(
            kind: kind, symbol: symbol, right: right, strike: strike, expiryId: expiryId, dte: dte, quantity: quantity, price: price, bid: bid,
            ask: ask, impliedVolatility: impliedVolatility, greeks: greeks, multiplier: multiplier, isHeld: isHeld
        )
    }
}

extension [StrategyLeg] {
    /// What the long calls are worth that cover a sold one here and are not traded themselves: that is no loss that the order adds.
    var valueOfCoveringCalls: Double {
        reduce(0) { sum, leg in
            guard leg.isHeld, leg.kind == .option, leg.quantity > 0, !contains(where: { !$0.isHeld && $0.mergeKey == leg.mergeKey }) else { return sum }
            return sum + Double(leg.quantity * leg.multiplier) * (leg.price ?? 0)
        }
    }
}
