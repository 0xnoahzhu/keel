import Foundation
import Synchronization
import Testing
import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelWire

/// Drops every server-to-client `marketDataType` (wire id `58` / protobuf `258`) frame while passing all other bytes intact.
private actor DropMarketDataTypeTransport: IBTransport {
    private let base: any IBTransport
    private var buffer = Data()
    private var passedBanner = false
    private(set) var droppedCount = 0

    init(_ base: any IBTransport) {
        self.base = base
    }

    var isConnected: Bool {
        get async { await base.isConnected }
    }

    func connect() async throws {
        try await base.connect()
    }

    func send(_ data: Data) async throws {
        try await base.send(data)
    }

    func receive() async throws -> Data? {
        while true {
            if let frame = extractNextFrame() {
                if !passedBanner {
                    passedBanner = true
                    return frame
                }
                if isMarketDataTypeFrame(frame) {
                    droppedCount += 1
                    continue
                }
                return frame
            }
            guard let chunk = try await base.receive() else {
                if !buffer.isEmpty {
                    let tail = buffer
                    buffer.removeAll()
                    return tail
                }
                return nil
            }
            buffer.append(chunk)
        }
    }

    func close() async {
        await base.close()
    }

    private func extractNextFrame() -> Data? {
        guard buffer.count >= 4 else { return nil }
        let length = Int(buffer[buffer.startIndex]) << 24
            | Int(buffer[buffer.startIndex + 1]) << 16
            | Int(buffer[buffer.startIndex + 2]) << 8
            | Int(buffer[buffer.startIndex + 3])
        guard length >= 0, buffer.count >= 4 + length else { return nil }
        let end = buffer.index(buffer.startIndex, offsetBy: 4 + length)
        let frame = Data(buffer[buffer.startIndex..<end])
        buffer.removeFirst(4 + length)
        return frame
    }

    private func isMarketDataTypeFrame(_ frame: Data) -> Bool {
        let payloadStart = frame.index(frame.startIndex, offsetBy: 4)
        let payload = frame[payloadStart...]
        guard payload.count >= 4 else { return false }
        let rawId = Int32(payload[payload.startIndex]) << 24
            | Int32(payload[payload.startIndex + 1]) << 16
            | Int32(payload[payload.startIndex + 2]) << 8
            | Int32(payload[payload.startIndex + 3])
        if rawId == 58 || rawId == 258 {
            return true
        }
        // Classic NUL-delimited text encoding: "58\0..."
        if payload.starts(with: Data([0x35, 0x38, 0x00])) {
            return true
        }
        return false
    }
}

/// Server-side wire peer for direct `IBClient` tests without `MockGateway` auto-sending `marketDataType`.
private actor DirectWirePeer {
    let connection: IBFrameConnection
    let serverVersion: IBServerVersion

    init(transport: MockTransport, serverVersion: IBServerVersion = .keelMaximum) {
        self.connection = IBFrameConnection(transport: transport, mode: .awaitingClientAPIMagic)
        self.serverVersion = serverVersion
    }

    func handshake(accounts: String = "DU0000000") async throws {
        _ = try await connection.readClientHandshake()
        try await connection.sendServerHandshakeBanner(serverVersion: serverVersion, connectionTime: "20261222 10:00:00 EST")
        _ = try await connection.readRequest(serverVersion: serverVersion) // StartApi
        try await connection.sendEvent(.nextValidId(IBNextValidIdEvent(orderId: 1)), serverVersion: serverVersion)
        try await connection.sendEvent(.managedAccounts(IBManagedAccountsEvent(accountsList: accounts)), serverVersion: serverVersion)
    }

    func send(_ event: IBEvent) async throws {
        try await connection.sendEvent(event, serverVersion: serverVersion)
    }

    func nextMarketDataRequest() async throws -> IBMarketDataRequest {
        while let req = try await connection.readRequest(serverVersion: serverVersion) {
            if case .reqMktData(let mkt) = req {
                return mkt
            }
        }
        throw IBWireError.invalidMessageId(-1)
    }
}

@Suite("A231: delayed feed kind without marketDataType message", .timeLimit(.minutes(2)))
struct DelayedFeedKindA231Tests {
    @Test("Streaming stock quote marks feedKind .delayed from delayed ticks even when marketDataType(3/4) never arrives")
    func streamingStockDelayedWithoutTypeMessage() async throws {
        let dropperRef = Mutex<DropMarketDataTypeTransport?>(nil)
        let rig = await BrokerRig(wrap: { transport in
            let wrapped = DropMarketDataTypeTransport(transport)
            dropperRef.withLock { $0 = wrapped }
            return wrapped
        })
        await rig.gateway.setAccess("AAPL", .delayed)
        try await rig.broker.connect()
        let apple = try Contract.stock("AAPL")
        let start = await rig.log.count
        await rig.broker.subscribeQuotes([apple])
        let quote: Quote = try await rig.log.first(from: start) {
            if case .quoteUpdated(apple.id, let q) = $0, q.last != nil { q } else { nil }
        }
        #expect(quote.feedKind == .delayed, "Delayed ticks without marketDataType(3) must produce feedKind == .delayed, got \(quote.feedKind)")
        let dropper = dropperRef.withLock { $0 }
        let dropped = await dropper?.droppedCount ?? 0
        #expect(dropped > 0, "Test wrapper must have stripped at least one marketDataType frame")
        await rig.end()
    }

    @Test("Streaming option quote and quoteOfOpenLine mark delayed without marketDataType(3/4)")
    func streamingOptionAndOpenLineDelayedWithoutTypeMessage() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        for id in scenario.instruments.keys where scenario.instruments[id]?.kind == .option {
            scenario.instruments[id]?.access = .delayed
        }
        let dropperRef = Mutex<DropMarketDataTypeTransport?>(nil)
        let rig = await BrokerRig(scenario, wrap: { transport in
            let wrapped = DropMarketDataTypeTransport(transport)
            dropperRef.withLock { $0 = wrapped }
            return wrapped
        })
        try await rig.broker.connect()
        let option = try #require(await rig.broker.positions().first { $0.contract.kind == .option }?.contract)
        let start = await rig.log.count
        await rig.broker.subscribeQuotes([option])
        let quote: Quote = try await rig.log.first(from: start) {
            if case .quoteUpdated(option.id, let q) = $0, q.bid != nil, q.ask != nil, q.greeks != nil { q } else { nil }
        }
        #expect(quote.feedKind == .delayed, "Delayed option quote without marketDataType(3) must have feedKind == .delayed")
        let openSnapshot = await rig.broker.quoteOfOpenLine(option.id)
        #expect(openSnapshot?.feedKind == .delayed, "quoteOfOpenLine must preserve delayed feedKind from isDelayed")
        let dropper = dropperRef.withLock { $0 }
        #expect((await dropper?.droppedCount ?? 0) > 0)
        await rig.end()
    }

    @Test("OptionSnapshot.apply marks every delayed tick type (66-76, 80-83, 88, 90) as delayed without marketDataType(3/4)")
    func optionSnapshotApplyAllDelayedTicks() {
        let priceTicks: [IBTickType] = [.delayedBid, .delayedAsk, .delayedLast, .delayedHigh, .delayedLow, .delayedClose, .delayedOpen]
        for tick in priceTicks {
            var snap = IBBroker.OptionSnapshot()
            snap.apply(.tickPrice(IBTickPriceEvent(reqId: 1, tickType: tick.rawValue, rawPrice: 12.34, size: 10)))
            #expect(snap.feedKind == .delayed, "OptionSnapshot.apply must mark \(tick) (\(tick.rawValue)) as delayed")
        }

        let sizeTicks: [IBTickType] = [.delayedBidSize, .delayedAskSize, .delayedLastSize, .delayedVolume]
        for tick in sizeTicks {
            var snap = IBBroker.OptionSnapshot()
            snap.apply(.tickSize(IBTickSizeEvent(reqId: 1, tickType: tick.rawValue, size: 100)))
            #expect(snap.feedKind == .delayed, "OptionSnapshot.apply must mark \(tick) (\(tick.rawValue)) as delayed")
        }

        let optionTicks: [IBTickType] = [.delayedBidOption, .delayedAskOption, .delayedLastOption, .delayedModelOption]
        for tick in optionTicks {
            var snap = IBBroker.OptionSnapshot()
            snap.apply(.tickOptionComputation(IBTickOptionComputationEvent(
                reqId: 1, tickType: tick.rawValue, tickAttrib: 0, impliedVol: 0.35, delta: 0.5, optPrice: 2.5,
                pvDividend: 0, gamma: 0.05, vega: 0.1, theta: -0.02, undPrice: 100
            )))
            #expect(snap.feedKind == .delayed, "OptionSnapshot.apply must mark \(tick) (\(tick.rawValue)) as delayed")
        }

        var stringSnap = IBBroker.OptionSnapshot()
        stringSnap.apply(.tickString(IBTickStringEvent(reqId: 1, tickType: IBTickType.delayedLastTimestamp.rawValue, value: "1764873120")))
        #expect(stringSnap.feedKind == .delayed, "OptionSnapshot.apply must mark tick 88 (delayedLastTimestamp) as delayed")

        var genericSnap = IBBroker.OptionSnapshot()
        genericSnap.apply(.tickGeneric(IBTickGenericEvent(reqId: 1, tickType: IBTickType.delayedHalted.rawValue, value: 0)))
        #expect(genericSnap.feedKind == .delayed, "OptionSnapshot.apply must mark tick 90 (delayedHalted) as delayed")

        // Frozen marketDataType + delayed tick becomes delayedFrozen.
        var frozenDelayed = IBBroker.OptionSnapshot()
        frozenDelayed.apply(.marketDataType(IBMarketDataTypeEvent(reqId: 1, marketDataType: IBMarketDataType.frozen.rawValue)))
        frozenDelayed.apply(.tickPrice(IBTickPriceEvent(reqId: 1, tickType: IBTickType.delayedLast.rawValue, rawPrice: 12.34, size: 1)))
        #expect(frozenDelayed.feedKind == .delayedFrozen)
    }

    @Test("IBBroker.quoteOnce returns .delayed when delayed ticks arrive without marketDataType(3/4)")
    func quoteOnceDelayedWithoutTypeMessage() async throws {
        let rig = await BrokerRig(wrap: { DropMarketDataTypeTransport($0) })
        await rig.gateway.setAccess("AAPL", .delayed)
        try await rig.broker.connect()
        // Switch gateway market data type to delayed first via a delayed fallback, then request a one-time snapshot.
        let nvda = try Contract.stock("NVDA")
        await rig.gateway.setAccess("NVDA", .delayed)
        await rig.broker.subscribeQuotes([nvda])
        try await rig.until("delayed fallback sent") {
            await rig.gateway.requests(named: "MarketDataTypeRequest").contains { $0.integer("marketDataType") == 3 }
        }
        let apple = try Contract.stock("AAPL")
        let snap = try #require(await rig.broker.quoteOnce(of: apple))
        #expect(snap.feedKind == .delayed, "quoteOnce must report .delayed even without marketDataType(3) message")
        await rig.end()
    }

    @Test("IBClient competing-session detection excludes delayed-tick lines even without marketDataType(3/4)")
    func competingSessionIgnoresDelayedTickLineWithoutTypeMessage() async throws {
        let pair = MockTransportPair()
        let peer = DirectWirePeer(transport: pair.server)
        let clock = TestClock()
        var cfg = MockGatewayRig.wideOpen()
        cfg.heartbeatIntervalSeconds = 1_000_000
        cfg.handshakeTimeoutSeconds = 1_000_000
        let client = IBClient(transportFactory: { pair.client }, configuration: cfg, clock: clock)
        let events = await client.events()
        let log = ClientEventLog()
        let listener = Task { for await event in events { await log.record(event) } }
        defer { listener.cancel() }

        async let serverReady: Void = peer.handshake()
        try await client.connect()
        try await serverReady

        let nvda = IBSubscriptionTarget(
            wireContract: IBWireContract(conId: 4_815_747, symbol: "NVDA", secType: "STK", exchange: "SMART", currency: "USD"),
            contractId: "stock:NVDA"
        )
        let ford = IBSubscriptionTarget(
            wireContract: IBWireContract(conId: 9_599_491, symbol: "F", secType: "STK", exchange: "SMART", currency: "USD"),
            contractId: "stock:F"
        )

        let nvdaSub = try await client.subscribeMarketData(target: nvda)
        let nvdaReqId = try #require(nvdaSub.reqId)
        let nvdaReq = try await peer.nextMarketDataRequest()
        let fordSub = try await client.subscribeMarketData(target: ford)
        let fordReqId = try #require(fordSub.reqId)
        let fordReq = try await peer.nextMarketDataRequest()
        #expect(nvdaReq.reqId == nvdaReqId && fordReq.reqId == fordReqId)

        // Live ticks on NVDA; delayed ticks ONLY (no marketDataType 3/4!) on F.
        try await peer.send(.tickPrice(IBTickPriceEvent(reqId: nvdaReqId, tickType: IBTickType.last.rawValue, rawPrice: 184.50, size: 100)))
        try await peer.send(.tickPrice(IBTickPriceEvent(reqId: fordReqId, tickType: IBTickType.delayedLast.rawValue, rawPrice: 10.45, size: 200)))
        // Wait until both snapshots are recorded on IBClient.
        for _ in 0..<50 {
            if let fSnap = await client.quoteSnapshot(for: ford), fSnap.isDelayed,
               let nSnap = await client.quoteSnapshot(for: nvda), nSnap.last == 184.50 { break }
            try? await Task.sleep(for: .milliseconds(5))
        }
        let fordSnap = try #require(await client.quoteSnapshot(for: ford))
        #expect(fordSnap.isDelayed && fordSnap.marketDataType == .realTime)

        // Now send 10197 on the sole live line (NVDA) AND keep sending delayed ticks on F during the 3 s silence window.
        try await peer.send(.errorMessage(IBErrorMessageEvent(
            id: nvdaReqId, errorCode: 10_197, errorMsg: "No market data during competing live session"
        )))
        await clock.waitForSleepers(atLeast: 1)
        try await peer.send(.tickPrice(IBTickPriceEvent(reqId: fordReqId, tickType: IBTickType.delayedLast.rawValue, rawPrice: 10.46, size: 100)))
        try await peer.send(.tickString(IBTickStringEvent(reqId: fordReqId, tickType: IBTickType.delayedLastTimestamp.rawValue, value: "1764873125")))
        try? await Task.sleep(for: .milliseconds(20))

        // Advance past the 3-second silence threshold. Because F is delayed, NVDA is 1 of 1 telling lines -> must pause!
        clock.advance(seconds: 4)
        for _ in 0..<50 {
            if (await client.currentDataBudget()).isPausedByCompetingSession { break }
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(
            (await client.currentDataBudget()).isPausedByCompetingSession == true,
            "Competing session must pause when the only live line has 10197, even though a delayed-tick line (without marketDataType 3) keeps ticking"
        )

        // Another delayed tick on F while paused must NOT falsely clear the competing-session pause.
        try await peer.send(.tickPrice(IBTickPriceEvent(reqId: fordReqId, tickType: IBTickType.delayedLast.rawValue, rawPrice: 10.47, size: 100)))
        try? await Task.sleep(for: .milliseconds(20))
        #expect(
            (await client.currentDataBudget()).isPausedByCompetingSession == true,
            "A delayed tick must not unpause a competing live session"
        )

        // A live tick on NVDA clears the pause.
        try await peer.send(.tickPrice(IBTickPriceEvent(reqId: nvdaReqId, tickType: IBTickType.last.rawValue, rawPrice: 184.60, size: 100)))
        for _ in 0..<50 {
            if !(await client.currentDataBudget()).isPausedByCompetingSession { break }
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect((await client.currentDataBudget()).isPausedByCompetingSession == false)

        await client.disconnect()
    }
}
