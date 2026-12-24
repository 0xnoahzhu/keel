import Foundation

/// What covers the short options of an account, for Keel's estimate of their maintenance margin (`A93`).
///
/// A short option that a long one of the same underlying or held shares stand behind needs the width between the two at most, not a
/// fifth of the price of the shares. A long option covers a short one of the same right when it does not end before it.
struct ShortOptionCover: Sendable {
    /// What one short position still needs.
    struct Need: Sendable, Hashable {
        /// The widths of the spreads, with the shares behind each of them.
        var spreads: [Spread] = []
        /// The shares nothing covers.
        var nakedShares = 0.0
        /// Keel cannot tell what IBKR asks for: an adjusted contract, or calls and puts both sold without cover, of which IBKR counts
        /// the dearer side only.
        var isUnclear = false

        struct Spread: Sendable, Hashable {
            var width: Double
            var shares: Double
        }

        /// The estimate at the price `spot` of the underlying; `nil` when Keel cannot tell.
        func margin(spot: Double?, nakedShare: Double) -> Double? {
            guard !isUnclear else { return nil }
            if nakedShares == 0, spreads.allSatisfy({ $0.width == 0 }) { return 0 }
            guard let spot else { return nil }
            let naked = spot * nakedShare
            return spreads.reduce(nakedShares * naked) { $0 + min($1.width, naked) * $1.shares }
        }
    }

    private struct Lot {
        let id: String
        let strike: Double
        let expiry: String
        var shares: Double
    }

    private(set) var needs: [String: Need] = [:]

    init(positions: [Position]) {
        let groups = Dictionary(grouping: positions.filter { $0.quantity != 0 }) { "\($0.accountId) \($0.contract.symbol)" }
        for group in groups.values { cover(group) }
    }

    private mutating func cover(_ positions: [Position]) {
        let options = positions.filter { $0.contract.option != nil }
        guard options.contains(where: { $0.quantity < 0 }) else { return }
        let held = positions.filter { $0.contract.kind == .stock || $0.contract.kind == .etf }
            .reduce(0.0) { $0 + Double($1.quantity) }
        for position in options where position.quantity < 0 && position.contract.isAdjustedOption {
            needs[position.id] = Need(isUnclear: true)
        }
        // Bought shares stand behind sold calls, sold ones behind sold puts.
        match(.call, in: options, shares: Self.wholeLots(held))
        match(.put, in: options, shares: Self.wholeLots(-held))

        let naked = options.filter { (needs[$0.id]?.nakedShares ?? 0) > 0 }
        if Set(naked.compactMap { $0.contract.option?.right }).count > 1 {
            for position in naked { needs[position.id]?.isUnclear = true }
        }
    }

    private mutating func match(_ right: OptionRight, in options: [Position], shares held: Double) {
        func lots(short: Bool) -> [Lot] {
            options.compactMap { position in
                guard let option = position.contract.option, option.right == right, (position.quantity < 0) == short,
                      !position.contract.isAdjustedOption else { return nil }
                return Lot(
                    id: position.id, strike: option.strike, expiry: option.expiry,
                    shares: abs(Double(position.quantity)) * Double(position.multiplier)
                )
            }
        }
        /// How much the long strike is worse than the short one, per share; zero or less costs nothing.
        func width(_ short: Lot, _ long: Lot) -> Double { right == .call ? long.strike - short.strike : short.strike - long.strike }

        // The ones that are hardest to cover choose first: the lowest call, the highest put.
        var shorts = lots(short: true).sorted { right == .call ? $0.strike < $1.strike : $0.strike > $1.strike }
        var longs = lots(short: false)
        var held = held
        for short in shorts { needs[short.id] = Need() }

        func take(freeOnly: Bool) {
            for place in shorts.indices {
                let candidates = longs.indices
                    .filter { longs[$0].expiry >= shorts[place].expiry && (!freeOnly || width(shorts[place], longs[$0]) <= 0) }
                    // The nearest strike first: a better one may be needed by the next.
                    .sorted { abs(width(shorts[place], longs[$0])) < abs(width(shorts[place], longs[$1])) }
                for other in candidates where shorts[place].shares > 0 && longs[other].shares > 0 {
                    let part = min(shorts[place].shares, longs[other].shares)
                    let width = max(0, width(shorts[place], longs[other]))
                    needs[shorts[place].id]?.spreads.append(Need.Spread(width: width, shares: part))
                    shorts[place].shares -= part
                    longs[other].shares -= part
                }
            }
        }
        take(freeOnly: true)
        for place in shorts.indices where held > 0 && shorts[place].shares > 0 {
            let part = min(held, shorts[place].shares)
            shorts[place].shares -= part
            held -= part
        }
        take(freeOnly: false)
        for short in shorts { needs[short.id]?.nakedShares = short.shares }
    }

    /// Fifty shares cover no contract of a hundred.
    private static func wholeLots(_ shares: Double) -> Double { max(0, (shares / 100).rounded(.down) * 100) }
}
