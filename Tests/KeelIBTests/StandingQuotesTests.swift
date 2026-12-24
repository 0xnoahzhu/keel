import Foundation
import Testing
@testable import KeelCore
import KeelDomain
import KeelStorage
@testable import KeelIB
@testable import KeelMock
import KeelWire

/// One truth for every quote (`PLAN.md` A98): it is live, or it says since when and why it stands. Only its own next price makes it live.
@Suite("A98: a quote says since when and why it stands still", .timeLimit(.minutes(2)))
struct StandingQuotesTests {
    private static let apple = BrokerRig.apple
    private static let nvidia = ShownAsItIsTests.nvidia

    @MainActor
    private static func isLive(_ hub: MarketHub, _ contract: Contract) -> Bool {
        hub.quote(contract).value.map { $0.hasPrice && $0.standstill == nil && !$0.feedKind.isFrozen } ?? false
    }

    @Test("REH-V3: after an outage the mark stays until the next price of that very quote")
    @MainActor
    func theConnectionLiftsNoMark() async throws {
        let rig = try await BrokerRig.connected()
        let (hub, folder) = try await ShownAsItIsTests.hub(over: rig)
        defer { try? FileManager.default.removeItem(at: folder) }
        hub.setNeeds([.quote(Self.apple), .quote(Self.nvidia)], for: .tradeQuoteHeader)
        try await rig.until("both are live") { Self.isLive(hub, Self.apple) && Self.isLive(hub, Self.nvidia) }
        // What is on its way still arrives, and then nothing for some seconds.
        await hub.linesAnswered()
        let quietFrom = rig.clock.now
        try await rig.until("some seconds have passed") { rig.clock.now.timeIntervalSince(quietFrom) > 10 }

        let lostAt = rig.clock.now
        await rig.gateway.loseServer()
        try await rig.until("the connection is lost") { !hub.connectionState.isConnected }
        let toldAt = try #require(hub.quote(Self.apple).asOf)
        #expect(toldAt <= lostAt, "The moment of the last price, not of the loss.")
        // IB Gateway is there, and only IBKR is away (A117).
        #expect(hub.quote(Self.apple).value?.standstill == QuoteStanding(since: toldAt, reason: .servers))

        await rig.gateway.restoreServer(keepingData: true, tellsLines: false)
        try await rig.until("it is back") { hub.connectionState.isConnected }
        await hub.linesAnswered()
        #expect(hub.quote(Self.apple).value?.standstill == QuoteStanding(since: toldAt, reason: .notYet), "Nothing new has come.")

        let number = try await ShownAsItIsTests.quoteNumber(rig, "AAPL")
        await rig.gateway.say(ShownAsItIsTests.price(number, 4, 222.22, size: 100))
        try await rig.until("Apple has a price of now") { hub.quote(Self.apple).value?.last == 222.22 }
        #expect(Self.isLive(hub, Self.apple))
        #expect(hub.quote(Self.nvidia).value?.standstill != nil, "The price of another stock lifts nothing.")
        await hub.stop()
        await rig.end()
    }

    @Test("REH-X8, REH-C9: the farm of the stocks and that of the options stand apart, and 2104 alone lifts no mark")
    @MainActor
    func farms() async throws {
        let (scenario, expiry) = try ShownAsItIsTests.optionScenario()
        let rig = try await BrokerRig.connected(scenario)
        let (hub, folder) = try await ShownAsItIsTests.hub(over: rig)
        defer { try? FileManager.default.removeItem(at: folder) }
        let option = try Contract.option(underlying: "AAPL", expiry: expiry, strike: 221, right: .call)
        func leg() -> OptionChainQuote? { hub.chain("AAPL", expiry: expiry).value?.chain.quote(strike: 221, right: .call) }
        hub.setNeeds([.chain("AAPL", expiry: expiry), .quote(Self.apple), .quote(option)], for: .optionChain)
        try await rig.until("both are live") { Self.isLive(hub, Self.apple) && Self.isLive(hub, option) }
        try await rig.until("the row is live") { leg().map { $0.bid != nil && $0.standstill == nil } ?? false }

        func farm(_ name: String, isBroken: Bool) async {
            await rig.gateway.say(WireMessage("ErrorMessage", [
                "id": -1, "errorCode": isBroken ? 2_103 : 2_104,
                "errorMsg": "Market data farm connection is \(isBroken ? "broken" : "OK"):\(name)"
            ]))
        }
        await farm("usopt", isBroken: true)
        try await rig.until("the option stands") { hub.quote(option).value?.standstill?.reason == .farm }
        #expect(Self.isLive(hub, Self.apple))
        let stood = try #require(leg()?.standstill)
        #expect(stood.reason == .farm)
        await farm("usfarm", isBroken: true)
        try await rig.until("the stock stands too") { hub.quote(Self.apple).value?.standstill?.reason == .farm }

        await farm("usfarm", isBroken: false)
        try await rig.until("the farm is back") { hub.standstills.brokenFarms.map(\.name) == ["usopt"] }
        #expect(hub.quote(Self.apple).value?.standstill?.reason == .notYet)
        let number = try #require(await rig.gateway.requests(named: "MarketDataRequest").last {
            !$0.flag("snapshot") && $0.group("contract")?.text("symbol") == "AAPL" && $0.group("contract")?.text("secType") == "STK"
        }?.integer("reqId"))
        await rig.gateway.say(ShownAsItIsTests.price(number, 1, 220.01, size: 100))
        try await rig.until("a bid makes it live") { Self.isLive(hub, Self.apple) }
        #expect(hub.quote(option).value?.standstill?.reason == .farm)

        await farm("usopt", isBroken: false)
        try await rig.until("the farm of the options is back") { hub.standstills.brokenFarms.isEmpty }
        #expect(leg()?.standstill == QuoteStanding(since: stood.since, reason: .notYet), "The row names no cause that is gone.")
        await hub.stop()
        await rig.end()
    }

    @Test("REH-V4: prices of an earlier visit stand, with their time, while another session has the data")
    @MainActor
    func earlierVisit() async throws {
        let (scenario, expiry) = try ShownAsItIsTests.optionScenario()
        let rig = try await BrokerRig.connected(scenario)
        let (hub, folder) = try await ShownAsItIsTests.hub(over: rig)
        defer { try? FileManager.default.removeItem(at: folder) }
        let option = try Contract.option(underlying: "AAPL", expiry: expiry, strike: 221, right: .call)
        let chain = MarketNeed.chain("AAPL", expiry: expiry)
        func leg() -> OptionChainQuote? { hub.chain("AAPL", expiry: expiry).value?.chain.quote(strike: 221, right: .call) }
        hub.setNeeds([chain, .quote(option)], for: .optionChain)
        try await rig.until("the row is live") { leg().map { $0.bid != nil && $0.standstill == nil } ?? false }

        hub.release(.optionChain)
        try await rig.until("nobody reads it") { hub.quote(option).value?.standstill != nil }
        let toldAt = try #require(hub.quote(option).asOf)
        await rig.gateway.compete(true)
        hub.setNeeds([chain, .quote(option)], for: .optionChain)
        await hub.linesAnswered()
        try await rig.until("the hub knows of the other session") { hub.standstills.isDataTaken }
        #expect(hub.quote(option).value?.standstill == QuoteStanding(since: toldAt, reason: .otherSession))
        #expect(leg()?.standingSince != nil, "The row of the chain says the same.")
        try await rig.until("with the reason") { leg()?.standstill?.reason == .otherSession }

        await rig.gateway.compete(false)
        try await rig.until("prices come again") { Self.isLive(hub, option) && leg()?.standstill == nil }
        await hub.stop()
        await rig.end()
    }

    @Test("REH-X1: where the lines run out, the price without one stands for want of a line")
    @MainActor
    func noLineLeft() async throws {
        let rig = try await BrokerRig.connected(budget: IBMarketDataBudgetConfiguration(softMarketDataLinesLimit: 1, hardMarketDataLinesLimit: 100))
        let (hub, folder) = try await ShownAsItIsTests.hub(over: rig)
        defer { try? FileManager.default.removeItem(at: folder) }
        hub.setNeeds([.quote(Self.apple)], for: .sidebarList)
        try await rig.until("Apple is live") { Self.isLive(hub, Self.apple) }
        hub.setNeeds([.quote(Self.nvidia)], for: .tradeQuoteHeader)
        try await rig.until("Nvidia has the line") { Self.isLive(hub, Self.nvidia) }
        try await rig.until("Apple says why") { hub.quote(Self.apple).value?.standstill?.reason == .noLine }
        await hub.stop()
        await rig.end()
    }

    @Test("REH-V2: the row of an option says that its line went elsewhere, also when that happened before its first price")
    @MainActor
    func rowWithoutLine() async throws {
        let (scenario, expiry) = try ShownAsItIsTests.optionScenario()
        let rig = try await BrokerRig.connected(scenario)
        let (hub, folder) = try await ShownAsItIsTests.hub(over: rig)
        defer { try? FileManager.default.removeItem(at: folder) }
        let option = try Contract.option(underlying: "AAPL", expiry: expiry, strike: 221, right: .call)
        func leg() -> OptionChainQuote? { hub.chain("AAPL", expiry: expiry).value?.chain.quote(strike: 221, right: .call) }
        hub.setNeeds([.chain("AAPL", expiry: expiry)], for: .optionChain)
        try await rig.until("the chain is there") { leg()?.standstill?.reason == .notYet }
        let since = leg()?.standingSince

        // All in one turn: no price can have come in between.
        hub.setNeeds([.chain("AAPL", expiry: expiry), .quote(option)], for: .optionChain)
        hub.handle(.marketLineChanged(contractId: option.id, line: .quote, hasLine: false))
        #expect(hub.quote(option).value == nil)
        #expect(leg()?.standstill == QuoteStanding(since: since, reason: .noLine))
        hub.handle(.marketLineChanged(contractId: option.id, line: .quote, hasLine: true))
        #expect(leg()?.standstill == QuoteStanding(since: since, reason: .notYet))
        await hub.stop()
        await rig.end()
    }

    @Test("REH-X3: after an outage the order book is empty until its first row")
    @MainActor
    func bookOfBefore() async throws {
        let rig = try await BrokerRig.connected()
        let (hub, folder) = try await ShownAsItIsTests.hub(over: rig)
        defer { try? FileManager.default.removeItem(at: folder) }
        hub.setNeeds([.quote(Self.apple), .book(Self.apple, rows: 10)], for: .tradeBook)
        try await rig.until("the book is there") { hub.book(Self.apple).value?.bids.isEmpty == false }
        hub.handle(.connectionChanged(.reconnecting(lostAt: rig.clock.now, attempt: 1)))
        #expect(hub.book(Self.apple).value?.bids.isEmpty == false, "It stays to be read, with its mark.")
        hub.handle(.connectionChanged(await rig.broker.connectionState()))
        #expect(hub.book(Self.apple).value == nil)
        await hub.stop()
        await rig.end()
    }
}
