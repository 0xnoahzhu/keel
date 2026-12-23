import Foundation
import Testing
@testable import KeelDomain

@Suite("KeelDomain T04 — Futu/TDX Indicators, Option Chain, and Multi-Leg Strategy Payoff")
struct IndicatorAndOptionTests {

    // MARK: - 1. Futu / TDX Technical Indicator Parity (`MA`, `EMA`, `MACD`, `RSI`, `KDJ`, `Bollinger`)

    @Test("MA, EMA, MACD, RSI, KDJ, and Bollinger match Futu / TDX reference recurrences")
    func futuTDXIndicatorParity() {
        let baseDate = TradeDate.canonicalMockToday
        let rawBars: [(o: Double, h: Double, l: Double, c: Double)] = [
            (180.0, 182.0, 179.0, 181.0),
            (181.0, 183.5, 180.5, 183.0),
            (183.0, 184.0, 181.0, 182.0),
            (182.0, 185.0, 181.5, 184.5),
            (184.5, 186.0, 183.0, 185.0),
            (185.0, 185.5, 182.0, 182.5),
            (182.5, 184.0, 181.0, 183.5),
            (183.5, 187.0, 183.0, 186.5),
            (186.5, 188.0, 185.0, 187.0),
            (187.0, 187.5, 184.0, 184.5),
            (184.5, 186.0, 183.5, 185.5),
            (185.5, 189.0, 185.0, 188.5),
            (188.5, 190.0, 187.0, 189.0),
            (189.0, 189.5, 186.0, 186.5),
            (186.5, 188.0, 185.5, 187.5),
            (187.5, 191.0, 187.0, 190.5),
            (190.5, 192.0, 189.0, 191.0),
            (191.0, 191.5, 188.0, 188.5),
            (188.5, 190.0, 187.5, 189.5),
            (189.5, 193.0, 189.0, 192.5),
            (192.5, 194.0, 191.0, 193.0),
            (193.0, 193.5, 190.0, 190.5),
            (190.5, 192.0, 189.5, 191.5),
            (191.5, 195.0, 191.0, 194.5),
            (194.5, 196.0, 193.0, 195.0),
            (195.0, 195.5, 192.0, 192.5),
            (192.5, 194.0, 191.5, 193.5),
            (193.5, 197.0, 193.0, 196.5),
            (196.5, 198.0, 195.0, 197.0),
            (197.0, 199.0, 196.0, 198.5)
        ]

        let bars: [Bar] = rawBars.enumerated().map { idx, item in
            Bar(
                timestamp: baseDate.easternDate(minuteOfDay: 570 + idx * 5),
                open: item.o,
                high: item.h,
                low: item.l,
                close: item.c,
                volume: 50_000,
                interval: .minute5
            )
        }
        let closes = bars.map(\.close)

        // 1. MA(5) and MA(20): nil before period - 1, exact arithmetic mean thereafter
        let ma5 = Indicators.ma(bars, period: 5)
        #expect(ma5.count == bars.count)
        #expect(ma5[0...3].allSatisfy { $0 == nil })
        let expectedMA5At4 = closes[0...4].reduce(0.0, +) / 5.0
        #expect(abs((ma5[4] ?? 0) - expectedMA5At4) <= 1e-12)
        let expectedMA5Last = closes[(closes.count - 5)...].reduce(0.0, +) / 5.0
        #expect(abs((ma5[ma5.count - 1] ?? 0) - expectedMA5Last) <= 1e-12)
        #expect(Indicators.ma([Bar](), period: 20).isEmpty)

        // 2. EMA(12): TDX/Futu bar-0 seed (`Y[0] = X[0]`, `Y[i] = (2*X[i] + (N-1)*Y[i-1]) / (N+1)`)
        let ema12 = Indicators.ema(bars, period: 12)
        #expect(ema12.count == bars.count)
        #expect(ema12[0] == closes[0])
        var refEMA12 = closes[0]
        for i in 1..<closes.count {
            refEMA12 = (2.0 * closes[i] + 11.0 * refEMA12) / 13.0
            #expect(abs(ema12[i] - refEMA12) <= 1e-12)
        }

        // 3. MACD(12, 26, 9): DIF = EMA(12) - EMA(26), DEA = EMA(DIF, 9), TDX MACD stick = (DIF - DEA) * 2
        let macd = Indicators.macd(bars, fast: 12, slow: 26, signal: 9)
        #expect(macd.count == bars.count)
        let ema26 = Indicators.ema(closes, period: 26)
        var refDEA = 0.0
        for i in 0..<closes.count {
            let expectedDIF = ema12[i] - ema26[i]
            refDEA = (i == 0) ? expectedDIF : ((2.0 * expectedDIF + 8.0 * refDEA) / 10.0)
            let expectedBar = (expectedDIF - refDEA) * 2.0
            #expect(abs(macd[i].dif - expectedDIF) <= 1e-12)
            #expect(abs(macd[i].dea - refDEA) <= 1e-12)
            #expect(abs(macd[i].histogram - expectedBar) <= 1e-12)
            #expect(abs(macd[i].rawSpread - (expectedDIF - refDEA)) <= 1e-12)
        }

        // 4. RSI(6) & RSI(14): TDX `SMA(MAX(C - LC, 0), N, 1) / SMA(ABS(C - LC), N, 1) * 100`
        let rsi6 = Indicators.rsi(bars, period: 6)
        #expect(rsi6.count == bars.count)
        #expect(rsi6[0] == nil)
        var refUp = max(0.0, closes[1] - closes[0])
        var refAbs = abs(closes[1] - closes[0])
        #expect(abs((rsi6[1] ?? -1) - ((refUp / refAbs) * 100.0)) <= 1e-12)
        for i in 2..<closes.count {
            let d = closes[i] - closes[i - 1]
            refUp = (max(0.0, d) + 5.0 * refUp) / 6.0
            refAbs = (abs(d) + 5.0 * refAbs) / 6.0
            let want = (refUp / refAbs) * 100.0
            #expect(abs((rsi6[i] ?? -1) - want) <= 1e-11)
        }
        // Edge behaviors: strictly rising -> 100, strictly falling -> 0, flat -> 50
        #expect(Indicators.rsi([10.0, 11.0, 12.0, 13.0], period: 6).dropFirst().allSatisfy { abs(($0 ?? 0) - 100.0) <= 1e-9 })
        #expect(Indicators.rsi([13.0, 12.0, 11.0, 10.0], period: 6).dropFirst().allSatisfy { abs($0 ?? 1) <= 1e-9 })
        #expect(Indicators.rsi([10.0, 10.0, 10.0], period: 6).dropFirst().allSatisfy { abs(($0 ?? 0) - 50.0) <= 1e-9 })

        // 5. KDJ(9, 3, 3): `RSV` over `max(0, i-8)...i`, `K` & `D` seeded at 50, `J = 3K - 2D`
        let kdj = Indicators.kdj(bars, period: 9, kSmooth: 3, dSmooth: 3)
        #expect(kdj.count == bars.count)
        var refK = 50.0
        var refD = 50.0
        for i in 0..<bars.count {
            let slice = bars[max(0, i - 8)...i]
            let hh = slice.map(\.high).max() ?? 0
            let ll = slice.map(\.low).min() ?? 0
            let rsv = hh == ll ? 50.0 : ((bars[i].close - ll) / (hh - ll)) * 100.0
            refK = (2.0 * refK + rsv) / 3.0
            refD = (2.0 * refD + refK) / 3.0
            let refJ = 3.0 * refK - 2.0 * refD
            #expect(abs(kdj[i].rsv - rsv) <= 1e-11)
            #expect(abs(kdj[i].k - refK) <= 1e-11)
            #expect(abs(kdj[i].d - refD) <= 1e-11)
            #expect(abs(kdj[i].j - refJ) <= 1e-11)
        }

        // 6. Bollinger Bands (20, 2): Futu population std-dev default (`/ N`) and TDX sample std-dev (`/ (N - 1)`)
        let bollPop = Indicators.bollinger(bars, period: 20, width: 2.0, useSampleStdDev: false)
        let bollTDX = Indicators.bollinger(bars, period: 20, width: 2.0, useSampleStdDev: true)
        #expect(bollPop[0..<19].allSatisfy { $0 == nil })
        if let lastPop = bollPop[29], let lastTDX = bollTDX[29] {
            let window = Array(closes[10...29])
            let mean = window.reduce(0.0, +) / 20.0
            let sumSq = window.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) }
            let sdPop = (sumSq / 20.0).squareRoot()
            let sdSample = (sumSq / 19.0).squareRoot()
            #expect(abs(lastPop.middle - mean) <= 1e-12)
            #expect(abs(lastPop.upper - (mean + 2.0 * sdPop)) <= 1e-12)
            #expect(abs(lastPop.lower - (mean - 2.0 * sdPop)) <= 1e-12)
            #expect(abs(lastTDX.upper - (mean + 2.0 * sdSample)) <= 1e-12)
        } else {
            Issue.record("Expected non-nil Bollinger Bands at index 29")
        }
    }

    // MARK: - 2. Black-Scholes, Implied Volatility Solver & OptionChainModel

    @Test("Black-Scholes put-call parity, IV solver, expiry classification, and OptionChain rules")
    func blackScholesAndOptionChainModel() throws {
        let spot = 184.35
        let strike = 185.0
        let T = BlackScholes.timeToExpiryYears(dte: 14, currentMinuteET: 832)
        let iv = 0.48
        let r = 0.04

        let call = BlackScholes.evaluate(spot: spot, strike: strike, timeToExpiryYears: T, volatility: iv, right: .call, riskFreeRate: r)
        let put = BlackScholes.evaluate(spot: spot, strike: strike, timeToExpiryYears: T, volatility: iv, right: .put, riskFreeRate: r)

        // Put-call parity: C - P = S - K * e^(-rT)
        let lhs = call.price - put.price
        let rhs = spot - strike * exp(-r * T)
        #expect(abs(lhs - rhs) <= 1e-6)
        #expect(abs((call.delta - put.delta) - 1.0) <= 1e-6)
        #expect(abs(call.gamma - put.gamma) <= 1e-9)
        #expect(abs(call.vega - put.vega) <= 1e-9)
        #expect(call.theta < 0 && put.theta <= 0)

        // Implied volatility solver recovers exact input sigma
        let solvedCallIV = BlackScholes.impliedVolatility(targetPrice: call.price, spot: spot, strike: strike, timeToExpiryYears: T, right: .call, riskFreeRate: r)
        let solvedPutIV = BlackScholes.impliedVolatility(targetPrice: put.price, spot: spot, strike: strike, timeToExpiryYears: T, right: .put, riskFreeRate: r)
        #expect(abs((solvedCallIV ?? 0) - iv) <= 1e-5)
        #expect(abs((solvedPutIV ?? 0) - iv) <= 1e-5)

        // Expiry classification & earnings spanning (`AVGO` earnings Dec 10 after close)
        let avgoEarnings = EarningsEstimate(dateLabel: "Dec 10 2026", shortLabel: "Dec 10", daysToEarnings: 6, timing: .afterClose)
        let dec11 = OptionExpirySummary.make(
            tradeDate: TradeDate(year: 2026, month: 12, day: 11),
            spot: 171.40,
            impliedVolatility: 0.42,
            earnings: avgoEarnings
        )
        let dec18 = OptionExpirySummary.make(
            tradeDate: TradeDate(year: 2026, month: 12, day: 18),
            spot: 171.40,
            impliedVolatility: 0.42,
            earnings: avgoEarnings
        )
        #expect(dec11.kind == .weekly && dec11.spansEarnings)
        #expect(dec18.kind == .monthly && dec18.expectedMove > dec11.expectedMove)

        // Index contracts (`SPX`) have no option chain; stock/ETF contracts build coherent 15..21-strike chains
        let spx = try Contract.index("SPX", proxyETFSymbol: "SPY")
        #expect(OptionChain.buildModelChain(for: spx, expiryDate: TradeDate(year: 2026, month: 12, day: 18), spot: 6_151.40, impliedVolatility: 0.14) == nil)

        let nvda = try Contract.stock("NVDA")
        let chainOpt = OptionChain.buildModelChain(
            for: nvda,
            expiryDate: TradeDate(year: 2026, month: 12, day: 18),
            spot: 184.35,
            impliedVolatility: 0.48,
            historicalIVs: [0.35, 0.40, 0.50, 0.65, 0.48],
            adjustedNonStandardStrikes: [167.5],
            omitOutermostStrikeGreeks: true
        )
        let chain = try #require(chainOpt)
        #expect((15...21).contains(chain.rows.count))
        #expect(chain.rows[chain.atmIndex].strike == 185.0)
        #expect(chain.ivRank == 43 && chain.ivRankBand == .mid)

        if let adjRow = chain.rows.first(where: { abs($0.strike - 167.5) < 1e-6 }) {
            #expect(adjRow.isAdjustedNonStandard)
            #expect(adjRow.call.impliedVolatility == nil)
            #expect(adjRow.call.missingGreeksReason == "Not offered by IBKR for this contract")
        }
        #expect(chain.rows.last?.call.missingGreeksReason == "IB has not computed this yet")

        // Penny-pilot increment (`SPY` -> 0.01 even above $3; `NVDA` >= $3 -> 0.05, < $3 -> 0.01)
        let atmCall = chain.rows[chain.atmIndex].call
        #expect(atmCall.priceIncrement(forUnderlyingSymbol: "NVDA") == 0.05)
        #expect(atmCall.priceIncrement(forUnderlyingSymbol: "SPY") == 0.01)

        // Responsive column dropping keeps Bid & Ask on narrow panes
        let narrowCols = OptionChain.fittingColumns(availableWidth: 260.0)
        #expect(narrowCols == [.bid, .ask])
        let wideCols = OptionChain.fittingColumns(availableWidth: 1_000.0)
        #expect(wideCols == OptionChainColumn.defaultColumns)
    }

    // MARK: - 3. Iron Condor, Covered Call, Multi-Leg Strategy Payoff & Payoff Sketch Geometry

    @Test("Iron condor, covered call (held vs new shares), canonical TSLA short put, and payoff sketch geometry")
    func multiLegStrategyPayoffAndBreakevens() throws {
        // 1. Iron Condor on NVDA (spot 184.35):
        // +1 175P @ 1.40, -1 180P @ 2.55, -1 190C @ 2.45, +1 195C @ 1.50 -> Net credit = 2.10 ($210)
        let ironCondorLegs: [StrategyLeg] = [
            .option(right: .put, strike: 175.0, quantity: 1, price: 1.40, bid: 1.38, ask: 1.42),
            .option(right: .put, strike: 180.0, quantity: -1, price: 2.55, bid: 2.52, ask: 2.58),
            .option(right: .call, strike: 190.0, quantity: -1, price: 2.45, bid: 2.42, ask: 2.48),
            .option(right: .call, strike: 195.0, quantity: 1, price: 1.50, bid: 1.48, ask: 1.52)
        ]
        let condor = StrategyCalculator.evaluate(legs: ironCondorLegs, spot: 184.35, iv: 0.48, dte: 14)
        #expect(condor.net == -210.0)
        #expect(condor.netPerUnit == -2.10)
        #expect(condor.netKind == .credit && condor.netLabel == "credit")
        #expect(!condor.unlimitedProfit && !condor.unlimitedLoss)
        #expect(condor.maxProfit == 210.0)
        #expect(condor.maxLoss == -290.0)
        #expect(condor.buyingPower == 290.0)
        #expect(condor.breakevens == [177.90, 192.10])
        // Narrow ±0.41σ wings at 48% IV have ~32% PoP; ±1σ template iron condor below has >50% PoP.
        #expect(condor.probabilityOfProfit > 0.25 && condor.probabilityOfProfit < 0.40)
        #expect(condor.warnings.isEmpty)

        // 2. Covered Call with 600 HELD NVDA shares (`isHeld: true`) vs Buy-Write with 100 NEW shares (`isHeld: false`)
        let coveredHeldLegs: [StrategyLeg] = [
            .stock(quantity: 600, price: 184.35, isHeld: true, symbol: "NVDA"),
            .option(right: .call, strike: 195.0, quantity: -6, price: 2.15, symbol: "NVDA")
        ]
        let coveredHeld = StrategyCalculator.evaluate(legs: coveredHeldLegs, spot: 184.35, iv: 0.48, dte: 14)
        #expect(coveredHeld.net == -1_290.0) // 600 held shares excluded from net cashflow
        #expect(coveredHeld.netKind == .credit)
        #expect(coveredHeld.buyingPower == 0.0) // Held shares require no new buying power
        #expect(!coveredHeld.unlimitedProfit && !coveredHeld.unlimitedLoss)
        #expect(coveredHeld.maxProfit == 7_680.0) // ((195 - 184.35) + 2.15) * 600
        #expect(coveredHeld.maxLoss == -109_320.0) // -(184.35 - 2.15) * 600 at S = 0
        #expect(coveredHeld.breakevens == [182.20]) // 184.35 - 2.15
        #expect(coveredHeld.theta > 0 && coveredHeld.delta > 0 && coveredHeld.delta < 600.0)
        #expect(coveredHeld.warnings.isEmpty)

        let buyWriteLegs: [StrategyLeg] = [
            .stock(quantity: 100, price: 184.35, isHeld: false, symbol: "NVDA"),
            .option(right: .call, strike: 195.0, quantity: -1, price: 2.15, symbol: "NVDA")
        ]
        let buyWrite = StrategyCalculator.evaluate(legs: buyWriteLegs, spot: 184.35, iv: 0.48, dte: 14)
        #expect(buyWrite.net == 18_220.0)
        #expect(buyWrite.netKind == .debit)
        #expect(buyWrite.buyingPower == 18_220.0)
        #expect(buyWrite.breakevens == [182.20])

        // 3. Canonical Held TSLA Dec 18 340 Put (`-2 @ 8.95`, canonical greeks)
        let tslaGreeks = OptionGreeks(impliedVolatility: 0.456, delta: -0.38, gamma: 0.012, theta: -0.29, vega: 0.31)
        let tslaShortPut = StrategyCalculator.evaluate(
            legs: [.option(right: .put, strike: 340.0, quantity: -2, price: 8.95, greeks: tslaGreeks, symbol: "TSLA")],
            spot: 346.77,
            iv: 0.456,
            dte: 14
        )
        #expect(tslaShortPut.net == -1_790.0 && tslaShortPut.netLabel == "credit")
        #expect(tslaShortPut.maxProfit == 1_790.0)
        #expect(tslaShortPut.maxLoss == -66_210.0)
        #expect(tslaShortPut.breakevens == [331.05])
        #expect(tslaShortPut.delta == 76.0 && tslaShortPut.theta == 58.0 && tslaShortPut.vega == -62.0)

        // 4. Naked Short ITM Call near expiry triggers all three verbatim warnings
        let nakedITMCall = StrategyCalculator.evaluate(
            legs: [.option(right: .call, strike: 180.0, quantity: -1, price: 6.50)],
            spot: 184.35,
            iv: 0.48,
            dte: 5
        )
        #expect(nakedITMCall.unlimitedLoss && nakedITMCall.maxLoss == nil)
        #expect(nakedITMCall.warnings.contains("Naked short call: the loss has no limit if the stock keeps rising."))
        #expect(nakedITMCall.warnings.contains("Short 180 call is in the money: early assignment is possible."))
        #expect(nakedITMCall.warnings.contains("Expires in 5 days: time decay and gamma are steep."))

        // 5. All 6 Strategy Templates + Leg Stacking/Offsetting
        let templates = StrategyCalculator.templates(
            symbol: "NVDA",
            spot: 184.35,
            iv: 0.48,
            dte: 14,
            heldShares: 600
        )
        #expect(templates.map(\.id) == StrategyTemplateId.allCases)
        let ccTpl = try #require(templates.first { $0.id == .coveredCall })
        #expect(ccTpl.legs[0].quantity == 600 && ccTpl.legs[0].isHeld && ccTpl.legs[1].quantity == -6)
        let icTpl = try #require(templates.first { $0.id == .ironCondor })
        let icTplStats = StrategyCalculator.evaluate(legs: icTpl.legs, spot: 184.35, iv: 0.48, dte: 14)
        #expect(icTplStats.breakevens.count == 2 && icTplStats.probabilityOfProfit > 0.50)

        var builtLegs: [StrategyLeg] = []
        let leg185C = StrategyLeg.option(right: .call, strike: 185.0, quantity: 1, price: 6.83, expiryId: "20261218")
        builtLegs = StrategyCalculator.addingLeg(leg185C, quantityDelta: 1, to: builtLegs)
        builtLegs = StrategyCalculator.addingLeg(leg185C, quantityDelta: 1, to: builtLegs)
        #expect(builtLegs.count == 1 && builtLegs[0].quantity == 2)
        builtLegs = StrategyCalculator.addingLeg(leg185C, quantityDelta: -2, to: builtLegs)
        #expect(builtLegs.isEmpty)

        // 6. Payoff Curve & Payoff Sketch Geometry (`KC.payoff` + tangent-zero immunity + Codable round-trip)
        let condorCurve = StrategyCalculator.payoff(
            legs: ironCondorLegs,
            spot: 184.35,
            iv: 0.48,
            dte: 14.0,
            lowPrice: 168.0,
            highPrice: 200.0,
            sampleCount: 81
        )
        #expect(condorCurve.count == 81)
        let payoffBox = ChartBox(x: 60, y: 500, width: 380, height: 190)
        let sketch = ChartGeometry.payoff(points: condorCurve, box: payoffBox)
        #expect(!sketch.expiry.isEmpty && !sketch.today.isEmpty)
        #expect(!sketch.profit.isEmpty && !sketch.loss.isEmpty)
        #expect(sketch.breakevens.count == 2)
        #expect(abs(sketch.breakevens[0].price - 177.90) <= 0.02)
        #expect(abs(sketch.breakevens[1].price - 192.10) <= 0.02)
        #expect(sketch.yTicks.allSatisfy { $0.value > 0 ? $0.label.hasPrefix("+") : ($0.value < 0 ? $0.label.hasPrefix("\u{2212}") : $0.label == "0") })
        let hover = sketch.readout(atX: sketch.x(forPrice: 184.35))
        #expect(abs(hover.price - 184.35) <= 1e-6 && abs(hover.atExpiry - 210.0) <= 0.1)

        // Touching zero without crossing sign is NOT a false breakeven (`KC-18`)
        let touchPoints = [
            PayoffPoint(price: 1, atExpiry: -5, today: 0),
            PayoffPoint(price: 2, atExpiry: 0, today: 0),
            PayoffPoint(price: 3, atExpiry: 5, today: 0),
            PayoffPoint(price: 4, atExpiry: 0, today: 0),
            PayoffPoint(price: 5, atExpiry: 5, today: 0)
        ]
        let touchSketch = ChartGeometry.payoff(points: touchPoints, box: payoffBox)
        #expect(touchSketch.breakevens.map(\.price) == [2.0])

        let encoded = try JSONEncoder().encode(condor)
        let decoded = try JSONDecoder().decode(StrategySummary.self, from: encoded)
        #expect(decoded == condor)
    }

    // MARK: - 4. Canonical Strike Steps, Half-Day Expiries, 0-DTE & Calendar Spreads, and Held-Share Buying Power

    @Test("DATA-KIT strike steps, half-day/holiday expiries, 0-DTE & calendar spreads, held-share buying power, and NaN indicator windows hold")
    func canonicalStrikeStepsHalfDayExpiriesZeroDTEAndStrategyEdgeCases() throws {
        // 1. DATA-KIT v1.1 `stepOf` strike step thresholds (`<25 -> 0.5`, `<250 -> 2.5`, `<800 -> 5`, `>=800 -> 10`)
        #expect(OptionChain.defaultStrikeStep(forSpot: 10.84) == 0.5)   // F
        #expect(OptionChain.defaultStrikeStep(forSpot: 25.71) == 2.5)   // PFE
        #expect(OptionChain.defaultStrikeStep(forSpot: 46.28) == 2.5)   // SMCI
        #expect(OptionChain.defaultStrikeStep(forSpot: 184.35) == 2.5)  // NVDA
        #expect(OptionChain.defaultStrikeStep(forSpot: 221.26) == 2.5)  // AAPL
        #expect(OptionChain.defaultStrikeStep(forSpot: 236.20) == 2.5)  // IWM
        #expect(OptionChain.defaultStrikeStep(forSpot: 346.77) == 5.0)  // TSLA
        #expect(OptionChain.defaultStrikeStep(forSpot: 602.78) == 5.0)  // META
        #expect(OptionChain.defaultStrikeStep(forSpot: 613.30) == 5.0)  // SPY
        #expect(OptionChain.defaultStrikeStep(forSpot: 928.10) == 10.0) // NFLX

        // 2. Holiday-shifted Thursday monthly expiry (Jun 18, 2026 ahead of Juneteenth) & half-day Dec 24, 2026 1:00 PM last trade
        let jun18 = TradeDate(year: 2026, month: 6, day: 18)
        #expect(OptionExpiryKind.classify(jun18) == .monthly)

        let christmasEve = TradeDate(year: 2026, month: 12, day: 24)
        let halfDayExp = OptionExpirySummary.make(
            tradeDate: christmasEve,
            referenceDate: christmasEve,
            spot: 184.35,
            impliedVolatility: 0.48,
            currentMinuteET: 720 // 12:00 PM ET (1 hour before 1:00 PM half-day close)
        )
        #expect(halfDayExp.lastTradeTimeLabel == "Last trade 1:00 PM ET")
        #expect(halfDayExp.expectedMove > 0.0)

        // 3. Compact `options.js` held/working keys (`"20261218C185"`), `DBL_MAX` sanitization, and BSM arbitrage upper-bound IV rejection
        let nvda = try Contract.stock("NVDA")
        let chain = try #require(
            OptionChain.buildModelChain(
                for: nvda,
                expiryDate: TradeDate(year: 2026, month: 12, day: 18),
                spot: 184.35,
                impliedVolatility: 0.48,
                heldQuantitiesByStrikeRight: ["20261218C185": 5, "20261218-P-180": -2],
                workingOrderKeys: ["20261218C190"]
            )
        )
        #expect(chain.quote(strike: 185.0, right: .call)?.heldQuantity == 5)
        #expect(chain.quote(strike: 180.0, right: .put)?.heldQuantity == -2)
        #expect(chain.quote(strike: 190.0, right: .call)?.hasWorkingOrder == true)

        let sentinelQuote = OptionChainQuote(
            bid: .greatestFiniteMagnitude,
            ask: .greatestFiniteMagnitude,
            mid: .greatestFiniteMagnitude,
            last: .greatestFiniteMagnitude,
            mark: .greatestFiniteMagnitude
        )
        #expect(sentinelQuote.bid == nil && sentinelQuote.ask == nil && sentinelQuote.mid == nil && sentinelQuote.last == nil && sentinelQuote.mark == nil)

        let T14 = BlackScholes.timeToExpiryYears(dte: 14, currentMinuteET: 832)
        #expect(BlackScholes.impliedVolatility(targetPrice: 185.0, spot: 184.35, strike: 185.0, timeToExpiryYears: T14, right: .call) == nil)
        #expect(BlackScholes.impliedVolatility(targetPrice: 340.0, spot: 346.77, strike: 340.0, timeToExpiryYears: T14, right: .put) == nil)

        // 4. `0 DTE` retains intraday time until 4:00 PM ET, and `14 DTE` Long Call template agrees with OptionChain.buildModelChain
        let tpls14 = StrategyCalculator.templates(symbol: "NVDA", spot: 184.35, iv: 0.48, dte: 14)
        let longCall14 = try #require(tpls14.first { $0.id == .longCall })
        #expect(longCall14.legs[0].price == chain.quote(strike: 185.0, right: .call)?.mid)

        let tpls0 = StrategyCalculator.templates(symbol: "NVDA", spot: 184.35, iv: 0.48, dte: 0, expiryId: "20261204")
        let straddle0 = try #require(tpls0.first { $0.id == .straddle })
        #expect((straddle0.legs[0].price ?? 0) > 0.20 && (straddle0.legs[1].price ?? 0) > 0.20)
        let stats0 = StrategyCalculator.evaluate(legs: straddle0.legs, spot: 184.35, iv: 0.48, dte: 0)
        #expect(stats0.gamma > 0.0 && stats0.theta < 0.0 && stats0.vega > 0.0)
        #expect(stats0.warnings.contains("Expires today: time decay and gamma are steep."))
        let curve0 = StrategyCalculator.payoff(legs: straddle0.legs, spot: 184.35, iv: 0.48, dte: 0, lowPrice: 180.0, highPrice: 190.0, sampleCount: 21)
        let atmSample0 = try #require(curve0.min { abs($0.price - 185.0) < abs($1.price - 185.0) })
        #expect((atmSample0.today ?? -1e9) > atmSample0.atExpiry)

        // 5. Calendar spread via distinct `expiryId`s (`leg.dte == nil`) preserves back-month extrinsic value at front-month expiry
        let calendarLegs: [StrategyLeg] = [
            .option(right: .call, strike: 185.0, quantity: -1, expiryId: "20261218"),
            .option(right: .call, strike: 185.0, quantity: 1, expiryId: "20270115")
        ]
        let calendarStats = StrategyCalculator.evaluate(legs: calendarLegs, spot: 184.35, iv: 0.48, dte: 14)
        #expect(calendarStats.net > 0.0 && (calendarStats.maxProfit ?? 0.0) > 0.0 && calendarStats.breakevens.count == 2)

        // 6. Held shares + uncovered short puts charge incremental cash-secured buying power; short stock + long calls + extra short call warns
        let coveredPlusShortPuts: [StrategyLeg] = [
            .stock(quantity: 100, price: 184.35, isHeld: true, symbol: "NVDA"),
            .option(right: .call, strike: 195.0, quantity: -1, price: 2.15, symbol: "NVDA"),
            .option(right: .put, strike: 180.0, quantity: -2, price: 2.55, symbol: "NVDA")
        ]
        let jadeStats = StrategyCalculator.evaluate(legs: coveredPlusShortPuts, spot: 184.35, iv: 0.48, dte: 14)
        #expect(jadeStats.buyingPower == 35_275.0) // 2 * 18,000 - (215 + 510)

        let shortStockExtraShortCall: [StrategyLeg] = [
            .stock(quantity: -200, price: 184.35),
            .option(right: .call, strike: 190.0, quantity: 2, price: 3.50),
            .option(right: .call, strike: 195.0, quantity: -1, price: 2.15)
        ]
        let uncoveredOverShortStock = StrategyCalculator.evaluate(legs: shortStockExtraShortCall, spot: 184.35, iv: 0.48, dte: 14)
        #expect(uncoveredOverShortStock.unlimitedLoss)
        #expect(uncoveredOverShortStock.warnings.contains("Naked short call: the loss has no limit if the stock keeps rising."))

        // 7. Adjusted 3-decimal strike ITM warning, non-100 option multiplier combo quote, empty payoff scale, and NaN MA/Bollinger windows
        let adjShortCall = StrategyCalculator.evaluate(
            legs: [.option(right: .call, strike: 182.125, quantity: -1, price: 5.20, bid: 5.10, ask: 5.30, multiplier: 150)],
            spot: 184.35,
            iv: 0.48,
            dte: 14
        )
        #expect(adjShortCall.warnings.contains("Short 182.125 call is in the money: early assignment is possible."))
        #expect(adjShortCall.net == -780.0 && adjShortCall.netPerUnit == -7.80 && adjShortCall.comboQuote.mid == -7.80)

        let emptySketch = ChartGeometry.payoff(points: [], box: ChartBox(x: 40, y: 50, width: 300, height: 150))
        #expect(emptySketch.x(forPrice: 100.0) == 40.0)

        let maWithNaN = Indicators.ma([100.0, .nan, 102.0, 104.0], period: 2)
        #expect(maWithNaN[0] == nil && maWithNaN[1] == nil && maWithNaN[2] == nil && maWithNaN[3] == 103.0)
        let bollWithNaN = Indicators.bollinger([100.0, .nan, 102.0, 104.0], period: 2)
        #expect(bollWithNaN[1] == nil && bollWithNaN[2] == nil && bollWithNaN[3] != nil)
    }

    // MARK: - Names of Strategies (N20)

    private static func leg(_ side: OrderSide, _ strike: Double, _ right: OptionRight, ratio: Int = 1, expiry: String = "20261211") throws -> ComboOrderLeg {
        try ComboOrderLeg(conId: 1, ratio: ratio, side: side, contract: .option(underlying: "NVDA", expiry: expiry, strike: strike, right: right))
    }

    @Test("N20: the legs of an order say which strategy it is, in any order and size; anything else has no name")
    func strategiesByTheirLegs() throws {
        let shares = try ComboOrderLeg(conId: 2, ratio: 100, side: .buy, contract: .stock("NVDA"))
        func name(_ legs: ComboOrderLeg...) -> StrategyTemplateId? {
            let there = StrategyTemplateId.recognized(in: legs), back = StrategyTemplateId.recognized(in: legs.reversed())
            #expect(there == back)
            return there
        }
        #expect(try name(Self.leg(.buy, 185, .call), Self.leg(.buy, 185, .put)) == .straddle)
        #expect(try name(Self.leg(.buy, 185, .call), Self.leg(.sell, 190, .call)) == .bullCallSpread)
        #expect(try name(
            Self.leg(.buy, 170, .put), Self.leg(.sell, 175, .put), Self.leg(.sell, 195, .call), Self.leg(.buy, 200, .call)
        ) == .ironCondor)
        #expect(try name(shares, Self.leg(.sell, 195, .call)) == .coveredCall)
        #expect(try name(shares, Self.leg(.buy, 175, .put)) == .protectivePut)

        #expect(try name(Self.leg(.sell, 185, .call), Self.leg(.sell, 185, .put)) == nil, "A sold straddle is no Straddle.")
        #expect(try name(Self.leg(.buy, 185, .call), Self.leg(.buy, 180, .put)) == nil)
        #expect(try name(Self.leg(.sell, 185, .call), Self.leg(.buy, 190, .call)) == nil)
        #expect(try name(Self.leg(.buy, 185, .call, ratio: 2), Self.leg(.sell, 190, .call)) == nil)
        #expect(try name(Self.leg(.buy, 185, .call), Self.leg(.sell, 190, .call, expiry: "20261218")) == nil)
        #expect(StrategyTemplateId.recognized(in: []) == nil)
    }
}

@Suite("G02: templates stand on the strikes an expiry has")
struct TemplateStrikeTests {
    private func strikes(_ id: StrategyTemplateId, spot: Double, iv: Double, listed: [Double]) -> [Double] {
        StrategyCalculator.templates(
            symbol: "NVDA", spot: spot, iv: iv, dte: 42, currentMinuteET: 832, expiryId: "20270115", strikeStep: 1, strikes: listed
        ).first { $0.id == id }?.legs.compactMap(\.strike) ?? []
    }

    @Test("With dollar strikes the short legs reach the expected move, not eight dollars from the price")
    func reachesTheMove() {
        // The expected move is about 30 dollars.
        let listed = (100...264).map(Double.init)
        let condor = strikes(.ironCondor, spot: 184.35, iv: 0.48, listed: listed)
        #expect(condor == [152, 154, 214, 216])
        #expect(strikes(.straddle, spot: 184.35, iv: 0.48, listed: listed) == [184, 184])
        #expect(strikes(.bullCallSpread, spot: 184.35, iv: 0.48, listed: listed) == [184, 186])
    }

    @Test("Where the steps grow wider a wing is two listed strikes further out")
    func unevenSteps() {
        let listed = (170...200).map(Double.init) + [160, 165, 205, 210, 220, 230, 240, 150, 140, 130]
        let condor = strikes(.ironCondor, spot: 184.35, iv: 0.48, listed: listed.sorted())
        #expect(condor == [130, 150, 210, 230])
        #expect(condor.allSatisfy(listed.contains))
    }

    @Test("Too few strikes leave two legs on one of them")
    func tooFew() {
        let condor = strikes(.ironCondor, spot: 184.35, iv: 0.48, listed: [180, 185, 190])
        #expect(Set(condor).count < 4)
        #expect(strikes(.ironCondor, spot: 184.35, iv: 0.48, listed: [185]).allSatisfy { $0 == 185 })
    }
}
