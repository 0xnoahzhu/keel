import Foundation

/// Asset kind of an individual leg in an option strategy (`DATA-KIT.md`, `options.md`).
public enum StrategyLegKind: String, Sendable, Hashable, Codable, CaseIterable {
    case option = "opt"
    case stock = "stk"
}

/// Single stock/ETF or option leg in the Option Strategy Builder (`DATA-KIT.md`, `options.md`).
public struct StrategyLeg: Sendable, Hashable, Codable {
    public let kind: StrategyLegKind
    public let symbol: String?
    public let right: OptionRight?
    public let strike: Double?
    public let expiryId: String?
    /// Optional leg-specific days to expiration (for calendar/diagonal spreads; falls back to `StrategyCalculator.evaluate`'s `dte`).
    public let dte: Double?
    /// Signed leg quantity (`> 0` buy/long, `< 0` sell/short; in contracts for `.option`, in shares for `.stock`).
    public let quantity: Int
    /// Optional per-share entry/mid price (when `nil`, priced via Black-Scholes at `(spot, iv, dte)` for options or `spot` for stock).
    public let price: Double?
    public let bid: Double?
    public let ask: Double?
    public let impliedVolatility: Double?
    public let greeks: OptionGreeks?
    public let multiplier: Int
    /// True when a leg stands for what is held already (`"600 shares (held)"` in a Covered Call or Protective Put; the option that a sold leg closes), excluded from net cashflow and new buying-power debit (`options.md`).
    public let isHeld: Bool

    public init(
        kind: StrategyLegKind,
        symbol: String? = nil,
        right: OptionRight? = nil,
        strike: Double? = nil,
        expiryId: String? = nil,
        dte: Double? = nil,
        quantity: Int,
        price: Double? = nil,
        bid: Double? = nil,
        ask: Double? = nil,
        impliedVolatility: Double? = nil,
        greeks: OptionGreeks? = nil,
        multiplier: Int? = nil,
        isHeld: Bool = false
    ) {
        self.kind = kind
        self.symbol = symbol.map { (try? Contract.normalizeUSSymbol($0)) ?? $0.uppercased() }
        self.right = (kind == .option) ? right : nil
        self.strike = (kind == .option) ? strike : nil
        self.expiryId = (kind == .option) ? expiryId : nil
        self.dte = (kind == .option) ? dte : nil
        self.quantity = quantity
        self.price = price?.isFinite == true ? price : nil
        self.bid = bid?.isFinite == true ? bid : nil
        self.ask = ask?.isFinite == true ? ask : nil
        self.impliedVolatility = impliedVolatility?.isFinite == true ? impliedVolatility : nil
        self.greeks = greeks
        self.multiplier = multiplier ?? (kind == .stock ? 1 : 100)
        self.isHeld = isHeld
    }

    /// Convenience factory for an option leg (`quantity > 0` long, `quantity < 0` short).
    public static func option(
        right: OptionRight,
        strike: Double,
        quantity: Int,
        price: Double? = nil,
        bid: Double? = nil,
        ask: Double? = nil,
        impliedVolatility: Double? = nil,
        greeks: OptionGreeks? = nil,
        dte: Double? = nil,
        expiryId: String? = nil,
        symbol: String? = nil,
        multiplier: Int = 100,
        isHeld: Bool = false
    ) -> StrategyLeg {
        StrategyLeg(
            kind: .option,
            symbol: symbol,
            right: right,
            strike: strike,
            expiryId: expiryId,
            dte: dte,
            quantity: quantity,
            price: price,
            bid: bid,
            ask: ask,
            impliedVolatility: impliedVolatility,
            greeks: greeks,
            multiplier: multiplier,
            isHeld: isHeld
        )
    }

    /// Convenience factory for a stock/ETF leg (`quantity` in shares, e.g. `100` or `600`, `isHeld = true` when covered by held shares).
    public static func stock(
        quantity: Int,
        price: Double? = nil,
        isHeld: Bool = false,
        bid: Double? = nil,
        ask: Double? = nil,
        symbol: String? = nil
    ) -> StrategyLeg {
        StrategyLeg(
            kind: .stock,
            symbol: symbol,
            quantity: quantity,
            price: price,
            bid: bid,
            ask: ask,
            multiplier: 1,
            isHeld: isHeld
        )
    }

    public var side: OrderSide {
        quantity >= 0 ? .buy : .sell
    }

    /// Deduplication key matching `options.js` `legKey` (`"stk"` or `"<expiryId><right><strike>"`).
    public var mergeKey: String {
        switch kind {
        case .stock:
            return "stk"
        case .option:
            let exp = expiryId ?? ""
            let r = right?.shortCode ?? "C"
            let k = strike.map { String(format: "%.4f", $0) } ?? "0"
            return "\(exp)|\(r)|\(k)"
        }
    }
}

extension [StrategyLeg] {
    /// How much of this traded leg closes what the account holds of the same contract or share: a held one that is sold, a sold one that is
    /// bought back (A109).
    public func quantityClosed(by leg: StrategyLeg) -> Int {
        let held = filter { $0.isHeld && $0.mergeKey == leg.mergeKey && $0.multiplier == leg.multiplier }.reduce(0) { $0 + $1.quantity }
        guard held != 0, leg.quantity != 0, (held > 0) != (leg.quantity > 0) else { return 0 }
        return Swift.min(abs(held), abs(leg.quantity))
    }

    /// Every traded leg ends something that the account holds: the order opens nothing.
    public var onlyCloseWhatIsHeld: Bool {
        let traded = filter { !$0.isHeld && $0.quantity != 0 }
        return !traded.isEmpty && traded.allSatisfy { quantityClosed(by: $0) == abs($0.quantity) }
    }

    /// Whether something of this leg's contract is left once the order has filled.
    func leavesSome(of leg: StrategyLeg) -> Bool {
        filter { $0.mergeKey == leg.mergeKey && $0.multiplier == leg.multiplier }.reduce(0) { $0 + $1.quantity } != 0
    }
}

/// Net debit/credit direction of a multi-leg strategy.
public enum NetCashflowKind: String, Sendable, Hashable, Codable, CaseIterable {
    case debit
    case credit
    case even
}

/// Per-share combination quote (`Bid` / `Mid` / `Ask`) excluding already-held shares (`options.js` `comboPx`).
public struct ComboQuote: Sendable, Hashable, Codable {
    public let bid: Double
    public let mid: Double
    public let ask: Double

    public init(bid: Double, mid: Double, ask: Double) {
        self.bid = bid
        self.mid = mid
        self.ask = ask
    }

    public var isDebit: Bool { mid >= 0.0 }

    /// Estimates the implied volatility percentage (`1.0...300.0`) corresponding to a user-typed per-share limit price (`options.js` builder `implied`).
    public func impliedVolatilityPercent(
        forLimitPrice limitPrice: Double,
        averageLegIV: Double?,
        totalStrategyVega: Double,
        sharesOfPrice: Int = 100
    ) -> Double? {
        guard limitPrice.isFinite, limitPrice > 0,
              let averageLegIV, averageLegIV.isFinite,
              abs(totalStrategyVega) > 0.01 else {
            return nil
        }
        let rawPct = averageLegIV * 100.0 + ((limitPrice - abs(mid)) * Double(sharesOfPrice)) / abs(totalStrategyVega)
        return min(300.0, max(1.0, rawPct))
    }
}

/// Built-in 6-template catalog in the Option Strategy Builder (`DATA-KIT.md`, `options.md`).
public enum StrategyTemplateId: String, Sendable, Hashable, Codable, CaseIterable {
    case longCall = "long-call"
    case coveredCall = "covered-call"
    case protectivePut = "protective-put"
    case bullCallSpread = "bull-call-spread"
    case ironCondor = "iron-condor"
    case straddle = "straddle"

    public var name: String {
        switch self {
        case .longCall: return "Long call"
        case .coveredCall: return "Covered call"
        case .protectivePut: return "Protective put"
        case .bullCallSpread: return "Bull call spread"
        case .ironCondor: return "Iron condor"
        case .straddle: return "Straddle"
        }
    }
}

/// Ready-to-apply multi-leg strategy template (`KD.templates`).
public struct StrategyTemplate: Sendable, Hashable, Codable, Identifiable {
    public let id: StrategyTemplateId
    public let name: String
    public let legs: [StrategyLeg]

    public init(id: StrategyTemplateId, legs: [StrategyLeg]) {
        self.id = id
        self.name = id.name
        self.legs = legs
    }
}

/// Sampled underlying-price point along a strategy's expiration and today payoff curves (`KD.payoff`).
public struct PayoffPoint: Sendable, Hashable, Codable {
    public let price: Double
    public let atExpiry: Double
    public let today: Double?

    public init(price: Double, atExpiry: Double, today: Double? = nil) {
        self.price = price
        self.atExpiry = atExpiry
        self.today = today
    }

    public var px: Double { price }
}

/// Comprehensive payoff, breakeven, probability-of-profit, buying-power, greek, and risk-warning summary for a single- or multi-leg strategy (`KD.strategyStats`, `options.md`).
public struct StrategySummary: Sendable, Hashable, Codable {
    /// Total net debit (`> 0`) or credit (`< 0`) in USD across newly traded legs (excluding held shares).
    public let net: Double
    /// Per-share IB combination price: `net` divided by `StrategyCalculator.sharesOfPrice`.
    public let netPerUnit: Double
    public let netKind: NetCashflowKind
    /// `"debit"`, `"credit"`, or `"even"` (`DATA-KIT.md` `netLabel`).
    public let netLabel: String
    /// Maximum profit at expiration in USD (`nil` when `unlimitedProfit == true`).
    public let maxProfit: Double?
    /// Maximum loss at expiration in USD (`<= 0`, or `nil` when `unlimitedLoss == true`).
    public let maxLoss: Double?
    public let unlimitedProfit: Bool
    public let unlimitedLoss: Bool
    /// Sorted underlying prices at expiration where strategy P&L crosses zero.
    public let breakevens: [Double]
    /// Log-normal model probability of profit at expiration (`0.0...1.0`).
    public let probabilityOfProfit: Double
    /// Estimated buying power / margin requirement in USD (`Keel estimate`).
    public let buyingPower: Double
    /// Total share-equivalent delta across all legs.
    public let delta: Double
    /// Total gamma across all legs.
    public let gamma: Double
    /// Total daily theta in USD per calendar day across all legs.
    public let theta: Double
    /// Total vega in USD per 1% IV point across all legs.
    public let vega: Double
    /// The one warning of `warnings` that has to be ticked before the order goes out.
    public static let unlimitedLossWarning = "Naked short call: the loss has no limit if the stock keeps rising."

    /// Plain-English risk warnings (naked short call, short ITM early assignment, `<= 8` DTE steep gamma/theta).
    public let warnings: [String]
    /// Per-share combination `Bid`/`Mid`/`Ask` quote.
    public let comboQuote: ComboQuote

    public init(
        net: Double,
        netPerUnit: Double,
        netKind: NetCashflowKind,
        maxProfit: Double?,
        maxLoss: Double?,
        unlimitedProfit: Bool,
        unlimitedLoss: Bool,
        breakevens: [Double],
        probabilityOfProfit: Double,
        buyingPower: Double,
        delta: Double,
        gamma: Double,
        theta: Double,
        vega: Double,
        warnings: [String],
        comboQuote: ComboQuote
    ) {
        self.net = net
        self.netPerUnit = netPerUnit
        self.netKind = netKind
        self.netLabel = netKind.rawValue
        self.maxProfit = maxProfit
        self.maxLoss = maxLoss
        self.unlimitedProfit = unlimitedProfit
        self.unlimitedLoss = unlimitedLoss
        self.breakevens = breakevens
        self.probabilityOfProfit = probabilityOfProfit
        self.buyingPower = buyingPower
        self.delta = delta
        self.gamma = gamma
        self.theta = theta
        self.vega = vega
        self.warnings = warnings
        self.comboQuote = comboQuote
    }

    /// Shorthand matching `DATA-KIT.md` `pop`.
    public var pop: Double { probabilityOfProfit }
}

// MARK: - StrategyCalculator

/// Pure multi-leg option & stock-and-option strategy evaluator (`PLAN.md` T04, `DATA-KIT.md`, `options.md`).
public enum StrategyCalculator: Sendable {
    /// Evaluates cost/credit, max profit/loss, unlimited flags, breakevens, log-normal PoP, buying power, greeks, and warnings (`dte` as whole calendar days, counted from `currentMinuteET` of today).
    public static func evaluate(
        legs: [StrategyLeg],
        spot: Double,
        iv: Double,
        dte: Int,
        currentMinuteET: Int,
        now: Date? = nil,
        schedule: SessionSchedule = .usEquities,
        riskFreeRate: Double = BlackScholes.defaultRiskFreeRate
    ) -> StrategySummary {
        evaluate(
            legs: legs,
            spot: spot,
            iv: iv,
            dte: Double(max(0, dte)),
            currentMinuteET: currentMinuteET,
            now: now,
            schedule: schedule,
            riskFreeRate: riskFreeRate
        )
    }

    /// Evaluates cost/credit, max profit/loss, unlimited flags, breakevens, log-normal PoP, buying power, greeks, and warnings (`dte` as fractional days).
    public static func evaluate(
        legs: [StrategyLeg],
        spot: Double,
        iv: Double,
        dte: Double,
        currentMinuteET: Int,
        now: Date? = nil,
        schedule: SessionSchedule = .usEquities,
        riskFreeRate: Double = BlackScholes.defaultRiskFreeRate
    ) -> StrategySummary {
        let activeLegs = legs.filter { $0.quantity != 0 }
        let cleanSpot = spot.isFinite ? max(0.01, spot) : 100.0
        let cleanIV = iv.isFinite ? max(0.001, iv) : 0.30
        let cleanDTE = dte.isFinite ? max(0.0, dte) : 0.0

        guard !activeLegs.isEmpty else {
            return StrategySummary(
                net: 0.0,
                netPerUnit: 0.0,
                netKind: .even,
                maxProfit: 0.0,
                maxLoss: 0.0,
                unlimitedProfit: false,
                unlimitedLoss: false,
                breakevens: [],
                probabilityOfProfit: 0.0,
                buyingPower: 0.0,
                delta: 0.0,
                gamma: 0.0,
                theta: 0.0,
                vega: 0.0,
                warnings: [],
                comboQuote: ComboQuote(bid: 0.0, mid: 0.0, ask: 0.0)
            )
        }

        let resolved = resolveContext(
            legs: activeLegs,
            spot: cleanSpot,
            iv: cleanIV,
            defaultDTE: cleanDTE,
            currentMinuteET: currentMinuteET,
            now: now,
            schedule: schedule,
            riskFreeRate: riskFreeRate
        )

        let rawNet = resolved.legs.reduce(0.0) { acc, item in
            item.leg.isHeld ? acc : (acc + Double(item.leg.quantity * item.leg.multiplier) * item.entryPrice)
        }
        let net = round2(rawNet)
        let netKind: NetCashflowKind = net > 0 ? .debit : (net < 0 ? .credit : .even)
        let comboQuote = computeComboQuote(resolved.legs)

        // Asymptotic slope as underlying price S -> +infinity: stock shares + call option shares.
        let asymptoticSlope = resolved.legs.reduce(0.0) { acc, item in
            switch item.leg.kind {
            case .stock:
                return acc + Double(item.leg.quantity * item.leg.multiplier)
            case .option:
                if item.leg.right == .call {
                    return acc + Double(item.leg.quantity * item.leg.multiplier)
                }
                return acc
            }
        }
        let coverage = callCoverage(resolved.legs)
        let unlimitedProfit = asymptoticSlope > 1e-9
        let unlimitedLoss = coverage.isLossUnlimited

        // Build exact evaluation grid containing S = 0, every option strike, and 400 dense samples up to 2.5 * max(spot, maxStrike).
        let optionStrikes = resolved.legs.compactMap { $0.leg.kind == .option ? $0.strike : nil }
        let topPrice = max(cleanSpot, optionStrikes.max() ?? cleanSpot) * 2.5
        var sampleXs: [Double] = [0.0] + optionStrikes
        sampleXs.reserveCapacity(405 + optionStrikes.count)
        for i in 1...400 {
            sampleXs.append((topPrice * Double(i)) / 400.0)
        }
        sampleXs.sort()

        // Deduplicate adjacent identical X values (`< 1e-9`).
        var uniqueXs: [Double] = []
        uniqueXs.reserveCapacity(sampleXs.count)
        for x in sampleXs {
            if let last = uniqueXs.last, abs(x - last) <= 1e-9 {
                continue
            }
            uniqueXs.append(x)
        }

        let expiryYs = uniqueXs.map { x in
            pnl(context: resolved, underlyingPrice: x, atNearestExpiry: true)
        }

        let breakevens = findZeroCrossings(xs: uniqueXs, ys: expiryYs).map(round2)
        let deduplicatedBreakevens = deduplicateSorted(breakevens)

        let maxSampleY = expiryYs.max() ?? 0.0
        let minSampleY = expiryYs.min() ?? 0.0
        let maxProfit: Double? = unlimitedProfit ? nil : round2(maxSampleY)
        let maxLoss: Double? = unlimitedLoss ? nil : round2(minSampleY)

        // Log-normal probability of profit over z in -4.0...+4.0 (201 Gauss-weighted nodes).
        // With no time left the price stands: the chance is 0 or 100 percent. Shares alone are looked at over a day.
        let evalT0 = optionStrikes.isEmpty ? (1.0 / 365.0) : resolved.nearestOptionT
        let isExpired = !optionStrikes.isEmpty && resolved.nearestOptionT <= 0
        let sdT = cleanIV * evalT0.squareRoot()
        var winWeight = 0.0
        var totalWeight = 0.0
        for i in 0...200 {
            let z = -4.0 + Double(i) / 25.0
            let w = exp(-0.5 * z * z)
            totalWeight += w
            let terminalSpot = cleanSpot * exp(z * sdT - 0.5 * sdT * sdT)
            if pnl(context: resolved, underlyingPrice: terminalSpot, atNearestExpiry: true) > 0.0 {
                winWeight += w
            }
        }
        let pop = totalWeight > 0 ? ((winWeight / totalWeight) * 1_000.0).rounded() / 1_000.0 : 0.0

        // Greeks across all legs (in portfolio units: share-equivalents for delta, USD/day for theta, USD/vol-pt for vega).
        var totalDelta = 0.0
        var totalGamma = 0.0
        var totalTheta = 0.0
        var totalVega = 0.0

        for item in resolved.legs {
            let units = Double(item.leg.quantity * item.leg.multiplier)
            switch item.leg.kind {
            case .stock:
                totalDelta += units
            case .option:
                let bs = BlackScholes.evaluate(
                    spot: cleanSpot,
                    strike: item.strike,
                    timeToExpiryYears: item.timeYears,
                    volatility: item.volatility,
                    right: item.right,
                    riskFreeRate: riskFreeRate
                )
                // The last figures of IB stay after the expiry, when they mean nothing any more.
                let known = item.timeYears > 0 ? item.leg.greeks : nil
                let legDelta = known?.delta ?? bs.delta
                let legGamma = known?.gamma ?? bs.gamma
                let legTheta = known?.theta ?? bs.theta
                let legVega = known?.vega ?? bs.vega

                totalDelta += units * legDelta
                totalGamma += units * legGamma
                totalTheta += units * legTheta
                totalVega += units * legVega
            }
        }

        // Buying power & risk warnings (`keel-data.js` `strategyStats`).
        let all = resolved.legs.map(\.leg)
        // Shares that the order sells carry nothing afterwards.
        let shareLegs = resolved.legs.filter { $0.leg.kind == .stock }
        let heldShareCount = shareLegs.filter { $0.leg.isHeld && $0.leg.quantity > 0 }.reduce(0) { $0 + $1.leg.quantity }
        let heldSharesLeft = max(0, min(heldShareCount, shareLegs.reduce(0) { $0 + $1.leg.quantity }))
        // Buying back what is short takes no buying power, as in the order window: its margin comes free, and how much IBKR says.
        let buyBack = resolved.legs.reduce(0.0) { acc, item in
            guard !item.leg.isHeld, item.leg.quantity > 0 else { return acc }
            return acc + Double(all.quantityClosed(by: item.leg) * item.leg.multiplier) * item.entryPrice
        }
        let debit = round2(net - buyBack)

        let buyingPower: Double
        if all.onlyCloseWhatIsHeld {
            buyingPower = 0
        } else if unlimitedLoss {
            if coverage.nakedCallUnits > 0 {
                buyingPower = round2(coverage.nakedCallUnits * 0.2 * cleanSpot + max(0.0, -net))
            } else {
                buyingPower = round2(max(coverage.nakedShortShares * 0.5 * cleanSpot, max(0.0, -net), max(0.0, debit)))
            }
        } else if heldSharesLeft > 0 {
            func heldShareDownsideAt(_ x: Double) -> Double {
                resolved.legs.reduce(0.0) { acc, item in
                    guard item.leg.isHeld, item.leg.kind == .stock, item.leg.quantity > 0 else {
                        return acc
                    }
                    let units = Double(item.leg.quantity * item.leg.multiplier) * Double(heldSharesLeft) / Double(heldShareCount)
                    return acc + units * min(0.0, x - item.entryPrice)
                }
            }
            let minIncrementalY = zip(uniqueXs, expiryYs)
                .map { x, y in y - heldShareDownsideAt(x) }
                .min() ?? 0.0
            buyingPower = round2(max(debit, -minIncrementalY - all.valueOfCoveringCalls, 0.0))
        } else {
            buyingPower = round2(max(debit, -minSampleY - all.valueOfCoveringCalls, 0.0))
        }

        var warnings: [String] = []
        // The long call that covers a sold one is no longer there for the short shares: the loss is the sold call's doing.
        if coverage.hasShortCalls && coverage.isLossUnlimited {
            warnings.append(StrategySummary.unlimitedLossWarning)
        }

        for item in resolved.legs where !item.leg.isHeld && item.leg.kind == .option && item.leg.quantity < 0 && item.timeYears > 0
            && all.quantityClosed(by: item.leg) < -item.leg.quantity {
            let isITM = (item.right == .call) ? (item.strike < cleanSpot) : (item.strike > cleanSpot)
            if isITM {
                let strikeText = formatStrikeForWarning(item.strike)
                let rightWord = (item.right == .call) ? "call" : "put"
                warnings.append("Short \(strikeText) \(rightWord) is in the money: early assignment is possible.")
            }
        }

        let optionDTEs = resolved.legs.compactMap { item -> Int? in
            // Nothing decays in a contract that this order ends.
            guard item.leg.kind == .option, isExpired || all.leavesSome(of: item.leg) else { return nil }
            return Int(item.dteDays.rounded(.down))
        }
        if let soonestDTE = optionDTEs.min(), soonestDTE <= 8 {
            if isExpired {
                let first = resolved.legs.filter { $0.leg.kind == .option && $0.timeYears <= 0 }.compactMap(\.leg.expiryId).min()
                let close = KeelFormat.timeOfDay(minute: closingMinute(ofExpiry: first, schedule: schedule))
                warnings.append("Expired at \(close) ET.")
            } else if soonestDTE <= 0 {
                warnings.append("Expires today: time decay and gamma are steep.")
            } else if soonestDTE == 1 {
                warnings.append("Expires in 1 day: time decay and gamma are steep.")
            } else {
                warnings.append("Expires in \(soonestDTE) days: time decay and gamma are steep.")
            }
        }

        return StrategySummary(
            net: net,
            netPerUnit: round2(net / Double(sharesOfPrice(resolved.legs.map(\.leg)) ?? 100)),
            netKind: netKind,
            maxProfit: maxProfit,
            maxLoss: maxLoss,
            unlimitedProfit: unlimitedProfit,
            unlimitedLoss: unlimitedLoss,
            breakevens: deduplicatedBreakevens,
            probabilityOfProfit: pop,
            buyingPower: buyingPower,
            delta: (totalDelta * 10.0).rounded() / 10.0,
            gamma: (totalGamma * 10_000.0).rounded() / 10_000.0,
            theta: round2(totalTheta),
            vega: round2(totalVega),
            warnings: warnings,
            comboQuote: comboQuote
        )
    }

    /// What limits the loss of short calls and short shares when the stock keeps rising, in shares.
    private struct CallCoverage {
        var nakedCallUnits = 0.0
        var nakedShortShares = 0.0
        var hasShortCalls = false

        var isLossUnlimited: Bool { nakedCallUnits + nakedShortShares > 1e-9 }
    }

    /// A short call is covered by a long call that lives at least as long, or by shares; nothing else covers it. Short
    /// shares are covered by the long calls that are left.
    private static func callCoverage(_ legs: [ResolvedLeg]) -> CallCoverage {
        func units(_ item: ResolvedLeg) -> Double { Double(item.leg.quantity * item.leg.multiplier) }
        // What closes a held leg is gone with it and covers nothing else: each contract counts once, with what is left of it (A109).
        var calls: [(dte: Double, units: Double, contract: Double, key: String)] = []
        for item in legs where item.leg.kind == .option && item.right == .call {
            let key = "\(item.leg.mergeKey) \(item.leg.multiplier)"
            if let place = calls.firstIndex(where: { $0.key == key }) {
                calls[place].units += units(item)
            } else {
                calls.append((item.dteDays, units(item), Double(item.leg.multiplier), key))
            }
        }
        var long = calls.filter { $0.units > 0 }
        let short = calls.filter { $0.units < 0 }.sorted { $0.dte > $1.dte }
        let shares = legs.filter { $0.leg.kind == .stock }.reduce(0.0) { $0 + units($1) }
        var freeShares = max(0, shares)

        var result = CallCoverage(hasShortCalls: !short.isEmpty)
        // The short call that lives longest has the fewest long calls that can cover it, so it chooses first.
        for item in short {
            var open = -item.units
            for index in long.indices where long[index].dte >= item.dte - 1e-9 && open > 0 {
                let used = min(open, long[index].units)
                long[index].units -= used
                open -= used
            }
            // Shares cover whole contracts only.
            let contract = item.contract
            let byShares = min((open / contract).rounded(.up), (freeShares / contract).rounded(.down)) * contract
            freeShares -= byShares
            result.nakedCallUnits += max(0, open - byShares)
        }
        if shares < 0 { result.nakedShortShares = max(0, -shares - long.reduce(0.0) { $0 + $1.units }) }
        return result
    }

    /// The shares that the short calls of `legs` still need: nothing in `legs` covers them.
    public static func sharesNeededToCover(_ legs: [StrategyLeg], dte: Double) -> Int {
        let active = legs.filter { $0.quantity != 0 }
        let firstExpiry = earliestExpiry(of: active)
        let resolved = active.map { leg in
            ResolvedLeg(
                leg: leg, right: leg.right ?? .call, strike: leg.strike ?? 0,
                dteDays: daysLeft(of: leg, firstExpiry: firstExpiry, defaultDTE: dte),
                timeYears: 0, volatility: 0, entryPrice: 0
            )
        }
        return Int(callCoverage(resolved).nakedCallUnits.rounded(.up))
    }

    /// Computes sampled `PayoffPoint` values (`atExpiry` and `today`) across `lowPrice...highPrice` (defaulting to `±20%` around `spot`, `80` points) (`KD.payoff`).
    public static func payoff(
        legs: [StrategyLeg],
        spot: Double,
        iv: Double,
        dte: Double,
        currentMinuteET: Int,
        lowPrice: Double? = nil,
        highPrice: Double? = nil,
        sampleCount: Int = 80,
        now: Date? = nil,
        schedule: SessionSchedule = .usEquities,
        riskFreeRate: Double = BlackScholes.defaultRiskFreeRate
    ) -> [PayoffPoint] {
        let count = max(1, sampleCount)
        let cleanSpot = spot.isFinite ? max(0.01, spot) : 100.0
        let cleanIV = iv.isFinite ? max(0.001, iv) : 0.30
        let cleanDTE = dte.isFinite ? max(0.0, dte) : 0.0

        var lo = (lowPrice?.isFinite == true ? lowPrice : nil) ?? (cleanSpot * 0.8)
        var hi = (highPrice?.isFinite == true ? highPrice : nil) ?? (cleanSpot * 1.2)
        lo = max(0.0, lo)
        if hi < lo { swap(&lo, &hi) }

        let activeLegs = legs.filter { $0.quantity != 0 }
        guard !activeLegs.isEmpty else {
            return (0..<count).map { idx in
                let t = count > 1 ? Double(idx) / Double(count - 1) : 0.0
                let px = round2(lo + (hi - lo) * t)
                return PayoffPoint(price: px, atExpiry: 0.0, today: 0.0)
            }
        }

        let resolved = resolveContext(
            legs: activeLegs,
            spot: cleanSpot,
            iv: cleanIV,
            defaultDTE: cleanDTE,
            currentMinuteET: currentMinuteET,
            now: now,
            schedule: schedule,
            riskFreeRate: riskFreeRate
        )

        var prices = (0..<count).map { idx in
            round2(lo + (hi - lo) * (count > 1 ? Double(idx) / Double(count - 1) : 0.0))
        }
        // The curve bends at the strikes: the sample beside each one moves onto it, so that no tip is cut off.
        var isStrike = Array(repeating: false, count: prices.count)
        for strike in Set(resolved.legs.filter { $0.leg.kind == .option }.map(\.strike)).sorted() where strike > lo && strike < hi {
            let free = prices.indices.dropFirst().dropLast().filter { !isStrike[$0] }
            if let nearest = free.min(by: { abs(prices[$0] - strike) < abs(prices[$1] - strike) }) {
                prices[nearest] = strike
                isStrike[nearest] = true
            } else {
                prices.append(strike)
                isStrike.append(true)
            }
        }
        return prices.sorted().map { px in
            let expPnL = round2(pnl(context: resolved, underlyingPrice: px, atNearestExpiry: true))
            let todayPnL = round2(pnl(context: resolved, underlyingPrice: px, atNearestExpiry: false))
            return PayoffPoint(price: px, atExpiry: expPnL, today: todayPnL)
        }
    }

    /// Stacks or offsets a leg inside an existing leg array (`options.js` `addLeg`): clicking the same cell increments quantity, clicking the opposite cell offsets, and reaching `0` removes the leg.
    public static func addingLeg(
        _ leg: StrategyLeg,
        quantityDelta: Int,
        to existing: [StrategyLeg]
    ) -> [StrategyLeg] {
        guard quantityDelta != 0 else { return existing }
        let key = leg.mergeKey
        guard let index = existing.firstIndex(where: { $0.mergeKey == key }) else {
            let inserted = StrategyLeg(
                kind: leg.kind,
                symbol: leg.symbol,
                right: leg.right,
                strike: leg.strike,
                expiryId: leg.expiryId,
                dte: leg.dte,
                quantity: quantityDelta,
                price: leg.price,
                bid: leg.bid,
                ask: leg.ask,
                impliedVolatility: leg.impliedVolatility,
                greeks: leg.greeks,
                multiplier: leg.multiplier,
                isHeld: leg.isHeld
            )
            return existing + [inserted]
        }

        let current = existing[index]
        let newQty = current.quantity + quantityDelta
        guard newQty != 0 else {
            var copy = existing
            copy.remove(at: index)
            return copy
        }

        let updated = StrategyLeg(
            kind: current.kind,
            symbol: current.symbol,
            right: current.right,
            strike: current.strike,
            expiryId: current.expiryId,
            dte: current.dte,
            quantity: newQty,
            price: leg.price ?? current.price,
            bid: leg.bid ?? current.bid,
            ask: leg.ask ?? current.ask,
            impliedVolatility: leg.impliedVolatility ?? current.impliedVolatility,
            greeks: leg.greeks ?? current.greeks,
            multiplier: current.multiplier,
            isHeld: (current.kind == .stock && newQty > 0) ? current.isHeld : false
        )
        var copy = existing
        copy[index] = updated
        return copy
    }

    /// Generates the 6 canonical Strategy Builder templates (`Long call`, `Covered call`, `Protective put`, `Bull call spread`, `Iron condor`, `Straddle`), automatically utilizing round lots of `heldShares` (`>= 100`) when present (`KD.templates`).
    ///
    /// With `strikes`, those the expiry really has, every leg stands on one of them and a wing two strikes further out; without them the
    /// strikes are worked out from `strikeStep`, a few steps from the price at most.
    public static func templates(
        symbol: String,
        spot: Double,
        iv: Double,
        dte: Double,
        currentMinuteET: Int,
        expiryId: String,
        strikeStep: Double? = nil,
        strikes: [Double] = [],
        heldShares: Int = 0,
        now: Date? = nil,
        schedule: SessionSchedule = .usEquities,
        riskFreeRate: Double = BlackScholes.defaultRiskFreeRate
    ) -> [StrategyTemplate] {
        guard spot.isFinite, spot > 0, iv.isFinite, iv > 0 else { return [] }
        let normalizedSym = (try? Contract.normalizeUSSymbol(symbol)) ?? symbol.uppercased()
        let step = strikeStep ?? OptionChain.defaultStrikeStep(forSpot: spot)
        let T = optionTimeYears(
            dteDays: max(0.0, dte),
            currentMinuteET: currentMinuteET,
            closingMinuteET: closingMinute(ofExpiry: expiryId, schedule: schedule) - clockChange(from: now, toExpiry: expiryId)
        )
        let em = spot * iv * T.squareRoot()

        func nearestStrike(_ x: Double) -> Double {
            if let listed = strikes.min(by: { (abs($0 - x), -$0) < (abs($1 - x), -$1) }) { return listed }
            return round2((x / step).rounded() * step)
        }
        /// The strike a number of places above or below another one, at the end of the listed ones the last.
        func strike(_ places: Int, from strike: Double) -> Double {
            guard let place = strikes.firstIndex(of: strike) else { return round2(max(step, strike + Double(places) * step)) }
            return strikes[min(max(0, place + places), strikes.count - 1)]
        }

        let k0 = nearestStrike(spot)
        let farOffset = Double(min(8, max(5, Int(ceil(em / step))))) * step
        func clampAbove(_ x: Double) -> Double {
            if !strikes.isEmpty { return max(nearestStrike(x), strike(1, from: k0)) }
            return round2(min(max(nearestStrike(x), k0 + step), k0 + farOffset))
        }
        func clampBelow(_ x: Double) -> Double {
            if !strikes.isEmpty { return min(nearestStrike(x), strike(-1, from: k0)) }
            return round2(min(max(nearestStrike(x), max(step, k0 - farOffset)), max(step, k0 - step)))
        }

        let callWingShort = clampAbove(spot + em)
        let putWingShort = clampBelow(spot - em)
        let lots = max(1, max(0, heldShares) / 100)
        let usesHeld = heldShares >= 100

        func makeOption(_ right: OptionRight, _ strike: Double, _ qty: Int) -> StrategyLeg {
            let logM = log(strike / spot)
            let skewIV = iv * (1.0 + 2.2 * logM * logM - 0.12 * logM)
            let px = round2(
                BlackScholes.evaluate(
                    spot: spot,
                    strike: strike,
                    timeToExpiryYears: T,
                    volatility: skewIV,
                    right: right,
                    riskFreeRate: riskFreeRate
                ).price
            )
            return StrategyLeg.option(
                right: right,
                strike: strike,
                quantity: qty,
                price: px,
                impliedVolatility: skewIV,
                dte: dte,
                expiryId: expiryId,
                symbol: normalizedSym
            )
        }

        let stockLeg = StrategyLeg.stock(
            quantity: lots * 100,
            price: spot,
            isHeld: usesHeld,
            symbol: normalizedSym
        )

        return [
            StrategyTemplate(
                id: .longCall,
                legs: [makeOption(.call, k0, 1)]
            ),
            StrategyTemplate(
                id: .coveredCall,
                legs: [stockLeg, makeOption(.call, clampAbove(spot + em * 0.8), -lots)]
            ),
            StrategyTemplate(
                id: .protectivePut,
                legs: [stockLeg, makeOption(.put, clampBelow(spot - em * 0.8), lots)]
            ),
            StrategyTemplate(
                id: .bullCallSpread,
                legs: [makeOption(.call, k0, 1), makeOption(.call, strike(2, from: k0), -1)]
            ),
            StrategyTemplate(
                id: .ironCondor,
                legs: [
                    makeOption(.put, strike(-2, from: putWingShort), 1),
                    makeOption(.put, putWingShort, -1),
                    makeOption(.call, callWingShort, -1),
                    makeOption(.call, strike(2, from: callWingShort), 1)
                ]
            ),
            StrategyTemplate(
                id: .straddle,
                legs: [makeOption(.call, k0, 1), makeOption(.put, k0, 1)]
            )
        ]
    }

    // MARK: - Internal Payoff Evaluation Helpers

    private struct ResolvedLeg {
        let leg: StrategyLeg
        let right: OptionRight
        let strike: Double
        let dteDays: Double
        let timeYears: Double
        let volatility: Double
        let entryPrice: Double
    }

    private struct ResolvedStrategyContext {
        let spot: Double
        let riskFreeRate: Double
        let nearestOptionT: Double
        let legs: [ResolvedLeg]
    }

    /// The minute an option stops on its day of expiry: the close of the stock market, at 1:00 PM on a half day.
    private static func closingMinute(ofExpiry expiryId: String?, schedule: SessionSchedule) -> Int {
        let day = expiryId.flatMap { TradeDate(yyyymmdd: String($0.prefix(8))) }
        return min(960, day.flatMap { schedule.regularCloseMinute(on: $0) } ?? 960)
    }

    /// The minutes by which the clocks of New York go forward between `now` and the day of expiry: that much less time is left than the
    /// days and minutes say. Below zero where they go back.
    private static func clockChange(from now: Date?, toExpiry expiryId: String?) -> Int {
        guard let now, let day = expiryId.flatMap({ TradeDate(yyyymmdd: String($0.prefix(8))) }) else { return 0 }
        let newYork = TradeDate.easternTimeZone
        return (newYork.secondsFromGMT(for: day.easternDate(minuteOfDay: 720)) - newYork.secondsFromGMT(for: now)) / 60
    }

    /// The time from `currentMinuteET` of today to `closingMinuteET` of the day that is `dteDays` whole days away.
    private static func optionTimeYears(
        dteDays: Double,
        currentMinuteET: Int,
        closingMinuteET: Int
    ) -> Double {
        let cleanDTE = dteDays.isFinite ? max(0.0, dteDays) : 0.0
        if abs(cleanDTE - cleanDTE.rounded()) <= 1e-9 {
            let days = cleanDTE.rounded() + Double(closingMinuteET - currentMinuteET) / 1_440.0
            return max(0.0, days) / 365.0
        }
        return BlackScholes.timeToExpiryYears(dte: cleanDTE)
    }

    private static func earliestExpiry(of legs: [StrategyLeg]) -> TradeDate? {
        legs.compactMap { $0.kind == .option ? $0.expiryId.flatMap { TradeDate(yyyymmdd: $0) } : nil }.min()
    }

    /// The days a leg has left: its own, or `defaultDTE` for the first expiry and more for the later ones.
    private static func daysLeft(of leg: StrategyLeg, firstExpiry: TradeDate?, defaultDTE: Double) -> Double {
        if let own = leg.dte { return max(0.0, own) }
        guard leg.kind == .option, let firstExpiry, let expiry = leg.expiryId.flatMap({ TradeDate(yyyymmdd: $0) }) else {
            return max(0.0, defaultDTE)
        }
        return max(0.0, defaultDTE + Double(max(0, expiry.calendarDays(from: firstExpiry))))
    }

    private static func resolveContext(
        legs: [StrategyLeg],
        spot: Double,
        iv: Double,
        defaultDTE: Double,
        currentMinuteET: Int,
        now: Date?,
        schedule: SessionSchedule,
        riskFreeRate: Double
    ) -> ResolvedStrategyContext {
        let earliestExpiryDate = earliestExpiry(of: legs)

        let endsAll = !legs.contains { $0.kind == .option && legs.leavesSome(of: $0) }
        var nearestT = Double.greatestFiniteMagnitude
        var tempLegs: [ResolvedLeg] = []
        tempLegs.reserveCapacity(legs.count)

        for leg in legs {
            let legDTE = daysLeft(of: leg, firstExpiry: earliestExpiryDate, defaultDTE: defaultDTE)
            let legT = optionTimeYears(
                dteDays: legDTE,
                currentMinuteET: currentMinuteET,
                closingMinuteET: closingMinute(ofExpiry: leg.expiryId, schedule: schedule) - clockChange(from: now, toExpiry: leg.expiryId)
            )
            let right = leg.right ?? .call
            let strike = max(0.01, leg.strike ?? spot)
            let legVol: Double
            if let explicitIV = leg.impliedVolatility, explicitIV > 0 {
                legVol = explicitIV
            } else {
                legVol = iv
            }

            let entryPrice: Double
            if let explicitPrice = leg.price {
                entryPrice = explicitPrice
            } else if leg.kind == .stock {
                entryPrice = spot
            } else {
                entryPrice = BlackScholes.evaluate(
                    spot: spot,
                    strike: strike,
                    timeToExpiryYears: legT,
                    volatility: legVol,
                    right: right,
                    riskFreeRate: riskFreeRate
                ).price
            }

            // The strategy ends with the first of the options that are left; what the order only closes has no expiry to wait for (A109).
            if leg.kind == .option && legT < nearestT && (legs.leavesSome(of: leg) || endsAll) {
                nearestT = legT
            }

            tempLegs.append(
                ResolvedLeg(
                    leg: leg,
                    right: right,
                    strike: strike,
                    dteDays: legDTE,
                    timeYears: legT,
                    volatility: legVol,
                    entryPrice: entryPrice
                )
            )
        }

        let resolvedNearestT = nearestT.isFinite && nearestT < Double.greatestFiniteMagnitude ? nearestT : 0.0
        return ResolvedStrategyContext(
            spot: spot,
            riskFreeRate: riskFreeRate,
            nearestOptionT: resolvedNearestT,
            legs: tempLegs
        )
    }

    private static func pnl(
        context: ResolvedStrategyContext,
        underlyingPrice x: Double,
        atNearestExpiry: Bool
    ) -> Double {
        var sum = 0.0
        for item in context.legs {
            let units = Double(item.leg.quantity * item.leg.multiplier)
            let theoreticalValue: Double
            switch item.leg.kind {
            case .stock:
                theoreticalValue = x
            case .option:
                let remainingT = max(0.0, item.timeYears - (atNearestExpiry ? context.nearestOptionT : 0.0))
                theoreticalValue = BlackScholes.evaluate(
                    spot: x,
                    strike: item.strike,
                    timeToExpiryYears: remainingT,
                    volatility: item.volatility,
                    right: item.right,
                    riskFreeRate: context.riskFreeRate
                ).price
            }
            sum += units * (theoreticalValue - item.entryPrice)
        }
        return sum
    }

    /// How many shares a price per share counts for: the multiplier that the traded options have in common, 100 for shares alone. Nil
    /// when their multipliers differ, or when shares are traded beside options of another size: such legs have no net price.
    public static func sharesOfPrice(_ legs: [StrategyLeg]) -> Int? {
        let traded = legs.filter { !$0.isHeld && $0.quantity != 0 }
        let multipliers = Set(traded.filter { $0.kind == .option }.map(\.multiplier))
        guard multipliers.count <= 1 else { return nil }
        let shares = multipliers.first ?? 100
        return shares == 100 || traded.allSatisfy { $0.kind == .option } ? shares : nil
    }

    private static func computeComboQuote(_ resolvedLegs: [ResolvedLeg]) -> ComboQuote {
        let active = resolvedLegs.filter { !$0.leg.isHeld }
        guard !active.isEmpty else {
            return ComboQuote(bid: 0.0, mid: 0.0, ask: 0.0)
        }

        let shares = Double(sharesOfPrice(active.map(\.leg)) ?? 100)
        var mid = 0.0
        var buyNatural = 0.0
        var sellNatural = 0.0

        for item in active {
            let unitRatio = Double(item.leg.quantity * item.leg.multiplier) / shares
            let legMid = item.entryPrice
            let legBid = item.leg.bid ?? legMid
            let legAsk = item.leg.ask ?? legMid

            mid += unitRatio * legMid
            buyNatural += unitRatio * (item.leg.quantity > 0 ? legAsk : legBid)
            sellNatural += unitRatio * (item.leg.quantity > 0 ? legBid : legAsk)
        }

        let rMid = round2(mid)
        let rBid = round2(rMid >= 0 ? sellNatural : buyNatural)
        let rAsk = round2(rMid >= 0 ? buyNatural : sellNatural)
        return ComboQuote(bid: rBid, mid: rMid, ask: rAsk)
    }

    /// Finds exact zero-crossings of a piecewise-linear curve `(xs, ys)` without falsely reporting tangent touches or flat zero wings (`KC-18`).
    internal static func findZeroCrossings(xs: [Double], ys: [Double]) -> [Double] {
        let n = min(xs.count, ys.count)
        guard n >= 2 else { return [] }
        let zeroEps = 1e-9

        var crossings: [Double] = []
        var i = 1
        while i < n {
            let prev = ys[i - 1]
            let curr = ys[i]

            if abs(prev) > zeroEps && abs(curr) > zeroEps {
                if (prev < 0 && curr > 0) || (prev > 0 && curr < 0) {
                    let t = -prev / (curr - prev)
                    crossings.append(xs[i - 1] + (xs[i] - xs[i - 1]) * t)
                }
                i += 1
            } else if abs(curr) <= zeroEps {
                // Find the entire contiguous zero run [zeroStart...zeroEnd].
                let zeroStart = abs(prev) <= zeroEps ? (i - 1) : i
                var zeroEnd = i
                while zeroEnd + 1 < n && abs(ys[zeroEnd + 1]) <= zeroEps {
                    zeroEnd += 1
                }
                let beforeIdx = zeroStart - 1
                let afterIdx = zeroEnd + 1
                if beforeIdx >= 0 && afterIdx < n {
                    let beforeVal = ys[beforeIdx]
                    let afterVal = ys[afterIdx]
                    if (beforeVal < -zeroEps && afterVal > zeroEps) || (beforeVal > zeroEps && afterVal < -zeroEps) {
                        crossings.append(0.5 * (xs[zeroStart] + xs[zeroEnd]))
                    }
                }
                i = zeroEnd + 1
            } else {
                i += 1
            }
        }
        return crossings.sorted()
    }

    private static func deduplicateSorted(_ values: [Double]) -> [Double] {
        var out: [Double] = []
        for v in values {
            if let last = out.last, abs(v - last) < 0.005 {
                continue
            }
            out.append(v)
        }
        return out
    }

    private static func formatStrikeForWarning(_ strike: Double) -> String {
        let formatted = KeelFormat.decimal(strike, decimals: 4)
        guard formatted.contains(".") else { return formatted }
        var trimmed = formatted
        while trimmed.hasSuffix("0") {
            trimmed.removeLast()
        }
        if trimmed.hasSuffix(".") {
            trimmed.removeLast()
        }
        return trimmed
    }

    internal static func round2(_ value: Double) -> Double {
        guard value.isFinite else { return 0.0 }
        let r = (value * 100.0).rounded() / 100.0
        return r == 0.0 ? 0.0 : r
    }
}

// MARK: - Option Payoff Sketch Geometry (`KC.payoff`)

/// Breakeven coordinate along an option payoff chart (`KC.payoff`).
public struct PayoffBreakevenMark: Sendable, Hashable, Codable {
    public let x: Double
    public let price: Double

    public init(x: Double, price: Double) {
        self.x = x
        self.price = price
    }

    public var px: Double { price }
}

/// Y-axis signed P&L tick on an option payoff chart (`KC.payoff`).
public struct PayoffValueTick: Sendable, Hashable, Codable {
    public let y: Double
    public let value: Double
    public let label: String

    public init(y: Double, value: Double, label: String) {
        self.y = y
        self.value = value
        self.label = label
    }
}

/// X-axis underlying-price tick on an option payoff chart (`KC.payoff`).
public struct PayoffPriceTick: Sendable, Hashable, Codable {
    public let x: Double
    public let price: Double
    public let label: String

    public init(x: Double, price: Double, label: String) {
        self.x = x
        self.price = price
        self.label = label
    }
}

/// Interpolated hover readout on an option payoff chart (`KC.payoff.at`).
public struct PayoffHoverReadout: Sendable, Hashable, Codable {
    public let price: Double
    public let atExpiry: Double
    public let today: Double
    public let x: Double
    public let yExpiry: Double
    public let yToday: Double

    public init(
        price: Double,
        atExpiry: Double,
        today: Double,
        x: Double,
        yExpiry: Double,
        yToday: Double
    ) {
        self.price = price
        self.atExpiry = atExpiry
        self.today = today
        self.x = x
        self.yExpiry = yExpiry
        self.yToday = yToday
    }
}

/// Framework-free option payoff chart geometry (`KC.payoff` in `CHART-KIT-SPEC.md`).
public struct PayoffChartGeometry: Sendable, Hashable, Codable {
    public let box: ChartBox
    public let expiry: String
    public let today: String
    public let profit: String
    public let loss: String
    public let zeroY: Double
    public let breakevens: [PayoffBreakevenMark]
    public let yTicks: [PayoffValueTick]
    public let xTicks: [PayoffPriceTick]

    internal let minPrice: Double
    internal let maxPrice: Double
    internal let maxValue: Double
    internal let pad: Double
    internal let kx: Double
    internal let ky: Double
    internal let sortedPoints: [PayoffPoint]
    internal let hasToday: Bool

    public init(
        box: ChartBox,
        expiry: String,
        today: String,
        profit: String,
        loss: String,
        zeroY: Double,
        breakevens: [PayoffBreakevenMark],
        yTicks: [PayoffValueTick],
        xTicks: [PayoffPriceTick],
        minPrice: Double,
        maxPrice: Double,
        maxValue: Double,
        pad: Double,
        kx: Double,
        ky: Double,
        sortedPoints: [PayoffPoint],
        hasToday: Bool
    ) {
        self.box = box
        self.expiry = expiry
        self.today = today
        self.profit = profit
        self.loss = loss
        self.zeroY = zeroY
        self.breakevens = breakevens
        self.yTicks = yTicks
        self.xTicks = xTicks
        self.minPrice = minPrice
        self.maxPrice = maxPrice
        self.maxValue = maxValue
        self.pad = pad
        self.kx = kx
        self.ky = ky
        self.sortedPoints = sortedPoints
        self.hasToday = hasToday
    }

    public func x(forPrice px: Double) -> Double {
        let clean = px.isFinite ? px : minPrice
        return box.x + (clean - minPrice) * kx
    }

    public func y(forValue val: Double) -> Double {
        let clean = val.isFinite ? val : 0.0
        return box.y + pad + (maxValue - clean) * ky
    }

    public func price(atX xx: Double) -> Double {
        guard kx > 0 else { return minPrice }
        let clean = xx.isFinite ? xx : box.x
        let raw = minPrice + (clean - box.x) / kx
        return min(max(raw, minPrice), maxPrice)
    }

    /// Interpolates the expiration and today P&L values under pointer `xx` (`KC.payoff.at`).
    public func readout(atX xx: Double) -> PayoffHoverReadout {
        let px = price(atX: xx)
        guard !sortedPoints.isEmpty else {
            return PayoffHoverReadout(
                price: px,
                atExpiry: 0.0,
                today: 0.0,
                x: ChartGeometry.round1(x(forPrice: px)),
                yExpiry: zeroY,
                yToday: zeroY
            )
        }
        if sortedPoints.count == 1 {
            let only = sortedPoints[0]
            let td = only.today ?? only.atExpiry
            return PayoffHoverReadout(
                price: px,
                atExpiry: only.atExpiry,
                today: td,
                x: ChartGeometry.round1(x(forPrice: px)),
                yExpiry: ChartGeometry.round1(y(forValue: only.atExpiry)),
                yToday: ChartGeometry.round1(y(forValue: td))
            )
        }

        var idx = 1
        while idx < sortedPoints.count - 1 && sortedPoints[idx].price < px {
            idx += 1
        }
        let a = sortedPoints[idx - 1]
        let c = sortedPoints[idx]
        let t = (c.price > a.price) ? ((px - a.price) / (c.price - a.price)) : 0.0
        let expVal = a.atExpiry + (c.atExpiry - a.atExpiry) * t
        let tdVal: Double
        if hasToday, let aT = a.today, let cT = c.today {
            tdVal = aT + (cT - aT) * t
        } else {
            tdVal = expVal
        }

        return PayoffHoverReadout(
            price: px,
            atExpiry: expVal,
            today: tdVal,
            x: ChartGeometry.round1(x(forPrice: px)),
            yExpiry: ChartGeometry.round1(y(forValue: expVal)),
            yToday: ChartGeometry.round1(y(forValue: tdVal))
        )
    }
}

extension ChartGeometry {
    /// Builds option payoff curves (`expiry`, `today`), closed `profit`/`loss` fill areas against `zeroY`, breakeven markers, and non-overlapping signed Y / price X ticks (`KC.payoff`).
    public static func payoff(
        points: [PayoffPoint],
        box: ChartBox,
        padding: Double = 10.0,
        targetYTicks: Int = 4,
        targetXTicks: Int = 5
    ) -> PayoffChartGeometry {
        let b = box.sanitized
        let pts = points
            .filter { $0.price.isFinite && $0.atExpiry.isFinite }
            .sorted { $0.price < $1.price }
        let n = pts.count
        let hasToday = n > 0 && pts.allSatisfy { ($0.today?.isFinite == true) }
        let pad = min(max(padding.isFinite ? padding : 10.0, 0.0), b.height / 2.0)

        var lo = 0.0
        var hi = 0.0
        for p in pts {
            lo = min(lo, p.atExpiry)
            hi = max(hi, p.atExpiry)
            if hasToday, let td = p.today {
                lo = min(lo, td)
                hi = max(hi, td)
            }
        }
        if hi == lo {
            lo -= 1.0
            hi += 1.0
        }

        let p0 = n > 0 ? pts[0].price : 0.0
        let hasPriceSpan = (n > 1 && pts[n - 1].price > p0)
        let p1 = hasPriceSpan ? pts[n - 1].price : p0
        let kx = hasPriceSpan ? (b.width / (p1 - p0)) : 0.0
        let ky = max(1.0, b.height - 2.0 * pad) / max(1e-9, hi - lo)

        func xAt(_ px: Double) -> Double { b.x + (px - p0) * kx }
        func yAt(_ val: Double) -> Double { b.y + pad + (hi - val) * ky }
        func pt(_ px: Double, _ yy: Double) -> String {
            "\(svgNumber(round1(xAt(px)))) \(svgNumber(yy))"
        }

        let zeroY = round1(yAt(0.0))

        let expiryPath: String
        if n > 1 {
            expiryPath = "M" + pts.map { pt($0.price, round1(yAt($0.atExpiry))) }.joined(separator: "L")
        } else {
            expiryPath = ""
        }

        let todayPath: String
        if hasToday && n > 1 {
            todayPath = "M" + pts.map { pt($0.price, round1(yAt($0.today ?? 0.0))) }.joined(separator: "L")
        } else {
            todayPath = ""
        }

        let rawCrossings = StrategyCalculator.findZeroCrossings(
            xs: pts.map(\.price),
            ys: pts.map(\.atExpiry)
        )
        let breakevens = rawCrossings.map { px in
            let roundedPx = (px * 10_000.0).rounded() / 10_000.0
            return PayoffBreakevenMark(x: round1(xAt(roundedPx)), price: roundedPx)
        }

        // Strict segment cuts for profit/loss closed polygon areas.
        var segmentCuts = Array<Double?>(repeating: nil, count: n)
        if n >= 2 {
            for i in 1..<n {
                let a = pts[i - 1].atExpiry
                let c = pts[i].atExpiry
                if a * c < 0.0 {
                    segmentCuts[i] = pts[i - 1].price + ((pts[i].price - pts[i - 1].price) * a) / (a - c)
                }
            }
        }

        func closedArea(sign: Double) -> String {
            guard n > 1 else { return "" }
            var d: [String] = []
            var hasPositive = false
            for i in 0..<n {
                if let cut = segmentCuts[i] {
                    d.append(pt(cut, zeroY))
                }
                let v = pts[i].atExpiry * sign
                if v > 0.0 {
                    hasPositive = true
                }
                d.append(pt(pts[i].price, v > 0.0 ? round1(yAt(pts[i].atExpiry)) : zeroY))
            }
            guard hasPositive else { return "" }
            return "M\(pt(p0, zeroY))L\(d.joined(separator: "L"))L\(pt(p1, zeroY))Z"
        }

        let profitPath = closedArea(sign: 1.0)
        let lossPath = closedArea(sign: -1.0)

        var yTicks: [PayoffValueTick] = []
        if b.height > 12.0 {
            let yScale = pixelTicks(
                min: hi - (b.height - 6.0 - pad) / ky,
                max: hi - (6.0 - pad) / ky,
                pixelsPerUnit: ky,
                targetCount: max(1, targetYTicks),
                minPixelsApart: 24.0,
                maxDecimals: 2
            )
            let yDp = stepDecimals(yScale.step)
            yTicks = yScale.ticks.map { v in
                PayoffValueTick(
                    y: round1(yAt(v)),
                    value: v,
                    label: KeelFormat.signed(v, decimals: yDp)
                )
            }
        }

        var xTicks: [PayoffPriceTick] = []
        if n > 0 && b.width > 24.0 && kx > 0 {
            let xScale = pixelTicks(
                min: p0 + 12.0 / kx,
                max: p1 - 12.0 / kx,
                pixelsPerUnit: kx,
                targetCount: max(1, targetXTicks),
                minPixelsApart: 56.0,
                maxDecimals: 2
            )
            let xDp = stepDecimals(xScale.step)
            xTicks = xScale.ticks.map { px in
                PayoffPriceTick(
                    x: round1(xAt(px)),
                    price: px,
                    label: KeelFormat.decimal(px, decimals: xDp)
                )
            }
        }

        return PayoffChartGeometry(
            box: b,
            expiry: expiryPath,
            today: todayPath,
            profit: profitPath,
            loss: lossPath,
            zeroY: zeroY,
            breakevens: breakevens,
            yTicks: yTicks,
            xTicks: xTicks,
            minPrice: p0,
            maxPrice: p1,
            maxValue: hi,
            pad: pad,
            kx: kx,
            ky: ky,
            sortedPoints: pts,
            hasToday: hasToday
        )
    }
}
