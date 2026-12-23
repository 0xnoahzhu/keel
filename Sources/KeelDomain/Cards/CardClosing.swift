import Foundation

/// A trade that closed something, with what the shares or contracts had cost and the day their round began (`PLAN.md` `A61`).
///
/// IBKR's statement says the realized result, not the cost: that one is worked out of it. A round begins on the day a holding
/// goes from none to some.
public struct CardClosing: Sendable, Hashable {
    public let trade: RecordedTrade
    /// Whether what was held was bought first. A short sale was not.
    public let isLong: Bool
    /// What the trade closed. Less than its quantity when the rest of it opened the other way round.
    public let quantity: Decimal
    /// What was paid for it with commission; for a short sale, what the sale brought in after commission.
    public let basis: Decimal
    /// `nil` when the purchase stands in no statement that was imported.
    public let began: TradeDate?
    /// What was still held afterwards, as far as the round is known.
    public let left: Decimal

    public var realized: Decimal { trade.realizedProfit ?? 0 }

    /// The cost of one share.
    public var averageCost: Decimal {
        quantity == 0 ? 0 : basis / (quantity * Decimal(trade.contract.multiplier))
    }

    /// The result by what was paid or received. `nil` where nothing was.
    public var percent: Decimal? { basis > 0 ? realized / basis * 100 : nil }

    /// Exercised or assigned: IBKR puts the premium into the price of the shares, so the option has no result of its own.
    public var isDelivery: Bool { trade.optionEnd == .exercised || trade.optionEnd == .assigned }
}

/// Every closing trade of a history, found by its own identity.
public struct CardClosings: Sendable {
    private let byTrade: [RecordedTrade.ID: CardClosing]

    /// What is held of one contract while the trades go by.
    private struct Holding {
        var quantity: Decimal = 0
        var began: TradeDate?
    }

    private struct Name: Hashable {
        let name: String
        let option: RecordedContract.Option?
    }

    public subscript(id: RecordedTrade.ID) -> CardClosing? { byTrade[id] }

    /// - Parameter trades: of one account, in any order.
    public init(_ trades: [RecordedTrade]) {
        var holdings: [Holding] = [], places: [Name: Int] = [:], found: [RecordedTrade.ID: CardClosing] = [:]
        // Of two in the same second the one that opens goes first.
        let ordered = trades.enumerated().sorted {
            ($0.element.time, $0.element.realizedProfit == nil ? 0 : 1, $0.offset) < ($1.element.time, $1.element.realizedProfit == nil ? 0 : 1, $1.offset)
        }
        for (_, trade) in ordered {
            let names = trade.contract.names.map { Name(name: $0, option: trade.contract.option) }
            let place = names.lazy.compactMap { places[$0] }.first ?? holdings.count
            if place == holdings.count { holdings.append(Holding()) }
            for name in names { places[name] = place }

            let before = holdings[place].quantity
            let isAgainst = before != 0 && (before > 0) != (trade.signedQuantity > 0)
            // Only a trade that says so turns a holding. Without the code the holding was changed by something that is no trade (a split).
            let turns = isAgainst && trade.opens && trade.quantity > abs(before)
            var after = before + trade.signedQuantity
            // More went than anybody saw come: the day of the purchase is not known.
            let isMoreThanKnown = isAgainst && !turns && trade.quantity > abs(before)
            if isMoreThanKnown { after = 0 }

            if let realized = trade.realizedProfit {
                let quantity = turns ? abs(before) : trade.quantity
                let share = trade.quantity == 0 ? 1 : quantity / trade.quantity
                let value = abs(trade.amount) * share, commission = trade.commission * share
                // A sale: proceeds, less commission and cost, is the result. A purchase that closes a short sale is its mirror.
                let basis = trade.side == .sell ? value + commission - realized : value - commission + realized
                found[trade.id] = CardClosing(
                    trade: trade, isLong: trade.side == .sell, quantity: quantity, basis: basis,
                    began: isAgainst && !isMoreThanKnown ? holdings[place].began : nil, left: isAgainst && !turns ? abs(after) : 0
                )
            }
            if after == 0 {
                holdings[place].began = nil
            } else if before == 0 || turns {
                // A sale that closes something nobody saw opened begins no round.
                if trade.realizedProfit != nil, !turns { after = 0 } else { holdings[place].began = trade.tradeDate }
            }
            holdings[place].quantity = after
        }
        byTrade = found
    }

    /// The day the holding that is there now began, as far as the trades say: `nil` when they do not add up to `quantity`.
    public static func beginning(of contract: RecordedContract, holding quantity: Decimal, in trades: [RecordedTrade]) -> TradeDate? {
        var held: Decimal = 0, began: TradeDate?
        for trade in trades.filter({ $0.contract.isSame(as: contract) }).sorted(by: { $0.time < $1.time }) {
            let before = held
            held += trade.signedQuantity
            if held == 0 { began = nil } else if before == 0 || (before > 0) != (held > 0) { began = trade.tradeDate }
        }
        return held == quantity ? began : nil
    }
}
