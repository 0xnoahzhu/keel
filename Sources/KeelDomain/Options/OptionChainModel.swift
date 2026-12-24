import Foundation

/// Theoretical Black-Scholes-Merton price and greeks for a single US equity or ETF option (`DATA-KIT.md`, `options.md`).
public struct BlackScholesResult: Sendable, Hashable, Codable {
    /// Theoretical per-share option value in USD (`>= 0`).
    public let price: Double
    /// Per-share option delta (`0...1` for calls, `-1...0` for puts).
    public let delta: Double
    /// Per-share option gamma (`>= 0`).
    public let gamma: Double
    /// Per-share daily time decay (`USD / share / calendar day`, `/ 365`).
    public let theta: Double
    /// Per-share volatility sensitivity (`USD / share / 1% IV point`, `/ 100`).
    public let vega: Double

    public init(
        price: Double,
        delta: Double,
        gamma: Double,
        theta: Double,
        vega: Double
    ) {
        self.price = price
        self.delta = delta
        self.gamma = gamma
        self.theta = theta
        self.vega = vega
    }
}

/// Pure Black-Scholes-Merton pricing, greeks, and implied-volatility solver for listed US equity/ETF options.
public enum BlackScholes: Sendable {
    /// Default annualized risk-free interest rate (`4.0%`, matching `DATA-KIT` v1.1 `RF = 0.04`).
    public static let defaultRiskFreeRate: Double = 0.04

    private static let invSqrt2Pi: Double = 1.0 / (2.0 * Double.pi).squareRoot()

    /// Standard normal probability density function `φ(x)`.
    public static func normalPDF(_ x: Double) -> Double {
        guard x.isFinite else { return 0.0 }
        return exp(-0.5 * x * x) * invSqrt2Pi
    }

    /// Standard normal cumulative distribution function `Φ(x)` (Abramowitz & Stegun 7.1.26, max error `< 1.5e-7`).
    public static func normalCDF(_ x: Double) -> Double {
        guard x.isFinite else { return x.isNaN ? 0.5 : (x > 0 ? 1.0 : 0.0) }
        if x == 0.0 { return 0.5 }
        let z = abs(x) / 2.0.squareRoot()
        let t = 1.0 / (1.0 + 0.3275911 * z)
        let poly = (((((1.061405429 * t - 1.453152027) * t + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t)
        let erfApprox = 1.0 - poly * exp(-z * z)
        return 0.5 * (1.0 + (x >= 0 ? erfApprox : -erfApprox))
    }

    /// Converts whole calendar `dte` plus remaining intraday minutes until the regular close (`960` = `4:00 PM` ET) into fractional years (`/ 365`).
    public static func timeToExpiryYears(
        dte: Int,
        currentMinuteET: Int,
        regularCloseMinuteET: Int = 960
    ) -> Double {
        let intradayFraction = Double(regularCloseMinuteET - currentMinuteET) / 1_440.0
        return max(0.0, (Double(max(0, dte)) + intradayFraction) / 365.0)
    }

    /// Converts fractional `dte` days into fractional years (`/ 365`).
    public static func timeToExpiryYears(dte: Double) -> Double {
        guard dte.isFinite, dte > 0 else { return 0.0 }
        return dte / 365.0
    }

    /// Evaluates theoretical option price and greeks (`theta` per calendar day, `vega` per 1% volatility point).
    public static func evaluate(
        spot: Double,
        strike: Double,
        timeToExpiryYears T: Double,
        volatility: Double,
        right: OptionRight,
        riskFreeRate: Double = defaultRiskFreeRate,
        dividendYield: Double = 0.0
    ) -> BlackScholesResult {
        let S = spot.isFinite ? max(0.0, spot) : 0.0
        let K = strike.isFinite ? max(0.0, strike) : 0.0
        let cleanT = T.isFinite ? max(0.0, T) : 0.0
        let vol = volatility.isFinite ? max(0.0, volatility) : 0.0
        let r = riskFreeRate.isFinite ? riskFreeRate : defaultRiskFreeRate
        let q = dividendYield.isFinite ? max(0.0, dividendYield) : 0.0

        let isCall = (right == .call)
        guard cleanT > 1e-7, vol > 1e-9, S > 0, K > 0 else {
            let intrinsic = isCall ? max(0.0, S - K) : max(0.0, K - S)
            let isITM = isCall ? (S > K) : (S < K)
            let delta = isITM ? (isCall ? 1.0 : -1.0) : 0.0
            return BlackScholesResult(
                price: intrinsic,
                delta: delta,
                gamma: 0.0,
                theta: 0.0,
                vega: 0.0
            )
        }

        let sqrtT = cleanT.squareRoot()
        let sq = vol * sqrtT
        let d1 = (log(S / K) + (r - q + 0.5 * vol * vol) * cleanT) / sq
        let d2 = d1 - sq
        let df = exp(-r * cleanT)
        let qf = exp(-q * cleanT)
        let pdf = normalPDF(d1)

        let nd1 = normalCDF(d1)
        let nd2 = normalCDF(d2)
        let callPrice = max(0.0, S * qf * nd1 - K * df * nd2)
        let gamma = (qf * pdf) / (S * sq)
        let vega = (S * qf * pdf * sqrtT) / 100.0
        let thetaCommon = -(S * qf * pdf * vol) / (2.0 * sqrtT)

        if isCall {
            let theta = (thetaCommon - r * K * df * nd2 + q * S * qf * nd1) / 365.0
            return BlackScholesResult(
                price: callPrice,
                delta: qf * nd1,
                gamma: gamma,
                theta: theta,
                vega: vega
            )
        } else {
            let nMinusD1 = normalCDF(-d1)
            let nMinusD2 = normalCDF(-d2)
            let putPrice = max(0.0, callPrice - S * qf + K * df)
            let rawPutTheta = (thetaCommon + r * K * df * nMinusD2 - q * S * qf * nMinusD1) / 365.0
            let putTheta = q == 0.0 ? min(0.0, rawPutTheta) : rawPutTheta
            return BlackScholesResult(
                price: putPrice,
                delta: qf * (nd1 - 1.0),
                gamma: gamma,
                theta: putTheta,
                vega: vega
            )
        }
    }

    /// Solves for implied volatility `σ` (`0.001...5.0`, i.e. `0.1%...500%`) matching `targetPrice` via monotonic bisection.
    public static func impliedVolatility(
        targetPrice: Double,
        spot: Double,
        strike: Double,
        timeToExpiryYears T: Double,
        right: OptionRight,
        riskFreeRate: Double = defaultRiskFreeRate,
        dividendYield: Double = 0.0
    ) -> Double? {
        guard targetPrice.isFinite, targetPrice > 0,
              spot.isFinite, spot > 0,
              strike.isFinite, strike > 0,
              T.isFinite, T > 1e-7 else {
            return nil
        }

        let r = riskFreeRate.isFinite ? riskFreeRate : defaultRiskFreeRate
        let q = dividendYield.isFinite ? max(0.0, dividendYield) : 0.0
        let upperNoArbitrageBound: Double = (right == .call)
            ? (spot * exp(-q * T))
            : (strike * exp(-r * T))
        if targetPrice >= upperNoArbitrageBound - 1e-6 {
            return nil
        }

        let lowPrice = evaluate(
            spot: spot,
            strike: strike,
            timeToExpiryYears: T,
            volatility: 0.001,
            right: right,
            riskFreeRate: riskFreeRate,
            dividendYield: dividendYield
        ).price
        if targetPrice < lowPrice - 1e-4 {
            return nil
        }
        if abs(targetPrice - lowPrice) <= 1e-4 {
            return 0.001
        }

        let highPrice = evaluate(
            spot: spot,
            strike: strike,
            timeToExpiryYears: T,
            volatility: 5.0,
            right: right,
            riskFreeRate: riskFreeRate,
            dividendYield: dividendYield
        ).price
        if targetPrice >= highPrice {
            return 5.0
        }

        var lo = 0.001
        var hi = 5.0
        for _ in 0..<64 {
            let mid = 0.5 * (lo + hi)
            let px = evaluate(
                spot: spot,
                strike: strike,
                timeToExpiryYears: T,
                volatility: mid,
                right: right,
                riskFreeRate: riskFreeRate,
                dividendYield: dividendYield
            ).price
            if px > targetPrice {
                hi = mid
            } else {
                lo = mid
            }
        }
        return 0.5 * (lo + hi)
    }
}

// MARK: - Option Chain Models

/// Weekly vs standard third-Friday monthly expiration classification (`DATA-KIT.md`).
public enum OptionExpiryKind: String, Sendable, Hashable, Codable, CaseIterable {
    case weekly
    case monthly

    /// Classifies `date` as `.monthly` if it is the third Friday of its month (or the preceding Thursday when that third Friday is an NYSE holiday).
    public static func classify(
        _ date: TradeDate,
        schedule: SessionSchedule = .usEquities
    ) -> OptionExpiryKind {
        if date.weekday == .friday && (15...21).contains(date.day) {
            return .monthly
        }
        if date.weekday == .thursday && (14...20).contains(date.day) {
            let friday = date.addingCalendarDays(1)
            if !schedule.isTradingDay(friday) {
                return .monthly
            }
        }
        return .weekly
    }
}

/// Qualitative 52-week IV Rank band (`options.md`: below 30 `"low"`, below 60 `"mid"`, else `"high"`).
public enum IVRankBand: String, Sendable, Hashable, Codable, CaseIterable {
    case low
    case mid
    case high

    public init(ivRank: Int) {
        if ivRank < 30 {
            self = .low
        } else if ivRank < 60 {
            self = .mid
        } else {
            self = .high
        }
    }
}

/// Header chip metadata for an option expiration date (`KD.expiries`, `options.md`).
public struct OptionExpirySummary: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let tradeDate: TradeDate
    public let label: String
    public let longLabel: String
    public let dte: Int
    public let kind: OptionExpiryKind
    public let expectedMove: Double
    public let expectedMovePercent: Double
    public let spansEarnings: Bool
    public let lastTradeMinuteET: Int
    public let lastTradeTimeLabel: String

    public init(
        id: String? = nil,
        tradeDate: TradeDate,
        dte: Int,
        kind: OptionExpiryKind,
        expectedMove: Double,
        expectedMovePercent: Double,
        spansEarnings: Bool = false,
        lastTradeMinuteET: Int? = nil,
        lastTradeTimeLabel: String? = nil
    ) {
        self.id = id ?? tradeDate.yyyymmdd
        self.tradeDate = tradeDate
        self.label = tradeDate.shortLabel
        self.longLabel = "\(tradeDate.shortLabel) \(tradeDate.year)"
        self.dte = max(0, dte)
        self.kind = kind
        self.expectedMove = expectedMove
        self.expectedMovePercent = expectedMovePercent
        self.spansEarnings = spansEarnings
        if let lastTradeMinuteET {
            let clamped = ((lastTradeMinuteET % 1_440) + 1_440) % 1_440
            self.lastTradeMinuteET = clamped
            self.lastTradeTimeLabel = lastTradeTimeLabel ?? "Last trade \(KeelFormat.timeOfDay(minute: clamped)) ET"
        } else if let lastTradeTimeLabel {
            self.lastTradeTimeLabel = lastTradeTimeLabel
            self.lastTradeMinuteET = KeelLabelRawParser.parseMinuteET(in: lastTradeTimeLabel) ?? 960
        } else {
            self.lastTradeMinuteET = 960
            self.lastTradeTimeLabel = "Last trade 4:00 PM ET"
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            tradeDate: try container.decode(TradeDate.self, forKey: .tradeDate),
            dte: try container.decode(Int.self, forKey: .dte),
            kind: try container.decode(OptionExpiryKind.self, forKey: .kind),
            expectedMove: try container.decode(Double.self, forKey: .expectedMove),
            expectedMovePercent: try container.decode(Double.self, forKey: .expectedMovePercent),
            spansEarnings: try container.decodeIfPresent(Bool.self, forKey: .spansEarnings) ?? false,
            lastTradeMinuteET: try container.decodeIfPresent(Int.self, forKey: .lastTradeMinuteET),
            lastTradeTimeLabel: try container.decodeIfPresent(String.self, forKey: .lastTradeTimeLabel)
        )
    }

    /// Computes an `OptionExpirySummary` from underlying `spot`, `impliedVolatility`, and optional stock `earnings` (`DATA-KIT.md`).
    public static func make(
        tradeDate: TradeDate,
        now: Date,
        spot: Double,
        impliedVolatility: Double,
        earnings: EarningsEstimate? = nil,
        schedule: SessionSchedule = .usEquities
    ) -> OptionExpirySummary {
        let dte = OptionExpiryTime.daysLeft(until: tradeDate, at: now)
        let move = OptionExpiryTime.expectedMove(
            spot: spot, volatility: impliedVolatility,
            years: OptionExpiryTime.yearsLeft(until: tradeDate, at: now, schedule: schedule)
        )
        let spansEarn: Bool
        if let earnings {
            spansEarn = dte > earnings.daysToEarnings
                || (dte == earnings.daysToEarnings && earnings.timing != .afterClose)
        } else {
            spansEarn = false
        }
        let expiryCloseMinute = schedule.regularCloseMinute(on: tradeDate) ?? schedule.defaultRegularCloseMinute
        let lastTradeLabel = "Last trade \(KeelFormat.timeOfDay(minute: expiryCloseMinute)) ET"
        return OptionExpirySummary(
            tradeDate: tradeDate,
            dte: dte,
            kind: OptionExpiryKind.classify(tradeDate, schedule: schedule),
            expectedMove: move.dollars,
            expectedMovePercent: move.percent,
            spansEarnings: spansEarn,
            lastTradeMinuteET: expiryCloseMinute,
            lastTradeTimeLabel: lastTradeLabel
        )
    }
}

/// Configurable columns of the Option Chain table (`options.js` `INNER` / `DEF`).
public enum OptionChainColumn: String, Sendable, Hashable, Codable, CaseIterable {
    case bid
    case ask
    case last
    case mark
    case iv
    case delta
    case gamma
    case theta
    case vega
    case openInterest = "oi"
    case volume

    public static let defaultColumns: [OptionChainColumn] = [
        .bid, .ask, .last, .iv, .delta, .openInterest, .volume
    ]

    public var headerTitle: String {
        switch self {
        case .bid: return "Bid"
        case .ask: return "Ask"
        case .last: return "Last"
        case .mark: return "Mark"
        case .iv: return "IV"
        case .delta: return "Delta"
        case .gamma: return "Gamma"
        case .theta: return "Theta"
        case .vega: return "Vega"
        case .openInterest: return "Open int."
        case .volume: return "Volume"
        }
    }

    public var minimumWidth: Double {
        switch self {
        case .bid, .ask, .gamma: return 60.0
        case .last, .mark: return 50.0
        case .iv: return 46.0
        case .delta, .theta, .volume: return 56.0
        case .vega: return 52.0
        case .openInterest: return 64.0
        }
    }

    public var isAlwaysVisible: Bool {
        self == .bid || self == .ask
    }
}

/// One side (Call or Put) of a strike row in an `OptionChain` (`DATA-KIT.md`, `options.md`).
public struct OptionChainQuote: Sendable, Hashable, Codable {
    private static let pennyPilotRoots: Set<String> = ["SPY", "QQQ", "IWM"]

    /// Nil when IB sent none. A bid of 0.00 is a price; an ask of 0.00 is none, nobody gives a contract away.
    public let bid: Double?
    public let ask: Double?
    /// The middle, or nil while one side has no quote.
    public let mid: Double?
    public let last: Double?
    public let mark: Double?
    public let impliedVolatility: Double?
    public let delta: Double?
    public let gamma: Double?
    public let theta: Double?
    public let vega: Double?
    public let openInterest: Int?
    public let volume: Int?
    public let heldQuantity: Int
    public let hasWorkingOrder: Bool
    public let isAdjustedNonStandard: Bool
    /// Since when nothing keeps these figures up to date. `nil`: they come over an open line.
    public var standingSince: Date? { standstill?.since }
    /// The same with the reason.
    public private(set) var standstill: QuoteStanding?
    /// IBKR sends these prices 15 minutes late.
    public private(set) var isDelayed = false

    public init(
        bid: Double?,
        ask: Double?,
        mid: Double? = nil,
        last: Double? = nil,
        mark: Double? = nil,
        impliedVolatility: Double? = nil,
        delta: Double? = nil,
        gamma: Double? = nil,
        theta: Double? = nil,
        vega: Double? = nil,
        openInterest: Int? = nil,
        volume: Int? = nil,
        heldQuantity: Int = 0,
        hasWorkingOrder: Bool = false,
        isAdjustedNonStandard: Bool = false
    ) {
        func sanitizeOptionPrice(_ value: Double?) -> Double? {
            guard let value,
                  value.isFinite,
                  value >= 0.0,
                  value < Double.greatestFiniteMagnitude / 2.0 else {
                return nil
            }
            return value
        }

        let cleanBid = sanitizeOptionPrice(bid)
        let cleanAsk = sanitizeOptionPrice(ask).flatMap { $0 > 0 ? max(cleanBid ?? 0, $0) : nil }
        let resolvedMid: Double?
        if let cleanBid, let cleanAsk {
            resolvedMid = sanitizeOptionPrice(mid) ?? (((cleanBid + cleanAsk) / 2.0 * 100.0).rounded() / 100.0)
        } else {
            resolvedMid = nil
        }
        self.bid = cleanBid
        self.ask = cleanAsk
        self.mid = resolvedMid
        self.last = sanitizeOptionPrice(last)
        self.mark = sanitizeOptionPrice(mark) ?? resolvedMid
        let sanitizedGreeks = OptionGreeks(
            impliedVolatility: isAdjustedNonStandard ? nil : impliedVolatility,
            delta: isAdjustedNonStandard ? nil : delta,
            gamma: isAdjustedNonStandard ? nil : gamma,
            theta: isAdjustedNonStandard ? nil : theta,
            vega: isAdjustedNonStandard ? nil : vega
        )
        self.impliedVolatility = sanitizedGreeks.impliedVolatility
        self.delta = sanitizedGreeks.delta
        self.gamma = sanitizedGreeks.gamma
        self.theta = sanitizedGreeks.theta
        self.vega = sanitizedGreeks.vega
        self.openInterest = openInterest
        self.volume = volume
        self.heldQuantity = heldQuantity
        self.hasWorkingOrder = hasWorkingOrder
        self.isAdjustedNonStandard = isAdjustedNonStandard
    }

    /// Help note explaining why greeks are absent (`options.md` §IB rows).
    public var missingGreeksReason: String? {
        if isAdjustedNonStandard {
            return "Not offered by IBKR for this contract"
        }
        if impliedVolatility == nil || delta == nil {
            return "IB has not computed this yet"
        }
        return nil
    }

    /// IB option price increment (`0.01` for `SPY`/`QQQ`/`IWM` or option price `< 3.00`, else `0.05`).
    public func priceIncrement(forUnderlyingSymbol symbol: String) -> Double {
        let normalized = (try? Contract.normalizeUSSymbol(symbol)) ?? symbol.uppercased()
        let refPrice = last ?? mid ?? 0
        if Self.pennyPilotRoots.contains(normalized) || refPrice < 3.0 {
            return 0.01
        }
        return 0.05
    }
}

/// Strike row pairing Call and Put quotes with ITM and ±1σ expected-move markers (`DATA-KIT.md`, `options.md`).
public struct OptionChainRow: Sendable, Hashable, Codable {
    public let strike: Double
    public let call: OptionChainQuote
    public let put: OptionChainQuote
    public let isCallInTheMoney: Bool
    public let isPutInTheMoney: Bool
    public let isInsideExpectedMove: Bool
    public let isAdjustedNonStandard: Bool
    /// Which contracts the two sides are, where the broker said so (`A93`). Quotes find their row by them.
    public let callContract: Contract?
    public let putContract: Contract?
    /// What the row is called by in the table: its strike, and for an adjusted contract beside the standard ones the next number
    /// above it (`beside`), so that two rows of one strike are two rows.
    public let place: Double
    /// Whether this expiry has the strike is not known yet (`A113`): nothing can be bought here, and nothing counts with it.
    public let isBeingLookedUp: Bool

    public init(
        strike: Double,
        call: OptionChainQuote,
        put: OptionChainQuote,
        spot: Double,
        expectedMove: Double,
        isAdjustedNonStandard: Bool = false,
        callContract: Contract? = nil,
        putContract: Contract? = nil,
        place: Double? = nil,
        isBeingLookedUp: Bool = false
    ) {
        self.isBeingLookedUp = isBeingLookedUp
        self.callContract = callContract
        self.putContract = putContract
        self.place = place ?? strike
        self.strike = strike
        self.call = call
        self.put = put
        self.isCallInTheMoney = strike < spot
        // Without a price of the stock nothing is known to be in the money.
        self.isPutInTheMoney = spot > 0 && strike > spot
        // No known move has no band, not one around the price itself.
        self.isInsideExpectedMove = expectedMove > 0 && abs(strike - spot) <= expectedMove + 1e-9
        self.isAdjustedNonStandard = isAdjustedNonStandard
    }

    public var itmCall: Bool { isCallInTheMoney }
    public var itmPut: Bool { isPutInTheMoney }
}

/// Immutable option chain snapshot for one underlying stock/ETF and expiration date (`DATA-KIT.md`, `options.md`).
public struct OptionChain: Sendable, Hashable, Codable {
    public static let indexUnsupportedSentence =
        "An index has no options in Keel. Trade its ETF or that ETF\u{2019}s options."

    public let symbol: String
    public let expiryId: String
    public let expiryDate: TradeDate?
    public let expiryLabel: String
    public let dte: Int
    public let spot: Double
    /// The volatility at the money, `0` as long as IBKR gave none; then the expected move is `0` too, and both are a dash.
    public let impliedVolatility: Double
    public let ivRank: Int
    public let ivRankBand: IVRankBand
    public let expectedMove: Double
    public let strikeStep: Double
    public let rows: [OptionChainRow]
    public let atmIndex: Int

    public init(
        symbol: String,
        expiryId: String,
        expiryDate: TradeDate? = nil,
        expiryLabel: String,
        dte: Int,
        spot: Double,
        impliedVolatility: Double,
        ivRank: Int,
        expectedMove: Double,
        strikeStep: Double,
        rows: [OptionChainRow],
        atmIndex: Int? = nil
    ) {
        self.symbol = (try? Contract.normalizeUSSymbol(symbol)) ?? symbol.uppercased()
        self.expiryId = expiryId
        self.expiryDate = expiryDate
            ?? TradeDate(yyyymmdd: expiryId)
            ?? KeelLabelRawParser.parseTradeDate(from: expiryLabel)
        self.expiryLabel = expiryLabel
        self.dte = max(0, dte)
        self.spot = spot
        self.impliedVolatility = impliedVolatility
        let clampedRank = min(100, max(0, ivRank))
        self.ivRank = clampedRank
        self.ivRankBand = IVRankBand(ivRank: clampedRank)
        self.expectedMove = expectedMove
        self.strikeStep = strikeStep
        self.rows = rows

        if let atmIndex, rows.indices.contains(atmIndex) {
            self.atmIndex = atmIndex
        } else if !rows.isEmpty {
            let counted = rows.contains { !$0.standsBeside && !$0.isBeingLookedUp }
                ? rows.indices.filter { !rows[$0].standsBeside && !rows[$0].isBeingLookedUp } : rows.indices.filter { !rows[$0].standsBeside }
            var best = counted.first ?? 0
            for i in counted {
                if abs(rows[i].strike - spot) < abs(rows[best].strike - spot) {
                    best = i
                }
            }
            self.atmIndex = best
        } else {
            self.atmIndex = 0
        }
    }

    /// Standard US equity/ETF strike spacing matching `DATA-KIT` v1.1 `stepOf` (`<25 -> 0.5`, `<250 -> 2.5`, `<800 -> 5.0`, `>=800 -> 10.0`).
    public static func defaultStrikeStep(forSpot spot: Double) -> Double {
        let s = abs(spot)
        if s >= 800.0 { return 10.0 }
        if s >= 250.0 { return 5.0 }
        if s >= 25.0 { return 2.5 }
        return 0.5
    }

    /// Computes 52-week IV Rank (`0...100`, `50` when history is empty or flat) (`DATA-KIT.md`, `options.md`).
    public static func computeIVRank(currentIV: Double, historicalIVs: [Double]) -> Int {
        let valid = historicalIVs.filter { $0.isFinite && $0 > 0 }
        guard let lo = valid.min(), let hi = valid.max(), hi > lo, currentIV.isFinite else {
            return 50
        }
        let ratio = ((currentIV - lo) / (hi - lo)) * 100.0
        return min(100, max(0, Int(ratio.rounded())))
    }

    /// Selects the subset of `chosen` chain columns that fit side-by-side within `availableWidth`, dropping from the outside in while always retaining `bid` and `ask` (`options.js` `fitCols`).
    public static func fittingColumns(
        chosen: [OptionChainColumn] = OptionChainColumn.defaultColumns,
        availableWidth: Double,
        strikeColumnWidth: Double = 96.0
    ) -> [OptionChainColumn] {
        let ordered = OptionChainColumn.allCases.filter { col in
            col.isAlwaysVisible || chosen.contains(col)
        }
        var output: [OptionChainColumn] = []
        var usedWidth = strikeColumnWidth + 20.0
        for col in ordered {
            if usedWidth + 2.0 * col.minimumWidth > availableWidth && output.count >= 2 {
                break
            }
            output.append(col)
            usedWidth += 2.0 * col.minimumWidth
        }
        return output
    }

    /// Looks up a single `(strike, right)` option quote on this chain.
    public func quote(strike: Double, right: OptionRight) -> OptionChainQuote? {
        guard let row = rows.first(where: { !$0.standsBeside && abs($0.strike - strike) < 1e-6 }) else {
            return nil
        }
        return right == .call ? row.call : row.put
    }

    /// Builds a coherent Black-Scholes model `OptionChain` for a stock or ETF (`nil` for indices, `DATA-KIT.md`).
    public static func buildModelChain(
        for contract: Contract,
        expiryDate: TradeDate,
        referenceDate: TradeDate,
        spot: Double,
        impliedVolatility: Double,
        historicalIVs: [Double] = [],
        strikeStep: Double? = nil,
        heldQuantitiesByStrikeRight: [String: Int] = [:],
        workingOrderKeys: Set<String> = [],
        adjustedNonStandardStrikes: Set<Double> = [],
        omitOutermostStrikeGreeks: Bool = false,
        currentMinuteET: Int,
        riskFreeRate: Double = BlackScholes.defaultRiskFreeRate
    ) -> OptionChain? {
        guard contract.kind == .stock || contract.kind == .etf else {
            return nil
        }
        guard spot.isFinite, spot > 0, impliedVolatility.isFinite, impliedVolatility > 0 else {
            return nil
        }

        let dte = max(0, expiryDate.calendarDays(from: referenceDate))
        let T = BlackScholes.timeToExpiryYears(dte: dte, currentMinuteET: currentMinuteET)
        let step = strikeStep ?? defaultStrikeStep(forSpot: spot)
        let rawEM = spot * impliedVolatility * T.squareRoot()
        let expectedMove = (rawEM * 100.0).rounded() / 100.0
        let centerStrike = (spot / step).rounded() * step
        let halfStrikeCount = min(10, max(7, Int(ceil(rawEM / step)) + 2))

        var builtRows: [OptionChainRow] = []
        builtRows.reserveCapacity(2 * halfStrikeCount + 1)

        for offset in (-halfStrikeCount)...halfStrikeCount {
            let strike = ((centerStrike + Double(offset) * step) * 100.0).rounded() / 100.0
            guard strike > 0 else { continue }

            let logMoneyness = log(strike / spot)
            let localIV = impliedVolatility * (1.0 + 2.2 * logMoneyness * logMoneyness - 0.12 * logMoneyness)
            let isOutermost = omitOutermostStrikeGreeks && (abs(offset) == halfStrikeCount)
            let isAdjusted = dte >= 5 && adjustedNonStandardStrikes.contains(where: { abs($0 - strike) < 1e-6 })

            func makeSide(_ right: OptionRight) -> OptionChainQuote {
                let eval = BlackScholes.evaluate(
                    spot: spot,
                    strike: strike,
                    timeToExpiryYears: T,
                    volatility: localIV,
                    right: right,
                    riskFreeRate: riskFreeRate
                )
                let mid = (eval.price * 100.0).rounded() / 100.0
                let spread = min(0.30, max(0.01, ((mid * 0.02) * 100.0).rounded() / 100.0))
                let bid = max(0.0, ((mid - spread / 2.0) * 100.0).rounded() / 100.0)
                let ask = max(((mid + spread / 2.0) * 100.0).rounded() / 100.0, ((bid + 0.01) * 100.0).rounded() / 100.0)
                let rawKey = "\(expiryDate.yyyymmdd)-\(right.shortCode)-\(strike)"
                let trimmedStrike = Self.trimmedStrikeKeyToken(strike)
                let cleanHyphenKey = "\(expiryDate.yyyymmdd)-\(right.shortCode)-\(trimmedStrike)"
                let compactKey = "\(expiryDate.yyyymmdd)\(right.shortCode)\(trimmedStrike)"
                let held = heldQuantitiesByStrikeRight[rawKey]
                    ?? heldQuantitiesByStrikeRight[cleanHyphenKey]
                    ?? heldQuantitiesByStrikeRight[compactKey]
                    ?? 0
                let working = workingOrderKeys.contains(rawKey)
                    || workingOrderKeys.contains(cleanHyphenKey)
                    || workingOrderKeys.contains(compactKey)
                let hideGreeks = isOutermost || isAdjusted

                return OptionChainQuote(
                    bid: bid,
                    ask: ask,
                    mid: mid,
                    last: mid,
                    mark: mid,
                    impliedVolatility: hideGreeks ? nil : ((localIV * 10_000.0).rounded() / 10_000.0),
                    delta: hideGreeks ? nil : ((eval.delta * 1_000.0).rounded() / 1_000.0),
                    gamma: hideGreeks ? nil : ((eval.gamma * 10_000.0).rounded() / 10_000.0),
                    theta: hideGreeks ? nil : ((eval.theta * 1_000.0).rounded() / 1_000.0),
                    vega: hideGreeks ? nil : ((eval.vega * 1_000.0).rounded() / 1_000.0),
                    openInterest: max(10, Int((800.0 * exp(-pow(1.6 * Double(offset) / Double(halfStrikeCount), 2.0))).rounded())),
                    volume: max(1, Int((180.0 * exp(-pow(1.6 * Double(offset) / Double(halfStrikeCount), 2.0))).rounded())),
                    heldQuantity: held,
                    hasWorkingOrder: working,
                    isAdjustedNonStandard: isAdjusted
                )
            }

            builtRows.append(
                OptionChainRow(
                    strike: strike,
                    call: makeSide(.call),
                    put: makeSide(.put),
                    spot: spot,
                    expectedMove: expectedMove,
                    isAdjustedNonStandard: isAdjusted
                )
            )
        }

        let rank = computeIVRank(currentIV: impliedVolatility, historicalIVs: historicalIVs)
        return OptionChain(
            symbol: contract.symbol,
            expiryId: expiryDate.yyyymmdd,
            expiryLabel: expiryDate.shortLabel,
            dte: dte,
            spot: spot,
            impliedVolatility: impliedVolatility,
            ivRank: rank,
            expectedMove: expectedMove,
            strikeStep: step,
            rows: builtRows
        )
    }

    private static func trimmedStrikeKeyToken(_ strike: Double) -> String {
        let raw = KeelFormat.decimal(strike, decimals: 4).replacingOccurrences(of: ",", with: "")
        guard raw.contains(".") else { return raw }
        var s = raw
        while s.hasSuffix("0") {
            s.removeLast()
        }
        if s.hasSuffix(".") {
            s.removeLast()
        }
        return s
    }
}

extension OptionChainQuote {
    /// The same figures, saying since when they stand still; `nil` when a line keeps them up to date.
    public func standing(since moment: Date?, because reason: QuoteStanding.Reason = .notYet) -> OptionChainQuote {
        var copy = self
        copy.standstill = moment.map { QuoteStanding(since: $0, reason: reason) }
        return copy
    }

    public func delayed(_ isDelayed: Bool) -> OptionChainQuote {
        var copy = self
        copy.isDelayed = isDelayed
        return copy
    }
}

extension OptionChainRow {
    func standing(since moment: Date) -> OptionChainRow {
        mapLegs { $0.standing(since: $0.standingSince ?? moment, because: $0.standstill?.reason ?? .notYet) }
    }

    func mapLegs(_ change: (OptionChainQuote) -> OptionChainQuote) -> OptionChainRow {
        OptionChainRow(copying: self, call: change(call), put: change(put))
    }

    fileprivate init(copying row: OptionChainRow, call: OptionChainQuote, put: OptionChainQuote) {
        strike = row.strike
        self.call = call
        self.put = put
        isCallInTheMoney = row.isCallInTheMoney
        isPutInTheMoney = row.isPutInTheMoney
        isInsideExpectedMove = row.isInsideExpectedMove
        isAdjustedNonStandard = row.isAdjustedNonStandard
        callContract = row.callContract
        putContract = row.putContract
        place = row.place
        isBeingLookedUp = row.isBeingLookedUp
    }
}

extension OptionChainSnapshot {
    /// The chain as it was asked for at `moment`: no line keeps any of its figures up to date.
    public func standing(since moment: Date) -> OptionChainSnapshot {
        mapRows { $0.standing(since: moment) }
    }

    /// The same chain with every leg changed.
    public func mapLegs(_ change: (OptionChainQuote) -> OptionChainQuote) -> OptionChainSnapshot {
        mapRows { $0.mapLegs(change) }
    }

    /// The same chain with one leg changed.
    public func mapLegs(strike: Double, right: OptionRight, _ change: (OptionChainQuote) -> OptionChainQuote) -> OptionChainSnapshot {
        mapRows { row in
            guard !row.isAdjustedNonStandard, abs(row.strike - strike) < 1e-6 else { return row }
            return OptionChainRow(copying: row, call: right == .call ? change(row.call) : row.call, put: right == .put ? change(row.put) : row.put)
        }
    }

    private func mapRows(_ change: (OptionChainRow) -> OptionChainRow) -> OptionChainSnapshot {
        OptionChainSnapshot(
            chain: OptionChain(
                symbol: chain.symbol, expiryId: chain.expiryId, expiryDate: chain.expiryDate, expiryLabel: chain.expiryLabel, dte: chain.dte,
                spot: chain.spot, impliedVolatility: chain.impliedVolatility, ivRank: chain.ivRank, expectedMove: chain.expectedMove,
                strikeStep: chain.strikeStep, rows: chain.rows.map(change), atmIndex: chain.atmIndex
            ),
            historicalVolatility: historicalVolatility, feedKind: feedKind, asOfTimestamp: asOfTimestamp
        )
    }
}

// MARK: - A Chain That Is There Before Its Figures (`A97`)

extension OptionChainQuote {
    /// Whether anything is known of the price.
    public var hasFigures: Bool { bid != nil || ask != nil || last != nil || mark != nil }

    /// `old` in the place of nothing; what is held and ordered is that of now.
    fileprivate func keepingFigures(of old: OptionChainQuote) -> OptionChainQuote {
        guard !hasFigures, old.hasFigures else { return self }
        return OptionChainQuote(
            bid: old.bid, ask: old.ask, mid: old.mid, last: old.last, mark: old.mark, impliedVolatility: old.impliedVolatility,
            delta: old.delta, gamma: old.gamma, theta: old.theta, vega: old.vega, openInterest: old.openInterest, volume: old.volume,
            heldQuantity: heldQuantity, hasWorkingOrder: hasWorkingOrder, isAdjustedNonStandard: isAdjustedNonStandard
        ).standing(since: old.standingSince).delayed(old.isDelayed)
    }
}

extension OptionChainSnapshot {
    /// The chain as it is listed now, with the figures of `old` where it has none itself. They keep the time they are from.
    public func keepingFigures(of old: OptionChainSnapshot) -> OptionChainSnapshot {
        let before = Dictionary(old.chain.rows.map { ($0.strike, $0) }, uniquingKeysWith: { first, _ in first })
        return OptionChainSnapshot(
            chain: OptionChain(
                symbol: chain.symbol, expiryId: chain.expiryId, expiryDate: chain.expiryDate, expiryLabel: chain.expiryLabel, dte: chain.dte,
                spot: chain.spot, impliedVolatility: chain.impliedVolatility, ivRank: chain.ivRank, expectedMove: chain.expectedMove,
                strikeStep: chain.strikeStep,
                rows: chain.rows.map { row in
                    guard let known = before[row.strike], known.isAdjustedNonStandard == row.isAdjustedNonStandard else { return row }
                    return OptionChainRow(
                        copying: row, call: row.call.keepingFigures(of: known.call), put: row.put.keepingFigures(of: known.put)
                    )
                },
                atmIndex: chain.atmIndex
            ),
            historicalVolatility: historicalVolatility ?? old.historicalVolatility, feedKind: feedKind, asOfTimestamp: asOfTimestamp
        )
    }
}
