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
    /// `nil` when the purchase stands in no statement that was imported. Keeps the trade date (for candles).
    public let began: TradeDate?
    /// The written day the round began (`A200`: calendar day for a weekend trade, else `tradeDate`).
    public let beganWritten: TradeDate?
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
        var beganWritten: TradeDate?
    }

    private struct Name: Hashable {
        let name: String
        let option: RecordedContract.Option?
    }

    public subscript(id: RecordedTrade.ID) -> CardClosing? { byTrade[id] }

    /// The fills that closed all that was held and opened the other way round, by their id, with what was held before them. IBKR does not
    /// say it of a fill: it follows from the positions of now, going back over the fills.
    public static func turning(fills: [OrderExecution], positions: [Position]) -> [String: Decimal] {
        var held = Dictionary(positions.map { ($0.contract.id, $0.quantity) }) { first, _ in first }, turned: [String: Decimal] = [:]
        for fill in fills.enumerated().sorted(by: { ($1.element.timestamp, $0.offset) < ($0.element.timestamp, $1.offset) }).map(\.element) {
            let signed = fill.side == .sell ? -abs(fill.quantity) : abs(fill.quantity)
            let before = held[fill.contract.id, default: 0] - signed
            held[fill.contract.id] = before
            if before != 0, (before > 0) != (signed > 0), abs(signed) > abs(before) { turned[fill.id] = before }
        }
        return turned
    }

    /// - Parameters:
    ///   - trades: of one account, in any order.
    ///   - turned: what was held before a trade of today that turned the holding, whether or not the history knows it.
    public init(_ trades: [RecordedTrade], turned: [RecordedTrade.ID: Decimal] = [:], schedule: SessionSchedule = .usEquities) {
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

            if let held = turned[trade.id], held != holdings[place].quantity { holdings[place] = Holding(quantity: held) }
            let before = holdings[place].quantity
            let isAgainst = before != 0 && (before > 0) != (trade.signedQuantity > 0)
            // Only a trade that says so turns a holding. Without the code the holding was changed by something that is no trade (a split).
            let turns = isAgainst && (trade.opens || turned[trade.id] != nil) && trade.quantity > abs(before)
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
                let hasKnownBegin = isAgainst && !isMoreThanKnown
                found[trade.id] = CardClosing(
                    trade: trade, isLong: trade.side == .sell, quantity: quantity, basis: basis,
                    began: hasKnownBegin ? holdings[place].began : nil,
                    beganWritten: hasKnownBegin ? holdings[place].beganWritten : nil,
                    left: isAgainst && !turns ? abs(after) : 0
                )
            }
            if after == 0 {
                holdings[place].began = nil
                holdings[place].beganWritten = nil
            } else if before == 0 || turns {
                // A sale that closes something nobody saw opened begins no round.
                if trade.realizedProfit != nil, !turns {
                    after = 0
                } else {
                    holdings[place].began = trade.tradeDate
                    holdings[place].beganWritten = schedule.namedDay(of: trade)
                }
            }
            holdings[place].quantity = after
        }
        byTrade = found
    }

    /// The day the holding that is there now began, as far as the trades say: `nil` when they do not add up to `quantity`.
    public static func beginning(of contract: RecordedContract, holding quantity: Decimal, in trades: [RecordedTrade]) -> TradeDate? {
        beginningDays(of: contract, holding: quantity, in: trades)?.tradeDate
    }

    /// Both the trade date (for candles) and the written day (`A200`) when the current holding began.
    public static func beginningDays(
        of contract: RecordedContract, holding quantity: Decimal, in trades: [RecordedTrade], schedule: SessionSchedule = .usEquities
    ) -> (tradeDate: TradeDate, written: TradeDate)? {
        var held: Decimal = 0, began: (tradeDate: TradeDate, written: TradeDate)?
        for trade in trades.filter({ $0.contract.isSame(as: contract) }).sorted(by: { $0.time < $1.time }) {
            let before = held
            held += trade.signedQuantity
            if held == 0 {
                began = nil
            } else if before == 0 || (before > 0) != (held > 0) {
                began = (trade.tradeDate, schedule.namedDay(of: trade))
            }
        }
        return held == quantity ? began : nil
    }
}
