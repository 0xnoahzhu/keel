import Foundation
import Testing
import KeelDomain
import KeelIB
@testable import KeelMock
import KeelTestSupport
import KeelWire

/// The whole client against the whole mock gateway: framing, codec, session and the faults of a connection.
@Suite("T12: sessions between IBClient and the mock gateway", .timeLimit(.minutes(1)))
struct MockGatewaySessionTests {
    static let apple = IBWireContract(conId: 265_598, symbol: "AAPL")
    static let target = IBSubscriptionTarget(wireContract: apple, contractId: "stock:AAPL")

    // MARK: - Handshake

    @Test("A handshake at the versions Keel accepts", arguments: [221, 224, 228])
    func handshake(version: Int) async throws {
        let rig = await MockGatewayRig(serverVersion: version)
        let session = try await rig.client.connect()
        #expect(session.serverVersion == IBServerVersion(rawValue: version))
        #expect(session.managedAccounts == ["DU0000000"])
        #expect(session.accountMode == .paper)
        #expect(session.nextValidOrderId == 5_000)
        #expect(!session.usedManagedAccountsFallback)
        // The time comes with the long name of a zone, as on the real Gateway.
        #expect(session.connectionTime == "20261204 13:52:00 Eastern Standard Time")

        let start = try #require(await rig.gateway.waitForRequest("StartApiRequest"))
        #expect(start.integer("clientId") == 0)

        // Everything a Gateway says by itself: the client's own orders and their end, then the farms, 2119 in front of 2104.
        _ = try await rig.heard()
        let whole = try await rig.log.events(from: 0) { if case .currentTimeInMillis = $0 { true } else { false } }
        #expect(whole.openOrders.map(\.orderId) == [4_021, 4_188, 4_102, 4_191])
        #expect(whole.statuses.map(\.status) == ["PreSubmitted", "Submitted", "Submitted", "Submitted"])
        #expect(whole.contains(.openOrdersEnd))
        #expect(whole.errors.map(\.errorCode) == [2_119, 2_104, 2_104, 2_104, 2_107, 2_106, 2_158])
        #expect(await rig.gateway.connectedClients == [0])
        await rig.end()
    }

    @Test("The accounts may come late, or only on request")
    func lateAccounts() async throws {
        let late = await MockGatewayRig()
        await late.gateway.setWelcome(.accountsLast)
        #expect(try await late.client.connect().managedAccounts == ["DU0000000"])
        await late.end()

        let asked = await MockGatewayRig()
        await asked.gateway.setWelcome(.accountsOnRequest)
        async let connecting = asked.client.connect()
        // The client waits two seconds for the accounts, then asks.
        try await asked.sleepers(2)
        #expect(await asked.gateway.requests(named: "ManagedAccountsRequest").isEmpty)
        asked.clock.advance(seconds: 2)
        #expect(try await connecting.usedManagedAccountsFallback)
        _ = try await asked.log.first { $0 == .managedAccountsUpdated(["DU0000000"]) }
        await asked.end()
    }

    @Test("A Gateway that says nothing after its version runs into the client's timeout")
    func silentGateway() async throws {
        let rig = await MockGatewayRig()
        await rig.gateway.setWelcome(.silent)
        let connecting = Task { try await rig.client.connect() }
        await rig.gateway.waitForRequest("StartApiRequest")
        try await rig.sleepers()
        rig.clock.advance(seconds: 10)
        await #expect(throws: IBClientError.handshakeTimedOut) { try await connecting.value }
        await rig.end()
    }

    @Test("A Gateway older than the client's range")
    func oldGateway() async throws {
        let rig = await MockGatewayRig(serverVersion: 210)
        await #expect(throws: (any Error).self) { try await rig.client.connect() }
        #expect(await rig.gateway.requests.isEmpty)
        await rig.end()
    }

    @Test("A client number that is in use: 326 and the end")
    func clientIdInUse() async throws {
        let rig = await MockGatewayRig()
        await rig.gateway.setTakenClientIds([0])
        // The refusal comes at once, often before `connect()` has begun to wait: its reason must reach the caller either way.
        for _ in 0..<20 {
            let error = await #expect(throws: IBClientError.self) { try await rig.client.connect() }
            guard case .classifiedGatewayError(let refusal)? = error else {
                Issue.record("326 came out as \(String(describing: error))")
                break
            }
            #expect(refusal.code == 326)
            #expect(refusal.category == .clientIdInUse)
        }

        // Another client that is really there takes the number just the same.
        await rig.gateway.setTakenClientIds([])
        let first = IBClient(transportFactory: rig.gateway.transportFactory, configuration: MockGatewayRig.wideOpen(clientId: 0), clock: rig.clock)
        _ = try await first.connect()
        await #expect(throws: (any Error).self) { try await rig.client.connect() }
        #expect(await rig.gateway.connectedClients == [0])
        await first.disconnect()
        await rig.end()
    }

    @Test("Connecting again after a session that was ended, and after one that failed")
    func connectAgain() async throws {
        let rig = await MockGatewayRig()
        for _ in 0..<3 {
            #expect(try await rig.client.connect().managedAccounts == ["DU0000000"])
            #expect(await rig.gateway.connectedClients == [0])
            await rig.client.disconnect()
        }
        await rig.gateway.setTakenClientIds([0])
        await #expect(throws: IBClientError.self) { try await rig.client.connect() }
        await rig.gateway.setTakenClientIds([])
        #expect(try await rig.client.connect().nextValidOrderId == 5_000)
        await rig.end()
    }

    // MARK: - The byte stream

    /// Everything of a session in frames cut in two, with every byte of the longest frame as the place of the cut once. A length
    /// read from half of its four bytes, or a payload taken for complete too early, fails here.
    @Test("Frames cut in two at every position")
    func cutFrames() async throws {
        for place in 1...60 {
            // The reply to the greeting has 57 bytes; the number and the accounts are shorter.
            let rig = await MockGatewayRig()
            await rig.gateway.setSlicing(.cut(place))
            #expect(try await rig.client.connect().managedAccounts == ["DU0000000"])
            await rig.end()
        }
        let rig = await MockGatewayRig()
        try await rig.client.connect()
        let expected = try await rig.client.fetchContractDetails(Self.apple)
        let longest = await rig.gateway.longestFrame
        #expect(longest > 500)
        for place in 1..<longest {
            await rig.gateway.setSlicing(.cut(place))
            let details = try await rig.client.fetchContractDetails(Self.apple)
            guard details.map(\.contractDetails) == expected.map(\.contractDetails) else {
                Issue.record("A frame cut after byte \(place) came out differently")
                break
            }
        }
        await rig.end()
    }

    @Test("Reads of one to seven bytes, and everything in one read", arguments: [
        MockGateway.Slicing.pieces(1), .pieces(2), .pieces(3), .pieces(5), .pieces(7), .joined
    ])
    func slicedReads(slicing: MockGateway.Slicing) async throws {
        let rig = await MockGatewayRig()
        await rig.gateway.setSlicing(slicing)
        try await rig.client.connect()
        let heard = try await rig.heard { try await rig.client.subscribePositions() }
        #expect(heard.positions.count == 8)
        #expect(heard.contains(.positionEnd))
        await rig.end()
    }

    @Test("What the client writes in pieces of one byte")
    func slicedWrites() async throws {
        let rig = await MockGatewayRig()
        let transport = try await rig.gateway.openTransport()
        transport.setMaxWriteChunkSize(1)
        let client = IBClient(transport: transport, configuration: MockGatewayRig.wideOpen(), clock: rig.clock)
        _ = try await client.connect()
        #expect(try await client.fetchContractDetails(Self.apple).first?.contractDetails.longName == "APPLE INC")
        await client.disconnect()
        await rig.end()
    }

    @Test("A frame with an impossible length ends the session")
    func brokenFrame() async throws {
        let rig = await MockGatewayRig()
        try await rig.client.connect()
        await rig.gateway.sendBrokenFrame()
        let ended = try await rig.log.first { event in
            if case .sessionStateChanged(.disconnected(.transportFailed)) = event { return true }
            return false
        }
        guard case .sessionStateChanged(.disconnected(.transportFailed(let reason))) = ended else { return }
        #expect(reason.contains("frameTooLarge"))
        await rig.end()
    }

    // MARK: - The text protocol

    /// At server version 200 every message is text: the hours, quotes and history of the first probe came this way.
    @Test("A session in the text protocol at server version 200")
    func textProtocol() async throws {
        let rig = await MockGatewayRig(WireScenarioBuilder.recordedNight(), serverVersion: 200, configuration: MockGatewayRig.textOnly())
        let session = try await rig.client.connect()
        #expect(session.serverVersion == IBServerVersion(rawValue: 200))
        #expect(session.managedAccounts == ["DU0000000"])

        let details = try #require(try await rig.client.fetchContractDetails(Self.apple).first)
        #expect(details.contract.conId == 265_598)
        #expect(details.contract.primaryExch == "NASDAQ")
        #expect(details.contractDetails.tradingHours?.hasPrefix("20261221:2100-20261222:2000;") == true)
        #expect(details.contractDetails.marketRuleIds?.hasPrefix("4563,4563") == true)

        let quotes = try await rig.heard {
            try await rig.client.subscribeMarketData(target: Self.target, genericTickList: "165,233")
            try await rig.client.subscribeMarketDepth(target: Self.target, numRows: 3)
        }
        let quote = try #require(await rig.client.quoteSnapshot(for: Self.target))
        #expect(quote.last == 221.26)
        #expect(quote.bid == 221.25)
        #expect(quote.averageVolume == 54_200_000)
        #expect(quotes.count { if case .marketDepth(let event) = $0 { event.isLevel2 } else { false } } == 6)

        let bars = try await rig.heard {
            try await rig.client.send(.reqHistoricalData(IBHistoricalDataRequest(
                reqId: 77, contract: Self.apple, barSizeSetting: "5 mins", duration: "1 D"
            )))
        }
        let history = try #require(bars.compactMap { if case .historicalData(let event) = $0 { event } else { nil } }.first)
        #expect(history.bars.first?.date == "20261221 21:00:00 US/Eastern")
        #expect(history.bars.last?.close == 221.26)
        #expect(history.bars.count == 64)

        let account = try await rig.heard { try await rig.client.subscribePositions() }
        #expect(account.positions.map(\.contract.symbol) == ["TSLA"])
        #expect(account.positions.first?.avgCost == 370.538_703)

        await #expect(throws: IBClientError.self) { try await rig.client.fetchContractDetails(IBWireContract(symbol: "NOSUCH")) }
        await rig.end()
    }

    @Test("The mock's own table of the protocol has no contradiction")
    func dictionary() {
        #expect(WireDictionary.tableFaults == [])
        #expect(WireDictionary.requestNames.count == 68)
        #expect(WireDictionary.eventNames.count == 72)
    }

    /// The mock is only worth something when it does not simply agree with whatever the client writes.
    @Test("The mock notices what does not belong into a message")
    func strangeBytes() async throws {
        let rig = await MockGatewayRig()
        let transport = try await rig.gateway.openTransport()
        try transport.sendNow([Data("API\0".utf8) + Data([0, 0, 0, 9]) + Data("v221..228".utf8)])
        // START_API with a field number 9 that does not exist: 0x48 is field 9 as a number.
        let start: [UInt8] = [0, 0, 1, 15, 0x08, 0x05, 0x48, 0x01]
        try transport.sendNow([Data([0, 0, 0, UInt8(start.count)] + start)])
        await rig.gateway.waitForRequest("StartApiRequest")
        let faults = await rig.gateway.wireFaults
        #expect(faults.count == 1)
        #expect(faults.first?.contains("9") == true)
        transport.closeNow()
        await rig.client.disconnect()
        await rig.gateway.shutDown()
    }

    // MARK: - Outages

    @Test("1100, then 1101: the lines are gone and the client asks for them again")
    func outageWithLostData() async throws {
        let rig = await MockGatewayRig()
        try await rig.client.connect()
        _ = try await rig.heard {
            try await rig.client.subscribeMarketData(target: Self.target)
            try await rig.client.subscribeMarketDepth(target: Self.target, numRows: 5)
            try await rig.client.subscribePositions()
        }
        await rig.gateway.loseServer()
        _ = try await rig.log.first { if case .connectivityLost(1_100, _, _) = $0 { true } else { false } }
        #expect(await rig.client.state.isUpstreamHealthy == false)

        // While the servers are away the market says nothing.
        let quiet = await rig.log.count
        await rig.gateway.trade("AAPL", price: 222.00)
        #expect(await rig.log.count == quiet)

        rig.clock.advance(seconds: 20)
        await rig.gateway.restoreServer(keepingData: false)
        await rig.gateway.waitForRequest("MarketDataRequest", count: 2)
        await rig.gateway.waitForRequest("MarketDepthRequest", count: 2)
        await rig.gateway.waitForRequest("PositionsRequest", count: 2)
        let numbers = await rig.gateway.requests(named: "MarketDataRequest").compactMap { $0.integer("reqId") }
        #expect(numbers.count == 2 && numbers[0] != numbers[1])

        let heard = try await rig.heard { await rig.gateway.trade("AAPL", price: 222.40) }
        #expect(heard.contains { if case .tickPrice(let tick) = $0 { tick.reqId == Int32(numbers[1]) && tick.price == 222.40 } else { false } })
        #expect(await rig.client.quoteSnapshot(for: Self.target)?.last == 222.40)
        #expect(await rig.client.state.isUpstreamHealthy)
        await rig.end()
    }

    @Test("Asking for running candles again after 1101 can be held up by the pacing: the client is back all the same and goes on reading")
    func replayBesideReading() async throws {
        var configuration = MockGatewayRig.wideOpen()
        // One history request in ten minutes: the chart uses it up, and its line has to wait after the outage.
        configuration.pacing.maxLargerHistoryPer10Min = 1
        let rig = await MockGatewayRig(configuration: configuration)
        try await rig.client.connect()
        let key = IBLiveBarStreamKey(target: Self.target, barSizeSetting: "5 mins", duration: "1 D", useRTH: true, whatToShow: "TRADES")
        _ = try await rig.heard { _ = try await rig.client.subscribeLiveBars(streamKey: key) }
        await rig.gateway.loseServer()
        let start = await rig.log.count
        await rig.gateway.restoreServer(keepingData: false)
        _ = try await rig.log.first(from: start) { if case .connectivityRestored = $0 { true } else { false } }
        try await rig.sleepers(2)
        await rig.gateway.notify(2_104, "Market data farm connection is OK:usfarm")
        _ = try await rig.log.first(from: start) { if case .farmStatusUpdated = $0 { true } else { false } }
        #expect(await rig.gateway.requests(named: "HistoricalDataRequest").count == 1)

        rig.clock.advance(seconds: 601)
        await rig.gateway.waitForRequest("HistoricalDataRequest", count: 2)
        await rig.end()
    }

    @Test("A lost connection comes back while the ten minutes of the history are used up")
    func reconnectsWithoutHistory() async throws {
        var configuration = MockGatewayRig.wideOpen()
        configuration.pacing.maxLargerHistoryPer10Min = 1
        let rig = await MockGatewayRig(configuration: configuration)
        try await rig.client.connect()
        let key = IBLiveBarStreamKey(target: Self.target, barSizeSetting: "5 mins", duration: "1 D", useRTH: true, whatToShow: "TRADES")
        _ = try await rig.heard {
            _ = try await rig.client.subscribeLiveBars(streamKey: key)
            _ = try await rig.client.subscribeMarketData(target: Self.target)
        }
        await rig.gateway.dropConnections()
        _ = try await rig.log.first { if case .sessionStateChanged(.disconnected) = $0 { true } else { false } }
        // The clock stands still: this returns, or the test runs out of time.
        _ = try await rig.client.reconnect()
        await rig.gateway.waitForRequest("MarketDataRequest", count: 2)
        #expect(await rig.gateway.requests(named: "HistoricalDataRequest").count == 1)
        try await rig.sleepers(2)
        rig.clock.advance(seconds: 601)
        await rig.gateway.waitForRequest("HistoricalDataRequest", count: 2)
        await rig.end()
    }

    @Test("420 is a category of its own words: too fast, or a query that makes no sense")
    func fiveSecondBarErrors() {
        let fast = IBErrorClassifier.classify(id: 7, code: 420, message: "Invalid Real-time Query:Historical data request pacing violation")
        let wrong = IBErrorClassifier.classify(id: 7, code: 420, message: "Invalid Real-time Query:No market data permissions for ISLAND STK")
        #expect(fast.category == .historicalPacingViolation && wrong.category == .requestValidationError)
        #expect(!fast.isNonFailingNotice && !wrong.isNonFailingNotice)
    }

    @Test("1100, then 1102: the lines go on by themselves")
    func outageWithKeptData() async throws {
        let rig = await MockGatewayRig()
        try await rig.client.connect()
        _ = try await rig.heard { try await rig.client.subscribeMarketData(target: Self.target) }
        await rig.gateway.loseServer()
        await rig.gateway.restoreServer(keepingData: true)
        _ = try await rig.heard { await rig.gateway.trade("AAPL", price: 220.75) }
        #expect(await rig.client.quoteSnapshot(for: Self.target)?.last == 220.75)
        #expect(await rig.gateway.requests(named: "MarketDataRequest").count == 1)
        await rig.end()
    }

    @Test("A client that connects during an outage hears 2110, never 1100")
    func connectDuringOutage() async throws {
        let rig = await MockGatewayRig()
        await rig.gateway.loseServer()
        try await rig.client.connect()
        _ = try await rig.log.first { if case .connectivityLost(2_110, _, _) = $0 { true } else { false } }
        let codes = await rig.log.all.compactMap { event -> Int32? in
            if case .wireEvent(.errorMessage(let error)) = event { return error.errorCode }
            return nil
        }
        #expect(codes == [2_110])
        await rig.gateway.restoreServer(keepingData: true)
        _ = try await rig.log.first { if case .connectivityRestored = $0 { true } else { false } }
        #expect(await rig.client.state.isUpstreamHealthy)
        await rig.end()
    }

    @Test("A new port in the Gateway's settings: 1300 and the end")
    func portReset() async throws {
        let rig = await MockGatewayRig()
        try await rig.client.connect()
        await rig.gateway.changePort(to: 5_555)
        let ended = try await rig.log.first { if case .sessionStateChanged(.disconnected) = $0 { true } else { false } }
        #expect(ended == .sessionStateChanged(.disconnected(reason: .fatalGatewayError(
            code: 1_300,
            message: "TWS socket port has been reset and this connection is being dropped. Please reconnect on the new port - 5555"
        ))))
        await rig.end()
    }

    @Test("A Gateway that quits during the handshake")
    func lostDuringHandshake() async throws {
        let rig = await MockGatewayRig()
        await rig.gateway.setWelcome(.silent)
        let connecting = Task { try await rig.client.connect() }
        await rig.gateway.waitForRequest("StartApiRequest")
        await rig.gateway.dropConnections()
        await #expect(throws: IBClientError.sessionClosed(.transportClosed)) { try await connecting.value }
        await rig.end()
    }

    @Test("A Gateway that is not running, one that quits, and a connection that breaks")
    func lostConnections() async throws {
        let rig = await MockGatewayRig()
        await rig.gateway.failConnections(with: .connectionRefused("Nobody listens."))
        await #expect(throws: IBClientError.transportError(.connectionRefused("Nobody listens."))) { try await rig.client.connect() }

        await rig.gateway.failConnections(with: nil)
        try await rig.client.connect()
        var start = await rig.log.count
        await rig.gateway.dropConnections()
        _ = try await rig.log.first(from: start) { $0 == .sessionStateChanged(.disconnected(reason: .transportClosed)) }

        try await rig.client.reconnect()
        start = await rig.log.count
        await rig.gateway.breakConnections(with: .ioFailure("The cable is out."))
        _ = try await rig.log.first(from: start) { if case .sessionStateChanged(.disconnected(.transportFailed)) = $0 { true } else { false } }
        #expect(await rig.client.state.isConnectedToGateway == false)
        await rig.end()
    }

    @Test("502 and 504 as messages end the session", arguments: [502, 504])
    func notConnected(code: Int) async throws {
        let rig = await MockGatewayRig()
        try await rig.client.connect()
        await rig.gateway.notify(code, "Not connected")
        let ended = try await rig.log.first { if case .sessionStateChanged(.disconnected) = $0 { true } else { false } }
        #expect(ended == .sessionStateChanged(.disconnected(reason: .fatalGatewayError(code: code, message: "Not connected"))))
        await rig.end()
    }

    @Test("A hung Gateway keeps its connection and answers nothing; the client's heartbeat finds it")
    func hungGateway() async throws {
        let rig = await MockGatewayRig()
        try await rig.client.connect()
        try await rig.sleepers()
        rig.clock.advance(seconds: 30)
        await rig.gateway.waitForRequest("CurrentTimeRequest")
        _ = try await rig.log.first { if case .wireEvent(.currentTime) = $0 { true } else { false } }

        await rig.gateway.hang()
        for beat in 2...3 {
            try await rig.sleepers()
            rig.clock.advance(seconds: 30)
            await rig.gateway.waitForRequest("CurrentTimeRequest", count: beat)
        }
        try await rig.sleepers()
        rig.clock.advance(seconds: 30)
        _ = try await rig.log.first { if case .heartbeatTimedOut(2, _) = $0 { true } else { false } }
        #expect(await rig.client.state.isConnectedToGateway == false)

        // The Gateway wakes up and the next session is like the first.
        await rig.gateway.resume()
        #expect(try await rig.client.reconnect().managedAccounts == ["DU0000000"])
        await rig.end()
    }

    // MARK: - Limits

    @Test("51 messages in a second: 100, and the message is lost")
    func tooManyMessages() async throws {
        let rig = await MockGatewayRig(limits: MockGateway.Limits())
        try await rig.client.connect()
        let heard = try await rig.heardWithoutEnd(expecting: 100) {
            for _ in 0..<60 { try await rig.client.send(.reqIds(IBIdsRequest(numIds: 1))) }
        }
        #expect(heard.errorCode == 100)
        #expect(heard.errorMsg == "Max rate of messages per second has been exceeded:max=50 rec=51 (1)")
        _ = try await rig.log.first { if case .messageRateHalved = $0 { true } else { false } }
        await rig.end()
    }

    @Test("At its own pace the client never meets a limit")
    func clientStaysBelowTheLimits() async throws {
        let rig = await MockGatewayRig(limits: MockGateway.Limits(), configuration: IBClientConfiguration())
        try await rig.client.connect()
        let sending = Task {
            for _ in 0..<130 { try await rig.client.send(.reqIds(IBIdsRequest(numIds: 1))) }
        }
        for already in [44, 89] {
            await rig.gateway.waitForRequest("IdsRequest", count: already)
            try await rig.sleepers(2)
            rig.clock.advance(seconds: 1.5)
        }
        try await sending.value
        await rig.gateway.waitForRequest("IdsRequest", count: 130)
        let all = await rig.log.all
        #expect(!all.contains { if case .wireEvent(.errorMessage(let error)) = $0 { error.errorCode == 100 } else { false } })
        await rig.end()
    }

    @Test("History too fast: 162 for the same request within 15 seconds, for six in two, for more than 60 in ten minutes")
    func historyPacing() async throws {
        let violation = "Historical Market Data Service error message:Historical data request pacing violation"
        func ask(_ reqId: Int32, _ duration: String, show: String = "TRADES") -> IBRequest {
            .reqHistoricalData(IBHistoricalDataRequest(
                reqId: reqId, contract: Self.apple, barSizeSetting: "1 day", duration: duration, whatToShow: show
            ))
        }
        var limits = MockGateway.Limits()
        limits.countsEveryHistory = true
        let rig = await MockGatewayRig(limits: limits)
        try await rig.client.connect()
        // What the start says of the farms has to be through first: it would be counted below.
        _ = try await rig.heard()
        // The same twice.
        var heard = try await rig.heard {
            try await rig.client.send(ask(1, "5 D"))
            try await rig.client.send(ask(2, "5 D"))
        }
        #expect(heard.errors.map(\.id) == [2])
        #expect(heard.errors.first?.errorMsg == violation)
        rig.clock.advance(seconds: 15)
        // Six of the same kind within two seconds.
        heard = try await rig.heard { for index in 1...6 { try await rig.client.send(ask(Int32(10 + index), "\(index) D")) } }
        #expect(heard.errors.map(\.id) == [16])
        // BID_ASK counts twice: 8 are used, so 26 of them reach the limit of 60.
        var refused: [Int32] = []
        for index in 1...30 {
            rig.clock.advance(seconds: 1)
            heard = try await rig.heard { try await rig.client.send(ask(Int32(100 + index), "\(index) D", show: "BID_ASK")) }
            refused += heard.errors.filter { $0.errorCode == 162 }.map(\.id)
        }
        #expect(refused == [127, 128, 129, 130])
        await rig.end()
    }

    @Test("As IB's documentation has it, only bars of 30 seconds or less count toward the 60 in ten minutes")
    func historyPacingBySize() async throws {
        let rig = await MockGatewayRig(limits: MockGateway.Limits())
        try await rig.client.connect()
        var refused: [String: Int] = [:]
        for (place, size) in ["1 min", "30 secs"].enumerated() {
            for index in 1...62 {
                rig.clock.advance(seconds: 1)
                let ask = IBHistoricalDataRequest(
                    reqId: Int32(place * 100 + index), contract: Self.apple,
                    endDateTime: String(format: "20261221 15:%02d:%02d US/Eastern", index / 60, index % 60), barSizeSetting: size,
                    duration: "60 S", whatToShow: "TRADES"
                )
                let heard = try await rig.heard { try await rig.client.send(.reqHistoricalData(ask)) }
                refused[size, default: 0] += heard.errors.count { $0.errorCode == 162 && $0.errorMsg.contains("pacing") }
            }
        }
        #expect(refused == ["1 min": 0, "30 secs": 2])
        await rig.end()
    }

    @Test("Lines beyond the limits: 101, 309 and 10190; five-second bars too fast: 420")
    func lineLimits() async throws {
        var limits = MockGateway.Limits()
        limits.quoteLines = 2
        limits.tickByTickLines = 3
        let rig = await MockGatewayRig(limits: limits)
        try await rig.client.connect()
        // The notices about the farms are still under way.
        _ = try await rig.heard()
        let symbols: [(Int32, String)] = [(265_598, "AAPL"), (272_093, "MSFT"), (756_733, "SPY"), (4_391, "AMD")]
        let heard = try await rig.heard {
            for (index, symbol) in symbols.enumerated() {
                let contract = IBWireContract(conId: symbol.0, symbol: symbol.1)
                let number = Int32(index)
                try await rig.client.send(.reqMktData(IBMarketDataRequest(reqId: 10 + number, contract: contract)))
                try await rig.client.send(.reqMktDepth(IBMarketDepthRequest(reqId: 20 + number, contract: contract, numRows: 1)))
                try await rig.client.send(.reqTickByTickData(IBTickByTickRequest(reqId: 30 + number, contract: contract)))
            }
            for index in 0..<2 {
                try await rig.client.send(.reqRealTimeBars(IBRealTimeBarsRequest(reqId: 40 + Int32(index), contract: Self.apple)))
            }
        }
        let refusals = heard.errors.map { [$0.id, $0.errorCode] }
        #expect(refusals == [[12, 101], [13, 101], [23, 309], [33, 10_190], [41, 420]])
        await rig.end()
    }

    // MARK: - Settings

    @Test("The settings come over the wire, and Read-Only refuses with 321")
    func settings() async throws {
        let rig = await MockGatewayRig()
        try await rig.client.connect()
        let config = try await rig.client.fetchConfig()
        #expect(config.lockAndExit?.autoLogoffTime == "11:45")
        #expect(config.lockAndExit?.autoLogoffPeriod == "PM")
        #expect(config.lockAndExit?.autoLogoffType == "restart")
        #expect(config.api?.settings?.readOnlyApi == false)
        #expect(config.api?.settings?.exposeTradingScheduleToApi == true)
        #expect(config.api?.settings?.masterClientId == nil)

        // Keel has not heard of the switch yet, so its own lock (`H01`) is open and the Gateway is the one that refuses.
        await rig.gateway.setReadOnly(true)
        let heard = try await rig.heard {
            try await rig.client.send(.placeOrder(IBPlaceOrderRequest(
                orderId: 5_000, contract: Self.apple, order: IBWireOrder(totalQuantity: 1, lmtPrice: 200)
            )))
            try await rig.client.send(.cancelOrder(IBCancelOrderRequest(orderId: 4_102)))
            try await rig.client.send(.reqCompletedOrders(IBCompletedOrdersRequest()))
        }
        #expect(heard.errors.map(\.errorCode) == [321, 321, 321])
        // The refusal of finished orders belongs to no request.
        #expect(heard.errors.map(\.id) == [5_000, 4_102, -1])
        #expect(heard.errors.first?.errorMsg == "Error validating request.-'bW' : cause - API interface is currently in Read-Only mode.")
        #expect(await rig.gateway.book.working.count == 4)

        #expect(try await rig.client.fetchConfig().api?.settings?.readOnlyApi == true)
        #expect(await rig.client.state.session?.isReadOnlyAPI == true)
        let count = await rig.gateway.requests.count
        await #expect(throws: IBClientError.readOnly) { try await rig.client.send(.cancelOrder(IBCancelOrderRequest(orderId: 4_102))) }
        #expect(await rig.gateway.requests.count == count)
        await rig.end()
    }

    @Test("A changed setting is there when it is read again")
    func changedSettings() async throws {
        let rig = await MockGatewayRig()
        try await rig.client.connect()
        let heard = try await rig.heard {
            try await rig.client.send(.updateConfig(IBUpdateConfigRequest(
                reqId: 9, lockAndExit: IBLockAndExitConfig(autoLogoffTime: "10:30")
            )))
        }
        // On a busy Mac the orders that the Gateway sends after the connection come in between.
        let answers = heard.filter { if case .updateConfigResponse = $0 { true } else { false } }
        #expect(answers.count == 1)
        guard case .updateConfigResponse(let answer)? = answers.first else {
            Issue.record("No answer to the change")
            return
        }
        #expect(answer.changedFields == ["lockAndExit.autoLogoffTime"])
        let config = try await rig.client.fetchConfig()
        #expect(config.lockAndExit?.autoLogoffTime == "10:30")
        #expect(config.lockAndExit?.autoLogoffType == "restart")
        await rig.end()
    }

    @Test("A test can have any request refused once")
    func scriptedRefusal() async throws {
        let rig = await MockGatewayRig()
        try await rig.client.connect()
        await rig.gateway.refuseNext("ContractDataRequest", code: 200, text: "No security definition has been found for the request")
        await #expect(throws: IBClientError.self) { try await rig.client.fetchContractDetails(Self.apple) }
        #expect(try await rig.client.fetchContractDetails(Self.apple).count == 1)
        await rig.end()
    }
}

extension MockGatewayRig {
    /// Runs `body` and waits for an error with this code. For sessions in which the mark at the end would be refused as well.
    func heardWithoutEnd(expecting code: Int32, _ body: () async throws -> Void) async throws -> IBErrorMessageEvent {
        let start = await log.count
        try await body()
        let event = try await log.first(from: start) { event in
            if case .wireEvent(.errorMessage(let error)) = event { return error.errorCode == code }
            return false
        }
        guard case .wireEvent(.errorMessage(let error)) = event else { throw IBClientError.notConnected }
        return error
    }
}
