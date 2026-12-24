import Foundation
import Testing
import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelWire

/// 24/7 and weekends over the wire (A57), against a mock that answers as the upgraded Gateway did (`GATEWAY-FACTS.md`).
@Suite("KeelIB A57: 24/7 and weekends over IB Gateway", .timeLimit(.minutes(2)))
struct AroundTheClockGatewayTests {
    private static let apple = BrokerRig.apple
    static let overTheCounter = Result { try Contract.stock("OTCEX") }

    /// The Saturday after the evening of the upgrade.
    private static func weekend(_ day: Int = 26, _ minute: Int = 720) -> WireScenario {
        var scenario = WireScenarioBuilder.upgradedEvening()
        scenario.moment = TradeDate(year: 2026, month: 12, day: day).easternDate(minuteOfDay: minute)
        return scenario
    }

    private static func venues(_ rig: BrokerRig, _ request: String, of symbol: String) async -> [String] {
        await rig.gateway.requests(named: request).compactMap { $0.group("contract") }.filter { $0.text("symbol") == symbol }
            .compactMap { $0.text("exchange") }
    }

    @Test("The hours on EARLY are asked for once a trade date; error 200 means that the stock is not traded there")
    func askedOnce() async throws {
        let rig = try await BrokerRig.connected(WireScenarioBuilder.upgradedEvening())
        let hours = try await rig.broker.aroundTheClockHours(for: Self.apple)
        #expect(hours.isTraded && hours.intervals.first { $0.isWeekend }?.start.calendarDate == TradeDate(year: 2026, month: 12, day: 25))
        _ = try await rig.broker.aroundTheClockHours(for: Self.apple)
        #expect(await Self.venues(rig, "ContractDataRequest", of: "AAPL").filter { $0 == "EARLY" }.count == 1)

        let none = try Self.overTheCounter.get()
        for _ in 0..<2 { #expect(try await rig.broker.aroundTheClockHours(for: none) == .notTraded) }
        #expect(await Self.venues(rig, "ContractDataRequest", of: "OTCEX").filter { $0 == "EARLY" }.count == 1)
        // An option is not asked about.
        let option = try Contract.option(underlying: "AAPL", expiry: "20270115", strike: 220, right: .call)
        #expect(try await rig.broker.aroundTheClockHours(for: option) == .notTraded)

        rig.clock.setNow(TradeDate(year: 2026, month: 12, day: 23).easternDate(minuteOfDay: 1_290))
        _ = try await rig.broker.aroundTheClockHours(for: Self.apple)
        #expect(await Self.venues(rig, "ContractDataRequest", of: "AAPL").filter { $0 == "EARLY" }.count == 2, "Another trade date, another question.")
        await rig.end()
    }

    @Test("A Gateway before version 228 is not asked: it has no exchange EARLY")
    func olderGateway() async throws {
        let rig = try await BrokerRig.connected(WireScenarioBuilder.upgradedEvening(), serverVersion: 227)
        #expect(try await rig.broker.aroundTheClockHours(for: Self.apple) == .notTraded)
        #expect(await !Self.venues(rig, "ContractDataRequest", of: "AAPL").contains("EARLY"))
        await rig.end()
    }

    @Test("At weekends quotes come from EARLY, of a stock that is not traded there from SMART, and from Sunday 9:00 PM on all from SMART")
    func quotesAtWeekends() async throws {
        let rig = try await BrokerRig.connected(Self.weekend())
        let none = try Self.overTheCounter.get()
        await rig.broker.subscribeQuotes([Self.apple, none])
        try await rig.until("Apple is asked for on EARLY") { await Self.venues(rig, "MarketDataRequest", of: "AAPL").last == "EARLY" }
        try await rig.until("the other one is on SMART") { await Self.venues(rig, "MarketDataRequest", of: "OTCEX").last == "SMART" }
        rig.clock.setNow(TradeDate(year: 2026, month: 12, day: 27).easternDate(minuteOfDay: 1_260).addingTimeInterval(5))
        try await rig.until("Apple is back on SMART") { await Self.venues(rig, "MarketDataRequest", of: "AAPL").last == "SMART" }
        await rig.end()
    }

    @Test("24/7 goes to SMART with includeEarly for the day and until cancelled; IBKR's refusals 10375 and 10376 keep their words")
    func ordersAroundTheClock() async throws {
        let rig = try await BrokerRig.connected(Self.weekend())
        for tif in [TimeInForce.day, .gtc] {
            let order = try await rig.broker.placeOrder(BrokerOrderRequest(
                contract: Self.apple, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 100, tif: tif, tradingHours: .always
            ))
            #expect(order.effectiveTradingHoursChoice == .always && order.tif == tif)
            let sent = try #require(await rig.gateway.requests(named: "PlaceOrderRequest").last)
            #expect(sent.group("contract")?.text("exchange") == "SMART" && sent.group("order")?.flag("includeEarly") == true)
            #expect(sent.group("order")?.flag("outsideRth") != true)
        }
        for (code, words) in [(10_375, "Early trading is not available for this order"), (10_376, "Early trading ends at 9 PM")] {
            await rig.gateway.refuseNextOrder(code: code, text: words)
            let error = await #expect(throws: BrokerError.self) {
                _ = try await rig.broker.placeOrder(BrokerOrderRequest(
                    contract: Self.apple, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 100, tradingHours: .always
                ))
            }
            guard case .orderRejected(code, let reason)? = error else { Issue.record("\(String(describing: error))"); continue }
            #expect(reason.contains(words))
        }
        await rig.end()
    }

    @Test("Orders of other programs: one on EARLY has the Early hour and the weekend, one with the flag is 24/7")
    func ordersOfOthers() async throws {
        let rig = await BrokerRig(Self.weekend())
        let venue = try #require(await rig.gateway.addForeignOrder("AAPL", "BUY", 1, "LMT", limit: 100, tif: "GTC", exchange: "EARLY"))
        let flagged = try #require(await rig.gateway.addForeignOrder("AAPL", "BUY", 1, "LMT", limit: 101, tif: "GTC", includeEarly: true))
        try await rig.broker.connect()
        let orders = await rig.broker.openOrders()
        #expect(orders.first { $0.permId == Int(venue) }?.effectiveTradingHoursChoice == .earlyVenueOnly)
        #expect(orders.first { $0.permId == Int(flagged) }?.effectiveTradingHoursChoice == .always)
        await rig.end()
    }

    @Test("Monday has the candles of the weekend before it, from EARLY, in order and marked as the weekend")
    func weekendCandles() async throws {
        let rig = try await BrokerRig.connected(Self.weekend(28, 600))
        let bars = try await rig.broker.bars(
            contract: Self.apple, interval: .minute15, query: .tradeDay(TradeDate(year: 2026, month: 12, day: 28)), extendedHours: true,
            keepUpToDate: false
        )
        let weekend = bars.filter { $0.session == SessionKind.weekend.rawValue }
        #expect(!weekend.isEmpty && bars.first?.session == SessionKind.weekend.rawValue)
        #expect(weekend.allSatisfy { SessionSchedule.usEquities.session(at: $0.timestamp) == .weekend })
        #expect(zip(bars, bars.dropFirst()).allSatisfy { $0.timestamp < $1.timestamp })
        #expect(bars.contains { $0.session == SessionKind.overnight.rawValue } && bars.contains { $0.session == SessionKind.regular.rawValue })
        await rig.end()
    }

    @Test("An answer over a weekend has all of it, so that Monday can be kept; where IBKR has no such hours nothing is missing")
    func weekendInALongAnswer() async throws {
        let rig = try await BrokerRig.connected(Self.weekend(29, 600))
        func answer(_ contract: Contract, days: Int) async throws -> BarAnswer {
            try await rig.broker.barAnswer(
                contract: contract, interval: .minute15, query: BarQuery(durationTradingDays: days), extendedHours: true, keepUpToDate: false
            )
        }
        let whole = try await answer(Self.apple, days: 3)
        let monday = whole.bars.filter { $0.tradeDayOffset == -1 }
        #expect(!whole.misses && Set(whole.bars.map(\.tradeDayOffset)) == [-5, -1, 0], "nothing from before the days that were asked for")
        #expect(monday.first?.timestamp == TradeDate(year: 2026, month: 12, day: 25).easternDate(minuteOfDay: 1_200))
        #expect(monday.count { $0.session == SessionKind.weekend.rawValue } == 49 * 4)
        #expect(zip(whole.bars, whole.bars.dropFirst()).allSatisfy { $0.timestamp < $1.timestamp })
        let early = try #require(await rig.gateway.requests(named: "HistoricalDataRequest").last { $0.group("contract")?.text("exchange") == "EARLY" })
        #expect(early.text("duration") == "6 D", "from Wednesday evening, the 23rd, to Tuesday morning, the 29th")

        let none = try await answer(Self.overTheCounter.get(), days: 2)
        #expect(!none.misses && !none.bars.isEmpty)
        await rig.gateway.setEarlyHistory(isAnswering: false)
        // Farther back than what was asked for on this trade date (`A100`).
        #expect(try await answer(Self.apple, days: 5).misses)
        await rig.end()
    }

    @Test("The question to EARLY reaches back to the evening on which its first trade date begins", arguments: [
        (28, 600, nil as Int?, 1, 3), (26, 720, nil, 1, 1), (26, 720, nil, 2, 3), (29, 600, 28, 1, 4), (30, 600, nil, 1, 1), (30, 600, nil, 2, 2)
    ])
    func reachOfTheQuestion(day: Int, minute: Int, asked: Int?, days: Int, expected: Int) {
        func date(_ day: Int) -> TradeDate { TradeDate(year: 2026, month: 12, day: day) }
        let plan = IBBroker.HistoryPlan(end: nil, duration: "\(days) D", tradeDate: asked.map(date), count: nil)
        let reach = IBBroker.earlyVenuePlan(plan, schedule: .usEquities, now: date(day).easternDate(minuteOfDay: minute))
        #expect(reach.duration == "\(expected) D")
    }
}
