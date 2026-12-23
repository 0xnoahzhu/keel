import Foundation
import Synchronization
import Testing
@testable import KeelDomain
import KeelTestSupport

/// The findings of the reviews of `T13` and `T21` that concern `KeelDomain` (`docs/dev/reviews/`), one test per fault.
@Suite("KeelDomain T24 — Order Requests, Contract Identity, Event Folding, Historical Hours, and Raw Values")
struct BrokerBoundaryReviewTests {

    // MARK: - Shared Fixtures

    private static func nvda() throws -> Contract {
        try Contract.stock("NVDA", conId: 4_815_747, name: "NVIDIA Corp")
    }

    private static let nvdaQuote = Quote(symbol: "NVDA", last: 184.35, bid: 184.34, ask: 184.36, previousClose: 178.39)

    private static func date(_ month: Int, _ day: Int) -> TradeDate {
        TradeDate(year: 2026, month: month, day: day)
    }

    private static func account() throws -> AccountFigures {
        try AccountFigures(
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
            asOfLabel: "1:50 PM",
            asOfTimestamp: TestClock.canonicalNow.addingTimeInterval(-120)
        )
    }

    private static func standardCall() throws -> Contract {
        try Contract.option(
            underlying: "AAPL", expiry: "20261218", strike: 220.0, right: .call, multiplier: 100, conId: 500_001, tradingClass: "AAPL"
        )
    }

    private static func adjustedCall() throws -> Contract {
        try Contract.option(
            underlying: "AAPL", expiry: "20261218", strike: 220.0, right: .call, multiplier: 150, conId: 500_002, tradingClass: "AAPL1"
        )
    }

    // MARK: - T13, Finding 1: `BrokerOrderRequest(draft:)`

    @Test("A draft sized in dollars, or in dollars at risk, asks for the computed shares and not for the number left in the share field")
    func requestSizesDollarAndRiskDrafts() throws {
        let nvda = try Self.nvda()
        let dollars = OrderDraft(
            contract: nvda, side: .buy, orderType: "LMT", sizeMode: .dollars, quantity: 100, dollarAmount: 5_000.0, limitPrice: 184.00
        )
        #expect(BrokerOrderRequest(draft: dollars).quantity == 27)

        var risk = OrderDraft(
            contract: nvda, side: .buy, orderType: "LMT", sizeMode: .riskDollars, quantity: 100, riskDollars: 250.0,
            limitPrice: 184.00, bracketStopPrice: 179.00
        )
        #expect(BrokerOrderRequest(draft: risk).quantity == 50)

        // Without a stop there is no size: nothing may be sent for the 100 shares the field still holds.
        risk.bracketStopPrice = nil
        #expect(BrokerOrderRequest(draft: risk).quantity == 0)

        // What the ticket has computed goes before.
        #expect(BrokerOrderRequest(draft: dollars, resolvedQuantity: 26).quantity == 26)
    }

    @Test("A date of an earlier GTD choice does not travel with another time in force")
    func requestSendsGoodTillDateOnlyWithGTD() throws {
        let nvda = try Self.nvda()
        let stale = OrderDraft(
            contract: nvda, side: .buy, orderType: "LMT", quantity: 20, limitPrice: 183.00, tif: .gtc, goodTillDate: "Fri, Dec 11"
        )
        #expect(BrokerOrderRequest(draft: stale).goodTillDate == nil)
        let active = OrderDraft(
            contract: nvda, side: .buy, orderType: "LMT", quantity: 20, limitPrice: 183.00, tif: .gtd, goodTillDate: "Fri, Dec 11"
        )
        #expect(BrokerOrderRequest(draft: active).goodTillDate == "Fri, Dec 11")
    }

    @Test("A combination at the market carries no limit price; one with a limit keeps it")
    func requestMarketCombinationHasNoLimit() throws {
        let nvda = try Self.nvda()
        let c185 = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 185.0, right: .call, conId: 920_185)
        let c190 = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 190.0, right: .call, conId: 920_190)
        let legs = [
            try ComboOrderLeg(conId: 920_185, ratio: 1, side: .buy, contract: c185),
            try ComboOrderLeg(conId: 920_190, ratio: 1, side: .sell, contract: c190)
        ]
        let market = OrderDraft(contract: nvda, comboLegs: legs, side: .buy, orderType: "MKT", quantity: 2, limitPrice: 1.45)
        #expect(BrokerOrderRequest(draft: market).limitPrice == nil)
        let limit = OrderDraft(contract: nvda, comboLegs: legs, side: .buy, orderType: "LMT", quantity: 2, limitPrice: 1.45)
        #expect(BrokerOrderRequest(draft: limit).limitPrice == 1.45)
    }

    @Test("IB's other spellings of an order type become the one Keel sends")
    func requestCanonicalizesOrderTypes() throws {
        let nvda = try Self.nvda()
        for (raw, canonical) in [("TRAILLMT", "TRAIL LIMIT"), ("midpx", "MIDPRICE"), ("STPLMT", "STP LMT"), (" lmt ", "LMT")] {
            #expect(BrokerOrderRequest(contract: nvda, side: .sell, orderType: raw, quantity: 10).orderType == canonical)
        }
    }

    @Test("Snap orders without an offset send 0.00, and only trailing orders send a first stop price")
    func requestSnapOffsetAndTrailingStop() throws {
        let nvda = try Self.nvda()
        for type in ["SNAP MID", "SNAP MKT"] {
            let snap = OrderDraft(contract: nvda, side: .buy, orderType: type, quantity: 40, offsetValue: nil)
            #expect(BrokerOrderRequest(draft: snap).auxPrice == 0.0)
        }

        let limit = OrderDraft(contract: nvda, side: .sell, orderType: "LMT", quantity: 10, limitPrice: 190.0, initialStop: 180.0)
        #expect(BrokerOrderRequest(draft: limit).trailStopPrice == nil)
        let trail = OrderDraft(
            contract: nvda, side: .sell, orderType: "TRAIL", quantity: 10, trailing: .amount(2.0), initialStop: 180.0
        )
        #expect(BrokerOrderRequest(draft: trail).trailStopPrice == 180.0)
    }

    @Test("Adaptive without a chosen priority is Normal, and without the algorithm there is no priority")
    func requestAdaptivePriority() throws {
        let nvda = try Self.nvda()
        var draft = OrderDraft(contract: nvda, side: .buy, orderType: "LMT", quantity: 15, limitPrice: 184.00, algoStrategy: "Adaptive")
        #expect(BrokerOrderRequest(draft: draft).adaptivePriority == .normal)
        draft.adaptivePriority = .urgent
        #expect(BrokerOrderRequest(draft: draft).adaptivePriority == .urgent)
        draft.algoStrategy = nil
        #expect(BrokerOrderRequest(draft: draft).adaptivePriority == nil)
    }

    @Test("An empty one-time stop adjustment is not sent")
    func requestDropsEmptyStopAdjustment() throws {
        let nvda = try Self.nvda()
        var draft = OrderDraft(
            contract: nvda, side: .sell, orderType: "STP", quantity: 15, stopPrice: 178.0, adjustableStop: OneTimeStopAdjustment()
        )
        #expect(BrokerOrderRequest(draft: draft).adjustableStop == nil)
        let configured = OneTimeStopAdjustment(triggerPrice: 190.0, adjustedStopPrice: 184.0)
        draft.adjustableStop = configured
        #expect(BrokerOrderRequest(draft: draft).adjustableStop == configured)
    }

    @Test("24/7 stays on SMART; only the hours that another program chose on the exchange EARLY go to it, and never for an option")
    func onlyTheEarlyVenueLeavesSmart() throws {
        let nvda = try Self.nvda()
        func request(_ contract: Contract, _ hours: TradingHoursChoice) -> BrokerOrderRequest {
            BrokerOrderRequest(
                draft: OrderDraft(contract: contract, side: .buy, orderType: "LMT", quantity: 15, limitPrice: 184.00, tradingHours: hours)
            )
        }
        let early = request(nvda, .earlyVenueOnly)
        #expect(early.contract.exchange == "EARLY")
        #expect(early.contract.id == nvda.id)
        #expect(early.contract.conId == nvda.conId)
        #expect(early.tradingHours == .earlyVenueOnly)
        #expect(request(nvda, .always).contract == nvda)
        #expect(request(nvda, .extended).contract == nvda)
        let put = try Contract.option(underlying: "TSLA", expiry: "20261218", strike: 340.0, right: .put)
        #expect(request(put, .earlyVenueOnly).contract == put)

        // The request and the order of one draft name the same contract.
        let draft = OrderDraft(contract: nvda, side: .buy, orderType: "LMT", quantity: 15, limitPrice: 184.00, tradingHours: .earlyVenueOnly)
        #expect(try draft.toOrder().contract == BrokerOrderRequest(draft: draft).contract)
    }

    // MARK: - T13, Finding 1 and T21, Finding 5: Dates, Labels, and Numbers

    @Test("Headlines, articles and bulletins of the evening belong to the next trade date, on Sunday from 6:00 PM")
    func eveningNewsBelongsToTheNextTradeDate() {
        func dates(_ day: TradeDate, _ hour: Int, _ minute: Int) -> [TradeDate] {
            let timestamp = day.easternDate(hour: hour, minute: minute)
            let headline = NewsHeadline(
                id: "h", providerCode: "BRFG", providerName: "Briefing.com", timestamp: timestamp, dayOffset: 0,
                minuteET: hour * 60 + minute, timeLabel: "", headline: "Evening update"
            )
            let article = NewsArticleBody(
                id: "h", providerCode: "BRFG", providerName: "Briefing.com", timestamp: timestamp, dayOffset: 0,
                minuteET: hour * 60 + minute, timeLabel: "", headline: "Evening update", paragraphs: ["Steady."]
            )
            let bulletin = ExchangeBulletin(
                id: "b", kind: .system, timestamp: timestamp, dayOffset: 0, minuteET: hour * 60 + minute, title: "Maintenance", text: "Notice."
            )
            return [headline.tradeDate, article.tradeDate, bulletin.tradeDate]
        }
        #expect(dates(Self.date(12, 3), 20, 15) == Array(repeating: Self.date(12, 4), count: 3))
        #expect(dates(Self.date(12, 3), 19, 59) == Array(repeating: Self.date(12, 3), count: 3))
        #expect(dates(Self.date(12, 6), 18, 30) == Array(repeating: Self.date(12, 7), count: 3))
        #expect(dates(Self.date(12, 24), 21, 0) == Array(repeating: Self.date(12, 28), count: 3))
    }

    @Test("Times in brackets, with a full stop or with another zone, and dates with their weekday are read")
    func labelParserReadsPunctuationZonesAndWeekdays() throws {
        #expect(KeelLabelRawParser.parseMinuteET(in: "(4:00 PM)") == 960)
        #expect(KeelLabelRawParser.parseMinuteET(in: "as of 13:50,") == 830)
        #expect(KeelLabelRawParser.parseMinuteET(in: "Restarts at 11:45 PM.") == 1_425)
        #expect(KeelLabelRawParser.parseMinuteET(in: "8 PM") == 1_200)

        let central = try #require(KeelLabelRawParser.parseTimeToken("20261222 15:00:00 US/Central"))
        #expect(central.minuteET == 960)
        #expect(central.formattedLabel == "4:00 PM")
        #expect(central.timestamp == Self.date(12, 22).easternDate(hour: 16, minute: 0))
        // In summer 17:50 UTC is 1:50 PM in New York.
        #expect(KeelLabelRawParser.parseTimeToken("20260715 17:50:00 UTC")?.minuteET == 830)
        #expect(KeelLabelRawParser.parseTimeToken("20261222 03:20:41 US/Eastern")?.minuteET == 200)
        // Without a day, Chicago is always an hour behind New York; the distance to UTC depends on the season.
        #expect(KeelLabelRawParser.parseMinuteET(in: "15:00:00 US/Central") == 960)
        #expect(KeelLabelRawParser.parseMinuteET(in: "17:50:00 UTC") == nil)
        // Words that are no time stay none, and a word is not taken for a zone.
        #expect(KeelLabelRawParser.parseMinuteET(in: "Dec 18") == nil)
        #expect(KeelLabelRawParser.parseMinuteET(in: "Last trade 4:00 PM ET") == 960)

        let today = TradeDate.canonicalMockToday
        #expect(KeelLabelRawParser.parseTradeDate(from: "Fri, Dec 18", referenceDate: today) == Self.date(12, 18))
        #expect(KeelLabelRawParser.parseTradeDate(from: "Friday Dec 18 2026") == Self.date(12, 18))
        #expect(KeelLabelRawParser.parseTradeDate(from: "Fri, Feb 30 2026") == nil)
        #expect(PostExpirationOutlook(expiryLabel: "Fri, Dec 18 2026", margin: 100_000, excessLiquidity: 50_000).expiryDate == Self.date(12, 18))
        // A day without its year names no date: only who knows today can say which year is meant.
        #expect(PostExpirationOutlook(expiryLabel: "Fri, Dec 18", margin: 100_000, excessLiquidity: 50_000).expiryDate == nil)
    }

    @Test("Values that are no numbers end neither in a quote at a fill nor in a crash of the outage note")
    func nonFiniteValuesAreRefused() {
        let now = TestClock.canonicalNow
        let snapshot = BidAskSnapshot(timestamp: now, bid: .infinity, ask: .nan)
        #expect(snapshot.bid == 0.0)
        #expect(snapshot.ask == 0.0)
        let oneSided = BidAskSnapshot(timestamp: now, bid: 184.34, ask: .nan)
        #expect(oneSided.bid == 184.34)
        #expect(oneSided.ask == 184.34)
        #expect(BidAskSnapshot(timestamp: now, bid: .nan, ask: 184.36).ask == 184.36)

        #expect(BrokerOutageRecoverySummary(lostAt: now, restoredAt: now.addingTimeInterval(42)).downDurationSeconds == 42)
        #expect(BrokerOutageRecoverySummary(lostAt: now, restoredAt: now.addingTimeInterval(-5)).downDurationSeconds == 0)
    }

    @Test("The price change of a scanner row is in dollars, never the percentage of the ranking")
    func scannerPriceChangeIsInDollars() throws {
        let nvda = try Self.nvda()
        let gain = ScannerRow(scannerCode: "TOP_PERC_GAIN", rank: 1, contract: nvda, last: 105.00, changePercent: 5.00, metricValue: 5.00)
        #expect(gain.extraKind == .priceChange)
        #expect(gain.extraValue == 5.00)
        let loss = ScannerRow(
            scannerCode: "TOP_PERC_LOSE", rank: 1, contract: nvda, last: 13.49, changePercent: -5.00, extraLabel: "\u{2212}0.71", metricValue: -5.00
        )
        #expect(loss.extraKind == .priceChange)
        #expect(loss.extraValue == -0.71)
        // Without a price there is no change in dollars, and the percentage does not stand in for it.
        let unknown = ScannerRow(scannerCode: "TOP_PERC_GAIN", rank: 1, contract: nvda, changePercent: 5.00, metricValue: 5.00)
        #expect(unknown.extraValue == nil)
        #expect(unknown.metricValue == 5.00)
        let active = ScannerRow(scannerCode: "MOST_ACTIVE", rank: 1, contract: nvda, volume: 1_000, metricValue: 1_000)
        #expect(active.extraKind == .dollarVolume)
        #expect(active.extraValue == nil)
    }

    // MARK: - T21, Finding 1: `Contract.id` Is the Identity

    @Test("An adjusted option has an id of its own; the standard one keeps its id with and without its trading class")
    func adjustedOptionsHaveTheirOwnId() throws {
        #expect(try Self.standardCall().id == "AAPL-20261218-220-C")
        #expect(try Self.adjustedCall().id == "AAPL-20261218-220-C-AAPL1-m150")
        #expect(try Contract.option(underlying: "AAPL", expiry: "20261218", strike: 220.0, right: .call).id == "AAPL-20261218-220-C")
        // The options of a share class trade under the letters without the space.
        #expect(
            try Contract.option(underlying: "BRK B", expiry: "20261218", strike: 500.0, right: .call, tradingClass: "BRKB").id
                == "BRK B-20261218-500-C"
        )
        #expect(
            try Contract.option(underlying: "AAPL", expiry: "20261218", strike: 22.0, right: .call, multiplier: 10).id
                == "AAPL-20261218-22-C-m10"
        )
    }

    @Test("A slow reader gets the quotes and greeks of a standard and an adjusted option, not only the later one")
    func hubKeepsStandardAndAdjustedOptionsApart() async throws {
        let standard = try Self.standardCall()
        let adjusted = try Self.adjustedCall()
        let hub = BrokerEventHub()
        let stream = hub.subscribe()
        hub.publish([
            .quoteUpdated(contractId: standard.id, quote: Quote(symbol: "AAPL", last: 5.10)),
            .quoteUpdated(contractId: adjusted.id, quote: Quote(symbol: "AAPL", last: 8.40)),
            .optionGreeksUpdated(contract: standard, greeks: OptionGreeks(delta: 0.51)),
            .optionGreeksUpdated(contract: adjusted, greeks: OptionGreeks(delta: 0.68))
        ])
        hub.finishAll()

        var lasts: [Double?] = []
        var deltas: [Double?] = []
        for await event in stream {
            switch event {
            case .quoteUpdated(_, let quote): lasts.append(quote.last)
            case .optionGreeksUpdated(_, let greeks): deltas.append(greeks.delta)
            default: break
            }
        }
        #expect(lasts == [5.10, 8.40])
        #expect(deltas == [0.51, 0.68])
    }

    @Test("The portfolio finds quotes kept under Contract.id")
    func portfolioFindsQuotesByContractId() throws {
        let nvda = try Self.nvda()
        let spy = try Contract.etf("SPY", conId: 756_733, name: "SPDR S&P 500 ETF")
        let tsla = try Contract.stock("TSLA", conId: 76_792_991, name: "Tesla Inc")
        let put = try Contract.option(underlying: "TSLA", expiry: "20261218", strike: 340.0, right: .put)
        let quotes: [String: Quote] = [
            nvda.id: Quote(symbol: "NVDA", last: 200.00, bid: 199.99, ask: 200.01, previousClose: 190.00),
            spy.id: Quote(symbol: "SPY", last: 615.00, previousClose: 610.00),
            tsla.id: Quote(symbol: "TSLA", last: 342.00, previousClose: 345.00),
            put.id: Quote(symbol: "TSLA", last: 9.20, bid: 9.10, ask: 9.30, previousClose: 8.85, markPrice: 9.20)
        ]
        let rows = PortfolioCalculator.positionRows(
            positions: [
                try Position(id: "NVDA", contract: nvda, quantity: 100, averagePrice: 176.20),
                try Position(id: "TSLA-P340", contract: put, quantity: -2, averagePrice: 9.80)
            ],
            quotesBySymbol: quotes,
            account: try Self.account(),
            betasBySymbol: ["NVDA": 1.5, "TSLA": 1.8]
        )
        let nvdaRow = try #require(rows.first { $0.id == "NVDA" })
        #expect(nvdaRow.lastPrice == 200.00)
        #expect(nvdaRow.betaWeightedDelta != nil)
        let putRow = try #require(rows.first { $0.id == "TSLA-P340" })
        #expect(putRow.lastPrice == 9.20)
        #expect(putRow.underlyingLastPrice == 342.00)
    }

    @Test("A typed order finds the quote kept under Contract.id")
    func commandParserFindsQuotesByContractId() throws {
        let nvda = try Self.nvda()
        let put = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 180.0, right: .put)
        let command = OrderCommandParser.parse(
            "buy $5000 nvda",
            universe: [nvda],
            quotes: [
                nvda.id: Quote(symbol: "NVDA", last: 200.00, bid: 199.99, ask: 200.01),
                put.id: Quote(symbol: "NVDA", last: 4.20, bid: 4.10, ask: 4.30)
            ],
            account: try Self.account()
        )
        #expect(command.isValid)
        #expect(command.limitPrice == 200.01)
        #expect(command.quantity == 24)
    }

    @Test("Alerts work from quotes and bars that are kept under Contract.id alone, and a fast move is measured on the last price")
    func alertsWorkFromContractIds() throws {
        let nvda = try Self.nvda()
        let tsla = try Contract.stock("TSLA", conId: 76_792_991, name: "Tesla Inc")
        let put = try Contract.option(underlying: "TSLA", expiry: "20261218", strike: 340.0, right: .put)
        let held = try Position(id: "TSLA-P340", contract: put, quantity: -2, averagePrice: 9.80)
        let dailyBars = (0..<25).map { index in
            Bar(
                timestamp: TradeDate.canonicalMockToday.addingCalendarDays(index - 25).easternDate(hour: 9, minute: 30),
                open: 180.0, high: 181.0, low: 179.0, close: 180.0, volume: 1_000, interval: .day1
            )
        }
        var state = try AlertEngineState()
            .addingRule(AlertRule(
                id: "fast",
                subject: .symbol(nvda),
                condition: AlertCondition(kind: .fastRise, parameters: [.value: .number(3.0), .windowMinutes: .number(5)]),
                repeatRule: .onlyOnce,
                hours: .regularOnly
            ))
            .addingRule(AlertRule(
                id: "strike",
                subject: .option(contract: put, position: held),
                condition: AlertCondition(kind: .stockNearStrike, parameters: [.value: .number(1.0)]),
                repeatRule: .onlyOnce,
                hours: .regularOnly
            ))
            .addingRule(AlertRule(
                id: "average",
                subject: .symbol(nvda),
                condition: AlertCondition(kind: .movingAverage, parameters: [.period: .number(20), .direction: .choice("up")]),
                repeatRule: .onlyOnce,
                hours: .regularOnly
            ))

        // Ten samples over 4:30 minutes, then one after exactly 5 minutes: the last price goes up 4.0 %, the middle of
        // bid and ask only 2.9 %, below the 3 % of the alert.
        let start = TradeDate.canonicalMockToday.easternDate(hour: 10, minute: 0)
        func snapshot(after seconds: Double, last: Double, bid: Double, tsla price: Double) -> AlertMarketSnapshot {
            AlertMarketSnapshot(
                timestamp: start.addingTimeInterval(seconds),
                quotesByContractId: [
                    nvda.id: Quote(symbol: "NVDA", last: last, bid: bid, ask: bid + 0.10),
                    tsla.id: Quote(symbol: "TSLA", last: price),
                    put.id: Quote(symbol: "TSLA", last: 9.00, bid: 9.40, ask: 9.60)
                ],
                barsBySeries: [AlertBarSeriesKey(symbol: nvda.id, interval: .day1): dailyBars]
            )
        }
        for step in 0..<10 {
            state = AlertEvaluator.evaluate(state: state, snapshot: snapshot(after: Double(step * 30), last: 175.0, bid: 170.0, tsla: 350.0)).state
        }
        let result = AlertEvaluator.evaluate(state: state, snapshot: snapshot(after: 300, last: 182.0, bid: 175.0, tsla: 342.0))
        #expect(Set(result.outcomes.filter(\.didSound).map(\.alertId)) == ["fast", "strike", "average"])

        // An option is still measured on the middle of its bid and ask: its last price can be hours old.
        #expect(result.state.fastMoveWindows[nvda.id]?.samples.last?.price == 182.0)
        #expect(result.state.fastMoveWindows[put.id]?.samples.last?.price == 9.5)
    }

    // MARK: - T21, Finding 3: What `BrokerStateSnapshot` Keeps for a Late Subscriber

    @Test("An order that arrives before the first list of orders is kept")
    func snapshotKeepsOrdersFromBeforeTheFirstList() throws {
        let nvda = try Self.nvda()
        var snapshot = BrokerStateSnapshot()
        snapshot.apply(.orderUpdated(try Order(id: "o1", orderId: 101, contract: nvda, side: .buy, orderType: "LMT", totalQuantity: 10, limitPrice: 180.0)))
        snapshot.apply(.orderUpdated(try Order(id: "o2", orderId: 102, contract: nvda, side: .sell, orderType: "MKT", totalQuantity: 5, filledQuantity: 5, status: .filled)))
        #expect(snapshot.openOrders?.map(\.id) == ["o1"])
        #expect(snapshot.completedOrders?.map(\.id) == ["o2"])
    }

    @Test("A cancelled or rejected order leaves the open orders and stands once among the finished ones, whichever event comes first")
    func snapshotMovesCancelledAndRejectedOrders() throws {
        let nvda = try Self.nvda()
        let working = try (1...3).map {
            try Order(id: "o\($0)", orderId: 100 + $0, contract: nvda, side: .buy, orderType: "LMT", totalQuantity: 10, limitPrice: 180.0, whyHeld: "child")
        }
        var snapshot = BrokerStateSnapshot(openOrders: working, completedOrders: [])
        let cancelledAt = TestClock.canonicalNow
        snapshot.apply(.orderCancelled(accountId: .sample, orderId: "o1", reason: "Cancelled by Trader", timestamp: cancelledAt))
        snapshot.apply(.orderRejected(accountId: .sample, orderId: "o2", code: 201, reason: "Margin exceeded"))
        #expect(snapshot.openOrders?.map(\.id) == ["o3"])

        let cancelled = try #require(snapshot.completedOrders?.first { $0.id == "o1" })
        #expect(cancelled.outcome == .cancelled)
        #expect(cancelled.order.status == .cancelled)
        #expect(cancelled.order.whyHeld == nil)
        #expect(cancelled.order.limitPrice == 180.0)
        #expect(cancelled.completedAt == cancelledAt)
        #expect(cancelled.statusText == "Cancelled by Trader")

        let rejected = try #require(snapshot.completedOrders?.first { $0.id == "o2" })
        #expect(rejected.outcome == .rejected)
        #expect(rejected.order.status == .inactive)
        #expect(rejected.order.rejectReason == "Margin exceeded")
        #expect(rejected.statusText == "Margin exceeded")

        // The simulated broker sends the finished order and then the cancellation: still one entry.
        let finished = try Order(id: "o3", orderId: 103, contract: nvda, side: .buy, orderType: "LMT", totalQuantity: 10, limitPrice: 180.0, status: .cancelled)
        snapshot.apply(.orderUpdated(finished))
        snapshot.apply(.orderCancelled(accountId: .sample, orderId: "o3", reason: "Cancelled by Trader", timestamp: cancelledAt))
        #expect(snapshot.openOrders?.isEmpty == true)
        #expect(snapshot.completedOrders?.map(\.id).sorted() == ["o1", "o2", "o3"])
        #expect(snapshot.completedOrders?.first { $0.id == "o3" }?.completedAt == cancelledAt)

        // An order nobody has heard of invents nothing.
        snapshot.apply(.orderCancelled(accountId: .sample, orderId: "o9", reason: "Cancelled by Trader", timestamp: cancelledAt))
        #expect(snapshot.completedOrders?.count == 3)
    }

    @Test("The time of a filled order is the time of its last fill")
    func snapshotTakesTheTimeOfTheLastFill() throws {
        let nvda = try Self.nvda()
        let now = TestClock.canonicalNow
        func fill(_ id: String, orderId: Int, clientId: Int = 0, after seconds: Double) throws -> OrderExecution {
            try OrderExecution(
                execId: id, orderId: orderId, clientId: clientId, contract: nvda, side: .sell, quantity: 5, price: 184.35, venue: "NASDAQ",
                timestamp: now.addingTimeInterval(seconds)
            )
        }
        var snapshot = BrokerStateSnapshot(openOrders: [], completedOrders: [])
        snapshot.apply(.orderUpdated(try Order(id: "o1", orderId: 101, contract: nvda, side: .sell, orderType: "MKT", totalQuantity: 10, filledQuantity: 10, status: .filled)))
        #expect(snapshot.completedOrders?.first?.completedAt == nil)
        snapshot.apply(.executionRecorded(try fill("e1", orderId: 101, after: 0)))
        #expect(snapshot.completedOrders?.first?.completedAt == now)
        snapshot.apply(.executionRecorded(try fill("e2", orderId: 101, after: 3)))
        #expect(snapshot.completedOrders?.first?.completedAt == now.addingTimeInterval(3))

        // Another program's order with the same number is another order, and order number 0 is nobody's.
        snapshot.apply(.executionRecorded(try fill("e3", orderId: 101, clientId: 7, after: 60)))
        #expect(snapshot.completedOrders?.first?.completedAt == now.addingTimeInterval(3))

        // A cancelled order with a part filled keeps the time of its cancellation.
        let cancelled = try Order(id: "o2", orderId: 102, contract: nvda, side: .sell, orderType: "LMT", totalQuantity: 10, filledQuantity: 5, limitPrice: 185.0, status: .cancelled)
        snapshot.apply(.orderUpdated(cancelled))
        snapshot.apply(.executionRecorded(try fill("e4", orderId: 102, after: 5)))
        #expect(snapshot.completedOrders?.first { $0.id == "o2" }?.completedAt == nil)
    }

    @Test("New greeks reach the position a late subscriber gets")
    func snapshotTakesGreeksIntoThePosition() throws {
        let nvda = try Self.nvda()
        let put = try Contract.option(underlying: "TSLA", expiry: "20261218", strike: 340.0, right: .put)
        var snapshot = BrokerStateSnapshot(positions: [
            try Position(id: "NVDA", contract: nvda, quantity: 600, averagePrice: 176.20, marketPrice: 184.35),
            try Position(id: "TSLA-P340", contract: put, quantity: -2, averagePrice: 9.80, marketPrice: 8.95, dayPnL: -20.0, unrealizedPnL: 170.0)
        ])
        let greeks = OptionGreeks(impliedVolatility: 0.50, delta: -0.42, optionPrice: 9.40, underlyingPrice: 344.00)
        snapshot.apply(.optionGreeksUpdated(contract: put, greeks: greeks))
        let position = try #require(snapshot.positions?.last)
        #expect(position.greeks == greeks)
        // The mark and the P&L made from it change together, with IB's own event.
        #expect(position.marketPrice == 8.95)
        #expect(position.unrealizedPnL == 170.0)
        #expect(snapshot.positions?.first?.greeks == nil)
    }

    @Test("A second reader of one stream takes over, and the first one ends instead of waiting for ever", .timeLimit(.minutes(1)))
    func secondReaderOfOneStreamReleasesTheFirst() async throws {
        let hub = BrokerEventHub()
        let (id, stream) = hub.subscribeTracked()
        let firstEnded = Mutex(false)
        // Unstructured on purpose: a reader that is never resumed must fail this test, not hang it.
        let first = Task {
            for await event in stream where event == .dataBudgetUpdated(BrokerDataBudget()) { break }
            firstEnded.withLock { $0 = true }
        }
        func waits(until condition: () -> Bool) async throws -> Bool {
            for _ in 0..<400 {
                if condition() { return true }
                try await Task.sleep(for: .milliseconds(5))
            }
            return condition()
        }
        #expect(try await waits { hub.deliveredEventCount(for: id) == 1 && hub.pendingEventCount(for: id) == 0 })
        try await Task.sleep(for: .milliseconds(20))
        let second = Task {
            for await _ in stream {}
        }
        #expect(try await waits { firstEnded.withLock { $0 } })
        hub.finishAll()
        first.cancel()
        second.cancel()
    }

    // MARK: - T21, Finding 4: Contract Hours and IB's Past Schedule

    /// Dec 22 with regular hours of its own, Dec 23 as the last listed day, whose `liquidHours` repeat the whole span.
    private static func contractHours() throws -> SessionSchedule {
        SessionSchedule.usEquities.applying(parsedHours: try HoursParser.parse(
            tradingHours: "20261221:2100-20261222:2000;20261222:2100-20261223:2000",
            liquidHours: "20261222:0930-20261222:1600;20261222:2100-20261223:2000",
            timeZoneId: "US/Eastern"
        ))
    }

    @Test("A day the contract lists as open is no holiday, also when the past schedule does not name it or calls it one")
    func openContractDayIsNoHoliday() throws {
        let dec22 = Self.date(12, 22)
        let dec23 = Self.date(12, 23)
        let merged = try Self.contractHours().applyingHistoricalSchedule(days: [], coveredRange: dec22...dec23, holidays: [dec23: "Day of Mourning"])
        for day in [dec22, dec23] {
            #expect(merged.isTradingDay(day))
            #expect(merged.holidayName(on: day) == nil)
            #expect(merged.regularCloseMinute(on: day) == 960)
        }
        // A weekday that neither knows is a holiday, with the name that was given.
        let mourning = SessionSchedule.usEquities.applyingHistoricalSchedule(days: [], coveredRange: dec22...dec23, holidays: [dec23: "Day of Mourning"])
        #expect(!mourning.isTradingDay(dec23))
        #expect(mourning.holidayName(on: dec23) == "Day of Mourning")
        #expect(mourning.holidayName(on: dec22) == "Market Holiday")
    }

    @Test("Where liquidHours repeat the whole day, the regular session comes from IB's schedule; elsewhere the contract's own hours stay")
    func scheduleGivesTheRegularSessionOfAFullDaySpan() throws {
        let dec22 = Self.date(12, 22)
        let dec23 = Self.date(12, 23)
        let base = try Self.contractHours()
        #expect(base.parsedOverrides[dec23]?.liquidHoursIsFullDaySpan == true)
        let merged = base.applyingHistoricalSchedule(
            days: [
                HistoricalDaySchedule(tradeDate: dec22, regularOpenMinute: 570, regularCloseMinute: 780),
                HistoricalDaySchedule(tradeDate: dec23, regularOpenMinute: 570, regularCloseMinute: 780)
            ],
            coveredRange: dec22...dec23
        )
        #expect(merged.regularCloseMinute(on: dec23) == 780)
        #expect(merged.isHalfDay(dec23))
        #expect(merged.parsedOverrides[dec23]?.liquidHoursIsFullDaySpan == false)
        // The hours of trading were right in the contract: they stay, with the 9:00 PM start.
        #expect(merged.parsedOverrides[dec23]?.tradingIntervals == base.parsedOverrides[dec23]?.tradingIntervals)
        #expect(merged.session(at: dec22.easternDate(hour: 20, minute: 30)) == .early)
        #expect(merged.session(at: dec23.easternDate(hour: 13, minute: 30)) == .after)

        #expect(merged.regularCloseMinute(on: dec22) == 960)
        #expect(!merged.isHalfDay(dec22))
    }

    @Test("A past day that began at 9:00 PM had an Early session before it, one that began at 4:00 AM had none")
    func pastDayTellsWhetherItHadAnEarlySession() throws {
        let dec3 = Self.date(12, 3)
        let dec4 = Self.date(12, 4)
        let dec7 = Self.date(12, 7)
        let dec8 = Self.date(12, 8)
        func day(_ date: TradeDate, from start: EasternWallTime) throws -> HistoricalDaySchedule {
            HistoricalDaySchedule(
                tradeDate: date,
                tradingIntervals: [try HoursInterval(start: start, end: EasternWallTime(calendarDate: date, minuteOfDay: 1_200))]
            )
        }
        let before = try day(dec4, from: EasternWallTime(calendarDate: dec4, minuteOfDay: 240))
        let after = try day(dec8, from: EasternWallTime(calendarDate: dec7, minuteOfDay: 1_260))
        let whole = try day(dec8, from: EasternWallTime(calendarDate: dec7, minuteOfDay: 1_200))
        #expect(!before.hasEarlyPauseGap && !before.includesEarlyInTradingHours)
        #expect(after.hasEarlyPauseGap && !after.includesEarlyInTradingHours)
        #expect(!whole.hasEarlyPauseGap && whole.includesEarlyInTradingHours)

        let schedule = SessionSchedule.usEquities.applyingHistoricalSchedule(days: [before, after], coveredRange: dec4...dec8)
        #expect(schedule.session(at: dec3.easternDate(hour: 20, minute: 30)) == .closed)
        #expect(schedule.session(at: dec7.easternDate(hour: 20, minute: 30)) == .early)
    }

    @Test("The day before a holiday that the contract gives whole hours is no half day")
    func contractHoursDecideTheHalfDay() throws {
        let dec24 = Self.date(12, 24)
        let whole = SessionSchedule(customHalfDays: [dec24]).applying(parsedHours: try HoursParser.parse(
            tradingHours: "20261223:2100-20261224:2000",
            liquidHours: "20261224:0930-20261224:1600",
            timeZoneId: "US/Eastern"
        ))
        #expect(whole.regularCloseMinute(on: dec24) == 960)
        #expect(!whole.isHalfDay(dec24))
        #expect(SessionSchedule.usEquities.isHalfDay(dec24))
    }

    // MARK: - T21, Finding 5: Raw Values Beside Ready-Made Texts

    @Test("The end of a session, the ticks of the coverage bar and the figures of the account carry the value behind their text")
    func readyMadeTextsCarryTheirRawValues() throws {
        let saturday = SessionSchedule.usEquities.sessionInfo(at: Self.date(12, 5).easternDate(hour: 14, minute: 0))
        #expect(saturday.closesAtLabel == "Sun 6:00 PM")
        #expect(saturday.closesAt == EasternWallTime(calendarDate: Self.date(12, 6), minuteOfDay: 1_080))
        let midday = SessionSchedule.usEquities.sessionInfo(at: TestClock.canonicalNow)
        #expect(midday.closesAt == EasternWallTime(calendarDate: Self.date(12, 4), minuteOfDay: 960))
        let restored = try JSONDecoder().decode(SessionInfo.self, from: JSONEncoder().encode(saturday))
        #expect(restored == saturday)

        let bar = SessionSchedule.usEquities.coverage(for: .extended, tradeDate: Self.date(12, 4), now: TestClock.canonicalNow)
        #expect(bar.ticks.map(\.minuteOfDay) == [1_200, 1_260, 240, 570, 960, 1_200])
        #expect(bar.ticks.map(\.label) == ["8 PM", "9 PM", "4 AM", "9:30", "4 PM", "8 PM"])

        let figures = try Self.account()
        let live = AccountProjection.project(snapshot: figures)
        let raw = Dictionary(uniqueKeysWithValues: live.allFigures.map { ($0.id, $0.rawValue) })
        #expect(raw[.netLiquidation] == 248_840.30)
        #expect(raw[.dayPnL] == 5_640.20)
        #expect(raw[.cash] == -237_295.70)
        #expect(raw[.leverage] == 1.97)
        #expect(raw[.dayTradesLeft] == 3)
        #expect(raw[.lookAhead] == .some(nil))
        for entry in live.allFigures {
            #expect((entry.rawValue == nil) == (entry.formattedValue == KeelFormat.emDash), "\(entry.id)")
        }

        // On a past day only the figures that Keel can compute for it are shown; the others are a dash and have no value.
        let replay = AccountProjection.project(snapshot: figures, replayDayLabel: "Thu, Dec 3")
        #expect(replay.allFigures.first { $0.id == .stockValue }?.rawValue == 487_926.20)
        #expect(replay.allFigures.first { $0.id == .cash }?.rawValue == nil)
        for entry in replay.allFigures {
            #expect((entry.rawValue == nil) == (entry.formattedValue == KeelFormat.emDash), "\(entry.id)")
        }
    }
}
