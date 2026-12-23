import Foundation
import Synchronization
import Testing
@testable import KeelDomain
import KeelTestSupport

@Suite("KeelDomain T01 — Domain Models, Scope, Formatting, and Clock")
struct DomainModelTests {

    // MARK: - 1. Asset Scope & Contract Invariants

    @Test("Valid US stock, ETF, option, and read-only index contracts construct cleanly")
    func validUSContracts() throws {
        let nvda = try Contract.stock("nvda", conId: 4_815_747, name: "NVIDIA Corp", primaryExchange: "NASDAQ")
        #expect(nvda.symbol == "NVDA")
        #expect(nvda.kind == .stock)
        #expect(nvda.currency == "USD")
        #expect(nvda.exchange == "SMART")
        #expect(nvda.primaryExchange == "NASDAQ")
        #expect(nvda.isTradable)
        #expect(nvda.canHoldPosition)
        #expect(nvda.canCarryAlert)
        #expect(nvda.multiplier == 1)
        #expect(nvda.displayLabel == "NVDA")

        let brkb = try Contract.stock("brk.b", primaryExchange: "NYSE")
        #expect(brkb.symbol == "BRK B")

        let spy = try Contract.etf("SPY", conId: 756_733, name: "SPDR S&P 500 ETF Trust", primaryExchange: "ARCA")
        #expect(spy.kind == .etf)
        #expect(spy.kind.ibSecType == "STK")
        #expect(spy.isTradable)

        let tslaPut = try Contract.option(
            underlying: "TSLA",
            expiry: "20261218 16:00:00 US/Eastern",
            strike: 340,
            right: .put,
            conId: 712_345_678
        )
        #expect(tslaPut.kind == .option)
        #expect(tslaPut.kind.ibSecType == "OPT")
        #expect(tslaPut.multiplier == 100)
        #expect(tslaPut.option?.expiry == "20261218")
        #expect(tslaPut.displayLabel == "TSLA Dec 18 340 P")
        #expect(tslaPut.longDisplayLabel == "TSLA Dec 18 2026 340 Put")

        let spx = try Contract.index("SPX", conId: 416_904, name: "S&P 500 Index", exchange: "CBOE", proxyETFSymbol: "spy")
        #expect(spx.kind == .index)
        #expect(spx.kind.ibSecType == "IND")
        #expect(!spx.isTradable)
        #expect(!spx.canHoldPosition)
        #expect(!spx.canCarryAlert)
        #expect(!spx.kind.hasOrderBook)
        #expect(spx.proxyETFSymbol == "SPY")
    }

    @Test("Out-of-scope IB asset classes, foreign currencies, and non-US exchanges are rejected")
    func rejectsOutOfScopeProducts() {
        let forbiddenSecTypes = ["FUT", "FOP", "CASH", "BOND", "CRYPTO", "FUND", "CMDTY", "WAR", "CFD"]
        for secType in forbiddenSecTypes {
            #expect(throws: DomainScopeError.unsupportedAssetClass(secType)) {
                _ = try Contract.fromIB(symbol: "ES", secType: secType, currency: "USD", exchange: "CME")
            }
        }

        let forbiddenCurrencies = ["EUR", "JPY", "GBP", "CAD", "HKD", "CNH", "CHF"]
        for currency in forbiddenCurrencies {
            #expect(throws: DomainScopeError.unsupportedCurrency(currency)) {
                _ = try Contract.stock("AAPL", currency: currency)
            }
        }

        let foreignExchanges = ["SEHK", "LSE", "TSX", "TSEJ", "IBIS", "SBF", "ASX", "SGX"]
        for exchange in foreignExchanges {
            #expect(throws: DomainScopeError.nonUSExchange(exchange)) {
                _ = try Contract.stock("AAPL", exchange: exchange)
            }
            #expect(throws: DomainScopeError.nonUSExchange(exchange)) {
                _ = try Contract.stock("AAPL", primaryExchange: exchange)
            }
        }

        #expect(throws: DomainScopeError.emptySymbol) {
            _ = try Contract.stock("   ")
        }
    }

    @Test("Option specification invariants and IB stockType ETF mapping hold")
    func optionAndIBMappingInvariants() throws {
        let etfFromIB = try Contract.fromIB(
            conId: 756_733,
            symbol: "SPY",
            secType: "STK",
            stockType: "ETF",
            currency: "USD",
            exchange: "SMART",
            primaryExchange: "ARCA"
        )
        #expect(etfFromIB.kind == .etf)

        let optFromIB = try Contract.fromIB(
            conId: 900_100,
            symbol: "NVDA",
            secType: "OPT",
            currency: "USD",
            exchange: "SMART",
            lastTradeDateOrContractMonth: "20261211",
            strike: 182.5,
            right: "Call",
            multiplier: "100"
        )
        #expect(optFromIB.kind == .option)
        #expect(optFromIB.displayLabel == "NVDA Dec 11 182.5 C")
        #expect(optFromIB.defaultPriceIncrement(forPrice: 2.45) == 0.01)
        #expect(optFromIB.defaultPriceIncrement(forPrice: 3.00) == 0.05)

        let spyOption = try Contract.option(underlying: "SPY", expiry: "20261218", strike: 615, right: .call)
        #expect(spyOption.defaultPriceIncrement(forPrice: 5.40) == 0.01)

        // Stock carrying option spec must fail
        let validSpec = try OptionSpec(expiry: "20261218", strike: 200, right: .call)
        #expect(throws: DomainScopeError.self) {
            _ = try Contract(symbol: "NVDA", kind: .stock, option: validSpec)
        }
        // Option missing option spec must fail
        #expect(throws: DomainScopeError.self) {
            _ = try Contract(symbol: "NVDA", kind: .option, option: nil)
        }
        // Invalid calendar date (Feb 30), negative strike, and zero multiplier must fail
        #expect(throws: DomainScopeError.self) {
            _ = try Contract.option(underlying: "NVDA", expiry: "20260230", strike: 185, right: .call)
        }
        #expect(throws: DomainScopeError.self) {
            _ = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 0, right: .call)
        }
        #expect(throws: DomainScopeError.self) {
            _ = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 185, right: .call, multiplier: 0)
        }

        // PriceIncrementRule tier lookup and snapping
        let rule = try PriceIncrementRule(
            ruleId: 110,
            bands: [
                PriceIncrementBand(lowEdge: 3.0, increment: 0.05),
                PriceIncrementBand(lowEdge: 0.0, increment: 0.01)
            ]
        )
        #expect(rule.increment(forPrice: 2.99) == 0.01)
        #expect(rule.increment(forPrice: 3.00) == 0.05)
        #expect(abs(rule.snap(4.12) - 4.10) < 1e-9)
    }

    // MARK: - 2. Account DU0000000, Position, Order, Quote, Watchlist & Notification Invariants

    @Test("DU0000000 account model, positions, and orders enforce non-index and whole-unit rules")
    func accountPositionAndOrderInvariants() throws {
        let account = try AccountFigures(
            accountId: "DU0000000",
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
            dayTradesRemainingWindow: [3, 3, 4, 4],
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
        #expect(account.accountId == "DU0000000")
        #expect(account.mode == .paper)
        #expect(account.isMarginLoan)
        #expect(abs(account.cushionPercent - 49.0) < 1e-9)
        #expect(account.redactedAccountId == "DU•••••••")
        #expect(!account.redactedAccountId.contains("0000"))

        #expect(throws: DomainScopeError.unsupportedCurrency("EUR")) {
            _ = try AccountFigures(
                accountId: "DU0000000",
                currency: "EUR",
                netLiquidation: 100,
                dayPnL: 0,
                unrealizedPnL: 0,
                realizedPnL: 0,
                excessLiquidity: 100,
                buyingPower: 100,
                initialMargin: 0,
                maintenanceMargin: 0,
                cash: 100,
                stockMarketValue: 0,
                optionMarketValue: 0,
                equityWithLoan: 100,
                availableFunds: 100,
                leverage: 0,
                cushion: 1,
                dayTradesRemaining: 3
            )
        }

        // Canonical NVDA stock position & TSLA short put position
        let nvdaContract = try Contract.stock("NVDA", conId: 4_815_747)
        let nvdaPos = try Position(
            accountId: "DU0000000",
            contract: nvdaContract,
            quantity: 600,
            averagePrice: 176.20,
            marketPrice: 184.35,
            dayPnL: 3_295.00
        )
        #expect(nvdaPos.isLong)
        #expect(abs((nvdaPos.marketValue ?? 0) - 110_610.0) < 1e-6)
        #expect(abs((nvdaPos.computedUnrealizedPnL ?? 0) - 4_890.0) < 1e-6)

        let tslaPutContract = try Contract.option(underlying: "TSLA", expiry: "20261218", strike: 340, right: .put)
        let tslaPutPos = try Position.fromIBPosition(
            id: "TSLA-P340",
            accountId: "DU0000000",
            contract: tslaPutContract,
            quantity: -2,
            ibAverageCost: 980.0,
            marketPrice: 8.95
        )
        #expect(tslaPutPos.isShort)
        #expect(abs(tslaPutPos.averagePrice - 9.80) < 1e-9)
        #expect(abs((tslaPutPos.marketValue ?? 0) - (-1_790.0)) < 1e-6)
        #expect(abs((tslaPutPos.computedUnrealizedPnL ?? 0) - 170.0) < 1e-6)

        // Indices cannot be held as positions or traded via orders/executions
        let spx = try Contract.index("SPX")
        #expect(throws: DomainScopeError.indexNotTradable(symbol: "SPX")) {
            _ = try Position(contract: spx, quantity: 1, averagePrice: 6_151.40)
        }
        #expect(throws: DomainScopeError.indexNotTradable(symbol: "SPX")) {
            _ = try Order(orderId: 4021, contract: spx, side: .buy, orderType: "LMT", totalQuantity: 1, limitPrice: 6_150.0)
        }
        #expect(throws: DomainScopeError.indexNotTradable(symbol: "SPX")) {
            _ = try ComboOrderLeg(conId: 416_904, ratio: 1, side: .buy, contract: spx)
        }
        #expect(throws: DomainScopeError.invalidQuantity("Position quantity must not be zero.")) {
            _ = try Position(contract: nvdaContract, quantity: 0, averagePrice: 176.20)
        }
        #expect(throws: DomainScopeError.invalidQuantity("Order totalQuantity must be at least 1 whole unit (got 0).")) {
            _ = try Order(orderId: 4021, contract: nvdaContract, side: .buy, orderType: "LMT", totalQuantity: 0, limitPrice: 180.0)
        }

        // Order statuses and remaining quantity
        let workingStop = try Order(
            id: "o1",
            orderId: 4021,
            accountId: "DU0000000",
            contract: nvdaContract,
            side: .sell,
            orderType: "STP",
            totalQuantity: 600,
            filledQuantity: 150,
            auxPrice: 172.00,
            tif: .gtc,
            status: .preSubmitted
        )
        #expect(workingStop.status.displayLabel == "Held at IB")
        #expect(workingStop.status.isWorking)
        #expect(workingStop.remainingQuantity == 450)
    }

    @Test("Quotes, IB greek sentinels, watchlists, and locked notification redaction behave as specified")
    func quoteGreeksWatchlistAndNotificationBehavior() {
        let greeks = OptionGreeks(
            impliedVolatility: 0.46,
            delta: -0.38,
            gamma: -1.0, // IB uncomputed sentinel
            theta: -0.29,
            vega: Double.greatestFiniteMagnitude, // IB unset sentinel
            optionPrice: -2.0 // IB uncomputed sentinel
        )
        #expect(greeks.impliedVolatility == 0.46)
        #expect(greeks.delta == -0.38)
        #expect(greeks.gamma == nil)
        #expect(greeks.theta == -0.29)
        #expect(greeks.vega == nil)
        #expect(greeks.optionPrice == nil)

        let quote = Quote(
            symbol: "nvda",
            last: 184.35,
            bid: 184.34,
            ask: 184.36,
            previousClose: 178.39,
            feedKind: .live
        )
        #expect(quote.symbol == "NVDA")
        #expect(abs((quote.midpoint ?? 0) - 184.35) < 1e-9)
        #expect(abs((quote.spread ?? 0) - 0.02) < 1e-9)
        #expect(abs((quote.change ?? 0) - 5.96) < 1e-9)

        let autoHeld = Watchlist(id: "held", name: "Held", symbols: ["nvda", "AAPL", "NVDA", "brk.b"])
        #expect(autoHeld.isAutomatic)
        #expect(!autoHeld.canRename)
        #expect(!autoHeld.canDelete)
        #expect(autoHeld.symbols == ["NVDA", "AAPL", "BRK B"])

        let userList = Watchlist(id: "mine", name: "Mine", symbols: ["NVDA", "AMD"])
        #expect(!userList.isAutomatic)
        #expect(userList.canRename)
        #expect(userList.canDelete)

        let alertNotif = NotificationItem(
            id: "n3",
            timestamp: TestClock.canonicalNow,
            kind: .priceAlert,
            symbol: "NVDA",
            title: "NVDA crossed above 183.00",
            body: "Triggered at 183.04.",
            lead: "NVDA traded through 183.00 at 11:32 AM.",
            facts: [NotificationFact(label: "Triggered", value: "183.04")],
            needsAction: false,
            isUnread: true
        )
        let redacted = alertNotif.redactedForLockedScreen()
        #expect(redacted.symbol == nil)
        #expect(!redacted.title.contains("NVDA"))
        #expect(!redacted.title.contains("183"))
        #expect(!redacted.body.contains("183"))
        #expect(redacted.facts.isEmpty)
        #expect(redacted.isUnread)
    }

    // MARK: - 3. Tabular US Formatting with U+2212

    @Test("KeelFormat formats decimal, signed, percent, USD, compact, volume, and time with U+2212 and no negative zero")
    func tabularUSFormatting() {
        let minus = "\u{2212}"

        // Decimal / number
        #expect(KeelFormat.decimal(1_234.5) == "1,234.50")
        #expect(KeelFormat.decimal(-1_234.5) == "\(minus)1,234.50")
        #expect(!KeelFormat.decimal(-1_234.5).contains("-"))
        #expect(KeelFormat.decimal(248_840.3, decimals: 0) == "248,840")
        #expect(KeelFormat.decimal(-0.001, decimals: 2) == "0.00")
        #expect(KeelFormat.decimal(1_000_000, decimals: 1) == "1,000,000.0")
        #expect(KeelFormat.decimal(1.005, decimals: 2) == "1.01")
        #expect(KeelFormat.decimal(Double.nan) == "—")
        #expect(KeelFormat.decimal(Double.infinity) == "—")
        #expect(KeelFormat.decimal(nil) == "—")
        #expect(KeelFormat.integer(-42_500) == "\(minus)42,500")
        #expect(KeelFormat.integer(0) == "0")

        // Signed
        #expect(KeelFormat.signed(1_809.9) == "+1,809.90")
        #expect(KeelFormat.signed(-304.72) == "\(minus)304.72")
        #expect(KeelFormat.signed(0) == "0.00")
        #expect(KeelFormat.signed(-0.0004) == "0.00")

        // Percent
        #expect(KeelFormat.percent(3.34) == "+3.34%")
        #expect(KeelFormat.percent(-2.14, decimals: 1) == "\(minus)2.1%")
        #expect(KeelFormat.percent(0) == "0.00%")
        #expect(KeelFormat.percent(49.0, decimals: 1, signed: false) == "49.0%")

        // USD
        #expect(KeelFormat.usd(1_234.5) == "$1,234.50")
        #expect(KeelFormat.usd(-237_295.7, decimals: 0) == "\(minus)$237,296")
        #expect(KeelFormat.usd(412.6, signed: true) == "+$412.60")
        #expect(KeelFormat.usd(-20.0, signed: true) == "\(minus)$20.00")
        #expect(KeelFormat.usd(-0.001) == "$0.00")

        // Compact
        #expect(KeelFormat.compact(1_234) == "1.2k")
        #expect(KeelFormat.compact(3.4e6) == "3.4M")
        #expect(KeelFormat.compact(950) == "950")
        #expect(KeelFormat.compact(-12_500) == "\(minus)12.5k")
        #expect(KeelFormat.compact(1.5e9) == "1.5B")
        #expect(KeelFormat.compact(1_000_000) == "1M")
        #expect(KeelFormat.compact(-0.2) == "0")
        #expect(KeelFormat.compact(nil) == "—")

        // Volume, leverage, time of day, and minus normalization
        #expect(KeelFormat.volume(182_400_000) == "182.40M")
        #expect(KeelFormat.volume(53_200) == "53.2K")
        #expect(KeelFormat.volume(800) == "800")
        #expect(KeelFormat.volume(1_250_000_000) == "1.25B")
        #expect(KeelFormat.leverage(1.97) == "1.97×")

        #expect(KeelFormat.timeOfDay(minute: 832) == "1:52 PM")
        #expect(KeelFormat.timeOfDay(minute: 0) == "12:00 AM")
        #expect(KeelFormat.timeOfDay(minute: 570) == "9:30 AM")
        #expect(KeelFormat.timeOfDay(minute: 720) == "12:00 PM")
        #expect(KeelFormat.timeOfDay(minute: 1_439) == "11:59 PM")
        #expect(KeelFormat.timeOfDay(minute: 692, second: 8) == "11:32:08 AM")
        #expect(KeelFormat.normalizeMinus("\(minus)1.25") == "-1.25")
    }

    // MARK: - 4. Codable Round-Trips & Decoding Validation

    @Test("All core domain models round-trip through JSON and enforce scope invariants on decode")
    func codableRoundTripsAndDecodeValidation() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let decoder = JSONDecoder()

        func assertRoundTrip<T: Codable & Equatable>(_ value: T) throws {
            let data = try encoder.encode(value)
            let decoded = try decoder.decode(T.self, from: data)
            #expect(decoded == value)
        }

        let stock = try Contract.stock(
            "NVDA",
            conId: 4_815_747,
            name: "NVIDIA Corp",
            dividend: DividendInfo(trailingTwelveMonths: 0.04, nextTwelveMonths: 0.04, nextExDate: "Mar 10 2027", nextAmount: 0.01),
            earnings: EarningsEstimate(dateLabel: "Feb 24 2027", shortLabel: "Feb 24", daysToEarnings: 82, timing: .afterClose)
        )
        let option = try Contract.option(underlying: "TSLA", expiry: "20261218", strike: 340, right: .put, conId: 712_345_678)
        let index = try Contract.index("SPX", conId: 416_904, proxyETFSymbol: "SPY")

        try assertRoundTrip(stock)
        try assertRoundTrip(option)
        try assertRoundTrip(index)

        let quote = Quote(
            symbol: "TSLA",
            last: 8.95,
            bid: 8.90,
            ask: 9.00,
            markPrice: 8.95,
            greeks: OptionGreeks(impliedVolatility: 0.46, delta: -0.38, gamma: 0.012, theta: -0.29, vega: 0.31),
            feedKind: .live,
            lastTradeTimestamp: TestClock.canonicalNow
        )
        try assertRoundTrip(quote)

        let bar = Bar(
            timestamp: TestClock.canonicalNow,
            open: 183.90,
            high: 184.50,
            low: 183.80,
            close: 184.35,
            volume: 612_300,
            vwap: 184.21,
            tradeCount: 2_140,
            interval: .minute5,
            session: "regular",
            tradeDayOffset: 0
        )
        try assertRoundTrip(bar)

        let position = try Position(
            id: "TSLA-P340",
            accountId: "DU0000000",
            contract: option,
            quantity: -2,
            averagePrice: 9.80,
            marketPrice: 8.95,
            previousClose: 8.85,
            dayPnL: -20.0,
            unrealizedPnL: 170.0
        )
        try assertRoundTrip(position)

        let account = try AccountFigures(
            accountId: "DU0000000",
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
            cushion: 0.49,
            dayTradesRemaining: 3
        )
        try assertRoundTrip(account)

        let order = try Order(
            id: "o2",
            orderId: 4188,
            accountId: "DU0000000",
            contract: stock,
            side: .buy,
            orderType: "LMT",
            totalQuantity: 200,
            limitPrice: 184.00,
            tif: .gtc,
            tradingHours: "extended",
            outsideRth: true,
            algoStrategy: "Adaptive",
            algoParams: ["adaptivePriority": "Normal"],
            conditions: [OrderConditionSpec(kind: .price, operator: .below, symbol: "SPY", threshold: 600.0)],
            status: .submitted
        )
        try assertRoundTrip(order)

        let fill = try OrderExecution(
            id: "f1",
            execId: "0001.01",
            orderId: 4102,
            accountId: "DU0000000",
            contract: stock,
            side: .sell,
            quantity: 50,
            price: 184.20,
            venue: "NASDAQ",
            timestamp: TestClock.canonicalNow,
            session: "regular",
            tradeDayOffset: 0,
            commission: 0.50,
            realizedPnL: 400.00
        )
        try assertRoundTrip(fill)

        try assertRoundTrip(Watchlist(id: "semis", name: "Semis", symbols: ["NVDA", "AMD", "AVGO", "TSM"]))
        try assertRoundTrip(
            NotificationItem(
                id: "n5",
                timestamp: TestClock.canonicalNow,
                kind: .fill,
                symbol: "AAPL",
                title: "Sold 50 AAPL @ 222.80",
                body: "Realized +412.60 after 2.40 commission."
            )
        )

        // Tampered JSON bypassing scope (EUR currency or index position) must throw on decode
        let badContractJSON = Data(#"{"currency":"EUR","exchange":"SMART","kind":"stock","minTick":0.01,"symbol":"NVDA"}"#.utf8)
        #expect(throws: DomainScopeError.unsupportedCurrency("EUR")) {
            _ = try decoder.decode(Contract.self, from: badContractJSON)
        }

        let indexData = try encoder.encode(index)
        let indexJSONString = try #require(String(data: indexData, encoding: .utf8))
        let badPositionJSON = Data(
            #"{"accountId":"DU0000000","averagePrice":6151.4,"contract":\#(indexJSONString),"id":"spx","quantity":1}"#.utf8
        )
        #expect(throws: DomainScopeError.indexNotTradable(symbol: "SPX")) {
            _ = try decoder.decode(Position.self, from: badPositionJSON)
        }
    }

    // MARK: - 5. TestClock Deterministic Stepping & Cancellation

    @Test("TestClock advances deterministically across 0.6 s review arming and ordered multi-sleeper deadlines")
    func testClockSteppingAndOrdering() async throws {
        let start = TestClock.canonicalNow
        let clock = TestClock(now: start)
        #expect(clock.now == start)

        let events = Mutex<[String]>([])

        let armTask = Task {
            try await clock.sleep(for: .milliseconds(600))
            events.withLock { $0.append("armed@600ms") }
            return clock.now
        }
        let earlyTask = Task {
            try await clock.sleep(for: .milliseconds(250))
            events.withLock { $0.append("tick@250ms") }
        }
        let lateTask = Task {
            try await clock.sleep(seconds: 1.5)
            events.withLock { $0.append("heartbeat@1500ms") }
        }

        await clock.waitForSleepers(atLeast: 3)
        #expect(clock.pendingSleeperCount == 3)

        // Step to 249 ms: nobody wakes yet
        clock.advance(by: .milliseconds(249))
        #expect(clock.pendingSleeperCount == 3)
        #expect(events.withLock { $0.isEmpty })

        // Step +1 ms -> 250 ms: only earlyTask wakes
        clock.advance(by: .milliseconds(1))
        try await earlyTask.value
        #expect(clock.pendingSleeperCount == 2)
        #expect(events.withLock { $0 } == ["tick@250ms"])

        // Step +349 ms -> 599 ms: 0.6 s review button still not armed
        clock.advance(by: .milliseconds(349))
        #expect(clock.pendingSleeperCount == 2)

        // Step +1 ms -> 600 ms: review arms at exact start + 0.6 s
        clock.advance(by: .milliseconds(1))
        let armedAt = try await armTask.value
        #expect(clock.elapsed == .milliseconds(600))
        #expect(abs(armedAt.timeIntervalSince(start) - 0.6) < 1e-6)
        #expect(clock.pendingSleeperCount == 1)

        // Step remaining 900 ms -> 1500 ms
        clock.advance(by: .milliseconds(900))
        try await lateTask.value
        #expect(clock.pendingSleeperCount == 0)
        #expect(events.withLock { $0 } == ["tick@250ms", "armed@600ms", "heartbeat@1500ms"])
    }

    @Test("TestClock cancels suspended sleepers immediately without advancing simulated time")
    func testClockCancellation() async {
        let start = TestClock.canonicalNow
        let clock = TestClock(now: start)

        let sleeper = Task {
            try await clock.sleep(for: .seconds(30))
        }
        await clock.waitForSleepers(atLeast: 1)
        #expect(clock.pendingSleeperCount == 1)

        sleeper.cancel()
        await #expect(throws: CancellationError.self) {
            try await sleeper.value
        }
        #expect(clock.pendingSleeperCount == 0)
        #expect(clock.now == start)
    }

    // MARK: - 6. Second-Engineer Review Regression Tests (T01)

    @Test("PriceIncrementRule enforces decode invariants, sorts unsorted JSON bands, and snaps half-up without float dust")
    func priceIncrementRuleDecodeAndHalfUpSnapping() throws {
        let decoder = JSONDecoder()

        // Empty bands in JSON must fail decoding instead of crashing increment(forPrice:)
        let emptyBandsJSON = Data(#"{"ruleId":110,"bands":[]}"#.utf8)
        #expect(throws: DomainScopeError.invalidPriceIncrement(0)) {
            _ = try decoder.decode(PriceIncrementRule.self, from: emptyBandsJSON)
        }

        // Negative or zero increment in JSON must fail decoding
        let invalidBandJSON = Data(#"{"ruleId":110,"bands":[{"lowEdge":0.0,"increment":0.0}]}"#.utf8)
        #expect(throws: DomainScopeError.invalidPriceIncrement(0)) {
            _ = try decoder.decode(PriceIncrementRule.self, from: invalidBandJSON)
        }

        // Unsorted JSON bands must sort by lowEdge on decode so >= 3.0 uses 0.05 (not 0.01)
        let unsortedBandsJSON = Data(
            #"{"ruleId":110,"bands":[{"lowEdge":3.0,"increment":0.05},{"lowEdge":0.0,"increment":0.01}]}"#.utf8
        )
        let decodedRule = try decoder.decode(PriceIncrementRule.self, from: unsortedBandsJSON)
        #expect(decodedRule.increment(forPrice: 10.0) == 0.05)
        #expect(decodedRule.increment(forPrice: 2.50) == 0.01)

        // Exact half-up snapping and zero binary float dust (`keel-ui.js` `KU.snap`)
        #expect(decodedRule.snap(4.12) == 4.10)
        #expect(decodedRule.snap(1.845) == 1.85)
        #expect(decodedRule.snap(2.985) == 2.99)

        let nickelRule = try PriceIncrementRule(ruleId: 26, bands: [PriceIncrementBand(lowEdge: 0.0, increment: 0.05)])
        #expect(nickelRule.snap(0.075) == 0.10)

        let pennyRule = try PriceIncrementRule(ruleId: 26, bands: [PriceIncrementBand(lowEdge: 0.0, increment: 0.01)])
        #expect(pennyRule.snap(184.005) == 184.01)
    }

    @Test("US share-class symbols, NYSE breadth indices, index-option blocks, and adjusted strikes enforce scope rules")
    func symbolNormalizationIndexOptionBlocksAndAdjustedStrikes() throws {
        // LOCK-SYMBOLS / locklist.js: BRK.B, BRK-B, and BRK/B all normalize to IB's "BRK B"
        #expect(try Contract.normalizeUSSymbol("BRK.B") == "BRK B")
        #expect(try Contract.normalizeUSSymbol("brk-b") == "BRK B")
        #expect(try Contract.normalizeUSSymbol("brk/b") == "BRK B")
        #expect(try Contract.normalizeUSSymbol("  bf.a ") == "BF A")

        // IB-INTERFACES §2.3 NYSE breadth indices preserve multi-letter hyphenated suffix
        let tickNyse = try Contract.index("TICK-NYSE", exchange: "NYSE")
        #expect(tickNyse.symbol == "TICK-NYSE")

        // Malformed separators and foreign/FX pairs are rejected
        for invalid in [".NVDA", "NVDA.", "BRK..B", "-NVDA", "NVDA-", "EUR/USD", "SHOP.TO", "7203.T", "---"] {
            #expect(throws: DomainScopeError.invalidSymbol(invalid)) {
                _ = try Contract.normalizeUSSymbol(invalid)
            }
        }

        // DATA-KIT.md & Rule 4: US indices have no index options in Keel
        for indexRoot in ["SPX", "NDX", "RUT", "VIX", "SPXW"] {
            #expect(throws: DomainScopeError.indexNotTradable(symbol: indexRoot)) {
                _ = try Contract.option(underlying: indexRoot, expiry: "20261218", strike: 6_150, right: .call)
            }
            #expect(throws: DomainScopeError.indexNotTradable(symbol: indexRoot)) {
                _ = try Contract.fromIB(
                    symbol: indexRoot,
                    secType: "OPT",
                    currency: "USD",
                    exchange: "CBOE",
                    lastTradeDateOrContractMonth: "20261218",
                    strike: 6_150,
                    right: "C"
                )
            }
        }

        // Adjusted 3-decimal OCC strikes preserve precision and distinct canonical IDs
        let adj1 = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 182.125, right: .call)
        let adj2 = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 182.13, right: .call)
        #expect(adj1.option?.strikeLabel == "182.125")
        #expect(adj1.id != adj2.id)
    }

    @Test("IB wire sentinels, zero-bid OTM quotes, live account redaction, and Codable invariants hold")
    func wireSentinelsZeroBidQuotesRedactionAndDecodeInvariants() throws {
        let decoder = JSONDecoder()

        // IB EDecoder: -1.0 is a valid real daily theta and deep-ITM put delta; -2.0 and ±DBL_MAX are uncomputed sentinels
        let validThetaGreeks = OptionGreeks(delta: -1.0, theta: -1.0)
        #expect(validThetaGreeks.delta == -1.0)
        #expect(validThetaGreeks.theta == -1.0)

        let sentinelGreeks = OptionGreeks(delta: -2.0, theta: -2.0, vega: -Double.greatestFiniteMagnitude)
        #expect(sentinelGreeks.delta == nil)
        #expect(sentinelGreeks.theta == nil)
        #expect(sentinelGreeks.vega == nil)

        let sentinelGreeksJSON = Data(#"{"delta":-2.0,"gamma":-1.0,"theta":-2.0}"#.utf8)
        let decodedGreeks = try decoder.decode(OptionGreeks.self, from: sentinelGreeksJSON)
        #expect(decodedGreeks.delta == nil && decodedGreeks.gamma == nil && decodedGreeks.theta == nil)

        // Zero-bid OTM option (0.00 x 0.05) has midpoint 0.025 and spread 0.05; 0.00 x 0.00, -1.0, and crossed quotes are nil
        let zeroBidOption = Quote(symbol: "TSLA", bid: 0.0, ask: 0.05)
        #expect(abs((zeroBidOption.midpoint ?? 0) - 0.025) < 1e-12)
        #expect(abs((zeroBidOption.spread ?? 0) - 0.05) < 1e-12)
        #expect(Quote(symbol: "TSLA", bid: 0.0, ask: 0.0).midpoint == nil)
        #expect(Quote(symbol: "TSLA", bid: -1.0, ask: 0.05).midpoint == nil)
        #expect(Quote(symbol: "TSLA", bid: 10.05, ask: 10.00).spread == nil)
        #expect(Quote(symbol: "NVDA", last: .greatestFiniteMagnitude).last == nil)

        // IB DBL_MAX sentinels on Position, OrderExecution, and OrderWhatIfPreview normalize to nil without Infinity overflow
        let nvda = try Contract.stock("NVDA")
        let pos = try Position(
            contract: nvda,
            quantity: 600,
            averagePrice: 176.20,
            marketPrice: .greatestFiniteMagnitude,
            dayPnL: .greatestFiniteMagnitude,
            unrealizedPnL: -.greatestFiniteMagnitude
        )
        #expect(pos.marketPrice == nil && pos.marketValue == nil && pos.dayPnL == nil && pos.unrealizedPnL == nil)

        let openingFill = try OrderExecution(
            execId: "0002.01",
            orderId: 4103,
            contract: nvda,
            side: .buy,
            quantity: 100,
            price: 181.20,
            venue: "NASDAQ",
            timestamp: TestClock.canonicalNow,
            commission: 0.50,
            realizedPnL: .greatestFiniteMagnitude
        )
        #expect(openingFill.commission == 0.50 && openingFill.realizedPnL == nil)

        let preview = OrderWhatIfPreview(
            initMarginAfter: 160_000,
            initMarginAfterOutsideRth: .greatestFiniteMagnitude,
            commission: .greatestFiniteMagnitude,
            suggestedSize: .greatestFiniteMagnitude
        )
        #expect(preview.initMarginAfter == 160_000)
        #expect(preview.initMarginAfterOutsideRth == nil && preview.commission == nil && preview.suggestedSize == nil)

        // Non-finite Order prices and negative displaySize are rejected
        #expect(throws: DomainScopeError.self) {
            _ = try Order(orderId: 1, contract: nvda, side: .buy, orderType: "LMT", totalQuantity: 100, limitPrice: .nan)
        }
        #expect(throws: DomainScopeError.self) {
            _ = try Order(orderId: 2, contract: nvda, side: .buy, orderType: "LMT", totalQuantity: 100, limitPrice: 180.0, displaySize: -10)
        }

        // Rule 11: live 1-letter-prefix account IDs leak zero digits; punctuation-only account IDs fail validation
        #expect(AccountMode.redactAccountId("U1234821") == "U•••••••")
        #expect(!AccountMode.redactAccountId("U1234821").contains("1"))
        #expect(AccountMode.redactAccountId("12345678") == "[REDACTED]")
        #expect(throws: DomainScopeError.self) {
            _ = try AccountMode.validateAccountId("---")
        }

        // Decoded Watchlist, Bar, NotificationItem, and em-dash normalizeMinus enforce invariants
        let tamperedWatchlistJSON = Data(
            #"{"id":"held","isAutomatic":false,"isHidden":false,"name":"Held","symbols":["nvda","NVDA","brk-b"]}"#.utf8
        )
        let decodedHeld = try decoder.decode(Watchlist.self, from: tamperedWatchlistJSON)
        #expect(decodedHeld.isAutomatic && !decodedHeld.canRename && !decodedHeld.canDelete)
        #expect(decodedHeld.symbols == ["NVDA", "BRK B"])

        let invertedBarJSON = Data(
            #"{"close":184.0,"high":180.0,"interval":"5m","low":190.0,"open":182.0,"timestamp":0,"volume":-50}"#.utf8
        )
        let decodedBar = try decoder.decode(Bar.self, from: invertedBarJSON)
        #expect(decodedBar.high == 190.0 && decodedBar.low == 180.0 && decodedBar.volume == 0)

        let truncatedWickBarJSON = Data(
            #"{"close":184.0,"high":183.0,"interval":"5m","low":183.0,"open":182.0,"timestamp":0,"volume":10}"#.utf8
        )
        let decodedTruncatedBar = try decoder.decode(Bar.self, from: truncatedWickBarJSON)
        #expect(decodedTruncatedBar.high == 184.0 && decodedTruncatedBar.low == 182.0 && decodedTruncatedBar.volume == 10)

        let notif = NotificationItem(id: "n", timestamp: TestClock.canonicalNow, kind: .priceAlert, symbol: "brk/b", title: "T", body: "B")
        #expect(notif.symbol == "BRK B")
        let emptySymNotif = NotificationItem(id: "n2", timestamp: TestClock.canonicalNow, kind: .system, symbol: "   ", title: "T", body: "B")
        #expect(emptySymNotif.symbol == nil)

        #expect(KeelFormat.normalizeMinus("\u{2014}5.25") == "-5.25")
        #expect(KeelFormat.normalizeMinus("\u{2013}5.25") == "-5.25")
    }

    @Test("TestClock wakes decimal-second sleepers, Date-deadline sleepers, and setNow sleepers without floating-point drift")
    func testClockDecimalAndDateDeadlinePrecision() async throws {
        let start = TestClock.canonicalNow
        let clock = TestClock(now: start)

        // 1.1 s decimal sleep woken by exact .milliseconds(1100), and .milliseconds(1200) woken by advance(seconds: 1.2)
        let s11 = Task {
            try await clock.sleep(seconds: 1.1)
        }
        await clock.waitForSleepers(atLeast: 1)
        clock.advance(by: .milliseconds(1_100))
        try await s11.value
        #expect(clock.pendingSleeperCount == 0)

        let s12 = Task {
            try await clock.sleep(for: .milliseconds(1_200))
        }
        await clock.waitForSleepers(atLeast: 1)
        clock.advance(seconds: 1.2)
        try await s12.value
        #expect(clock.pendingSleeperCount == 0)

        // sleep(until:) across Date ULP rounding at canonicalNow + 0.6 s woken by .milliseconds(600)
        let clock2 = TestClock(now: start)
        let existentialClock: any KeelClock = clock2
        let untilTask = Task {
            try await existentialClock.sleep(until: start.addingTimeInterval(0.6))
        }
        await clock2.waitForSleepers(atLeast: 1)
        clock2.advance(by: .milliseconds(600))
        try await untilTask.value
        #expect(clock2.pendingSleeperCount == 0)

        // sleep(for: .milliseconds(300)) and .milliseconds(600) woken by setNow(start + 0.3) and setNow(start + 0.6)
        let clock3 = TestClock(now: start)
        let setNow300 = Task {
            try await clock3.sleep(for: .milliseconds(300))
        }
        let setNow600 = Task {
            try await clock3.sleep(for: .milliseconds(600))
        }
        await clock3.waitForSleepers(atLeast: 2)

        clock3.setNow(start.addingTimeInterval(0.3))
        try await setNow300.value
        #expect(clock3.pendingSleeperCount == 1)

        clock3.setNow(start.addingTimeInterval(0.6))
        try await setNow600.value
        #expect(clock3.pendingSleeperCount == 0)
        #expect(clock3.now == start.addingTimeInterval(0.6))
    }

    @Test("T22 symbol search normalizes share-class separators only, and paper/live mode comes strictly from account ID prefix D")
    func symbolSearchNormalizationAndAccountModeFromAccountNumber() throws {
        // 1. Turn `.`, `/` and `-` before a single-letter share class into a space before asking IB, keeping other punctuation intact:
        #expect(Contract.normalizeSymbolSearchQuery("BRK.B") == "BRK B")
        #expect(Contract.normalizeSymbolSearchQuery("BRK/B") == "BRK B")
        #expect(Contract.normalizeSymbolSearchQuery("BRK-B") == "BRK B")
        #expect(Contract.normalizeSymbolSearchQuery("  bf.a  ") == "bf a")
        #expect(SymbolSearchMatch.normalizeQuery("HEI/A") == "HEI A")
        #expect(Contract.normalizeSymbolSearchQuery("BRK B") == "BRK B")
        #expect(Contract.normalizeSymbolSearchQuery("berkshire") == "berkshire")
        #expect(Contract.normalizeSymbolSearchQuery("Amazon.com") == "Amazon.com")
        #expect(Contract.normalizeSymbolSearchQuery("Coca-Cola") == "Coca-Cola")

        // 2. Paper vs. live is inferred strictly from the account number (paper numbers start with `D`), never from the port:
        for paperId in ["D0000000", "DU0000000", "DF0000000", "DI0000000", "d0000000"] {
            #expect(AccountMode.inferred(fromAccountId: paperId) == .paper)
            let snap = GatewayInfoSnapshot(port: 14_001, accountId: try AccountNumber(paperId), accountMode: .live)
            #expect(snap.accountMode == .paper)
        }
        for liveId in ["U0000000", "F0000000", "I0000000"] {
            #expect(AccountMode.inferred(fromAccountId: liveId) == .live)
            let snap = GatewayInfoSnapshot(port: 14_002, accountId: try AccountNumber(liveId), accountMode: .paper)
            #expect(snap.accountMode == .live)
        }
    }

    // MARK: - 8. T23 Real Orders: Bracket Groups, Waiting Reasons, Stop Gap Warning, Finished Orders, Average Cost, & Search

    @Test("T23 recorded bracket forms one entry/target/stop group with exact waiting reasons and regular-hours stop gap warning")
    func t23RecordedBracketGroupWaitingReasonsAndStopGapWarning() throws {
        let ant = try Contract.stock("ANT", conId: 610_001, name: "Anthem Test Corp", primaryExchange: "NYSE")
        let dec22 = TradeDate(year: 2026, month: 12, day: 22)
        let night315am = dec22.easternDate(hour: 3, minute: 15)

        // Recorded Tape bracket (`clientId == 7`, `GATEWAY-FACTS.md` §Real orders):
        // Entry: LMT BUY 10 @ 145.50 with `outsideRth = true`, `Submitted`, `permId = 700_100`.
        // Target: LMT SELL 10 @ 152.00 with `outsideRth = true`, `PreSubmitted`, `whyHeld = "child"`.
        // Stop: STP SELL 10 @ 142.00 WITHOUT `outsideRth`, `PreSubmitted`, `whyHeld = "child,trigger"`, plus spurious `limitPrice` & `trailStopPrice`.
        let entry = try Order(
            id: "tape-entry",
            orderId: 71,
            permId: 700_100,
            clientId: 7,
            accountId: "DU0000000",
            contract: ant,
            side: .buy,
            orderType: "LMT",
            totalQuantity: 10,
            limitPrice: 145.50,
            trailStopPrice: 139.00, // Spurious IB wire field on LMT
            tif: .gtc,
            tradingHours: "extended",
            outsideRth: true,
            status: .submitted
        )
        let target = try Order(
            id: "tape-target",
            orderId: 72,
            permId: 700_101,
            clientId: 7,
            parentId: 71,
            parentPermId: 700_100,
            accountId: "DU0000000",
            contract: ant,
            side: .sell,
            orderType: "LMT",
            totalQuantity: 10,
            limitPrice: 152.00,
            tif: .gtc,
            tradingHours: "extended",
            outsideRth: true,
            ocaGroup: "700100",
            ocaType: 3,
            status: .preSubmitted,
            whyHeld: "child"
        )
        let stop = try Order(
            id: "tape-stop",
            orderId: 73,
            permId: 700_102,
            clientId: 7,
            parentId: 71,
            parentPermId: 700_100,
            accountId: "DU0000000",
            contract: ant,
            side: .sell,
            orderType: "STP",
            totalQuantity: 10,
            limitPrice: 141.00, // Spurious `lmtPrice` on `STP`
            auxPrice: 142.00,
            trailStopPrice: 140.00, // Spurious `trailStopPrice` on `STP`
            tif: .gtc,
            tradingHours: "regular",
            outsideRth: false,
            ocaGroup: "700100",
            ocaType: 3,
            status: .preSubmitted,
            whyHeld: "child,trigger"
        )

        // Feed in shuffled order `[stop, target, entry]` -> must form 1 group ordered `[entry, target, stop]`.
        let groups = OrderGroup.group([stop, target, entry], now: night315am)
        #expect(groups.count == 1)
        let group = try #require(groups.first)
        #expect(group.isLinkedGroup)
        #expect(group.members.map(\.role) == [.entry, .target, .stop])
        #expect(group.members.map(\.id) == ["tape-entry", "tape-target", "tape-stop"])

        let entryMember = try #require(group.entry)
        #expect(entryMember.isActive)
        #expect(entryMember.waitingReason == nil)
        #expect(entryMember.stopGapWarning == nil)

        let targetMember = try #require(group.target)
        #expect(!targetMember.isActive)
        #expect(targetMember.waitingReason?.waitsForEntry == true)
        #expect(targetMember.waitingReason?.waitsForTrigger == false)
        #expect(targetMember.waitingReason?.text == "Waits for the entry to fill.")
        #expect(targetMember.stopGapWarning == nil)

        let stopMember = try #require(group.stop)
        #expect(!stopMember.isActive)
        #expect(stopMember.waitingReason?.waitsForEntry == true)
        #expect(stopMember.waitingReason?.waitsForTrigger == true)
        #expect(stopMember.waitingReason?.triggerPrice == 142.00)
        #expect(stopMember.waitingReason?.text == "Waits for the entry to fill, then for its trigger price (142.00).")
        #expect(
            stopMember.stopGapWarning?.text
                == "This stop works in regular hours only. If the entry fills before 9:30 AM ET, nothing protects it until then."
        )
        #expect(stopMember.stopGapWarning?.regularOpenMinuteET == 570)
        #expect(stopMember.stopGapWarning?.nextRegularOpen == EasternWallTime(calendarDate: dec22, minuteOfDay: 570))

        // Custom schedule open time (`10:00 AM ET`) flows directly into the stop-gap warning text.
        let custom10amSchedule = SessionSchedule(profile: .usEquities, defaultRegularOpenMinute: 600)
        let customGroups = OrderGroup.group(
            [entry, target, stop],
            now: night315am,
            schedulesByContractId: [ant.id: custom10amSchedule]
        )
        #expect(
            customGroups.first?.stop?.stopGapWarning?.text
                == "This stop works in regular hours only. If the entry fills before 10:00 AM ET, nothing protects it until then."
        )

        // Keel's own attached stop (`STP LMT` sharing the entry's `outsideRth` hours) carries NO gap warning.
        let keelStopLmt = try Order(
            id: "keel-stop",
            orderId: 74,
            permId: 700_103,
            clientId: 0,
            parentPermId: 700_100,
            accountId: "DU0000000",
            contract: ant,
            side: .sell,
            orderType: "STP LMT",
            totalQuantity: 10,
            limitPrice: 141.80,
            auxPrice: 142.00,
            tif: .gtc,
            tradingHours: "extended",
            outsideRth: true,
            status: .preSubmitted,
            whyHeld: "child,trigger"
        )
        let keelGroups = OrderGroup.group([entry, keelStopLmt], now: night315am)
        #expect(keelGroups.count == 1)
        #expect(keelGroups.first?.stop?.stopGapWarning == nil)

        // Different `clientId`s with colliding `orderId`/`parentId` (without `parentPermId` or `ocaGroup`) do NOT merge.
        let client1Order = try Order(
            id: "c1-10",
            orderId: 10,
            clientId: 1,
            contract: ant,
            side: .buy,
            orderType: "LMT",
            totalQuantity: 5,
            limitPrice: 145.00,
            status: .submitted
        )
        let client2ChildOfOwn10 = try Order(
            id: "c2-child",
            orderId: 11,
            clientId: 2,
            parentId: 10,
            contract: ant,
            side: .sell,
            orderType: "STP",
            totalQuantity: 5,
            auxPrice: 140.00,
            status: .preSubmitted,
            whyHeld: "child,trigger"
        )
        #expect(OrderGroup.group([client1Order, client2ChildOfOwn10], now: night315am).count == 2)

        // Night `MKT` without `outsideRth` (`PreSubmitted`, `whyHeld == nil`) & `locate` waiting reasons:
        let tsla = try Contract.stock("TSLA")
        let nightMarketSell = try Order(
            id: "night-mkt",
            orderId: 80,
            clientId: 7,
            contract: tsla,
            side: .sell,
            orderType: "MKT",
            totalQuantity: 100,
            tif: .day,
            tradingHours: "regular",
            outsideRth: false,
            status: .preSubmitted,
            whyHeld: nil
        )
        let nightWait = try #require(nightMarketSell.waitingReason(now: night315am))
        #expect(nightWait.nextOpen == EasternWallTime(calendarDate: dec22, minuteOfDay: 570))
        #expect(nightWait.text == "Waits for 9:30 AM ET.")

        let shortLocateOrder = try Order(
            id: "locate-ord",
            orderId: 81,
            clientId: 7,
            contract: tsla,
            side: .sell,
            orderType: "LMT",
            totalQuantity: 100,
            limitPrice: 350.00,
            status: .preSubmitted,
            whyHeld: "locate"
        )
        let locateWait = try #require(shortLocateOrder.waitingReason(now: night315am))
        #expect(locateWait.waitsForLocate)
        #expect(locateWait.text == "Shares to borrow are being located.")
    }

    @Test("T23 finished orders without totalQuantity, type-gated price fields, commission-inclusive average cost, and symbol search rules")
    func t23FinishedOrdersPriceHygieneAverageCostAndSearch() throws {
        let ant = try Contract.stock("ANT", conId: 610_001, name: "Anthem Test Corp", primaryExchange: "NYSE")
        let dec22 = TradeDate(year: 2026, month: 12, day: 22)

        // 1. Filled order without `totalQuantity` defaults `totalQuantity` to `filledQuantity` (both init and Codable JSON).
        let filledNoTotal = try Order(
            id: "done-fill",
            orderId: 90,
            permId: 700_200,
            clientId: 7,
            contract: ant,
            side: .buy,
            orderType: "LMT",
            totalQuantity: nil,
            filledQuantity: 1,
            limitPrice: 146.00,
            averageFillPrice: 145.58,
            outsideRth: true,
            status: .filled
        )
        #expect(filledNoTotal.totalQuantity == 1)
        #expect(filledNoTotal.remainingQuantity == 0)

        let rawJSONWithoutTotal = Data(
            """
            {
              "id": "done-json",
              "orderId": 91,
              "clientId": 7,
              "accountId": "DU0000000",
              "contract": {"symbol":"ANT","kind":"stock","currency":"USD","exchange":"SMART","primaryExchange":"NYSE","multiplier":1,"minTick":0.01},
              "side": "BUY",
              "orderType": "LMT",
              "filledQuantity": 3,
              "limitPrice": 146.0,
              "tif": "DAY",
              "status": "Filled"
            }
            """.utf8
        )
        let decodedNoTotal = try JSONDecoder().decode(Order.self, from: rawJSONWithoutTotal)
        #expect(decodedNoTotal.totalQuantity == 3)
        #expect(decodedNoTotal.filledQuantity == 3)

        let finishedFill = CompletedOrder(
            order: filledNoTotal,
            completedAt: dec22.easternDate(hour: 3, minute: 19, second: 48),
            statusText: "Filled Size: 1"
        )
        #expect(finishedFill.outcome == .filled)
        #expect(finishedFill.brokerWords == "Filled Size: 1")
        #expect(finishedFill.finishedAt == dec22.easternDate(hour: 3, minute: 19, second: 48))

        // Cancelled, rejected, and expired finished orders + verbatim Cancelled sentence.
        let cancelledOrd = try Order(
            id: "done-cancel",
            orderId: 92,
            permId: 700_201,
            clientId: 7,
            contract: ant,
            side: .buy,
            orderType: "LMT",
            totalQuantity: 10,
            filledQuantity: 0,
            limitPrice: 145.50,
            outsideRth: true,
            status: .cancelled
        )
        let cancelTime = dec22.easternDate(hour: 3, minute: 20, second: 41)
        let finishedCancel = CompletedOrder(
            order: cancelledOrd,
            completedAt: cancelTime,
            statusText: "Cancelled by Trader"
        )
        #expect(finishedCancel.outcome == .cancelled)
        #expect(finishedCancel.completedAt == cancelTime)
        #expect(finishedCancel.statusText == "Cancelled by Trader")
        #expect(CompletedOrderOutcome.infer(status: .inactive, statusText: "Rejected by System") == .rejected)
        #expect(CompletedOrderOutcome.infer(status: .cancelled, statusText: "Expired") == .expired)
        #expect(CompletedOrder.cancelledTodayOnlySentence == "Cancelled orders come from IBKR and cover today only.")

        // 2. Type-gated price hygiene (`trailStopPrice` on MKT/LMT/STP and `limitPrice` on STP are ignored).
        let noisyStp = try Order(
            id: "noisy-stp",
            orderId: 93,
            contract: ant,
            side: .sell,
            orderType: "STP",
            totalQuantity: 10,
            limitPrice: 139.00,
            auxPrice: 142.00,
            trailStopPrice: 138.00,
            status: .preSubmitted,
            whyHeld: "trigger"
        )
        #expect(noisyStp.relevantStopPrice == 142.00)
        #expect(noisyStp.relevantLimitPrice == nil)
        #expect(noisyStp.relevantTrailStopPrice == nil)
        #expect(OrderDescriber.sentence(noisyStp).contains("142.00"))
        #expect(!OrderDescriber.sentence(noisyStp).contains("139.00"))
        #expect(!OrderDescriber.sentence(noisyStp).contains("138.00"))

        let noisyMkt = try Order(
            id: "noisy-mkt",
            orderId: 94,
            contract: ant,
            side: .buy,
            orderType: "MKT",
            totalQuantity: 10,
            limitPrice: 150.00,
            trailStopPrice: 140.00,
            status: .submitted
        )
        #expect(noisyMkt.relevantLimitPrice == nil)
        #expect(noisyMkt.relevantTrailStopPrice == nil)

        // 3. Commission-inclusive average cost: after buy, after adding, and unchanged after partial close.
        let open1 = Position.averagePriceAfterFill(
            previousQuantity: 0,
            previousAveragePrice: 0.0,
            fillSide: .buy,
            fillQuantity: 1,
            fillPrice: 145.58,
            commission: 1.00
        )
        #expect(open1.quantity == 1)
        #expect(open1.averagePrice == 146.58)

        let openExactMicros = Position.averagePriceAfterFill(
            previousQuantity: 0,
            previousAveragePrice: 0.0,
            fillSide: .buy,
            fillQuantity: 1,
            fillPrice: 145.58,
            commission: 1.000003
        )
        #expect(openExactMicros.averagePrice == 146.580003)

        let add1 = Position.averagePriceAfterFill(
            previousQuantity: open1.quantity,
            previousAveragePrice: open1.averagePrice,
            fillSide: .buy,
            fillQuantity: 1,
            fillPrice: 148.42,
            commission: 1.00
        )
        #expect(add1.quantity == 2)
        #expect(add1.averagePrice == 148.00)

        let partialClose = Position.averagePriceAfterFill(
            previousQuantity: add1.quantity,
            previousAveragePrice: add1.averagePrice,
            fillSide: .sell,
            fillQuantity: 1,
            fillPrice: 155.00,
            commission: 1.00
        )
        #expect(partialClose.quantity == 1)
        #expect(partialClose.averagePrice == 148.00)

        // 4. Symbol search filtering: STK + USD + primaryExchange != VALUE, indexes strictly from built-in list.
        let resolved = SymbolSearchMatch.resolve(
            query: "SP",
            brokerCandidates: [
                RawSymbolSearchCandidate(conId: 756_733, symbol: "SPY", secType: "STK", name: "SPDR S&P 500 ETF Trust", primaryExchange: "ARCA", currency: "USD"),
                RawSymbolSearchCandidate(conId: 999_001, symbol: "SPX", secType: "IND", name: "Kalshi S&P Event", primaryExchange: "KALSHI", currency: "USD"),
                RawSymbolSearchCandidate(conId: 999_002, symbol: "SPFOR", secType: "IND", name: "ForecastEx Event", primaryExchange: "FORECASTX", currency: "USD"),
                RawSymbolSearchCandidate(conId: 999_003, symbol: "SPDEL", secType: "STK", name: "Delisted Corp", primaryExchange: "VALUE", currency: "USD"),
                RawSymbolSearchCandidate(conId: 999_004, symbol: "", secType: "BOND", name: "US Treasury Bond", primaryExchange: "BOND", currency: "USD"),
                RawSymbolSearchCandidate(conId: 999_005, symbol: "SPFUND", secType: "FUND", name: "Mutual Fund", primaryExchange: "FUNDSERV", currency: "USD"),
                RawSymbolSearchCandidate(conId: 999_006, symbol: "SPCAD", secType: "STK", name: "Canadian Listing", primaryExchange: "TSE", currency: "CAD")
            ]
        )
        #expect(resolved.map(\.symbol) == ["SPY", "SPX"])
        #expect(resolved.first(where: { $0.symbol == "SPX" })?.primaryExchange == "CBOE")
        #expect(resolved.first(where: { $0.symbol == "SPX" })?.kind == .index)
        let exactSPX = SymbolSearchMatch.resolve(query: "SPX", brokerCandidates: [
            RawSymbolSearchCandidate(conId: 999_001, symbol: "SPX", secType: "IND", name: "Kalshi S&P Event", primaryExchange: "KALSHI", currency: "USD")
        ])
        #expect(exactSPX.map(\.symbol) == ["SPX"])
        #expect(exactSPX.first?.primaryExchange == "CBOE")
    }

    @Test("Waiting for sleepers that never come ends with the task that waits", .timeLimit(.minutes(1)))
    func waitingForSleepersIsCancelled() async throws {
        let clock = TestClock()
        let waiting = Task { await clock.waitForSleepers(atLeast: 1) }
        try await Task.sleep(for: .milliseconds(5))
        waiting.cancel()
        await waiting.value
        let late = Task { await clock.waitForSleepers(atLeast: 1) }
        late.cancel()
        await late.value
        // The one that is not cancelled still hears of its sleeper.
        let patient = Task { await clock.waitForSleepers(atLeast: 1) }
        let sleeper = Task { try await clock.sleep(for: .seconds(1)) }
        await patient.value
        clock.advance(by: .seconds(1))
        try await sleeper.value
    }

    @Test("How an option settles, in the broker's words, stays with the contract; other words are no answer")
    func optionSettlement() throws {
        #expect(OptionSettlement(brokerText: "Cash") == .cash && OptionSettlement(brokerText: "Physical Delivery") == .delivery)
        #expect(OptionSettlement(brokerText: nil) == nil && OptionSettlement(brokerText: "") == nil && OptionSettlement(brokerText: "other") == nil)
        // A contract saved before Keel kept it.
        let spec = try OptionSpec(expiry: "20261218", strike: 340, right: .put, settlement: .delivery)
        let data = try JSONEncoder().encode(spec)
        #expect(try JSONDecoder().decode(OptionSpec.self, from: data) == spec)
        var old = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        old["settlement"] = nil
        #expect(try JSONDecoder().decode(OptionSpec.self, from: JSONSerialization.data(withJSONObject: old)).settlement == nil)
    }
}
