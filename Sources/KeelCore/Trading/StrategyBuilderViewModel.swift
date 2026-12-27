import Foundation
import KeelDomain

// The strategy beside the option chain: legs, templates, net price, payoff, and the way to the combo review
// (`FEATURE-SPEC.md` §6, `options.js`).

// MARK: - Pieces

public struct StrategyTemplateChip: Sendable, Hashable, Identifiable {
    public let id: StrategyTemplateId
    public let title: String
    public let isSelected: Bool
    public let help: String
    public let disabledReason: String?
}

public struct StrategyLegRow: Sendable, Hashable, Identifiable {
    public let id: String
    public let side: OrderSide
    /// `Buy` or `Sell`; `Held` for shares that are in the account already.
    public let sideTitle: String
    public let flipDisabledReason: String?
    public let quantityText: String
    public let increaseDisabledReason: String?
    public let nameText: String
    public let priceText: String
    /// Since when and why its price stands still; `nil` for a live one.
    public var standingHelp: String?
    public var isDelayed = false
    /// `12/31 185 Call`, for a line that has no room for the whole name.
    public var shortNameText = ""
}

public enum StrategyFigureId: String, Sendable, Hashable, CaseIterable {
    case net, largestProfit, largestLoss, breakevens, chance, buyingPower, delta, theta, vega
}

public struct StrategyFigure: Sendable, Hashable, Identifiable {
    public let id: StrategyFigureId
    public let label: String
    public let value: String
    public let tone: TradingTone
    /// What the figure means.
    public let help: String
    /// Worked out from a price that stands still.
    public var isStanding = false
}

public enum StrategyPricePick: String, Sendable, Hashable, CaseIterable {
    case bid, mid, ask
}

public struct StrategyPriceButton: Sendable, Hashable, Identifiable {
    public let id: StrategyPricePick
    public let title: String
    public let priceText: String
    public let isSelected: Bool
    public let help: String
    /// Why there is no price to take.
    public let disabledReason: String?
}

/// The price of the combination and what goes with it.
public struct StrategyNetSection: Sendable, Hashable {
    /// `Net debit` or `Net credit`.
    public let label: String
    public let fieldText: String
    public let problem: String?
    /// `2 combinations at this price`, when the legs hold the same strategy more than once.
    public let unitsText: String?
    public let buttons: [StrategyPriceButton]
    public let timesInForce: [TicketOption]
    public let modelText: String
    /// The volatility a typed price stands for.
    public let impliedText: String?
    /// `Frozen since 10:48 AM ET` or `Delayed`, for the prices of the legs, and what it means.
    public var mark: String?
    public var markHelp: String?
}

public struct StrategyBreakeven: Sendable, Hashable {
    public let x: Double
    public let y: Double
    public let text: String
}

/// The payoff chart in its box.
public struct StrategyPayoffSection: Sendable, Hashable {
    public let geometry: PayoffChartGeometry
    public let expiryLegend: String
    public let todayLegend: String
    public let spotX: Double
    /// The expected move until the expiry, as a band.
    public let moveFromX: Double
    public let moveToX: Double
    public let breakevens: [StrategyBreakeven]
    public let highText: String
    public let lowText: String
    /// What the pointer reads, or how to read the chart.
    public let readingText: String
    public let pointer: PayoffHoverReadout?
}

/// A strategy as the user left it.
public struct StrategyDraft: Sendable, Hashable, Codable {
    public var legs: [StrategyLeg]
    public var templateId: StrategyTemplateId?
    /// Empty while the price follows the middle of the market.
    public var netText: String
    /// Whether the typed price brings money in: the side the market had when it was typed. Nil without a typed price.
    public var isNetCredit: Bool?
    public var tif: TimeInForce

    public init(
        legs: [StrategyLeg] = [],
        templateId: StrategyTemplateId? = nil,
        netText: String = "",
        isNetCredit: Bool? = nil,
        tif: TimeInForce = .day
    ) {
        self.legs = legs
        self.templateId = templateId
        self.netText = netText
        self.isNetCredit = isNetCredit
        self.tif = tif
    }
}

/// A question for IB's option model: the price at a volatility, or the volatility at a price.
public struct OptionModelQuestion: Sendable, Hashable {
    public let contract: Contract
    public let optionPrice: Double?
    public let impliedVolatility: Double?

    static func price(of contract: Contract, atVolatility volatility: Double) -> OptionModelQuestion {
        OptionModelQuestion(contract: contract, optionPrice: nil, impliedVolatility: (volatility * 1_000).rounded() / 1_000)
    }

    static func volatility(of contract: Contract, atPrice price: Double) -> OptionModelQuestion {
        OptionModelQuestion(contract: contract, optionPrice: price, impliedVolatility: nil)
    }
}

/// A template or Clear replaced the legs: a note with undo.
public struct StrategyNote: Sendable, Hashable {
    public let text: String
    public let undoLabel: String
    public let before: StrategyDraft
}

// MARK: - Strategy Builder

public struct StrategyBuilderViewModel: Sendable, Hashable {
    public private(set) var environment: OptionChainEnvironment
    /// The expiry whose strikes the templates use.
    public private(set) var expiryId: String?
    public private(set) var draft = StrategyDraft()
    public private(set) var summary: StrategySummary?
    /// The underlying's price under the pointer in the payoff chart.
    public private(set) var pointerPrice: Double?
    /// IBKR's margin preview of these legs.
    public private(set) var preview: OrderWhatIfPreview?
    /// What the options of that preview cost together when IBKR was asked.
    private var debitAtPreview: Double = 0
    /// The strategy whose preview IBKR refused, and what it said: the same question is not asked again by itself.
    private var refusedPreview: RefusedPreview?

    /// What makes a preview another one: the legs with their sizes, and the account.
    private struct PreviewQuestion: Sendable, Hashable {
        let legs: [String]
        let account: AccountNumber?
    }

    private struct RefusedPreview: Sendable, Hashable {
        let question: PreviewQuestion
        let text: String
    }

    /// What IB's option model answered to `modelQuestions`.
    private var models: [OptionModelQuestion: MarketReading<OptionModelQuote>] = [:]

    public init(environment: OptionChainEnvironment, expiryId: String?, draft: StrategyDraft? = nil) {
        self.environment = environment
        self.expiryId = expiryId
        self.draft = draft ?? StrategyDraft(tif: Self.firstTimeInForce(environment))
        refresh()
    }

    /// New quotes and chains: the legs keep their quantities and take the new prices.
    public mutating func receive(_ environment: OptionChainEnvironment, expiryId: String?) {
        self.environment = environment
        self.expiryId = expiryId
        // Another connection can have another answer.
        if environment.frozenSince != nil { refusedPreview = nil }
        refresh()
    }

    public var legs: [StrategyLeg] { draft.legs }
    public var hasLegs: Bool { !draft.legs.isEmpty }
    private var tradedLegs: [StrategyLeg] { draft.legs.filter { !$0.isHeld } }

    private var phrases: TradingPhrases { environment.phrases }

    private func t(_ key: String, _ arguments: String...) -> String {
        environment.localizer.format(key, arguments: arguments)
    }

    // MARK: Prices

    private var chain: OptionChain? { expiryId.flatMap { environment.chains[$0]?.chain } }

    /// The chain of the leg that expires first: its volatility and days count for the whole strategy.
    private var leadingChain: OptionChain? {
        let expiries = draft.legs.compactMap(\.expiryId)
        return expiries.min().flatMap { environment.chains[$0]?.chain } ?? chain
    }

    private var spot: Double? { [leadingChain?.spot, environment.quote?.last].compactMap(\.self).first { $0 > 0 } }

    private mutating func refresh() {
        draft.legs = draft.legs.map(priced)
        summary = hasLegs && unquotedLeg == nil ? evaluate(calculatedLegs) : nil
        keepSideOfNet()
        if !hasLegs { pointerPrice = nil }
    }

    /// The leg at the prices of its chain. Without a chain it keeps the last ones.
    private func priced(_ leg: StrategyLeg) -> StrategyLeg {
        switch leg.kind {
        case .stock:
            // In a replay the options have the prices of now, and so has the share beside them (`PRF-fates-4`, `PRF-chain-13`).
            let chainSpot = environment.isReplaying ? leadingChain.flatMap { $0.spot > 0 ? $0.spot : nil } : nil
            let quote = environment.quote
            let quoteMatchesSpot = chainSpot == nil || quote?.last.map { abs($0 - (chainSpot ?? 0)) < 0.0001 } == true
            guard let last = chainSpot ?? quote?.last ?? spot else { return leg }
            let bid = quoteMatchesSpot ? quote?.bid : nil
            let ask = quoteMatchesSpot ? quote?.ask : nil
            let isQuoted = quoteMatchesSpot && bid != nil && ask != nil && !leg.isHeld
            return .stock(
                quantity: leg.quantity,
                price: isQuoted ? quote?.midpoint ?? last : last,
                isHeld: leg.isHeld,
                bid: bid,
                ask: ask,
                symbol: leg.symbol
            )
        case .option:
            guard let id = leg.expiryId, let right = leg.right, let strike = leg.strike,
                  let chain = environment.chains[id]?.chain, let quote = chain.quote(strike: strike, right: right)
            else { return leg }
            return .option(
                right: right,
                strike: strike,
                quantity: leg.quantity,
                price: quote.mid,
                bid: quote.bid,
                ask: quote.ask,
                impliedVolatility: quote.impliedVolatility,
                greeks: OptionGreeks(
                    impliedVolatility: quote.impliedVolatility,
                    delta: quote.delta,
                    gamma: quote.gamma,
                    theta: quote.theta,
                    vega: quote.vega
                ),
                dte: Double(chain.dte),
                expiryId: id,
                symbol: leg.symbol,
                multiplier: leg.multiplier
            )
        }
    }

    /// The first leg to be traded that IBKR gives no bid and ask for. Without its price the combination has none.
    private var unquotedLeg: StrategyLeg? { tradedLegs.first { $0.price == nil } }

    /// `"No quote for Dec 11 185 Call."`
    private var noQuoteText: String? { unquotedLeg.map { t("options.net.noQuote", legWords($0)) } }

    /// The shares of the account a template can take. A put protects any of them; a call needs shares that no other call has.
    private func usableShares(for template: StrategyTemplateId) -> Int {
        template == .coveredCall ? environment.freeShares() : environment.heldShares
    }

    private var usableShares: Int {
        let sellsCalls = draft.legs.contains { $0.right == .call && $0.quantity < 0 }
        return sellsCalls ? environment.freeShares(for: tradedLegs) : environment.heldShares
    }

    /// The legs with the shares of the account that cover a call sold here, as Covered Call counts them: warning, largest
    /// loss, buying power and the curve are those of what the user then has.
    private var calculatedLegs: [StrategyLeg] {
        // The long calls of the account behind a call that is sold here (A118).
        let held = heldLegsThatEnd + longCallsBehind
        // Shares that the strategy itself sells cover nothing.
        let leaving = held.filter { $0.kind == .stock && $0.quantity > 0 }.reduce(0) { $0 + $1.quantity }
        let taken = draft.legs.filter(\.isHeld).reduce(0) { $0 + $1.quantity }
        // The shares that a template took can be sold since: they cover nothing any more (A105).
        let used = min(taken, max(0, usableShares - leaving) / Self.sharesPerStep * Self.sharesPerStep)
        let still = used == taken ? draft.legs : tradedLegs + (used > 0
            ? [.stock(quantity: used, price: spot, isHeld: true, symbol: environment.underlying.symbol)] : [])
        let needed = StrategyCalculator.sharesNeededToCover(held + still, dte: Double(leadingChain?.dte ?? 0))
        let covering = min(needed, max(0, environment.freeShares(for: tradedLegs) - leaving - used)) / Self.sharesPerStep * Self.sharesPerStep
        guard covering > 0 else { return held + still }
        var legs = draft.legs.filter { !$0.isHeld }
        legs.insert(
            .stock(quantity: used + covering, price: spot, isHeld: true, symbol: environment.underlying.symbol), at: 0
        )
        return held + legs
    }

    /// What the account holds of the legs that are traded the other way here: a held option or share that is sold, a sold one that is bought
    /// back (A109). Such a leg ends what is held and opens nothing. Options that another working order closes already are left out.
    private var heldLegsThatEnd: [StrategyLeg] {
        tradedLegs.compactMap { leg in
            guard let contract = contract(of: leg) else { return nil }
            let held = environment.held(contract)
            guard held != 0, (held > 0) != (leg.quantity > 0) else { return nil }
            // A single order or a leg of another strategy (A105).
            let leaving = leg.kind == .stock ? 0
                : environment.workingOrders.reduce(Decimal.zero) { $0 + $1.remaining(leg.side, of: contract) }.wholeShares
            let ending = min(abs(leg.quantity), abs(held) - leaving)
            guard ending > 0 else { return nil }
            return StrategyLeg(
                kind: leg.kind, symbol: leg.symbol, right: leg.right, strike: leg.strike, expiryId: leg.expiryId, dte: leg.dte,
                quantity: held > 0 ? ending : -ending, price: leg.price, bid: leg.bid, ask: leg.ask,
                impliedVolatility: leg.impliedVolatility, greeks: leg.greeks, multiplier: leg.multiplier, isHeld: true
            )
        }
    }

    /// Every leg only ends what the account holds: nothing of the strategy is left when it has filled.
    private var isClosing: Bool { calculatedLegs.onlyCloseWhatIsHeld }

    /// What a strategy of several legs is called that only closes: the one that is held, not the reverse one that the legs would open.
    private var closingName: String? {
        guard tradedLegs.count > 1, isClosing else { return nil }
        let legs = orderLegs
        return ClosingStrategyName.name(ofLegs: legs.count == tradedLegs.count ? legs : [])
    }

    private func evaluate(_ legs: [StrategyLeg]) -> StrategySummary? {
        guard let spot else { return nil }
        return StrategyCalculator.evaluate(
            legs: legs,
            spot: spot,
            iv: workingVolatility ?? 0.3,
            dte: Double(leadingChain?.dte ?? 0),
            currentMinuteET: minuteNow,
            now: environment.now,
            schedule: environment.schedule
        )
    }

    /// The minute of the day in New York, whose date the days of the chain are counted from.
    private var minuteNow: Int {
        let minute = EasternWallTime(date: environment.now).minuteOfDay
        // The days of an expiry that has passed stay at 0, also on the morning after it.
        return isExpired(leadingChain?.expiryId) ? max(minute, 960) : minute
    }

    /// Whether the options of an expiry have stopped: on its day at the close, at 1:00 PM on a half day.
    private func isExpired(_ id: String?) -> Bool {
        guard let id, let day = TradeDate(yyyymmdd: String(id.prefix(8))) else { return false }
        return OptionExpiryTime.secondsLeft(until: day, at: environment.now) <= 0
    }

    /// Why nothing can be begun with an expiry that has passed.
    private func expiredReason(_ id: String?) -> String? {
        guard isExpired(id), let day = id.flatMap({ TradeDate(yyyymmdd: String($0.prefix(8))) }) else { return nil }
        let closeInstant = OptionExpiryTime.close(of: day)
        if environment.localizer.clock.isDefault {
            return t("options.expired", KeelFormat.timeOfDay(minute: EasternWallTime(date: closeInstant).minuteOfDay))
        }
        return t("time.options.expired", environment.localizer.formattedTimeWithZone(of: closeInstant))
    }

    /// The volatility of the expiry, else that of the legs. Nil while neither is known: then nothing is said about chances (`A93`).
    private var workingVolatility: Double? {
        leadingChain.flatMap { $0.impliedVolatility > 0 ? $0.impliedVolatility : nil } ?? averageVolatility
    }

    /// The volatility of the legs, by their size. Nil when IBKR gives none.
    private var averageVolatility: Double? {
        let known = draft.legs.compactMap { leg in leg.impliedVolatility.map { ($0, Double(abs(leg.quantity))) } }
        let weight = known.reduce(0) { $0 + $1.1 }
        return weight > 0 ? known.reduce(0) { $0 + $1.0 * $1.1 } / weight : nil
    }
}

// MARK: - Legs

extension StrategyBuilderViewModel {
    private static let sharesPerStep = 100

    /// Buys (above zero) or sells contracts or shares into the strategy. The same leg stacks, the opposite one nets, and at
    /// zero the leg is gone. Shares the strategy takes from the account stay a leg of their own.
    public mutating func add(_ leg: StrategyLeg, quantity: Int) {
        guard quantity != 0 else { return }
        let held = draft.legs.filter(\.isHeld)
        let traded = StrategyCalculator.addingLeg(leg, quantityDelta: quantity, to: draft.legs.filter { !$0.isHeld })
        changeLegs(held + traded)
    }

    public mutating func addShares(_ side: OrderSide) {
        add(
            .stock(quantity: Self.sharesPerStep, price: spot, symbol: environment.underlying.symbol),
            quantity: side == .buy ? Self.sharesPerStep : -Self.sharesPerStep
        )
    }

    private static func firstTimeInForce(_ environment: OptionChainEnvironment) -> TimeInForce {
        environment.settings.defaultTimeInForce == .gtc ? .gtc : .day
    }

    private mutating func changeLegs(_ legs: [StrategyLeg]) {
        // GTC was chosen for the strategy that stood there: the next one starts as Settings say (`PRF-strategies-8`, A122).
        if !hasLegs || legs.isEmpty { draft.tif = Self.firstTimeInForce(environment) }
        draft.legs = legs
        draft.templateId = nil
        // A typed price belongs to the legs it was typed for.
        draft.netText = ""
        draft.isNetCredit = nil
        preview = nil
        refresh()
    }

    private static func rowId(_ leg: StrategyLeg) -> String {
        leg.isHeld ? "held" : leg.mergeKey
    }

    private mutating func change(_ id: String, _ quantity: (StrategyLeg) -> Int) -> Bool {
        guard let index = draft.legs.firstIndex(where: { Self.rowId($0) == id }) else { return false }
        let leg = draft.legs[index]
        let next = quantity(leg)
        guard next != leg.quantity else { return false }
        var legs = draft.legs
        if next == 0 {
            legs.remove(at: index)
        } else {
            legs[index] = StrategyLeg(
                kind: leg.kind, symbol: leg.symbol, right: leg.right, strike: leg.strike, expiryId: leg.expiryId, dte: leg.dte,
                quantity: next, price: leg.price, bid: leg.bid, ask: leg.ask, impliedVolatility: leg.impliedVolatility,
                greeks: leg.greeks, multiplier: leg.multiplier, isHeld: leg.isHeld
            )
        }
        changeLegs(legs)
        return true
    }

    /// Buy becomes Sell and the other way round. Shares from the account have no side to switch.
    @discardableResult
    public mutating func flip(_ id: String) -> Bool {
        change(id) { $0.isHeld ? $0.quantity : -$0.quantity }
    }

    /// One contract or 100 shares more, on the side the leg has.
    @discardableResult
    public mutating func increase(_ id: String) -> Bool {
        let limit = usableShares
        return change(id) { leg in
            let step = leg.kind == .stock ? Self.sharesPerStep : 1
            guard leg.isHeld else { return leg.quantity + (leg.quantity > 0 ? step : -step) }
            return leg.quantity + step <= limit ? leg.quantity + step : leg.quantity
        }
    }

    /// One contract or 100 shares less; the last one takes the leg away.
    @discardableResult
    public mutating func decrease(_ id: String) -> Bool {
        change(id) { leg in
            let step = leg.kind == .stock ? Self.sharesPerStep : 1
            return abs(leg.quantity) <= step ? 0 : leg.quantity - (leg.quantity > 0 ? step : -step)
        }
    }

    @discardableResult
    public mutating func remove(_ id: String) -> Bool {
        change(id) { _ in 0 }
    }

    // MARK: Templates

    /// Replaces the legs with one of the six templates. Covered Call and Protective Put use the shares in the account.
    public mutating func apply(_ template: StrategyTemplateId) -> StrategyNote? {
        guard let legs = legs(of: template) else { return nil }
        let before = draft
        changeLegs(legs)
        draft.templateId = template
        let name = t("options.template.\(template.rawValue)")
        return StrategyNote(
            text: legs.count == 1 ? t("options.note.oneLeg", name) : t("options.note.legs", name, String(legs.count)),
            undoLabel: name,
            before: before
        )
    }

    /// The legs of a template at listed strikes. A template asks for a strike by its distance; the leg takes the nearest
    /// one of the chain. Nil when the chain is too short to hold the legs apart.
    func legs(of template: StrategyTemplateId) -> [StrategyLeg]? {
        guard let chain, let expiryId, !isExpired(expiryId) else { return nil }
        let strikes = chain.listedStrikes
        guard !strikes.isEmpty else { return nil }
        let found = StrategyCalculator.templates(
            symbol: environment.underlying.symbol,
            spot: chain.spot,
            iv: chain.impliedVolatility,
            dte: Double(chain.dte),
            currentMinuteET: minuteNow,
            expiryId: expiryId,
            strikeStep: chain.strikeStep,
            strikes: strikes,
            heldShares: usableShares(for: template),
            now: environment.now,
            schedule: environment.schedule
        ).first { $0.id == template }
        guard let legs = found?.legs.map({ leg -> StrategyLeg in
            guard let right = leg.right, let strike = leg.strike,
                  let nearest = strikes.min(by: { abs($0 - strike) < abs($1 - strike) }), nearest != strike
            else { return leg }
            return .option(
                right: right, strike: nearest, quantity: leg.quantity, price: leg.price,
                dte: leg.dte, expiryId: leg.expiryId, symbol: leg.symbol, multiplier: leg.multiplier
            )
        }) else { return nil }
        return Set(legs.map(\.mergeKey)).count == legs.count && !isAnyStrikeOpen(among: legs) ? legs : nil
    }

    /// A strike that is still being looked up could belong into the template: one between its legs or beside them (`A113`).
    private func isAnyStrikeOpen(among legs: [StrategyLeg]) -> Bool {
        guard let chain, chain.isBeingLookedUp else { return false }
        let places = legs.compactMap(\.strike) + [chain.spot]
        guard let low = places.min(), let high = places.max() else { return false }
        let listed = chain.listedStrikes
        let (from, to) = (listed.last { $0 < low } ?? 0, listed.first { $0 > high } ?? .infinity)
        return chain.rows.contains { $0.isBeingLookedUp && $0.strike > from && $0.strike < to }
    }

    public mutating func clear() -> StrategyNote? {
        guard hasLegs else { return nil }
        let before = draft
        changeLegs([])
        return StrategyNote(
            text: before.legs.count == 1 ? t("options.note.clearedOne") : t("options.note.cleared", String(before.legs.count)),
            undoLabel: t("options.note.undoClear"),
            before: before
        )
    }

    /// Undo of a template or of Clear.
    public mutating func restore(_ before: StrategyDraft) {
        draft = before
        preview = nil
        refresh()
    }

    public var clearDisabledReason: String? { hasLegs ? nil : t("options.nothingToClear") }
}

// MARK: - Net Price

extension StrategyBuilderViewModel {
    /// How often the legs hold the same combination: IBKR takes the legs in lowest terms and a number of combinations.
    /// Shares count by the hundred, as one contract does.
    var units: Int {
        func divisor(_ a: Int, _ b: Int) -> Int { b == 0 ? a : divisor(b, a % b) }
        let sizes = tradedLegs.map { $0.kind == .stock ? abs($0.quantity) / Self.sharesPerStep : abs($0.quantity) }
        return max(1, sizes.reduce(0, divisor))
    }

    /// The contract a price is checked against: a single leg is an order of its own.
    private var pricedContract: Contract {
        guard tradedLegs.count == 1, let leg = tradedLegs.first else { return environment.underlying }
        return contract(of: leg) ?? environment.underlying
    }

    private func contract(of leg: StrategyLeg) -> Contract? {
        guard leg.kind == .option else { return environment.underlying }
        guard let expiry = leg.expiryId, let strike = leg.strike, let right = leg.right else { return nil }
        return try? Contract.option(
            underlying: environment.underlying.symbol,
            expiry: expiry,
            strike: strike,
            right: right,
            multiplier: leg.multiplier,
            tradingClass: environment.expirations.first { $0.id == expiry }?.tradingClass
        )
    }

    /// What the strategy sells.
    var contractsSold: [Contract] { tradedLegs.filter { $0.quantity < 0 }.compactMap(contract(of:)) }

    /// The options of the strategy, for the page to ask their quotes for.
    public var legContracts: [Contract] { draft.legs.filter { $0.kind == .option }.compactMap(contract(of:)) }

    /// The steps of the price: those of the contract when one leg is traded, cents for the net price of a combination, whatever its
    /// stock can be traded in.
    private var priceRule: PriceIncrementRule? {
        guard tradedLegs.count == 1 else { return Self.cents }
        return environment.priceRules[pricedContract.id]
    }

    private static let cents = try? PriceIncrementRule(ruleId: 0, bands: [PriceIncrementBand(lowEdge: 0, increment: 0.01)])

    /// The contract of an order of one leg, whose price steps the page asks IBKR for.
    public var singleLegContract: Contract? { tradedLegs.count == 1 ? pricedContract : nil }

    /// The market for one combination, per share, without a sign. Where the quotes of the legs are wider than the combination is worth, the
    /// worse side turns: selling what costs money would cost money too, and what brings money in would cost some. That side has no price.
    private var market: (bid: Double?, mid: Double, ask: Double?)? {
        guard let quote = summary?.comboQuote, !tradedLegs.isEmpty, unquotedLeg == nil, !hasMixedSizes else { return nil }
        let count = Double(units)
        func price(_ value: Double) -> Double {
            OrderPriceGrid.snap(abs(value) / count, contract: pricedContract, rule: priceRule)
        }
        func side(_ value: Double) -> Double? {
            guard value != 0, (value < 0) == (quote.mid < 0) else { return nil }
            let price = price(value)
            return price > 0 ? price : nil
        }
        return (side(quote.bid), price(quote.mid), side(quote.ask))
    }

    /// Contracts of 100 shares beside adjusted ones: a price per share means nothing for them together.
    private var hasMixedSizes: Bool { StrategyCalculator.sharesOfPrice(draft.legs) == nil }

    /// Why there is no price to take from the market.
    private var noPriceText: String? { noQuoteText ?? (hasMixedSizes ? t("options.net.mixedSizes") : nil) }

    private func price(_ pick: StrategyPricePick) -> Double? {
        market.flatMap { market in
            switch pick {
            case .bid: market.bid
            case .mid: market.mid
            case .ask: market.ask
            }
        }
    }

    /// The strategy brings money in: at the market, or as it was when the price was typed. A quote near zero does not turn a typed debit
    /// into a credit.
    public var isCredit: Bool { draft.isNetCredit ?? isMarketCredit }

    private var isMarketCredit: Bool { (summary?.comboQuote.mid ?? 0) < 0 }

    private mutating func keepSideOfNet() {
        if draft.netText.isEmpty { return draft.isNetCredit = nil }
        // A word of the market in the field, `mid+0.05`, follows it with its price, and so with its side.
        if summary != nil, draft.isNetCredit == nil || Self.word(draft.netText) != nil { draft.isNetCredit = isMarketCredit }
    }

    /// The price of the order: typed, or the middle of the market. Nil while the text is no price above zero.
    public var netPrice: Double? {
        guard !draft.netText.isEmpty else { return market.flatMap { $0.mid > 0 ? $0.mid : nil } }
        // A sign alone is no price: in the ticket `-2` means two below the market, here it could also mean a credit.
        guard let market, !"+-\u{2212}\u{2013}\u{2014}".contains(draft.netText.trimmingCharacters(in: .whitespaces).prefix(1)) else {
            return nil
        }
        if let sum = Self.sum(draft.netText) { return sum > 0 && sum.isFinite ? OrderPriceGrid.snap(sum, contract: pricedContract, rule: priceRule) : nil }
        // `mid` is the middle of the combination, also where a side has no price.
        let isMid = Self.word(draft.netText) == .mid
        let quote = Quote(
            symbol: environment.underlying.symbol, last: market.mid, bid: isMid ? market.mid : market.bid, ask: isMid ? market.mid : market.ask
        )
        let parsed = OrderPriceGrid.parsePriceInput(draft.netText, quote: quote, contract: pricedContract, rule: priceRule)
        guard case .success(let input) = parsed, input.value > 0 else { return nil }
        return OrderPriceGrid.snap(input.value, contract: pricedContract, rule: priceRule)
    }

    /// The word that a text begins with, as far as it was typed: `b`, `mid+0.05`.
    private static func word(_ text: String) -> StrategyPricePick? {
        let start = text.trimmingCharacters(in: .whitespaces).lowercased().prefix(while: \.isLetter)
        return start.isEmpty ? nil : [.bid, .ask, .mid].first { $0.rawValue.hasPrefix(start) }
    }

    /// Why the text in the field is no price.
    private var netProblem: String {
        if let noPriceText { return noPriceText }
        guard let word = Self.word(draft.netText), price(word) == nil else { return t("options.net.problem") }
        return t("options.net.noSide", t("ticket.word.\(word.rawValue)"))
    }

    /// A whole word becomes its price at once: `mid` turns into `1.13`, and `+0.05` may follow.
    public mutating func typeNet(_ text: String) {
        let word = StrategyPricePick(rawValue: text.trimmingCharacters(in: .whitespaces).lowercased())
        if let price = word.flatMap(price) {
            take(marketPrice: price)
        } else {
            draft.netText = text
            keepSideOfNet()
        }
    }

    /// A price of the market comes with its side.
    private mutating func take(marketPrice: Double) {
        draft.netText = phrases.offset(marketPrice)
        draft.isNetCredit = isMarketCredit
    }

    /// `1.13+0.05`: a price and a step from it.
    private static func sum(_ text: String) -> Double? {
        let plain = KeelFormat.normalizeMinus(text).filter { $0 != " " }
        guard let sign = plain.dropFirst().firstIndex(where: { $0 == "+" || $0 == "-" }) else { return nil }
        func number(_ part: Substring) -> Double? {
            part.allSatisfy { $0.isASCII && ($0.isNumber || $0 == ".") } ? Double(part) : nil
        }
        guard let start = number(plain[..<sign]), let step = number(plain[plain.index(after: sign)...]) else { return nil }
        return plain[sign] == "+" ? start + step : start - step
    }

    /// Return or leaving the field: `bid+0.05` becomes a price. Text that is no price stays, with its reason.
    public mutating func commitNet() {
        if !draft.netText.isEmpty, let netPrice { draft.netText = phrases.offset(netPrice) }
    }

    public mutating func pick(_ pick: StrategyPricePick) {
        if let price = price(pick), price > 0 { take(marketPrice: price) }
    }

    /// ↑ and ↓ move the price by one step, with Shift by ten.
    public mutating func stepNet(by steps: Int) {
        guard hasLegs, let start = netPrice ?? market?.mid else { return }
        let contract = pricedContract
        let increment = OrderPriceGrid.increment(forPrice: start, contract: contract, rule: priceRule)
        let next = OrderPriceGrid.snap(start + Double(steps) * increment, contract: contract, rule: priceRule)
        draft.netText = phrases.offset(max(increment, next))
        keepSideOfNet()
    }

    public mutating func chooseTimeInForce(_ tif: TimeInForce) {
        if tif == .day || tif == .gtc { draft.tif = tif }
    }

    public enum KeyOutcome: Sendable, Hashable {
        case ignored, handled
        /// Return: the combo review.
        case review(ComboReviewSubject)
    }

    /// Keys in the price field.
    public mutating func handleNetKey(_ event: KeyInputEvent) -> KeyOutcome {
        switch (event.key, event.modifiers) {
        case (.arrowUp, []): stepNet(by: 1)
        case (.arrowDown, []): stepNet(by: -1)
        case (.arrowUp, [.shift]): stepNet(by: 10)
        case (.arrowDown, [.shift]): stepNet(by: -10)
        case (.return, []):
            commitNet()
            return reviewSubject.map(KeyOutcome.review) ?? .handled
        default: return .ignored
        }
        return .handled
    }

    public var net: StrategyNetSection {
        let typed = draft.netText.isEmpty ? nil : netPrice
        let shown = draft.netText.isEmpty ? market.map { phrases.offset($0.mid) } ?? "" : draft.netText
        return StrategyNetSection(
            label: t(isCredit ? "review.combo.netCredit" : "review.combo.netDebit"),
            fieldText: shown,
            problem: tradedLegs.isEmpty || netPrice != nil ? nil : netProblem,
            unitsText: units > 1 ? t("options.net.units", String(units)) : nil,
            buttons: StrategyPricePick.allCases.map { pick in
                let price = price(pick)
                let text = price.map(phrases.offset) ?? KeelFormat.emDash
                let title = t("ticket.word.\(pick.rawValue)")
                return StrategyPriceButton(
                    id: pick,
                    title: title,
                    priceText: text,
                    isSelected: !tradedLegs.isEmpty && shown == text,
                    help: t("options.net.pickHelp", title, text),
                    disabledReason: price ?? 0 > 0 ? nil : noPriceText ?? t("options.net.noSide", title)
                )
            },
            timesInForce: [TimeInForce.day, .gtc].map {
                TicketOption(id: $0.rawValue, title: $0.rawValue, isSelected: draft.tif == $0)
            },
            modelText: modelText,
            impliedText: typed.flatMap(impliedText(atPrice:)),
            mark: marketMark,
            markHelp: marketMarkHelp
        )
    }

    // MARK: IB's Option Model

    /// The option a typed price stands for on its own. IB's model knows single options only.
    private var singleOption: Contract? {
        guard tradedLegs.count == 1, let leg = tradedLegs.first, leg.kind == .option else { return nil }
        return contract(of: leg)
    }

    /// What the price section wants to know: every option at the volatility of the strategy, and the volatility of a typed price.
    public var modelQuestions: [OptionModelQuestion] {
        guard let volatility = averageVolatility else { return [] }
        var questions = tradedLegs.filter { $0.kind == .option }.compactMap(contract(of:)).map {
            OptionModelQuestion.price(of: $0, atVolatility: volatility)
        }
        if !draft.netText.isEmpty, let option = singleOption, let price = netPrice {
            questions.append(.volatility(of: option, atPrice: price))
        }
        return questions
    }

    public mutating func receive(models: [OptionModelQuestion: MarketReading<OptionModelQuote>]) {
        self.models = models
    }

    /// The price of one combination in IB's model, per share and without a sign. Nil until every leg is answered.
    private func modelPrice(atVolatility volatility: Double) -> Double? {
        var total = 0.0
        for leg in tradedLegs {
            guard leg.kind == .option else {
                guard let price = leg.price else { return nil }
                total += Double(leg.quantity) / Double(Self.sharesPerStep) * price
                continue
            }
            guard let contract = contract(of: leg),
                  let price = models[.price(of: contract, atVolatility: volatility)]?.value?.optionPrice else { return nil }
            total += Double(leg.quantity) * price
        }
        return OrderPriceGrid.snap(abs(total) / Double(units), contract: pricedContract, rule: priceRule)
    }

    private var modelText: String {
        guard let volatility = averageVolatility, market != nil else { return t("options.net.noModel") }
        let isRefused = modelQuestions.contains { $0.impliedVolatility != nil && models[$0]?.isRefused == true }
        guard !isRefused else { return t("options.net.noModel") }
        return t(
            "options.net.model",
            "\(KeelFormat.decimal(volatility * 100, decimals: 0))%",
            modelPrice(atVolatility: volatility).map(phrases.offset) ?? KeelFormat.emDash
        )
    }

    /// The volatility a price stands for: from IB's model for one option, from the vegas IB sends for a combination.
    private func impliedText(atPrice price: Double) -> String? {
        let percent: Double?
        if let option = singleOption {
            switch models[.volatility(of: option, atPrice: price)] {
            case .ready(let answer, _): percent = answer.impliedVolatility.map { $0 * 100 }
            case .refused(let error): return phrases.text(error.description)
            case .waiting, nil: percent = nil
            }
        } else {
            percent = summary?.comboQuote.impliedVolatilityPercent(
                forLimitPrice: price * Double(units),
                averageLegIV: averageVolatility,
                totalStrategyVega: summary?.vega ?? 0,
                sharesOfPrice: StrategyCalculator.sharesOfPrice(draft.legs) ?? 100
            )
        }
        return percent.map {
            t("options.net.implied", phrases.offset(price), "\(KeelFormat.decimal($0, decimals: 1))%")
        }
    }
}

// MARK: - What the Builder Shows

extension StrategyBuilderViewModel {
    /// The strategy of these legs, as the review, the note and the lists of orders name it.
    private var strategy: StrategyTemplateId? {
        if let template = draft.templateId { return template }
        let legs = orderLegs
        return legs.count == tradedLegs.count ? StrategyTemplateId.recognized(in: legs) : nil
    }

    /// A strategy's name, `Custom` for legs that are none, nothing without legs.
    public var name: String {
        guard hasLegs else { return "" }
        if let closingName {
            let name = phrases.comboName(closingName)
            return name.prefix(1).uppercased() + name.dropFirst()
        }
        return strategy.map { t("options.template.\($0.rawValue)") } ?? t("options.custom")
    }

    public var countText: String { hasLegs ? phrases.legCount(draft.legs.count) : "" }
    public var emptyText: String { t("options.empty") }

    public var templates: [StrategyTemplateChip] {
        StrategyTemplateId.allCases.map { id in
            let usesShares = (id == .coveredCall || id == .protectivePut) && usableShares(for: id) >= Self.sharesPerStep
            return StrategyTemplateChip(
                id: id,
                title: t("options.template.\(id.rawValue)"),
                isSelected: draft.templateId == id,
                help: t(
                    usesShares ? "options.template.helpHeld" : "options.template.help",
                    t("options.template.one.\(id.rawValue)")
                ),
                disabledReason: chain == nil ? t("options.loading") : expiredReason(expiryId)
                    ?? ((chain?.spot ?? 0) <= 0 ? environment.priceRefusal ?? t("options.template.noPrice", environment.underlying.symbol)
                        : legs(of: id) == nil ? t(chain?.isBeingLookedUp == true ? "options.template.lookedUp" : "options.template.tooShort") : nil)
            )
        }
    }

    public var legRows: [StrategyLegRow] {
        draft.legs.map { leg in
            let atLimit = leg.isHeld && leg.quantity + Self.sharesPerStep > usableShares
            return StrategyLegRow(
                id: Self.rowId(leg),
                side: leg.side,
                sideTitle: leg.isHeld ? t("options.leg.held") : t(leg.side == .buy ? "ticket.side.buy" : "ticket.side.sell"),
                flipDisabledReason: leg.isHeld ? t("options.leg.heldReason") : nil,
                quantityText: KeelFormat.integer(abs(leg.quantity)),
                increaseDisabledReason: atLimit ? t("options.leg.noMoreShares") : nil,
                nameText: leg.isHeld ? t("options.leg.sharesHeld") : legWords(leg),
                priceText: leg.price.map { price in
                    guard leg.kind == .option else { return phrases.offset(price) }
                    let own = contract(of: leg)
                    // Multi-leg strategies show unrounded option mids, matching the review and summing to the net price (`PRF-chain-12`).
                    let isOne = tradedLegs.count == 1 && !leg.isHeld
                    return phrases.legPrice(ofOption: price, contract: own, rule: isOne ? own.flatMap { environment.priceRules[$0.id] } : nil)
                } ?? KeelFormat.emDash,
                standingHelp: standing(of: leg).map { environment.localizer.standingHelp($0, now: environment.now) },
                isDelayed: isDelayed(leg),
                shortNameText: leg.isHeld ? t("options.leg.sharesHeld") : legWords(leg, isShort: true)
            )
        }
    }

    /// `"Dec 11 185 Call"`, or `"shares"`.
    private func legWords(_ leg: StrategyLeg, isShort: Bool = false) -> String {
        guard leg.kind == .option, let strike = leg.strike else { return t("options.leg.shares") }
        let short = isShort ? leg.expiryId.flatMap(TradeDate.init(yyyymmdd:)).map { "\($0.month)/\($0.day)" } : nil
        return t(
            leg.right == .put ? "options.leg.put" : "options.leg.call",
            short ?? phrases.expiryDay(leg.expiryId ?? ""),
            KeelFormat.decimal(strike, decimals: OptionChainViewModel.strikeDecimals(step: strike))
        )
    }

    /// `"Uses the 600 NVDA shares you hold."`
    public var heldSharesText: String? {
        // Shares that the strategy sells are not used by it.
        let legs = calculatedLegs
        let shares = legs.filter { $0.isHeld && $0.kind == .stock }.reduce(0) { $0 + $1.quantity }
            - legs.filter { !$0.isHeld && $0.kind == .stock }.reduce(0) { $0 + legs.quantityClosed(by: $1) }
        return shares > 0 ? t("options.usesHeld", KeelFormat.integer(shares), environment.underlying.symbol) : nil
    }

    public var figures: [StrategyFigure] {
        guard let summary else {
            // Without a price of every leg nothing can be worked out.
            return hasLegs ? StrategyFigureId.allCases.map {
                StrategyFigure(
                    id: $0,
                    label: t($0 == .net ? "review.combo.netDebit" : "options.figure.\($0.rawValue)"),
                    value: KeelFormat.emDash,
                    tone: .neutral,
                    help: figureHelp($0)
                )
            } : []
        }
        let standingHelp = standing.map { environment.localizer.standingHelp($0, now: environment.now) }
        func dollars(_ value: Double?) -> String { KeelFormat.usd(value, decimals: 0) }
        let unlimited = t("review.combo.unlimited")
        // What ends here was opened before: nothing here knows what was won or lost on it.
        let isClosing = isClosing
        let points = summary.breakevens.map { KeelFormat.decimal($0) }.joined(separator: " \u{00B7} ")
        func figure(_ id: StrategyFigureId, _ value: String, _ tone: TradingTone = .neutral, label: String? = nil) -> StrategyFigure {
            StrategyFigure(
                id: id, label: label ?? t("options.figure.\(id.rawValue)"), value: value, tone: tone, help: [figureHelp(id), standingHelp].compactMap(\.self).joined(separator: "\n"),
                isStanding: standingHelp != nil
            )
        }
        return [
            figure(.net, dollars(abs(summary.net)), label: t(isCredit ? "review.combo.netCredit" : "review.combo.netDebit")),
            figure(.largestProfit, isClosing ? KeelFormat.emDash : summary.unlimitedProfit ? unlimited : dollars(summary.maxProfit), .up),
            figure(.largestLoss, isClosing ? KeelFormat.emDash : summary.unlimitedLoss ? unlimited : dollars(summary.maxLoss), .down),
            figure(.breakevens, isClosing ? KeelFormat.emDash : points.isEmpty ? t("options.figure.noBreakeven") : points),
            figure(
                .chance, isClosing || workingVolatility == nil
                    ? KeelFormat.emDash : "\(KeelFormat.decimal(summary.probabilityOfProfit * 100, decimals: 0))%"
            ),
            figure(.buyingPower, dollars(powerOfPreview ?? estimatedPower(summary))),
            figure(.delta, KeelFormat.signed(summary.delta, decimals: 1)),
            figure(.theta, KeelFormat.signed(summary.theta)),
            figure(.vega, KeelFormat.signed(summary.vega))
        ]
    }

    /// What the options of the strategy cost together, 0 when they bring money in: none of it can be borrowed.
    private var optionDebit: Double { Self.debit(of: tradedLegs) }

    private static func debit(of legs: [StrategyLeg]) -> Double {
        max(0, legs.filter { $0.kind == .option }.reduce(0) { $0 + ($1.price ?? 0) * Double($1.quantity * $1.multiplier) })
    }

    /// The margin rises, or the equity that carries it falls: a bought option changes the second alone (A95).
    private var powerOfPreview: Double? {
        guard let preview, let margin = preview.initMarginChange else { return nil }
        // The commission takes some equity as well, but no figure of the strategy counts it: a covered call would use "$1".
        let equity = (preview.equityWithLoanChange ?? 0) + (preview.commissionMax ?? preview.commission ?? 0)
        // An order that only closes sets free what IBKR says, and that stands there with a minus.
        if isClosing {
            // Between the lowest and the highest commission lies nothing but the commission: `−$2` would say nothing.
            return abs(margin - equity) <= (preview.commissionMax ?? preview.commission ?? 0) ? 0 : margin - equity
        }
        // What a closed position sets free is not taken from the price.
        // IBKR answered at the price of then: what the options cost more or less since goes with it (A117).
        return max(margin - equity + optionDebit - debitAtPreview, min(margin, 0) + optionDebit)
    }

    /// Keel's own figure. Shares that are bought or sold with the options are taken as the order window takes them, not at their full price.
    private func estimatedPower(_ summary: StrategySummary) -> Double {
        let shares = tradedLegs.filter { $0.kind == .stock }
        let count = shares.reduce(0) { $0 + $1.quantity * $1.multiplier }
        guard count != 0, let price = shares.first?.price, let account = environment.account else { return summary.buyingPower }
        let margin = OrderEstimates.stockMarginChange(
            contract: environment.underlying, side: count > 0 ? .buy : .sell, held: Decimal(environment.heldShares), quantity: abs(count), price: price,
            account: account
        )
        guard tradedLegs.count > shares.count else { return margin }
        return count > 0 ? max(summary.buyingPower - Double(count) * price + margin, optionDebit) : summary.buyingPower
    }

    private func figureHelp(_ id: StrategyFigureId) -> String {
        switch id {
        case .net: t(isCredit ? "options.figure.help.netCredit" : "options.figure.help.netDebit")
        case .buyingPower:
            t(preview?.initMarginChange != nil ? "options.figure.help.powerPreview" : "options.figure.help.powerEstimate")
        default: t("options.figure.help.\(id.rawValue)")
        }
    }

    /// Why the margin figure is IB's own or only Keel's estimate.
    public var marginHelp: String { t("options.margin.help") }
    public var modelHelp: String { t("options.net.modelHelp") }

    /// What `DAY` and `GTC` mean, by the raw value of the time in force.
    public func timeInForceHelp(_ id: String) -> String {
        guard id != TimeInForce.gtc.rawValue else { return t("options.net.gtcHelp") }
        let day = environment.schedule.workingDay(for: .regular, from: environment.now)
        return phrases.onItsDay("options.net.dayHelp", day, seenFrom: environment.now)
    }

    /// Naked calls, early assignment, the last days before expiry.
    public var warnings: [String] {
        let uncovered = callsLeftNaked
        return (summary?.warnings ?? []).map(phrases.text) + (uncovered > 0 ? [phrases.callsLeftNaked(uncovered, of: environment.underlying.symbol)] : [])
    }

    /// Whose margin figure `Buying power used` is.
    public var marginText: String {
        if preview?.initMarginChange != nil { return t("options.margin.ib") }
        if let refusedPreview, refusedPreview.question == previewQuestion { return t("options.margin.refused", refusedPreview.text) }
        return environment.canPreviewCombinations ? t("options.margin.estimate") : t("options.margin.needsGateway")
    }

    /// `"Regular hours, until 4:00 PM ET"`: a combination trades in regular hours only.
    /// `"Good till cancelled, regular hours"`: such an order does not end with the day.
    public var hoursText: String {
        guard draft.tif == .day else {
            return phrases.joined([t("settings.tif.\(draft.tif.rawValue.lowercased())"), t("ticket.sentence.hours.regular")])
        }
        let schedule = environment.schedule
        let day = schedule.workingDay(for: .regular, from: environment.now)
        let loc = environment.localizer
        let closeMin = schedule.regularCloseMinute(on: day) ?? 960
        let openMin = schedule.regularOpenMinute(on: day) ?? 570
        if loc.clock.isDefault {
            let close = KeelFormat.timeOfDay(minute: closeMin)
            guard let name = phrases.nameOfOtherDay(day, seenFrom: environment.now) else { return t("options.hours", close) }
            return t("options.hours.on", name, KeelFormat.timeOfDay(minute: openMin), close)
        }
        let closeInstant = day.easternDate(minuteOfDay: closeMin)
        if phrases.nameOfOtherDay(day, seenFrom: environment.now) == nil {
            return t("time.options.hours", loc.formattedBoundary(closeInstant, relativeToNow: environment.now, includeZone: true, useLongWeekday: false))
        }
        let openInstant = day.easternDate(minuteOfDay: openMin)
        let openLocal = loc.clock.wallTime(of: openInstant)
        let dayWord = loc.clock.isNewYork && RelativeDay(day, seenFrom: environment.now) == .tomorrow
            ? t("ticket.sentence.tomorrow")
            : loc.longWeekday(openLocal.date.weekday)
        return t("time.options.hours.on", dayWord, loc.formattedTimeRange(from: openInstant, to: closeInstant))
    }

    public var hoursHelp: String {
        environment.schedule.hasExtendedSessions ? t("options.hours.single") : phrases.text(HoursSentences.optionsRegularOnly)
    }

    // MARK: Payoff

    private var payoffRange: (low: Double, high: Double)? {
        guard hasLegs, let spot, let chain = leadingChain else { return nil }
        let move = chain.expectedMove
        let span = max(move * 2.4, spot * 0.08)
        let strikes = draft.legs.compactMap(\.strike)
        return (
            max(0.01, min(spot - span, strikes.min().map { $0 - move * 0.6 } ?? spot)),
            max(spot + span, strikes.max().map { $0 + move * 0.6 } ?? spot)
        )
    }

    public func payoff(in box: ChartBox) -> StrategyPayoffSection? {
        guard let range = payoffRange, let summary, let spot, let chain = leadingChain else { return nil }
        let points = StrategyCalculator.payoff(
            legs: calculatedLegs, spot: spot, iv: workingVolatility ?? 0.3, dte: Double(chain.dte), currentMinuteET: minuteNow,
            lowPrice: range.low, highPrice: range.high, sampleCount: 80, now: environment.now, schedule: environment.schedule
        )
        let geometry = ChartGeometry.payoff(points: points, box: box)
        // The labels are those of the expiry, as `Largest profit` and `Largest loss` are: today's curve can lie a little lower, because the
        // model takes interest off a strike that is paid later (A104).
        let values = points.map(\.atExpiry)
        /// Between two samples of the curve the figure is the true end.
        func end(_ sampled: Double, _ figure: Double?) -> Double {
            figure.map { abs($0 - sampled) <= abs($0) * 0.02 ? $0 : sampled } ?? sampled
        }
        func signed(_ value: Double) -> String { KeelFormat.usd(value, decimals: 0, signed: true) }
        let pointer = pointerPrice.map { geometry.readout(atX: geometry.x(forPrice: min(max($0, range.low), range.high))) }
        return StrategyPayoffSection(
            geometry: geometry,
            expiryLegend: t("options.payoff.expiry"),
            todayLegend: t("options.payoff.today"),
            spotX: geometry.x(forPrice: spot),
            moveFromX: geometry.x(forPrice: max(range.low, spot - chain.expectedMove)),
            moveToX: geometry.x(forPrice: min(range.high, spot + chain.expectedMove)),
            breakevens: summary.breakevens.filter { (range.low...range.high).contains($0) }.map {
                StrategyBreakeven(
                    x: geometry.x(forPrice: $0),
                    y: geometry.zeroY,
                    text: t("options.payoff.breakeven", KeelFormat.decimal($0))
                )
            },
            highText: signed(max(0, end(values.max() ?? 0, summary.maxProfit))),
            lowText: signed(min(0, end(values.min() ?? 0, summary.maxLoss))),
            readingText: pointer.map {
                t(
                    "options.payoff.reading",
                    environment.underlying.symbol, KeelFormat.price($0.price), signed($0.atExpiry), signed($0.today)
                )
            } ?? t(
                "options.payoff.idle",
                KeelFormat.decimal(range.low, decimals: 0),
                KeelFormat.decimal(range.high, decimals: 0)
            ),
            pointer: pointer
        )
    }

    /// The pointer over the chart; nil when it leaves.
    public mutating func point(atX x: Double?, in box: ChartBox) {
        pointerPrice = x.flatMap { x in payoff(in: box)?.geometry.price(atX: x) }
    }
}

// MARK: - Review

extension StrategyBuilderViewModel {
    public var reviewDisabledReason: String? {
        if tradedLegs.isEmpty { return t("options.review.noLegs") }
        if !environment.gate.isAllowed { return environment.gate.reason }
        if let reason = tradedLegs.compactMap({ expiredReason($0.expiryId) }).first { return reason }
        guard netPrice != nil else { return noPriceText ?? t("options.review.noPrice") }
        // The middle of an old market is no limit. A price that the user typed is his own.
        return standing != nil && draft.netText.isEmpty ? t("standing.legs") : nil
    }

    /// The order for the combo review. One leg alone goes to IBKR as an order for that contract: a combination needs two.
    ///
    /// The legs keep the sides the user trades. `SELL` with a price above zero says that money comes in.
    public var reviewSubject: ComboReviewSubject? {
        guard reviewDisabledReason == nil, let netPrice else { return nil }
        var subject = subject(at: netPrice)
        subject?.builder = self
        return subject
    }

    /// What the user trades, as the legs of one order.
    private var orderLegs: [ComboOrderLeg] {
        let count = units
        return tradedLegs.compactMap { leg in
            guard let contract = contract(of: leg) else { return nil }
            return try? ComboOrderLeg(
                conId: contract.conId ?? 0,
                ratio: abs(leg.quantity) / count,
                side: leg.side,
                contract: contract
            )
        }
    }

    func subject(at price: Double) -> ComboReviewSubject? {
        let traded = tradedLegs
        let count = units
        guard let first = traded.first, let target = contract(of: first) else { return nil }
        var order = OrderDraft(
            contract: environment.underlying,
            comboName: closingName ?? strategy?.name,
            side: isCredit ? .sell : .buy,
            orderType: "LMT",
            quantity: count,
            limitPrice: price,
            tif: draft.tif,
            tradingHours: .regular,
            isTouched: true
        )
        if traded.count == 1 {
            order.contract = target
            order.side = first.side
            order.quantity = abs(first.quantity)
        } else {
            order.comboLegs = orderLegs
            order.note = closingName == nil ? nil : OrderReference.closingStrategy
            guard order.comboLegs.count == traded.count else { return nil }
        }
        guard let summary = summary(at: price) else { return nil }
        return ComboReviewSubject(
            draft: order, legs: calculatedLegs, summary: summary, marketPrice: market?.mid,
            // One leg has the side of its contract, whatever the market does.
            isMarketOnOtherSide: traded.count > 1 && isCredit != isMarketCredit && (market?.mid ?? 0) >= 0.01
        )
    }

    /// Profit and loss at the price of the order instead of the middle of the market.
    private func summary(at price: Double) -> StrategySummary? {
        let calculated = calculatedLegs
        guard let summary, let index = calculated.firstIndex(where: { !$0.isHeld }) else { return nil }
        let target = (isCredit ? -price : price) * Double(units)
        let leg = calculated[index]
        let shares = Double(StrategyCalculator.sharesOfPrice(calculated) ?? 100)
        let share = Double(leg.quantity * leg.multiplier) / shares
        guard share != 0, let legPrice = leg.price else { return summary }
        var legs = calculated
        // From the sum of the legs: the middle of the combination is rounded to a cent, and the amount would be off by half a dollar.
        legs[index] = StrategyLeg(
            kind: leg.kind, symbol: leg.symbol, right: leg.right, strike: leg.strike, expiryId: leg.expiryId, dte: leg.dte,
            quantity: leg.quantity, price: legPrice + (target - summary.net / shares) / share,
            bid: leg.bid, ask: leg.ask, impliedVolatility: leg.impliedVolatility, greeks: leg.greeks,
            multiplier: leg.multiplier, isHeld: false
        )
        return evaluate(legs)
    }

    /// The order IBKR is asked to preview for the margin figure; nil when the Gateway cannot preview a combination.
    public var previewSubject: ComboReviewSubject? {
        environment.canPreviewCombinations && preview == nil && refusedPreview?.question != previewQuestion ? reviewSubject : nil
    }

    private static func shape(_ legs: [StrategyLeg]) -> [String] { legs.map { "\(rowId($0)) \($0.quantity)" } }

    private var previewQuestion: PreviewQuestion {
        PreviewQuestion(legs: Self.shape(tradedLegs), account: environment.account?.accountId)
    }

    /// IBKR refused the preview, or did not answer. Its words stand where the margin would, until the legs, the account or the connection
    /// are others.
    public mutating func receive(previewFailure error: any Error, for subject: ComboReviewSubject, in account: AccountNumber) {
        guard !(error is CancellationError) else { return }
        refusedPreview = RefusedPreview(
            question: PreviewQuestion(legs: Self.shape(subject.legs.filter { !$0.isHeld }), account: account),
            text: OrderReviewViewModel.message(for: error, phrases: phrases)
        )
    }

    /// Takes IBKR's preview, unless the legs changed since it was asked for.
    public mutating func receive(preview: OrderWhatIfPreview, for subject: ComboReviewSubject) {
        guard Self.shape(subject.legs) == Self.shape(calculatedLegs) else { return }
        self.preview = preview
        debitAtPreview = Self.debit(of: subject.legs.filter { !$0.isHeld })
    }
}
