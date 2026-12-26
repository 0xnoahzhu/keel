import Foundation
import Testing
@testable import KeelCore
import KeelDomain
import KeelStorage
@testable import KeelIB
@testable import KeelMock
import KeelWire

/// What comes from the Gateway is shown as what it is: `docs/dev/reviews/READ-1.md`, the findings IN, OUT-3, OUT-8 and OUT-X4.
@Suite("A73: what comes from the Gateway is shown as what it is", .timeLimit(.minutes(2)))
struct ShownAsItIsTests {
    static let apple = BrokerRig.apple
    static let nvidia = try! Contract.stock("NVDA")

    static func lastQuote(_ rig: BrokerRig, _ contract: Contract, since start: Int = 0) async -> Quote? {
        await rig.log.since(start).compactMap { event -> Quote? in
            if case .quoteUpdated(contract.id, let quote) = event { quote } else { nil }
        }.last
    }

    static func lastBook(_ rig: BrokerRig, _ contract: Contract, since start: Int = 0) async -> OrderBookSnapshot? {
        await rig.log.since(start).compactMap { event -> OrderBookSnapshot? in
            if case .depthUpdated(contract.id, let book) = event { book } else { nil }
        }.last
    }

    static func refusals(_ rig: BrokerRig, _ contract: Contract, _ line: MarketLineKind, since start: Int = 0) async -> [String?] {
        await rig.log.since(start).compactMap { event -> String?? in
            if case .marketLineRefused(contract.id, line, _, let message) = event { .some(message) } else { nil }
        }
    }

    /// The number of the standing quote line of a symbol that was asked for last.
    static func quoteNumber(_ rig: BrokerRig, _ symbol: String) async throws -> Int {
        try #require(await rig.gateway.requests(named: "MarketDataRequest").last {
            !$0.flag("snapshot") && $0.group("contract")?.text("symbol") == symbol
        }?.integer("reqId"))
    }

    static func price(_ reqId: Int, _ tick: Int, _ price: Double, size: Decimal) -> WireMessage {
        WireMessage("TickPrice", ["reqId": reqId, "tickType": tick, "price": price, "size": size, "attrMask": 0])
    }

    /// The hub of the app over the broker of `rig`.
    @MainActor
    static func hub(over rig: BrokerRig) async throws -> (hub: MarketHub, folder: URL) {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-shown")
        let hub = MarketHub(broker: rig.broker, clock: rig.clock, diskStore: try DiskStore(rootDirectory: folder))
        await hub.start()
        return (hub, folder)
    }

    // MARK: - Prices

    @Test("IN-11: a price of 0 with size 0 is no price, whatever the tick; a bid of 0 with a size is one")
    func zeroIsNoPrice() {
        func tick(_ kind: IBTickType, _ price: Double, _ size: Decimal) -> IBTickPriceEvent {
            IBTickPriceEvent(reqId: 1, tickType: kind.rawValue, rawPrice: price, size: size)
        }
        var line = IBLiveQuoteSnapshot()
        for kind in [IBTickType.bid, .ask, .last, .open, .high, .low, .close, .lastRthTrade, .markPrice] { line.applyTickPrice(tick(kind, 0, 0)) }
        #expect(line.bid == nil && line.ask == nil && line.last == nil && line.open == nil && line.high == nil && line.low == nil)
        #expect(line.close == nil && line.regularSessionClose == nil && line.markPrice == nil)
        line.applyTickPrice(tick(.bid, 0, 40))
        #expect(line.bid == 0 && line.bidSize == 40)
        line.applyTickPrice(tick(.last, 1.25, 1))
        line.applyTickPrice(tick(.last, 0, 0))
        #expect(line.last == 1.25, "No news about the last price is no price of 0.")

        var once = IBBroker.OptionSnapshot()
        for kind in [IBTickType.bid, .ask, .last, .close] { once.apply(.tickPrice(tick(kind, 0, 0))) }
        #expect(once.bid == nil && once.ask == nil && once.last == nil && once.close == nil && once.midpoint == nil)
        once.apply(.tickPrice(tick(.bid, 0, 12)))
        #expect(once.bid == 0)
    }

    @Test("IN-4: a broken farm of prices stops every quote, the next price makes it live again; an inactive farm stops nothing")
    func brokenFarm() async throws {
        let rig = try await BrokerRig.connected()
        await rig.broker.subscribeQuotes([Self.apple])
        try await rig.until("Apple is live") { await Self.lastQuote(rig, Self.apple).map { $0.last != nil && !$0.feedKind.isFrozen } ?? false }
        await rig.gateway.notify(2108, "Market data farm connection is inactive but should be available upon demand.usfarm")
        await rig.gateway.notify(2105, "HMDS data farm connection is broken:ushmds")
        try await rig.until("both are known") {
            let farms = await rig.broker.gatewayInfo().farms
            return farms.contains { $0.name == "ushmds" && $0.connectivity == .broken } && farms.contains { $0.name == "usfarm" && $0.connectivity == .inactive }
        }
        #expect(await Self.lastQuote(rig, Self.apple)?.feedKind == .live)

        await rig.gateway.notify(2103, "Market data farm connection is broken:usfarm")
        try await rig.until("the price stands") { await Self.lastQuote(rig, Self.apple)?.feedKind == .frozen }
        #expect(await Self.lastQuote(rig, Self.apple)?.last == 221.26, "It stays readable.")
        await rig.gateway.notify(2104, "Market data farm connection is OK:usfarm")
        try await rig.until("the farm is back") { await rig.broker.gatewayInfo().farms.contains { $0.name == "usfarm" && $0.connectivity == .connected } }
        #expect(await Self.lastQuote(rig, Self.apple)?.feedKind == .frozen, "Nothing has come over the line yet.")
        await rig.gateway.trade("AAPL", price: 221.50)
        try await rig.until("it is live again") { await Self.lastQuote(rig, Self.apple).map { $0.last == 221.50 && $0.feedKind == .live } ?? false }
        await rig.end()
    }

    // MARK: - Refusals

    @Test("IN-5: the reason why a line gives no price stands beside the instrument, until a price comes")
    @MainActor
    func refusedQuote() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        let id = try #require(scenario.instrument("AAPL")?.id)
        scenario.instruments[id]?.access = .none
        let rig = try await BrokerRig.connected(scenario)
        let (hub, folder) = try await Self.hub(over: rig)
        defer { try? FileManager.default.removeItem(at: folder) }
        hub.setNeeds([.quote(Self.apple)], for: .watchlist)
        try await rig.until("the reason is there") {
            if case .refused(.gatewayError(354, let message)) = hub.quote(Self.apple) { message.contains("not subscribed") } else { false }
        }
        await rig.gateway.setAccess("AAPL", .live)
        let number = try await Self.quoteNumber(rig, "AAPL")
        await rig.gateway.say(Self.price(number, 4, 221.30, size: 100))
        try await rig.until("the price is there") { hub.quote(Self.apple).value?.last == 221.30 }
        #expect(hub.quoteRefusal(contractId: Self.apple.id) == nil)
        await hub.stop()
        await rig.end()
    }

    @Test("IN-5 and IN-X1: a symbol that IBKR does not know says so in the sentence that Keel has in both languages")
    @MainActor
    func unknownSymbol() async throws {
        let rig = try await BrokerRig.connected()
        let (hub, folder) = try await Self.hub(over: rig)
        defer { try? FileManager.default.removeItem(at: folder) }
        let nobody = try Contract.stock("ZZTA")
        hub.setNeeds([.quote(nobody)], for: .watchlist)
        try await rig.until("the reason is there") { hub.quote(nobody).error == .unknownSymbol("ZZTA") }
        await hub.stop()
        await rig.end()
    }

    @Test("IN-5: a quote for which no line is free says so, until it gets one")
    @MainActor
    func noFreeLine() async throws {
        let rig = try await BrokerRig.connected()
        let (hub, folder) = try await Self.hub(over: rig)
        defer { try? FileManager.default.removeItem(at: folder) }
        await rig.gateway.refuseNext("MarketDataRequest", code: 101, text: "Max number of tickers has been reached")
        hub.setNeeds([.quote(Self.apple)], for: .watchlist)
        try await rig.until("the reason is there") {
            guard case .refused(let error) = hub.quote(Self.apple) else { return false }
            return Localizer.english.refusalSentence(error, now: rig.clock.now).contains("No market data line is free")
        }
        try await rig.until("the price is there") { hub.quote(Self.apple).value?.last != nil }
        await hub.stop()
        await rig.end()
    }

    @Test("IN-X5: 10186 asks for delayed prices like 10168, once")
    func delayedAfter10186() async throws {
        let rig = try await BrokerRig.connected()
        await rig.gateway.refuseNext("MarketDataRequest", code: 10_186, text: "Requested market data is not subscribed. Delayed market data is not enabled.")
        await rig.broker.subscribeQuotes([Self.apple])
        try await rig.until("prices come") { await Self.lastQuote(rig, Self.apple)?.last != nil }
        #expect(await rig.gateway.requests(named: "MarketDataTypeRequest").count == 1)
        #expect(await rig.gateway.requests(named: "MarketDataRequest").count == 2)
        await rig.end()
    }

    @Test("IN-X1: a quote, a book and a tape whose contract was not looked up at once open by themselves a little later")
    func lookupLater() async throws {
        let rig = try await BrokerRig.connected()
        let amazon = try Contract.stock("AMZN")
        // One that nobody holds or has an order for: the others were described at the start.
        func asked() async -> Int {
            await rig.gateway.requests(named: "ContractDataRequest").count { $0.group("contract")?.text("symbol") == "AMZN" }
        }
        #expect(await asked() == 0)
        for _ in 0..<3 { await rig.gateway.refuseNext("ContractDataRequest", code: 321, text: "Error validating request.") }
        await rig.broker.subscribeQuotes([amazon])
        await rig.broker.subscribeDepth(amazon, rows: 5)
        await rig.broker.subscribeTimeAndSales(amazon)
        try await rig.until("the price came") { await Self.lastQuote(rig, amazon)?.last != nil }
        try await rig.until("the book came") { await Self.lastBook(rig, amazon)?.bids.isEmpty == false }
        try await rig.until("the tape is open") { await rig.client.currentDataBudget().tickByTickStreamsUsed == 1 }
        #expect(await asked() >= 2)
        for contract in [amazon] {
            await rig.broker.unsubscribeQuotes([contract])
            await rig.broker.unsubscribeDepth(contract)
            await rig.broker.unsubscribeTimeAndSales(contract)
        }
        #expect(await rig.client.currentDataBudget().marketDataLinesUsed == 0)
        await rig.end()
    }

    @Test("IN-X2: a refused tape says why, is not asked for in a loop, and is asked for again when it is opened anew")
    @MainActor
    func refusedTape() async throws {
        let rig = try await BrokerRig.connected()
        let (hub, folder) = try await Self.hub(over: rig)
        defer { try? FileManager.default.removeItem(at: folder) }
        await rig.gateway.refuseNext("TickByTickRequest", code: 10_189, text: "Failed to request tick-by-tick data.No market data permissions for ISLAND STK")
        hub.setNeeds([.trades(Self.apple)], for: .tradeChart)
        try await rig.until("the reason is there") {
            if case .refused(.gatewayError(10_189, let message)) = hub.trades(Self.apple) { message.contains("No market data permissions") } else { false }
        }
        hub.setNeeds([.trades(Self.apple), .quote(Self.nvidia)], for: .tradeChart)
        try await rig.until("something else came") { hub.quote(Self.nvidia).value?.last != nil }
        #expect(await rig.gateway.requests(named: "TickByTickRequest").count == 1)
        guard case .refused = hub.trades(Self.apple) else { Issue.record("The reason has to stay."); return }

        hub.setNeeds([], for: .tradeChart)
        try await rig.until("nobody reads it") { await rig.client.currentDataBudget().marketDataLinesUsed == 0 }
        hub.setNeeds([.trades(Self.apple)], for: .tradeChart)
        try await rig.until("it is asked for again") { await rig.gateway.requests(named: "TickByTickRequest").count == 2 }
        try await rig.until("the reason is gone") { if case .refused = hub.trades(Self.apple) { false } else { true } }
        await hub.stop()
        await rig.end()
    }

    // MARK: - Books after an outage

    @Test("IN-7: after 1102 a book is whole again, and never built out of single changes")
    func bookAfterShortLoss() async throws {
        let rig = try await BrokerRig.connected()
        await rig.broker.subscribeDepth(Self.apple, rows: 10)
        // Row after row, ten on each side.
        try await rig.until("the book is whole") { (await Self.lastBook(rig, Self.apple)).map { $0.bids.count == 10 && $0.asks.count == 10 } ?? false }
        let whole = try #require(await Self.lastBook(rig, Self.apple))
        let old = try #require(await rig.gateway.requests(named: "MarketDepthRequest").last?.integer("reqId"))
        await rig.gateway.loseServer()
        try await rig.until("it is away") { await !rig.broker.connectionState().isConnected }
        let start = await rig.log.count
        await rig.gateway.restoreServer(keepingData: true)
        try await rig.until("it is back") { await rig.broker.connectionState().isConnected }
        try await rig.until("it was asked for anew") { await rig.gateway.requests(named: "MarketDepthRequest").count == 2 }
        try await rig.until("the book is whole again") { await Self.lastBook(rig, Self.apple, since: start)?.bids == whole.bids }
        #expect(await rig.gateway.requests(named: "CancelMarketDepth").compactMap { $0.integer("reqId") } == [old])
        #expect(await rig.client.currentDataBudget().depthLinesUsed == 1)
        await rig.end()
    }

    @Test("IN-7: a change of a row that is not there leaves the same request empty")
    func changeWithoutRowSameRequest() {
        var line: IBBroker.DepthLine? = IBBroker.DepthLine(contract: Self.apple, rows: 10)
        IBBroker.apply(IBMarketDepthRow(position: 7, operation: 1, side: 1, price: 100, size: 200), reqId: 1, to: &line)
        #expect(line?.bids.isEmpty == true)
        #expect(line?.lostBeginning == true)
        IBBroker.apply(IBMarketDepthRow(position: 0, operation: 0, side: 1, price: 100, size: 200), reqId: 1, to: &line)
        IBBroker.apply(IBMarketDepthRow(position: 0, operation: 1, side: 1, price: 101, size: 300), reqId: 1, to: &line)
        #expect(line?.bids.isEmpty == true)
    }

    @Test("IN-7: a newer request begins the book anew after an earlier request missed its beginning")
    func changeWithoutRowNewerRequest() {
        var line: IBBroker.DepthLine? = IBBroker.DepthLine(contract: Self.apple, rows: 10)
        IBBroker.apply(IBMarketDepthRow(position: 7, operation: 1, side: 1, price: 100, size: 200), reqId: 1, to: &line)
        #expect(line?.bids.isEmpty == true)
        #expect(line?.lostBeginning == true)
        IBBroker.apply(IBMarketDepthRow(position: 0, operation: 0, side: 1, price: 100, size: 200), reqId: 2, to: &line)
        IBBroker.apply(IBMarketDepthRow(position: 0, operation: 1, side: 1, price: 101, size: 300), reqId: 2, to: &line)
        // A late row from the older request changes nothing.
        IBBroker.apply(IBMarketDepthRow(position: 7, operation: 1, side: 1, price: 99, size: 50), reqId: 1, to: &line)
        #expect(line?.bids.map(\.price) == [101])
        #expect(line?.lostBeginning == false)
    }

    // MARK: - Options

    static func optionScenario() throws -> (scenario: WireScenario, expiry: String) {
        var scenario = WireScenarioBuilder.paperDay()
        let apple = try #require(scenario.instrument("AAPL"))
        let today = TradeDate(easternCalendarDateOf: scenario.moment).yyyymmdd
        let chain = try #require(scenario.chains.first { $0.underlying == apple.id })
        let expiry = try #require(chain.expirations.filter { $0 > today }.dropFirst(3).first)
        scenario.listEveryDollar(of: "AAPL", on: expiry, 180...262)
        return (scenario, expiry)
    }

    @Test("IN-X4: the volatility of an option is its own, never that of its stock")
    func volatilityOfOption() async throws {
        let (scenario, expiry) = try Self.optionScenario()
        let rig = try await BrokerRig.connected(scenario)
        let option = try Contract.option(underlying: "AAPL", expiry: expiry, strike: 221, right: .call)
        await rig.broker.subscribeQuotes([option])
        try await rig.until("the option is live") { await Self.lastQuote(rig, option)?.bid != nil }
        let request = try #require(await rig.gateway.requests(named: "MarketDataRequest").last)
        #expect(!request.text("genericTickList").split(separator: ",").contains("106"))
        try await rig.until("its model came") { await Self.lastQuote(rig, option)?.greeks?.impliedVolatility != nil }
        let own = try #require(await Self.lastQuote(rig, option)?.greeks?.impliedVolatility)
        let number = try #require(request.integer("reqId"))
        await rig.gateway.say(WireMessage("TickGeneric", ["reqId": number, "tickType": 24, "value": 0.99]))
        await rig.gateway.say(Self.price(number, 4, 7.77, size: 1))
        try await rig.until("both came") { await Self.lastQuote(rig, option)?.last == 7.77 }
        #expect(await Self.lastQuote(rig, option)?.optionImpliedVolatility == own)
        await rig.end()
    }

    @Test("IN-2 and IN-3: a row of the chain is live, or it says since when it stands; a bid that is gone is a dash")
    @MainActor
    func chainTellsItsAge() async throws {
        let (scenario, expiry) = try Self.optionScenario()
        let rig = try await BrokerRig.connected(scenario, budget: IBMarketDataBudgetConfiguration(softMarketDataLinesLimit: 4, hardMarketDataLinesLimit: 100))
        let (hub, folder) = try await Self.hub(over: rig)
        defer { try? FileManager.default.removeItem(at: folder) }
        let options = try (212...231).map { try Contract.option(underlying: "AAPL", expiry: expiry, strike: Double($0), right: .call) }
        hub.setNeeds([.chain("AAPL", expiry: expiry)], for: .optionChain)
        try await rig.until("the chain is there") { hub.chain("AAPL", expiry: expiry).isReady }
        #expect(hub.chain("AAPL", expiry: expiry).value?.chain.quote(strike: 221, right: .call)?.standingSince != nil, "Asked for once.")

        hub.setNeeds(Set([.chain("AAPL", expiry: expiry)] + options.map { .quote($0) }), for: .optionChain)
        func leg(_ option: Contract) -> OptionChainQuote? {
            hub.chain("AAPL", expiry: expiry).value?.chain.quote(strike: option.option?.strike ?? 0, right: .call)
        }
        func live() -> [Contract] { options.filter { hub.quote($0).value.map { !$0.feedKind.isFrozen && !$0.awaitsPrices } ?? false } }
        try await rig.until("four have a line") { live().count == 4 }
        await hub.linesAnswered()
        try await rig.until("every row is current or says that it is not") {
            let current = Set(live().map(\.id))
            return current.count == 4 && options.allSatisfy { (leg($0)?.standingSince == nil) == current.contains($0.id) }
        }

        let option = try #require(live().first)
        #expect(leg(option)?.bid != nil && leg(option)?.mid != nil)
        let strike = try #require(option.option?.strike)
        let conId = try #require(scenario.option("AAPL", expiry, strike, isCall: true)?.id)
        // The line of an option whose number is not known yet is asked for by its description (A113).
        let number = try #require(await rig.gateway.requests(named: "MarketDataRequest").last {
            guard !$0.flag("snapshot"), let wire = $0.group("contract") else { return false }
            return wire.integer("conId") == conId || Double(wire.text("strike")) == strike && wire.text("right").hasPrefix("C")
        }?.integer("reqId"))
        await rig.gateway.say(Self.price(number, 1, -1, size: 0))
        try await rig.until("the bid is a dash") { leg(option).map { $0.bid == nil && $0.mid == nil && $0.ask != nil } ?? false }

        // Whoever leaves the chain leaves its rows with their age.
        hub.setNeeds([.chain("AAPL", expiry: expiry)], for: .optionChain)
        try await rig.until("nobody follows them") { options.allSatisfy { leg($0)?.standingSince != nil } }
        await hub.stop()
        await rig.end()
    }

    @Test("OUT-3: two chains that ask at once never have more one-time quotes open than one")
    func oneGateForSnapshots() async throws {
        let (scenario, expiry) = try Self.optionScenario()
        let rig = try await BrokerRig.connected(scenario, configure: { $0.quotesAtOnce = 6 })
        let options = try (206...235).map { try Contract.option(underlying: "AAPL", expiry: expiry, strike: Double($0), right: .call) }
        let watch = Task { () -> Int in
            var most = 0
            while !Task.isCancelled {
                most = max(most, await rig.broker.snapshotsRunning)
                try? await Task.sleep(for: .milliseconds(1))
            }
            return most
        }
        let quotes = await withTaskGroup(of: IBBroker.OptionSnapshot.self) { group in
            for contract in options + options { group.addTask { await rig.broker.snapshot(of: contract) } }
            return await group.reduce(into: []) { $0.append($1) }
        }
        watch.cancel()
        let most = await watch.value
        #expect(most > 1 && most <= 6)
        #expect(quotes.count == 60 && quotes.allSatisfy { $0.ask != nil })
        #expect(await rig.broker.snapshotsRunning == 0)
        try await rig.until("every place came back") { await rig.broker.snapshotsHeld.isEmpty }
        await rig.end()
    }

    @Test("OUT-3: a one-time quote that nobody waits for any more is not asked, and holds no line; nor does one of a lost connection")
    func placesComeBack() async throws {
        let (scenario, expiry) = try Self.optionScenario()
        let rig = try await BrokerRig.connected(scenario)
        let option = try Contract.option(underlying: "AAPL", expiry: expiry, strike: 221, right: .call)
        func asked() async -> Int { await rig.gateway.requests(named: "MarketDataRequest").count { $0.flag("snapshot") } }
        let given = Task {
            while !Task.isCancelled { await Task.yield() }
            return await rig.broker.snapshot(of: option)
        }
        given.cancel()
        #expect(await given.value.ask == nil)
        #expect(await rig.broker.snapshotsHeld.isEmpty)
        #expect(await asked() == 0)

        await rig.broker.holdSnapshotPlace(-7)
        #expect(await rig.broker.snapshotsHeld == [-7])
        await rig.gateway.dropConnections()
        try await rig.until("the lines are free") { await rig.broker.snapshotsHeld.isEmpty }
        await rig.end()
    }
}

private extension IBBroker {
    /// As if a quote had been asked for a moment ago, and the Gateway had not said that it is over.
    func holdSnapshotPlace(_ reqId: Int32) { snapshotsHeld.insert(reqId) }
}
