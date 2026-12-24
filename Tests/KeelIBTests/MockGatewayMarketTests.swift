import Foundation
import Testing
import KeelDomain
import KeelIB
@testable import KeelMock
import KeelWire

/// Contracts, quotes, depth, trades, history, options, scanners and news, each through the client's real codec.
@Suite("T12: the market of the mock gateway over the wire", .timeLimit(.minutes(1)))
struct MockGatewayMarketTests {
    static let apple = IBWireContract(conId: 265_598, symbol: "AAPL")
    static let spy = IBWireContract(conId: 756_733, symbol: "SPY")
    static let spx = IBWireContract(symbol: "SPX", secType: "IND", exchange: "CBOE")

    static func option(_ symbol: String, _ expiry: String, _ strike: Double, _ right: String) -> IBWireContract {
        IBWireContract(symbol: symbol, secType: "OPT", lastTradeDateOrContractMonth: expiry, strike: strike, right: right, multiplier: 100)
    }

    static func at(_ venue: String, _ contract: IBWireContract = apple) -> IBWireContract {
        var contract = contract
        contract.exchange = venue
        return contract
    }

    private func connected(
        _ scenario: WireScenario = WireScenarioBuilder.paperDay(), limits: MockGateway.Limits = .none
    ) async throws -> MockGatewayRig {
        let rig = await MockGatewayRig(scenario, limits: limits)
        try await rig.client.connect()
        _ = try await rig.heard()
        return rig
    }

    // MARK: - Hours

    /// The strings a real Gateway sent on Dec 22 2026 at 2:20 AM New York time.
    @Test("The recorded hours, to the letter")
    func recordedHours() async throws {
        let rig = try await connected(WireScenarioBuilder.recordedNight())
        func hours(_ contract: IBWireContract) async throws -> IBWireContractDetails {
            try #require(try await rig.client.fetchContractDetails(contract).first?.contractDetails)
        }
        let stock = try await hours(Self.apple)
        #expect(stock.timeZoneId == "US/Eastern")
        #expect(stock.tradingHours == "20261221:2100-20261222:2000;20261222:2100-20261223:2000;20261223:2100-20261224:1700;"
            + "20261225:CLOSED;20261226:CLOSED;20261227:2100-20261228:2000")
        #expect(stock.liquidHours == "20261222:0930-20261222:1600;20261223:0930-20261223:1600;20261224:0930-20261224:1300;"
            + "20261225:CLOSED;20261226:CLOSED;20261227:2100-20261228:2000")

        for venue in ["EARLY", "OVERNIGHT"] {
            let early = try #require(try await rig.client.fetchContractDetails(Self.at(venue)).first)
            #expect(early.contract.conId == 265_598)
            #expect(early.contractDetails.tradingHours == "20261221:2000-20261221:2100;20261222:2000-20261222:2100;"
                + "20261223:2000-20261223:2100;20261225:CLOSED;20261226:CLOSED;20261225:2000-20261227:2100")
        }

        let index = try await hours(Self.spx)
        #expect(index.timeZoneId == "US/Central")
        #expect(index.tradingHours == "20261222:0830-20261222:1500;20261223:0830-20261223:1500;20261224:0830-20261224:1200")

        let long = "20261222:0730-20261222:0925;20261222:0930-20261222:1615;20261223:0730-20261223:0925;20261223:0930-20261223:1615;"
            + "20261224:0730-20261224:0925;20261224:0930-20261224:1315"
        let appleOption = try await hours(Self.option("AAPL", "20270115", 220, "C"))
        #expect(appleOption.tradingHours == long)
        #expect(appleOption.liquidHours == "20261222:0930-20261222:1600;20261223:0930-20261223:1600;20261224:0930-20261224:1300")
        let fundOption = try await hours(Self.option("SPY", "20270115", 610, "C"))
        #expect(fundOption.tradingHours == long)
        #expect(fundOption.liquidHours == "20261222:0930-20261222:1615;20261223:0930-20261223:1615;20261224:0930-20261224:1300")
        let shortOption = try await hours(Self.option("KO", "20270115", 70, "C"))
        #expect(shortOption.tradingHours == "20261222:0930-20261222:1600;20261223:0930-20261223:1600;20261224:0930-20261224:1300")
        #expect(shortOption.liquidHours == shortOption.tradingHours)
        await rig.end()
    }

    /// Two calendars written apart from each other: a day that one of them gets wrong shows here.
    @Test("The mock and the domain know the same trading days")
    func calendars() {
        let mock = WireCalendar.usEquities(longDaysFrom: TradeDate(year: 2026, month: 12, day: 7))
        var day = TradeDate(year: 2022, month: 1, day: 1)
        while day.year < 2029 {
            #expect(mock.isTradingDay(day) == SessionSchedule.usEquities.isTradingDay(day), "\(day.yyyymmdd)")
            day = day.addingCalendarDays(1)
        }
    }

    @Test("Past sessions: the long day begins on Dec 7, a holiday has no row, options are refused")
    func pastSessions() async throws {
        let rig = try await connected(WireScenarioBuilder.recordedNight())
        let whole = try await rig.client.fetchHistoricalSchedule(contract: Self.apple, duration: "35 D", useRTH: false)
        func row(_ date: String) -> [String] {
            whole.sessions.filter { $0.refDate == date }.flatMap { [$0.startDateTime, $0.endDateTime] }
        }
        #expect(whole.timeZone == "US/Eastern")
        #expect(whole.sessions.count == 35)
        #expect(row("20261204") == ["20261204-04:00:00", "20261204-20:00:00"])
        #expect(row("20261207") == ["20261206-21:00:00", "20261207-20:00:00"])
        #expect(row("20261127") == ["20261127-04:00:00", "20261127-17:00:00"])
        #expect(row("20261126") == [])
        #expect(row("20261222") == ["20261221-21:00:00", "20261222-20:00:00"])

        let regular = try await rig.client.fetchHistoricalSchedule(contract: Self.apple, duration: "35 D", useRTH: true)
        #expect(regular.sessions.first { $0.refDate == "20261127" }?.endDateTime == "20261127-13:00:00")
        #expect(regular.sessions.last?.startDateTime == "20261221-09:30:00")

        let error = await #expect(throws: IBClientError.self) {
            try await rig.client.fetchHistoricalSchedule(contract: Self.option("AAPL", "20270115", 220, "C"))
        }
        guard case .classifiedGatewayError(let refusal)? = error else { return }
        #expect(refusal.code == 162)
        #expect(refusal.message.contains("No data of type EODChart"))
        await rig.end()
    }

    /// The last listed day repeats the whole trading span; the client has to ask for the sessions to find the regular ones.
    @Test("The client builds a contract's schedule from these answers")
    func clientSchedule() async throws {
        let rig = try await connected(WireScenarioBuilder.recordedNight())
        let details = try #require(try await rig.client.fetchContractDetails(Self.apple).first?.contractDetails)
        let contract = try Contract.stock("AAPL")
        let (schedule, hasAsked) = await rig.client.resolveContractSchedule(for: contract, details: details, wireContract: Self.apple)
        #expect(hasAsked)
        #expect(await rig.gateway.requests(named: "HistoricalDataRequest").first?.text("whatToShow") == "SCHEDULE")
        let halfDay = TradeDate(year: 2026, month: 12, day: 24)
        #expect(schedule.regularCloseMinute(on: halfDay) == 780 && schedule.isHalfDay(halfDay))
        #expect(!schedule.isTradingDay(TradeDate(year: 2026, month: 12, day: 25)))
        let lastListed = TradeDate(year: 2026, month: 12, day: 28)
        #expect(schedule.regularOpenMinute(on: lastListed) == 570 && schedule.regularCloseMinute(on: lastListed) == 960)
        await rig.end()
    }

    // MARK: - Quotes

    @Test("A live quote with everything a client can ask for, then a trade, a new quote and a halt")
    func quotes() async throws {
        let rig = try await connected()
        let target = IBSubscriptionTarget(wireContract: Self.apple, contractId: "stock:AAPL")
        let asked = "100,101,105,106,165,221,225,232,233,236,293,294,295,318,375,411,456,595"
        let first = try await rig.heard { try await rig.client.subscribeMarketData(target: target, genericTickList: asked) }
        let reqId = try #require(first.lazy.compactMap { if case .marketDataType(let type) = $0 { type.reqId } else { nil } }.first)

        func prices(_ events: [IBEvent]) -> [Int32: Double] {
            events.reduce(into: [:]) { if case .tickPrice(let tick) = $1 { $0[tick.tickType] = tick.rawPrice } }
        }
        func sizes(_ events: [IBEvent]) -> [Int32: Decimal] {
            events.reduce(into: [:]) { if case .tickSize(let tick) = $1 { $0[tick.tickType] = tick.size } }
        }
        func texts(_ events: [IBEvent]) -> [Int32: String] {
            events.reduce(into: [:]) { if case .tickString(let tick) = $1 { $0[tick.tickType] = tick.value } }
        }
        func numbers(_ events: [IBEvent]) -> [Int32: Double] {
            events.reduce(into: [:]) { if case .tickGeneric(let tick) = $1 { $0[tick.tickType] = tick.value } }
        }
        #expect(first.contains { if case .tickReqParams(let ticks) = $0 { ticks.minTick == Decimal(string: "0.01") } else { false } })
        #expect(prices(first)[1] == 221.25 && prices(first)[2] == 221.27 && prices(first)[4] == 221.26 && prices(first)[37] == 221.26)
        #expect(prices(first)[9] == 226.10)
        #expect(sizes(first)[21] == 54_200_000)
        #expect(sizes(first)[89] == 112_700_000)
        #expect(texts(first)[84] == "NASDAQ" && texts(first)[59] == "1.04,1.06,20270208,0.26")
        #expect(texts(first)[45] == "1796410320")
        #expect(numbers(first)[24] == 0.27 && numbers(first)[46] == 3.0 && numbers(first)[49] == 0)
        let low = try #require(prices(first)[19]), high = try #require(prices(first)[20])
        #expect(low < 221.26 && high > 221.26)

        let snapshot = try #require(await rig.client.quoteSnapshot(for: target))
        #expect(snapshot.last == 221.26 && snapshot.bid == 221.25 && snapshot.ask == 221.27 && snapshot.close == 226.10)

        // A trade: price, size, exchange, time, the day's volume, and the text of the trades in one tick.
        rig.clock.advance(seconds: 7)
        let volume = try #require(sizes(first)[8])
        let traded = try await rig.heard { await rig.gateway.trade("AAPL", price: 221.27, size: 250, venue: "ARCA") }
        #expect(prices(traded)[4] == 221.27 && sizes(traded)[5] == 250 && sizes(traded)[8] == volume + 250)
        #expect(texts(traded)[84] == "ARCA" && texts(traded)[45] == "1796410327")
        #expect(texts(traded)[48]?.hasPrefix("221.27;250.0000000000000000;1796410327000;") == true)
        #expect(prices(traded)[1] == nil, "The quote did not move.")

        // One far from the quote takes the quote with it.
        let jumped = try await rig.heard { await rig.gateway.trade("AAPL", price: 222.40) }
        #expect(prices(jumped)[1] == 222.39 && prices(jumped)[2] == 222.41 && prices(jumped)[4] == 222.40)

        // No bid: price -1 and size 0.
        let empty = try await rig.heard { await rig.gateway.quote("AAPL", bid: nil, ask: 222.45, askSize: 900, askVenue: "BATS") }
        #expect(prices(empty)[1] == -1 && prices(empty)[2] == 222.45 && sizes(empty)[3] == 900 && texts(empty)[33] == "BATS")
        #expect(empty.contains { if case .tickPrice(let tick) = $0 { tick.tickType == 1 && tick.isNoQuote && tick.size == 0 } else { false } })
        #expect(await rig.client.quoteSnapshot(for: target)?.bid == nil)

        let halted = try await rig.heard { await rig.gateway.halt("AAPL") }
        #expect(numbers(halted) == [49: 1])

        // Cancelled, the line is silent.
        let after = try await rig.heard {
            try await rig.client.unsubscribeMarketData(target: target)
            await rig.gateway.waitForRequest("CancelMarketData")
            await rig.gateway.trade("AAPL", price: 223)
        }
        #expect(prices(after).isEmpty)
        #expect(await rig.gateway.requests(named: "CancelMarketData").first?.integer("reqId") == Int(reqId))
        await rig.end()
    }

    @Test("Quotes that are refused: generic ticks 321, no subscription 354, only delayed 10168, another login 10197")
    func refusedQuotes() async throws {
        let rig = try await connected()
        await rig.gateway.setAccess("KO", .none)
        await rig.gateway.setAccess("TLT", .delayed)
        let heard = try await rig.heard {
            try await rig.client.send(.reqMktData(IBMarketDataRequest(reqId: 1, contract: Self.apple, genericTickList: "233,576")))
            try await rig.client.send(.reqMktData(IBMarketDataRequest(reqId: 2, contract: IBWireContract(symbol: "KO"))))
            try await rig.client.send(.reqMktData(IBMarketDataRequest(reqId: 3, contract: IBWireContract(symbol: "TLT"))))
            try await rig.client.send(.reqMktData(IBMarketDataRequest(reqId: 4, contract: IBWireContract(symbol: "NOSUCH"))))
        }
        #expect(heard.errors.map { [$0.id, $0.errorCode] } == [[1, 321], [2, 354], [3, 10_168], [4, 200]])
        #expect(heard.errors[2].errorMsg == "Requested market data is not subscribed. Delayed market data is not enabled.")
        #expect(!heard.contains { if case .tickPrice = $0 { true } else { false } })

        let target = IBSubscriptionTarget(wireContract: Self.apple, contractId: "stock:AAPL")
        _ = try await rig.heard { try await rig.client.subscribeMarketData(target: target) }
        let taken = try await rig.heard {
            await rig.gateway.compete(true)
            await rig.gateway.trade("AAPL", price: 230)
        }
        #expect(taken.errors.map(\.errorCode) == [10_197])
        #expect(await rig.client.quoteSnapshot(for: target)?.last == 221.26)
        _ = try await rig.heard { await rig.gateway.compete(false) }
        #expect(await rig.client.quoteSnapshot(for: target)?.last == 230)
        await rig.end()
    }

    /// Exactly the ticks a real Gateway sent at night for an index without a subscription.
    @Test("An index at night: 10168, and after asking for delayed data the seven recorded ticks")
    func indexQuotes() async throws {
        let rig = try await connected(WireScenarioBuilder.recordedNight())
        let target = IBSubscriptionTarget(wireContract: Self.spx, contractId: "index:SPX")
        let refused = try await rig.heard { try await rig.client.send(.reqMktData(IBMarketDataRequest(reqId: 1, contract: Self.spx))) }
        #expect(refused.errors.map(\.errorCode) == [10_168])

        let heard = try await rig.heard {
            try await rig.client.setMarketDataType(.delayed)
            try await rig.client.subscribeMarketData(target: target)
        }
        #expect(heard.errors.map(\.errorCode) == [10_167])
        let ticks = heard.compactMap { event -> Int32? in
            switch event {
            case .tickPrice(let tick): tick.tickType
            case .tickSize(let tick): tick.tickType
            case .tickString(let tick): tick.tickType
            case .tickGeneric(let tick): tick.tickType
            default: nil
            }
        }
        #expect(ticks.sorted() == [66, 67, 68, 75, 76, 88, 90])
        #expect(heard.contains { if case .marketDataType(let type) = $0 { type.kind == .delayed } else { false } })
        #expect(await rig.client.quoteSnapshot(for: target)?.last == 6_151.40)
        await rig.end()
    }

    @Test("EARLY outside its hour has a last price and no quote")
    func quietEarlyQuote() async throws {
        let rig = try await connected(WireScenarioBuilder.recordedNight())
        let heard = try await rig.heard { try await rig.client.send(.reqMktData(IBMarketDataRequest(reqId: 1, contract: Self.at("EARLY")))) }
        let prices = heard.compactMap { event -> (Int32, Double?, Decimal?)? in
            if case .tickPrice(let tick) = event { (tick.tickType, tick.rawPrice, tick.size) } else { nil }
        }
        #expect(prices.map(\.0) == [1, 2, 4])
        #expect(prices.map(\.1) == [-1, -1, 221.26])
        #expect(prices.prefix(2).allSatisfy { $0.2 == 0 })
        await rig.end()
    }

    // MARK: - Depth and trades

    @Test("Depth: the note about exchanges, rows with their exchange, then only what changed")
    func depth() async throws {
        let rig = try await connected(WireScenarioBuilder.recordedNight())
        let target = IBSubscriptionTarget(wireContract: Self.spy, contractId: "stock:SPY")
        var bids: [IBMarketDepthRow] = []
        var asks: [IBMarketDepthRow] = []
        func apply(_ events: [IBEvent]) {
            for case .marketDepth(let event) in events {
                let place = Int(event.row.position)
                func change(_ rows: inout [IBMarketDepthRow]) {
                    switch event.row.operationKind {
                    case .insert: rows.insert(event.row, at: place)
                    case .update: rows[place] = event.row
                    case .delete: rows.remove(at: place)
                    case nil: Issue.record("Operation \(event.row.operation)")
                    }
                }
                if event.row.sideKind == .bid { change(&bids) } else { change(&asks) }
            }
        }
        let first = try await rig.heard { try await rig.client.subscribeMarketDepth(target: target, numRows: 5) }
        #expect(first.errors.map(\.errorCode) == [2_152])
        #expect(await rig.client.depthUnsubscribedExchanges(for: target) == ["NYSE", "ARCA", "NASDAQ"])
        apply(first)
        #expect(bids.count == 5 && asks.count == 5)
        #expect(bids.map(\.price) == [613.29, 613.28, 613.27, 613.26, 613.25])
        #expect(asks.first?.price == 613.31)
        #expect((bids + asks).allSatisfy { $0.isSmartDepth == true && !["NYSE", "ARCA", "NASDAQ", "", nil].contains($0.marketMaker) })

        let second = try await rig.heard {
            await rig.gateway.setBook(
                "SPY", bids: [.init(613.30, 500, "IEX"), .init(613.28, 200, "BATS")], asks: [.init(613.31, 700, "IEX")]
            )
        }
        apply(second)
        #expect(bids.map(\.price) == [613.30, 613.28] && bids.map(\.size) == [500, 200] && bids.map(\.marketMaker) == ["IEX", "BATS"])
        #expect(asks.map(\.size) == [700])

        let third = try await rig.heard {
            await rig.gateway.setBook(
                "SPY", bids: [.init(613.30, 400, "IEX"), .init(613.28, 200, "BATS")], asks: [.init(613.31, 700, "IEX")]
            )
        }
        #expect(third.count == 1, "Only the changed row is sent.")
        await rig.end()
    }

    /// The measured pause: a cancel before the first row is not heard, and the place of the line stays taken.
    @Test("A depth line cancelled before its first row goes on")
    func earlyDepthCancel() async throws {
        var limits = MockGateway.Limits.none
        limits.depthLines = 1
        let rig = await MockGatewayRig(timing: .recorded, limits: limits)
        try await rig.client.connect()
        // What the Gateway says by itself after a connect belongs before the question.
        _ = try await rig.heard()
        let request = IBMarketDepthRequest(reqId: 7, contract: Self.spy, numRows: 1)
        let quick = try await rig.heard {
            try await rig.client.send(.reqMktDepth(request))
            try await rig.client.send(.cancelMktDepth(IBCancelMarketDepthRequest(reqId: 7)))
            try await rig.client.send(.reqMktDepth(IBMarketDepthRequest(reqId: 8, contract: Self.spy, numRows: 1)))
        }
        #expect(quick.errors.map { [$0.id, $0.errorCode] } == [[8, 309]])
        let start = await rig.log.count
        rig.clock.advance(seconds: 6)
        _ = try await rig.log.first(from: start) { if case .wireEvent(.marketDepth(let row)) = $0 { row.reqId == 7 } else { false } }
        await rig.end()
    }

    @Test("Trade by trade: all trades, only the ones that count, quotes, middles, five seconds")
    func tape() async throws {
        let rig = try await connected()
        let start = try await rig.heard {
            for (index, kind) in ["AllLast", "Last", "BidAsk", "MidPoint"].enumerated() {
                try await rig.client.send(.reqTickByTickData(IBTickByTickRequest(reqId: Int32(index), contract: Self.apple, tickType: kind)))
            }
            try await rig.client.send(.reqRealTimeBars(IBRealTimeBarsRequest(reqId: 9, contract: Self.apple)))
            try await rig.client.send(.reqTickByTickData(IBTickByTickRequest(reqId: 10, contract: Self.spx)))
        }
        #expect(start.errors.map { [$0.id, $0.errorCode] } == [[10, 10_189]])

        let heard = try await rig.heard {
            await rig.gateway.trade("AAPL", price: 221.25, size: 40, venue: "FINRA", conditions: " I")
            await rig.gateway.trade("AAPL", price: 221.27, size: 300, venue: "ARCA")
            await rig.gateway.quote("AAPL", bid: 221.26, ask: 221.30, bidSize: 100, askSize: 200)
        }
        var trades: [Int32: [IBHistoricalTickLast]] = [:]
        for case .tickByTick(let event) in heard {
            switch event.payload {
            case .trade(let kind, let tick):
                #expect(kind == (event.reqId == 0 ? 2 : 1))
                trades[event.reqId, default: []].append(tick)
            case .bidAsk(let tick):
                #expect(event.reqId == 2 && tick.priceBid == 221.26 && tick.priceAsk == 221.30 && tick.sizeAsk == 200)
            case .midPoint(let tick):
                #expect(event.reqId == 3 && tick.price == 221.28)
            }
        }
        #expect(trades[0]?.map(\.price) == [221.25, 221.27] && trades[0]?.map(\.size) == [40, 300])
        #expect(trades[0]?.map(\.exchange) == ["FINRA", "ARCA"] && trades[0]?.first?.specialConditions == " I")
        #expect(trades[1]?.map(\.price) == [221.27], "Odd lots do not count for Last.")
        #expect(heard.count { if case .tickByTick = $0 { true } else { false } } == 5)

        rig.clock.advance(seconds: 5)
        let bars = try await rig.heard { await rig.gateway.endFiveSeconds() }
        guard case .realTimeBar(let bar)? = bars.first else {
            Issue.record("No five-second bar")
            return
        }
        #expect(bar.reqId == 9 && bar.time == 1_796_410_320 && bar.count == 2 && bar.volume == 340)
        #expect(bar.open == 221.25 && bar.high == 221.27 && bar.close == 221.27)
        await rig.end()
    }

    // MARK: - Bars

    private func bars(
        _ rig: MockGatewayRig, _ size: String, _ duration: String, of contract: IBWireContract = apple, regular: Bool = false,
        show: String = "TRADES", end: String = "", format: Int32 = 1
    ) async throws -> (bars: [IBHistoricalDataBar], errors: [Int32]) {
        let heard = try await rig.heard {
            try await rig.client.send(.reqHistoricalData(IBHistoricalDataRequest(
                reqId: 50, contract: contract, endDateTime: end, barSizeSetting: size, duration: duration, useRTH: regular,
                whatToShow: show, formatDate: format
            )))
        }
        let found = heard.compactMap { event -> [IBHistoricalDataBar]? in
            if case .historicalData(let data) = event { data.bars } else { nil }
        }
        let hasEnd = heard.contains { if case .historicalDataEnd = $0 { true } else { false } }
        #expect(hasEnd == !found.isEmpty)
        return (found.first ?? [], heard.errors.map(\.errorCode))
    }

    @Test("Bars in the recorded forms: the hour before 9 PM only from EARLY, times with a zone, days without")
    func barForms() async throws {
        let rig = try await connected(WireScenarioBuilder.recordedNight())
        let night = try await bars(rig, "5 mins", "1 D").bars
        #expect(night.first?.date == "20261221 21:00:00 US/Eastern")
        #expect(night.count == 64)
        #expect(night.last?.close == 221.26)
        let early = try await bars(rig, "5 mins", "1 D", of: Self.at("EARLY")).bars
        #expect(early.count == 12)
        #expect(early.first?.date == "20261221 20:00:00 US/Eastern" && early.last?.date == "20261221 20:55:00 US/Eastern")
        #expect(try await bars(rig, "5 mins", "1 D", format: 2).bars.first?.date == "1797904800")

        let days = try await bars(rig, "1 day", "2 M", regular: true).bars
        #expect(days.last?.date == "20261221", "The regular session of Dec 22 has not begun.")
        #expect(!days.contains { $0.date == "20261126" })
        #expect(days.contains { $0.date == "20261216" })

        let option = Self.option("AAPL", "20270115", 220, "C")
        let half = try await bars(rig, "5 mins", "1 D", of: option).bars
        #expect(half.first?.date == "20261221 07:30:00 US/Eastern" && half.last?.date == "20261221 16:10:00 US/Eastern")
        #expect(!half.contains { $0.date == "20261221 09:25:00 US/Eastern" })
        await rig.end()
    }

    /// What a chart relies on: the same past in every size.
    @Test("Bars of all sizes tell the same story")
    func barConsistency() async throws {
        let rig = try await connected()
        let minutes = try await bars(rig, "1 min", "1 D", regular: true).bars
        let quarters = try await bars(rig, "15 mins", "1 D", regular: true).bars
        let day = try #require(try await bars(rig, "1 day", "1 D", regular: true).bars.last)
        #expect(minutes.count == 262 && quarters.count == 18, "9:30 AM to 1:52 PM")
        #expect(minutes.last?.close == 221.26 && quarters.last?.close == 221.26 && day.close == 221.26)
        for bars in [minutes, quarters] {
            #expect(bars.map(\.high).max() == day.high)
            #expect(bars.map(\.low).min() == day.low)
            #expect(bars.compactMap(\.volume).reduce(0, +) == day.volume)
            #expect(bars.compactMap(\.barCount).reduce(0, +) == day.barCount)
            #expect(bars.first?.open == day.open)
        }
        for bar in minutes { #expect(bar.low <= min(bar.open, bar.close) && bar.high >= max(bar.open, bar.close)) }

        let weeks = try await bars(rig, "1W", "6 M", regular: true).bars
        let days = try await bars(rig, "1 day", "6 M", regular: true).bars
        let months = try await bars(rig, "1M", "1 Y", regular: true).bars
        #expect(days.count == 127)
        #expect(weeks.count == 27)
        #expect(months.count == 13)
        #expect(weeks.map(\.high).max() == days.map(\.high).max())
        #expect(weeks.last?.date == "20261204" && weeks.dropLast().last?.date == "20261127")
        // The close before of the quote is the close of the last bar before today.
        #expect(days.dropLast().last?.close == 226.10)

        // The same question gets the same answer.
        #expect(try await bars(rig, "1 min", "1 D", regular: true).bars == minutes)
        // A request that ends in the past ends there.
        let past = try await bars(rig, "1 min", "1 D", regular: true, end: "20261204-15:00:00").bars
        #expect(past.last?.date == "20261204 09:59:00 US/Eastern")
        #expect(past.first == minutes.first)
        let seconds = try await bars(rig, "5 secs", "600 S").bars
        #expect(seconds.count == 120 && seconds.last?.close == 221.26)
        #expect(seconds.map(\.high).max() == minutes.suffix(10).map(\.high).max())
        #expect(seconds.compactMap(\.volume).reduce(0, +) == minutes.suffix(10).compactMap(\.volume).reduce(0, +))
        await rig.end()
    }

    @Test("Other kinds of bars, and requests that have no answer")
    func otherBars() async throws {
        let rig = try await connected()
        let bids = try await bars(rig, "5 mins", "1 D", show: "BID").bars
        let asks = try await bars(rig, "5 mins", "1 D", show: "ASK").bars
        #expect(bids.count == asks.count && zip(bids, asks).allSatisfy { $0.close < $1.close })
        let fee = try await bars(rig, "1 day", "1 M", show: "FEE_RATE").bars
        #expect(fee.last?.close == 0.0025, "A fraction: 0.25 % a year.")
        #expect(try await bars(rig, "1 day", "1 M", show: "OPTION_IMPLIED_VOLATILITY").bars.last?.close == 0.27)

        #expect(try await bars(rig, "7 mins", "1 D").errors == [321])
        #expect(try await bars(rig, "1 secs", "3600 S").errors == [162])
        #expect(try await bars(rig, "5 mins", "1 X").errors == [321])
        #expect(try await bars(rig, "5 mins", "1 D", of: IBWireContract(symbol: "NOSUCH")).errors == [200])
        #expect(try await bars(rig, "1 day", "1 M", of: Self.option("AAPL", "20270115", 220, "C")).errors == [162])
        // A time without a zone is answered, with a warning.
        let warned = try await bars(rig, "1 day", "5 D", end: "20261203 16:00:00")
        #expect(warned.errors == [2_174])
        #expect(warned.bars.last?.date == "20261203")
        await rig.end()
    }

    @Test("A chart that is kept up to date: the running bar grows, then a new one begins")
    func liveBars() async throws {
        let rig = try await connected()
        let key = IBLiveBarStreamKey(target: IBSubscriptionTarget(wireContract: Self.apple, contractId: "stock:AAPL"), barSizeSetting: "5 mins")
        let first = try await rig.heard { try await rig.client.subscribeLiveBars(streamKey: key) }
        let past = try #require(first.compactMap { if case .historicalData(let data) = $0 { data.bars } else { nil } }.first)
        let running = try #require(past.last)
        #expect(running.date == "20261204 13:50:00 US/Eastern")

        func updates(_ body: () async -> Void) async throws -> [IBHistoricalDataBar] {
            try await rig.heard(body).compactMap { if case .historicalDataUpdate(let update) = $0 { update.bar } else { nil } }
        }
        let grown = try await updates { await rig.gateway.trade("AAPL", price: 225, size: 500) }
        #expect(grown.count == 1)
        #expect(grown.first?.date == running.date && grown.first?.open == running.open && grown.first?.high == 225 && grown.first?.close == 225)
        #expect(grown.first?.volume == running.volume.map { $0 + 500 })

        rig.clock.advance(seconds: 200)
        let next = try await updates { await rig.gateway.trade("AAPL", price: 224.5, size: 100) }
        #expect(next.first?.date == "20261204 13:55:00 US/Eastern" && next.first?.open == 224.5 && next.first?.volume == 100)
        // A chart opened now shows the same two bars.
        let again = try await bars(rig, "5 mins", "1 D").bars
        #expect(again.last == next.first)
        #expect(again.dropLast().last == grown.first)

        try await rig.client.unsubscribeLiveBars(streamKey: key)
        await rig.gateway.waitForRequest("CancelHistoricalData")
        #expect(try await updates { await rig.gateway.trade("AAPL", price: 224) }.isEmpty)
        await rig.end()
    }

    @Test("Head time stamp, histogram and past ticks")
    func otherHistory() async throws {
        let rig = try await connected(WireScenarioBuilder.recordedNight())
        let heard = try await rig.heard {
            try await rig.client.send(.reqHeadTimestamp(IBHeadTimestampRequest(reqId: 1, contract: Self.apple)))
            try await rig.client.send(.reqHistogramData(IBHistogramDataRequest(reqId: 2, contract: Self.apple, useRTH: false)))
            try await rig.client.send(.reqHistoricalTicks(IBHistoricalTicksRequest(
                reqId: 3, contract: Self.apple, endDateTime: "20261222-07:00:00", numberOfTicks: 20
            )))
            try await rig.client.send(.reqHistoricalTicks(IBHistoricalTicksRequest(
                reqId: 4, contract: Self.apple, startDateTime: "20261222-06:00:00", numberOfTicks: 5, whatToShow: "TRADES"
            )))
            try await rig.client.send(.reqHistoricalTicks(IBHistoricalTicksRequest(
                reqId: 5, contract: Self.apple, startDateTime: "20261222-06:00:00", numberOfTicks: 5, whatToShow: "MIDPOINT"
            )))
        }
        #expect(heard.errors.isEmpty)
        for event in heard {
            switch event {
            case .headTimestamp(let answer):
                #expect(answer.headTimestamp == "19801212-14:30:00")
            case .histogramData(let answer):
                let prices = answer.entries.map(\.price)
                #expect(prices.count > 200 && prices == prices.sorted())
                #expect(prices.contains(221.26))
            case .historicalTicksBidAsk(let answer):
                #expect(answer.isDone && answer.ticks.count == 20 && answer.ticks.last?.time == 1_797_922_799)
                #expect(answer.ticks.allSatisfy { $0.priceBid < $0.priceAsk })
            case .historicalTicksLast(let answer):
                #expect(answer.ticks.map(\.time) == Array(1_797_919_200...1_797_919_204))
            case .historicalTicks(let answer):
                #expect(answer.reqId == 5)
            default:
                Issue.record("Unexpected \(event.messageId)")
            }
        }
        #expect(heard.count == 5)
        await rig.end()
    }

    // MARK: - Options

    @Test("An option chain: the union of the strikes, then the ones of one date, and each contract number finds its option again")
    func optionChain() async throws {
        let rig = try await connected()
        let heard = try await rig.heard {
            try await rig.client.send(.reqSecDefOptParams(IBSecDefOptParamsRequest(reqId: 1, underlyingSymbol: "TSLA", underlyingConId: 76_792_991)))
        }
        let chains = heard.compactMap { if case .secDefOptParameter(let chain) = $0 { chain } else { nil } }
        let chain = try #require(chains.first { $0.exchange == "SMART" })
        #expect(chains.count == 8 && chain.tradingClass == "TSLA" && chain.multiplier == "100")
        #expect(chain.expirations.count == 22 && chain.expirations.contains("20261218"))
        #expect(chain.strikes.count > 100)

        for expiry in ["20261211", "20261218"] {
            let found = try await rig.client.fetchContractDetails(IBWireContract(
                symbol: "TSLA", secType: "OPT", lastTradeDateOrContractMonth: expiry, multiplier: 100
            ))
            let strikes = Set(found.compactMap(\.contract.strike))
            #expect(found.count == strikes.count * 2)
            #expect(strikes.count < chain.strikes.count && strikes.isSubset(of: Set(chain.strikes)))
            #expect(Set(found.map(\.contract.conId)).count == found.count)
            // The date of a contract comes with the time of its last trade.
            #expect(found.first?.contract.lastTradeDateOrContractMonth == "\(expiry) 16:00:00 US/Eastern")
            #expect(found.first?.contract.lastTradeDate == expiry)
            let one = try #require(found.randomElement())
            let same = try #require(try await rig.client.fetchContractDetails(IBWireContract(conId: one.contract.conId, symbol: "")).first)
            #expect(same.contract == one.contract)
        }
        // The option in the account is the one of the chain.
        let held = try #require(try await rig.client.fetchContractDetails(Self.option("TSLA", "20261218", 340, "P")).first)
        #expect(held.contract.conId == 767_929_910)
        #expect(held.contract.localSymbol == "TSLA  261218P00340000")
        #expect(held.contractDetails.underConId == 76_792_991 && held.contractDetails.marketRuleIds?.hasPrefix("32,109") == true)
        await rig.end()
    }

    @Test("An option's quote moves with its underlying; IB's calculator goes both ways")
    func optionModel() async throws {
        let rig = try await connected()
        let put = Self.option("TSLA", "20261218", 340, "P")
        let target = IBSubscriptionTarget(wireContract: put, contractId: "option:TSLA put")
        func models(_ events: [IBEvent]) -> [Int32: IBTickOptionComputationEvent] {
            events.reduce(into: [:]) { if case .tickOptionComputation(let tick) = $1 { $0[tick.tickType] = tick } }
        }
        let first = models(try await rig.heard { try await rig.client.subscribeMarketData(target: target, genericTickList: "101") })
        let model = try #require(first[13])
        #expect(Set(first.keys) == [10, 11, 12, 13])
        #expect(try #require(model.optPrice) == 8.95 && model.undPrice == 346.77)
        #expect(try #require(model.delta) < 0 && model.delta.map { $0 > -1 } == true && model.theta.map { $0 < 0 } == true)
        #expect(model.gamma.map { $0 > 0 } == true && model.vega.map { $0 > 0 } == true)

        let moved = models(try await rig.heard { await rig.gateway.trade("TSLA", price: 330) })
        let after = try #require(moved[13])
        #expect(after.undPrice == 330 && (after.optPrice ?? 0) > 8.95)
        #expect((after.delta ?? 0) < (model.delta ?? 0), "Deeper in the money, a put follows its stock more closely.")

        let there = models(try await rig.heard {
            try await rig.client.send(.calculateOptionPrice(IBCalculateOptionPriceRequest(reqId: 5, contract: put, volatility: 0.5, underPrice: 340)))
        })
        let price = try #require(there[53]?.optPrice)
        let back = models(try await rig.heard {
            try await rig.client.send(.calculateImpliedVolatility(IBCalculateImpliedVolatilityRequest(
                reqId: 6, contract: put, optionPrice: price, underPrice: 340
            )))
        })
        #expect(abs(try #require(back[53]?.impliedVol) - 0.5) < 0.001)
        await rig.end()
    }

    // MARK: - Scanners, search, news

    @Test("Scanners: best first, filters, an empty list as 165, new rows, and the limit")
    func scanners() async throws {
        var limits = MockGateway.Limits.none
        limits.scanners = 1
        let rig = try await connected(limits: limits)
        var gainers = IBScannerSubscription(scanCode: "TOP_PERC_GAIN")
        gainers.numberOfRows = 5
        let rows = try await rig.client.runScannerSnapshot(gainers)
        #expect(rows.map(\.rank) == [0, 1, 2, 3, 4])
        #expect(rows.first?.contract.symbol == "SMCI")
        gainers.abovePrice = 10_000
        #expect(try await rig.client.runScannerSnapshot(gainers).isEmpty)

        let active = IBScannerSubscription(scanCode: "MOST_ACTIVE")
        _ = try await rig.heard { try await rig.client.subscribeScanner(active) }
        let changed = try await rig.heard { await rig.gateway.setScan("MOST_ACTIVE", symbols: ["KO", "TLT"]) }
        guard case .scannerData(let data)? = changed.first else {
            Issue.record("No new rows")
            return
        }
        #expect(data.elements.map(\.contract.symbol) == ["KO", "TLT"])
        let second = try await rig.heard {
            try await rig.client.send(.reqScannerSubscription(IBScannerSubscriptionRequest(reqId: 9, subscription: gainers)))
        }
        #expect(second.errors.map { [$0.id, $0.errorCode] } == [[9, 162]])
        await rig.end()
    }

    @Test("The same question for history twice within 15 seconds is refused; regular hours and all hours are two questions")
    func sameHistoryTwice() async throws {
        var limits = MockGateway.Limits.none
        limits.sameHistorySeconds = 15
        let rig = try await connected(limits: limits)
        func ask(_ reqId: Int32, regular: Bool) async throws -> [Int32] {
            let request = IBHistoricalDataRequest(
                reqId: reqId, contract: Self.apple, endDateTime: "", barSizeSetting: "1 day", duration: "35 D", useRTH: regular,
                whatToShow: "SCHEDULE", formatDate: 1, keepUpToDate: false
            )
            return try await rig.heard { try await rig.client.send(.reqHistoricalData(request)) }.errors.map(\.errorCode)
        }
        #expect(try await ask(9_001, regular: true) == [])
        #expect(try await ask(9_002, regular: false) == [])
        #expect(try await ask(9_003, regular: false) == [162])
        await rig.end()
    }

    @Test("Search: BRK.B finds only funds, BRK B finds Berkshire, and two at once leave the second without an answer")
    func search() async throws {
        let rig = try await connected()
        let asIs = try await rig.heard { try await rig.client.send(.reqMatchingSymbols(IBMatchingSymbolsRequest(reqId: 7, pattern: "BRK.B"))) }
        guard case .symbolSamples(let funds)? = asIs.first else {
            Issue.record("No answer to a search")
            return
        }
        #expect(funds.contractDescriptions.map(\.contract.symbol) == ["BRKU", "BRKD"])
        // The client's own search writes the class with a space.
        #expect(try await rig.client.searchSymbols(pattern: "BRK.B").first?.contract.symbol == "BRK B")
        let apple = try await rig.client.searchSymbols(pattern: "aapl")
        #expect(apple.first?.contract.conId == 265_598 && apple.first?.derivativeSecTypes.contains("OPT") == true)
        #expect(apple.contains { $0.contract.currency == "MXN" }, "Foreign listings are mixed in.")

        await rig.gateway.setLimits(MockGateway.Limits())
        rig.clock.advance(seconds: 5)
        let heard = try await rig.heard {
            try await rig.client.send(.reqMatchingSymbols(IBMatchingSymbolsRequest(reqId: 1, pattern: "TSLA")))
            try await rig.client.send(.reqMatchingSymbols(IBMatchingSymbolsRequest(reqId: 2, pattern: "NVDA")))
        }
        let answered: [Int32] = heard.compactMap { if case .symbolSamples(let rows) = $0 { rows.reqId } else { nil } }
        #expect(answered == [1])
        await rig.end()
    }

    @Test("News: providers, headlines with their block of metadata, an article, live headlines, bulletins")
    func news() async throws {
        let rig = try await connected()
        let heard = try await rig.heard {
            try await rig.client.send(.reqNewsProviders)
            try await rig.client.send(.reqHistoricalNews(IBHistoricalNewsRequest(
                reqId: 1, conId: 4_815_747, providerCodes: "BRFG+DJNL", totalResults: 1
            )))
            try await rig.client.send(.reqNewsBulletins(IBNewsBulletinsRequest(allMessages: true)))
        }
        #expect(heard.contains { if case .newsProviders(let list) = $0 { list.providers.map(\.providerCode) == ["BRFG", "BRFUPDN", "DJNL"] } else { false } })
        let headline = try #require(heard.compactMap { if case .historicalNews(let news) = $0 { news } else { nil } }.first)
        #expect(headline.headline.hasPrefix("{A:8000"))
        #expect(headline.cleanedHeadline == "Semiconductors lead the Nasdaq higher at midday")
        #expect(heard.contains { if case .historicalNewsEnd(let end) = $0 { end.hasMore } else { false } })
        #expect(heard.count { if case .newsBulletin = $0 { true } else { false } } == 2)

        let article = try await rig.heard {
            try await rig.client.send(.reqNewsArticle(IBNewsArticleRequest(reqId: 2, providerCode: headline.providerCode, articleId: headline.articleId)))
            try await rig.client.send(.reqNewsArticle(IBNewsArticleRequest(reqId: 3, providerCode: "BRFG", articleId: "none")))
        }
        #expect(article.contains { if case .newsArticle(let text) = $0 { text.articleText.contains("Semiconductors lead") } else { false } })
        #expect(article.errors.map(\.errorCode) == [10_172])

        let target = IBSubscriptionTarget(wireContract: Self.apple, contractId: "stock:AAPL")
        _ = try await rig.heard { try await rig.client.subscribeMarketData(target: target, genericTickList: "mdoff,292:BRFG") }
        let live = try await rig.heard {
            for provider in ["DJNL", "BRFG"] {
                await rig.gateway.publish(WireHeadline(
                    at: rig.clock.now, provider: provider, article: "\(provider)$1", text: "{A:800015:L:en}!Apple news", symbols: ["AAPL"], body: ""
                ))
            }
            await rig.gateway.publish(WireBulletin(number: 3, kind: 2, text: "An exchange is not available.", exchange: "IEX"))
        }
        let ticks = live.compactMap { if case .tickNews(let news) = $0 { news } else { nil } }
        #expect(ticks.map(\.providerCode) == ["BRFG"] && ticks.first?.cleanedHeadline == "Apple news")
        #expect(live.contains { if case .newsBulletin(let news) = $0 { news.newsMsgType == 2 && news.originatingExch == "IEX" } else { false } })
        #expect(!live.contains { if case .tickPrice = $0 { true } else { false } }, "mdoff: news without quotes")
        await rig.end()
    }
}
