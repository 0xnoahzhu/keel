import Foundation
import KeelDomain

/// What one position of a simulated account knows about itself and about today.
struct SessionPositionEntry: Sendable {
    let id: String
    let contract: Contract
    let seedCanonicalDayPnL: Double?
    let seedCanonicalMark: Double?
    let seedPreviousClose: Double?
    let seedInitialRealized: Double?
    let isCanonicalHeldTSLAPut: Bool
    var quantity: Decimal
    var averagePrice: Double
    var deltaUnitsToday: Int
    var deltaCostToday: Double
    var sessionRealizedPnL: Double
    var wasTouchedThisSession: Bool
    /// What the account holds back for this position. The margin of the account is the sum over what is held.
    var margin = SimulatedMargin()
    /// Something was opened today that no closing has met yet: the next closing makes a day trade.
    var hasOpenedToday = false
}

/// One account of the simulated market: all that belongs to it and to no other (`PLAN.md` `A49`). The market has two, each with an IB
/// Gateway of its own. The book of the one that is not on show rests: its orders fill when it is on show again.
struct SimulatedAccountBook: Sendable {
    let accountId: AccountNumber
    let host: String
    let port: Int
    /// The fills the day began with.
    let openingExecutions: [OrderExecution]

    var workingEntries: [SimulatedWorkingOrderEntry]
    var completedOrderRecords: [CompletedOrder]
    var sessionExecutionsNewestFirst: [OrderExecution] = []
    var holdingsByKey: [String: SessionPositionEntry] = [:]
    var holdingKeyOrder: [String] = []
    var sessionCashDelta: Double = 0.0
    var sessionRealizedTotal: Double = 0.0
    var sessionFillCount: Int = 0
    var sessionDayTradeCount: Int = 0
    /// Late refusals of cancels that the next tick tells, with the status the order had before.
    var refusedCancels: [String: (mishap: SimulatedBroker.CancelMishap, before: IBOrderStatus)] = [:]
    /// The figures as IB sent them last, and how many fills there had been then.
    var accountStanding: (figures: AccountFigures, fillCount: Int)?

    /// The account at its first moment. A test market can hold other quantities in the first account than the canonical day, and
    /// more contracts (`LongExpiry`).
    init(
        of accountId: AccountNumber, host: String, port: Int, holding held: [String: Decimal] = [:], longExpiry: LongExpiry? = nil,
        at now: Date
    ) {
        self.accountId = accountId
        self.host = host
        self.port = port
        // The first account has the whole canonical day; any other one a few shares, no order and no fill.
        let isLive = accountId != CanonicalMarket.accountId
        openingExecutions = isLive ? [] : CanonicalMarket.executions
        workingEntries = isLive ? [] : (CanonicalMarket.openOrders + [longExpiry?.order].compactMap(\.self)).map {
            SimulatedWorkingOrderEntry(order: $0, placedTick: -1, placedAt: now)
        }
        completedOrderRecords = isLive ? [] : CanonicalMarket.completedOrdersToday
        for seed in isLive ? CanonicalMarket.rawOtherPositions(of: accountId) : CanonicalMarket.rawPositions {
            guard let contract = seed.isOption ? CanonicalMarket.heldTSLAPutContract : CanonicalMarket.contract(for: seed.symbol)
            else { continue }
            let key = SimulatedSubscriptionTracker.subscriptionKey(for: contract)
            let other = isLive || seed.isOption ? nil : held[seed.symbol]
            holdingsByKey[key] = SessionPositionEntry(
                id: seed.id,
                contract: contract,
                seedCanonicalDayPnL: other.map { KDMath.r2(Double($0) * (seed.canonicalMark - seed.previousClose)) }
                    ?? seed.canonicalDayPnL,
                seedCanonicalMark: seed.canonicalMark,
                seedPreviousClose: seed.previousClose,
                seedInitialRealized: !isLive && seed.id == "AAPL" ? 412.60 : nil,
                isCanonicalHeldTSLAPut: seed.isOption,
                quantity: other ?? Decimal(seed.quantity),
                averagePrice: seed.averagePrice,
                deltaUnitsToday: 0,
                deltaCostToday: 0.0,
                sessionRealizedPnL: 0.0,
                wasTouchedThisSession: false
            )
            holdingKeyOrder.append(key)
        }
        // A test market can also hold what the canonical day does not: bought long ago at a price of 100 (A123).
        let seeded = Set(CanonicalMarket.rawPositions.filter { !$0.isOption }.map(\.symbol))
        for (symbol, quantity) in (isLive ? [:] : held).sorted(by: { $0.key < $1.key }) where !seeded.contains(symbol) {
            guard let instrument = CanonicalMarket.contract(for: symbol) else { continue }
            let key = SimulatedSubscriptionTracker.subscriptionKey(for: instrument)
            holdingsByKey[key] = SessionPositionEntry(
                id: symbol, contract: instrument, seedCanonicalDayPnL: nil, seedCanonicalMark: nil, seedPreviousClose: nil,
                seedInitialRealized: nil, isCanonicalHeldTSLAPut: false, quantity: quantity, averagePrice: 100, deltaUnitsToday: 0,
                deltaCostToday: 0, sessionRealizedPnL: 0, wasTouchedThisSession: false
            )
            holdingKeyOrder.append(key)
        }
        bookSeedMargins()
        guard !isLive, let bought = longExpiry?.held else { return }
        // Paid in full: the margin of the account is the one of the canonical day.
        let key = SimulatedSubscriptionTracker.subscriptionKey(for: bought)
        holdingsByKey[key] = SessionPositionEntry(
            id: bought.id, contract: bought, seedCanonicalDayPnL: nil, seedCanonicalMark: nil, seedPreviousClose: nil,
            seedInitialRealized: nil, isCanonicalHeldTSLAPut: false, quantity: LongExpiry.heldQuantity,
            averagePrice: LongExpiry.heldPrice, deltaUnitsToday: 0, deltaCostToday: 0, sessionRealizedPnL: 0,
            wasTouchedThisSession: false
        )
        holdingKeyOrder.append(key)
    }

    /// The connection to its Gateway ended: the orders go back to work, and nobody hears why.
    mutating func loseRefusals() {
        refusedCancels = refusedCancels.mapValues { (.ignored, $0.before) }
    }

    /// The margin of the account at the start, divided among what it began the day with: the opening figures say what the
    /// options need that expire next, and the shares carry the rest by their value and the rate of their kind.
    private mutating func bookSeedMargins() {
        let account = Self.openingFigures(of: accountId, tick: 0)
        let ratio = account.maintenanceMargin / account.initialMargin
        let forShares = account.postExpiration?.margin ?? account.initialMargin
        let weights = holdingKeyOrder.map { key in
            guard let entry = holdingsByKey[key] else { return 0.0 }
            let value = Double(abs(entry.quantity)) * Double(entry.contract.multiplier) * (entry.seedCanonicalMark ?? entry.averagePrice)
            return entry.contract.kind == .option ? value : TicketCalculator.stockInitialMarginChange(
                contract: entry.contract, side: .buy, heldQuantity: 0, orderQuantity: 1, price: value
            )
        }
        for isOption in [true, false] {
            let group = zip(holdingKeyOrder, weights).filter { (holdingsByKey[$0.0]?.contract.kind == .option) == isOption }
            let sum = group.reduce(0) { $0 + $1.1 }
            guard sum > 0 else { continue }
            for (key, weight) in group {
                let initial = (isOption ? account.initialMargin - forShares : forShares) * weight / sum
                holdingsByKey[key]?.margin = SimulatedMargin(initial: initial, maintenance: initial * ratio)
            }
        }
    }

    /// The figures before anything was traded in this run.
    static func openingFigures(of accountId: AccountNumber, tick: Int) -> AccountFigures {
        accountId == CanonicalMarket.accountId
            ? CanonicalMarket.accountFigures(tick: tick) : CanonicalMarket.otherAccountFigures(of: accountId)
    }
}

extension CanonicalMarket {
    /// An invented number for tests and pictures: LIVE by its form, and never at IBKR. The market of the app never shows it.
    public static let liveAccountId = AccountNumber(written: "U0007306")

    /// Three holdings and no orders, as in the prototype (`parts/move.js`).
    static let rawLivePositions: [RawPositionSeed] = [("QQQ", 40, 498.20), ("MSFT", 25, 431.75), ("AAPL", 60, 214.30)]
        .compactMap { symbol, quantity, average in
            guard let spec = rawSpecsBySymbol[symbol] else { return nil }
            return RawPositionSeed(
                id: symbol, symbol: symbol, isOption: false, quantity: quantity, averagePrice: average, multiplier: 1,
                canonicalMark: spec.last, previousClose: spec.prevClose,
                canonicalDayPnL: KDMath.r2(Double(quantity) * (spec.last - spec.prevClose)),
                canonicalUnrealized: KDMath.r2(Double(quantity) * (spec.last - average))
            )
        }

    /// A third account has one of the three holdings.
    static func rawOtherPositions(of number: AccountNumber) -> [RawPositionSeed] {
        number == liveAccountId ? rawLivePositions : Array(rawLivePositions.suffix(1))
    }

    static func otherAccountFigures(of number: AccountNumber) -> AccountFigures {
        let held = rawOtherPositions(of: number)
        let cash = number == liveAccountId ? 61_240.18 : 18_400.55, dividends = 6.40
        let stocks = KDMath.r2(held.reduce(0) { $0 + Double($1.quantity) * $1.canonicalMark })
        let equity = KDMath.r2(cash + stocks), net = KDMath.r2(equity + dividends)
        let initial = KDMath.r2(stocks * 0.5), maintenance = KDMath.r2(stocks * 0.25)
        guard let figures = try? AccountFigures(
            accountId: number,
            netLiquidation: net,
            dayPnL: KDMath.r2(held.reduce(0) { $0 + $1.canonicalDayPnL }),
            unrealizedPnL: KDMath.r2(held.reduce(0) { $0 + $1.canonicalUnrealized }),
            realizedPnL: 0,
            excessLiquidity: KDMath.r2(equity - maintenance),
            buyingPower: KDMath.r2((equity - initial) * 4),
            initialMargin: initial,
            maintenanceMargin: maintenance,
            cash: cash,
            stockMarketValue: stocks,
            optionMarketValue: 0,
            equityWithLoan: equity,
            availableFunds: KDMath.r2(equity - initial),
            leverage: KDMath.r2(stocks / net),
            accruedDividends: dividends,
            accruedInterest: 0,
            sma: KDMath.r2(equity - initial),
            cushion: AccountProjection.computeCushion(excessLiquidity: equity - maintenance, netLiquidation: net),
            dayTradesRemaining: 3,
            dayTradesRemainingWindow: [3, 3, 3, 3, 3],
            asOfLabel: accountAsOfLabel,
            asOfMinuteET: accountAsOfMinuteET,
            asOfTimestamp: accountAsOfTimestamp
        ) else { preconditionFailure("The figures of the second account must be valid.") }
        return figures
    }
}
