import Foundation

/// One trade of a stock, as far as its diluted cost needs it.
public struct TrueCostTrade: Sendable, Hashable {
    /// The day of the trade in New York.
    public let day: TradeDate
    /// Below zero for a sale.
    public let signedQuantity: Decimal
    /// What it brought before commission: below zero for a purchase.
    public let amount: Decimal
    /// Below zero for a cost.
    public let commission: Decimal

    public init(day: TradeDate, signedQuantity: Decimal, amount: Decimal, commission: Decimal = 0) {
        self.day = day
        self.signedQuantity = signedQuantity
        self.amount = amount
        self.commission = commission
    }

    public init(_ trade: RecordedTrade) {
        self.init(
            day: EasternWallTime(date: trade.time).calendarDate, signedQuantity: trade.signedQuantity,
            amount: trade.amount, commission: trade.commission
        )
    }

    /// A fill whose commission has not come yet counts without it.
    public init(_ fill: OrderExecution) {
        let signed = fill.side == .buy ? fill.quantity : -fill.quantity
        self.init(
            day: EasternWallTime(date: fill.timestamp).calendarDate, signedQuantity: signed,
            amount: -signed * Self.exact(fill.price), commission: fill.commission.map { -Self.exact($0) } ?? 0
        )
    }

    /// The number that IB wrote, not its nearest binary one.
    private static func exact(_ value: Double) -> Decimal {
        Decimal(string: "\(value)") ?? 0
    }

    /// The first `quantity` of the trade and what is left. The parts add up to the whole exactly.
    fileprivate func split(at quantity: Decimal) -> (TrueCostTrade, TrueCostTrade) {
        let part = signedQuantity < 0 ? -quantity : quantity
        let first = TrueCostTrade(
            day: day, signedQuantity: part, amount: amount * part / signedQuantity, commission: commission * part / signedQuantity
        )
        return (first, TrueCostTrade(
            day: day, signedQuantity: signedQuantity - part, amount: amount - first.amount, commission: commission - first.commission
        ))
    }
}

/// What the shares held now really cost, over every trade that Keel knows of the stock (`design/r13/DILUTED-COST.md`):
/// all money paid for buying less all money received from selling, commissions in both, divided by the shares held.
///
/// It is exact; only what is shown is rounded.
public struct TrueCost: Sendable, Hashable {
    /// What was bought, or sold, in a round.
    public struct Leg: Sendable, Hashable {
        /// Never below zero, as the money.
        public fileprivate(set) var quantity: Decimal = 0
        public fileprivate(set) var money: Decimal = 0

        /// Without commission. `nil` when there was no trade.
        public var averagePrice: Decimal? { quantity > 0 ? money / quantity : nil }
    }

    /// From no shares to no shares. The last one may still be open.
    public struct Round: Sendable, Hashable {
        public let firstDay: TradeDate
        public fileprivate(set) var lastDay: TradeDate
        /// It began with a purchase.
        public let isLong: Bool
        public fileprivate(set) var bought = Leg()
        public fileprivate(set) var sold = Leg()
        /// Money received less money paid, commissions in both. For a closed round this is what it earned.
        public fileprivate(set) var net: Decimal = 0

        fileprivate init(day: TradeDate, isLong: Bool) {
            firstDay = day
            lastDay = day
            self.isLong = isLong
        }

        fileprivate mutating func take(_ trade: TrueCostTrade) {
            if trade.signedQuantity > 0 {
                bought.quantity += trade.signedQuantity
                bought.money -= trade.amount
            } else {
                sold.quantity -= trade.signedQuantity
                sold.money += trade.amount
            }
            net += trade.amount + trade.commission
            lastDay = trade.day
        }
    }

    public enum Outcome: Sendable, Hashable {
        case cost(TrueCost)
        /// The trades do not add up to the shares held: there is no number.
        case mismatch(sum: Decimal, held: Decimal)

        public var cost: TrueCost? {
            if case .cost(let cost) = self { cost } else { nil }
        }
    }

    /// Below zero when short.
    public let quantity: Decimal
    /// The rounds that have ended, earliest first.
    public let closedRounds: [Round]
    /// The round of the shares held now.
    public let currentRound: Round

    /// What the closed rounds earned together.
    public var closedNet: Decimal { closedRounds.reduce(0) { $0 + $1.net } }

    /// For a short position: what one share may cost at most when bought back without a loss on the whole.
    public var perShare: Decimal { -(currentRound.net + closedNet) / quantity }

    /// `trades` in the order of their time; `held` is below zero when short.
    public static func outcome(of trades: some Sequence<TrueCostTrade>, held: Decimal) -> Outcome {
        var closed: [Round] = []
        var open: Round?
        var sum: Decimal = 0

        func put(_ trade: TrueCostTrade) {
            var round = open ?? Round(day: trade.day, isLong: trade.signedQuantity > 0)
            round.take(trade)
            sum += trade.signedQuantity
            if sum == 0 { closed.append(round) }
            open = sum == 0 ? nil : round
        }

        for trade in trades where trade.signedQuantity != 0 {
            let turns = sum != 0 && (sum > 0) != (trade.signedQuantity > 0) && abs(trade.signedQuantity) > abs(sum)
            if turns {
                // It closes a position and opens the opposite one: a part for each round, the commission by shares.
                let (end, start) = trade.split(at: abs(sum))
                put(end)
                put(start)
            } else {
                put(trade)
            }
        }
        guard sum == held, let open else { return .mismatch(sum: sum, held: held) }
        return .cost(TrueCost(quantity: held, closedRounds: closed, currentRound: open))
    }
}
