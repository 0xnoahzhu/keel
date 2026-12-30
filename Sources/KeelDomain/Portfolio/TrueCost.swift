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
            amount: -signed * Self.exact(fill.price) * Decimal(fill.contract.multiplier),
            commission: fill.commission.map { -Self.exact($0) } ?? 0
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

    /// Diluted cost per share including settled options and dividends (`design/r13/DILUTED-COST.md`).
    /// `nil` when option trades do not add up.
    public func perShare(with extras: TrueCostExtras) -> Decimal? {
        guard let extra = extras.net else { return nil }
        return -(currentRound.net + closedNet + extra) / quantity
    }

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

/// Settled options and paid dividends of one stock, beside its diluted cost (`design/r13/DILUTED-COST.md`).
/// Everything is exact `Decimal`; the diluted cost of the stock itself is untouched.
public struct TrueCostExtras: Sendable, Hashable {
    /// One option contract of the stock, its trades in chronological order and what is held now.
    public struct OptionSeries: Sendable, Hashable {
        public let trades: [TrueCostTrade]
        /// Below zero when short; 0 when no contract is held now.
        public let held: Decimal

        public init(trades: [TrueCostTrade], held: Decimal = 0) {
            self.trades = trades
            self.held = held
        }
    }

    public enum OptionsOutcome: Sendable, Hashable {
        /// Settled options (closed, expired, assigned, exercised, or partly closed at the average of their opening).
        /// `net` is money received less money paid, commissions included; `hasSettled` is `true` when any part closed.
        case settled(net: Decimal, hasSettled: Bool)
        /// The trades of at least one option do not add up to what is held now (e.g., opened before the first statement).
        case mismatch

        public var net: Decimal? {
            if case .settled(let net, _) = self { net } else { nil }
        }

        public var hasSettled: Bool {
            if case .settled(_, let settled) = self { settled } else { false }
        }
    }

    public static let none = TrueCostExtras(options: .settled(net: 0, hasSettled: false), hasOpenOptions: false, dividends: 0)

    public let options: OptionsOutcome
    /// `true` while any option of this stock is still open (`held != 0`).
    public let hasOpenOptions: Bool
    /// Paid dividends less withholding tax, plus payments in lieu (negative when paid on a short position).
    public let dividends: Decimal

    public init(options: OptionsOutcome, hasOpenOptions: Bool, dividends: Decimal) {
        self.options = options
        self.hasOpenOptions = hasOpenOptions
        self.dividends = dividends
    }

    public var hasDividends: Bool { dividends != 0 }

    /// Whether the line below the diluted cost is shown at all.
    public var isShown: Bool {
        switch options {
        case .mismatch: true
        case .settled(_, let hasSettled): hasSettled || hasDividends
        }
    }

    /// Combined money of settled options and dividends, or `nil` when options do not add up.
    public var net: Decimal? {
        guard case .settled(let optionNet, _) = options else { return nil }
        return optionNet + dividends
    }

    /// Works out the settled option money and net dividends of one stock from exact decimals.
    public static func evaluate(
        options: some Sequence<OptionSeries>,
        dividends: some Sequence<Decimal>
    ) -> TrueCostExtras {
        var settledNet: Decimal = 0
        var hasSettled = false
        var hasOpenOptions = false
        var isMismatch = false

        for series in options {
            if series.held != 0 { hasOpenOptions = true }
            let trades = series.trades.filter { $0.signedQuantity != 0 }
            if trades.isEmpty { continue }

            let sum = trades.reduce(Decimal(0)) { $0 + $1.signedQuantity }
            if sum != series.held {
                // An option opened before the first statement that was only added to and never closed is purely open.
                let isPureOpenAddition = series.held != 0
                    && abs(sum) < abs(series.held)
                    && trades.allSatisfy { ($0.signedQuantity > 0) == (series.held > 0) }
                if !isPureOpenAddition {
                    isMismatch = true
                }
                continue
            }

            var openQuantity: Decimal = 0
            var openCashFlow: Decimal = 0
            var roundCashFlow: Decimal = 0
            var roundSettled: Decimal = 0

            func take(_ trade: TrueCostTrade) {
                let cashFlow = trade.amount + trade.commission
                if openQuantity == 0 || (openQuantity > 0) == (trade.signedQuantity > 0) {
                    openQuantity += trade.signedQuantity
                    openCashFlow += cashFlow
                    roundCashFlow += cashFlow
                } else {
                    let closing = abs(trade.signedQuantity)
                    let openAbs = abs(openQuantity)
                    if closing == openAbs {
                        // A fully closed round sums its exact cash flows with zero division rounding.
                        settledNet += roundCashFlow + cashFlow
                        hasSettled = true
                        openQuantity = 0
                        openCashFlow = 0
                        roundCashFlow = 0
                        roundSettled = 0
                    } else {
                        // Partly closed: only the closed part counts, at the average of its opening.
                        let openingPart = openCashFlow * closing / openAbs
                        roundSettled += openingPart + cashFlow
                        hasSettled = true
                        openCashFlow -= openingPart
                        openQuantity += trade.signedQuantity
                        roundCashFlow += cashFlow
                    }
                }
            }

            for trade in trades {
                let turns = openQuantity != 0
                    && (openQuantity > 0) != (trade.signedQuantity > 0)
                    && abs(trade.signedQuantity) > abs(openQuantity)
                if turns {
                    let (end, start) = trade.split(at: abs(openQuantity))
                    take(end)
                    take(start)
                } else {
                    take(trade)
                }
            }
            if openQuantity != 0 {
                settledNet += roundSettled
            }
        }

        let dividendSum = dividends.reduce(Decimal(0), +)
        return TrueCostExtras(
            options: isMismatch ? .mismatch : .settled(net: settledNet, hasSettled: hasSettled),
            hasOpenOptions: hasOpenOptions,
            dividends: dividendSum
        )
    }
}
