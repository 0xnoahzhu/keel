import Foundation
import KeelDomain
import Synchronization

/// Deterministic option expirations, option chains, Black-Scholes model quotes, Level 2 SMART order book ladders, and Time & Sales prints (`keel-data.js`).
public enum ChainAndBookGenerator: Sendable {
    /// Canonical DTE offsets from `Fri, Dec 4 2026` (`KD.EXPIRIES`).
    public static let canonicalExpirationDTEs: [Int] = [0, 7, 14, 20, 27, 42, 77, 105]

    private static let venues: [String] = ["NSDQ", "ARCA", "BATS", "EDGX", "IEX", "MEMX", "NYSE"]

    // Held `TSLA Dec 18 340 P` canonical parameters (`KD.POSITIONS`, `KD-FIX.md` §3).
    internal static let heldOptionUnderlying = "TSLA"
    internal static let heldOptionExpiryId = "20261218"
    internal static let heldOptionStrike: Double = 340.0
    internal static let heldOptionRight: OptionRight = .put
    internal static let heldOptionQuantity: Int = -2
    internal static let heldOptionAveragePrice: Double = 9.80
    internal static let heldOptionCanonicalMark: Double = 8.95
    internal static let heldOptionPreviousClose: Double = 8.85
    internal static let heldOptionDTE: Int = 14
    internal static let heldOptionDelta: Double = -0.38
    internal static let heldOptionGamma: Double = 0.012
    internal static let heldOptionTheta: Double = -0.29
    internal static let heldOptionVega: Double = 0.31

    /// Implied volatility solved so Black-Scholes (`r = 4%`) matches `TSLA Dec 18 340 P` mark `8.95` at canonical `TSLA 346.77` (`keel-data.js` `OPT_IV`).
    public static let heldOptionSolvedIV: Double = {
        let spot = 346.77
        let T = BlackScholes.timeToExpiryYears(dte: heldOptionDTE, currentMinuteET: BarGenerator.canonicalNowMinuteET)
        var lo = 0.05
        var hi = 2.0
        for _ in 0..<60 {
            let mid = (lo + hi) / 2.0
            let px = BlackScholes.evaluate(
                spot: spot,
                strike: heldOptionStrike,
                timeToExpiryYears: T,
                volatility: mid,
                right: .put
            ).price
            if px > heldOptionCanonicalMark {
                hi = mid
            } else {
                lo = mid
            }
        }
        return (lo + hi) / 2.0
    }()

    /// Historical model mark of the held `TSLA Dec 18 340 P` option (`8.95` at canonical now, `8.85` at Thu 4:00 PM close, `KD.optMarkAt`).
    public static func heldOptionMark(
        dayOffset: Int = 0,
        minuteET: Int = BarGenerator.canonicalNowMinuteET
    ) -> Double {
        let (d, m) = BarGenerator.normalizeMoment(dayOffset: dayOffset, minuteET: minuteET)
        if d > 0 || (d == 0 && m >= BarGenerator.canonicalNowMinuteET) {
            return heldOptionCanonicalMark
        }
        return KDMath.r2(heldOptionModel(dayOffset: d, minuteET: m).result.price)
    }

    /// Greeks of the held option at the same moment as `heldOptionMark(dayOffset:minuteET:)`.
    internal static func heldOptionGreeks(dayOffset: Int, minuteET: Int) -> OptionGreeks {
        let (d, m) = BarGenerator.normalizeMoment(dayOffset: dayOffset, minuteET: minuteET)
        let mark = heldOptionMark(dayOffset: d, minuteET: m)
        let iv = KDMath.rd(heldOptionSolvedIV, 4)
        if d > 0 || (d == 0 && m >= BarGenerator.canonicalNowMinuteET) {
            return OptionGreeks(
                impliedVolatility: iv,
                delta: heldOptionDelta,
                gamma: heldOptionGamma,
                theta: heldOptionTheta,
                vega: heldOptionVega,
                optionPrice: mark,
                underlyingPrice: BarGenerator.lastPrice(symbol: heldOptionUnderlying, tick: 0)
            )
        }
        let (spot, result) = heldOptionModel(dayOffset: d, minuteET: m)
        return OptionGreeks(
            impliedVolatility: iv,
            delta: KDMath.rd(result.delta, 3),
            gamma: KDMath.rd(result.gamma, 4),
            theta: KDMath.rd(result.theta, 3),
            vega: KDMath.rd(result.vega, 3),
            optionPrice: mark,
            underlyingPrice: spot
        )
    }

    private static func heldOptionModel(dayOffset d: Int, minuteET m: Int) -> (spot: Double, result: BlackScholesResult) {
        let spot = BarGenerator.price(symbol: heldOptionUnderlying, dayOffset: d, minuteET: m) ?? 346.77
        let tYears = BlackScholes.timeToExpiryYears(dte: heldOptionDTE, currentMinuteET: BarGenerator.canonicalNowMinuteET)
            + Double(-d * 1_440 + BarGenerator.canonicalNowMinuteET - m) / 525_600.0
        let result = BlackScholes.evaluate(
            spot: spot,
            strike: heldOptionStrike,
            timeToExpiryYears: max(0.0, tYears),
            volatility: heldOptionSolvedIV,
            right: .put
        )
        return (spot, result)
    }

    /// Live delta-gamma mark of the held `TSLA Dec 18 340 P` at underlying `spot` (`KD.optMarkLive`).
    public static func heldOptionLiveMark(spot: Double) -> Double {
        let u = spot - 346.77
        return max(
            0.05,
            KDMath.r2(heldOptionCanonicalMark + heldOptionDelta * u + 0.5 * heldOptionGamma * u * u)
        )
    }

    // MARK: - Option Expirations, Chains, Single-Contract Quotes, and Model Calculator

    /// Eight canonical option expirations (`0..105` DTE) with expected moves and `spansEarnings` flags (`KD.expiries`; empty for indices).
    public static func expirations(underlying rawSymbol: String, tick rawTick: Int = 0) -> [OptionExpirationSpec] {
        guard let normalized = try? Contract.normalizeUSSymbol(rawSymbol),
              let spec = CanonicalMarket.rawInstrumentSpec(for: normalized),
              spec.kind != .index,
              let spot = BarGenerator.lastPrice(symbol: normalized, tick: max(0, rawTick)) else {
            return []
        }
        let iv = spec.iv
        let earnings = spec.earnings
        let step = OptionChain.defaultStrikeStep(forSpot: spec.last)

        return canonicalExpirationDTEs.map { dte in
            let tradeDate = TradeDate(mockDayOffset: dte)
            let kind: OptionExpiryKind = (tradeDate.weekday == .friday && tradeDate.day > 14 && tradeDate.day < 22)
                ? .monthly
                : .weekly
            let T = BlackScholes.timeToExpiryYears(dte: dte, currentMinuteET: BarGenerator.canonicalNowMinuteET)
            let rawEM = spot * iv * T.squareRoot()
            let em = KDMath.r2(rawEM)
            let emPct = KDMath.rd((rawEM / spot) * 100.0, 2)
            let spansEarnings: Bool
            if let earnings {
                spansEarnings = dte > earnings.daysToEarnings
                    || (dte == earnings.daysToEarnings && earnings.timing == .beforeOpen)
            } else {
                spansEarnings = false
            }
            let c0 = KDMath.jsRound(spot / step) * step
            let nk = KDMath.clampInt(Int(ceil(rawEM / step)) + 2, 7, 10)
            let strikes = (-nk...nk).compactMap { i -> Double? in
                let K = KDMath.rd(c0 + Double(i) * step, 2)
                return K > 0 ? K : nil
            }
            let closeMinute = BarGenerator.closeMinuteET(dayOffset: tradeDate.mockDayOffset)
            return OptionExpirationSpec(
                id: tradeDate.yyyymmdd,
                tradeDate: tradeDate,
                dte: dte,
                kind: kind,
                expectedMove: em,
                expectedMovePercent: emPct,
                spansEarnings: spansEarnings,
                strikes: strikes,
                multiplier: 100,
                tradingClass: normalized,
                lastTradeMinuteET: closeMinute,
                volatility: iv
            )
        }
    }

    internal static func optionImpliedVolatility(
        underlying: String,
        expiryId: String,
        strike: Double,
        right: OptionRight,
        spot: Double? = nil
    ) -> Double {
        if underlying == heldOptionUnderlying
            && expiryId == heldOptionExpiryId
            && abs(strike - heldOptionStrike) < 1e-9 {
            return heldOptionSolvedIV
        }
        let resolvedSpot = spot ?? BarGenerator.lastPrice(symbol: underlying, tick: 0) ?? 100.0
        let baseVol = CanonicalMarket.rawInstrumentSpec(for: underlying)?.iv ?? 0.30
        let L = log(max(1e-6, strike) / max(1e-6, resolvedSpot))
        return baseVol * (1.0 + 2.2 * L * L - 0.12 * L)
    }

    private static let ivRankCache = Mutex<[String: Int]>([:])

    /// 52-week (`252`-day) IV Rank (`0...100`) matching `keel-data.js` `ivRank(sym)`.
    public static func ivRank(underlying rawSymbol: String) -> Int {
        let normalizedOpt: String? = Contract.isAlreadyNormalizedUSSymbol(rawSymbol)
            ? rawSymbol
            : (try? Contract.normalizeUSSymbol(rawSymbol))
        guard let normalized = normalizedOpt else { return 50 }
        if let cached = ivRankCache.withLock({ $0[normalized] }) {
            return cached
        }
        let history = BarGenerator.volatilityHistory(symbol: normalized, days: 252).map(\.impliedVolatility)
        let computed: Int
        if let lo = history.min(), let hi = history.max(), hi > lo, let current = history.last {
            computed = Int(KDMath.jsRound(((current - lo) / (hi - lo)) * 100.0))
        } else {
            computed = 50
        }
        ivRankCache.withLock { $0[normalized] = computed }
        return computed
    }

    /// `YYYYMMDD` of an expiration, which IB also writes with the time of the last trade (`"20261218 16:00:00 US/Eastern"`).
    private static func normalizedExpiryId(_ raw: String) -> String {
        if OptionSpec.isAlreadyNormalizedExpiry(raw) {
            return raw
        }
        return (try? OptionSpec.normalizeExpiry(raw)) ?? raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func makeOptionSideQuote(
        normalized: String,
        expiryId: String,
        dte: Int,
        kind: OptionExpiryKind,
        averageVolume: Int,
        spot S: Double,
        timeToExpiryYears T: Double,
        step: Double,
        nk: Int,
        seed: Int32,
        base: Double,
        strike K: Double,
        offsetIndex i: Int,
        isCall: Bool
    ) -> OptionChainQuote {
        let isHeldStrike = (normalized == heldOptionUnderlying
            && expiryId == heldOptionExpiryId
            && abs(K - heldOptionStrike) < 1e-9)
        let isHeldContract = isHeldStrike && !isCall
        let iv = isHeldStrike
            ? heldOptionSolvedIV
            : optionImpliedVolatility(underlying: normalized, expiryId: expiryId, strike: K, right: isCall ? .call : .put, spot: S)
        let g = BlackScholes.evaluate(
            spot: S,
            strike: K,
            timeToExpiryYears: T,
            volatility: iv,
            right: isCall ? .call : .put
        )
        let midRaw = isHeldContract ? heldOptionLiveMark(spot: S) : g.price
        let sp = KDMath.clamp(KDMath.r2(midRaw * 0.02), 0.01, 0.3)
        let j = i * 2 + (isCall ? 1 : 0)
        let bid = max(0.0, KDMath.r2(midRaw - sp / 2.0))
        let ask = max(KDMath.r2(midRaw + sp / 2.0), KDMath.r2(bid + 0.01))
        let mid = KDMath.r2(midRaw)
        let last = KDMath.clamp(
            KDMath.r2(midRaw + sp * (KDMath.hs(seed &+ 3, j) - 0.5) * 0.8),
            bid,
            ask
        )

        let ratio = (1.7 * Double(i)) / Double(nk)
        let doubleStepMultiple = abs(K / (step * 2.0) - KDMath.jsRound(K / (step * 2.0))) < 1e-9
        let w = exp(-(ratio * ratio)) * (doubleStepMultiple ? 1.5 : 1.0)
        let otmBias = (isCall == (K >= S)) ? 1.3 : 0.6
        let oi = Int(KDMath.jsRound(base * w * (0.5 + KDMath.hs(seed &+ (isCall ? 1 : 2), i)) * otmBias))
        let volFactor = (dte != 0) ? 0.22 : 1.1
        let volume = Int(KDMath.jsRound(Double(oi) * volFactor * (0.3 + KDMath.hs(seed &+ 4, j))))

        let delta = isHeldContract ? heldOptionDelta : KDMath.rd(g.delta, 3)
        let gamma = isHeldContract ? heldOptionGamma : KDMath.rd(g.gamma, 4)
        let theta = isHeldContract ? heldOptionTheta : KDMath.rd(g.theta, 3)
        let vega = isHeldContract ? heldOptionVega : KDMath.rd(g.vega, 3)
        _ = kind
        _ = averageVolume

        return OptionChainQuote(
            bid: bid,
            ask: ask,
            mid: mid,
            last: last,
            mark: mid,
            impliedVolatility: KDMath.rd(iv, 4),
            delta: delta,
            gamma: gamma,
            theta: theta,
            vega: vega,
            openInterest: oi,
            volume: volume,
            heldQuantity: isHeldContract ? heldOptionQuantity : 0
        )
    }

    /// Deterministic option chain for `(underlying, expiryId, tick)` matching `KD.chain` (`nil` for indices or unknown symbols).
    public static func optionChain(
        underlying rawSymbol: String,
        expiryId rawExpiryId: String,
        tick rawTick: Int = 0
    ) -> OptionChainSnapshot? {
        guard let normalized = try? Contract.normalizeUSSymbol(rawSymbol),
              let spec = CanonicalMarket.rawInstrumentSpec(for: normalized),
              spec.kind != .index else {
            return nil
        }
        let k = max(0, rawTick)
        let allExps = expirations(underlying: normalized, tick: k)
        guard !allExps.isEmpty else { return nil }
        let cleanedExpiry = normalizedExpiryId(rawExpiryId)
        let expiration = allExps.first(where: { $0.id == cleanedExpiry }) ?? allExps[min(2, allExps.count - 1)]

        let S = BarGenerator.lastPrice(symbol: normalized, tick: k) ?? spec.last
        let T = BlackScholes.timeToExpiryYears(dte: expiration.dte, currentMinuteET: BarGenerator.canonicalNowMinuteET)
        let step = OptionChain.defaultStrikeStep(forSpot: spec.last)
        let rawEM = S * spec.iv * T.squareRoot()
        let em = KDMath.r2(rawEM)
        let c0 = KDMath.jsRound(S / step) * step
        let nk = KDMath.clampInt(Int(ceil(rawEM / step)) + 2, 7, 10)
        let seed = KDMath.seedOf(normalized) &+ Int32(expiration.dte * 13)
        let base = (Double(spec.averageVolume) / 2_500.0)
            * (expiration.kind == .monthly ? 1.6 : 1.0)
            * (expiration.dte > 60 ? 0.5 : 1.0)

        var rows: [OptionChainRow] = []
        rows.reserveCapacity(2 * nk + 1)
        for i in -nk...nk {
            let K = KDMath.rd(c0 + Double(i) * step, 2)
            guard K > 0 else { continue }
            rows.append(
                OptionChainRow(
                    strike: K,
                    call: makeOptionSideQuote(
                        normalized: normalized,
                        expiryId: expiration.id,
                        dte: expiration.dte,
                        kind: expiration.kind,
                        averageVolume: spec.averageVolume,
                        spot: S,
                        timeToExpiryYears: T,
                        step: step,
                        nk: nk,
                        seed: seed,
                        base: base,
                        strike: K,
                        offsetIndex: i,
                        isCall: true
                    ),
                    put: makeOptionSideQuote(
                        normalized: normalized,
                        expiryId: expiration.id,
                        dte: expiration.dte,
                        kind: expiration.kind,
                        averageVolume: spec.averageVolume,
                        spot: S,
                        timeToExpiryYears: T,
                        step: step,
                        nk: nk,
                        seed: seed,
                        base: base,
                        strike: K,
                        offsetIndex: i,
                        isCall: false
                    ),
                    spot: S,
                    expectedMove: em
                )
            )
        }

        let chain = OptionChain(
            symbol: normalized,
            expiryId: expiration.id,
            expiryLabel: expiration.label,
            dte: expiration.dte,
            spot: S,
            impliedVolatility: spec.iv,
            ivRank: ivRank(underlying: normalized),
            expectedMove: em,
            strikeStep: step,
            rows: rows
        )
        let hv = BarGenerator.volatilityHistory(symbol: normalized, days: 1).last?.historicalVolatility
        return OptionChainSnapshot(
            chain: chain,
            historicalVolatility: hv,
            feedKind: spec.feedKind,
            asOfTimestamp: BarGenerator.easternTimestamp(
                dayOffset: 0,
                minuteET: BarGenerator.canonicalNowMinuteET,
                second: Int(KDMath.jsRound(Double(k) * 1.5))
            )
        )
    }

    /// Single option contract quote from the chain (`KD.optionQuote`), honoring the option contract's active vs closed sessions when `at` is supplied (`GATEWAY-FACTS.md` §Hours & §Quotes).
    public static func optionQuote(
        underlying rawSymbol: String,
        expiryId: String,
        strike: Double,
        right: OptionRight,
        tick: Int = 0,
        at timestamp: Date? = nil,
        schedule explicitSchedule: SessionSchedule? = nil
    ) -> Quote? {
        let cleanedExpiry = normalizedExpiryId(expiryId)
        let normalizedOpt: String? = Contract.isAlreadyNormalizedUSSymbol(rawSymbol)
            ? rawSymbol
            : (try? Contract.normalizeUSSymbol(rawSymbol))
        guard let normalized = normalizedOpt,
              let spec = CanonicalMarket.rawInstrumentSpec(for: normalized),
              spec.kind != .index,
              let matchedDte = canonicalExpirationDTEs.first(where: { TradeDate(mockDayOffset: $0).yyyymmdd == cleanedExpiry }) else {
            return nil
        }
        let k = max(0, tick)
        let spotNow = BarGenerator.lastPrice(symbol: normalized, tick: k) ?? spec.last
        let expiryDateForKind = TradeDate(mockDayOffset: matchedDte)
        let expiryKind: OptionExpiryKind = (expiryDateForKind.weekday == .friday && expiryDateForKind.day > 14 && expiryDateForKind.day < 22)
            ? .monthly
            : .weekly
        let T = BlackScholes.timeToExpiryYears(dte: matchedDte, currentMinuteET: BarGenerator.canonicalNowMinuteET)
        let step = OptionChain.defaultStrikeStep(forSpot: spec.last)
        let rawEM = spotNow * spec.iv * T.squareRoot()
        let c0 = KDMath.jsRound(spotNow / step) * step
        let nk = KDMath.clampInt(Int(ceil(rawEM / step)) + 2, 7, 10)
        var matchedOffset: Int?
        var matchedStrike: Double = strike
        for i in -nk...nk {
            let K = KDMath.rd(c0 + Double(i) * step, 2)
            if K > 0 && abs(K - strike) < 1e-9 {
                matchedOffset = i
                matchedStrike = K
                break
            }
        }
        guard let offsetIndex = matchedOffset else {
            return nil
        }
        let seed = KDMath.seedOf(normalized) &+ Int32(matchedDte * 13)
        let base = (Double(spec.averageVolume) / 2_500.0)
            * (expiryKind == .monthly ? 1.6 : 1.0)
            * (matchedDte > 60 ? 0.5 : 1.0)
        let side = makeOptionSideQuote(
            normalized: normalized,
            expiryId: cleanedExpiry,
            dte: matchedDte,
            kind: expiryKind,
            averageVolume: spec.averageVolume,
            spot: spotNow,
            timeToExpiryYears: T,
            step: step,
            nk: nk,
            seed: seed,
            base: base,
            strike: matchedStrike,
            offsetIndex: offsetIndex,
            isCall: right == .call
        )
        let asOfTimestamp = BarGenerator.easternTimestamp(
            dayOffset: 0,
            minuteET: BarGenerator.canonicalNowMinuteET,
            second: Int(KDMath.jsRound(Double(k) * 1.5))
        )

        let isHeldContract = (normalized == heldOptionUnderlying
            && cleanedExpiry == heldOptionExpiryId
            && abs(strike - heldOptionStrike) < 1e-9
            && right == .put)
        let prevClose: Double? = isHeldContract ? heldOptionPreviousClose : nil

        guard let timestamp else {
            let greeks = OptionGreeks(
                impliedVolatility: side.impliedVolatility,
                delta: side.delta,
                gamma: side.gamma,
                theta: side.theta,
                vega: side.vega,
                optionPrice: side.mid,
                underlyingPrice: spotNow
            )
            return Quote(
                symbol: normalized,
                last: side.last,
                bid: side.bid,
                ask: side.ask,
                bidSize: 10,
                askSize: 10,
                previousClose: prevClose,
                markPrice: side.mark ?? side.mid,
                volume: side.volume,
                openInterest: side.openInterest,
                optionImpliedVolatility: side.impliedVolatility,
                greeks: greeks.with(presentValueOfDividends: 0),
                feedKind: spec.feedKind,
                lastTradeTimestamp: asOfTimestamp
            ).with(QuoteExtras(venues: QuoteVenues(bid: ["CBOE"], ask: ["CBOE"])))
        }

        let optSchedule: SessionSchedule
        if let explicitSchedule {
            optSchedule = explicitSchedule
        } else if let built = try? CanonicalMarket.optionContract(
            underlying: normalized,
            expiry: cleanedExpiry,
            strike: strike,
            right: right
        ) {
            optSchedule = BarGenerator.sessionSchedule(for: built)
        } else {
            optSchedule = .usOptions
        }

        let wall = EasternWallTime(date: timestamp)
        let d = wall.calendarDate.mockDayOffset
        let m = wall.minuteOfDay
        let activeSession = optSchedule.session(wallTime: wall)

        if activeSession != .closed && d == 0 && m == BarGenerator.canonicalNowMinuteET {
            let greeks = OptionGreeks(
                impliedVolatility: side.impliedVolatility,
                delta: side.delta,
                gamma: side.gamma,
                theta: side.theta,
                vega: side.vega,
                optionPrice: side.mid,
                underlyingPrice: spotNow
            )
            return Quote(
                symbol: normalized,
                last: side.last,
                bid: side.bid,
                ask: side.ask,
                bidSize: 10,
                askSize: 10,
                previousClose: prevClose,
                markPrice: side.mark ?? side.mid,
                volume: side.volume,
                openInterest: side.openInterest,
                optionImpliedVolatility: side.impliedVolatility,
                greeks: greeks.with(presentValueOfDividends: 0),
                feedKind: spec.feedKind,
                lastTradeTimestamp: timestamp
            ).with(QuoteExtras(venues: QuoteVenues(bid: ["CBOE"], ask: ["CBOE"])))
        }

        let sideTemplate = side
        let expiryDate = TradeDate(yyyymmdd: cleanedExpiry) ?? .canonicalMockToday
        let baseDte = max(0, expiryDate.calendarDays(from: .canonicalMockToday))
        let canonicalTickZeroSpot = BarGenerator.lastPrice(symbol: normalized, tick: 0) ?? spotNow

        func evaluateAt(
            dayOffset evalDay: Int,
            minuteET evalMin: Int,
            applyTickDrift: Bool
        ) -> (mid: Double, hasBid: Bool, greeks: OptionGreeks) {
            let baseSpot = BarGenerator.price(symbol: normalized, dayOffset: evalDay, minuteET: Double(evalMin)) ?? spotNow
            let spot: Double
            if applyTickDrift, tick > 0, canonicalTickZeroSpot > 0 {
                spot = KDMath.r2(baseSpot * (spotNow / canonicalTickZeroSpot))
            } else {
                spot = baseSpot
            }
            let tYears = max(
                1e-6,
                BlackScholes.timeToExpiryYears(dte: baseDte, currentMinuteET: BarGenerator.canonicalNowMinuteET)
                    + Double(-evalDay * 1_440 + BarGenerator.canonicalNowMinuteET - evalMin) / 525_600.0
            )
            let iv = isHeldContract
                ? heldOptionSolvedIV
                : optionImpliedVolatility(underlying: normalized, expiryId: cleanedExpiry, strike: strike, right: right, spot: spot)
            let bs = BlackScholes.evaluate(
                spot: spot,
                strike: strike,
                timeToExpiryYears: tYears,
                volatility: iv,
                right: right
            )
            let value = isHeldContract ? heldOptionLiveMark(spot: spot) : bs.price
            let mid = max(0.01, KDMath.r2(value))
            let greeks = OptionGreeks(
                impliedVolatility: KDMath.rd(iv, 4),
                delta: isHeldContract ? heldOptionDelta : KDMath.rd(bs.delta, 3),
                gamma: isHeldContract ? heldOptionGamma : KDMath.rd(bs.gamma, 4),
                theta: isHeldContract ? heldOptionTheta : KDMath.rd(bs.theta, 3),
                vega: isHeldContract ? heldOptionVega : KDMath.rd(bs.vega, 3),
                optionPrice: mid,
                underlyingPrice: spot
            )
            return (mid, value >= 0.01, greeks)
        }

        if activeSession != .closed {
            let priced = evaluateAt(dayOffset: d, minuteET: m, applyTickDrift: true)
            let sp = KDMath.clamp(KDMath.r2(priced.mid * 0.02), 0.01, 0.30)
            // Nobody bids for an option that is worth less than a cent; the chain shows it the same way.
            let bid = priced.hasBid ? max(0.01, KDMath.r2(priced.mid - sp / 2.0)) : 0.0
            let ask = priced.hasBid ? max(KDMath.r2(bid + 0.01), KDMath.r2(priced.mid + sp / 2.0)) : 0.01
            return Quote(
                symbol: normalized,
                last: priced.mid,
                bid: bid,
                ask: ask,
                bidSize: 10,
                askSize: 10,
                previousClose: prevClose,
                markPrice: priced.mid,
                volume: sideTemplate.volume,
                openInterest: sideTemplate.openInterest,
                optionImpliedVolatility: priced.greeks.impliedVolatility,
                greeks: priced.greeks,
                feedKind: spec.feedKind,
                lastTradeTimestamp: timestamp
            )
        }

        // Option market is closed (`session == .closed`): no active bid/ask (`bid: nil, ask: nil, sizes: 0`), frozen at last active close.
        let closeMoment: (day: Int, minute: Int)
        if optSchedule.isTradingDay(wall.calendarDate) {
            let regOpen = optSchedule.regularOpenMinute(on: wall.calendarDate) ?? 570
            let extClose = optSchedule.afterHoursCloseMinute(on: wall.calendarDate)
                ?? optSchedule.regularCloseMinute(on: wall.calendarDate)
                ?? 960
            if m >= extClose {
                closeMoment = (d, extClose)
            } else if let preOpen = optSchedule.preMarketOpenMinute(on: wall.calendarDate),
                      let preClose = optSchedule.preMarketCloseMinute(on: wall.calendarDate),
                      preClose > preOpen,
                      m >= preClose && m < regOpen {
                closeMoment = (d, preClose)
            } else {
                let prevTD = optSchedule.previousTradingDay(before: wall.calendarDate)
                closeMoment = (prevTD.mockDayOffset, optSchedule.afterHoursCloseMinute(on: prevTD) ?? 960)
            }
        } else {
            let prevTD = optSchedule.previousTradingDay(before: wall.calendarDate)
            closeMoment = (prevTD.mockDayOffset, optSchedule.afterHoursCloseMinute(on: prevTD) ?? 960)
        }

        let closedEval = evaluateAt(dayOffset: closeMoment.day, minuteET: closeMoment.minute, applyTickDrift: false)
        return Quote(
            symbol: normalized,
            last: closedEval.mid,
            bid: nil,
            ask: nil,
            bidSize: 0,
            askSize: 0,
            previousClose: prevClose,
            markPrice: closedEval.mid,
            volume: sideTemplate.volume,
            openInterest: sideTemplate.openInterest,
            optionImpliedVolatility: closedEval.greeks.impliedVolatility,
            greeks: closedEval.greeks,
            feedKind: spec.feedKind,
            lastTradeTimestamp: BarGenerator.easternTimestamp(dayOffset: closeMoment.day, minuteET: closeMoment.minute)
        )
    }

    /// Evaluates IB's theoretical option model (`calculateOptionPrice` / `calculateImpliedVolatility`, `r = 4%`).
    public static func calculateOptionModel(
        contract: Contract,
        optionPrice: Double?,
        impliedVol: Double?,
        spot: Double
    ) throws(BrokerError) -> OptionModelQuote {
        guard contract.kind == .option, let option = contract.option else {
            throw .invalidOrderRequest("calculateOptionModel requires an option contract.")
        }
        guard let expiryDate = TradeDate(yyyymmdd: option.expiry) else {
            throw .invalidOrderRequest("Invalid option expiry '\(option.expiry)'.")
        }
        guard [optionPrice, impliedVol].allSatisfy({ $0.map { $0.isFinite && $0 > 0 } ?? true }), spot.isFinite, spot >= 0 else {
            throw .invalidOrderRequest("calculateOptionModel requires finite, positive figures.")
        }
        let dte = max(0, expiryDate.calendarDays(from: .canonicalMockToday))
        let T = BlackScholes.timeToExpiryYears(dte: dte, currentMinuteET: BarGenerator.canonicalNowMinuteET)
        // Without a price of the underlying the last known one counts.
        guard let resolvedSpot = spot > 0 ? spot : BarGenerator.lastPrice(symbol: contract.symbol, tick: 0) else {
            throw .unknownSymbol(contract.symbol)
        }

        let resolvedIV: Double
        if let impliedVol {
            resolvedIV = impliedVol
        } else if let optionPrice {
            guard let solved = BlackScholes.impliedVolatility(
                targetPrice: optionPrice,
                spot: resolvedSpot,
                strike: option.strike,
                timeToExpiryYears: T,
                right: option.right
            ) else {
                throw .invalidOrderRequest(
                    "No volatility gives this option a price of \(KeelFormat.decimal(optionPrice, decimals: 2)) at \(KeelFormat.decimal(resolvedSpot, decimals: 2))."
                )
            }
            resolvedIV = solved
        } else {
            resolvedIV = optionImpliedVolatility(
                underlying: contract.symbol,
                expiryId: option.expiry,
                strike: option.strike,
                right: option.right,
                spot: resolvedSpot
            )
        }

        let bs = BlackScholes.evaluate(
            spot: resolvedSpot,
            strike: option.strike,
            timeToExpiryYears: T,
            volatility: resolvedIV,
            right: option.right
        )
        // A price that came with a volatility does not count: the volatility decides.
        let resolvedPrice = (impliedVol == nil ? optionPrice : nil) ?? KDMath.r2(bs.price)
        let greeks = OptionGreeks(
            impliedVolatility: KDMath.rd(resolvedIV, 4),
            delta: KDMath.rd(bs.delta, 4),
            gamma: KDMath.rd(bs.gamma, 4),
            theta: KDMath.rd(bs.theta, 4),
            vega: KDMath.rd(bs.vega, 4),
            optionPrice: resolvedPrice,
            underlyingPrice: resolvedSpot
        )
        return OptionModelQuote(
            contract: contract,
            spot: resolvedSpot,
            optionPrice: resolvedPrice,
            impliedVolatility: KDMath.rd(resolvedIV, 4),
            greeks: greeks
        )
    }

    // MARK: - Level 2 SMART Order Book & Time-and-Sales Tape (`KD.depth`, `KD.prints`)

    internal static func buildLadder(
        symbol: String,
        spec: CanonicalMarket.RawInstrumentSpec,
        tick k: Int,
        isAsk: Bool,
        levels: Int
    ) -> [DepthLevel] {
        guard levels > 0 else { return [] }
        let seedBase = KDMath.seedOf(symbol)
        let seed = seedBase &+ (isAsk ? 41 : 43)
        let stepSign: Double = isAsk ? 1.0 : -1.0
        let sp = spec.kind == .stock ? Int(KDMath.clamp(KDMath.jsRound(
            (BarGenerator.lastPrice(symbol: symbol, tick: k) ?? spec.last) * 0.004
        ), 1.0, 3.0)) : 1
        let last = BarGenerator.lastPrice(symbol: symbol, tick: k) ?? spec.last
        let up = KDMath.hs(seedBase &+ 31, k) < 0.5
        var p = isAsk
            ? KDMath.rd(up ? last : last + Double(sp) * spec.minTick, spec.decimals)
            : KDMath.rd(up ? last - Double(sp) * spec.minTick : last, spec.decimals)

        let lots = KDMath.clamp(KDMath.jsRound(Double(spec.averageVolume) / 4_000_000.0), 2.0, 45.0)
        let v0 = Int(floor(KDMath.hs(seed, k) * 7.0))
        var out: [DepthLevel] = []
        out.reserveCapacity(levels)

        for i in 0..<levels {
            if i > 0 {
                let h = KDMath.hs(seed &+ Int32(i), k * 3 + 1)
                if h > 0.38 || i.isMultiple(of: 3) {
                    let ticks = (h > 0.9) ? 2.0 : 1.0
                    p = KDMath.rd(p + stepSign * spec.minTick * ticks, spec.decimals)
                }
            }
            let size = 100 * (1 + Int(floor(KDMath.hs(seed &+ Int32(i * 7), k) * lots * (1.0 + Double(i) * 0.25))))
            let mm = venues[(v0 + i) % venues.count]
            out.append(DepthLevel(price: p, size: size, marketMaker: mm))
        }
        return out
    }

    internal static func topOfBookSize(symbol: String, tick k: Int, isAsk: Bool) -> Int {
        guard let spec = CanonicalMarket.rawInstrumentSpec(for: symbol), spec.kind != .index else {
            return 0
        }
        let top3 = buildLadder(symbol: symbol, spec: spec, tick: max(0, k), isAsk: isAsk, levels: 3)
        guard let bestPrice = top3.first?.price else { return 0 }
        return top3.reduce(0) { acc, row in
            row.price == bestPrice ? (acc + row.size) : acc
        }
    }

    /// Where the venues of an option's book begin; `abs` has no answer for the lowest seed.
    internal static func firstVenueIndex(seed: Int32, count: Int) -> Int {
        Int(seed.magnitude) % count
    }

    /// Contract-aware SMART order book snapshot (`T21` §1: distinguishes stock/ETF/index books from listed option books by `Contract`, returning empty bids/asks when the option session is closed).
    public static func orderBook(
        contract: Contract,
        tick rawTick: Int = 0,
        levels: Int = 10,
        at timestamp: Date? = nil
    ) -> OrderBookSnapshot {
        guard contract.kind == .option, let opt = contract.option else {
            let book = orderBook(symbol: contract.symbol, tick: rawTick, levels: levels)
            guard contract.kind != .index, let wall = timestamp.map(EasternWallTime.init(date:)) else { return book }
            let session = BarGenerator.session(of: contract, dayOffset: wall.calendarDate.mockDayOffset, minuteET: wall.minuteOfDay)
            guard session == .weekend, let quote = SimulatedWeekend.quote(of: contract, tick: max(0, rawTick), price: nil) else { return book }
            return SimulatedWeekend.book(book, around: quote)
        }

        let k = max(0, rawTick)
        let clampedLevels = max(0, levels)
        guard clampedLevels > 0,
              timestamp.map({ BarGenerator.sessionSchedule(for: contract).session(at: $0) }) != .closed,
              let spot = BarGenerator.lastPrice(symbol: contract.symbol, tick: k) else {
            return OrderBookSnapshot(
                symbol: contract.symbol,
                bids: [],
                asks: [],
                isFullDepthSubscribed: true,
                note: nil
            )
        }

        let optionVenues = ["CBOE", "ARCA", "PHLX", "ISE", "BOX", "MIAX", "NSDQ"]
        let q = optionQuote(
            underlying: contract.symbol,
            expiryId: opt.expiry,
            strike: opt.strike,
            right: opt.right,
            tick: k,
            at: timestamp
        )
        let fallbackPrice = (try? calculateOptionModel(
            contract: contract,
            optionPrice: nil,
            impliedVol: nil,
            spot: spot
        ))?.optionPrice ?? 1.00
        let mid = q?.markPrice ?? q?.last ?? fallbackPrice
        let step = contract.defaultPriceIncrement(forPrice: mid)
        // A bid of 0.00 is no bid: the book has only its asks.
        let topBid = q?.bid ?? max(0.0, KDMath.r2(mid - step))
        let topAsk = max(KDMath.r2(topBid + step), q?.ask ?? KDMath.r2(mid + step))
        let seed = KDMath.seedOf(contract.id)
        let firstVenue = firstVenueIndex(seed: seed, count: optionVenues.count)

        var bids: [DepthLevel] = []
        var asks: [DepthLevel] = []
        bids.reserveCapacity(clampedLevels)
        asks.reserveCapacity(clampedLevels)

        var bidPx = topBid
        var askPx = topAsk
        for i in 0..<clampedLevels {
            if i > 0 {
                let nextBid = KDMath.r2(bidPx - step)
                if nextBid >= 0.01 {
                    bidPx = nextBid
                }
                askPx = KDMath.r2(askPx + step)
            }
            let bidSize = 5 * (1 + Int(floor(KDMath.hs(seed &+ Int32(i * 5 + 1), k) * 12.0)))
            let askSize = 5 * (1 + Int(floor(KDMath.hs(seed &+ Int32(i * 5 + 2), k) * 12.0)))
            let bidMM = optionVenues[(firstVenue + i + k) % optionVenues.count]
            let askMM = optionVenues[(firstVenue + i + k + 3) % optionVenues.count]
            if topBid > 0 {
                bids.append(DepthLevel(price: bidPx, size: bidSize, marketMaker: bidMM))
            }
            asks.append(DepthLevel(price: askPx, size: askSize, marketMaker: askMM))
        }

        return OrderBookSnapshot(
            symbol: contract.symbol,
            bids: bids,
            asks: asks,
            isFullDepthSubscribed: true,
            note: nil
        )
    }

    /// SMART order book snapshot (`KD.depth`: 10-level full book for NASDAQ/ARCA, top-of-book only for NYSE, empty with verbatim note for indices).
    public static func orderBook(
        symbol rawSymbol: String,
        tick rawTick: Int = 0,
        levels: Int = 10
    ) -> OrderBookSnapshot {
        let normalized = (try? Contract.normalizeUSSymbol(rawSymbol)) ?? rawSymbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let spec = CanonicalMarket.rawInstrumentSpec(for: normalized) else {
            return OrderBookSnapshot(symbol: normalized, bids: [], asks: [], isFullDepthSubscribed: false, note: nil)
        }
        if spec.kind == .index {
            return OrderBookSnapshot(
                symbol: normalized,
                bids: [],
                asks: [],
                isFullDepthSubscribed: false,
                note: "An index has no order book."
            )
        }
        let k = max(0, rawTick)
        let clampedLevels = max(0, levels)
        let isFull = spec.primaryExchange != "NYSE"
        if isFull {
            return OrderBookSnapshot(
                symbol: normalized,
                bids: buildLadder(symbol: normalized, spec: spec, tick: k, isAsk: false, levels: clampedLevels),
                asks: buildLadder(symbol: normalized, spec: spec, tick: k, isAsk: true, levels: clampedLevels),
                isFullDepthSubscribed: true,
                note: nil
            )
        } else {
            let bids: [DepthLevel]
            let asks: [DepthLevel]
            if clampedLevels < 1 {
                bids = []
                asks = []
            } else {
                let firstBid = buildLadder(symbol: normalized, spec: spec, tick: k, isAsk: false, levels: 1)
                let firstAsk = buildLadder(symbol: normalized, spec: spec, tick: k, isAsk: true, levels: 1)
                bids = firstBid.map { DepthLevel(price: $0.price, size: topOfBookSize(symbol: normalized, tick: k, isAsk: false), marketMaker: $0.marketMaker) }
                asks = firstAsk.map { DepthLevel(price: $0.price, size: topOfBookSize(symbol: normalized, tick: k, isAsk: true), marketMaker: $0.marketMaker) }
            }
            return OrderBookSnapshot(
                symbol: normalized,
                bids: bids,
                asks: asks,
                isFullDepthSubscribed: false,
                limitation: .nyseTopOfBookOnly,
                note: "Without the depth of NYSE."
            )
        }
    }

    /// Contract-aware Time & Sales trade prints newest-first (`T21` §1: distinguishes stock/ETF prints from listed option prints by `Contract`).
    ///
    /// The prints of an option carry the session of the option's own hours and end where that session begins: there are none while its market is closed.
    /// `timestamp` is the moment of its newest print, by default the one `tick` stands for; as in `orderBook(contract:…)` it concerns options only.
    public static func timeAndSales(
        contract: Contract,
        tick rawTick: Int = 0,
        count n: Int = 30,
        at timestamp: Date? = nil
    ) -> [TradePrint] {
        guard contract.kind == .option, let opt = contract.option else {
            return timeAndSales(symbol: contract.symbol, tick: rawTick, count: n)
        }
        guard n > 0 else { return [] }

        let optionVenues = ["CBOE", "ARCA", "PHLX", "ISE", "BOX", "MIAX", "NSDQ"]
        let k0 = max(0, rawTick)
        let schedule = BarGenerator.sessionSchedule(for: contract)
        let newest = timestamp ?? CanonicalMarket.canonicalTimestamp.addingTimeInterval(Double(k0) * 1.5)
        let seed = KDMath.seedOf(contract.id) &+ 73
        var out: [TradePrint] = []
        out.reserveCapacity(n)

        for j in 0..<n {
            let k = max(0, k0 - j)
            let ts = Date(timeIntervalSince1970: floor(newest.timeIntervalSince1970 - Double(j) * 1.5))
            let sess = schedule.session(at: ts)
            guard sess != .closed, let spot = BarGenerator.lastPrice(symbol: contract.symbol, tick: k) else { break }
            let q = optionQuote(
                underlying: contract.symbol,
                expiryId: opt.expiry,
                strike: opt.strike,
                right: opt.right,
                tick: k,
                at: timestamp == nil ? nil : ts,
                schedule: schedule
            )
            let fallbackPrice = (try? calculateOptionModel(
                contract: contract,
                optionPrice: nil,
                impliedVol: nil,
                spot: spot
            ))?.optionPrice ?? 1.00
            let mid = q?.markPrice ?? q?.last ?? fallbackPrice
            let step = contract.defaultPriceIncrement(forPrice: mid)
            let bid = max(0.01, q?.bid ?? KDMath.r2(mid - step))
            let ask = max(KDMath.r2(bid + step), q?.ask ?? KDMath.r2(mid + step))

            let h = KDMath.hs(seed &+ 1, k0 - j)
            let side: PrintSide = h < 0.45 ? .buy : (h < 0.90 ? .sell : .mid)
            let px: Double
            switch side {
            case .buy: px = ask
            case .sell: px = bid
            case .mid, .unknown: px = KDMath.r2((bid + ask) / 2.0)
            }
            let contractsSize = 1 + Int(floor(KDMath.hs(seed &+ 2, k0 - j) * 20.0))
            let venueIdx = Int(floor(KDMath.hs(seed &+ 3, k0 - j) * Double(optionVenues.count))) % optionVenues.count

            out.append(
                TradePrint(
                    timestamp: ts,
                    price: px,
                    size: contractsSize,
                    venue: optionVenues[venueIdx],
                    side: side,
                    session: sess.rawValue
                )
            )
        }
        return out
    }

    /// Time & Sales trade prints newest-first (`KD.prints`; empty for indices).
    public static func timeAndSales(
        symbol rawSymbol: String,
        tick rawTick: Int = 0,
        count n: Int = 30
    ) -> [TradePrint] {
        guard n > 0,
              let normalized = try? Contract.normalizeUSSymbol(rawSymbol),
              let spec = CanonicalMarket.rawInstrumentSpec(for: normalized),
              spec.kind != .index else {
            return []
        }
        let k0 = max(0, rawTick)
        let baseSeed = KDMath.seedOf(normalized)
        let seed = baseSeed &+ 71
        var back = 0.0
        var out: [TradePrint] = []
        out.reserveCapacity(n)

        for j in 0..<n {
            let k = k0 - j
            let p: Double
            let side: PrintSide
            let tSeconds: Double

            if k >= 0 {
                let last = BarGenerator.lastPrice(symbol: normalized, tick: k) ?? spec.last
                let sp = spec.kind == .stock ? Int(KDMath.clamp(KDMath.jsRound(last * 0.004), 1.0, 3.0)) : 1
                let up = KDMath.hs(baseSeed &+ 31, k) < 0.5
                let bid = KDMath.rd(up ? last - Double(sp) * spec.minTick : last, spec.decimals)
                let ask = KDMath.rd(up ? last : last + Double(sp) * spec.minTick, spec.decimals)
                p = last
                side = (bid == ask) ? .mid : (up ? .buy : .sell)
                tSeconds = Double(k) * 1.5
            } else {
                back += 1.5 + 4.0 * KDMath.hs(seed, k)
                tSeconds = -back
                let h = KDMath.hs(seed &+ 1, k)
                side = h < 0.42 ? .buy : (h < 0.84 ? .sell : .mid)
                let basePx = BarGenerator.price(
                    symbol: normalized,
                    dayOffset: 0,
                    minuteET: Double(BarGenerator.canonicalNowMinuteET) + tSeconds / 60.0
                ) ?? spec.last
                let adj = side == .buy ? spec.minTick : (side == .sell ? -spec.minTick : 0.0)
                p = KDMath.rd(KDMath.jsRound((basePx + adj) / spec.minTick) * spec.minTick, spec.decimals)
            }

            let totalSec = Double(BarGenerator.canonicalNowMinuteET * 60) + tSeconds
            let minute = Int(floor(totalSec / 60.0))
            let remSec = totalSec.truncatingRemainder(dividingBy: 60.0)
            let sec = Int(floor(remSec < 0 ? remSec + 60.0 : remSec)) % 60
            let h2 = KDMath.hs(seed &+ 2, k)
            let size: Int
            if k >= 0 {
                size = 100 * (1 + Int(floor(KDMath.hs(baseSeed &+ 51, k) * 5.0)))
            } else if h2 < 0.2 {
                size = 1 + Int(floor(h2 * 400.0))
            } else {
                size = 100 * (1 + Int(floor(h2 * 6.0)))
            }
            let venueIdx = Int(floor(KDMath.hs(seed &+ 3, k) * 7.0)) % venues.count
            let sess = BarGenerator.session(dayOffset: 0, minuteET: minute)
            let timestamp = BarGenerator.easternTimestamp(dayOffset: 0, minuteET: minute, second: sec)

            out.append(
                TradePrint(
                    timestamp: timestamp,
                    price: p,
                    size: size,
                    venue: venues[venueIdx],
                    side: side,
                    session: sess.rawValue
                )
            )
        }
        return out
    }

    /// Historical bid/ask snapshot around a fill timestamp (`KeelBroker.quoteAtFill`).
    public static func quoteAtFill(contract: Contract, at timestamp: Date) -> BidAskSnapshot? {
        guard contract.isTradable else { return nil }
        let wall = EasternWallTime(date: timestamp)
        let dayOffset = wall.calendarDate.mockDayOffset
        let fracMinute = Double(wall.minuteOfDay) + Double(wall.second) / 60.0

        if contract.kind == .option, let opt = contract.option {
            // No market for shares nobody knows, and none after the option's last trade.
            guard let expiry = TradeDate(yyyymmdd: opt.expiry),
                  wall <= BarGenerator.lastTrade(expiry: expiry, schedule: BarGenerator.sessionSchedule(for: contract)),
                  let spot = BarGenerator.price(symbol: contract.symbol, dayOffset: dayOffset, minuteET: fracMinute) else {
                return nil
            }
            let yearsLeft = BarGenerator.yearsToExpiry(
                expiryDay: expiry.mockDayOffset,
                dayOffset: dayOffset,
                minuteET: Double(wall.minuteOfDay)
            )
            let iv = optionImpliedVolatility(
                underlying: contract.symbol,
                expiryId: opt.expiry,
                strike: opt.strike,
                right: opt.right,
                spot: spot
            )
            let mid = BlackScholes.evaluate(
                spot: spot,
                strike: opt.strike,
                timeToExpiryYears: max(1e-6, yearsLeft),
                volatility: iv,
                right: opt.right
            ).price
            let sp = KDMath.clamp(KDMath.r2(mid * 0.02), 0.01, 0.30)
            let bid = max(0.0, KDMath.r2(mid - sp / 2.0))
            let ask = max(KDMath.r2(mid + sp / 2.0), KDMath.r2(bid + 0.01))
            return BidAskSnapshot(timestamp: timestamp, bid: bid, ask: ask, bidSize: 10, askSize: 10)
        }

        guard let spec = CanonicalMarket.rawInstrumentSpec(for: contract.symbol),
              let mid = BarGenerator.price(symbol: contract.symbol, dayOffset: dayOffset, minuteET: fracMinute) else {
            return nil
        }
        let spTicks = spec.kind == .stock ? KDMath.clamp(KDMath.jsRound(mid * 0.004), 1.0, 3.0) : 1.0
        let bid = KDMath.rd(mid - spTicks * spec.minTick * 0.5, spec.decimals)
        let ask = max(bid + spec.minTick, KDMath.rd(mid + spTicks * spec.minTick * 0.5, spec.decimals))
        return BidAskSnapshot(timestamp: timestamp, bid: bid, ask: ask, bidSize: 200, askSize: 200)
    }
}

extension ChainAndBookGenerator {
    /// The exchanges at the best bid and ask and of the last trade: those of the first rows of the made-up book and its newest print.
    static func venues(symbol: String, tick: Int) -> QuoteVenues {
        let book = orderBook(symbol: symbol, tick: tick, levels: 1)
        return QuoteVenues(
            bid: book.bids.prefix(1).map(\.marketMaker), ask: book.asks.prefix(1).map(\.marketMaker),
            last: timeAndSales(symbol: symbol, tick: tick, count: 1).prefix(1).map(\.venue)
        )
    }
}
