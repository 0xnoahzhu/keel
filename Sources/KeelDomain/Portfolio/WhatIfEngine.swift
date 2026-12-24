import Foundation

// MARK: - Stress Curve and Scenario Models

/// Sampled point on a What-If stress P&L curve (`account.js`, `keel-data.js` `KD.stress`).
public struct StressCurvePoint: Sendable, Hashable, Codable {
    /// Market (`SPY`) move percentage (`-20.0 ... +20.0`).
    public let movePercent: Double
    /// Projected P&L in USD at `movePercent` (whole-account, or focused underlying's combined shares + options when `focusUnderlyingSymbol` is set).
    public let pnl: Double

    public init(movePercent: Double, pnl: Double) {
        self.movePercent = movePercent
        self.pnl = pnl
    }
}

/// Per-position What-If stress row (`account.js` `scenario`, `portfolio.js` `SCEN`).
public struct StressPositionRow: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let underlyingSymbol: String
    public let kind: AssetKind
    public let label: String
    public let quantity: Decimal
    public let multiplier: Int
    public let beta: Double
    /// Nobody could work out a beta yet: the row is reckoned with 1.
    public let isBetaAssumed: Bool
    public let currentPrice: Double?
    /// Projected scenario price per share (`currentPrice + scenarioPnL / (quantity * multiplier)`).
    public let scenarioPrice: Double?
    /// Projected P&L delta in USD for this position under the market move; `nil` without a price to move.
    public let scenarioPnL: Double?
    /// Projected P&L delta as a percentage of `abs(marketValue)`.
    public let percentOfMarketValue: Double?
    /// Percentage share of the whole-account scenario move (`(scenarioPnL / totalPnL) * 100`).
    public let shareOfMovePercent: Double?

    public init(
        id: String,
        underlyingSymbol: String,
        kind: AssetKind,
        label: String,
        quantity: Decimal,
        multiplier: Int,
        beta: Double,
        isBetaAssumed: Bool = false,
        currentPrice: Double?,
        scenarioPrice: Double?,
        scenarioPnL: Double?,
        percentOfMarketValue: Double?,
        shareOfMovePercent: Double?
    ) {
        self.id = id
        self.underlyingSymbol = underlyingSymbol
        self.kind = kind
        self.label = label
        self.quantity = quantity
        self.multiplier = multiplier
        self.beta = beta
        self.isBetaAssumed = isBetaAssumed
        self.currentPrice = currentPrice
        self.scenarioPrice = scenarioPrice
        self.scenarioPnL = scenarioPnL
        self.percentOfMarketValue = percentOfMarketValue
        self.shareOfMovePercent = shareOfMovePercent
    }
}

/// Complete What-If stress-test scenario across `−20%..+20%` market moves (`PLAN.md` T05, `FEATURE-SPEC.md` §2, `account.js`, `keel-data.js`).
public struct StressScenario: Sendable, Hashable, Codable {
    /// Clamped market move percentage (`-20.0 ... +20.0`, `0.5%` step).
    public let movePercent: Double
    /// Formatted market move label using `U+2212` (`"−5.0%"`, `"+10.0%"`, `"0.0%"`).
    public let formattedMoveLabel: String
    /// Optional implied-volatility shock in percentage points (`0` by default).
    public let ivShiftPoints: Double
    /// Optional elapsed calendar days for theta decay (`0` by default).
    public let daysElapsed: Double
    /// Selected underlying symbol when focusing the curve on one underlying's combined shares + options (`FEATURE-SPEC.md` §2).
    public let focusUnderlyingSymbol: String?
    /// Self-explanatory chart title (`"Account P&L by market move"` or `"<SYM> shares and options: P&L by market move"`).
    public let chartTitle: String
    /// Per-position scenario projections in portfolio order.
    public let rows: [StressPositionRow]
    /// Up to 4 largest position contributors ranked by `abs(scenarioPnL)` (`account.js` `top`).
    public let topContributors: [StressPositionRow]
    /// Whole-account projected P&L delta in USD at `movePercent`.
    public let totalPnL: Double
    /// Focused underlying's combined stock + option P&L delta at `movePercent` (equals `totalPnL` when `focusUnderlyingSymbol == nil`).
    public let focusedPnL: Double
    /// Estimated net liquidation after `movePercent` (`netLiquidation + totalPnL`).
    public let netLiquidationAfter: Double
    /// Estimated daily P&L after `movePercent` (`dayPnL + totalPnL`); `nil` while IBKR has not sent the day's.
    public let dayPnLAfter: Double?
    /// Estimated unrealized P&L after `movePercent` (`unrealizedPnL + totalPnL`); `nil` while IBKR has not sent it.
    public let unrealizedPnLAfter: Double?
    /// Keel-estimated excess liquidity after `movePercent` (`excessLiquidity + totalPnL - 0.20 * stockShockPnL`).
    public let excessLiquidityAfter: Double
    /// Keel's estimate of the buying power after `movePercent`, as `OrderEstimates` reckons it; `nil` when nothing is available.
    public let buyingPowerAfter: Double?
    /// Margin cushion band (`comfortable` / `watch` / `low`) after the simulated move.
    public let cushionBandAfter: MarginCushionBand
    /// Positions without a price to move: they are in no sum and not in the curve.
    public var unmovedPositionIds: [String] { rows.filter { $0.scenarioPnL == nil }.map(\.id) }
    /// Positions that are in the sums with a beta of 1, because nobody could work out theirs.
    public var assumedBetaPositionIds: [String] { rows.filter { $0.scenarioPnL != nil && $0.isBetaAssumed }.map(\.id) }
    /// Stands before every sum that lacks a position or takes a beta as 1, as before the sums of the table.
    public var mark: String { rows.contains { $0.scenarioPnL == nil || $0.isBetaAssumed } ? "* " : "" }
    /// Whether anything at all could be moved, or there is nothing to move.
    public var isTotalKnown: Bool { rows.isEmpty || rows.contains { $0.scenarioPnL != nil } }
    /// Sampled P&L curve across `−20%..+20%` (whole account, or focused underlying's combined shares + options when `focusUnderlyingSymbol != nil`).
    public let curve: [StressCurvePoint]

    public init(
        movePercent: Double,
        formattedMoveLabel: String,
        ivShiftPoints: Double,
        daysElapsed: Double,
        focusUnderlyingSymbol: String?,
        chartTitle: String,
        rows: [StressPositionRow],
        topContributors: [StressPositionRow],
        totalPnL: Double,
        focusedPnL: Double,
        netLiquidationAfter: Double,
        dayPnLAfter: Double?,
        unrealizedPnLAfter: Double?,
        excessLiquidityAfter: Double,
        buyingPowerAfter: Double?,
        cushionBandAfter: MarginCushionBand,
        curve: [StressCurvePoint]
    ) {
        self.movePercent = movePercent
        self.formattedMoveLabel = formattedMoveLabel
        self.ivShiftPoints = ivShiftPoints
        self.daysElapsed = daysElapsed
        self.focusUnderlyingSymbol = focusUnderlyingSymbol
        self.chartTitle = chartTitle
        self.rows = rows
        self.topContributors = topContributors
        self.totalPnL = totalPnL
        self.focusedPnL = focusedPnL
        self.netLiquidationAfter = netLiquidationAfter
        self.dayPnLAfter = dayPnLAfter
        self.unrealizedPnLAfter = unrealizedPnLAfter
        self.excessLiquidityAfter = excessLiquidityAfter
        self.buyingPowerAfter = buyingPowerAfter
        self.cushionBandAfter = cushionBandAfter
        self.curve = curve
    }
}

// MARK: - WhatIfEngine

/// Portfolio What-If stress-test engine evaluating beta-weighted stock/ETF moves, options priced anew at the moved price, `−20%..+20%` curves, and post-shock account margins (`PLAN.md` T05, `FEATURE-SPEC.md` §2).
public enum WhatIfEngine: Sendable {
    public static let minMovePercent: Double = -20.0
    public static let maxMovePercent: Double = 20.0
    public static let moveSnapIncrement: Double = 0.5
    public static let presetMoveSteps: [Double] = [-10.0, -5.0, 5.0, 10.0]
    public static let provenanceNote = "Each position moves with the market times its beta (computed by Keel from IB daily bars). Nothing else is simulated."

    /// Clamps a market-move percentage to `−20.0 ... +20.0` and snaps to `0.5%` steps (`account.js` `setMove`).
    public static func clampMove(_ rawMovePercent: Double) -> Double {
        guard rawMovePercent.isFinite else { return 0.0 }
        let clamped = min(maxMovePercent, max(minMovePercent, rawMovePercent))
        let snapped = (clamped * 2.0).rounded() / 2.0
        return snapped == 0.0 ? 0.0 : snapped
    }

    /// Steps `currentMovePercent` by `±0.5%` (or `±5.0%` when `isLargeStep == true`, matching `ArrowUp`/`ArrowDown` + `Shift` in `account.js`).
    public static func nudgeMove(
        _ currentMovePercent: Double,
        direction: Int,
        isLargeStep: Bool = false
    ) -> Double {
        guard direction != 0 else { return clampMove(currentMovePercent) }
        let delta = (direction > 0 ? 1.0 : -1.0) * (isLargeStep ? 5.0 : moveSnapIncrement)
        return clampMove(currentMovePercent + delta)
    }

    /// Parses user-typed market-move strings such as `"−5%"`, `"-7.5"`, `"+10%"`, or `"12.3%"`, snapping into `−20.0 ... +20.0`.
    public static func parseMoveText(_ rawText: String) -> Double? {
        var cleaned = KeelFormat.normalizeMinus(rawText)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        if cleaned.hasSuffix("%") {
            cleaned.removeLast()
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var sign = 1.0
        if cleaned.hasPrefix("-") {
            sign = -1.0
            cleaned.removeFirst()
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if cleaned.hasPrefix("+") {
            cleaned.removeFirst()
            cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        guard !cleaned.isEmpty,
              !cleaned.contains("+"),
              !cleaned.contains("-"),
              !cleaned.contains("%"),
              !cleaned.contains(where: \.isWhitespace),
              let magnitude = Double(cleaned),
              magnitude.isFinite else {
            return nil
        }
        return clampMove(sign * magnitude)
    }

    /// Formats a market-move percentage as `"+5.0%"`, `"−5.0%"`, or `"0.0%"` (`account.js` `mv`).
    public static func formatMoveLabel(_ movePercent: Double) -> String {
        let clean = PortfolioCalculator.cleanDecimal(movePercent, decimals: 1)
        if clean > 0 {
            return "+" + KeelFormat.decimal(clean, decimals: 1) + "%"
        }
        if clean < 0 {
            return KeelFormat.minusSign + KeelFormat.decimal(abs(clean), decimals: 1) + "%"
        }
        return "0.0%"
    }

    /// The unrounded profit or loss of a position when the market moves by `movePercent`; `nil` without a price to start from.
    /// - Shares move by the market times their beta; no price falls below zero.
    /// - Options are priced anew by Black-Scholes at the moved price and with the time to the close of its expiry (`A75`), at the
    ///   volatility that the price of now stands for (`A104`). So the price before and the price after are of one model, and none loses
    ///   more than its price or gains more than it can.
    public static func rawPositionShockPnL(
        for row: PositionRow,
        movePercent: Double,
        ivShiftPoints: Double = 0.0,
        daysElapsed: Double = 0.0,
        now: Date
    ) -> Double? {
        ShockedPosition(row, now: now).profit(movePercent: movePercent, ivShiftPoints: ivShiftPoints, daysElapsed: daysElapsed)
    }

    /// One position with what its price is reckoned from, worked out once for all moves of a curve.
    private struct ShockedPosition {
        let row: PositionRow
        /// The years to the expiry and the volatility: the one its price speaks of, else that of the contract.
        let years: Double
        let volatility: Double?
        /// The interest the model reckons with. A price of less than its strike costs today, as a deep call has, is one without interest.
        let rate: Double
        /// The volatility was solved from the price: the model gives the price of now.
        let isSolved: Bool

        init(_ row: PositionRow, now: Date) {
            self.row = row
            guard let option = row.contract.option, let expiry = TradeDate(yyyymmdd: option.expiry) else {
                years = 0
                volatility = nil
                rate = BlackScholes.defaultRiskFreeRate
                isSolved = false
                return
            }
            let left = OptionExpiryTime.yearsLeft(until: expiry, at: now)
            years = left
            let own = row.greeks?.impliedVolatility ?? row.impliedVolatility
            let known = own.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            let spot = row.underlyingLastPrice ?? 0
            let price = row.valuationPrice ?? row.lastPrice
            let speaks = Self.whatThePriceSays(option, price: price, spot: spot, years: left, volatility: known)
            if let known, speaks.weight == 0 {
                (isSolved, rate, volatility) = (true, speaks.rates[0], known)
                return
            }
            let solved = price.flatMap { price in
                speaks.rates.lazy.compactMap { rate in
                    BlackScholes.impliedVolatility(
                        targetPrice: price, spot: spot, strike: option.strike, timeToExpiryYears: left, right: option.right, riskFreeRate: rate
                    ).map { (volatility: $0, rate: rate) }
                }.first
            }
            isSolved = solved != nil
            rate = solved?.rate ?? speaks.rates[0]
            volatility = solved.map { $0.volatility * speaks.weight + (known ?? 0) * (1 - speaks.weight) } ?? known
        }

        /// How far the price of an option speaks of its volatility, from 0 to 1, and the rates of interest to try, the likelier one first.
        /// A deep option costs what it is worth at once: a price and a stock price that are one tick apart would solve another volatility,
        /// or another rate, every second (`PRF-strategies-3`, A122). So the volatility that IBKR names says which rate its price is nearer
        /// to, once the interest is worth more than two points of volatility. It stands for the volatility too where the price says little
        /// of it: the price counts in full where the two hundredths of a percent by which the two can be apart are a quarter of a point
        /// of volatility, and not at all from one point on.
        private static func whatThePriceSays(
            _ option: OptionSpec, price: Double?, spot: Double, years: Double, volatility: Double?
        ) -> (weight: Double, rates: [Double]) {
            let usual = [BlackScholes.defaultRiskFreeRate, 0]
            guard let volatility, let price, spot > 0, years > 0 else { return (1, usual) }
            let models = usual.map { rate in
                BlackScholes.evaluate(
                    spot: spot, strike: option.strike, timeToExpiryYears: years, volatility: volatility, right: option.right, riskFreeRate: rate
                )
            }
            let isInterestLarge = abs(models[0].price - models[1].price) > 2 * models[0].vega
            let isWithout = isInterestLarge && abs(models[1].price - price) < abs(models[0].price - price)
            let model = isWithout ? models[1] : models[0], rates: [Double] = isWithout ? usual.reversed() : usual
            guard model.vega > 0 else { return (0, rates) }
            let points = (abs(model.delta) * spot * 0.0002 + 0.01) / model.vega
            return (min(1, max(0, (1 - points) / 0.75)), rates)
        }

        func profit(movePercent: Double, ivShiftPoints: Double, daysElapsed: Double) -> Double? {
            guard row.quantity != 0 else { return 0.0 }
            guard movePercent.isFinite, let spot = row.underlyingLastPrice, spot.isFinite, spot > 0 else { return nil }
            let beta = (row.beta?.isFinite == true) ? (row.beta ?? 1.0) : 1.0
            let move = max(-spot, spot * beta * (movePercent / 100.0))
            let units = Double(row.quantity) * Double(row.multiplier)
            guard row.isOption else { return units * move }

            guard let last = row.valuationPrice ?? row.lastPrice else { return nil }
            let price = max(0.0, last)
            let shift = ivShiftPoints.isFinite ? ivShiftPoints : 0.0
            let days = daysElapsed.isFinite ? daysElapsed : 0.0
            guard let option = row.contract.option else { return nil }
            let change: Double
            if let volatility {
                func value(_ spot: Double, _ years: Double, _ volatility: Double) -> Double {
                    BlackScholes.evaluate(
                        spot: spot, strike: option.strike, timeToExpiryYears: years, volatility: volatility, right: option.right, riskFreeRate: rate
                    ).price
                }
                let before = value(spot, years, volatility)
                let after = value(spot + move, max(0, years - days / 365), max(0.001, volatility + shift / 100))
                // A price that no volatility explains moves by the share by which the model does: it does not end at nothing.
                change = isSolved || price == 0 || before < 0.005 ? after - before : price * (after / before - 1)
            } else {
                change = changeByGreeks(option: option, spot: spot, move: move, shift: shift, days: days)
            }
            // An option is worth nothing at least; a put at most its strike, a call at most its stock.
            let most = option.right == .put ? max(0.0, option.strike - price) : max(0.0, spot + move - price)
            return units * min(most, max(-price, change))
        }

        /// Without any volatility: delta and gamma of now, stopped where the curve would turn back, and never more than the stock moves.
        private func changeByGreeks(option: OptionSpec, spot: Double, move: Double, shift: Double, days: Double) -> Double {
            let greeks = greeksOfNow(option: option, spot: spot)
            var bounded = move
            if greeks.gamma > 1e-12, abs(greeks.delta) > 1e-12 {
                let vertex = -greeks.delta / greeks.gamma
                if bounded / vertex > 1.0 { bounded = vertex }
            }
            let byPrice = greeks.delta * bounded + 0.5 * greeks.gamma * bounded * bounded
            return min(abs(move), max(-abs(move), byPrice)) + greeks.vega * shift + greeks.theta * days
        }

        private func greeksOfNow(option: OptionSpec, spot: Double) -> (delta: Double, gamma: Double, theta: Double, vega: Double) {
            if let known = row.greeks, let delta = known.delta {
                return (delta, known.gamma ?? 0.0, known.theta ?? 0.0, known.vega ?? 0.0)
            }
            let model = BlackScholes.evaluate(
                spot: spot, strike: option.strike, timeToExpiryYears: years, volatility: 0.35, right: option.right
            )
            return (model.delta, model.gamma, model.theta, model.vega)
        }
    }

    /// Evaluates a full `StressScenario` including per-position prices/shares, after-shock account margin projections, top 4 contributors, and the `−20%..+20%` P&L curve (`PLAN.md` T05, `FEATURE-SPEC.md` §2, `account.js`, `keel-data.js`).
    public static func evaluate(
        movePercent: Double = -5.0,
        rows: [PositionRow],
        account: AccountFigures,
        focusUnderlyingSymbol: String? = nil,
        ivShiftPoints: Double = 0.0,
        daysElapsed: Double = 0.0,
        now: Date,
        curveMinPercent: Double = minMovePercent,
        curveMaxPercent: Double = maxMovePercent,
        curveStepPercent: Double = 1.0
    ) -> StressScenario {
        let clampedMove = clampMove(movePercent)
        let normalizedFocus: String?
        if let focusUnderlyingSymbol,
           !focusUnderlyingSymbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let candidate = (try? Contract.normalizeUSSymbol(focusUnderlyingSymbol))
                ?? focusUnderlyingSymbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            normalizedFocus = rows.contains(where: { $0.underlyingSymbol == candidate }) ? candidate : nil
        } else {
            normalizedFocus = nil
        }

        var unroundedTotal = 0.0
        var unroundedAbsStockMVChange = 0.0
        var rawPerRow: [Double?] = []
        rawPerRow.reserveCapacity(rows.count)

        let shocked = rows.map { ShockedPosition($0, now: now) }
        for (row, position) in zip(rows, shocked) {
            let shock = position.profit(movePercent: clampedMove, ivShiftPoints: ivShiftPoints, daysElapsed: daysElapsed)
            rawPerRow.append(shock)
            guard let shock else { continue }
            unroundedTotal += shock
            if !row.isOption {
                // Maintenance/initial margin tracks `abs(stockMarketValue)`: a rally on a short stock (`quantity < 0, shock < 0`) increases `abs(marketValue)` and margin required.
                unroundedAbsStockMVChange += (row.quantity >= 0) ? shock : -shock
            }
        }

        let totalPnL = PortfolioCalculator.cleanDecimal(unroundedTotal, decimals: 2)

        var scenarioRows: [StressPositionRow] = []
        scenarioRows.reserveCapacity(rows.count)
        var focusedSum = 0.0

        for (idx, row) in rows.enumerated() {
            let rawShock = rawPerRow[idx]
            let roundedPnL = rawShock.map { PortfolioCalculator.cleanDecimal($0, decimals: 2) }
            let known = row.beta.flatMap { $0.isFinite ? $0 : nil }
            let units = row.quantity * Decimal(row.multiplier)
            let scenarioPrice: Double?
            if let last = row.valuationPrice ?? row.lastPrice, let roundedPnL, units != 0 {
                scenarioPrice = max(0.0, PortfolioCalculator.cleanDecimal(last + (roundedPnL / Double(units)), decimals: 2))
            } else {
                scenarioPrice = nil
            }
            let mvAbs = abs(row.marketValue ?? 0.0)
            let pctOfMV = rawShock.map { mvAbs > 1e-9 ? PortfolioCalculator.cleanDecimal(($0 / mvAbs) * 100.0, decimals: 2) : 0.0 }
            let shareOfMove = roundedPnL.map {
                abs(totalPnL) > 1e-9 ? PortfolioCalculator.cleanDecimal(($0 / totalPnL) * 100.0, decimals: 1) : 0.0
            }

            if let roundedPnL, let normalizedFocus, row.underlyingSymbol == normalizedFocus {
                focusedSum += roundedPnL
            }

            scenarioRows.append(
                StressPositionRow(
                    id: row.id,
                    underlyingSymbol: row.underlyingSymbol,
                    kind: row.kind,
                    label: row.label,
                    quantity: row.quantity,
                    multiplier: row.multiplier,
                    beta: known ?? 1.0,
                    isBetaAssumed: known == nil,
                    currentPrice: row.lastPrice,
                    scenarioPrice: scenarioPrice,
                    scenarioPnL: roundedPnL,
                    percentOfMarketValue: pctOfMV,
                    shareOfMovePercent: shareOfMove
                )
            )
        }

        let focusedPnL = normalizedFocus != nil
            ? PortfolioCalculator.cleanDecimal(focusedSum, decimals: 2)
            : totalPnL

        let topContributors = Array(
            scenarioRows
                .filter { $0.scenarioPnL != nil }
                .sorted { lhs, rhs in
                    let lAbs = abs(lhs.scenarioPnL ?? 0)
                    let rAbs = abs(rhs.scenarioPnL ?? 0)
                    if lAbs == rAbs { return lhs.id < rhs.id }
                    return lAbs > rAbs
                }
                .prefix(4)
        )

        let netLiqAfter = PortfolioCalculator.cleanDecimal(account.netLiquidation + totalPnL, decimals: 2)
        let dayPnLAfter = account.missing.contains(.dayPnL)
            ? nil : PortfolioCalculator.cleanDecimal(account.dayPnL + totalPnL, decimals: 2)
        let unrAfter = account.missing.contains(.unrealizedPnL)
            ? nil : PortfolioCalculator.cleanDecimal(account.unrealizedPnL + totalPnL, decimals: 2)
        let excessAfter = PortfolioCalculator.cleanDecimal(
            account.excessLiquidity + totalPnL - 0.20 * unroundedAbsStockMVChange,
            decimals: 2
        )
        let marginRate = OrderEstimates.paysInFull(account) ? 1.0 : 0.25
        let bpAfter = OrderEstimates.buyingPower(of: account, taking: marginRate * unroundedAbsStockMVChange - totalPnL)
        let cushionBandAfter = MarginCushionBand.classify(
            excessLiquidity: excessAfter,
            netLiquidation: netLiqAfter
        )

        let step = (curveStepPercent.isFinite && curveStepPercent > 0) ? curveStepPercent : 1.0
        let lo = curveMinPercent.isFinite ? min(curveMinPercent, curveMaxPercent) : minMovePercent
        let hi = curveMaxPercent.isFinite ? max(curveMinPercent, curveMaxPercent) : maxMovePercent

        var curve: [StressCurvePoint] = []
        let totalSteps = Int(((hi - lo) / step).rounded())
        if totalSteps >= 0 && totalSteps <= 1_000 {
            curve.reserveCapacity(totalSteps + 1)
            for idx in 0...totalSteps {
                let sampleMove = PortfolioCalculator.cleanDecimal(lo + Double(idx) * step, decimals: 2)
                if sampleMove > hi + 1e-9 { break }
                let curvePnL: Double
                if let normalizedFocus {
                    let sumFocused = shocked
                        .filter { $0.row.underlyingSymbol == normalizedFocus }
                        .reduce(0.0) { acc, position in
                            let one = position.profit(movePercent: sampleMove, ivShiftPoints: ivShiftPoints, daysElapsed: daysElapsed)
                            return acc + PortfolioCalculator.cleanDecimal(one ?? 0, decimals: 2)
                        }
                    curvePnL = PortfolioCalculator.cleanDecimal(sumFocused, decimals: 2)
                } else {
                    let sumAll = shocked.reduce(0.0) { acc, position in
                        acc + (position.profit(movePercent: sampleMove, ivShiftPoints: ivShiftPoints, daysElapsed: daysElapsed) ?? 0)
                    }
                    curvePnL = PortfolioCalculator.cleanDecimal(sumAll, decimals: 2)
                }
                curve.append(StressCurvePoint(movePercent: sampleMove, pnl: curvePnL))
            }
        }

        let chartTitle: String
        if let normalizedFocus {
            chartTitle = "\(normalizedFocus) shares and options: P&L by market move"
        } else {
            chartTitle = "Account P&L by market move"
        }

        return StressScenario(
            movePercent: clampedMove,
            formattedMoveLabel: formatMoveLabel(clampedMove),
            ivShiftPoints: ivShiftPoints,
            daysElapsed: daysElapsed,
            focusUnderlyingSymbol: normalizedFocus,
            chartTitle: chartTitle,
            rows: scenarioRows,
            topContributors: topContributors,
            totalPnL: totalPnL,
            focusedPnL: focusedPnL,
            netLiquidationAfter: netLiqAfter,
            dayPnLAfter: dayPnLAfter,
            unrealizedPnLAfter: unrAfter,
            excessLiquidityAfter: excessAfter,
            buyingPowerAfter: bpAfter,
            cushionBandAfter: cushionBandAfter,
            curve: curve
        )
    }
}
