import Foundation
import KeelDomain

// The long calls of the account behind sold ones (A118): what covers a call that an order sells anew, and which sold calls stand without
// a long call that is exercised or left to lapse.

extension StrategyBuilderViewModel {
    /// The long calls that the calls sold here count on. Shares count first.
    var longCallCover: LongCallCover? {
        let traded = draft.legs.filter { !$0.isHeld }
        guard traded.contains(where: { $0.right == .call && $0.quantity < 0 }) else { return nil }
        return HeldCalls(of: environment.underlying.symbol, positions: environment.positions, workingOrders: environment.workingOrders)?
            .covering(traded)
    }

    /// The same as legs that are held, at the prices of now, as the shares of a covered call are one: the figures are those of the whole.
    var longCallsBehind: [StrategyLeg] {
        (longCallCover?.longs ?? []).map { long in
            if let id = environment.chains.keys.first(where: { $0.prefix(8) == (long.expiryId ?? "").prefix(8) }),
               let strike = long.strike, let chain = environment.chains[id]?.chain, let quote = chain.quote(strike: strike, right: .call) {
                return .option(
                    right: .call, strike: strike, quantity: long.quantity, price: quote.mid, bid: quote.bid, ask: quote.ask,
                    impliedVolatility: quote.impliedVolatility,
                    greeks: OptionGreeks(
                        impliedVolatility: quote.impliedVolatility, delta: quote.delta, gamma: quote.gamma, theta: quote.theta, vega: quote.vega
                    ),
                    dte: Double(chain.dte), expiryId: long.expiryId, symbol: long.symbol, multiplier: long.multiplier
                ).holding(long.quantity)
            }
            // Its chain is not open: the price IBKR gives for the position.
            let position = environment.positions.first { position in
                guard let option = position.contract.option, position.contract.symbol == long.symbol else { return false }
                return option.right == .call && option.strike == long.strike && option.expiry == long.expiryId
            }
            return StrategyLeg.option(
                right: .call, strike: long.strike ?? 0, quantity: long.quantity, price: position?.marketPrice, expiryId: long.expiryId,
                symbol: long.symbol, multiplier: long.multiplier
            ).holding(long.quantity)
        }
    }
}

extension TradingPhrases {
    /// `"2 × NVDA Dec 11 200 Call, 1 × NVDA Jan 15 210 Call"`
    func countedLegs(_ legs: [StrategyLeg]) -> String {
        legs.map { "\(KeelFormat.integer(abs($0.quantity))) \u{00D7} \(legName($0))" }
            .joined(separator: localizer.language == .simplifiedChinese ? "\u{FF0C}" : ", ")
    }

    /// `"Covered by long calls you hold: 2 × NVDA Dec 11 200 Call. If the stock rises, they lose $1,000.00 together at most, …"`
    func words(for cover: LongCallCover) -> String {
        let names = countedLegs(cover.longs)
        let first = cover.covered < cover.soldAnew
            ? localizer.format("longcalls.some", KeelFormat.integer(cover.covered), KeelFormat.integer(cover.soldAnew), names)
            : localizer.format("longcalls.all", names)
        let second = cover.largestLoss > 0
            ? localizer.format("longcalls.loss", KeelFormat.usd(cover.largestLoss)) : localizer.string("longcalls.noLoss")
        return first + (localizer.language == .simplifiedChinese ? "" : " ") + second
    }
}

extension OrderReviewViewModel {
    /// What covers the calls that this order sells anew, when it is not their shares alone, and what the pairs can lose. Nothing to tick.
    var longCallCoverLine: [ReviewWarning] {
        let cover: LongCallCover?
        switch kind {
        case .combo: cover = combo?.builder?.longCallCover
        case .place:
            guard let draft = remainingDraft, draft.isOption, !draft.isCombo, draft.side == .sell else { return [] }
            cover = environment.heldCalls?.covering([StrategyLeg(tradedBy: draft)])
        default: cover = nil
        }
        return cover.map { [ReviewWarning(id: "longCalls", text: environment.phrases.words(for: $0), mustTick: false)] } ?? []
    }

    /// A long call that is exercised or lapses covers nothing any more: the sold calls that counted on it, by their names.
    var soldCallsWithoutLongWarning: [ReviewWarning] {
        guard kind == .exercise, let exercise, exercise.contract.option?.right == .call, let calls = environment.heldCalls else { return [] }
        // Whoever exercises gets the shares, and they stand behind the sold calls instead.
        let bought = exercise.action == .exercise ? exercise.quantity * (exercise.contract.option?.multiplier ?? 100) : 0
        let left = calls.soldCalls(without: exercise.contract, count: exercise.quantity, sharesBought: bought)
        let phrases = environment.phrases, localizer = environment.localizer
        var lines: [ReviewWarning] = []
        if !left.naked.isEmpty {
            lines.append(ReviewWarning(id: "soldCalls", text: localizer.format("longcalls.gone.naked", phrases.countedLegs(left.naked)), mustTick: true))
        }
        if !left.onShares.isEmpty {
            lines.append(ReviewWarning(id: "soldCallsOnShares", text: localizer.format("longcalls.gone.shares", phrases.countedLegs(left.onShares)), mustTick: false))
        }
        return lines
    }
}

// MARK: - Working Orders on the Legs of a Strategy

extension OrderReviewViewModel {
    /// What a working order still trades of a leg of this strategy, on the same side, so that both together go beyond what is held.
    struct WorkingOnLeg: Sendable, Hashable {
        let contract: Contract
        let side: OrderSide
        let orders: [Order]
        let excess: Decimal
    }

    static func workingOrdersOnLegs(_ combo: ComboReviewSubject) -> [WorkingOnLeg] {
        guard combo.draft.isCombo, let account = combo.builder?.environment else { return [] }
        return combo.draft.comboLegs.compactMap { leg in
            guard let contract = leg.contract else { return nil }
            let held = account.positions.filter { $0.contract.holdingKey == contract.holdingKey }.reduce(Decimal.zero) { $0 + $1.quantity }
            // A leg that opens something is one more order, as it is for a single contract.
            guard leg.side == .sell ? held > 0 : held < 0 else { return nil }
            let orders = competing(account.workingOrders, contract: contract, reviewed: nil).filter { $0.remaining(leg.side, of: contract) > 0 }
            let working = orders.reduce(Decimal.zero) { $0 + $1.remaining(leg.side, of: contract) }
            let excess = Decimal(leg.ratio * combo.draft.quantity) + working - abs(held)
            return working > 0 && excess > 0 ? WorkingOnLeg(contract: contract, side: leg.side, orders: orders, excess: excess) : nil
        }
    }

    /// One line to tick for each leg, as an order for one contract has.
    var workingOrdersOnLegsWarnings: [ReviewWarning] {
        guard let combo else { return [] }
        let phrases = environment.phrases
        return Self.workingOrdersOnLegs(combo).map { leg in
            ReviewWarning(
                id: "working-\(leg.contract.holdingKey)",
                text: environment.localizer.format(
                    leg.side == .sell ? "strategy.working.sell" : "strategy.working.buy", phrases.contractLabel(leg.contract),
                    names(of: leg.orders), KeelFormat.quantity(leg.excess)
                ),
                mustTick: true
            )
        }
    }
}
