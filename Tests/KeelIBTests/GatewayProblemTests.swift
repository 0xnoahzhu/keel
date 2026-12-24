import Foundation
import Testing
import KeelDomain
import KeelIB
import KeelMock
import KeelTestSupport
import KeelWire

/// Why there is no connection, where the next attempt goes, and whether IB's answer is about what was asked (`H01`).
@Suite("H01: reasons, places and the right instrument", .timeLimit(.minutes(2)))
struct GatewayProblemTests {
    // MARK: - Reasons

    @Test("Each way an attempt fails has its reason, in the error and in the details", arguments: [
        (IBTransportError.connectionRefused("x"), GatewayProblem.refused), (.timedOut, .noAnswer), (.unknownName, .unknownName),
        (.noWay, .localNetwork), (.connectionClosed, .endedAtOnce), (.ioFailure("x"), .endedAtOnce)
    ])
    func transportFails(_ error: IBTransportError, _ problem: GatewayProblem) async throws {
        let rig = await BrokerRig()
        await rig.gateway.failConnections(with: error)
        await #expect(throws: BrokerError.gatewayProblem(problem)) { try await rig.broker.connect() }
        #expect(await rig.broker.gatewayInfo().problem == problem)
        await rig.gateway.failConnections(with: nil)
        try await rig.broker.connect()
        #expect(await rig.broker.gatewayInfo().problem == nil)
        await rig.end()
    }

    @Test("A Gateway that says nothing, and one that is too old")
    func silentAndOld() async throws {
        let silent = await BrokerRig(configureClient: { $0.handshakeTimeoutSeconds = 10 })
        await silent.gateway.setWelcome(.mute)
        await #expect(throws: BrokerError.gatewayProblem(.noAnswer)) { try await silent.broker.connect() }
        await silent.end()
        let old = await BrokerRig(configureClient: { $0.minServerVersion = 229; $0.maxServerVersion = 230 })
        await #expect(throws: BrokerError.self) { try await old.broker.connect() }
        #expect(await old.broker.gatewayInfo().problem != nil)
        await old.end()
    }

    @Test("A session that ends by itself says why while Keel tries again, and a new connection clears it")
    func endsByItself() async throws {
        let rig = try await BrokerRig.connected()
        await rig.gateway.failConnections(with: .connectionRefused("x"))
        let start = await rig.log.count
        await rig.gateway.dropConnections()
        _ = try await rig.log.first(from: start) { if case .gatewayInfoUpdated(let info) = $0, info.problem == .refused { true } else { nil } }
        let said = await rig.log.since(start).compactMap { if case .gatewayInfoUpdated(let info) = $0 { info.problem } else { nil } }
        #expect(!said.contains(.endedAtOnce), "It had stood: nobody has to look at the settings of the API for that.")
        await rig.gateway.failConnections(with: nil)
        try await rig.until("Keel is back") { await rig.broker.connectionState().isConnected }
        #expect(await rig.broker.gatewayInfo().problem == nil)
        await rig.end()
    }

    @Test("A client number that is taken once for a moment, and one that stays taken: five attempts, a second apart")
    func clientNumber() async throws {
        let rig = await BrokerRig()
        await rig.gateway.setTakenClientIds([0])
        await #expect(throws: BrokerError.gatewayProblem(.clientNumberInUse)) { try await rig.broker.connect() }
        #expect(await rig.broker.gatewayInfo().problem == .clientNumberInUse)
        let attempts = await rig.gateway.requests
        #expect(attempts.count == 5)
        for (one, next) in zip(attempts, attempts.dropFirst()) { #expect(next.at.timeIntervalSince(one.at) >= 1) }
        for _ in 0..<20 {
            rig.clock.advance(seconds: 30)
            try? await Task.sleep(for: .milliseconds(4))
        }
        #expect(await rig.gateway.requests.count == 5, "Final: no attempt follows by itself.")

        let connecting = Task { try await rig.broker.connect() }
        try await rig.until("the first two attempts failed") { await rig.gateway.requests.count >= 7 }
        await rig.gateway.setTakenClientIds([])
        try await connecting.value
        #expect(await rig.broker.connectionState().isConnected)
        await rig.end()
    }

    @Test("After an outage the old client number is freed late: Keel goes on trying")
    func clientNumberAfterAnOutage() async throws {
        let rig = try await BrokerRig.connected()
        await rig.gateway.setTakenClientIds([0])
        let start = await rig.gateway.requests.count
        await rig.gateway.dropConnections()
        try await rig.until("it has tried seven times") { await rig.gateway.requests.count >= start + 7 }
        #expect(await rig.broker.gatewayInfo().problem == .clientNumberInUse)
        await rig.gateway.setTakenClientIds([])
        try await rig.until("Keel is back") { await rig.broker.connectionState().isConnected }
        await rig.end()
    }

    // MARK: - The place

    @Test("Another place counts from the next attempt on, with its client number, and only without a connection")
    func anotherPlace() async throws {
        let clock = TestClock(now: WireScenarioBuilder.paperDay().moment)
        let (one, two) = (MockGateway(WireScenarioBuilder.paperDay(), clock: clock, limits: .none), MockGateway(WireScenarioBuilder.paperDay(), clock: clock, limits: .none))
        await one.failConnections(with: .connectionRefused("x"))
        let client = IBClient(
            place: GatewayPlace(host: "one.test", port: 9, clientId: 41),
            transportTo: { try await ($0.host == "one.test" ? one : two).openTransport() }, configuration: MockGatewayRig.wideOpen(), clock: clock
        )
        let broker = IBBroker(client: client, configuration: IBBrokerConfiguration(host: "one.test", port: 9))
        await #expect(throws: BrokerError.gatewayProblem(.refused)) { try await broker.connect() }
        for bad in [GatewayPlace(host: "two.test", port: 9, clientId: 0), GatewayPlace(host: "", port: 9, clientId: 41), GatewayPlace(host: "two.test", port: 0, clientId: 41)] {
            await #expect(throws: BrokerError.self) { try await broker.use(bad) }
        }
        #expect(await broker.gatewayInfo().host == "one.test")
        try await broker.use(GatewayPlace(host: "two.test", port: 10, clientId: 42))
        try await broker.connect()
        #expect(await two.connectedClients == [42])
        let info = await broker.gatewayInfo()
        #expect(info.host == "two.test" && info.port == 10 && info.clientId == 42)
        await #expect(throws: BrokerError.self) { try await broker.use(GatewayPlace(host: "one.test", port: 9, clientId: 41)) }
        await broker.disconnect()
        await two.shutDown()
    }

    @Test("The client number 0 belongs to TWS: nothing is connected under it")
    func numberZero() async throws {
        let client = IBClient(
            place: GatewayPlace(host: "one.test", port: 9, clientId: 0),
            transportTo: { _ in
                Issue.record("Keel tried to connect")
                throw IBTransportError.notConnected
            }, configuration: IBClientConfiguration(), clock: TestClock()
        )
        await #expect(throws: IBClientError.unusablePlace) { try await client.connect() }
    }

    // MARK: - The right instrument

    @Test("A contract number of another instrument, or of none: Keel asks once more without it, and the order goes to what the person sees")
    func numberOfAnother() async throws {
        let rig = try await BrokerRig.connected()
        let scenario = await rig.gateway.market
        let amd = try #require(scenario.instrument("AMD"))
        let apple = try #require(scenario.instrument("AAPL"))
        let wrong = try Contract.stock("AAPL", conId: amd.id)
        let unknown = try Contract.stock("TSLA", conId: 987_654_321)
        let order = try await rig.broker.placeOrder(BrokerOrderRequest(contract: wrong, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 100))
        #expect(order.contract.symbol == "AAPL")
        #expect(await rig.gateway.requests(named: "PlaceOrderRequest").last?.group("contract")?.integer("conId") == apple.id)
        _ = try await rig.broker.previewOrder(BrokerOrderRequest(contract: unknown, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 100))
        #expect(await rig.gateway.requests(named: "PlaceOrderRequest").last?.group("contract")?.text("symbol") == "TSLA")
        await rig.end()
    }

    @Test("Who asks for a stock without a number does not get the answer to somebody else's wrong number")
    func askedAtTheSameTime() async throws {
        let rig = try await BrokerRig.connected()
        let wrong = try Contract.stock("TSLA", conId: 987_654_321)
        let right = try Contract.stock("TSLA")
        try await withThrowingTaskGroup(of: String.self) { group in
            for contract in [wrong, right, wrong, right] {
                group.addTask {
                    _ = try await rig.broker.previewOrder(BrokerOrderRequest(contract: contract, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 100))
                    return contract.symbol
                }
            }
            for try await symbol in group { #expect(symbol == "TSLA") }
        }
        await rig.end()
    }

    @Test("Something else without a number is no answer either")
    func stillSomethingElse() async throws {
        let rig = try await BrokerRig.connected()
        let before = await rig.gateway.requests(named: "PlaceOrderRequest").count
        let nothing = try Contract.stock("ZZZZ", conId: 265_598)
        await #expect(throws: BrokerError.unknownSymbol("ZZZZ")) {
            _ = try await rig.broker.placeOrder(BrokerOrderRequest(contract: nothing, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 100))
        }
        #expect(await rig.gateway.requests(named: "PlaceOrderRequest").count == before)
        await rig.end()
    }

    @Test("What is compared: kind, symbol, and of an option expiry, strike and right")
    func comparison() {
        func option(_ expiry: String, _ strike: Double, _ right: String, _ symbol: String = "NVDA") -> IBWireContract {
            IBWireContract(symbol: symbol, secType: "OPT", lastTradeDateOrContractMonth: expiry, strike: strike, right: right, exchange: "SMART", currency: "USD")
        }
        let wanted = option("20261218", 180, "C")
        #expect(IBBroker.isAnswer(option("20261218 16:00 US/Eastern", 180, "CALL"), to: wanted))
        for other in [option("20270115", 180, "C"), option("20261218", 185, "C"), option("20261218", 180, "P"), option("20261218", 180, "C", "AMD"),
                      IBWireContract(symbol: "NVDA", secType: "STK", exchange: "SMART", currency: "USD")] {
            #expect(!IBBroker.isAnswer(other, to: wanted))
        }
        let berkshire = IBWireContract(symbol: "BRK.B", secType: "STK", exchange: "SMART", currency: "USD")
        #expect(IBBroker.isAnswer(IBWireContract(symbol: "BRK B", secType: "STK", exchange: "NYSE", currency: "USD"), to: berkshire))
    }

    // MARK: - Delayed prices

    @Test("10089 asks for delayed prices as 10168 does; when they come nobody is told of a fault")
    func delayedPrices() async throws {
        let rig = try await BrokerRig.connected()
        await rig.gateway.setAccess("KO", .delayed)
        await rig.gateway.refuseNext("MarketDataRequest", code: 10_089, text: "Requested market data requires additional subscription for API.")
        let start = await rig.log.count
        await rig.broker.subscribeQuotes([try .stock("KO")])
        let quote: Quote = try await rig.log.first(from: start) {
            if case .quoteUpdated(_, let quote) = $0, quote.symbol == "KO", quote.feedKind == .delayed, quote.last != nil { quote } else { nil }
        }
        #expect((quote.last ?? 0) > 0)
        rig.clock.advance(seconds: 20)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(await !rig.log.since(start).contains { if case .brokerNotice(10_089, _, _) = $0 { true } else { false } })
        await rig.end()
    }

    @Test("10089 again, and no delayed price behind it: the person is told why")
    func noDelayedPrices() async throws {
        let rig = try await BrokerRig.connected()
        let text = "Requested market data requires additional subscription for API."
        for _ in 0..<2 { await rig.gateway.refuseNext("MarketDataRequest", code: 10_089, text: text) }
        let start = await rig.log.count
        await rig.broker.subscribeQuotes([try .stock("KO")])
        let told: String = try await rig.log.first(from: start) { if case .brokerNotice(10_089, let message, _) = $0 { message } else { nil } }
        #expect(told == text)
        #expect(await rig.gateway.requests(named: "MarketDataTypeRequest").last?.integer("marketDataType") == 3)
        await rig.end()
    }

    @Test("10089, and then nothing at all: the person is told why, once")
    func silenceAfterRefusal() async throws {
        let rig = try await BrokerRig.connected()
        // Neither the first question for the line nor the one for delayed prices is answered; the test refuses the first itself.
        for _ in 0..<2 { await rig.gateway.interruptNext("MarketDataRequest", .silence) }
        func notices(_ events: [BrokerEvent]) -> Int { events.count { if case .brokerNotice(10_089, _, _) = $0 { true } else { false } } }
        let start = await rig.log.count
        let before = await rig.gateway.requests(named: "MarketDataRequest").count
        await rig.broker.subscribeQuotes([try .stock("KO")])
        try await rig.until("the line is asked for") { await rig.gateway.requests(named: "MarketDataRequest").count > before }
        let line = try #require(await rig.gateway.requests(named: "MarketDataRequest").last?.integer("reqId"))
        await rig.gateway.notify(10_089, "x", id: line)
        try await rig.until("it was told") { await notices(rig.log.since(start)) > 0 }
        rig.clock.advance(seconds: 60)
        try? await Task.sleep(for: .milliseconds(20))
        #expect(await notices(rig.log.since(start)) == 1)
        await rig.end()
    }
}
