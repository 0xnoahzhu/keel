import Foundation

// Which contract stands in which row of a chain, and which volatility a chain goes by (`A93`).

extension Contract {
    /// An option that a split, a merger or a special dividend adjusted: it delivers something else than 100 shares.
    public var isAdjustedOption: Bool {
        guard let option else { return false }
        return option.multiplier != 100 || Self.isAdjustedClass(option.tradingClass, of: symbol)
    }

    /// IBKR writes the class of the standard options as the symbol, without its space.
    public static func isAdjustedClass(_ tradingClass: String?, of symbol: String) -> Bool {
        tradingClass.map { $0 != symbol.filter { $0 != " " } } ?? false
    }
}

extension OptionChainRow {
    /// An adjusted contract that has its own row beside the standard ones.
    public var standsBeside: Bool { place != strike }

    public func contract(_ right: OptionRight) -> Contract? { right == .call ? callContract : putContract }

    public func quote(_ right: OptionRight) -> OptionChainQuote { right == .call ? call : put }

    /// Whether there is such a contract: a row whose contracts the broker named may have one side only.
    public func isListed(_ right: OptionRight) -> Bool {
        !isBeingLookedUp && ((callContract == nil && putContract == nil) || contract(right) != nil)
    }

    /// The same row with other figures: it stays the row of its contracts.
    public func replacing(
        call: OptionChainQuote? = nil, put: OptionChainQuote? = nil, spot: Double, expectedMove: Double
    ) -> OptionChainRow {
        OptionChainRow(
            strike: strike, call: call ?? self.call, put: put ?? self.put, spot: spot, expectedMove: expectedMove,
            isAdjustedNonStandard: isAdjustedNonStandard, callContract: callContract, putContract: putContract, place: place,
            isBeingLookedUp: isBeingLookedUp
        )
    }
}

extension OptionChain {
    /// The row called `place` in the table.
    public func row(at place: Double) -> OptionChainRow? {
        rows.first { $0.place == place }
    }

    /// Where `contract` stands. A chain that names its contracts is asked for the contract itself; one that does not has standard
    /// contracts only, and the strike says which.
    public func index(of contract: Contract) -> Int? {
        guard let option = contract.option, option.expiry == expiryId else { return nil }
        let sameStrike = rows.indices.filter { abs(rows[$0].strike - option.strike) < 1e-6 }
        if let named = sameStrike.first(where: { rows[$0].contract(option.right)?.id == contract.id }) { return named }
        guard option.multiplier == 100 else { return nil }
        return sameStrike.first { !rows[$0].isAdjustedNonStandard && rows[$0].contract(option.right) == nil }
    }

    /// The figures of `contract` in this chain.
    public func quote(of contract: Contract) -> OptionChainQuote? {
        guard let right = contract.option?.right else { return nil }
        return index(of: contract).map { rows[$0].quote(right) }
    }

    /// The options whose volatility stands for the whole expiry: those of the strike nearest to `price`. An adjusted contract
    /// delivers something else and says nothing about it.
    public func rowAtTheMoney(price: Double) -> OptionChainRow? {
        rows.filter { !$0.isAdjustedNonStandard && !$0.isBeingLookedUp }.min { abs($0.strike - price) < abs($1.strike - price) }
    }

    /// Whether IBKR has yet to say of some strikes if this expiry has them (`A113`).
    public var isBeingLookedUp: Bool { rows.contains(where: \.isBeingLookedUp) }

    /// The standard strikes the expiry has, as far as it is known.
    public var listedStrikes: [Double] { rows.filter { !$0.isAdjustedNonStandard && !$0.isBeingLookedUp }.map(\.strike) }

    /// The volatility of the options at the money at `price`: of the call, and where IBKR has none for it of the put, preferring a
    /// live streaming leg over a standing one-time quote. `nil` while neither has one.
    public func volatilityAtTheMoney(price: Double) -> Double? {
        guard let row = rowAtTheMoney(price: price) else { return nil }
        let legs = [row.call, row.put]
        return (legs.filter { $0.standingSince == nil } + legs.filter { $0.standingSince != nil })
            .lazy.compactMap(\.impliedVolatility).first { $0 > 0 }
    }
}
