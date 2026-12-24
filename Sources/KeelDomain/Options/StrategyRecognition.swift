import Foundation

// The name of a combination comes from its legs, and from here alone: IB keeps no name for an order, so the order that comes back is
// called what the builder, the review and the note called it only when all of them read the same legs the same way.

extension StrategyTemplateId {
    /// The strategy these legs are, whatever their order. `nil` for a combination without a name of its own.
    public static func recognized(in legs: [ComboOrderLeg]) -> StrategyTemplateId? {
        let options = legs.compactMap { leg -> OptionLeg? in
            guard let option = leg.contract?.option else { return nil }
            return OptionLeg(right: option.right, strike: option.strike, expiry: option.expiry, side: leg.side, ratio: leg.ratio, multiplier: option.multiplier)
        }
        let shares = legs.filter { $0.contract.map { $0.kind != .option } ?? false }
        guard options.count + shares.count == legs.count, Set(options.map(\.expiry)).count == 1 else { return nil }

        if let stock = shares.first {
            guard shares.count == 1, options.count == 1, let option = options.first, stock.side == .buy,
                  stock.ratio == option.ratio * option.multiplier
            else { return nil }
            switch (option.right, option.side) {
            case (.call, .sell): return .coveredCall
            case (.put, .buy): return .protectivePut
            default: return nil
            }
        }
        guard Set(options.map(\.ratio)).count == 1 else { return nil }
        let calls = options.filter { $0.right == .call }.sorted { $0.strike < $1.strike }
        let puts = options.filter { $0.right == .put }.sorted { $0.strike < $1.strike }
        switch (puts.count, calls.count) {
        case (0, 2):
            return calls[0].strike < calls[1].strike && calls.map(\.side) == [.buy, .sell] ? .bullCallSpread : nil
        case (1, 1):
            return puts[0].strike == calls[0].strike && puts[0].side == .buy && calls[0].side == .buy ? .straddle : nil
        case (2, 2):
            let isWinged = puts[0].strike < puts[1].strike && puts[1].strike <= calls[0].strike && calls[0].strike < calls[1].strike
            return isWinged && puts.map(\.side) == [.buy, .sell] && calls.map(\.side) == [.sell, .buy] ? .ironCondor : nil
        default:
            return nil
        }
    }

    private struct OptionLeg {
        let right: OptionRight
        let strike: Double
        let expiry: String
        let side: OrderSide
        let ratio: Int
        let multiplier: Int
    }
}

extension Order {
    /// The strategy's name for a combination, read from its legs. `nil` for other orders and for legs without a name of their own.
    public var strategyName: String? { StrategyTemplateId.recognized(in: comboLegs)?.name }

    /// The same beside what is held: an order whose legs all end positions is called after the strategy that it closes (A109), and says so.
    public func strategyName(beside positions: [Position]) -> String? {
        closesWhatIsHeld(of: positions) || hasEndedAsClosing ? ClosingStrategyName.name(ofLegs: comboLegs) : strategyName
    }

    /// Keel sent it to close what was held, and it works no more: what it closed is not among the positions now (A118).
    private var hasEndedAsClosing: Bool { isCombo && status.isTerminal && orderRef == OrderReference.closingStrategy }

    /// Whether every leg of this combination, with what is left of it, only ends something that is held. One that was cancelled without a
    /// fill keeps its name as long as the position stands.
    public func closesWhatIsHeld(of positions: [Position]) -> Bool {
        guard isCombo, remainingQuantity > 0 else { return false }
        return comboLegs.allSatisfy { leg in
            guard let contract = leg.contract else { return false }
            let held = positions.filter { $0.contract.holdingKey == contract.holdingKey }.reduce(Decimal.zero) { $0 + $1.quantity }
            return (held > 0) == (leg.side == .sell) && abs(held) >= Decimal(leg.ratio) * remainingQuantity
        }
    }
}

/// `"Bull Call Spread to close"`: the name of an order of several legs that ends a held strategy. `TradingPhrases.comboName` has it in the
/// language of the app.
public enum ClosingStrategyName {
    static let ending = " to close"
    static let unnamed = "combination"

    /// `legs` as the order trades them; what is held has the other sides.
    public static func name(ofLegs legs: [ComboOrderLeg]) -> String {
        let held = legs.compactMap { leg in
            try? ComboOrderLeg(conId: leg.conId, ratio: leg.ratio, side: leg.side == .buy ? .sell : .buy, contract: leg.contract)
        }
        let template = held.count == legs.count ? StrategyTemplateId.recognized(in: held) : nil
        return (template?.name ?? unnamed) + ending
    }

    /// The strategy in such a name, `nil` for any other name; an empty one has no name of its own.
    public static func strategy(in name: String) -> String? {
        guard name.hasSuffix(ending) else { return nil }
        let strategy = String(name.dropLast(ending.count))
        return strategy == unnamed ? "" : strategy
    }
}
