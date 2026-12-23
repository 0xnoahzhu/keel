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
}
