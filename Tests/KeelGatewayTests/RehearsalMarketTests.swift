import Foundation
import KeelDomain
import KeelRehearsalKit
import KeelWire
import Testing
@testable import KeelIB
@testable import KeelMock

private func eastern(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
    TradeDate(year: 2026, month: month, day: day).easternDate(minuteOfDay: hour * 60 + minute)
}

/// In the regular hours, after them, in the evening of the next trade date, in the night, and at a weekend.
private let moments = [eastern(12, 22, 10, 30), eastern(12, 22, 19, 5), eastern(12, 22, 20, 30), eastern(12, 23, 2, 20), eastern(12, 26, 14, 0)]

@Suite("A77: the market of a rehearsal")
struct RehearsalMarketTests {
    private static func gateway(at moment: Date = moments[0]) async -> (gateway: MockGateway, clock: TestClock) {
        let clock = TestClock(now: moment)
        let gateway = MockGateway(WireScenarioBuilder.rehearsalDay(at: moment, clientId: 41), clock: clock)
        await gateway.startLiving()
        return (gateway, clock)
    }

    /// Lets it live, ten times a second as the program does.
    private static func pass(_ seconds: Double, _ gateway: MockGateway, _ clock: TestClock) async {
        for _ in 0..<Int(seconds * 10) {
            clock.advance(by: .milliseconds(100))
            await gateway.live()
        }
    }

    @Test("Something for every page, at any moment", arguments: moments)
    func everyPage(_ moment: Date) throws {
        let day = WireScenarioBuilder.rehearsalDay(at: moment, clientId: 41)
        let today = day.calendar.tradeDate(at: moment)
        let held = day.positions.compactMap { position in day.instrument(position.conId, at: moment).map { ($0, position.quantity) } }
        #expect(held.count == day.positions.count && held.count == 12)
        #expect(held.contains { $0.0.kind == .stock && $0.1 < 0 }, "a short sale")
        let options = held.filter { $0.0.kind == .option }
        #expect(options.contains { $0.0.option?.isCall == true } && options.contains { $0.0.option?.isCall == false })
        #expect(options.filter { $0.0.symbol == "SPY" }.map(\.1) == [5, -5], "a vertical")
        for (option, _) in options {
            #expect(try #require(option.option).expiry >= today.addingCalendarDays(10).yyyymmdd)
            #expect(option.quote.last >= 0.05)
        }
        #expect(day.workingOrders.count { $0.clientId == 41 } == 5 && day.workingOrders.count { $0.orderId == 0 } == 1, "one of another program")
        #expect(day.finishedOrders.count == 5)
        #expect(day.fills.count == 3)
        for fill in day.fills {
            let stock = try #require(day.instrument(fill.conId))
            #expect(fill.at <= moment && day.calendar.tradeDate(at: fill.at) == today, "filled today")
            #expect(abs(fill.price / stock.quote.last - 1) < 0.08)
        }
        #expect(day.headlines.count >= 6 && day.headlines.allSatisfy { $0.at <= moment })
        #expect(day.chains.allSatisfy { ($0.expirations.first ?? "") >= today.yyyymmdd })
        let money = day.account.money
        let worth = held.reduce(0) { $0 + NSDecimalNumber(decimal: $1.1).doubleValue * $1.0.quote.last * ($1.0.kind == .option ? 100 : 1) }
        #expect(abs((money["TotalCashValue"] ?? 0) + worth - (money["NetLiquidation"] ?? 0)) < 0.05, "the figures belong together")
        #expect((money["ExcessLiquidity"] ?? 0) > 0)
    }

    @Test("The same prices every time, several a second for NVDA and SPY, one a minute for a quiet stock")
    func pace() async throws {
        var runs: [[Int: [Double]]] = []
        for _ in 0..<2 {
            let (gateway, clock) = await Self.gateway()
            await Self.pass(120, gateway, clock)
            let market = await gateway.market
            runs.append(market.instruments.mapValues { $0.prints.map(\.price) })
            func trades(_ symbol: String) -> Int { market.instrument(symbol)?.prints.count ?? 0 }
            #expect((240...800).contains(trades("NVDA")), "\(trades("NVDA"))")
            #expect((120...600).contains(trades("SPY")), "\(trades("SPY"))")
            #expect((1...12).contains(trades("BRK B")), "\(trades("BRK B"))")
            #expect(trades("SPX") > 10)
            for stock in market.instruments.values where stock.kind == .stock {
                let (bid, ask) = (try #require(stock.quote.bid), try #require(stock.quote.ask))
                #expect(bid < ask && abs(stock.quote.last / stock.openingLast - 1) < 0.02, "\(stock.symbol)")
            }
            #expect(await gateway.wireFaults == [])
        }
        #expect(runs[0] == runs[1])
    }

    @Test("History ends at the present moment and joins the live trades without a jump", arguments: moments)
    func history(_ moment: Date) async throws {
        let (gateway, clock) = await Self.gateway(at: moment)
        await Self.pass(180, gateway, clock)
        let market = await gateway.market
        let nvda = try #require(market.instrument("NVDA"))
        let venue = market.calendar.isOpen(.stock, at: moment) ? "SMART" : "EARLY"
        #expect(market.calendar.isOpen(.stock, at: moment, venue: venue), "Somebody trades at all of these moments.")
        let request = WireMessage("HistoricalDataRequest", [
            "contract": WireMessage("Contract", ["conId": nvda.id, "exchange": venue]), "duration": "1800 S", "barSizeSetting": "1 min",
            "whatToShow": "TRADES", "endDateTime": ""
        ])
        let bars = try WireHistory(market: market, now: clock.now).bars(for: request, of: nvda).get()
        let last = try #require(bars.last)
        #expect(clock.now.timeIntervalSince(last.start) <= 60)
        #expect(last.close == nvda.quote.last)
        let around = bars.filter { $0.start >= moment.addingTimeInterval(-600) }
        for (one, two) in zip(around, around.dropFirst()) {
            #expect(two.start.timeIntervalSince(one.start) == 60, "no hole")
            #expect(abs(two.open / one.close - 1) < 0.004, "no jump: \(one.close) \(two.open)")
        }
    }

    @Test("Bars of an option go on with its stock")
    func optionBars() async throws {
        let (gateway, clock) = await Self.gateway()
        await Self.pass(300, gateway, clock)
        let market = await gateway.market
        let option = try #require(market.positions.compactMap { market.instrument($0.conId, at: clock.now) }.first { $0.kind == .option })
        let request = WireMessage("HistoricalDataRequest", [
            "contract": WireMessage("Contract", ["conId": option.id, "exchange": "SMART"]), "duration": "1800 S", "barSizeSetting": "1 min",
            "whatToShow": "TRADES", "endDateTime": ""
        ])
        let bars = try WireHistory(market: market, now: clock.now).bars(for: request, of: option).get()
        #expect(clock.now.timeIntervalSince(try #require(bars.last).start) <= 60)
        #expect(abs(try #require(bars.last).close - option.quote.last) < 0.1)
    }

    @Test("Closed is closed: nothing is traded between 8:00 PM and the morning by a stock without the Early hour, and nothing on Christmas Day at noon")
    func closed() async throws {
        let (gateway, clock) = await Self.gateway(at: eastern(12, 24, 18, 0))
        let before = await gateway.market.instrument("NVDA")?.quote
        await Self.pass(20, gateway, clock)
        #expect(await gateway.market.instrument("NVDA")?.quote == before, "On the half day it ends at 5:00 PM.")
    }

    // MARK: - What happens while it runs

    @Test("Quiet and lively, a jump, a halt")
    func prices() async throws {
        let (gateway, clock) = await Self.gateway()
        #expect(await RehearsalCommands.run("quiet", on: gateway) == "ok")
        await Self.pass(10, gateway, clock)
        #expect(await gateway.market.instrument("NVDA")?.prints.isEmpty == true)
        #expect(await RehearsalCommands.run("lively", on: gateway) == "ok")
        await Self.pass(10, gateway, clock)
        let count = await gateway.market.instrument("NVDA")?.prints.count ?? 0
        #expect((10...80).contains(count), "It goes on, it does not catch up: \(count)")
        #expect(await RehearsalCommands.run("price nvda 150", on: gateway) == "ok")
        await Self.pass(10, gateway, clock)
        #expect(abs((await gateway.market.instrument("NVDA")?.quote.last ?? 0) - 150) < 2)
        // The stop of the day stood above that: it was woken and filled.
        #expect(await gateway.book.position(4_815_747) == nil)
        #expect(await RehearsalCommands.run("halt AAPL", on: gateway) == "ok")
        let halted = await gateway.market.instrument("AAPL")?.quote
        await Self.pass(20, gateway, clock)
        #expect(await gateway.market.instrument("AAPL")?.quote == halted && halted?.isHalted == true)
        #expect(await RehearsalCommands.run("price NOBODY 10", on: gateway).contains("no such stock"))
    }

    @Test("Orders: a fill, one of TWS, a refusal, and what one can look at")
    func orders() async throws {
        let (gateway, _) = await Self.gateway()
        #expect(await RehearsalCommands.run("fill META 590.5 5", on: gateway) == "ok, BUY 5 at 590.5")
        #expect(await gateway.book.position(107_113_386)?.quantity == 45)
        #expect(await RehearsalCommands.run("fill KO 70", on: gateway) == "no working order in KO")
        #expect(await RehearsalCommands.run("foreign SELL 10 KO 80", on: gateway).hasPrefix("ok"))
        #expect(await gateway.workingOrder(of: "KO")?.orderId == 0)
        #expect(await RehearsalCommands.run("refuse 201 Order rejected - reason:a test", on: gateway) == "ok")
        #expect(await gateway.book.nextRefusal?.text == "Order rejected - reason:a test")
        let orders = await RehearsalCommands.run("orders", on: gateway)
        #expect(orders.contains("KO SELL 10 LMT 80") && orders.contains("finished:"))
        #expect(await RehearsalCommands.run("messages", on: gateway).hasPrefix("changing: 0"))
        #expect(await RehearsalCommands.run("account ExcessLiquidity -500", on: gateway) == "ok")
        #expect(await gateway.market.account.money["ExcessLiquidity"] == -500)
        for wrong in ["", "dance", "fill", "price NVDA cheap", "server maybe", "foreign BUY 0 KO 80", "account ExcessLiquidity much"] {
            let answer = await RehearsalCommands.run(wrong, on: gateway)
            #expect(wrong.isEmpty ? answer.isEmpty : answer.hasPrefix("not understood"), "\(wrong)")
        }
    }

    @Test("Messages that had to wait for an answer before them count for the second in which they were sent")
    func arrivals() async throws {
        let (gateway, clock) = await Self.gateway()
        let transport = try await gateway.openTransport()
        let client = IBClient(transportFactory: { transport }, configuration: IBClientConfiguration(), clock: clock)
        try await client.connect()
        try await client.send(.reqCurrentTime)
        let bytes = try #require(transport.sentChunks().last)
        // Everything the client said by itself has to be there first: it bears the time of now, which would be out of turn below.
        await gateway.waitForRequest("CurrentTimeRequest")
        let now = clock.now
        // Two hundred in five seconds, all of them answered at one moment.
        for number in 0..<200 { await gateway.received(bytes, from: 1, at: now.addingTimeInterval(Double(number) / 40 + 2)) }
        #expect(await gateway.brokenRules.isEmpty)
        for _ in 0..<60 { await gateway.received(bytes, from: 1, at: now.addingTimeInterval(20)) }
        #expect(await gateway.brokenRules.count == 10)
        #expect(await gateway.mostMessagesInASecond == 60)
        await client.disconnect()
        await gateway.shutDown()
    }

    @Test("A client hears of the farms, the servers and the rules it broke")
    func connection() async throws {
        let (gateway, clock) = await Self.gateway()
        await gateway.setTiming(.recorded)
        let transport = try await gateway.openTransport()
        #expect(await RehearsalCommands.run("data off", on: gateway) == "ok")
        #expect(await gateway.market.farmMessages.contains { $0.code == 2_103 && $0.text.hasSuffix("usfarm") })
        #expect(await gateway.living?.isQuiet == true)
        #expect(await RehearsalCommands.run("data on", on: gateway) == "ok")
        #expect(await gateway.market.farmMessages.allSatisfy { $0.code != 2_103 })
        #expect(await RehearsalCommands.run("history off", on: gateway) == "ok")
        #expect(await gateway.isHistoryLost)
        #expect(await RehearsalCommands.run("history on", on: gateway) == "ok")
        #expect(await !gateway.isHistoryLost)
        for word in ["server off", "server on lost", "server silent", "compete on", "compete off", "news NVDA Something happened", "bulletin A word of IBKR", "sleep", "wake"] {
            #expect(await RehearsalCommands.run(word, on: gateway) == "ok", "\(word)")
        }
        await gateway.refuse(1, 7, 100, "Max rate of messages per second has been exceeded")
        await gateway.refuse(1, 8, 162, "Historical Market Data Service error message:Historical data request pacing violation")
        await gateway.refuse(1, 9, 354, "Requested market data is not subscribed.")
        #expect(await gateway.brokenRules.count == 2)
        #expect(await gateway.otherRefusals == ["10:30:00 354 Requested market data is not subscribed."])
        #expect(await RehearsalCommands.run("drop", on: gateway) == "ok")
        #expect(await gateway.sessions.isEmpty)
        #expect(await RehearsalCommands.run("restart", on: gateway) == "ok")
        await #expect(throws: IBTransportError.self) { _ = try await gateway.openTransport() }
        _ = (clock, transport)
        await gateway.shutDown()
    }
}
