import Foundation
import Testing
@testable import KeelDomain
import KeelTestSupport

@Suite("KeelDomain T06 — Alert Engine, 33-Kind Catalog, Humane Repeat Rules, and 5-Day Preview Backtester")
struct AlertEngineTests {

    // MARK: - Canonical `ALERTS2.md` / `DATA-KIT` v1.1 (`DU0000000`) Fixtures

    private struct CanonicalAlertFixture {
        let nvdaContract: Contract
        let nvdaQuote: Quote
        let nvdaPosition: Position
        let nvdaStopOrder: Order
        let tslaContract: Contract
        let tslaQuote: Quote
        let tslaPutContract: Contract
        let tslaPutQuote: Quote
        let tslaPutPosition: Position
        let spxIndexContract: Contract
        let account: AccountFigures
        let dailyBars: [Bar]
        let tenDayFiveMinuteBars: [Bar]
        let todayOneMinuteBars: [Bar]
        let tenTradingDates: [TradeDate]
    }

    private func makeCanonicalFixture() throws -> CanonicalAlertFixture {
        let account = try AccountFigures(
            accountId: "DU0000000",
            mode: .paper,
            currency: "USD",
            netLiquidation: 248_840.30,
            dayPnL: 5_640.20,
            unrealizedPnL: 27_074.20,
            realizedPnL: 412.60,
            excessLiquidity: 122_059.00,
            buyingPower: 382_250.00,
            initialMargin: 153_278.00,
            maintenanceMargin: 126_782.00,
            cash: -237_295.70,
            stockMarketValue: 487_926.20,
            optionMarketValue: -1_790.00,
            equityWithLoan: 248_840.50,
            availableFunds: 95_562.50,
            leverage: 1.97,
            accruedDividends: 42.18,
            accruedInterest: -42.38,
            sma: 96_410.00,
            cushion: 0.49,
            dayTradesRemaining: 3,
            dayTradesRemainingWindow: [3, 3, 3, 3]
        )

        let nvdaContract = try Contract.stock("NVDA", conId: 4_815_747, name: "NVIDIA Corp", primaryExchange: "NASDAQ")
        let nvdaQuote = Quote(
            symbol: "NVDA",
            last: 184.35,
            bid: 184.35,
            ask: 184.36,
            bidSize: 3_200,
            askSize: 4_000,
            open: 180.40,
            high: 185.83,
            low: 180.33,
            previousClose: 178.39,
            vwap: 182.75,
            volume: 112_500_000,
            averageVolume: 182_400_000,
            isHalted: false,
            feedKind: .live
        )
        let nvdaPosition = try Position(
            id: "NVDA",
            accountId: "DU0000000",
            contract: nvdaContract,
            quantity: 600,
            averagePrice: 176.20,
            marketPrice: 184.35,
            previousClose: 178.39
        )
        let nvdaStopOrder = try Order(
            id: "o1",
            orderId: 4_021,
            accountId: "DU0000000",
            contract: nvdaContract,
            side: .sell,
            orderType: "STP",
            totalQuantity: 600,
            auxPrice: 172.00,
            tif: .gtc,
            status: .preSubmitted
        )

        let tslaContract = try Contract.stock("TSLA", conId: 76_792_991, name: "Tesla Inc", primaryExchange: "NASDAQ")
        let tslaQuote = Quote(
            symbol: "TSLA",
            last: 346.77,
            bid: 346.75,
            ask: 346.80,
            bidSize: 800,
            askSize: 900,
            open: 345.90,
            high: 349.10,
            low: 344.20,
            previousClose: 347.99,
            vwap: 346.50,
            volume: 42_000_000,
            averageVolume: 96_300_000,
            feedKind: .live
        )
        let tslaPutContract = try Contract.option(
            underlying: "TSLA",
            expiry: "20261218",
            strike: 340,
            right: .put,
            multiplier: 100
        )
        let tslaPutGreeks = OptionGreeks(
            impliedVolatility: 0.45,
            delta: -0.38,
            gamma: 0.012,
            theta: -0.29,
            vega: 0.31,
            optionPrice: 8.95,
            underlyingPrice: 346.77
        )
        let tslaPutQuote = Quote(
            symbol: "TSLA",
            last: 8.95,
            bid: 8.86,
            ask: 9.04,
            bidSize: 40,
            askSize: 55,
            previousClose: 8.85,
            markPrice: 8.95,
            volume: 1_850,
            greeks: tslaPutGreeks,
            feedKind: .live
        )
        let tslaPutPosition = try Position(
            id: "TSLA-P340",
            accountId: "DU0000000",
            contract: tslaPutContract,
            quantity: -2,
            averagePrice: 9.80,
            marketPrice: 8.95,
            previousClose: 8.85,
            greeks: tslaPutGreeks
        )

        let spxIndexContract = try Contract(
            conId: 416_904,
            symbol: "SPX",
            name: "S&P 500 Index",
            kind: .index,
            exchange: "CBOE"
        )

        // Build 60 daily bars ending on canonical trade date Fri Dec 4 2026 with ~1.83% average daily move
        // and prior 19 closes averaging ~180.64 (< 184.35 so MA/EMA default direction is "down").
        let schedule = SessionSchedule.usEquities
        var tradingDays: [TradeDate] = []
        var cursor = TradeDate.canonicalMockToday
        while tradingDays.count < 60 {
            if schedule.isTradingDay(cursor) {
                tradingDays.append(cursor)
            }
            cursor = cursor.addingCalendarDays(-1)
        }
        tradingDays.reverse()

        var dailyBars: [Bar] = []
        var runningClose = 172.00
        for (idx, td) in tradingDays.enumerated() {
            let close: Double
            if idx == tradingDays.count - 1 {
                close = 184.35
            } else if idx == tradingDays.count - 2 {
                close = 178.39
            } else {
                let sign = idx.isMultiple(of: 2) ? 1.0 : -1.0
                runningClose = max(150.0, runningClose * (1.0 + sign * 0.0183))
                // Pin the 19 prior closes near ~180.64 with ~1.83% 20-day average daily move (ALERTS2.md §Defaults)
                if idx >= tradingDays.count - 20 {
                    close = 180.64 + sign * 1.50
                } else {
                    close = (runningClose * 100.0).rounded() / 100.0
                }
            }
            dailyBars.append(
                Bar(
                    timestamp: td.easternDate(hour: 16, minute: 0),
                    open: close - 0.80,
                    high: close + 1.50,
                    low: close - 1.50,
                    close: close,
                    volume: 180_000_000,
                    interval: .day1,
                    session: SessionKind.regular.rawValue
                )
            )
        }

        // Build 10 trading days of 5-minute bars (5 warmup + 5 display: Nov 30 .. Dec 4 2026)
        // with largest 5-minute move ~1.79% (so fastMove smart default floors to 1.5%).
        let tenTradingDates = Array(tradingDays.suffix(10))
        var fiveMinBars: [Bar] = []
        for (dIdx, td) in tenTradingDates.enumerated() {
            let regClose = schedule.regularCloseMinute(on: td) ?? 960
            // Include pre-market (540..565), regular (570..<regClose), and after-hours (regClose..<regClose+30)
            var minutes: [Int] = [540, 545, 550, 555, 560, 565]
            var m = 570
            while m < min(regClose, 690) {
                minutes.append(m)
                m += 5
            }
            minutes.append(regClose)
            minutes.append(regClose + 5)

            var px = 178.50 + Double(dIdx % 3) * 1.10
            for (mIdx, minute) in minutes.enumerated() {
                let sess: SessionKind = minute < 570 ? .pre : (minute < regClose ? .regular : .after)
                let wave = sin(Double(dIdx * 17 + mIdx) * 0.45) * 1.60
                let postSurgeOffset = (dIdx == 7 && mIdx > 10) ? (px - (180.20 + wave)) * 0.75 : 0.0
                var nextPx = ((180.20 + wave + postSurgeOffset) * 100.0).rounded() / 100.0
                // Inject one 1.79% 5-minute surge on display day 7 so fastMove default floors 1.79% -> 1.5%.
                if dIdx == 7 && mIdx == 10 {
                    nextPx = ((px * 1.0179) * 100.0).rounded() / 100.0
                }
                let hi = max(px, nextPx) + 0.45
                let lo = min(px, nextPx) - 0.45
                let vol = (dIdx == 9 && mIdx == 8) ? 18_000_000 : 6_500_000
                fiveMinBars.append(
                    Bar(
                        timestamp: td.easternDate(minuteOfDay: minute),
                        open: px,
                        high: (hi * 100.0).rounded() / 100.0,
                        low: (lo * 100.0).rounded() / 100.0,
                        close: nextPx,
                        volume: vol,
                        vwap: (px + nextPx) / 2.0,
                        interval: .minute5,
                        session: sess.rawValue
                    )
                )
                px = nextPx
            }
        }

        // Build today's 1-minute bars with a 3-minute > 1.5% burst around 10:05–10:07 AM ET.
        let today = TradeDate.canonicalMockToday
        var oneMinBars: [Bar] = []
        let oneMinPrices: [Double] = [
            181.00, 181.05, 181.10, 180.95, 181.00,
            181.80, 182.90, 184.10, 183.90, 183.85
        ]
        for i in 0..<(oneMinPrices.count - 1) {
            let o = oneMinPrices[i]
            let c = oneMinPrices[i + 1]
            oneMinBars.append(
                Bar(
                    timestamp: today.easternDate(minuteOfDay: 600 + i),
                    open: o,
                    high: max(o, c) + 0.05,
                    low: min(o, c) - 0.05,
                    close: c,
                    volume: 1_200_000,
                    interval: .minute1,
                    session: SessionKind.regular.rawValue
                )
            )
        }

        return CanonicalAlertFixture(
            nvdaContract: nvdaContract,
            nvdaQuote: nvdaQuote,
            nvdaPosition: nvdaPosition,
            nvdaStopOrder: nvdaStopOrder,
            tslaContract: tslaContract,
            tslaQuote: tslaQuote,
            tslaPutContract: tslaPutContract,
            tslaPutQuote: tslaPutQuote,
            tslaPutPosition: tslaPutPosition,
            spxIndexContract: spxIndexContract,
            account: account,
            dailyBars: dailyBars,
            tenDayFiveMinuteBars: fiveMinBars,
            todayOneMinuteBars: oneMinBars,
            tenTradingDates: tenTradingDates
        )
    }

    // MARK: - 1. 33-Cell / 44-Kind Catalog, Subject Filtering, Inline Tokens & Smart Defaults

    @Test("All 33 ALERTS2.md grid cells (44 selectable kinds) filter by subject, enforce index setting, and compute exact smart defaults")
    func catalogSubjectGroupsSmartDefaultsAndInlineTokens() throws {
        let fx = try makeCanonicalFixture()
        let catalog = AlertKindCatalog.shared

        // 44 selectable buttons paired into exact 33 ALERTS2.md grid cells across 9 groups.
        #expect(catalog.specs.count == 44)
        #expect(AlertKindId.allCases.count == 44)
        #expect(AlertGroupId.allCases.count == 9)
        #expect(catalog.allCells.count == 33)

        // Index subjects are rejected by default (ANSWERS.md Q2 & Q5) and permitted only when the setting is enabled.
        #expect(throws: DomainScopeError.indexCannotCarryAlert(symbol: "SPX")) {
            _ = try AlertSubject.forContract(fx.spxIndexContract, allowIndex: false)
        }
        let allowedIndexSubject = try AlertSubject.forContract(fx.spxIndexContract, allowIndex: true)
        #expect(throws: DomainScopeError.indexCannotCarryAlert(symbol: "SPX")) {
            _ = try AlertRule(
                id: "idx-blocked",
                subject: allowedIndexSubject,
                condition: .priceAbove(6_200),
                allowIndexAlerts: false
            )
        }
        let enabledIndexRule = try AlertRule(
            id: "idx-allowed",
            subject: allowedIndexSubject,
            condition: .priceAbove(6_200),
            allowIndexAlerts: true
        )
        #expect(enabledIndexRule.subject.underlyingSymbol == "SPX")

        // Subject group ordering (ALERTS2.md §As built & alertwin.js groupsFor):
        let symSubject = try AlertSubject.forContract(fx.nvdaContract)
        let posSubject = AlertSubject.forPosition(fx.nvdaPosition)
        let optSubject = AlertSubject.forPosition(fx.tslaPutPosition)
        let acctSubject = AlertSubject.account

        #expect(catalog.groups(for: symSubject) == [.price, .today, .fastMove, .volume, .indicators, .events])
        #expect(catalog.groups(for: posSubject) == [.myPosition, .price, .today, .fastMove, .volume, .indicators, .events])
        #expect(catalog.groups(for: optSubject) == [.option, .price, .today, .fastMove, .volume, .indicators, .events])
        #expect(catalog.groups(for: acctSubject) == [.account, .events])

        let acctSpecs = catalog.specs(for: acctSubject)
        #expect(acctSpecs.map(\.id) == [.accountDayPnLAbove, .accountDayPnLBelow, .marginCushionBelow, .reminderAtTime])
        #expect(catalog.grid(for: acctSubject).map(\.title) == ["Account", "At a Time"])

        // Canonical NVDA smart defaults (ALERTS2.md §Sentences & §Defaults):
        let nvdaCtx = AlertSubjectContext(
            subject: posSubject,
            quote: fx.nvdaQuote,
            position: fx.nvdaPosition,
            workingStopPrice: 172.00,
            account: fx.account,
            dailyBars: fx.dailyBars,
            fiveMinuteBars: fx.tenDayFiveMinuteBars,
            oneMinuteBars: fx.todayOneMinuteBars
        )

        #expect(catalog.defaultParameters(for: .risesAbove, context: nvdaCtx).number(for: .value) == 190.00)
        #expect(catalog.defaultParameters(for: .fallsBelow, context: nvdaCtx).number(for: .value) == 180.00)
        #expect(catalog.defaultParameters(for: .bidRisesAbove, context: nvdaCtx).number(for: .value) == 190.00)
        #expect(catalog.defaultParameters(for: .askFallsBelow, context: nvdaCtx).number(for: .value) == 180.00)

        let rangeDef = catalog.defaultParameters(for: .entersRange, context: nvdaCtx)
        #expect(rangeDef.number(for: .low) == 179.00)
        #expect(rangeDef.number(for: .high) == 181.00)

        #expect(catalog.defaultParameters(for: .upMoreThanPct, context: nvdaCtx).number(for: .value) == 5.0)
        #expect(catalog.defaultParameters(for: .downMoreThanPct, context: nvdaCtx).number(for: .value) == 5.0)
        #expect(catalog.defaultParameters(for: .fastRise, context: nvdaCtx).number(for: .value) == 1.5)
        #expect(catalog.defaultParameters(for: .fastRise, context: nvdaCtx).int(for: .windowMinutes) == 5)
        #expect(catalog.defaultParameters(for: .pullbackFromHigh, context: nvdaCtx).number(for: .value) == 2.0)
        #expect(catalog.defaultParameters(for: .volumeAbove, context: nvdaCtx).number(for: .value) == 180_000_000)
        #expect(catalog.defaultParameters(for: .usualFiveMinVolume, context: nvdaCtx).number(for: .value) == 2.0)
        #expect(catalog.defaultParameters(for: .turnoverAbove, context: nvdaCtx).number(for: .value) == 35_000_000_000)
        #expect(catalog.defaultParameters(for: .bidSizeAbove, context: nvdaCtx).number(for: .value) == 20_000)
        #expect(catalog.defaultParameters(for: .askSizeAbove, context: nvdaCtx).number(for: .value) == 20_000)
        #expect(catalog.defaultParameters(for: .movingAverage, context: nvdaCtx).choice(for: .direction) == "down")
        #expect(catalog.defaultParameters(for: .movingAverage, context: nvdaCtx).int(for: .period) == 20)
        #expect(catalog.defaultParameters(for: .rsi, context: nvdaCtx).number(for: .value) == 70.0)
        #expect(catalog.defaultParameters(for: .rsi, context: nvdaCtx).choice(for: .interval) == "1h")

        // My NVDA Position defaults (600 @ 176.20, last 184.35 -> P&L +$8,000 / +$2,000, loses $3,000 today, stop 1%):
        #expect(catalog.defaultParameters(for: .positionPnLAbove, context: nvdaCtx).number(for: .value) == 8_000)
        #expect(catalog.defaultParameters(for: .positionPnLBelow, context: nvdaCtx).number(for: .value) == 2_000)
        #expect(catalog.defaultParameters(for: .nearMyStop, context: nvdaCtx).number(for: .value) == 1.0)
        #expect(catalog.defaultParameters(for: .losesMoreThanToday, context: nvdaCtx).number(for: .value) == 3_000)

        // Canonical TSLA Dec 18 340 P smart defaults (ALERTS2.md §Sentences & §Defaults):
        let tslaOptCtx = AlertSubjectContext(
            subject: optSubject,
            quote: fx.tslaQuote,
            optionQuote: fx.tslaPutQuote,
            position: fx.tslaPutPosition,
            optionDaysToExpiry: 14,
            optionExpiryLabel: "Dec 18"
        )
        #expect(tslaOptCtx.optionBreakevenPrice == 330.20)
        #expect(catalog.defaultParameters(for: .stockNearStrike, context: tslaOptCtx).number(for: .value) == 1.0)
        #expect(catalog.defaultParameters(for: .deltaBeyond, context: tslaOptCtx).number(for: .value) == -0.50)
        #expect(catalog.defaultParameters(for: .impliedVolAbove, context: tslaOptCtx).number(for: .value) == 50.0)
        #expect(catalog.defaultParameters(for: .impliedVolBelow, context: tslaOptCtx).number(for: .value) == 40.0)
        #expect(catalog.defaultParameters(for: .daysBeforeExpiry, context: tslaOptCtx).number(for: .value) == 7.0)
        #expect(catalog.defaultParameters(for: .optionPriceAbove, context: tslaOptCtx).number(for: .value) == 19.60)
        #expect(catalog.defaultParameters(for: .optionPriceBelow, context: tslaOptCtx).number(for: .value) == 4.90)

        // Canonical DU0000000 Account defaults (+$10,000, −$2,500, cushion 30%):
        let acctCtx = AlertSubjectContext(subject: acctSubject, account: fx.account)
        #expect(catalog.defaultParameters(for: .accountDayPnLAbove, context: acctCtx).number(for: .value) == 10_000)
        #expect(catalog.defaultParameters(for: .accountDayPnLBelow, context: acctCtx).number(for: .value) == -2_500)
        #expect(catalog.defaultParameters(for: .marginCushionBelow, context: acctCtx).number(for: .value) == 30.0)

        // Disabled reasons when no stop order or no news subscription:
        let noStopNoNewsCtx = AlertSubjectContext(
            subject: posSubject,
            quote: fx.nvdaQuote,
            position: fx.nvdaPosition,
            workingStopPrice: nil,
            newsProviders: []
        )
        #expect(catalog.disabledReason(for: .nearMyStop, context: noStopNoNewsCtx) == "No working stop order on NVDA.")
        #expect(catalog.disabledReason(for: .newHeadline, context: noStopNoNewsCtx) == "No news subscription in IB for headlines.")

        // Inline token parsing, formatting, stepping, Shift 10x stepping, and RSI 70 <-> 30 smart toggle:
        let turnField = try #require(catalog.spec(for: .turnoverAbove).fields[.value])
        #expect(turnField.parseNumber("$35B") == 35_000_000_000)
        #expect(turnField.formatNumber(35_000_000_000) == "$35B")

        let volField = try #require(catalog.spec(for: .volumeAbove).fields[.value])
        // ALERTS-1 (A90): what is shown is what is watched, and the step follows the number.
        for (value, text) in [(1_500_000.0, "1.5M"), (1_234_000, "1.234M"), (1_234_567, "1,234,567"), (800_000, "800,000")] {
            #expect(volField.formatNumber(value) == text)
            #expect(volField.parseNumber(text) == value)
        }
        #expect(turnField.formatNumber(35_250_000_000) == "$35.25B")
        #expect(volField.stepNumber(180_000_000, direction: 1) == 190_000_000)
        #expect(volField.stepNumber(800_000, direction: 1) == 810_000)
        #expect(volField.stepNumber(1, direction: -1) == 1)
        #expect(turnField.stepNumber(35_000_000_000, direction: -1) == 34_000_000_000)
        #expect(turnField.stepNumber(9_600_000, direction: 1) == 9_700_000)
        let small = AlertSubjectContext(
            subject: .symbol(try Contract.stock("SMAL")), quote: Quote(symbol: "SMAL", last: 12, averageVolume: 800_000)
        )
        #expect(catalog.defaultParameters(for: .volumeAbove, context: small).number(for: .value) == 800_000)
        #expect(catalog.defaultParameters(for: .turnoverAbove, context: small).number(for: .value) == 9_600_000)
        let none = AlertSubjectContext(subject: small.subject, quote: Quote(symbol: "SMAL", last: 12, averageVolume: 0))
        #expect(catalog.defaultParameters(for: .volumeAbove, context: none).number(for: .value) == nil)
        #expect(volField.parseNumber("180M") == 180_000_000)
        #expect(volField.formatNumber(180_000_000) == "180M")

        let pnlField = try #require(catalog.spec(for: .accountDayPnLBelow).fields[.value])
        #expect(pnlField.parseNumber("\u{2212}$2,500") == -2_500)
        #expect(pnlField.formatNumber(-2_500) == "\u{2212}$2,500")

        let expiryField = try #require(catalog.spec(for: .daysBeforeExpiry).fields[.value])
        #expect(expiryField.parseNumber("7 days") == 7)
        #expect(expiryField.parseNumber("0 days") == nil)
        #expect(expiryField.parseNumber("65 days") == nil)

        let priceField = try #require(catalog.spec(for: .risesAbove).fields[.value])
        #expect(priceField.stepNumber(190.00, direction: 1, tenSteps: false) == 190.05)
        #expect(priceField.stepNumber(190.00, direction: -1, tenSteps: true) == 189.50)

        let rsiCond = catalog.makeDefaultCondition(for: .rsi, context: nvdaCtx)
        #expect(rsiCond.parameters.number(for: .value) == 70)
        let flippedRSI = rsiCond.updatingParameter(.direction, to: .choice("down"))
        #expect(flippedRSI.parameters.number(for: .value) == 30)

        // One-gesture chart right-click "Alert at <price>" 0.05 snapping & side detection:
        let aboveGesture = AlertCondition.instantChartAlert(pointerPrice: 185.024, currentLast: 184.35)
        #expect(aboveGesture.kind == .risesAbove)
        #expect(aboveGesture.parameters.number(for: .value) == 185.00)
        let belowGesture = AlertCondition.instantChartAlert(pointerPrice: 182.126, currentLast: 184.35)
        #expect(belowGesture.kind == .fallsBelow)
        #expect(belowGesture.parameters.number(for: .value) == 182.15)

        // Verify every single AlertKindId renders non-empty sentence tokens and summary text without NaN.
        for kind in AlertKindId.allCases {
            let ctx: AlertSubjectContext
            switch catalog.spec(for: kind).group {
            case .option:
                ctx = tslaOptCtx
            case .account:
                ctx = acctCtx
            default:
                ctx = nvdaCtx
            }
            let defaults = catalog.defaultParameters(for: kind, context: ctx)
            let tokens = catalog.sentenceTokens(for: kind, parameters: defaults, context: ctx)
            let summary = catalog.summaryText(for: kind, parameters: defaults, context: ctx)
            #expect(!tokens.isEmpty)
            #expect(!summary.isEmpty)
            #expect(!summary.contains("NaN"))
        }
    }

    // MARK: - 2. 5-Trading-Day 1-Hour / 5-Minute Preview Backtester & Indicator Warmup

    @Test("5-day 1h preview backtester aggregates half-hour 1h bars, warms indicators over 10 days, and counts Only Once / Once a Day / Every Time")
    func fiveDayPreviewBacktesterAndIndicatorWarmup() throws {
        let fx = try makeCanonicalFixture()
        let catalog = AlertKindCatalog.shared
        let posSubject = AlertSubject.forPosition(fx.nvdaPosition)
        let ctx = AlertSubjectContext(
            subject: posSubject,
            quote: fx.nvdaQuote,
            position: fx.nvdaPosition,
            workingStopPrice: 172.00,
            account: fx.account,
            dailyBars: fx.dailyBars,
            fiveMinuteBars: fx.tenDayFiveMinuteBars,
            oneMinuteBars: fx.todayOneMinuteBars
        )

        let dataset = AlertPreviewDataset(
            symbol: "NVDA",
            hours: .preMarketToAfterHours,
            fiveMinuteBars: fx.tenDayFiveMinuteBars,
            todayOneMinuteBars: fx.todayOneMinuteBars,
            dailyBars: fx.dailyBars,
            currentQuotePreviousClose: fx.nvdaQuote.previousClose,
            currentTradeDate: .canonicalMockToday
        )
        #expect(dataset.allTradeDates.count == 10)
        #expect(dataset.displayedTradeDates.count == 5)
        #expect(!dataset.displayedOneHourBars.isEmpty)

        // Falls Below 180.00 crosses multiple times across the 5 displayed trading days:
        let fallsCond = AlertCondition.priceBelow(180.00)
        let pvEvery = AlertPreviewBacktester.evaluate(
            condition: fallsCond,
            repeatRule: .everyTime,
            hours: .preMarketToAfterHours,
            context: ctx,
            dataset: dataset
        )
        let counts = try #require(pvEvery.counts)
        #expect(pvEvery.hasCount)
        #expect(counts.onlyOnce == 1)
        #expect(counts.onceADay >= 1 && counts.onceADay <= 5)
        #expect(counts.everyTime >= counts.onceADay)
        #expect(pvEvery.horizontalLevelPrice == 180.00)
        #expect(pvEvery.wouldHaveSoundedText.hasPrefix("Would have sounded "))

        // Switching to Only Once marks strictly 1 dot as sounding and the rest as quiet rings:
        let pvOnce = AlertPreviewBacktester.evaluate(
            condition: fallsCond,
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            context: ctx,
            dataset: dataset
        )
        #expect(pvOnce.events.filter(\.soundsUnderSelectedRule).count == 1)
        #expect(pvOnce.events.filter({ !$0.soundsUnderSelectedRule }).count == pvOnce.events.count - 1)
        if let quietMark = pvOnce.events.first(where: { !$0.soundsUnderSelectedRule }) {
            #expect(quietMark.tooltip.contains("true, but the Repeat rule keeps it quiet"))
        }

        // Unreachable level produces 0 / 0 / 0 and "It would not have sounded."
        let unreachable = AlertPreviewBacktester.evaluate(
            condition: .priceAbove(250.00),
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            context: ctx,
            dataset: dataset
        )
        #expect(unreachable.counts == AlertPreviewCounts(onlyOnce: 0, onceADay: 0, everyTime: 0))
        #expect(unreachable.wouldHaveSoundedText == "It would not have sounded.")

        // Enters a Range produces a shaded range zone and counts entries:
        let rangeCond = catalog.makeDefaultCondition(for: .entersRange, context: ctx)
        let pvRange = AlertPreviewBacktester.evaluate(
            condition: rangeCond,
            repeatRule: .everyTime,
            hours: .preMarketToAfterHours,
            context: ctx,
            dataset: dataset
        )
        #expect(pvRange.hasCount)
        #expect(pvRange.rangeZoneLow == 179.00)
        #expect(pvRange.rangeZoneHigh == 181.00)
        #expect((pvRange.counts?.everyTime ?? 0) >= 1)

        // 3-minute Fast Move uses today's 1-minute bars and sets spanLabel == "Today":
        let fast3m = AlertCondition(
            kind: .fastRise,
            parameters: [.value: .number(1.5), .windowMinutes: .choice("3")]
        )
        let pvFast3m = AlertPreviewBacktester.evaluate(
            condition: fast3m,
            repeatRule: .everyTime,
            hours: .preMarketToAfterHours,
            context: ctx,
            dataset: dataset
        )
        #expect(pvFast3m.isTodayOnlySpan)
        #expect(pvFast3m.spanLabel == "Today")
        #expect(pvFast3m.quietMinutes == 3)
        #expect((pvFast3m.counts?.onlyOnce ?? 0) == 1)

        // Indicators warmup & T04 `Indicators` parity (ANSWERS.md):
        // MA 20 & Bollinger 20/2 populate `overlayLine` across all displayed 1-hour bars with zero nil warmup gaps!
        let maCond = catalog.makeDefaultCondition(for: .movingAverage, context: ctx)
        let pvMA = AlertPreviewBacktester.evaluate(condition: maCond, context: ctx, dataset: dataset)
        #expect(pvMA.overlayLine.count == pvMA.displayedOneHourBars.count)
        #expect(pvMA.overlayLine.allSatisfy { $0 != nil })

        let bollCond = catalog.makeDefaultCondition(for: .bollinger, context: ctx)
        let pvBoll = AlertPreviewBacktester.evaluate(condition: bollCond, context: ctx, dataset: dataset)
        #expect(pvBoll.overlayLine.count == pvBoll.displayedOneHourBars.count)
        #expect(pvBoll.overlayLine.allSatisfy { $0 != nil })

        // RSI 14, MACD 12/26/9, and KDJ 9/3/3 populate their subpanes using T04 `Indicators`:
        let rsiCond = AlertCondition(
            kind: .rsi,
            parameters: [.direction: .choice("up"), .value: .number(55), .interval: .choice("1h")]
        )
        let pvRSI = AlertPreviewBacktester.evaluate(condition: rsiCond, context: ctx, dataset: dataset)
        let rsiPane = try #require(pvRSI.subpane)
        #expect(rsiPane.title == "RSI 14")
        #expect(rsiPane.fixedMinimum == 0 && rsiPane.fixedMaximum == 100)
        #expect(rsiPane.lines.first?.allSatisfy({ $0 != nil }) == true)

        let macdCond = catalog.makeDefaultCondition(for: .macd, context: ctx)
        let pvMACD = AlertPreviewBacktester.evaluate(condition: macdCond, context: ctx, dataset: dataset)
        #expect(pvMACD.subpane?.title == "MACD 12, 26, 9")
        #expect(pvMACD.subpane?.lines.count == 2)

        let kdjCond = catalog.makeDefaultCondition(for: .kdj, context: ctx)
        let pvKDJ = AlertPreviewBacktester.evaluate(condition: kdjCond, context: ctx, dataset: dataset)
        #expect(pvKDJ.subpane?.title == "KDJ 9, 3, 3")
        #expect(pvKDJ.subpane?.referenceLevels == [20, 80])

        // Non-previewable kinds return `hasCount == false` with verbatim `alertwin.js` explanations:
        let pvBid = AlertPreviewBacktester.evaluate(
            condition: catalog.makeDefaultCondition(for: .bidRisesAbove, context: ctx),
            context: ctx,
            dataset: dataset
        )
        #expect(!pvBid.hasCount)
        #expect(pvBid.noCountReason == "No count: the preview has trade prices only. IB keeps bid history too, so the app could count it.")
    }

    // MARK: - 3. Five Scripted NVDA 185.00 Steps Across All 3 Repeat Rules & 8:00 PM Roll

    @Test("Scripted NVDA 185.00 path (185.02, 184.86, 185.10, 184.88, 185.06) obeys 184.90 dip band, 5m quiet window, coalescing, and 8:00 PM roll")
    func scriptedNVDA185PathAcrossThreeRepeatRules() throws {
        let nvdaSubject = try AlertSubject.stock("NVDA")
        let fri = TradeDate.canonicalMockToday // Fri Dec 4 2026

        // Verify exact 0.05% re-arm band on 185.00: 185 * 0.0005 = 0.0925 -> ceil to 0.01 = 0.10 -> dip to 184.90!
        let band185 = AlertKindCatalog.priceRearmBand(forLevel: 185.00, minTick: 0.01)
        #expect(abs(band185 - 0.10) < 1e-9)

        func makeRule(id: String, repeatRule: AlertRepeatRule, hours: AlertHoursChoice = .preMarketToAfterHours) throws -> AlertRule {
            try AlertRule(
                id: id,
                subject: nvdaSubject,
                condition: .priceAbove(185.00),
                summaryText: "NVDA rises above 185.00",
                repeatRule: repeatRule,
                hours: hours,
                lastEvaluatedValue: 184.35
            )
        }

        func snap(minute: Int, price: Double, date: TradeDate = fri) -> AlertMarketSnapshot {
            let q = Quote(
                symbol: "NVDA",
                last: price,
                bid: price,
                ask: ((price + 0.01) * 100.0).rounded() / 100.0,
                previousClose: 178.39,
                feedKind: .live
            )
            return AlertMarketSnapshot(
                timestamp: date.easternDate(minuteOfDay: minute),
                isConnected: true,
                isLocked: false,
                isAppInForeground: false,
                quotesBySymbol: ["NVDA": q]
            )
        }

        var state = AlertEngineState(
            rules: [
                try makeRule(id: "once", repeatRule: .onlyOnce),
                try makeRule(id: "day", repeatRule: .onceADay),
                try makeRule(id: "every", repeatRule: .everyTime)
            ]
        )

        // Initial 1:52 PM (184.35): 0.4% above the market
        let s0 = snap(minute: 832, price: 184.35)
        #expect(AlertEvaluator.statusLine(for: state.rules[0], snapshot: s0) == "0.4% above the market")

        // Step 1 — 1:53 PM (minute 833), 185.02: ALL THREE SOUND ONCE!
        let r1 = AlertEvaluator.evaluate(state: state, snapshot: snap(minute: 833, price: 185.02))
        state = r1.state
        #expect(r1.deliveries.count == 3)
        #expect(r1.deliveries.allSatisfy { $0.shouldPlaySound })

        let once1 = state.rules[0]
        let day1 = state.rules[1]
        let every1 = state.rules[2]
        #expect(!once1.isEnabled && once1.offReason == .turnedItselfOff)
        #expect(day1.isEnabled && !day1.isArmed)
        #expect(every1.isEnabled && !every1.isArmed)

        #expect(AlertEvaluator.statusLine(for: once1, snapshot: snap(minute: 833, price: 185.02)) == "Sounded 1:53 PM at 185.02 \u{00B7} off")
        #expect(AlertEvaluator.statusLine(for: day1, snapshot: snap(minute: 833, price: 185.02)) == "Sounded 1:53 PM \u{00B7} can sound again from Mon 4:00 AM ET")
        #expect(AlertEvaluator.statusLine(for: every1, snapshot: snap(minute: 833, price: 185.02)) == "Sounded 1:53 PM \u{00B7} again after a dip to 184.90")

        // Post-fire buttons (ALERTS.md §3.6):
        #expect(once1.postFireActions(on: fri) == [.watchAgain, .moveLevel])
        #expect(day1.postFireActions(on: fri) == [.turnOff, .moveLevel])
        #expect(every1.postFireActions(on: fri) == [.notAgainToday, .turnOff])

        // Verify shallow dip to 184.94 (> 184.90) followed by 185.05 does NOT re-arm and records exact ring reason!
        let shallowDip = AlertEvaluator.evaluate(state: state, snapshot: snap(minute: 834, price: 184.94))
        #expect(shallowDip.state.rules[2].isArmed == false)
        let shallowRise = AlertEvaluator.evaluate(state: shallowDip.state, snapshot: snap(minute: 839, price: 185.05))
        #expect(shallowRise.deliveries.isEmpty)
        let shallowOutcome = try #require(shallowRise.outcomes.first(where: { $0.alertId == "every" }))
        #expect(!shallowOutcome.didSound)
        #expect(shallowOutcome.silentReason == "Silent: NVDA had not dipped to 184.90")

        // Step 2 — 1:56 PM (minute 836), 184.86 (<= 184.90): RE-ARMS!
        let s2 = snap(minute: 836, price: 184.86)
        let r2 = AlertEvaluator.evaluate(state: state, snapshot: s2)
        state = r2.state
        #expect(r2.deliveries.isEmpty)
        #expect(state.rules[2].isArmed == true)
        #expect(AlertEvaluator.statusLine(for: state.rules[2], snapshot: s2) == "Sounded 1:53 PM \u{00B7} watching, quiet until 1:58 PM")

        // Step 3 — 2:01 PM (minute 841), 185.10 (8 min since 1:53 PM >= 5m):
        // Every Time sounds a 2nd time; Only Once & Once a Day record silent rings!
        let s3 = snap(minute: 841, price: 185.10)
        let r3 = AlertEvaluator.evaluate(state: state, snapshot: s3)
        state = r3.state
        #expect(r3.deliveries.count == 1)
        #expect(r3.deliveries[0].alertId == "every")
        #expect(state.rules[2].sounds.count == 2)

        // Repeats coalesce into ONE notification entry for `every` on `fri` (ALERTS.md §3.7):
        let everyNotifs = state.notifications.filter { $0.id == "alert-every-\(fri.yyyymmdd)" }
        #expect(everyNotifs.count == 1)
        #expect(everyNotifs[0].title == "NVDA rises above 185.00 \u{00B7} 2 times \u{00B7} last 2:01 PM")
        #expect(AlertEvaluator.statusLine(for: state.rules[2], snapshot: s3) == "Sounded 2 times today \u{00B7} last 2:01 PM \u{00B7} again after a dip to 184.90")

        // An alert that turned itself off is not judged any more (A103).
        #expect(!r3.outcomes.contains { $0.alertId == "once" })
        let dayOutcome3 = try #require(r3.outcomes.first(where: { $0.alertId == "day" }))
        #expect(dayOutcome3.silentReason == "Silent: it already sounded this trading day")

        // Step 4 — 2:03 PM (minute 843), 184.88 (<= 184.90): RE-ARMS!
        let r4 = AlertEvaluator.evaluate(state: state, snapshot: snap(minute: 843, price: 184.88))
        state = r4.state
        #expect(state.rules[2].isArmed == true)

        // Step 5 — 2:04 PM (minute 844), 185.06 (only 3 min since 2:01 PM < 5m quiet window): SILENT!
        let r5 = AlertEvaluator.evaluate(state: state, snapshot: snap(minute: 844, price: 185.06))
        state = r5.state
        #expect(r5.deliveries.isEmpty)
        let everyOutcome5 = try #require(r5.outcomes.first(where: { $0.alertId == "every" }))
        #expect(!everyOutcome5.didSound)
        #expect(everyOutcome5.silentReason == "Silent: within 5 minutes of the last sound")

        // Humane actions:
        // 1) Watch Again while price is still 185.06 (>= 185.00) NEVER fires at once (ALERTS.md §3.8):
        let s5 = snap(minute: 844, price: 185.06)
        state = state.watchingAgain(id: "once", snapshot: s5)
        #expect(state.rules[0].isEnabled && !state.rules[0].isArmed)
        #expect(AlertEvaluator.statusLine(for: state.rules[0], snapshot: s5) == "On \u{00B7} NVDA is above 185.00 now. Sounds after a dip to 184.90 and a new rise.")
        let stepWhileStillTrue = AlertEvaluator.evaluate(state: state, snapshot: snap(minute: 845, price: 185.12))
        #expect(stepWhileStillTrue.deliveries.isEmpty)

        // 2) Move Level… suggests 191.00 from 185.02 (or bumps 190.00 -> 191.00 when 190.00 exists) and keeps sound history (ALERTS.md §3.6):
        #expect(state.rules[0].suggestedMoveLevel(from: 185.02) == 191.00)
        #expect(AlertKindCatalog.quickPopoverDefaultPrice(from: 184.35, existingLevelsOnSameSide: [190.00]) == 191.00)
        let movedState = state.movingLevel(id: "once", to: 191.00, currentPrice: 185.06)
        #expect(movedState.rules[0].chartLevelPrice == 191.00)
        #expect(movedState.rules[0].isArmed == true)
        #expect(movedState.rules[0].sounds.count == 1) // preserved!

        // 3) Not Again Today silences `every` on Friday, and 8:00 PM / Monday trade-date roll resumes both `Once a Day` and `Not Again Today`!
        state = state.applyingNotAgainToday(id: "every", at: s5.timestamp)
        #expect(AlertEvaluator.statusLine(for: state.rules[2], snapshot: s5) == "Not again today \u{00B7} from Mon 4:00 AM ET")

        // Dip outside hours (Sunday 7:00 PM ET, Early/Overnight of Monday Dec 7 trade date, outside Pre-market..After-hours):
        // Re-arming continues silently outside hours (ALERTS.md §5)!
        let sun = TradeDate(year: 2026, month: 12, day: 6)
        let sunDip = AlertEvaluator.evaluate(state: state, snapshot: snap(minute: 1_140, price: 184.50, date: sun))
        state = sunDip.state
        #expect(state.rules[1].isArmed && state.rules[2].isArmed)
        // Crossing outside hours at Sunday 7:30 PM ET stays silent ("Silent: outside its hours"):
        let sunCross = AlertEvaluator.evaluate(state: state, snapshot: snap(minute: 1_170, price: 185.20, date: sun))
        #expect(sunCross.deliveries.isEmpty)
        #expect(sunCross.outcomes.contains(where: { $0.alertId == "day" && $0.silentReason == "Silent: outside its hours" }))

        // Re-dip before 4:00 AM, then cross at Monday 4:05 AM ET (Pre-market of Mon Dec 7): both `Once a Day` and `Not Again Today` (`every`) SOUND!
        let mon = TradeDate(year: 2026, month: 12, day: 7)
        state = AlertEvaluator.evaluate(state: sunCross.state, snapshot: snap(minute: 230, price: 184.50, date: mon)).state
        let monPreFire = AlertEvaluator.evaluate(state: state, snapshot: snap(minute: 245, price: 185.25, date: mon))
        let firedIdsOnMon = Set(monPreFire.deliveries.compactMap(\.alertId))
        #expect(firedIdsOnMon.contains("day"))
        #expect(firedIdsOnMon.contains("every"))

        // Also verify Thursday 8:00 PM ET weekday roll directly for an All Sessions `Once a Day` rule:
        let thu = TradeDate(year: 2026, month: 12, day: 3)
        var allSessState = AlertEngineState(rules: [try makeRule(id: "all-day", repeatRule: .onceADay, hours: .allSessions)])
        // Fires Thursday 7:30 PM ET (minute 1170, Thursday trade date):
        allSessState = AlertEvaluator.evaluate(state: allSessState, snapshot: snap(minute: 1_170, price: 185.10, date: thu)).state
        #expect(allSessState.rules[0].sounds.count == 1)
        // Dips at 7:50 PM ET:
        allSessState = AlertEvaluator.evaluate(state: allSessState, snapshot: snap(minute: 1_190, price: 184.80, date: thu)).state
        // Crosses at Thursday 8:05 PM ET (minute 1205 -> Friday Dec 4 trade date!): sounds immediately on the new trade date!
        let thu805 = AlertEvaluator.evaluate(state: allSessState, snapshot: snap(minute: 1_205, price: 185.15, date: thu))
        #expect(thu805.deliveries.count == 1)
        #expect(thu805.state.rules[0].sounds.count == 2)
    }

    // MARK: - 4. FastMoveWindow, Live Conditions, DND, Locked Redaction & Missed-While-Closed 1m Scan

    @Test("FastMoveWindow warmup/reset, Do Not Disturb, locked & balance redaction, 20/min burst coalescing, and closed-gap 1m scan")
    func fastMoveDndLockedRedactionAndClosedGapScanner() throws {
        let fx = try makeCanonicalFixture()
        let fri = TradeDate.canonicalMockToday
        let nvdaSubj = try AlertSubject.forContract(fx.nvdaContract)
        let posSubj = AlertSubject.forPosition(fx.nvdaPosition)

        // ── A. FastMoveWindow 1-second continuous sampling, "Starts in 2 min", and delayed/gap reset
        var fmWin = FastMoveWindow()
        let t0 = fri.easternDate(hour: 10, minute: 0, second: 0)
        for sec in 0...90 {
            fmWin.record(price: 180.00, timestamp: t0.addingTimeInterval(Double(sec)), feedKind: .live)
        }
        let warmStatus = fmWin.evaluate(windowMinutes: 3, now: t0.addingTimeInterval(90))
        #expect(warmStatus == .warmingUp(remainingSeconds: 90, remainingMinutes: 2, statusText: "Starts in 2 min"))

        for sec in 91...180 {
            let px = (sec == 180) ? 183.60 : 180.20 // +2.0% over 3 minutes
            fmWin.record(price: px, timestamp: t0.addingTimeInterval(Double(sec)), feedKind: .live)
        }
        if case .ready(let ref, let cur, let pct) = fmWin.evaluate(windowMinutes: 3, now: t0.addingTimeInterval(180)) {
            #expect(ref == 180.00 && cur == 183.60 && abs(pct - 2.0) < 1e-6)
        } else {
            Issue.record("Expected FastMoveWindow to be ready after 180 continuous seconds.")
        }
        // Delayed quote resets the window immediately:
        fmWin.record(price: 183.60, timestamp: t0.addingTimeInterval(181), feedKind: .delayed)
        #expect(fmWin.evaluate(windowMinutes: 3, now: t0.addingTimeInterval(181)) == .waitingForLiveData)

        // ── B. Do Not Disturb ("Quiet until 3:10 PM", records in bell without sound/OS banner, auto-expires)
        let now210 = fri.easternDate(hour: 14, minute: 10) // 2:10 PM ET
        let dnd = AlertDoNotDisturbMode.forOneHour(from: now210)
        #expect(dnd.headerStatusText(at: now210) == "Quiet until 3:10 PM")

        let dndRule = try AlertRule(
            id: "dnd-nvda",
            subject: nvdaSubj,
            condition: .priceAbove(185.00),
            repeatRule: .onlyOnce,
            lastEvaluatedValue: 184.35
        )
        var dndState = AlertEngineState(rules: [dndRule], doNotDisturb: dnd)
        let dndSnap = AlertMarketSnapshot(
            timestamp: fri.easternDate(hour: 14, minute: 20),
            isAppInForeground: false,
            quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: 185.40, previousClose: 178.39, feedKind: .live)]
        )
        let dndRes = AlertEvaluator.evaluate(state: dndState, snapshot: dndSnap)
        #expect(dndRes.deliveries.count == 1)
        #expect(!dndRes.deliveries[0].shouldPlaySound)
        #expect(dndRes.deliveries[0].systemNotification == nil)
        #expect(dndRes.state.notifications.count == 1) // still recorded in Bell!

        // After 3:10 PM ET, DND ends by itself:
        let afterDndSnap = AlertMarketSnapshot(
            timestamp: fri.easternDate(hour: 15, minute: 15),
            isAppInForeground: false,
            quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: 184.00, previousClose: 178.39, feedKind: .live)]
        )
        dndState = AlertEvaluator.evaluate(state: dndRes.state, snapshot: afterDndSnap).state
        #expect(dndState.doNotDisturb == .off)

        // ── C. Locked redaction (LOCK-SPEC.md §1 & §6, ANSWERS.md Q2) & Balance-privacy redaction (ALERTS.md §5)
        let lockedRule = try AlertRule(
            id: "lock-nvda",
            subject: nvdaSubj,
            condition: .priceAbove(190.00),
            note: "Breakout target",
            lastEvaluatedValue: 184.35
        )
        let lockedSnap = AlertMarketSnapshot(
            timestamp: fri.easternDate(hour: 14, minute: 30),
            isLocked: true,
            isAppInForeground: false,
            quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: 190.50, previousClose: 178.39, feedKind: .live)]
        )
        let lockedRes = AlertEvaluator.evaluate(state: AlertEngineState(rules: [lockedRule]), snapshot: lockedSnap)
        let sysLocked = try #require(lockedRes.deliveries.first?.systemNotification)
        #expect(lockedRes.deliveries[0].shouldPlaySound) // alerts keep running & sound plays while locked
        #expect(sysLocked.title == "An alert sounded")
        #expect(sysLocked.body == "Unlock Keel to see it.")
        #expect(sysLocked.symbol == nil)
        #expect(sysLocked.facts.isEmpty)
        #expect(!sysLocked.title.contains("NVDA") && !sysLocked.body.contains("190"))
        // Full details remain available inside Keel once unlocked:
        #expect(lockedRes.deliveries[0].inAppNotification.title.contains("NVDA"))

        // Balance-privacy mode ("No balances or positions") omits figures on position/account OS banners:
        var balCfg = AlertEngineConfiguration()
        balCfg.redactBalancesInNotifications = true
        let posPnlRule = try AlertRule(
            id: "pos-pnl",
            subject: posSubj,
            condition: AlertCondition(kind: .positionPnLAbove, parameters: [.value: .number(5_000)]),
            lastEvaluatedValue: 4_890
        )
        let posSnap = AlertMarketSnapshot(
            timestamp: fri.easternDate(hour: 14, minute: 35),
            isLocked: false,
            isAppInForeground: false,
            quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: 186.00, previousClose: 178.39, feedKind: .live)],
            positionsById: ["NVDA": fx.nvdaPosition]
        )
        let balRes = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: [posPnlRule], configuration: balCfg),
            snapshot: posSnap
        )
        let sysBal = try #require(balRes.deliveries.first?.systemNotification)
        #expect(sysBal.title == "Alert on Your NVDA Position")
        #expect(sysBal.body == "Its P&L alert was reached. Open Keel to see it.")
        #expect(!sysBal.body.contains("5,000"))

        // ── D. Half-day 1:00 PM ET reminder ("15 minutes before the close" -> 12:45 PM ET on Black Friday Nov 27 2026!)
        let blackFriday = TradeDate(year: 2026, month: 11, day: 27)
        #expect(SessionSchedule.usEquities.isHalfDay(blackFriday))
        #expect(AlertReminderTiming.minutesBeforeClose15.targetMinuteET(on: blackFriday) == 765) // 12:45 PM ET
        let remRule = try AlertRule(
            id: "rem-half",
            subject: nvdaSubj,
            condition: AlertCondition(kind: .reminderAtTime, parameters: [.value: .choice("close15")])
        )
        let remBefore = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: [remRule]),
            snapshot: AlertMarketSnapshot(timestamp: blackFriday.easternDate(hour: 12, minute: 40))
        )
        #expect(remBefore.deliveries.isEmpty)
        let remAt1245 = AlertEvaluator.evaluate(
            state: remBefore.state,
            snapshot: AlertMarketSnapshot(timestamp: blackFriday.easternDate(hour: 12, minute: 45))
        )
        #expect(remAt1245.deliveries.count == 1)

        // ── E. Burst coalescing (> 20 sounds within 1 minute folded into "N more alerts triggered", ALERT-CONDITIONS.md)
        var burstRules: [AlertRule] = []
        for i in 1...23 {
            burstRules.append(
                try AlertRule(
                    id: "b-\(i)",
                    subject: nvdaSubj,
                    condition: .priceAbove(185.00),
                    lastEvaluatedValue: 184.00
                )
            )
        }
        let burstRes = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: burstRules),
            snapshot: AlertMarketSnapshot(
                timestamp: fri.easternDate(hour: 14, minute: 40),
                isAppInForeground: false,
                quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: 186.00, previousClose: 178.39, feedKind: .live)]
            )
        )
        // 20 individual deliveries + 1 coalesced "3 more alerts triggered" delivery:
        #expect(burstRes.deliveries.count == 21)
        let overflow = try #require(burstRes.deliveries.last)
        #expect(overflow.isCoalescedOverflowSummary)
        #expect(overflow.inAppNotification.title == "3 more alerts triggered")

        // ── F. Closed-Gap 1m-Bar Scanner (ALERTS.md §5 & §7: Thu 8:12 PM to Fri 9:55 AM, crossing 190.00 at 9:47 AM)
        let thu = TradeDate(year: 2026, month: 12, day: 3)
        let closedAt = thu.easternDate(hour: 20, minute: 12) // Thu 8:12 PM ET
        let openedAt = fri.easternDate(hour: 9, minute: 55)  // Fri 9:55 AM ET

        let watch190 = try AlertRule(
            id: "nvda-190",
            subject: nvdaSubj,
            condition: .priceAbove(190.00),
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            lastEvaluatedValue: 184.00
        )
        let rsiUnwatched = try AlertRule(
            id: "nvda-rsi",
            subject: nvdaSubj,
            condition: AlertCondition(kind: .rsi, parameters: [.direction: .choice("up"), .value: .number(70), .interval: .choice("1h")])
        )

        let gap1mBars: [Bar] = [
            Bar(timestamp: fri.easternDate(hour: 9, minute: 45), open: 188.20, high: 189.10, low: 188.00, close: 188.90, volume: 900_000, interval: .minute1, session: "regular"),
            Bar(timestamp: fri.easternDate(hour: 9, minute: 47), open: 189.40, high: 190.35, low: 189.30, close: 189.80, volume: 1_500_000, interval: .minute1, session: "regular"),
            Bar(timestamp: fri.easternDate(hour: 9, minute: 50), open: 189.20, high: 189.30, low: 188.10, close: 188.40, volume: 800_000, interval: .minute1, session: "regular")
        ]

        let gapScan = MissedAlertScanner.scanClosedGap(
            rules: [watch190, rsiUnwatched],
            closedAt: closedAt,
            openedAt: openedAt,
            oneMinuteBarsBySymbol: ["NVDA": gap1mBars]
        )
        #expect(gapScan.crossings.count == 1)
        // Only Once alert keeps its enabled state!
        #expect(gapScan.rules[0].isEnabled == true)
        #expect(gapScan.unwatchedAlertNotesById["nvda-rsi"] == "Not watched while Keel was closed.")

        let gapNotice = try #require(gapScan.silentSummaryNotification)
        #expect(gapNotice.body == "While Keel was closed (Thu 8:12 PM to Fri 9:55 AM): NVDA rose above 190.00 at about 9:47 AM. Nothing sounded then.")

        // Row status reads "Crossed while Keel was closed":
        let postOpenSnap = AlertMarketSnapshot(
            timestamp: openedAt,
            quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: 188.40, previousClose: 178.39, feedKind: .live)]
        )
        // … as long as nobody knows on which side it stands. Back below its level it says how far it is (`A121`).
        let opened = AlertEngineState(rules: gapScan.rules).forgettingSides().rules[0]
        #expect(AlertEvaluator.statusLine(for: opened, snapshot: postOpenSnap) == "Crossed while Keel was closed")
        #expect(!AlertEvaluator.statusLine(for: gapScan.rules[0], snapshot: postOpenSnap).contains("closed"))

        // JSON Codable round-trip of full AlertEngineState:
        let encoded = try JSONEncoder().encode(dndRes.state)
        let decoded = try JSONDecoder().decode(AlertEngineState.self, from: encoded)
        #expect(decoded == dndRes.state)
    }

    // MARK: - 5. Live Evaluation Coverage Across Remaining Families (Indicators, Headlines, Halts, Cushion, Delta, Outages)

    @Test("Live evaluator covers indicator once-per-bar guard, news coalescing, halts, delta, margin cushion, delayed data, and outage recovery")
    func liveEvaluatorCoversRemainingFamiliesAndOutageRecovery() throws {
        let fx = try makeCanonicalFixture()
        let fri = TradeDate.canonicalMockToday
        let nvdaSubj = try AlertSubject.forContract(fx.nvdaContract)
        let tslaOptSubj = AlertSubject.forPosition(fx.tslaPutPosition)

        // 1) RSI 14 live bar cross fires at most once per bar timestamp:
        var bars1h: [Bar] = []
        for i in 0..<20 {
            let close = 175.0 + Double(i) * 0.20
            bars1h.append(
                Bar(
                    timestamp: fri.addingCalendarDays(-2).easternDate(minuteOfDay: 570 + i * 30),
                    open: close - 0.1,
                    high: close + 0.2,
                    low: close - 0.2,
                    close: close,
                    volume: 2_000_000,
                    interval: .hour1
                )
            )
        }
        // Final bar surges so RSI 14 crosses above 75:
        let surgeTS = fri.easternDate(hour: 13, minute: 30)
        var lowMomentumBars = bars1h
        lowMomentumBars[lowMomentumBars.count - 1] = Bar(
            timestamp: fri.easternDate(hour: 12, minute: 30),
            open: 178.0,
            high: 178.1,
            low: 174.0,
            close: 174.5,
            volume: 2_000_000,
            interval: .hour1
        )
        let surgedBars = lowMomentumBars + [
            Bar(timestamp: surgeTS, open: 174.5, high: 192.0, low: 174.5, close: 191.5, volume: 5_000_000, interval: .hour1)
        ]

        let rsiRule = try AlertRule(
            id: "rsi-live",
            subject: nvdaSubj,
            condition: AlertCondition(
                kind: .rsi,
                parameters: [.direction: .choice("up"), .value: .number(70), .interval: .choice("1h")]
            ),
            repeatRule: .everyTime
        )
        // The bar counts from the moment it has closed (A37).
        let rsiSnap1 = AlertMarketSnapshot(
            timestamp: surgeTS.addingTimeInterval(3_600),
            quotesBySymbol: ["NVDA": fx.nvdaQuote],
            barsBySeries: [AlertBarSeriesKey(symbol: "NVDA", interval: .hour1): surgedBars]
        )
        let rsiStep1 = AlertEvaluator.evaluate(state: AlertEngineState(rules: [rsiRule]), snapshot: rsiSnap1)
        #expect(rsiStep1.deliveries.count == 1)

        // Even if re-armed manually on the same bar timestamp, never fires twice on the same bar:
        var forcedArmed = rsiStep1.state
        forcedArmed.rules[0] = forcedArmed.rules[0].copying(isArmed: true)
        let rsiSameBar = AlertEvaluator.evaluate(
            state: forcedArmed,
            snapshot: AlertMarketSnapshot(
                timestamp: surgeTS.addingTimeInterval(4_200),
                quotesBySymbol: ["NVDA": fx.nvdaQuote],
                barsBySeries: [AlertBarSeriesKey(symbol: "NVDA", interval: .hour1): surgedBars]
            )
        )
        #expect(rsiSameBar.deliveries.isEmpty)
        #expect(rsiSameBar.outcomes.first?.silentReason == "Silent: already sounded on this bar")

        // 2) Headlines: ignores pre-creation headlines and coalesces multiple new headlines in one step into "NVDA · 2 headlines":
        let createdTime = fri.easternDate(hour: 13, minute: 0)
        let newsRule = try AlertRule(
            id: "news-nvda",
            subject: nvdaSubj,
            condition: AlertCondition(kind: .newHeadline),
            repeatRule: .everyTime,
            createdAt: createdTime
        )
        let headlines = [
            AlertHeadlineEvent(id: "old", symbol: "NVDA", provider: "BRFG", headline: "Old morning note", timestamp: createdTime.addingTimeInterval(-300)),
            AlertHeadlineEvent(id: "h1", symbol: "NVDA", provider: "BRFG", headline: "NVDA datacenter demand rises", timestamp: createdTime.addingTimeInterval(120)),
            AlertHeadlineEvent(id: "h2", symbol: "NVDA", provider: "DJNL", headline: "Semiconductors lead afternoon rally", timestamp: createdTime.addingTimeInterval(140))
        ]
        let newsRes = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: [newsRule]),
            snapshot: AlertMarketSnapshot(
                timestamp: createdTime.addingTimeInterval(150),
                headlines: headlines
            )
        )
        #expect(newsRes.deliveries.count == 1)
        #expect(newsRes.deliveries[0].inAppNotification.title.hasPrefix("NVDA \u{00B7} 2 headlines"))

        // 3) Delta Beyond (-0.50 with 0.05 re-arm band) & Margin Cushion Below (30% with 2pt re-arm & 15m quiet):
        let deltaRule = try AlertRule(
            id: "opt-delta",
            subject: tslaOptSubj,
            condition: AlertCondition(kind: .deltaBeyond, parameters: [.value: .number(-0.50)]),
            repeatRule: .everyTime,
            lastEvaluatedValue: -0.38
        )
        let cushionRule = try AlertRule(
            id: "acct-cush",
            subject: .account,
            condition: AlertCondition(kind: .marginCushionBelow, parameters: [.value: .number(30)]),
            repeatRule: .everyTime,
            lastEvaluatedValue: 49.0
        )
        let lowCushionAcct = try AccountFigures(
            accountId: "DU0000000",
            netLiquidation: 200_000,
            dayPnL: -8_000,
            unrealizedPnL: 0,
            realizedPnL: 0,
            excessLiquidity: 56_000,
            buyingPower: 150_000,
            initialMargin: 150_000,
            maintenanceMargin: 144_000,
            cash: -100_000,
            stockMarketValue: 300_000,
            optionMarketValue: 0,
            equityWithLoan: 200_000,
            availableFunds: 50_000,
            leverage: 1.5,
            cushion: 0.28, // 28% <= 30%
            dayTradesRemaining: 3
        )
        let deepDeltaQuote = Quote(
            symbol: "TSLA",
            last: 12.40,
            bid: 12.30,
            ask: 12.50,
            greeks: OptionGreeks(impliedVolatility: 0.50, delta: -0.53),
            feedKind: .live
        )
        let dcSnap = AlertMarketSnapshot(
            timestamp: fri.easternDate(hour: 13, minute: 50),
            quotesBySymbol: ["TSLA": fx.tslaQuote],
            quotesByContractId: [fx.tslaPutContract.id: deepDeltaQuote],
            account: lowCushionAcct
        )
        let dcRes = AlertEvaluator.evaluate(state: AlertEngineState(rules: [deltaRule, cushionRule]), snapshot: dcSnap)
        #expect(dcRes.deliveries.count == 2)

        // 4) Delayed data allows Price by Last (marked "Delayed 15 min") while blocking Bid Rises Above ("Waiting for live data"):
        let lastRule = try AlertRule(id: "del-last", subject: nvdaSubj, condition: .priceAbove(185.00), lastEvaluatedValue: 184.00)
        let bidRule = try AlertRule(id: "del-bid", subject: nvdaSubj, condition: .priceAbove(185.00, basis: .bid), lastEvaluatedValue: 184.00)
        let delayedQuote = Quote(symbol: "NVDA", last: 185.30, bid: 185.25, ask: 185.35, previousClose: 178.39, feedKind: .delayed)
        let delayedSnap = AlertMarketSnapshot(
            timestamp: fri.easternDate(hour: 14, minute: 0),
            quotesBySymbol: ["NVDA": delayedQuote]
        )
        #expect(AlertEvaluator.statusLine(for: bidRule, snapshot: delayedSnap) == "Waiting for live data")
        let delRes = AlertEvaluator.evaluate(state: AlertEngineState(rules: [lastRule, bidRule]), snapshot: delayedSnap)
        #expect(delRes.deliveries.count == 1)
        #expect(delRes.deliveries[0].alertId == "del-last")
        #expect(delRes.deliveries[0].inAppNotification.body.contains("Delayed 15 min"))

        // 5) Outage freeze & reconnect recovery ("while the connection was down (1:40 to 1:52 PM)", ALERTS.md §5):
        let outageRule = try AlertRule(id: "out-nvda", subject: nvdaSubj, condition: .priceAbove(190.00), lastEvaluatedValue: 184.35)
        let downSnap = AlertMarketSnapshot(
            timestamp: fri.easternDate(hour: 13, minute: 40),
            isConnected: false,
            quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: 191.00, feedKind: .live)]
        )
        let downRes = AlertEvaluator.evaluate(state: AlertEngineState(rules: [outageRule]), snapshot: downSnap)
        #expect(downRes.deliveries.isEmpty)
        #expect(AlertEvaluator.statusLine(for: downRes.state.rules[0], snapshot: downSnap, disconnectedSince: downSnap.timestamp) == "Not watching: no connection since 1:40 PM")

        let upSnap = AlertMarketSnapshot(
            timestamp: fri.easternDate(hour: 13, minute: 52),
            isConnected: true,
            quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: 190.40, previousClose: 178.39, feedKind: .live)]
        )
        let upRes = AlertEvaluator.evaluate(state: downRes.state, snapshot: upSnap)
        #expect(upRes.deliveries.count == 1)
        #expect(upRes.deliveries[0].inAppNotification.body.contains("while the connection was down (1:40 to 1:52 PM)"))
    }

    // MARK: - 6. Review Findings: Option/Underlying Quote & Schedule Isolation, 4:15 PM ETF Options

    @Test("Option-contract vs underlying-stock conditions isolate quotes/hours and honor 4:15 PM ETF option schedules")
    func optionVsUnderlyingQuoteIsolationAnd415ETFOptions() throws {
        let fx = try makeCanonicalFixture()
        let fri = TradeDate.canonicalMockToday
        let optSubj = AlertSubject.forPosition(fx.tslaPutPosition)

        // 1) Option-contract price alert MUST NOT fall back to underlying TSLA ($346.77) when option quote is missing:
        let optMidRule = try AlertRule(
            id: "opt-mid",
            subject: optSubj,
            condition: AlertCondition(kind: .optionPriceAbove, parameters: [.value: .number(19.60)]),
            lastEvaluatedValue: 8.95
        )
        let missingOptQuoteSnap = AlertMarketSnapshot(
            timestamp: fri.easternDate(hour: 13, minute: 52),
            quotesBySymbol: ["TSLA": fx.tslaQuote],
            quotesByContractId: [:]
        )
        let missingOptRes = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: [optMidRule]),
            snapshot: missingOptQuoteSnap
        )
        #expect(missingOptRes.deliveries.isEmpty)

        // 2) Underlying-stock condition selected on an option subject MUST watch TSLA ($346.77), never the $8.95 option quote:
        let underlyingFallOnOptSubj = try AlertRule(
            id: "opt-tsla-fall",
            subject: optSubj,
            condition: .priceBelow(335.00),
            lastEvaluatedValue: 346.77
        )
        let bothQuotesSnap = AlertMarketSnapshot(
            timestamp: fri.easternDate(hour: 13, minute: 52),
            quotesBySymbol: ["TSLA": fx.tslaQuote],
            quotesByContractId: [fx.tslaPutContract.id: fx.tslaPutQuote]
        )
        let noFalseFallRes = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: [underlyingFallOnOptSubj]),
            snapshot: bothQuotesSnap
        )
        #expect(noFalseFallRes.deliveries.isEmpty)

        // 3) `stockNearStrike` previews and fires in Pre-market / After-hours under `Pre-market to After-hours` (`ALERTS2.md` §Sentences):
        let strikeCond = AlertCondition(
            kind: .stockNearStrike,
            parameters: [.value: .number(1.0)],
            capturedReferencePrice: 346.77
        )
        let preMarketBars = [
            Bar(timestamp: fri.easternDate(hour: 8, minute: 30), open: 347.0, high: 347.5, low: 346.5, close: 346.8, volume: 200_000, interval: .minute5),
            Bar(timestamp: fri.easternDate(hour: 8, minute: 35), open: 346.8, high: 346.9, low: 342.8, close: 343.1, volume: 350_000, interval: .minute5)
        ]
        let optPreviewCtx = AlertSubjectContext(
            subject: optSubj,
            quote: fx.tslaQuote,
            optionQuote: fx.tslaPutQuote,
            position: fx.tslaPutPosition,
            fiveMinuteBars: preMarketBars
        )
        let pvStrike = AlertPreviewBacktester.evaluate(
            condition: strikeCond,
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            context: optPreviewCtx
        )
        #expect(pvStrike.counts?.onlyOnce == 1)

        let strikeRule = try AlertRule(
            id: "opt-strike-after",
            subject: optSubj,
            condition: strikeCond,
            hours: .preMarketToAfterHours,
            lastEvaluatedValue: 346.77
        )
        let afterHoursStrikeSnap = AlertMarketSnapshot(
            timestamp: fri.easternDate(hour: 16, minute: 20),
            quotesBySymbol: ["TSLA": Quote(symbol: "TSLA", last: 342.90, previousClose: 347.99, feedKind: .live)],
            quotesByContractId: [fx.tslaPutContract.id: fx.tslaPutQuote]
        )
        let strikeAfterRes = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: [strikeRule]),
            snapshot: afterHoursStrikeSnap
        )
        #expect(strikeAfterRes.deliveries.count == 1)

        // 4) 4:15 PM ETF option (`SPY` option with `1615` liquidHours) stays active at 4:10 PM ET, while standard 4:00 PM equity option is outside hours (`HOURS-SPEC.md` §1, `ALERTS.md` §5):
        let spy415Hours = "20261204:0930-20261204:1615;20261207:0930-20261207:1615"
        let spyOpt = try Contract(
            symbol: "SPY",
            kind: .option,
            option: try OptionSpec(expiry: "20261218", strike: 600, right: .call),
            tradingHours: spy415Hours,
            liquidHours: spy415Hours
        )
        let spyOptSubj = try AlertSubject.forContract(spyOpt)
        let spyOptRule = try AlertRule(
            id: "spy-415",
            subject: spyOptSubj,
            condition: AlertCondition(kind: .optionPriceAbove, parameters: [.value: .number(5.00)]),
            lastEvaluatedValue: 4.60
        )
        let tslaDeltaRule = try AlertRule(
            id: "tsla-400",
            subject: optSubj,
            condition: AlertCondition(kind: .deltaBeyond, parameters: [.value: .number(-0.45)]),
            lastEvaluatedValue: -0.38
        )
        let at410Snap = AlertMarketSnapshot(
            timestamp: fri.easternDate(hour: 16, minute: 10),
            quotesByContractId: [
                spyOpt.id: Quote(symbol: "SPY", last: 5.20, bid: 5.15, ask: 5.25, feedKind: .live),
                fx.tslaPutContract.id: Quote(symbol: "TSLA", last: 11.0, bid: 10.9, ask: 11.1, greeks: OptionGreeks(delta: -0.52), feedKind: .live)
            ]
        )
        #expect(AlertEvaluator.statusLine(for: tslaDeltaRule, snapshot: at410Snap) == "Options trade in regular hours only \u{00B7} from Mon 9:30 AM ET")
        let res410 = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: [spyOptRule, tslaDeltaRule]),
            snapshot: at410Snap
        )
        #expect(res410.deliveries.compactMap(\.alertId) == ["spy-415"])
    }

    // MARK: - 7. Review Findings: 8:00 PM ET Daily P&L & Reminder Resets, DST, and Already-True Disarming

    @Test("Daily P&L and reminder alerts reset across 8:00 PM ET & DST, ignore past-due creation times, and disarm already-true additions")
    func dailyPnLReminderResetsDstAndAlreadyTrueAdditions() throws {
        let fx = try makeCanonicalFixture()
        let thu = TradeDate(year: 2026, month: 12, day: 3)
        let fri = TradeDate.canonicalMockToday
        let nvdaSubj = try AlertSubject.forContract(fx.nvdaContract)
        let posSubj = AlertSubject.forPosition(fx.nvdaPosition)

        // 1) `losesMoreThanToday` & `accountDayPnLBelow` (`Once a Day`) fire Thursday, roll at 8:00 PM ET, and fire on Friday's opening gap-down:
        let posLossRule = try AlertRule(
            id: "pos-loss-day",
            subject: posSubj,
            condition: AlertCondition(kind: .losesMoreThanToday, parameters: [.value: .number(3_000)], capturedReferencePrice: 185.00),
            repeatRule: .onceADay,
            lastEvaluatedValue: -500
        )
        let acctLossRule = try AlertRule(
            id: "acct-loss-day",
            subject: .account,
            condition: AlertCondition(kind: .accountDayPnLBelow, parameters: [.value: .number(-2_500)]),
            repeatRule: .onceADay,
            lastEvaluatedValue: -500
        )

        func makeAcct(dayPnL: Double) throws -> AccountFigures {
            try AccountFigures(
                accountId: "DU0000000",
                netLiquidation: 240_000,
                dayPnL: dayPnL,
                unrealizedPnL: 0,
                realizedPnL: 0,
                excessLiquidity: 100_000,
                buyingPower: 300_000,
                initialMargin: 140_000,
                maintenanceMargin: 120_000,
                cash: -100_000,
                stockMarketValue: 340_000,
                optionMarketValue: 0,
                equityWithLoan: 240_000,
                availableFunds: 90_000,
                leverage: 1.4,
                cushion: 0.41,
                dayTradesRemaining: 3
            )
        }

        var lossState = AlertEngineState(rules: [posLossRule, acctLossRule])
        // Thursday 3:00 PM ET: NVDA down -$6/sh (-$3,600 on 600 sh) and account dayPnL -$3,200 -> both fire!
        let thuLossSnap = AlertMarketSnapshot(
            timestamp: thu.easternDate(hour: 15, minute: 0),
            quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: 179.00, previousClose: 185.00, feedKind: .live)],
            positionsById: ["NVDA": fx.nvdaPosition],
            account: try makeAcct(dayPnL: -3_200)
        )
        let thuLossRes = AlertEvaluator.evaluate(state: lossState, snapshot: thuLossSnap)
        lossState = thuLossRes.state
        #expect(thuLossRes.deliveries.count == 2)
        #expect(!lossState.rules[0].isArmed && !lossState.rules[1].isArmed)

        // Friday 9:31 AM ET: first tick on Friday is ALREADY a new -$3,600 gap-down from Thursday's 179.00 close -> both fire on the new trade date!
        let friGapDownSnap = AlertMarketSnapshot(
            timestamp: fri.easternDate(hour: 9, minute: 31),
            quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: 173.00, previousClose: 179.00, feedKind: .live)],
            positionsById: ["NVDA": fx.nvdaPosition],
            account: try makeAcct(dayPnL: -3_500)
        )
        let friLossRes = AlertEvaluator.evaluate(state: lossState, snapshot: friGapDownSnap)
        #expect(Set(friLossRes.deliveries.compactMap(\.alertId)) == ["pos-loss-day", "acct-loss-day"])

        // 2) `reminderAtTime` ("5 minutes before the open" = 9:25 AM ET) created at 1:52 PM ET on Friday before DST spring-forward (`2026-03-06`)
        // does NOT fire retroactively at 1:52 PM Friday, and fires on Monday `2026-03-09` (EDT!) even when first evaluated at 9:25 AM EDT:
        let preDstFri = TradeDate(year: 2026, month: 3, day: 6)
        let postDstMon = TradeDate(year: 2026, month: 3, day: 9)
        let open5Rule = try AlertRule(
            id: "rem-open5",
            subject: nvdaSubj,
            condition: AlertCondition(kind: .reminderAtTime, parameters: [.value: .choice("open5")]),
            repeatRule: .onceADay,
            createdAt: preDstFri.easternDate(hour: 13, minute: 52)
        )
        let friAfternoonRes = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: [open5Rule]),
            snapshot: AlertMarketSnapshot(timestamp: preDstFri.easternDate(hour: 13, minute: 53))
        )
        #expect(friAfternoonRes.deliveries.isEmpty)

        // Next evaluation jumps directly to Monday 9:25 AM EDT (across Sunday March 8 DST spring-forward):
        let monOpen5Res = AlertEvaluator.evaluate(
            state: friAfternoonRes.state,
            snapshot: AlertMarketSnapshot(timestamp: postDstMon.easternDate(hour: 9, minute: 25))
        )
        #expect(monOpen5Res.deliveries.count == 1)

        // Next day Tuesday March 10 jumping directly to 9:25 AM EDT without an earlier morning tick ALSO fires because `isNewTradeDate` resets `.reminder`:
        let postDstTue = TradeDate(year: 2026, month: 3, day: 10)
        let tueOpen5Res = AlertEvaluator.evaluate(
            state: monOpen5Res.state,
            snapshot: AlertMarketSnapshot(timestamp: postDstTue.easternDate(hour: 9, minute: 25))
        )
        #expect(tueOpen5Res.deliveries.count == 1)

        // 3) `addingRule(_:snapshot:)` disarms an alert whose condition is already true at creation (`ALERTS.md` §2.3 & §3.8):
        let alreadyUpRule = try AlertRule(
            id: "already-up-3pct",
            subject: nvdaSubj,
            condition: AlertCondition(kind: .upMoreThanPct, parameters: [.value: .number(3.0)], capturedReferencePrice: 178.39),
            repeatRule: .onlyOnce
        )
        let snap152 = AlertMarketSnapshot(
            timestamp: fri.easternDate(hour: 13, minute: 52),
            quotesBySymbol: ["NVDA": fx.nvdaQuote] // +3.34% >= 3.0%
        )
        let addedState = try AlertEngineState().addingRule(alreadyUpRule, snapshot: snap152)
        #expect(addedState.rules[0].isArmed == false)
        let nextTickStillUp = AlertEvaluator.evaluate(
            state: addedState,
            snapshot: AlertMarketSnapshot(
                timestamp: fri.easternDate(hour: 13, minute: 53),
                quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: 184.60, previousClose: 178.39, feedKind: .live)]
            )
        )
        #expect(nextTickStillUp.deliveries.isEmpty)
    }

    // MARK: - 8. Review Findings: Short-Position Stops, Zero-Qty Safety, Dynamic Status Levels & Directional Gap Scanner

    @Test("Short-position Near My Stop, zero-qty nowText, seeded chartLevelPrice, dynamic statusLine, and directional MissedAlertScanner hold")
    func shortPositionStopZeroQtyDynamicStatusAndDirectionalScanner() throws {
        let fx = try makeCanonicalFixture()
        let catalog = AlertKindCatalog.shared
        let thu = TradeDate(year: 2026, month: 12, day: 3)
        let fri = TradeDate.canonicalMockToday
        let mon = TradeDate(year: 2026, month: 12, day: 7)

        // 1) Short 600 NVDA @ 176.20 with protective buy-stop at 188.00: `Near My Stop 1%` triggers BELOW the stop (`188 * 0.99 = 186.12`), never above it!
        let shortPos = try Position(
            id: "NVDA-SHORT",
            accountId: "DU0000000",
            contract: fx.nvdaContract,
            quantity: -600,
            averagePrice: 176.20,
            marketPrice: 184.35,
            previousClose: 178.39
        )
        let shortSubj = AlertSubject.forPosition(shortPos)
        let shortCtx = AlertSubjectContext(
            subject: shortSubj,
            quote: fx.nvdaQuote,
            position: shortPos,
            workingStopPrice: 188.00
        )
        let shortStopCond = catalog.makeDefaultCondition(for: .nearMyStop, context: shortCtx)
        #expect(catalog.chartLevelPrice(for: .nearMyStop, parameters: shortStopCond.parameters, context: shortCtx) == 186.12)
        #expect(catalog.nowText(for: .nearMyStop, parameters: shortStopCond.parameters, context: shortCtx) == "now 184.35, 1.9% away")

        // Bare `AlertRule.init` without explicit `summaryText` or `chartLevelPrice` preserves captured stop price `188.00` & level `186.12`:
        let shortStopRule = try AlertRule(id: "short-stop", subject: shortSubj, condition: shortStopCond)
        #expect(shortStopRule.summaryText == "NVDA within 1.0% of my stop 188.00")
        #expect(shortStopRule.chartLevelPrice == 186.12)

        // Missing-position context never produces NaN/Infinity in `nowText`:
        let noPosCtx = AlertSubjectContext(subject: try AlertSubject.forContract(fx.nvdaContract), quote: fx.nvdaQuote, position: nil)
        #expect(catalog.nowText(for: .positionPnLAbove, parameters: [.value: .number(2_000)], context: noPosCtx) == "")
        #expect(catalog.nowText(for: .losesMoreThanToday, parameters: [.value: .number(2_000)], context: noPosCtx) == "")

        // 2) `statusLine` dynamically follows a ratcheted working stop order:
        let longSubj = AlertSubject.forPosition(fx.nvdaPosition)
        let longCtx = AlertSubjectContext(subject: longSubj, quote: fx.nvdaQuote, position: fx.nvdaPosition, workingStopPrice: 172.00)
        let longStopRule = try AlertRule(
            id: "long-stop",
            subject: longSubj,
            condition: catalog.makeDefaultCondition(for: .nearMyStop, context: longCtx)
        )
        #expect(longStopRule.chartLevelPrice == 173.72)
        let ratchetedStop = try Order(
            id: "o-ratchet",
            orderId: 4_099,
            accountId: "DU0000000",
            contract: fx.nvdaContract,
            side: .sell,
            orderType: "TRAIL",
            totalQuantity: 600,
            trailStopPrice: 180.00,
            status: .submitted
        )
        let ratchetedSnap = AlertMarketSnapshot(
            timestamp: fri.easternDate(hour: 14, minute: 0),
            quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: 185.00, previousClose: 178.39, feedKind: .live)],
            positionsById: ["NVDA": fx.nvdaPosition],
            workingOrders: [ratchetedStop]
        )
        // Stop 180.00 * 1.01 = 181.80 -> (181.80 / 185.00 - 1) = -1.73% -> "1.7% below the market":
        #expect(AlertEvaluator.statusLine(for: longStopRule, snapshot: ratchetedSnap) == "1.7% below the market")

        // 3) `MissedAlertScanner` enforces true condition direction:
        // If NVDA was ALREADY below 173.72 (`lastEvaluatedValue = 173.00`) when Keel closed and rallied UP to 176.00,
        // a downside `Near My Stop` alert must NOT report a false "rose above" missed alert!
        let alreadyNearStop = longStopRule.copying(lastEvaluatedValue: .some(173.00))
        let rallyBars = [
            Bar(timestamp: fri.easternDate(hour: 9, minute: 35), open: 173.10, high: 176.00, low: 173.00, close: 175.80, volume: 800_000, interval: .minute1, session: "regular")
        ]
        let noFalseRallyScan = MissedAlertScanner.scanClosedGap(
            rules: [alreadyNearStop],
            closedAt: thu.easternDate(hour: 20, minute: 10),
            openedAt: fri.easternDate(hour: 9, minute: 45),
            oneMinuteBarsBySymbol: ["NVDA": rallyBars]
        )
        #expect(noFalseRallyScan.crossings.isEmpty)

        // And across a multi-day closed gap, `.losesMoreThanToday` ($3,000 on 600 sh = -$5/sh from that day's `previousClose`) uses Monday's `previousClose` (190.00 -> 185.00):
        let dailyLossRule = try AlertRule(
            id: "gap-daily-loss",
            subject: longSubj,
            condition: AlertCondition(kind: .losesMoreThanToday, parameters: [.value: .number(3_000)], capturedReferencePrice: 178.39),
            lastEvaluatedValue: 184.00
        )
        let multiDayBars = [
            Bar(timestamp: fri.easternDate(hour: 15, minute: 55), open: 189.50, high: 190.20, low: 189.40, close: 190.00, volume: 900_000, interval: .minute1, session: "regular"),
            Bar(timestamp: mon.easternDate(hour: 9, minute: 40), open: 188.00, high: 188.10, low: 184.60, close: 184.80, volume: 1_100_000, interval: .minute1, session: "regular")
        ]
        let multiDayScan = MissedAlertScanner.scanClosedGap(
            rules: [dailyLossRule],
            closedAt: thu.easternDate(hour: 20, minute: 10),
            openedAt: mon.easternDate(hour: 9, minute: 50),
            oneMinuteBarsBySymbol: ["NVDA": multiDayBars],
            previousCloseBySymbolAndTradeDate: ["NVDA": [fri: 178.39, mon: 190.00]]
        )
        #expect(multiDayScan.crossings.count == 1)
        #expect(multiDayScan.crossings[0].tradeDate == mon)
        #expect(multiDayScan.crossings[0].crossingPrice == 185.00)
    }

    // MARK: - 9. Review Findings: After-Hours Today %, First-Tick Extreme, 1h Indicator Parity, Non-Penny Ticks & Editor Wake-Up

    @Test("After-hours Today % move, first-tick high break, 1h nowText/live indicators, sub-penny/nickel minTicks, Edit wake-up, and FastMoveWindow anchor hold")
    func afterHoursPctFirstTickHighIndicatorParityNonPennyTicksAndEditorWake() throws {
        let fx = try makeCanonicalFixture()
        let catalog = AlertKindCatalog.shared
        let fri = TradeDate.canonicalMockToday
        let nvdaSubj = try AlertSubject.forContract(fx.nvdaContract)

        // 1) After-hours `Up More Than 5% Today` compares against `previousClose` (178.39 * 1.05 = 187.31), NOT 4:00 PM `regularClose` (184.35):
        let up5Rule = try AlertRule(
            id: "up5-ah",
            subject: nvdaSubj,
            condition: AlertCondition(kind: .upMoreThanPct, parameters: [.value: .number(5.0)], capturedReferencePrice: 178.39),
            hours: .preMarketToAfterHours,
            lastEvaluatedValue: 3.34
        )
        let ahQuote = Quote(symbol: "NVDA", last: 187.50, previousClose: 178.39, regularClose: 184.35, feedKind: .live)
        let ahRes = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: [up5Rule]),
            snapshot: AlertMarketSnapshot(timestamp: fri.easternDate(hour: 16, minute: 5), quotesBySymbol: ["NVDA": ahQuote])
        )
        #expect(ahRes.deliveries.count == 1)

        // 2) `Breaks Today's High 185.83` fires even when IB updates `q.high` simultaneously with `q.last` (`186.10`) on the first evaluated tick:
        let hiCtx = AlertSubjectContext(subject: nvdaSubj, quote: fx.nvdaQuote)
        let hiRule = try AlertRule(
            id: "hi-break",
            subject: nvdaSubj,
            condition: catalog.makeDefaultCondition(for: .breaksTodayHigh, context: hiCtx)
        )
        let simultaneousHighQuote = Quote(symbol: "NVDA", last: 186.10, high: 186.10, low: 180.33, previousClose: 178.39, feedKind: .live)
        let hiRes = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: [hiRule]),
            snapshot: AlertMarketSnapshot(timestamp: fri.easternDate(hour: 13, minute: 55), quotesBySymbol: ["NVDA": simultaneousHighQuote])
        )
        #expect(hiRes.deliveries.count == 1)

        // 3) `nowText` for `1h` RSI & Bollinger matches the aggregated `1h` preview series (not raw `5m` bars),
        // `.bollinger` `.onBarClose` ignores intra-bar live spikes until `.live` is chosen, `.rsi` re-arms across multi-bar dips,
        // and `liveDailyMovingAverageThreshold` gives identical Friday thresholds before and after Friday's daily bar exists:
        let fullCtx = AlertSubjectContext(
            subject: nvdaSubj,
            quote: fx.nvdaQuote,
            dailyBars: fx.dailyBars,
            fiveMinuteBars: fx.tenDayFiveMinuteBars
        )
        let previewDataset = AlertPreviewDataset(
            symbol: "NVDA",
            hours: .preMarketToAfterHours,
            fiveMinuteBars: fx.tenDayFiveMinuteBars,
            dailyBars: fx.dailyBars,
            currentQuotePreviousClose: fx.nvdaQuote.previousClose,
            currentTradeDate: fri
        )
        let expected1hRSI = try #require(Indicators.rsi(previewDataset.oneHourBars.map(\.bar), period: 14).compactMap({ $0 }).last)
        let now1hRSI = catalog.nowText(
            for: .rsi,
            parameters: [.direction: .choice("up"), .value: .number(70), .interval: .choice("1h")],
            context: fullCtx
        )
        #expect(now1hRSI == "RSI now \(KeelFormat.decimal(expected1hRSI, decimals: 0))")

        let expected1hBB = try #require(Indicators.bollinger(previewDataset.oneHourBars.map(\.bar), period: 20, width: 2.0, useSampleStdDev: false).compactMap({ $0 }).last)
        let now1hBB = catalog.nowText(
            for: .bollinger,
            parameters: [.direction: .choice("up"), .interval: .choice("1h")],
            context: fullCtx
        )
        #expect(now1hBB == "band now \(KeelFormat.decimal(expected1hBB.lower, decimals: 2)) \u{2013} \(KeelFormat.decimal(expected1hBB.upper, decimals: 2))")

        // Pre-market dailyBars (without today's forming daily bar) yields the exact same MA/EMA thresholds as with today's bar:
        let preOpenDaily = Array(fx.dailyBars.dropLast())
        #expect(
            AlertKindCatalog.liveDailyMovingAverageThreshold(dailyBars: preOpenDaily, period: 20, exponential: false, forTradeDate: fri)
                == AlertKindCatalog.liveDailyMovingAverageThreshold(dailyBars: fx.dailyBars, period: 20, exponential: false, forTradeDate: fri)
        )
        #expect(
            AlertKindCatalog.liveDailyMovingAverageThreshold(dailyBars: preOpenDaily, period: 20, exponential: true, forTradeDate: fri)
                == AlertKindCatalog.liveDailyMovingAverageThreshold(dailyBars: fx.dailyBars, period: 20, exponential: true, forTradeDate: fri)
        )

        // `.bollinger` `.onBarClose` vs `.live` & `.rsi` multi-bar dip-and-recross without intermediate poll:
        let calm1hBars = previewDataset.oneHourBars.map(\.bar)
        let last1h = try #require(calm1hBars.last)
        let calmBB = try #require(Indicators.bollinger(calm1hBars, period: 20, width: 2.0, useSampleStdDev: false).last ?? nil)
        if last1h.high < calmBB.upper {
            let onCloseBoll = try AlertRule(
                id: "boll-close",
                subject: nvdaSubj,
                condition: AlertCondition(kind: .bollinger, parameters: [.direction: .choice("up"), .interval: .choice("1h")], indicatorTiming: .onBarClose)
            )
            let liveBoll = try AlertRule(
                id: "boll-live",
                subject: nvdaSubj,
                condition: AlertCondition(kind: .bollinger, parameters: [.direction: .choice("up"), .interval: .choice("1h")], indicatorTiming: .live)
            )
            let spikeQuote = Quote(symbol: "NVDA", last: calmBB.upper + 5.0, feedKind: .live)
            let bollSnap = AlertMarketSnapshot(
                timestamp: last1h.timestamp.addingTimeInterval(600),
                quotesBySymbol: ["NVDA": spikeQuote],
                barsBySeries: [AlertBarSeriesKey(symbol: "NVDA", interval: .hour1): calm1hBars]
            )
            let bollRes = AlertEvaluator.evaluate(state: AlertEngineState(rules: [onCloseBoll, liveBoll]), snapshot: bollSnap)
            #expect(bollRes.deliveries.compactMap(\.alertId) == ["boll-live"])
        }

        // Multi-bar RSI dip-and-recross in a single multi-bar update:
        var baseBars: [Bar] = []
        for i in 0..<18 {
            let c = 100.0 + (i.isMultiple(of: 2) ? 0.3 : -0.3)
            baseBars.append(Bar(timestamp: fri.addingCalendarDays(-3).easternDate(minuteOfDay: 570 + i * 30), open: c, high: c + 0.2, low: c - 0.2, close: c, volume: 100_000, interval: .hour1))
        }
        let barA = Bar(timestamp: fri.easternDate(hour: 10, minute: 30), open: 100.0, high: 112.0, low: 100.0, close: 111.5, volume: 200_000, interval: .hour1) // RSI ~50 -> > 70
        let barB = Bar(timestamp: fri.easternDate(hour: 11, minute: 30), open: 111.5, high: 111.5, low: 95.0, close: 95.5, volume: 200_000, interval: .hour1)  // RSI < 68 (dips > 2 pts!)
        let barC = Bar(timestamp: fri.easternDate(hour: 12, minute: 30), open: 95.5, high: 129.0, low: 95.5, close: 128.5, volume: 200_000, interval: .hour1) // RSI > 70 again!
        let rsiMultiRule = try AlertRule(
            id: "rsi-multi",
            subject: nvdaSubj,
            condition: AlertCondition(kind: .rsi, parameters: [.direction: .choice("up"), .value: .number(70), .interval: .choice("1h")]),
            repeatRule: .everyTime
        )
        let stepA = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: [rsiMultiRule]),
            snapshot: AlertMarketSnapshot(timestamp: barA.timestamp.addingTimeInterval(3_600), barsBySeries: [AlertBarSeriesKey(symbol: "NVDA", interval: .hour1): baseBars + [barA]])
        )
        #expect(stepA.deliveries.count == 1)
        // Next poll arrives at 1:30 PM with both `barB` (dip) and `barC` (new cross): must re-arm from `barB` and sound on `barC`!
        let stepC = AlertEvaluator.evaluate(
            state: stepA.state,
            snapshot: AlertMarketSnapshot(timestamp: barC.timestamp.addingTimeInterval(3_600), barsBySeries: [AlertBarSeriesKey(symbol: "NVDA", interval: .hour1): baseBars + [barA, barB, barC]])
        )
        #expect(stepC.deliveries.count == 1)

        // 4) Sub-penny (`0.0001`) re-arm band & nickel-tick (`0.05`) `movingLevel` snapping, plus `Edit Alert` waking `.turnedItselfOff`:
        let subPennySubj = try AlertSubject.stock("SNDL", minTick: 0.0001)
        var subState = AlertEngineState(
            rules: [
                try AlertRule(id: "sub", subject: subPennySubj, condition: .priceAbove(0.5000), repeatRule: .everyTime, lastEvaluatedValue: 0.4950)
            ]
        )
        subState = AlertEvaluator.evaluate(
            state: subState,
            snapshot: AlertMarketSnapshot(timestamp: fri.easternDate(hour: 10, minute: 0), quotesBySymbol: ["SNDL": Quote(symbol: "SNDL", last: 0.5001, feedKind: .live)])
        ).state
        #expect(!subState.rules[0].isArmed)
        // 0.05% of 0.5000 = 0.00025 -> ceil to 0.0001 = 0.0003 -> must dip to 0.4997 (0.4999 must NOT re-arm!):
        let subShallow = AlertEvaluator.evaluate(
            state: subState,
            snapshot: AlertMarketSnapshot(timestamp: fri.easternDate(hour: 10, minute: 6), quotesBySymbol: ["SNDL": Quote(symbol: "SNDL", last: 0.4999, feedKind: .live)])
        )
        #expect(!subShallow.state.rules[0].isArmed)
        let subDeep = AlertEvaluator.evaluate(
            state: subShallow.state,
            snapshot: AlertMarketSnapshot(timestamp: fri.easternDate(hour: 10, minute: 7), quotesBySymbol: ["SNDL": Quote(symbol: "SNDL", last: 0.4997, feedKind: .live)])
        )
        #expect(subDeep.state.rules[0].isArmed)

        let nickelOpt = try Contract(
            symbol: "AAPL",
            kind: .option,
            option: try OptionSpec(expiry: "20261218", strike: 220, right: .call),
            minTick: 0.05
        )
        let nickelRule = try AlertRule(
            id: "nickel",
            subject: try AlertSubject.forContract(nickelOpt),
            condition: AlertCondition(kind: .optionPriceAbove, parameters: [.value: .number(4.50)])
        )
        let movedNickel = nickelRule.movingLevel(to: 4.92, currentPrice: 4.40)
        #expect(movedNickel.chartLevelPrice == 4.90)

        // Editing a self-stopped `Only Once` rule to `Every Time` wakes it back up while keeping its sound record (`ALERTS.md` §2.5):
        var selfOffRule = try AlertRule(id: "wake-edit", subject: nvdaSubj, condition: .priceAbove(185.00), repeatRule: .onlyOnce, lastEvaluatedValue: 184.35)
        let firedOnce = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: [selfOffRule]),
            snapshot: AlertMarketSnapshot(timestamp: fri.easternDate(hour: 13, minute: 53), quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: 185.10, feedKind: .live)])
        )
        selfOffRule = firedOnce.state.rules[0]
        #expect(!selfOffRule.isEnabled && selfOffRule.offReason == .turnedItselfOff && selfOffRule.sounds.count == 1)
        let wokenRule = try selfOffRule.updatingFromEditor(
            subject: selfOffRule.subject,
            condition: selfOffRule.condition,
            repeatRule: .everyTime,
            hours: selfOffRule.hours,
            note: "Keep watching",
            currentlyMet: true
        )
        #expect(wokenRule.isEnabled && wokenRule.offReason == nil && !wokenRule.isArmed && wokenRule.sounds.count == 1)

        // 5) `FastMoveWindow` with `retentionSeconds == 180` (`3m`) retains one anchor sample across 10-second tick spacing without dropping back to `.warmingUp`:
        var tightWin = FastMoveWindow(retentionSeconds: 180)
        let baseT = fri.easternDate(hour: 11, minute: 0, second: 0)
        for step in 0...18 {
            tightWin.record(price: 100.0, timestamp: baseT.addingTimeInterval(Double(step * 10)), feedKind: .live)
        }
        tightWin.record(price: 102.0, timestamp: baseT.addingTimeInterval(185), feedKind: .live)
        if case .ready(let ref, let cur, _) = tightWin.evaluate(windowMinutes: 3, now: baseT.addingTimeInterval(185)) {
            #expect(ref == 100.0 && cur == 102.0)
        } else {
            Issue.record("Expected FastMoveWindow to preserve continuous 3-minute coverage across 10s sample spacing.")
        }
    }

    // MARK: - 10. T22 Contract-Driven Option Alert Sessions (AAPL Extended vs KO Regular-Only)

    @Test("Option contract alerts follow extended vs regular-only contract hours across Tue Dec 22 2026 moments")
    func extendedVsRegularOnlyOptionAlertSessions() throws {
        let tueDec22 = TradeDate(year: 2026, month: 12, day: 22)
        let extOptionTrading = "20261222:0730-20261222:0925;20261222:0930-20261222:1615;20261223:0730-20261223:0925;20261223:0930-20261223:1615;20261224:0730-20261224:0925;20261224:0930-20261224:1315"
        let aaplOptionLiquid = "20261222:0930-20261222:1600;20261223:0930-20261223:1600;20261224:0930-20261224:1300"
        let koOptionHours = "20261222:0930-20261222:1600;20261223:0930-20261223:1600;20261224:0930-20261224:1300"

        let aaplOpt = try Contract.option(
            underlying: "AAPL",
            expiry: "20261231",
            strike: 225,
            right: .call,
            tradingHours: extOptionTrading,
            liquidHours: aaplOptionLiquid
        )
        let koOpt = try Contract.option(
            underlying: "KO",
            expiry: "20261231",
            strike: 65,
            right: .call,
            tradingHours: koOptionHours,
            liquidHours: koOptionHours
        )

        let aaplSubj = try AlertSubject.forContract(aaplOpt)
        let koSubj = try AlertSubject.forContract(koOpt)

        #expect(AlertHoursChoice.preMarketToAfterHours.effectiveSessions(for: aaplSubj, conditionKind: .optionPriceAbove) == [.pre, .regular, .after])
        #expect(AlertHoursChoice.allSessions.effectiveSessions(for: aaplSubj, conditionKind: .optionPriceAbove) == [.pre, .regular, .after])
        #expect(AlertHoursChoice.regularOnly.effectiveSessions(for: aaplSubj, conditionKind: .optionPriceAbove) == [.regular])
        #expect(AlertHoursChoice.preMarketToAfterHours.effectiveSessions(for: koSubj, conditionKind: .optionPriceAbove) == [.regular])

        let aaplRule = try AlertRule(
            id: "aapl-opt",
            subject: aaplSubj,
            condition: AlertCondition(kind: .optionPriceAbove, parameters: [.value: .number(5.00)]),
            repeatRule: .everyTime,
            hours: .preMarketToAfterHours,
            lastEvaluatedValue: 4.50
        )
        let koRule = try AlertRule(
            id: "ko-opt",
            subject: koSubj,
            condition: AlertCondition(kind: .optionPriceAbove, parameters: [.value: .number(2.00)]),
            repeatRule: .everyTime,
            hours: .preMarketToAfterHours,
            lastEvaluatedValue: 1.50
        )

        func snapshotAt(hour: Int, minute: Int, aaplMid: Double, koMid: Double) -> AlertMarketSnapshot {
            AlertMarketSnapshot(
                timestamp: tueDec22.easternDate(hour: hour, minute: minute),
                quotesByContractId: [
                    aaplOpt.id: Quote(symbol: "AAPL", last: aaplMid, bid: aaplMid - 0.05, ask: aaplMid + 0.05, feedKind: .live),
                    koOpt.id: Quote(symbol: "KO", last: koMid, bid: koMid - 0.05, ask: koMid + 0.05, feedKind: .live)
                ]
            )
        }

        // 7:29 AM: both outside hours; AAPL opens 7:30 AM ET, KO opens 9:30 AM ET
        let s729 = snapshotAt(hour: 7, minute: 29, aaplMid: 5.20, koMid: 2.20)
        #expect(AlertEvaluator.statusLine(for: aaplRule, snapshot: s729) == "Outside its hours \u{00B7} from 7:30 AM ET")
        #expect(AlertEvaluator.statusLine(for: koRule, snapshot: s729) == "Options trade in regular hours only \u{00B7} from 9:30 AM ET")
        #expect(AlertEvaluator.evaluate(state: AlertEngineState(rules: [aaplRule, koRule]), snapshot: s729).deliveries.isEmpty)

        // 7:30 AM: AAPL option sounds in pre-market; KO option stays silent
        let s730 = snapshotAt(hour: 7, minute: 30, aaplMid: 5.20, koMid: 2.20)
        let res730 = AlertEvaluator.evaluate(state: AlertEngineState(rules: [aaplRule, koRule]), snapshot: s730)
        #expect(res730.deliveries.compactMap(\.alertId) == ["aapl-opt"])

        // 9:25 AM: 5-minute pre-open pause — AAPL option is outside hours until 9:30 AM ET
        let s925 = snapshotAt(hour: 9, minute: 25, aaplMid: 5.20, koMid: 2.20)
        #expect(AlertEvaluator.statusLine(for: aaplRule, snapshot: s925) == "Outside its hours \u{00B7} from 9:30 AM ET")
        #expect(AlertEvaluator.evaluate(state: AlertEngineState(rules: [aaplRule, koRule]), snapshot: s925).deliveries.isEmpty)

        // 9:30 AM: both AAPL and KO options sound in regular hours
        let s930 = snapshotAt(hour: 9, minute: 30, aaplMid: 5.20, koMid: 2.20)
        let res930 = AlertEvaluator.evaluate(state: AlertEngineState(rules: [aaplRule, koRule]), snapshot: s930)
        #expect(Set(res930.deliveries.compactMap(\.alertId)) == ["aapl-opt", "ko-opt"])

        // 4:00 PM & 4:14 PM: AAPL option sounds in its 4:00–4:15 PM extended tail; KO option is closed
        for min in [0, 14] {
            let sAfter = snapshotAt(hour: 16, minute: min, aaplMid: 5.20, koMid: 2.20)
            let resAfter = AlertEvaluator.evaluate(state: AlertEngineState(rules: [aaplRule, koRule]), snapshot: sAfter)
            #expect(resAfter.deliveries.compactMap(\.alertId) == ["aapl-opt"])
        }

        // 4:15 PM: AAPL option closes until Wed 7:30 AM ET
        let s415 = snapshotAt(hour: 16, minute: 15, aaplMid: 5.20, koMid: 2.20)
        #expect(AlertEvaluator.statusLine(for: aaplRule, snapshot: s415) == "Outside its hours \u{00B7} from Wed 7:30 AM ET")
        #expect(AlertEvaluator.evaluate(state: AlertEngineState(rules: [aaplRule, koRule]), snapshot: s415).deliveries.isEmpty)

        // AlertPreviewDataset clamps covered sessions to the option's schedule profile (regular-only drops pre/after; extended drops overnight):
        let mixedBars: [Bar] = [
            Bar(timestamp: tueDec22.easternDate(hour: 2, minute: 0), open: 1.0, high: 1.1, low: 0.9, close: 1.0, volume: 10, interval: .minute5, session: SessionKind.overnight.rawValue),
            Bar(timestamp: tueDec22.easternDate(hour: 8, minute: 0), open: 2.0, high: 2.1, low: 1.9, close: 2.0, volume: 10, interval: .minute5, session: SessionKind.pre.rawValue),
            Bar(timestamp: tueDec22.easternDate(hour: 10, minute: 0), open: 3.0, high: 3.1, low: 2.9, close: 3.0, volume: 10, interval: .minute5, session: SessionKind.regular.rawValue),
            Bar(timestamp: tueDec22.easternDate(hour: 16, minute: 5), open: 4.0, high: 4.1, low: 3.9, close: 4.0, volume: 10, interval: .minute5, session: SessionKind.after.rawValue)
        ]
        let koPreviewData = AlertPreviewDataset(
            symbol: "KO",
            hours: .allSessions,
            fiveMinuteBars: mixedBars,
            currentTradeDate: tueDec22,
            schedule: koOpt.sessionSchedule(timeZoneId: "US/Eastern")
        )
        #expect(koPreviewData.displayedOneHourBars.count == 1)
        #expect(koPreviewData.displayedOneHourBars.first?.session == SessionKind.regular.rawValue)

        let aaplPreviewData = AlertPreviewDataset(
            symbol: "AAPL",
            hours: .allSessions,
            fiveMinuteBars: mixedBars,
            currentTradeDate: tueDec22,
            schedule: aaplOpt.sessionSchedule(timeZoneId: "US/Eastern")
        )
        #expect(aaplPreviewData.displayedOneHourBars.count == 3)
        #expect(!aaplPreviewData.displayedOneHourBars.contains { $0.session == SessionKind.overnight.rawValue })
    }

    @Test("A28, A29, A30: buttons and sentences say the same number, a fall ends below 100 %, and one day is a day")
    func percentsAndDays() throws {
        let catalog = AlertKindCatalog.shared
        let context = AlertSubjectContext(subject: .account)
        for (kind, start) in [(AlertKindId.upMoreThanPct, "Up More Than "), (.downMoreThanPct, "Down More Than ")] {
            #expect(catalog.buttonTitle(for: kind, parameters: [.value: .number(5)], context: context) == start + "5%")
            #expect(catalog.buttonTitle(for: kind, parameters: [.value: .number(5.5)], context: context) == start + "5.5%")
        }
        #expect(catalog.buttonTitle(for: .pullbackFromHigh, parameters: [.value: .number(2.5)], context: context) == "Pulls Back 2.5% From Its High")
        for kind in [AlertKindId.downMoreThanPct, .fastFall, .pullbackFromHigh] {
            let field = try #require(catalog.spec(for: kind).fields[.value])
            #expect(field.parseNumber("99.9") == 99.9)
            #expect(field.parseNumber("100") == nil)
        }
        #expect(catalog.spec(for: .marginCushionBelow).fields[.value]?.parseNumber("100") == nil)
        #expect(catalog.spec(for: .upMoreThanPct).fields[.value]?.parseNumber("150") == 150)
        #expect(catalog.summaryText(for: .daysBeforeExpiry, parameters: [.value: .number(1)], context: context).hasSuffix(": 1 day before it expires"))
        #expect(catalog.summaryText(for: .daysBeforeExpiry, parameters: [.value: .number(2)], context: context).hasSuffix(": 2 days before it expires"))
    }
}
