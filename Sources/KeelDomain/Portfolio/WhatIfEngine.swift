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
    public let currentPrice: Double?
    /// Projected scenario price per share (`currentPrice + scenarioPnL / (quantity * multiplier)`).
    public let scenarioPrice: Double?
    /// Projected P&L delta in USD for this position under the market move.
    public let scenarioPnL: Double
    /// Projected P&L delta as a percentage of `abs(marketValue)`.
    public let percentOfMarketValue: Double
    /// Percentage share of the whole-account scenario move (`(scenarioPnL / totalPnL) * 100`).
    public let shareOfMovePercent: Double

    public init(
        id: String,
        underlyingSymbol: String,
        kind: AssetKind,
        label: String,
        quantity: Decimal,
        multiplier: Int,
        beta: Double,
        currentPrice: Double?,
        scenarioPrice: Double?,
        scenarioPnL: Double,
        percentOfMarketValue: Double,
        shareOfMovePercent: Double
    ) {
        self.id = id
        self.underlyingSymbol = underlyingSymbol
        self.kind = kind
        self.label = label
        self.quantity = quantity
        self.multiplier = multiplier
        self.beta = beta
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
    /// Estimated daily P&L after `movePercent` (`dayPnL + totalPnL`).
    public let dayPnLAfter: Double
    /// Estimated unrealized P&L after `movePercent` (`unrealizedPnL + totalPnL`).
    public let unrealizedPnLAfter: Double
    /// Keel-estimated excess liquidity after `movePercent` (`excessLiquidity + totalPnL - 0.20 * stockShockPnL`).
    public let excessLiquidityAfter: Double
    /// Keel-estimated buying power after `movePercent` (`buyingPower + 4 * (totalPnL - 0.25 * stockShockPnL)`).
    public let buyingPowerAfter: Double
    /// Margin cushion band (`comfortable` / `watch` / `low`) after the simulated move.
    public let cushionBandAfter: MarginCushionBand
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
        dayPnLAfter: Double,
        unrealizedPnLAfter: Double,
        excessLiquidityAfter: Double,
        buyingPowerAfter: Double,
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

/// Portfolio What-If stress-test engine evaluating beta-weighted stock/ETF moves, delta-gamma-vega-theta option shocks (clamped at the quadratic turning point and zero option price floor), `−20%..+20%` curves, and post-shock account margins (`PLAN.md` T05, `FEATURE-SPEC.md` §2).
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

    /// Computes unrounded position P&L delta under `movePercent` (`keel-data.js` line 1140 `stress.one`):
    /// - Stocks/ETFs move by `underlyingLast * beta * (movePercent / 100)` (floored so underlying price stays `>= 0`).
    /// - Options move via `delta * dU + 0.5 * gamma * dU^2 + vega * ivShiftPoints + theta * daysElapsed`, clamping `dU` at the parabola's vertex `-delta / gamma` whenever `dU / vertex > 1` so quadratic gamma never bends past its turning point, and flooring per-share option value at `0`.
    public static func rawPositionShockPnL(
        for row: PositionRow,
        movePercent: Double,
        ivShiftPoints: Double = 0.0,
        daysElapsed: Double = 0.0,
        currentMinuteET: Int
    ) -> Double {
        guard movePercent.isFinite,
              let underlyingLast = row.underlyingLastPrice,
              underlyingLast.isFinite,
              underlyingLast > 0 else {
            return 0.0
        }

        let beta = (row.beta?.isFinite == true) ? (row.beta ?? 1.0) : 1.0
        let actualDU = max(-underlyingLast, underlyingLast * beta * (movePercent / 100.0))
        var dU = actualDU

        if !row.isOption {
            return Double(row.quantity) * Double(row.multiplier) * dU
        }

        let lastOptionPrice = max(0.0, row.lastPrice ?? row.averagePrice)
        let resolvedGreeks = resolveOptionGreeks(for: row, underlyingSpot: underlyingLast, currentMinuteET: currentMinuteET)
        let delta = resolvedGreeks.delta
        let gamma = resolvedGreeks.gamma
        let theta = resolvedGreeks.theta
        let vega = resolvedGreeks.vega

        if gamma > 1e-12, abs(delta) > 1e-12 {
            let vertex = -delta / gamma
            if (dU / vertex) > 1.0 {
                dU = vertex
            }
        }

        let cleanIVShift = ivShiftPoints.isFinite ? ivShiftPoints : 0.0
        let cleanDays = daysElapsed.isFinite ? daysElapsed : 0.0
        let rawOptionDelta = delta * dU
            + 0.5 * gamma * dU * dU
            + vega * cleanIVShift
            + theta * cleanDays

        // Enforce no-arbitrage option price bounds (`0 <= Put <= strike`, `0 <= Call <= shockedUnderlyingSpot`).
        let maxPerShareDelta: Double
        if let opt = row.contract.option {
            switch opt.right {
            case .put:
                maxPerShareDelta = max(0.0, opt.strike - lastOptionPrice)
            case .call:
                let shockedSpot = max(0.0, underlyingLast + actualDU)
                maxPerShareDelta = max(0.0, shockedSpot - lastOptionPrice)
            }
        } else {
            maxPerShareDelta = .greatestFiniteMagnitude
        }

        let boundedPerShareDelta = min(maxPerShareDelta, max(-lastOptionPrice, rawOptionDelta))
        return Double(row.quantity) * Double(row.multiplier) * boundedPerShareDelta
    }

    /// Evaluates a full `StressScenario` including per-position prices/shares, after-shock account margin projections, top 4 contributors, and the `−20%..+20%` P&L curve (`PLAN.md` T05, `FEATURE-SPEC.md` §2, `account.js`, `keel-data.js`).
    public static func evaluate(
        movePercent: Double = -5.0,
        rows: [PositionRow],
        account: AccountFigures,
        focusUnderlyingSymbol: String? = nil,
        ivShiftPoints: Double = 0.0,
        daysElapsed: Double = 0.0,
        currentMinuteET: Int,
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
        var rawPerRow: [Double] = []
        rawPerRow.reserveCapacity(rows.count)

        for row in rows {
            let shock = rawPositionShockPnL(
                for: row,
                movePercent: clampedMove,
                ivShiftPoints: ivShiftPoints,
                daysElapsed: daysElapsed,
                currentMinuteET: currentMinuteET
            )
            rawPerRow.append(shock)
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
            let roundedPnL = PortfolioCalculator.cleanDecimal(rawShock, decimals: 2)
            let beta = row.beta ?? 1.0
            let units = row.quantity * Decimal(row.multiplier)
            let scenarioPrice: Double?
            if let last = row.lastPrice, units != 0 {
                scenarioPrice = max(0.0, PortfolioCalculator.cleanDecimal(last + (roundedPnL / Double(units)), decimals: 2))
            } else {
                scenarioPrice = nil
            }
            let mvAbs = abs(row.marketValue ?? 0.0)
            let pctOfMV = mvAbs > 1e-9
                ? PortfolioCalculator.cleanDecimal((rawShock / mvAbs) * 100.0, decimals: 2)
                : 0.0
            let shareOfMove = abs(totalPnL) > 1e-9
                ? PortfolioCalculator.cleanDecimal((roundedPnL / totalPnL) * 100.0, decimals: 1)
                : 0.0

            if let normalizedFocus, row.underlyingSymbol == normalizedFocus {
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
                    beta: beta,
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
                .sorted { lhs, rhs in
                    let lAbs = abs(lhs.scenarioPnL)
                    let rAbs = abs(rhs.scenarioPnL)
                    if lAbs == rAbs { return lhs.id < rhs.id }
                    return lAbs > rAbs
                }
                .prefix(4)
        )

        let netLiqAfter = PortfolioCalculator.cleanDecimal(account.netLiquidation + totalPnL, decimals: 2)
        let dayPnLAfter = PortfolioCalculator.cleanDecimal(account.dayPnL + totalPnL, decimals: 2)
        let unrAfter = PortfolioCalculator.cleanDecimal(account.unrealizedPnL + totalPnL, decimals: 2)
        let excessAfter = PortfolioCalculator.cleanDecimal(
            account.excessLiquidity + totalPnL - 0.20 * unroundedAbsStockMVChange,
            decimals: 2
        )
        let bpAfter = PortfolioCalculator.cleanDecimal(
            account.buyingPower + 4.0 * (totalPnL - 0.25 * unroundedAbsStockMVChange),
            decimals: 2
        )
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
                    let sumFocused = rows
                        .filter { $0.underlyingSymbol == normalizedFocus }
                        .reduce(0.0) { acc, row in
                            let one = rawPositionShockPnL(
                                for: row,
                                movePercent: sampleMove,
                                ivShiftPoints: ivShiftPoints,
                                daysElapsed: daysElapsed,
                                currentMinuteET: currentMinuteET
                            )
                            return acc + PortfolioCalculator.cleanDecimal(one, decimals: 2)
                        }
                    curvePnL = PortfolioCalculator.cleanDecimal(sumFocused, decimals: 2)
                } else {
                    let sumAll = rows.reduce(0.0) { acc, row in
                        acc + rawPositionShockPnL(
                            for: row,
                            movePercent: sampleMove,
                            ivShiftPoints: ivShiftPoints,
                            daysElapsed: daysElapsed,
                            currentMinuteET: currentMinuteET
                        )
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

    // MARK: - Internal Fallback Option Greeks

    private static func resolveOptionGreeks(
        for row: PositionRow,
        underlyingSpot: Double,
        currentMinuteET: Int
    ) -> (delta: Double, gamma: Double, theta: Double, vega: Double) {
        if let g = row.greeks, let delta = g.delta {
            return (
                delta: delta,
                gamma: g.gamma ?? 0.0,
                theta: g.theta ?? 0.0,
                vega: g.vega ?? 0.0
            )
        }
        guard let opt = row.contract.option else {
            return (0.0, 0.0, 0.0, 0.0)
        }
        let dte = max(0, row.daysToExpiry ?? 0)
        let T = BlackScholes.timeToExpiryYears(dte: dte, currentMinuteET: currentMinuteET)
        let iv = row.impliedVolatility ?? 0.35
        let bs = BlackScholes.evaluate(
            spot: underlyingSpot,
            strike: opt.strike,
            timeToExpiryYears: T,
            volatility: iv,
            right: opt.right
        )
        return (
            delta: bs.delta,
            gamma: bs.gamma,
            theta: bs.theta,
            vega: bs.vega
        )
    }
}
