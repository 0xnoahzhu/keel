import Foundation
import Testing
@testable import KeelDomain

@Suite("KeelDomain T05 — Portfolio, Account Figures, What-If Stress Test, and Risk Alerts")
struct PortfolioAndAccountTests {

    // MARK: - Canonical `DATA-KIT` v1.1 (`DU0000000`) Fixture

    private struct CanonicalPortfolioFixture {
        let account: AccountFigures
        var positions: [Position]
        let quotes: [String: Quote]
        let betas: [String: Double]
        let todaysFills: [OrderExecution]
        let workingOrders: [Order]
    }

    private func makeCanonicalFixture() throws -> CanonicalPortfolioFixture {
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
            dayTradesRemainingWindow: [3, 3, 3, 3],
            asOfLabel: "1:50 PM",
            lookAhead: MarginLookAhead(
                atLabel: "4:00 PM",
                atMinute: 960,
                initialMargin: 168_410.00,
                maintenanceMargin: 131_940.00,
                excessLiquidity: 116_900.30,
                availableFunds: 80_430.50
            ),
            postExpiration: PostExpirationOutlook(
                expiryLabel: "Dec 18",
                margin: 117_180.00,
                excessLiquidity: 131_660.30
            )
        )

        let nvda = try Contract.stock("NVDA", conId: 4_815_747, name: "NVIDIA Corp", primaryExchange: "NASDAQ")
        let aapl = try Contract.stock("AAPL", conId: 265_598, name: "Apple Inc", primaryExchange: "NASDAQ")
        let msft = try Contract.stock("MSFT", conId: 272_093, name: "Microsoft Corp", primaryExchange: "NASDAQ")
        let meta = try Contract.stock("META", conId: 107_113_386, name: "Meta Platforms Inc", primaryExchange: "NASDAQ")
        let spy = try Contract.etf("SPY", conId: 756_733, name: "SPDR S&P 500 ETF Trust", primaryExchange: "ARCA")
        let qqq = try Contract.etf("QQQ", conId: 320_227_571, name: "Invesco QQQ Trust", primaryExchange: "NASDAQ")
        let amd = try Contract.stock("AMD", conId: 4_391, name: "Advanced Micro Devices", primaryExchange: "NASDAQ")
        let tslaPut = try Contract.option(
            underlying: "TSLA",
            expiry: "20261218",
            strike: 340,
            right: .put,
            multiplier: 100
        )

        let positions: [Position] = [
            try Position(id: "NVDA", contract: nvda, quantity: 600, averagePrice: 176.20, marketPrice: 184.35, previousClose: 178.39),
            try Position(id: "AAPL", contract: aapl, quantity: 300, averagePrice: 214.50, marketPrice: 221.26, previousClose: 226.10),
            try Position(id: "MSFT", contract: msft, quantity: 120, averagePrice: 430.10, marketPrice: 451.55, previousClose: 447.92),
            try Position(id: "META", contract: meta, quantity: 40, averagePrice: 588.00, marketPrice: 602.78, previousClose: 607.89),
            try Position(id: "SPY", contract: spy, quantity: 200, averagePrice: 571.30, marketPrice: 613.30, previousClose: 606.51),
            try Position(id: "QQQ", contract: qqq, quantity: 100, averagePrice: 498.00, marketPrice: 535.33, previousClose: 527.63),
            try Position(id: "AMD", contract: amd, quantity: 400, averagePrice: 129.40, marketPrice: 141.12, previousClose: 136.80),
            try Position(
                id: "TSLA-P340",
                contract: tslaPut,
                quantity: -2,
                averagePrice: 9.80,
                marketPrice: 8.95,
                previousClose: 8.85,
                greeks: OptionGreeks(
                    impliedVolatility: 0.46,
                    delta: -0.38,
                    gamma: 0.012,
                    theta: -0.29,
                    vega: 0.31,
                    optionPrice: 8.95,
                    underlyingPrice: 346.77
                )
            )
        ]

        let quotes: [String: Quote] = [
            "NVDA": Quote(symbol: "NVDA", last: 184.35, bid: 184.34, ask: 184.36, high: 185.20, low: 180.10, previousClose: 178.39, volume: 123_600_000, optionImpliedVolatility: 0.48),
            "AAPL": Quote(symbol: "AAPL", last: 221.26, bid: 221.25, ask: 221.27, high: 223.10, low: 218.20, previousClose: 226.10, volume: 38_400_000, optionImpliedVolatility: 0.27),
            "MSFT": Quote(symbol: "MSFT", last: 451.55, bid: 451.50, ask: 451.60, high: 453.00, low: 447.80, previousClose: 447.92, volume: 14_200_000, optionImpliedVolatility: 0.24),
            "META": Quote(symbol: "META", last: 602.78, bid: 602.70, ask: 602.85, high: 607.00, low: 600.10, previousClose: 607.89, volume: 9_100_000, optionImpliedVolatility: 0.36),
            "SPY": Quote(symbol: "SPY", last: 613.30, bid: 613.29, ask: 613.31, high: 616.72, low: 610.25, previousClose: 606.51, volume: 46_250_000, optionImpliedVolatility: 0.15),
            "QQQ": Quote(symbol: "QQQ", last: 535.33, bid: 535.32, ask: 535.34, high: 538.39, low: 530.05, previousClose: 527.63, volume: 31_790_000, optionImpliedVolatility: 0.19),
            "AMD": Quote(symbol: "AMD", last: 141.12, bid: 141.10, ask: 141.14, high: 142.00, low: 138.40, previousClose: 136.80, volume: 29_500_000, optionImpliedVolatility: 0.52),
            "TSLA": Quote(symbol: "TSLA", last: 346.77, bid: 346.72, ask: 346.82, high: 349.10, low: 344.20, previousClose: 347.99, volume: 65_100_000, optionImpliedVolatility: 0.46)
        ]

        let betas: [String: Double] = [
            "NVDA": 1.72,
            "AAPL": 1.12,
            "MSFT": 0.94,
            "META": 1.28,
            "SPY": 1.00,
            "QQQ": 1.14,
            "AMD": 1.85,
            "TSLA": 2.05
        ]

        let baseNow = TestClock.canonicalNow
        let todaysFills: [OrderExecution] = [
            try OrderExecution(
                id: "f1",
                execId: "f1",
                orderId: 3_001,
                contract: aapl,
                side: .sell,
                quantity: 50,
                price: 222.80,
                venue: "ARCA",
                timestamp: baseNow.addingTimeInterval(-64 * 60),
                session: "regular",
                tradeDayOffset: 0,
                commission: 2.40,
                realizedPnL: 412.60,
                source: .ibGateway
            ),
            try OrderExecution(
                id: "f2",
                execId: "f2",
                orderId: 3_002,
                contract: nvda,
                side: .buy,
                quantity: 100,
                price: 181.20,
                venue: "NASDAQ",
                timestamp: baseNow.addingTimeInterval(-251 * 60),
                session: "regular",
                tradeDayOffset: 0,
                commission: 0.50,
                realizedPnL: nil,
                source: .ibGateway
            ),
            try OrderExecution(
                id: "f3",
                execId: "f3",
                orderId: 3_003,
                contract: amd,
                side: .buy,
                quantity: 50,
                price: 138.90,
                venue: "ARCA",
                timestamp: baseNow.addingTimeInterval(-457 * 60),
                session: "pre",
                tradeDayOffset: 0,
                commission: 0.35,
                realizedPnL: nil,
                source: .ibGateway
            )
        ]

        let workingOrders: [Order] = [
            try Order(
                id: "o1",
                orderId: 4_021,
                contract: nvda,
                side: .sell,
                orderType: "STP",
                totalQuantity: 600,
                auxPrice: 172.00,
                tif: .gtc,
                tradingHours: "regular",
                status: .preSubmitted
            ),
            try Order(
                id: "o2",
                orderId: 4_188,
                contract: amd,
                side: .buy,
                orderType: "LMT",
                totalQuantity: 200,
                limitPrice: 134.00,
                tif: .gtc,
                tradingHours: "extended",
                outsideRth: true,
                status: .submitted
            ),
            try Order(
                id: "o3",
                orderId: 4_102,
                contract: aapl,
                side: .sell,
                orderType: "LMT",
                totalQuantity: 100,
                limitPrice: 238.00,
                tif: .gtc,
                tradingHours: "regular",
                status: .submitted
            ),
            try Order(
                id: "o4",
                orderId: 4_191,
                contract: meta,
                side: .buy,
                orderType: "LMT",
                totalQuantity: 20,
                limitPrice: 596.00,
                tif: .day,
                tradingHours: "regular",
                status: .submitted
            )
        ]

        return CanonicalPortfolioFixture(
            account: account,
            positions: positions,
            quotes: quotes,
            betas: betas,
            todaysFills: todaysFills,
            workingOrders: workingOrders
        )
    }

    // MARK: - 1. Canonical `DATA-KIT` v1.1 & `KD-FIX` Figures

    @Test("Canonical DATA-KIT v1.1 positions reproduce day P&L +5,640.20, NVDA +3,295.00, TSLA put −20.00, and 3-position 92.9% net-liq share")
    func canonicalDataKitFigures() throws {
        let fixture = try makeCanonicalFixture()
        let rows = PortfolioCalculator.positionRows(
            positions: fixture.positions,
            quotesBySymbol: fixture.quotes,
            account: fixture.account,
            workingOrders: fixture.workingOrders,
            todaysFills: fixture.todaysFills,
            betasBySymbol: fixture.betas,
            referenceTradeDate: .canonicalMockToday
        )
        #expect(rows.count == 8)

        let byId = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        let nvda = try #require(byId["NVDA"])
        let aapl = try #require(byId["AAPL"])
        let msft = try #require(byId["MSFT"])
        let meta = try #require(byId["META"])
        let spy = try #require(byId["SPY"])
        let qqq = try #require(byId["QQQ"])
        let amd = try #require(byId["AMD"])
        let tslaPut = try #require(byId["TSLA-P340"])

        // Exact KD-FIX §2 daily P&L per position and U+2212 formatting.
        #expect(nvda.dayPnL == 3_295.00)
        #expect(KeelFormat.signed(nvda.dayPnL) == "+3,295.00")
        #expect(aapl.dayPnL == -1_617.00)
        #expect(KeelFormat.signed(aapl.dayPnL) == "\u{2212}1,617.00")
        #expect(msft.dayPnL == 435.60)
        #expect(meta.dayPnL == -204.40)
        #expect(spy.dayPnL == 1_358.00)
        #expect(qqq.dayPnL == 770.00)
        #expect(amd.dayPnL == 1_623.00)
        #expect(tslaPut.dayPnL == -20.00)
        #expect(KeelFormat.signed(tslaPut.dayPnL) == "\u{2212}20.00")
        #expect(tslaPut.changePercent == 1.13)

        // Totals across all 8 positions.
        let totals = PortfolioCalculator.totals(for: rows)
        #expect(totals.count == 8)
        #expect(totals.dayPnL == 5_640.20)
        #expect(KeelFormat.signed(totals.dayPnL) == "+5,640.20")
        #expect(totals.unrealizedPnL == 27_074.20)
        #expect(totals.stockValue == 487_926.20)
        #expect(totals.optionValue == -1_790.00)
        #expect(totals.marketValue == 486_136.20)

        // First 3 positions (NVDA 44.45% + AAPL 26.67% + MSFT 21.78%) = 92.90% ("92.9%").
        #expect(nvda.percentOfNetLiquidation == 44.45)
        #expect(aapl.percentOfNetLiquidation == 26.67)
        #expect(msft.percentOfNetLiquidation == 21.78)
        let firstThreeTotals = PortfolioCalculator.totals(for: Array(rows.prefix(3)))
        #expect(firstThreeTotals.percentOfNetLiquidation == 92.90)
        #expect(KeelFormat.decimal(firstThreeTotals.percentOfNetLiquidation, decimals: 1) + "%" == "92.9%")

        // Beta-weighted SPY deltas, greeks, DTE, realized today, and working order leg classification.
        #expect(nvda.betaWeightedDelta == 310.2)
        #expect(spy.betaWeightedDelta == 200.0)
        #expect(tslaPut.betaWeightedDelta == 88.1)
        #expect(tslaPut.positionDelta == 76.0)
        #expect(tslaPut.positionTheta == 58.0)
        #expect(tslaPut.positionVega == -62.0)
        #expect(tslaPut.daysToExpiry == 14)
        #expect(tslaPut.tableSymbolTitle == "TSLA Dec 18 340 Put")
        #expect(aapl.realizedTodayPnL == 412.60)
        #expect(nvda.hasProtectiveStop)
        #expect(nvda.workingOrderLegs.stop.map(\.id) == ["o1"])
        #expect(aapl.workingOrderLegs.target.map(\.id) == ["o3"])
        #expect(amd.workingOrderLegs.entry.map(\.id) == ["o2"])
        #expect(meta.workingOrderLegs.entry.map(\.id) == ["o4"])
    }

    // MARK: - 2. Beta and Beta-Weighted SPY Delta from IB Daily Bars

    @Test("OLS beta and beta-weighted SPY delta compute deterministically from daily bars")
    func betaFromDailyBars() throws {
        var spyBars: [Bar] = []
        var highBetaBars: [Bar] = []
        var inverseBars: [Bar] = []
        var flatBars: [Bar] = []

        var spyClose = 500.0
        var highClose = 100.0
        var invClose = 200.0
        let baseDate = Date(timeIntervalSince1970: 1_790_000_000)

        for idx in 0..<45 {
            let offset = -45 + idx
            let ts = baseDate.addingTimeInterval(Double(idx) * 86_400)
            if idx > 0 {
                let spyRet = (idx.isMultiple(of: 2) ? 0.012 : -0.008) + Double(idx % 5) * 0.001
                spyClose *= (1.0 + spyRet)
                highClose *= (1.0 + 1.72 * spyRet)
                invClose *= (1.0 - 1.0 * spyRet)
            }
            spyBars.append(Bar(timestamp: ts, open: spyClose, high: spyClose, low: spyClose, close: spyClose, volume: 1_000_000, interval: .day1, tradeDayOffset: offset))
            highBetaBars.append(Bar(timestamp: ts, open: highClose, high: highClose, low: highClose, close: highClose, volume: 500_000, interval: .day1, tradeDayOffset: offset))
            inverseBars.append(Bar(timestamp: ts, open: invClose, high: invClose, low: invClose, close: invClose, volume: 400_000, interval: .day1, tradeDayOffset: offset))
            flatBars.append(Bar(timestamp: ts, open: 50, high: 50, low: 50, close: 50, volume: 100_000, interval: .day1, tradeDayOffset: offset))
        }

        #expect(PortfolioCalculator.beta(assetBars: spyBars, benchmarkBars: spyBars) == 1.0)
        #expect(PortfolioCalculator.beta(assetBars: highBetaBars, benchmarkBars: spyBars) == 1.72)
        #expect(PortfolioCalculator.beta(assetBars: inverseBars, benchmarkBars: spyBars) == -1.0)
        #expect(PortfolioCalculator.beta(assetBars: flatBars, benchmarkBars: spyBars) == 0.0)
        // Flat benchmark has zero variance -> nil rather than NaN/Inf.
        #expect(PortfolioCalculator.beta(assetBars: spyBars, benchmarkBars: flatBars) == nil)
        // Fewer than 3 bars -> nil.
        #expect(PortfolioCalculator.beta(assetBars: Array(highBetaBars.prefix(2)), benchmarkBars: Array(spyBars.prefix(2))) == nil)

        // End-to-end dailyBarsBySymbol integration into positionRows.
        let nvdaContract = try Contract.stock("NVDA")
        let nvdaPos = try Position(id: "NVDA", contract: nvdaContract, quantity: 600, averagePrice: 176.20, marketPrice: 184.35)
        let rows = PortfolioCalculator.positionRows(
            positions: [nvdaPos],
            quotesBySymbol: [
                "NVDA": Quote(symbol: "NVDA", last: 184.35, previousClose: 178.39),
                "SPY": Quote(symbol: "SPY", last: 613.30, previousClose: 606.51)
            ],
            dailyBarsBySymbol: ["SPY": spyBars, "NVDA": highBetaBars]
        )
        let computedRow = try #require(rows.first)
        #expect(computedRow.beta == 1.72)
        #expect(computedRow.betaWeightedDelta == 310.2)
    }

    // MARK: - 3. Underlying Grouping, Pointer-Hover `keepOrder` Stability, and Column Layout

    @Test("Underlying grouping combines shares and options, and pointer-hover keepOrder freezes row order while updating live figures")
    func groupingAndHoverKeepOrderStability() throws {
        var fixture = try makeCanonicalFixture()
        let nvdaCall = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 200, right: .call)
        let nvdaCallPos = try Position(
            id: "NVDA-C200",
            contract: nvdaCall,
            quantity: 5,
            averagePrice: 3.10,
            marketPrice: 4.20,
            previousClose: 3.50,
            greeks: OptionGreeks(impliedVolatility: 0.48, delta: 0.28, gamma: 0.015, theta: -0.18, vega: 0.22, optionPrice: 4.20, underlyingPrice: 184.35)
        )
        fixture.positions.append(nvdaCallPos)

        let initialRows = PortfolioCalculator.positionRows(
            positions: fixture.positions,
            quotesBySymbol: fixture.quotes,
            account: fixture.account,
            todaysFills: fixture.todaysFills,
            betasBySymbol: fixture.betas
        )

        // Filter and underlying grouping check (NVDA has 2 rows: 600 shares + 5 calls -> showsSubtotalRow == true).
        let grouped = PortfolioCalculator.projectPositions(rows: initialRows, filter: .all)
        #expect(grouped.groups.count == 8)
        let nvdaGroup = try #require(grouped.groups.first(where: { $0.underlyingSymbol == "NVDA" }))
        #expect(nvdaGroup.rows.count == 2)
        #expect(nvdaGroup.showsSubtotalRow)
        // NVDA stock dayPnL (+3,295.00) + NVDA call dayPnL (5 * 100 * (4.20 - 3.50) = +350.00) = +3,645.00
        #expect(nvdaGroup.subtotal.dayPnL == 3_645.00)

        let optionsOnly = PortfolioCalculator.projectPositions(rows: initialRows, filter: .options)
        #expect(optionsOnly.rows.count == 2)
        #expect(optionsOnly.rows.allSatisfy { $0.isOption })

        let stocksOnly = PortfolioCalculator.projectPositions(rows: initialRows, filter: .stocks)
        #expect(stocksOnly.rows.count == 7)
        #expect(stocksOnly.rows.allSatisfy { !$0.isOption })

        // Sort descending by live column `.dayPnL` before pointer hover.
        let sortByDayDesc = PortfolioSortDescriptor(column: .dayPnL, direction: .descending)
        let sortedBeforeHover = PortfolioCalculator.projectPositions(
            rows: initialRows,
            sort: sortByDayDesc,
            heldGroupOrder: nil
        )
        let frozenSymbolOrder = sortedBeforeHover.groups.map(\.underlyingSymbol)
        #expect(frozenSymbolOrder.first == "NVDA")
        #expect(frozenSymbolOrder.last == "AAPL")
        #expect(!sortedBeforeHover.isOrderHeldWhilePointing)

        // Tick AAPL higher so its dayPnL jumps from -1,617 to +5,000+ AND add a brand-new AVGO position while pointer hovers.
        var tickedQuotes = fixture.quotes
        tickedQuotes["AAPL"] = Quote(symbol: "AAPL", last: 245.00, previousClose: 226.10)
        tickedQuotes["AVGO"] = Quote(symbol: "AVGO", last: 175.00, previousClose: 168.00)
        let avgoPos = try Position(
            id: "AVGO",
            contract: try Contract.stock("AVGO"),
            quantity: 100,
            averagePrice: 170.00,
            marketPrice: 175.00,
            previousClose: 168.00
        )
        let tickedRows = PortfolioCalculator.positionRows(
            positions: fixture.positions + [avgoPos],
            quotesBySymbol: tickedQuotes,
            account: fixture.account,
            todaysFills: fixture.todaysFills,
            betasBySymbol: fixture.betas
        )

        // While hovering (`heldGroupOrder: frozenSymbolOrder`), existing groups stay locked in `frozenSymbolOrder` and new AVGO appends last, while AAPL's numbers update live!
        let duringHover = PortfolioCalculator.projectPositions(
            rows: tickedRows,
            sort: sortByDayDesc,
            heldGroupOrder: frozenSymbolOrder
        )
        #expect(duringHover.isOrderHeldWhilePointing)
        #expect(duringHover.hintText == "Order held while you point here. Numbers keep updating.")
        #expect(duringHover.groups.map(\.underlyingSymbol) == frozenSymbolOrder + ["AVGO"])
        let liveAAPLDuringHover = try #require(duringHover.rows.first(where: { $0.id == "AAPL" }))
        #expect(liveAAPLDuringHover.lastPrice == 245.00)
        // AAPL dayPnL at 245.00: 300 * 245.00 - 350 * 226.10 - (-50 * 222.80) = 73,500 - 79,135 + 11,140 = +5,505.00
        #expect(liveAAPLDuringHover.dayPnL == 5_505.00)

        // Once pointer leaves (`heldGroupOrder: nil`), AAPL immediately re-sorts ahead of NVDA (+5,505.00 > +3,645.00).
        let afterPointerLeaves = PortfolioCalculator.projectPositions(
            rows: tickedRows,
            sort: sortByDayDesc,
            heldGroupOrder: nil
        )
        #expect(!afterPointerLeaves.isOrderHeldWhilePointing)
        #expect(afterPointerLeaves.hintText == nil)
        #expect(afterPointerLeaves.groups.first?.underlyingSymbol == "AAPL")

        // Column model invariants: Symbol pinned first, bounded resize [defaultWidth, 640], hidden width memory.
        var layout = PortfolioColumnLayout.default
        layout = layout.moving(.symbol, to: 4)
        #expect(layout.visibleColumns.first == .symbol)
        layout = layout.moving(.dayPnL, to: 0)
        #expect(layout.visibleColumns[0] == .symbol)
        #expect(layout.visibleColumns[1] == .dayPnL)
        layout = layout.hiding(.symbol)
        #expect(layout.visibleColumns.first == .symbol)
        layout = layout.resizing(.dayPnL, to: 900).hiding(.dayPnL)
        #expect(!layout.visibleColumns.contains(.dayPnL))
        #expect(layout.width(for: .dayPnL) == 640.0)
        layout = layout.showing(.dayPnL)
        #expect(layout.width(for: .dayPnL) == 640.0)
        layout = layout.resizing(.dayPnL, to: 12)
        #expect(layout.width(for: .dayPnL) == PortfolioColumnId.dayPnL.defaultWidth)
    }

    // MARK: - 4. Full-Close Working-Stop Cancel List vs Partial Reduce

    @Test("Full position close gathers working stops and exit orders for cancellation with must-tick review warnings, while partial reduce cancels nothing")
    func fullCloseWorkingStopCancelList() throws {
        let fixture = try makeCanonicalFixture()
        let nvdaPos = try #require(fixture.positions.first(where: { $0.id == "NVDA" }))
        let nvdaQuote = fixture.quotes["NVDA"]

        // Add a working profit-taking sell limit and an already-cancelling order on NVDA.
        let profitTarget = try Order(
            id: "o5",
            orderId: 4_250,
            contract: nvdaPos.contract,
            side: .sell,
            orderType: "LMT",
            totalQuantity: 200,
            limitPrice: 195.00,
            tif: .gtc,
            status: .submitted
        )
        let alreadyCancelling = try Order(
            id: "o6",
            orderId: 4_251,
            contract: nvdaPos.contract,
            side: .sell,
            orderType: "STP",
            totalQuantity: 100,
            auxPrice: 170.00,
            tif: .gtc,
            status: .pendingCancel
        )
        let allOrders = fixture.workingOrders + [profitTarget, alreadyCancelling]

        let fullClose = PortfolioCalculator.closePlan(
            for: nvdaPos,
            workingOrders: allOrders,
            quote: nvdaQuote,
            accountNetLiquidation: fixture.account.netLiquidation
        )
        #expect(fullClose.isFullClose)
        #expect(fullClose.closeQuantity == 600)
        #expect(fullClose.closingSide == .sell)
        #expect(fullClose.limitPrice == 184.34) // Bid for closing long stock
        #expect(fullClose.ordersToCancel.map(\.id) == ["o1", "o5"])
        #expect(fullClose.protectiveStopsToCancel.map(\.id) == ["o1"])
        #expect(fullClose.estimatedRealizedPnL == 4_884.00) // (184.34 - 176.20) * 600

        let stopCancelWarning = try #require(fullClose.warnings.first(where: { $0.id == "cancel-o1" }))
        #expect(stopCancelWarning.mustTick)
        #expect(stopCancelWarning.text == "Closing cancels your Sell stop 172.00 \u{00D7} 600 on NVDA.")
        #expect(!fullClose.warnings.contains(where: { $0.id == "short" }))

        // Partial reduce (200 of 600 shares) must not cancel working stops.
        let partialReduce = PortfolioCalculator.closePlan(
            for: nvdaPos,
            closeQuantity: 200,
            workingOrders: allOrders,
            quote: nvdaQuote,
            accountNetLiquidation: fixture.account.netLiquidation
        )
        #expect(!partialReduce.isFullClose)
        #expect(partialReduce.closeQuantity == 200)
        #expect(partialReduce.ordersToCancel.isEmpty)
        #expect(partialReduce.protectiveStopsToCancel.isEmpty)
        #expect(!partialReduce.warnings.contains(where: { $0.id.hasPrefix("cancel-") }))

        // Full close of short TSLA put buys back 2 contracts at mark 8.95 -> +170.00 realized P&L.
        let tslaPutPos = try #require(fixture.positions.first(where: { $0.id == "TSLA-P340" }))
        let closePut = PortfolioCalculator.closePlan(
            for: tslaPutPos,
            workingOrders: allOrders,
            quote: nil
        )
        #expect(closePut.isFullClose)
        #expect(closePut.closingSide == .buy)
        #expect(closePut.closeQuantity == 2)
        #expect(closePut.limitPrice == 8.95)
        #expect(closePut.estimatedRealizedPnL == 170.00)
    }

    // MARK: - 5. 18 Account Figures, Live P&L vs 3-Min `asOf`, Cushion Bands, and `$LEDGER-` Normalization

    @Test("AccountProjection exposes all 18 canonical figures, keeps 3-min asOf balances static across live P&L ticks, classifies 25%/10% cushion bands, and normalizes $LEDGER- tags")
    func accountProjectionAndLedgerNormalization() throws {
        let fixture = try makeCanonicalFixture()
        let view = AccountProjection.project(snapshot: fixture.account)

        #expect(view.allFigures.count == 18)
        #expect(view.heroTiles.count == 6)
        #expect(view.detailItems.count == 7)
        #expect(view.dayPnLPercent == 2.32)
        #expect(view.cushionBand == .comfortable)
        #expect(view.cushionBarPercent == 49.1)
        #expect(view.isMarginLoan)
        #expect(view.cashCaption == "Cash (margin loan)")
        #expect(view.freshnessStamp == "as of 1:50 PM \u{00B7} IB updates these about every 3 minutes")

        let byId = Dictionary(uniqueKeysWithValues: view.allFigures.map { ($0.id, $0) })
        #expect(byId[.netLiquidation]?.formattedValue == "248,840.30")
        #expect(byId[.dayPnL]?.formattedValue == "+5,640.20")
        #expect(byId[.dayPnL]?.subtitle == "+2.32%")
        #expect(byId[.unrealizedPnL]?.formattedValue == "+27,074.20")
        #expect(byId[.realizedPnL]?.formattedValue == "+412.60")
        #expect(byId[.excessLiquidity]?.formattedValue == "122,059.00")
        #expect(byId[.excessLiquidity]?.subtitle == "comfortable")
        #expect(byId[.buyingPower]?.formattedValue == "382,250.00")
        #expect(byId[.cash]?.formattedValue == "\u{2212}237,295.70")
        #expect(byId[.stockValue]?.formattedValue == "487,926.20")
        #expect(byId[.optionValue]?.formattedValue == "\u{2212}1,790.00")
        #expect(byId[.leverage]?.formattedValue == "1.97\u{00D7}")
        #expect(byId[.accruedDividends]?.formattedValue == "42.18")
        #expect(byId[.sma]?.formattedValue == "96,410.00")
        #expect(byId[.cushion]?.formattedValue == "49.0%")
        #expect(byId[.dayTradesLeft]?.formattedValue == "3")
        #expect(view.marginOutlook.lookAheadWhenLabel == "at 4:00 PM ET")
        #expect(view.marginOutlook.lookAheadExcessLiquidityText == "116,900.30")
        #expect(view.marginOutlook.postExpirationTitle == "After the options expiring Dec 18")
        #expect(view.marginOutlook.postExpirationExcessLiquidityText == "131,660.30")
        #expect(view.marginOutlook.upcomingDayTrades == [3, 3, 3, 3])

        // Live P&L tick: dayPnL and unrealizedPnL move while 3-min `asOf` balances remain untouched.
        let tickedView = AccountProjection.project(
            snapshot: fixture.account,
            livePnL: LiveAccountPnLUpdate(dayPnL: 6_140.20)
        )
        #expect(tickedView.figures.dayPnL == 6_140.20)
        #expect(tickedView.figures.unrealizedPnL == 27_574.20)
        #expect(tickedView.figures.netLiquidation == 248_840.30)
        #expect(tickedView.figures.excessLiquidity == 122_059.00)
        #expect(tickedView.figures.buyingPower == 382_250.00)
        #expect(tickedView.figures.asOfLabel == "1:50 PM")

        // Cushion 25% / 10% exact thresholds.
        #expect(MarginCushionBand.classify(excessLiquidity: 25_000, netLiquidation: 100_000) == .comfortable)
        #expect(MarginCushionBand.classify(excessLiquidity: 24_999, netLiquidation: 100_000) == .watch)
        #expect(MarginCushionBand.classify(excessLiquidity: 10_000, netLiquidation: 100_000) == .watch)
        #expect(MarginCushionBand.classify(excessLiquidity: 9_999, netLiquidation: 100_000) == .low)

        // `$LEDGER-` prefix, `BASE` over `USD` priority, `Leverage-S`, percentage `Cushion`, and `AccountReady` normalization.
        let rawTags: [RawIBAccountTagValue] = [
            RawIBAccountTagValue(key: "NetLiquidation", value: "248840.30", currency: "USD"),
            RawIBAccountTagValue(key: "TotalCashValue", value: "-237295.70", currency: "USD"),
            RawIBAccountTagValue(key: "$LEDGER-StockMarketValue", value: "487926.20", currency: "USD"),
            RawIBAccountTagValue(key: "$LEDGER-StockMarketValue", value: "487926.20", currency: "BASE"),
            RawIBAccountTagValue(key: "$LEDGER-StockMarketValue", value: "12000.00", currency: "EUR"),
            RawIBAccountTagValue(key: "$LEDGER-OptionMarketValue", value: "-1790.00", currency: "BASE"),
            RawIBAccountTagValue(key: "InitMarginReq-S", value: "153278", currency: "USD"),
            RawIBAccountTagValue(key: "MaintMarginReq-S", value: "126782", currency: "USD"),
            RawIBAccountTagValue(key: "ExcessLiquidity", value: "122059", currency: "USD"),
            RawIBAccountTagValue(key: "AvailableFunds", value: "95562.50", currency: "USD"),
            RawIBAccountTagValue(key: "BuyingPower", value: "382250", currency: "USD"),
            RawIBAccountTagValue(key: "Leverage-S", value: "1.97", currency: ""),
            RawIBAccountTagValue(key: "Cushion", value: "49.0", currency: ""),
            RawIBAccountTagValue(key: "SMA", value: "96410", currency: "USD"),
            RawIBAccountTagValue(key: "AccruedDividend", value: "42.18", currency: "USD"),
            RawIBAccountTagValue(key: "$LEDGER-AccruedCash", value: "-42.38", currency: "BASE"),
            RawIBAccountTagValue(key: "DayTradesRemaining", value: "3", currency: ""),
            RawIBAccountTagValue(key: "DayTradesRemainingT+1", value: "3", currency: ""),
            RawIBAccountTagValue(key: "DayTradesRemainingT+2", value: "4", currency: ""),
            RawIBAccountTagValue(key: "LookAheadNextChange", value: "16:00", currency: ""),
            RawIBAccountTagValue(key: "LookAheadInitMarginReq", value: "168410", currency: "USD"),
            RawIBAccountTagValue(key: "LookAheadMaintMarginReq", value: "131940", currency: "USD"),
            RawIBAccountTagValue(key: "LookAheadExcessLiquidity", value: "116900.30", currency: "USD"),
            RawIBAccountTagValue(key: "LookAheadAvailableFunds", value: "80430.50", currency: "USD"),
            RawIBAccountTagValue(key: "PostExpirationMargin-S", value: "117180", currency: "USD"),
            RawIBAccountTagValue(key: "PostExpirationExcess-S", value: "131660.30", currency: "USD"),
            RawIBAccountTagValue(key: "AccountUpdateTime", value: "13:50", currency: ""),
            RawIBAccountTagValue(key: "AccountReady", value: "false", currency: ""),
            RawIBAccountTagValue(key: "InitMarginReq-C", value: "999999", currency: "USD")
        ]

        let normalized = try AccountProjection.normalizeIBAccountTags(
            accountId: "DU0000000",
            tags: rawTags,
            livePnL: LiveAccountPnLUpdate(dayPnL: 5_640.20, unrealizedPnL: 27_074.20, realizedPnL: 412.60),
            postExpirationLabel: "Dec 18"
        )
        #expect(!normalized.isAccountReady)
        #expect(normalized.figures.stockMarketValue == 487_926.20)
        #expect(normalized.figures.optionMarketValue == -1_790.00)
        #expect(normalized.figures.initialMargin == 153_278.00) // `-C` futures segment ignored
        #expect(normalized.figures.leverage == 1.97)
        #expect(normalized.figures.cushion == 0.49)
        #expect(normalized.figures.asOfLabel == "1:50 PM")
        #expect(normalized.figures.lookAhead?.atLabel == "4:00 PM")
        #expect(normalized.figures.postExpiration?.excessLiquidity == 131_660.30)
        #expect(normalized.figures.dayTradesRemainingWindow == [3, 4])

        let resettingView = AccountProjection.project(
            snapshot: normalized.figures,
            isAccountReady: normalized.isAccountReady
        )
        #expect(resettingView.freshnessStamp == AccountView.accountResettingNotice)

        #expect(throws: DomainScopeError.unsupportedCurrency("EUR")) {
            _ = try AccountProjection.normalizeIBAccountTags(
                accountId: "DU0000000",
                tags: [RawIBAccountTagValue(key: "NetLiquidation", value: "100000", currency: "EUR")]
            )
        }
    }

    // MARK: - 6. `−20%..+20%` What-If Stress Curves and Option Turning-Point Guard

    @Test("WhatIfEngine computes −20%..+20% stress curves, clamps option quadratic vertex, combines focused underlying shares + options, and overlays AccountView")
    func whatIfStressCurves() throws {
        let fixture = try makeCanonicalFixture()
        let rows = PortfolioCalculator.positionRows(
            positions: fixture.positions,
            quotesBySymbol: fixture.quotes,
            account: fixture.account,
            todaysFills: fixture.todaysFills,
            betasBySymbol: fixture.betas
        )

        let minusFive = WhatIfEngine.evaluate(
            movePercent: -5.0,
            rows: rows,
            account: fixture.account
        )
        #expect(minusFive.movePercent == -5.0)
        #expect(minusFive.formattedMoveLabel == "\u{2212}5.0%")
        #expect(minusFive.chartTitle == "Account P&L by market move")
        #expect(minusFive.curve.count == 41) // -20, -19, ..., +20
        #expect(minusFive.curve.first?.movePercent == -20.0)
        #expect(minusFive.curve.last?.movePercent == 20.0)

        let zeroPoint = try #require(minusFive.curve.first(where: { $0.movePercent == 0.0 }))
        #expect(zeroPoint.pnl == 0.0)

        // Monotonic curve across -20%..+20% for the net-long canonical portfolio (gamma turning point clamped).
        for idx in 1..<minusFive.curve.count {
            #expect(minusFive.curve[idx].pnl > minusFive.curve[idx - 1].pnl)
        }

        let nvdaShock = try #require(minusFive.rows.first(where: { $0.id == "NVDA" }))
        // 600 * 184.35 * 1.72 * (-0.05) = -9,512.46
        #expect(nvdaShock.scenarioPnL == -9_512.46)
        let tslaShock = try #require(minusFive.rows.first(where: { $0.id == "TSLA-P340" }))
        #expect(tslaShock.scenarioPnL == -4_217.38)
        #expect(minusFive.topContributors.count == 4)
        #expect(minusFive.netLiquidationAfter == PortfolioCalculator.cleanDecimal(fixture.account.netLiquidation + minusFive.totalPnL, decimals: 2))

        // On +15% and +20% rallies, TSLA dU exceeds vertex (-delta / gamma = +31.67) and stays clamped at +1,203.33 rather than bending back into a loss!
        let rally15 = WhatIfEngine.evaluate(movePercent: 15.0, rows: rows, account: fixture.account)
        let rally20 = WhatIfEngine.evaluate(movePercent: 20.0, rows: rows, account: fixture.account)
        let tslaAt15 = try #require(rally15.rows.first(where: { $0.id == "TSLA-P340" }))
        let tslaAt20 = try #require(rally20.rows.first(where: { $0.id == "TSLA-P340" }))
        #expect(tslaAt15.scenarioPnL == 1_203.33)
        #expect(tslaAt20.scenarioPnL == 1_203.33)

        // Underlying focus combines shares + options on that symbol into one curve.
        let nvdaCall = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 185, right: .call)
        let nvdaCallPos = try Position(
            id: "NVDA-C185",
            contract: nvdaCall,
            quantity: 4,
            averagePrice: 6.00,
            marketPrice: 6.50,
            greeks: OptionGreeks(impliedVolatility: 0.48, delta: 0.52, gamma: 0.02, theta: -0.25, vega: 0.24, optionPrice: 6.50, underlyingPrice: 184.35)
        )
        let rowsWithNvdaCall = PortfolioCalculator.positionRows(
            positions: fixture.positions + [nvdaCallPos],
            quotesBySymbol: fixture.quotes,
            account: fixture.account,
            todaysFills: fixture.todaysFills,
            betasBySymbol: fixture.betas
        )
        let focused = WhatIfEngine.evaluate(
            movePercent: 5.0,
            rows: rowsWithNvdaCall,
            account: fixture.account,
            focusUnderlyingSymbol: "nvda",
            curveStepPercent: 0.5
        )
        #expect(focused.focusUnderlyingSymbol == "NVDA")
        #expect(focused.chartTitle == "NVDA shares and options: P&L by market move")
        #expect(focused.curve.count == 81)
        let nvdaStockPlus5 = try #require(focused.rows.first(where: { $0.id == "NVDA" })).scenarioPnL
        let nvdaCallPlus5 = try #require(focused.rows.first(where: { $0.id == "NVDA-C185" })).scenarioPnL
        #expect(focused.focusedPnL == PortfolioCalculator.cleanDecimal(nvdaStockPlus5 + nvdaCallPlus5, decimals: 2))

        // AccountView scenario arrow overlay (`→ ...`) and input helpers.
        let overlaidAccount = AccountProjection.project(
            snapshot: fixture.account,
            stressScenario: minusFive
        )
        let netLiqTile = try #require(overlaidAccount.heroTiles.first(where: { $0.id == .netLiquidation }))
        #expect(netLiqTile.scenarioProjectionText == "\u{2192} \(KeelFormat.decimal(minusFive.netLiquidationAfter, decimals: 2))")

        #expect(WhatIfEngine.parseMoveText("\u{2212}7.4%") == -7.5)
        #expect(WhatIfEngine.parseMoveText("+28%") == 20.0)
        #expect(WhatIfEngine.nudgeMove(-5.0, direction: 1, isLargeStep: false) == -4.5)
        #expect(WhatIfEngine.nudgeMove(-5.0, direction: -1, isLargeStep: true) == -10.0)
    }

    // MARK: - 7. Position-Derived ITM / DTE / Pin / Concentration Risk Alerts & Codable

    @Test("OptionRiskEvaluator emits canonical assignment, DTE expiration, strike pin risk, and >25% concentration alerts and round-trips via Codable")
    func optionAndConcentrationRiskAlerts() throws {
        let fixture = try makeCanonicalFixture()
        let rows = PortfolioCalculator.positionRows(
            positions: fixture.positions,
            quotesBySymbol: fixture.quotes,
            account: fixture.account,
            todaysFills: fixture.todaysFills,
            betasBySymbol: fixture.betas,
            referenceTradeDate: .canonicalMockToday
        )

        let canonicalAlerts = OptionRiskEvaluator.evaluate(rows: rows, account: fixture.account)
        let ids = canonicalAlerts.map(\.id)
        #expect(ids == ["cc-NVDA", "cc-AAPL", "cc-SPY", "as-TSLA-P340", "ex-TSLA-P340"])

        let alertsById = Dictionary(uniqueKeysWithValues: canonicalAlerts.map { ($0.id, $0) })

        let tslaAssign = try #require(alertsById["as-TSLA-P340"])
        #expect(tslaAssign.kind == .assignment)
        #expect(tslaAssign.isUrgent) // 1.99% OTM < 3.0% urgent threshold
        #expect(!tslaAssign.isInTheMoney)
        #expect(tslaAssign.opensOptionChain)
        #expect(tslaAssign.title == "TSLA Dec 18 340 P may be assigned")
        #expect(tslaAssign.text == "Short 2 \u{00B7} 2.0% out of the money \u{00B7} delta \u{2212}0.38")

        let tslaExpiry = try #require(alertsById["ex-TSLA-P340"])
        #expect(tslaExpiry.kind == .expiration)
        #expect(!tslaExpiry.isUrgent)
        #expect(tslaExpiry.title == "TSLA Dec 18 340 P expires in 14 days")
        #expect(tslaExpiry.text == "Expiry Dec 18 2026. Close, roll or let it expire.")

        let nvdaConc = try #require(alertsById["cc-NVDA"])
        #expect(nvdaConc.kind == .concentration)
        #expect(!nvdaConc.opensOptionChain)
        #expect(nvdaConc.title == "NVDA is 44% of net liquidation")
        #expect(nvdaConc.text == "Above a quarter of the account. A 10% move is 11,061 USD.")

        let aaplConc = try #require(alertsById["cc-AAPL"])
        #expect(aaplConc.title == "AAPL is 27% of net liquidation")
        #expect(aaplConc.text == "Above a quarter of the account. A 10% move is 6,638 USD.")

        let spyConc = try #require(alertsById["cc-SPY"])
        #expect(spyConc.title == "SPY is 49% of net liquidation")
        #expect(spyConc.text == "Above a quarter of the account. A 10% move is 12,266 USD.")

        // Strictly ITM short call (3 DTE -> "expires this week") + 0-DTE pinned option within 1.0% of strike.
        let itmShortCall = try Position(
            id: "AAPL-C215",
            contract: try Contract.option(underlying: "AAPL", expiry: "20261207", strike: 215, right: .call),
            quantity: -3,
            averagePrice: 4.10,
            marketPrice: 7.20,
            greeks: OptionGreeks(delta: 0.78, underlyingPrice: 221.26)
        )
        let zeroDtePinnedPut = try Position(
            id: "NVDA-P185-0DTE",
            contract: try Contract.option(underlying: "NVDA", expiry: "20261204", strike: 185, right: .put),
            quantity: -1,
            averagePrice: 1.40,
            marketPrice: 0.95,
            greeks: OptionGreeks(delta: -0.54, underlyingPrice: 184.35)
        )
        let longExpiringCall = try Position(
            id: "MSFT-C460",
            contract: try Contract.option(underlying: "MSFT", expiry: "20261209", strike: 460, right: .call),
            quantity: 2,
            averagePrice: 2.20,
            marketPrice: 1.15,
            greeks: OptionGreeks(delta: 0.22, underlyingPrice: 451.55)
        )

        let edgeAlerts = OptionRiskEvaluator.evaluate(
            positions: [itmShortCall, zeroDtePinnedPut, longExpiringCall],
            quotesBySymbol: fixture.quotes,
            account: fixture.account,
            referenceTradeDate: .canonicalMockToday
        )
        let edgeById = Dictionary(uniqueKeysWithValues: edgeAlerts.map { ($0.id, $0) })

        let aaplItm = try #require(edgeById["as-AAPL-C215"])
        #expect(aaplItm.isInTheMoney)
        #expect(aaplItm.isUrgent)
        #expect(aaplItm.text == "Short 3 \u{00B7} 2.8% in the money \u{00B7} delta 0.78")

        let aaplThisWeek = try #require(edgeById["ex-AAPL-C215"])
        #expect(aaplThisWeek.title == "AAPL Dec 7 215 C expires this week")

        let nvdaToday = try #require(edgeById["ex-NVDA-P185-0DTE"])
        #expect(nvdaToday.title == "NVDA Dec 4 185 P expires today")
        #expect(nvdaToday.isUrgent)

        let nvdaPin = try #require(edgeById["pin-NVDA-P185-0DTE"])
        #expect(nvdaPin.kind == .pinRisk)
        #expect(nvdaPin.isUrgent)
        #expect(nvdaPin.title == "NVDA Dec 4 185 P has pin risk near 185")

        let msftLongExp = try #require(edgeById["ex-MSFT-C460"])
        #expect(msftLongExp.title == "MSFT Dec 9 460 C expires this week")
        #expect(msftLongExp.text == "Expiry Dec 9 2026. Close, exercise or let it expire.")

        let notif = nvdaPin.toNotificationItem()
        #expect(notif.kind == .optionRisk)
        #expect(notif.needsAction)
        #expect(notif.destination == "chain")

        // JSON Codable round-trips for T05 public models.
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let scenario = WhatIfEngine.evaluate(movePercent: -5.0, rows: rows, account: fixture.account)
        let accountView = AccountProjection.project(snapshot: fixture.account, stressScenario: scenario)

        let encodedRows = try encoder.encode(rows)
        #expect(try decoder.decode([PositionRow].self, from: encodedRows) == rows)

        let encodedView = try encoder.encode(accountView)
        #expect(try decoder.decode(AccountView.self, from: encodedView) == accountView)

        let encodedScenario = try encoder.encode(scenario)
        #expect(try decoder.decode(StressScenario.self, from: encodedScenario) == scenario)

        let encodedAlerts = try encoder.encode(canonicalAlerts)
        #expect(try decoder.decode([RiskAlert].self, from: encodedAlerts) == canonicalAlerts)
    }
}
