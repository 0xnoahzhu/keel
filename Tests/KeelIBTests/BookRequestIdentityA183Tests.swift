import Foundation
import Synchronization
import Testing
import KeelDomain
import KeelWire
@testable import KeelIB
@testable import KeelMock

private final class A183LogCollector: LogSink {
    private let state = Mutex<(entries: [LogEntry], number: Int)>(([], 0))

    var entries: [LogEntry] { state.withLock { $0.entries } }

    var bookGapEntries: [LogEntry] {
        state.withLock { $0.entries.filter { $0.kind == .line && $0.event == "book-gap" } }
    }

    var bookGapRenewEntries: [LogEntry] {
        state.withLock { $0.entries.filter { $0.kind == .line && $0.event == "book-gap-renew" } }
    }

    func take(_ entry: LogEntry) { state.withLock { $0.entries.append(entry) } }
    func learn(_ secret: LogPrivate) {}
    func cleaned(_ text: String) -> String { text }
    func setBroker(_ broker: LogBroker) {}
    func setKeelClock(_ clock: (any KeelClock)?) {}
    func nextNumber() -> Int {
        state.withLock { s in
            s.number += 1
            return s.number
        }
    }
}

private struct A183SplitMix64 {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func int(in range: ClosedRange<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound + 1)
        return range.lowerBound + Int(next() % span)
    }
}

/// Transport wrapper that lets a test pause a specific outgoing message (e.g. a renewed `reqMktDepth`)
/// after `cancelMktDepth` has already reached `MockGateway`, without any timed sleeps.
private final class SteeringTransport: IBTransport, @unchecked Sendable {
    private let inner: any IBTransport
    private let state = Mutex<State>(State())

    private struct State {
        var holdNextReqMktDepth = false
        var reqMktDepthWaiter: CheckedContinuation<Void, any Error>?
        var reqMktDepthRelease: CheckedContinuation<Void, Never>?
    }

    init(_ inner: any IBTransport) { self.inner = inner }

    var isConnected: Bool { get async { await inner.isConnected } }
    func connect() async throws { try await inner.connect() }
    func receive() async throws -> Data? { try await inner.receive() }
    func close() async { await inner.close() }

    func armHoldNextReqMktDepth() {
        state.withLock { $0.holdNextReqMktDepth = true }
    }

    func waitUntilReqMktDepthHeld() async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    cont.resume(throwing: CancellationError())
                    return
                }
                let alreadyHeld = state.withLock { s -> Bool in
                    if s.reqMktDepthRelease != nil { return true }
                    s.reqMktDepthWaiter = cont
                    return false
                }
                if alreadyHeld { cont.resume() }
            }
        } onCancel: {
            let waiter = state.withLock { s -> CheckedContinuation<Void, any Error>? in
                let w = s.reqMktDepthWaiter
                s.reqMktDepthWaiter = nil
                return w
            }
            waiter?.resume(throwing: CancellationError())
        }
    }

    func releaseHeldReqMktDepth() {
        let release = state.withLock { s -> CheckedContinuation<Void, Never>? in
            let c = s.reqMktDepthRelease
            s.reqMktDepthRelease = nil
            return c
        }
        release?.resume()
    }

    func send(_ data: Data) async throws {
        let msgId = Self.rawMessageId(data)
        if msgId == 10 || msgId == 210 { // reqMktDepth
            let shouldHold = state.withLock { s -> Bool in
                guard s.holdNextReqMktDepth else { return false }
                s.holdNextReqMktDepth = false
                return true
            }
            if shouldHold {
                await withCheckedContinuation { cont in
                    let waiter = state.withLock { s -> CheckedContinuation<Void, any Error>? in
                        s.reqMktDepthRelease = cont
                        let w = s.reqMktDepthWaiter
                        s.reqMktDepthWaiter = nil
                        return w
                    }
                    waiter?.resume()
                }
            }
        }
        try await inner.send(data)
    }

    private static func rawMessageId(_ data: Data) -> Int32? {
        let bytes = [UInt8](data.prefix(8))
        guard bytes.count >= 8 else { return nil }
        return (Int32(bytes[4]) << 24) | (Int32(bytes[5]) << 16) | (Int32(bytes[6]) << 8) | Int32(bytes[7])
    }
}

@Suite("A183: rows belong to the request they came for", .serialized, .timeLimit(.minutes(2)))
struct BookRequestIdentityA183Tests {
    private static let apple = BrokerRig.apple
    private static let nvidia = try! Contract.stock("NVDA")
    private static let tesla = try! Contract.stock("TSLA")
    private static let microsoft = try! Contract.stock("MSFT")

    private static func expectedLevels(_ rows: [MockGateway.BookRow]) -> [DepthLevel] {
        rows.map { DepthLevel(price: $0.price, size: NSDecimalNumber(decimal: $0.size).intValue, marketMaker: $0.venue) }
    }

    private static func sendDepth(
        _ rig: BrokerRig,
        reqId: Int,
        pos: Int,
        op: Int,
        side: Int,
        price: Double,
        size: Decimal = 100,
        venue: String = "NASDAQ"
    ) async {
        await rig.gateway.say(WireMessage("MarketDepthL2", [
            "reqId": reqId,
            "marketDepthData": WireMessage("MarketDepthData", [
                "position": pos, "operation": op, "side": side,
                "price": price, "size": size, "marketMaker": venue, "isSmartDepth": true
            ])
        ]))
    }

    /// Sends a full mix of old-request rows (insert at 0, update at 3, delete, both sides) with distinct stale prices (< 215).
    private static func sendOldMix(_ rig: BrokerRig, reqId: Int, baseBid: Double = 210.00, baseAsk: Double = 211.00) async {
        await sendDepth(rig, reqId: reqId, pos: 0, op: 0, side: 1, price: baseBid, size: 900)
        await sendDepth(rig, reqId: reqId, pos: 3, op: 1, side: 1, price: baseBid - 0.03, size: 900)
        await sendDepth(rig, reqId: reqId, pos: 0, op: 2, side: 1, price: 0, size: 0, venue: "")
        await sendDepth(rig, reqId: reqId, pos: 3, op: 1, side: 0, price: baseAsk + 0.03, size: 900)
        await sendDepth(rig, reqId: reqId, pos: 0, op: 0, side: 0, price: baseAsk, size: 900)
        await sendDepth(rig, reqId: reqId, pos: 0, op: 2, side: 0, price: 0, size: 0, venue: "")
    }

    private static func syncWire(_ rig: BrokerRig, price: Double) async throws {
        let start = await rig.log.count
        await rig.gateway.trade("AAPL", price: price)
        try await rig.until("wire synced at \(price)") {
            await rig.log.since(start).contains {
                if case .quoteUpdated(Self.apple.id, let q) = $0 { q.last == price } else { false }
            }
        }
    }

    private static func lastBook(_ rig: BrokerRig, _ contract: Contract, since start: Int = 0) async -> OrderBookSnapshot? {
        await rig.log.since(start).compactMap { event -> OrderBookSnapshot? in
            if case .depthUpdated(contract.id, let book) = event { book } else { nil }
        }.last
    }

    private static func books(_ rig: BrokerRig, _ contract: Contract, since start: Int = 0) async -> [OrderBookSnapshot] {
        await rig.log.since(start).compactMap { event -> OrderBookSnapshot? in
            if case .depthUpdated(contract.id, let book) = event { book } else { nil }
        }
    }

    // MARK: - Test 1: 1102 with old-request rows before, between, and after resetBook() and reqId change

    @Test("A183-1: after 1102 late rows of the old request before, between, and after renewal never blank, gap-log, or corrupt the new book")
    func oldRowsAfter1102BeforeBetweenAndAfterRenewal() async throws {
        let logSink = A183LogCollector()
        let transportBox = Mutex<SteeringTransport?>(nil)
        let rig = await BrokerRig(keelLog: KeelLog(sink: logSink), wrap: { inner in
            let wrapped = SteeringTransport(inner)
            transportBox.withLock { $0 = wrapped }
            return wrapped
        })
        try await rig.broker.connect()

        let newBids: [MockGateway.BookRow] = [
            .init(230.00, 500, "NASDAQ"), .init(229.99, 400, "ARCA"), .init(229.98, 300, "BATS"),
            .init(229.97, 200, "IEX"), .init(229.96, 100, "EDGX")
        ]
        let newAsks: [MockGateway.BookRow] = [
            .init(230.05, 550, "NASDAQ"), .init(230.06, 450, "ARCA"), .init(230.07, 350, "BATS"),
            .init(230.08, 250, "IEX"), .init(230.09, 150, "EDGX")
        ]
        let expectedBids = Self.expectedLevels(newBids)
        let expectedAsks = Self.expectedLevels(newAsks)

        await rig.broker.subscribeQuotes([Self.apple])
        await rig.broker.subscribeDepth(Self.apple, rows: 5)
        try await rig.until("initial book whole") {
            guard let book = await Self.lastBook(rig, Self.apple) else { return false }
            return book.bids.count == 5 && book.asks.count == 5
        }
        let oldReqId = try #require(await rig.gateway.requests(named: "MarketDepthRequest").last?.integer("reqId"))

        await rig.gateway.loseServer()
        try await rig.until("disconnected upstream") { await !rig.broker.connectionState().isConnected }

        await rig.gateway.setBook("AAPL", bids: newBids, asks: newAsks)
        let after1100 = await rig.log.count

        // Phase B hook: fires strictly AFTER resetBook() and BEFORE client.renewMarketDepth(target:) changes the number.
        let betweenRan = Mutex(false)
        await rig.broker.setBeforeDepthRenew { contractId in
            guard contractId == Self.apple.id else { return }
            await Self.sendOldMix(rig, reqId: oldReqId, baseBid: 209.00, baseAsk: 210.50)
            try? await Self.syncWire(rig, price: 221.415)
            betweenRan.withLock { $0 = true }
        }

        // Phase A (before resetBook): hold open orders so recoverUpstream pauses before renewBooks().
        await rig.gateway.holdBackOrders(true)
        await rig.gateway.restoreServer(keepingData: true)
        await rig.gateway.waitForRequest("AllOpenOrdersRequest", count: 2)

        await Self.sendOldMix(rig, reqId: oldReqId, baseBid: 210.00, baseAsk: 211.00)
        try await Self.syncWire(rig, price: 221.41)

        // Phase C (after change of number & after gateway reads cancel): hold the new MarketDepthRequest.
        let transport = try #require(transportBox.withLock { $0 })
        transport.armHoldNextReqMktDepth()
        await rig.gateway.holdBackOrders(false)

        await rig.gateway.waitForRequest("CancelMarketDepth", count: 1)
        try await transport.waitUntilReqMktDepthHeld()
        #expect(betweenRan.withLock { $0 }, "Between-reset-and-renew hook must have run")

        // Three more rows of the old request AFTER the gateway read CancelMarketDepth.
        await Self.sendDepth(rig, reqId: oldReqId, pos: 3, op: 1, side: 1, price: 208.13, size: 800)
        await Self.sendDepth(rig, reqId: oldReqId, pos: 0, op: 0, side: 0, price: 209.10, size: 800)
        await Self.sendDepth(rig, reqId: oldReqId, pos: 1, op: 2, side: 1, price: 0, size: 0, venue: "")
        try await Self.syncWire(rig, price: 221.42)

        // Release the new MarketDepthRequest so the gateway sends the new book.
        transport.releaseHeldReqMktDepth()
        try await rig.until("new book requested") { await rig.gateway.requests(named: "MarketDepthRequest").count == 2 }
        try await rig.until("connected again") { await rig.broker.connectionState().isConnected }
        try await rig.until("new book whole") {
            guard let book = await Self.lastBook(rig, Self.apple, since: after1100) else { return false }
            return book.bids == expectedBids && book.asks == expectedAsks
        }

        let publishedAfter1100 = await Self.books(rig, Self.apple, since: after1100)
        #expect(publishedAfter1100.last?.bids == expectedBids)
        #expect(publishedAfter1100.last?.asks == expectedAsks)
        #expect(logSink.bookGapEntries.isEmpty, "Old-request rows must not log book-gap; got \(logSink.bookGapEntries.count)")
        #expect(logSink.bookGapRenewEntries.isEmpty, "Old-request rows must not trigger gap renewal")
        let stalePublished = publishedAfter1100.filter { book in
            book.bids.contains(where: { $0.price < 215 }) || book.asks.contains(where: { $0.price < 215 })
        }
        #expect(stalePublished.isEmpty, "Old-request rows must not publish stale prices: \(stalePublished)")
        #expect(await rig.gateway.requests(named: "MarketDepthRequest").count == 2)

        await rig.end()
    }

    // MARK: - Test 2a: IBClient+Limits.askAgain

    @Test("A183-2a: askAgain after error 100 renews the book cleanly while late rows of the old request are ignored")
    func askAgainIgnoresOldRowsAndBuildsNewBook() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        // Suppress 2152 on startDepth so R1 stays unanswered in IBLimitsBook until error 100 triggers askAgain.
        scenario.missingDepth = []
        let logSink = A183LogCollector()
        let transportBox = Mutex<SteeringTransport?>(nil)
        let rig = await BrokerRig(scenario, keelLog: KeelLog(sink: logSink), wrap: { inner in
            let wrapped = SteeringTransport(inner)
            transportBox.withLock { $0 = wrapped }
            return wrapped
        })
        try await rig.broker.connect()
        await rig.broker.subscribeQuotes([Self.apple])
        try await Self.syncWire(rig, price: 221.30)

        // Hold the test clock while subscribing and injecting 100 so reqMktDepth and 100 share the same timestamp.
        rig.holdsClock(true)

        // Start with no initial depth rows so R1 stays unanswered in IBLimitsBook while still open on the gateway.
        await rig.gateway.setBook("AAPL", bids: [], asks: [])
        await rig.broker.subscribeDepth(Self.apple, rows: 5)
        try await rig.until("first depth requested") { await rig.gateway.requests(named: "MarketDepthRequest").count == 1 }
        let oldReqId = try #require(await rig.gateway.requests(named: "MarketDepthRequest").first?.integer("reqId"))

        let newBids: [MockGateway.BookRow] = [
            .init(231.00, 500, "NASDAQ"), .init(230.99, 400, "ARCA"), .init(230.98, 300, "BATS"),
            .init(230.97, 200, "IEX"), .init(230.96, 100, "EDGX")
        ]
        let newAsks: [MockGateway.BookRow] = [
            .init(231.05, 550, "NASDAQ"), .init(231.06, 450, "ARCA"), .init(231.07, 350, "BATS"),
            .init(231.08, 250, "IEX"), .init(231.09, 150, "EDGX")
        ]
        let beforeRenew = await rig.log.count

        // Hold the renewed MarketDepthRequest after CancelMarketDepth(oldReqId) reaches the gateway.
        let transport = try #require(transportBox.withLock { $0 })
        transport.armHoldNextReqMktDepth()

        // Error 100 (unnamed) schedules askAgain in 1 second; unhold clock so BrokerRig advances past patienceSeconds.
        await rig.gateway.notify(100, "Max rate of messages per second has been exceeded:max=50 rec=51 (1)")
        try await rig.until("askAgain scheduled") { await rig.client.limits.again != nil }
        rig.holdsClock(false)

        await rig.gateway.waitForRequest("CancelMarketDepth", count: 1)
        try await transport.waitUntilReqMktDepthHeld()

        // Send old-request rows (update at 3, insert at 0, delete, both sides) after cancel.
        await Self.sendOldMix(rig, reqId: oldReqId, baseBid: 205.00, baseAsk: 206.00)
        try await Self.syncWire(rig, price: 221.31)

        // Set the distinct new book now that oldReqId is closed, then release the renewed request.
        await rig.gateway.setBook("AAPL", bids: newBids, asks: newAsks)
        transport.releaseHeldReqMktDepth()
        try await rig.until("second depth requested") { await rig.gateway.requests(named: "MarketDepthRequest").count == 2 }
        let newReqId = try #require(await rig.gateway.requests(named: "MarketDepthRequest").last?.integer("reqId"))
        #expect(newReqId > oldReqId)

        let expectedBids = Self.expectedLevels(newBids)
        let expectedAsks = Self.expectedLevels(newAsks)
        try await rig.until("new book whole after askAgain") {
            guard let book = await Self.lastBook(rig, Self.apple, since: beforeRenew) else { return false }
            return book.bids == expectedBids && book.asks == expectedAsks
        }

        // Three more stray old-request rows after the new book is live must change nothing and log no book-gap.
        await Self.sendDepth(rig, reqId: oldReqId, pos: 3, op: 1, side: 1, price: 204.03, size: 700)
        await Self.sendDepth(rig, reqId: oldReqId, pos: 0, op: 0, side: 0, price: 205.10, size: 700)
        await Self.sendDepth(rig, reqId: oldReqId, pos: 0, op: 2, side: 1, price: 0, size: 0, venue: "")
        try await Self.syncWire(rig, price: 221.32)

        let finalBook = await Self.lastBook(rig, Self.apple, since: beforeRenew)
        #expect(finalBook?.bids == expectedBids)
        #expect(finalBook?.asks == expectedAsks)
        #expect(logSink.bookGapEntries.isEmpty)

        await rig.end()
    }

    // MARK: - Test 2b: Line taken away (evicted) and given back

    @Test("A183-2b: a book taken away at the line limit and given back ignores late rows of its old request")
    func evictedAndRestoredBookIgnoresOldRows() async throws {
        let logSink = A183LogCollector()
        let transportBox = Mutex<SteeringTransport?>(nil)
        let rig = await BrokerRig(keelLog: KeelLog(sink: logSink), wrap: { inner in
            let wrapped = SteeringTransport(inner)
            transportBox.withLock { $0 = wrapped }
            return wrapped
        })
        try await rig.broker.connect()
        await rig.broker.subscribeQuotes([Self.apple])

        for contract in [Self.apple, Self.nvidia, Self.tesla] {
            await rig.broker.subscribeDepth(contract, rows: 5)
            try await rig.until("\(contract.symbol) has book") { await Self.lastBook(rig, contract)?.bids.count == 5 }
        }
        let oldReqId = try #require(await rig.gateway.requests(named: "MarketDepthRequest").first {
            $0.group("contract")?.text("symbol") == "AAPL"
        }?.integer("reqId"))

        let newBids: [MockGateway.BookRow] = [
            .init(232.00, 500, "NASDAQ"), .init(231.99, 400, "ARCA"), .init(231.98, 300, "BATS"),
            .init(231.97, 200, "IEX"), .init(231.96, 100, "EDGX")
        ]
        let newAsks: [MockGateway.BookRow] = [
            .init(232.05, 550, "NASDAQ"), .init(232.06, 450, "ARCA"), .init(232.07, 350, "BATS"),
            .init(232.08, 250, "IEX"), .init(232.09, 150, "EDGX")
        ]
        await rig.gateway.setBook("AAPL", bids: newBids, asks: newAsks)

        // 4th book evicts AAPL.
        await rig.broker.subscribeDepth(Self.microsoft, rows: 5)
        try await rig.until("AAPL evicted") {
            guard let book = await Self.lastBook(rig, Self.apple) else { return false }
            return book.bids.isEmpty && !book.isFullDepthSubscribed
        }
        let afterEvict = await rig.log.count

        // Late rows of AAPL's evicted request while AAPL waits for a line.
        await Self.sendOldMix(rig, reqId: oldReqId, baseBid: 201.00, baseAsk: 202.00)
        try await Self.syncWire(rig, price: 221.51)

        // Hold AAPL's restored MarketDepthRequest, then free a slot by unsubscribing NVDA.
        let transport = try #require(transportBox.withLock { $0 })
        transport.armHoldNextReqMktDepth()
        let unsubTask = Task { await rig.broker.unsubscribeDepth(Self.nvidia) }
        try await transport.waitUntilReqMktDepthHeld()

        // Three more old-request rows after the new reqId was allocated in IBClient.
        await Self.sendDepth(rig, reqId: oldReqId, pos: 3, op: 1, side: 1, price: 200.13, size: 600)
        await Self.sendDepth(rig, reqId: oldReqId, pos: 0, op: 0, side: 0, price: 201.10, size: 600)
        await Self.sendDepth(rig, reqId: oldReqId, pos: 0, op: 2, side: 1, price: 0, size: 0, venue: "")
        try await Self.syncWire(rig, price: 221.52)

        // Release AAPL's restored request.
        transport.releaseHeldReqMktDepth()
        await unsubTask.value
        let expectedBids = Self.expectedLevels(newBids)
        let expectedAsks = Self.expectedLevels(newAsks)
        try await rig.until("AAPL restored whole") {
            guard let book = await Self.lastBook(rig, Self.apple, since: afterEvict) else { return false }
            return book.bids == expectedBids && book.asks == expectedAsks && book.note == nil
        }

        #expect(logSink.bookGapEntries.isEmpty)
        let stale = await Self.books(rig, Self.apple, since: afterEvict).filter { b in
            b.bids.contains(where: { $0.price < 215 }) || b.asks.contains(where: { $0.price < 215 })
        }
        #expect(stale.isEmpty)

        await rig.end()
    }

    // MARK: - Test 2c: Quick unsubscribe and subscribe

    @Test("A183-2c: quick unsubscribe and subscribe ignores late rows of the old request and builds the new book whole")
    func quickUnsubscribeAndSubscribeIgnoresOldRows() async throws {
        let logSink = A183LogCollector()
        let transportBox = Mutex<SteeringTransport?>(nil)
        let rig = await BrokerRig(keelLog: KeelLog(sink: logSink), wrap: { inner in
            let wrapped = SteeringTransport(inner)
            transportBox.withLock { $0 = wrapped }
            return wrapped
        })
        try await rig.broker.connect()
        await rig.broker.subscribeQuotes([Self.apple])
        await rig.broker.subscribeDepth(Self.apple, rows: 5)
        try await rig.until("initial book whole") { await Self.lastBook(rig, Self.apple)?.bids.count == 5 }
        let oldReqId = try #require(await rig.gateway.requests(named: "MarketDepthRequest").last?.integer("reqId"))

        let newBids: [MockGateway.BookRow] = [
            .init(233.00, 500, "NASDAQ"), .init(232.99, 400, "ARCA"), .init(232.98, 300, "BATS"),
            .init(232.97, 200, "IEX"), .init(232.96, 100, "EDGX")
        ]
        let newAsks: [MockGateway.BookRow] = [
            .init(233.05, 550, "NASDAQ"), .init(233.06, 450, "ARCA"), .init(233.07, 350, "BATS"),
            .init(233.08, 250, "IEX"), .init(233.09, 150, "EDGX")
        ]
        await rig.gateway.setBook("AAPL", bids: newBids, asks: newAsks)
        let mark = await rig.log.count

        // Hold the second MarketDepthRequest right after unsubscribe + subscribe.
        let transport = try #require(transportBox.withLock { $0 })
        transport.armHoldNextReqMktDepth()

        // Fire late old-request rows right around the quick unsubscribe + subscribe pair.
        await rig.broker.unsubscribeDepth(Self.apple)
        await Self.sendOldMix(rig, reqId: oldReqId, baseBid: 202.00, baseAsk: 203.00)
        let resubTask = Task { await rig.broker.subscribeDepth(Self.apple, rows: 5) }

        await rig.gateway.waitForRequest("CancelMarketDepth", count: 1)
        try await transport.waitUntilReqMktDepthHeld()

        // Three more old-request rows after the gateway read CancelMarketDepth.
        await Self.sendDepth(rig, reqId: oldReqId, pos: 3, op: 1, side: 1, price: 202.13, size: 700)
        await Self.sendDepth(rig, reqId: oldReqId, pos: 0, op: 0, side: 0, price: 203.10, size: 700)
        await Self.sendDepth(rig, reqId: oldReqId, pos: 1, op: 2, side: 1, price: 0, size: 0, venue: "")
        try await Self.syncWire(rig, price: 221.61)

        transport.releaseHeldReqMktDepth()
        await resubTask.value

        let expectedBids = Self.expectedLevels(newBids)
        let expectedAsks = Self.expectedLevels(newAsks)
        try await rig.until("new book whole after quick resub") {
            guard let book = await Self.lastBook(rig, Self.apple, since: mark) else { return false }
            return book.bids == expectedBids && book.asks == expectedAsks
        }

        #expect(logSink.bookGapEntries.isEmpty)
        let stale = await Self.books(rig, Self.apple, since: mark).filter { b in
            b.bids.contains(where: { $0.price < 215 }) || b.asks.contains(where: { $0.price < 215 })
        }
        #expect(stale.isEmpty)

        await rig.end()
    }

    // MARK: - Test 2d: Reconnect & proof that a new connection can never be taken for an old request

    @Test("A183-2d: reconnect builds the new book whole even when old rows arrive at the drop or request IDs wrap to smaller numbers")
    func reconnectAndWrappedRequestIdsNeverTakenForOldRequest() async throws {
        let logSink = A183LogCollector()
        // Configure initialRequestId close to Int32.max so we can force a wrap-around across reconnect
        // and prove that a smaller reqId on a new connection is NEVER mistaken for an older request.
        let nearMax = Int32.max - 200
        let rig = try await BrokerRig.connected(
            configureClient: { $0.initialRequestId = nearMax },
            keelLog: KeelLog(sink: logSink)
        )
        await rig.broker.subscribeQuotes([Self.apple])
        await rig.broker.subscribeDepth(Self.apple, rows: 5)
        try await rig.until("initial book whole") { await Self.lastBook(rig, Self.apple)?.bids.count == 5 }
        let conn1ReqId = try #require(await rig.gateway.requests(named: "MarketDepthRequest").last?.integer("reqId"))

        // First reconnect (normal monotonic reqId growth: allocateRequestId never resets on reconnect).
        let bidsConn2: [MockGateway.BookRow] = [
            .init(234.00, 500, "NASDAQ"), .init(233.99, 400, "ARCA"), .init(233.98, 300, "BATS"),
            .init(233.97, 200, "IEX"), .init(233.96, 100, "EDGX")
        ]
        let asksConn2: [MockGateway.BookRow] = [
            .init(234.05, 550, "NASDAQ"), .init(234.06, 450, "ARCA"), .init(234.07, 350, "BATS"),
            .init(234.08, 250, "IEX"), .init(234.09, 150, "EDGX")
        ]
        await rig.gateway.setBook("AAPL", bids: bidsConn2, asks: asksConn2)
        let beforeDrop1 = await rig.log.count

        // Send old-request rows right as the connection drops.
        await Self.sendDepth(rig, reqId: conn1ReqId, pos: 0, op: 1, side: 1, price: 221.11, size: 111)
        await rig.gateway.dropConnections()
        try await rig.until("reconnected after first drop") {
            await rig.log.since(beforeDrop1).contains { if case .outageRecovered = $0 { true } else { false } }
        }
        let conn2ReqId = try #require(await rig.gateway.requests(named: "MarketDepthRequest").last?.integer("reqId"))
        #expect(conn2ReqId > conn1ReqId, "allocateRequestId grows monotonically across reconnect")
        try await rig.until("book whole on connection 2") {
            guard let book = await Self.lastBook(rig, Self.apple, since: beforeDrop1) else { return false }
            return book.bids == Self.expectedLevels(bidsConn2) && book.asks == Self.expectedLevels(asksConn2)
        }

        // Second reconnect: advance allocateRequestId() to Int32.max so the next connection wraps back to `nearMax` (< conn2ReqId).
        while await rig.client.allocateRequestId() != Int32.max {}
        let bidsConn3: [MockGateway.BookRow] = [
            .init(235.00, 600, "NASDAQ"), .init(234.99, 500, "ARCA"), .init(234.98, 400, "BATS"),
            .init(234.97, 300, "IEX"), .init(234.96, 200, "EDGX")
        ]
        let asksConn3: [MockGateway.BookRow] = [
            .init(235.05, 650, "NASDAQ"), .init(235.06, 550, "ARCA"), .init(235.07, 450, "BATS"),
            .init(235.08, 350, "IEX"), .init(235.09, 250, "EDGX")
        ]
        await rig.gateway.setBook("AAPL", bids: bidsConn3, asks: asksConn3)
        let beforeDrop2 = await rig.log.count

        await rig.gateway.dropConnections()
        try await rig.until("reconnected after second drop") {
            await rig.log.since(beforeDrop2).contains { if case .outageRecovered = $0 { true } else { false } }
        }
        let conn3ReqId = try #require(await rig.gateway.requests(named: "MarketDepthRequest").last?.integer("reqId"))
        #expect(conn3ReqId < conn2ReqId, "Connection 3 wrapped to a smaller reqId (\(conn3ReqId) < \(conn2ReqId))")
        try await rig.until("book whole on connection 3 despite smaller reqId") {
            guard let book = await Self.lastBook(rig, Self.apple, since: beforeDrop2) else { return false }
            return book.bids == Self.expectedLevels(bidsConn3) && book.asks == Self.expectedLevels(asksConn3)
        }
        #expect(logSink.bookGapEntries.isEmpty)

        await rig.end()
    }

    // MARK: - Test 3: True gap within one request -> renewal at most once a minute

    @Test("A183-3: a true gap renews once immediately, a second gap waits one full minute on TestClock, and no timer runs while healthy")
    func trueGapRenewsAtMostOncePerMinute() async throws {
        let logSink = A183LogCollector()
        let rig = try await BrokerRig.connected(keelLog: KeelLog(sink: logSink))
        await rig.broker.subscribeQuotes([Self.apple])
        await rig.broker.subscribeDepth(Self.apple, rows: 5)
        try await rig.until("initial book whole") { await Self.lastBook(rig, Self.apple)?.bids.count == 5 }

        // Freeze TestClock so the 60-second cooldown is steered exclusively by the test.
        rig.holdsClock(true)
        #expect(await !rig.broker.hasPendingDepthGapRenewal(for: Self.apple.id), "No timer while nothing is missing")

        let req1 = try #require(await rig.gateway.requests(named: "MarketDepthRequest").last?.integer("reqId"))
        let bookAfterGap1Bids: [MockGateway.BookRow] = [
            .init(240.00, 500, "NASDAQ"), .init(239.99, 400, "ARCA"), .init(239.98, 300, "BATS"),
            .init(239.97, 200, "IEX"), .init(239.96, 100, "EDGX")
        ]
        let bookAfterGap1Asks: [MockGateway.BookRow] = [
            .init(240.05, 550, "NASDAQ"), .init(240.06, 450, "ARCA"), .init(240.07, 350, "BATS"),
            .init(240.08, 250, "IEX"), .init(240.09, 150, "EDGX")
        ]
        await rig.gateway.setBook("AAPL", bids: bookAfterGap1Bids, asks: bookAfterGap1Asks)
        let beforeGap1 = await rig.log.count

        // Trigger Gap 1 on req1: delete rows 4, 3, 2 (count = 2), then update at place 3 (> count 2, < rows 5).
        for pos in [4, 3, 2] { await Self.sendDepth(rig, reqId: req1, pos: pos, op: 2, side: 1, price: 0, size: 0, venue: "") }
        await Self.sendDepth(rig, reqId: req1, pos: 3, op: 1, side: 1, price: 220.00, size: 100)

        try await rig.until("first gap renewed") { await rig.gateway.requests(named: "MarketDepthRequest").count == 2 }
        let req2 = try #require(await rig.gateway.requests(named: "MarketDepthRequest").last?.integer("reqId"))
        #expect(req2 > req1)
        try await rig.until("whole book after first gap") {
            guard let book = await Self.lastBook(rig, Self.apple, since: beforeGap1) else { return false }
            return book.bids == Self.expectedLevels(bookAfterGap1Bids) && book.asks == Self.expectedLevels(bookAfterGap1Asks)
        }
        #expect(logSink.bookGapEntries.count == 1)
        #expect(logSink.bookGapRenewEntries.count == 1)
        let firstGapIdx = try #require(logSink.entries.firstIndex { $0.event == "book-gap" })
        let firstRenewIdx = try #require(logSink.entries.firstIndex { $0.event == "book-gap-renew" })
        #expect(firstGapIdx < firstRenewIdx, "Log must record book-gap before the renewal")
        #expect(await !rig.broker.hasPendingDepthGapRenewal(for: Self.apple.id), "No timer while nothing is missing")

        // Trigger Gap 2 AT ONCE on req2 (0 seconds after first renewal).
        let bookAfterGap2Bids: [MockGateway.BookRow] = [
            .init(241.00, 600, "NASDAQ"), .init(240.99, 500, "ARCA"), .init(240.98, 400, "BATS"),
            .init(240.97, 300, "IEX"), .init(240.96, 200, "EDGX")
        ]
        let bookAfterGap2Asks: [MockGateway.BookRow] = [
            .init(241.05, 650, "NASDAQ"), .init(241.06, 550, "ARCA"), .init(241.07, 450, "BATS"),
            .init(241.08, 350, "IEX"), .init(241.09, 250, "EDGX")
        ]
        await rig.gateway.setBook("AAPL", bids: bookAfterGap2Bids, asks: bookAfterGap2Asks)
        let beforeGap2 = await rig.log.count

        let sleepersBeforeGap2 = rig.clock.pendingSleeperCount
        for pos in [4, 3, 2] { await Self.sendDepth(rig, reqId: req2, pos: pos, op: 2, side: 1, price: 0, size: 0, venue: "") }
        await Self.sendDepth(rig, reqId: req2, pos: 3, op: 1, side: 1, price: 238.00, size: 100)
        try await rig.until("second book-gap logged") { logSink.bookGapEntries.count == 2 }
        try await rig.until("deferred renewal timer armed") { await rig.broker.hasPendingDepthGapRenewal(for: Self.apple.id) }
        await rig.clock.waitForSleepers(atLeast: sleepersBeforeGap2 + 1)

        // 59 seconds later: STILL no second renewal!
        rig.clock.advance(seconds: 59)
        try await Self.syncWire(rig, price: 221.71)
        #expect(await rig.gateway.requests(named: "MarketDepthRequest").count == 2, "No renewal before the minute is over")
        #expect(logSink.bookGapRenewEntries.count == 1)

        // 1 more second (full 60 seconds elapsed): exactly one renewal fires and restores the whole book.
        rig.clock.advance(seconds: 1)
        try await rig.until("second gap renewed after one minute") { await rig.gateway.requests(named: "MarketDepthRequest").count == 3 }
        try await rig.until("whole book after second gap") {
            guard let book = await Self.lastBook(rig, Self.apple, since: beforeGap2) else { return false }
            return book.bids == Self.expectedLevels(bookAfterGap2Bids) && book.asks == Self.expectedLevels(bookAfterGap2Asks)
        }
        #expect(logSink.bookGapEntries.count == 2)
        #expect(logSink.bookGapRenewEntries.count == 2)
        #expect(await !rig.broker.hasPendingDepthGapRenewal(for: Self.apple.id), "No timer left once healthy again")

        await rig.end()
    }

    // MARK: - Test 4: 500 random changes of a busy book over a 1102

    @Test("A183-4: 500 random changes of a busy book over 1102 end equal to a book built from the new request alone")
    func fiveHundredRandomChangesOver1102EqualNewRequestAlone() async throws {
        let rows = 5
        var rng = A183SplitMix64(state: 0xA183_2026_1226)
        let venues = ["NASDAQ", "ARCA", "BATS", "IEX", "EDGX"]

        let logSink = A183LogCollector()
        let transportBox = Mutex<SteeringTransport?>(nil)
        let rig = await BrokerRig(keelLog: KeelLog(sink: logSink), wrap: { inner in
            let wrapped = SteeringTransport(inner)
            transportBox.withLock { $0 = wrapped }
            return wrapped
        })
        try await rig.broker.connect()
        await rig.broker.subscribeQuotes([Self.apple])
        await rig.broker.subscribeDepth(Self.apple, rows: rows)
        try await rig.until("initial book whole") { await Self.lastBook(rig, Self.apple)?.bids.count == rows }
        let oldReqId = try #require(await rig.gateway.requests(named: "MarketDepthRequest").last?.integer("reqId"))

        // Pre-generate 500 changes:
        // - 100 old-request changes before resetBook()
        // - 80 old-request changes between resetBook() and renewMarketDepth
        // - 40 old-request changes after CancelMarketDepth was read by gateway
        // - 280 changes on the new request interleaved with 60 extra stray old-request changes (total 560 wire depth frames, 500+ across 1102)
        struct DepthDelta: Sendable { let pos: Int; let op: Int; let side: Int; let price: Double; let size: Int; let venue: String }
        func randomOldDelta() -> DepthDelta {
            let side = rng.int(in: 0...1)
            let op = rng.int(in: 0...2)
            let pos = rng.int(in: -1...(rows + 1))
            let price = (side == 1 ? 200.0 : 205.0) + Double(rng.int(in: 1...99)) * 0.01
            return DepthDelta(pos: pos, op: op, side: side, price: price, size: rng.int(in: 100...900), venue: venues[rng.int(in: 0...4)])
        }

        let beforeResetOld = (0..<100).map { _ in randomOldDelta() }
        let betweenHookOld = (0..<80).map { _ in randomOldDelta() }
        let afterCancelOld = (0..<40).map { _ in randomOldDelta() }

        // Build 280 legal changes for the new request + reference model.
        var refBids: [DepthLevel] = []
        var refAsks: [DepthLevel] = []
        var refBidsBegun = false
        var refAsksBegun = false
        var newRequestDeltas: [(delta: DepthDelta, strayOld: DepthDelta?)] = []
        for step in 0..<280 {
            let side = (step == 0) ? 1 : (step == 1) ? 0 : rng.int(in: 0...1)
            let isBid = (side == 1)
            let begun = isBid ? refBidsBegun : refAsksBegun
            var levels = isBid ? refBids : refAsks
            let count = levels.count

            let op: Int
            let pos: Int
            if !begun {
                op = 0; pos = 0
            } else {
                switch rng.int(in: 0...9) {
                case 0: op = rng.int(in: 0...2); pos = -1
                case 1: op = rng.int(in: 0...2); pos = rng.int(in: rows...(rows + 1))
                case 2...4: op = 0; pos = count == 0 ? 0 : rng.int(in: 0...min(count, rows - 1))
                case 5...7: op = 1; pos = rng.int(in: 0...min(count, rows - 1))
                default: op = 2; pos = rng.int(in: 0...min(count, rows - 1))
                }
            }
            let price = (isBid ? 225.00 : 228.00) + Double(rng.int(in: 1...199)) * 0.01
            let size = rng.int(in: 100...900)
            let venue = venues[rng.int(in: 0...4)]

            if pos >= 0 {
                if !begun {
                    if op == 0 && pos == 0 {
                        if isBid { refBidsBegun = true } else { refAsksBegun = true }
                        levels.insert(DepthLevel(price: price, size: size, marketMaker: venue), at: 0)
                    }
                } else if pos < rows {
                    switch op {
                    case 0:
                        levels.insert(DepthLevel(price: price, size: size, marketMaker: venue), at: pos)
                        if levels.count > rows { levels.removeLast(levels.count - rows) }
                    case 1:
                        let lvl = DepthLevel(price: price, size: size, marketMaker: venue)
                        if pos == levels.count { levels.append(lvl) } else { levels[pos] = lvl }
                    case 2:
                        if pos < levels.count { levels.remove(at: pos) }
                    default: break
                    }
                }
                if isBid { refBids = levels } else { refAsks = levels }
            }
            let stray: DepthDelta? = (step % 4 == 0) ? randomOldDelta() : nil
            newRequestDeltas.append((DepthDelta(pos: pos, op: op, side: side, price: price, size: size, venue: venue), stray))
        }
        // Guarantee non-empty final reference book by ensuring at least one bid and ask if random deletes emptied a side.
        if refBids.isEmpty {
            let d = DepthDelta(pos: 0, op: 0, side: 1, price: 226.50, size: 300, venue: "NASDAQ")
            refBids.append(DepthLevel(price: d.price, size: d.size, marketMaker: d.venue))
            newRequestDeltas.append((d, nil))
        }
        if refAsks.isEmpty {
            let d = DepthDelta(pos: 0, op: 0, side: 0, price: 228.50, size: 300, venue: "ARCA")
            refAsks.append(DepthLevel(price: d.price, size: d.size, marketMaker: d.venue))
            newRequestDeltas.append((d, nil))
        }

        // Lose server (1100), clear gateway's automatic book so our scripted 500 changes drive the new request exclusively.
        await rig.gateway.loseServer()
        try await rig.until("disconnected upstream") { await !rig.broker.connectionState().isConnected }
        await rig.gateway.setBook("AAPL", bids: [], asks: [])
        let after1100 = await rig.log.count

        // Hook between resetBook() and client.renewMarketDepth.
        await rig.broker.setBeforeDepthRenew { contractId in
            guard contractId == Self.apple.id else { return }
            for d in betweenHookOld {
                await Self.sendDepth(rig, reqId: oldReqId, pos: d.pos, op: d.op, side: d.side, price: d.price, size: Decimal(d.size), venue: d.venue)
            }
            try? await Self.syncWire(rig, price: 221.81)
        }

        await rig.gateway.holdBackOrders(true)
        await rig.gateway.restoreServer(keepingData: true)
        await rig.gateway.waitForRequest("AllOpenOrdersRequest", count: 2)

        for d in beforeResetOld {
            await Self.sendDepth(rig, reqId: oldReqId, pos: d.pos, op: d.op, side: d.side, price: d.price, size: Decimal(d.size), venue: d.venue)
        }
        try await Self.syncWire(rig, price: 221.80)

        let transport = try #require(transportBox.withLock { $0 })
        transport.armHoldNextReqMktDepth()
        await rig.gateway.holdBackOrders(false)

        await rig.gateway.waitForRequest("CancelMarketDepth", count: 1)
        try await transport.waitUntilReqMktDepthHeld()

        for d in afterCancelOld {
            await Self.sendDepth(rig, reqId: oldReqId, pos: d.pos, op: d.op, side: d.side, price: d.price, size: Decimal(d.size), venue: d.venue)
        }
        try await Self.syncWire(rig, price: 221.82)

        transport.releaseHeldReqMktDepth()
        try await rig.until("new depth requested") { await rig.gateway.requests(named: "MarketDepthRequest").count == 2 }
        let newReqId = try #require(await rig.gateway.requests(named: "MarketDepthRequest").last?.integer("reqId"))
        try await rig.until("connected again") { await rig.broker.connectionState().isConnected }

        for entry in newRequestDeltas {
            if let stray = entry.strayOld {
                await Self.sendDepth(rig, reqId: oldReqId, pos: stray.pos, op: stray.op, side: stray.side, price: stray.price, size: Decimal(stray.size), venue: stray.venue)
            }
            let d = entry.delta
            await Self.sendDepth(rig, reqId: newReqId, pos: d.pos, op: d.op, side: d.side, price: d.price, size: Decimal(d.size), venue: d.venue)
        }
        try await Self.syncWire(rig, price: 221.83)

        let finalBook = try #require(await Self.lastBook(rig, Self.apple, since: after1100))
        #expect(finalBook.bids == refBids)
        #expect(finalBook.asks == refAsks)
        #expect(logSink.bookGapEntries.isEmpty)
        #expect(await rig.gateway.requests(named: "MarketDepthRequest").count == 2)

        await rig.end()
    }

    @Test("A183 rule check: newer reqId starts anew without resetBook (even from lostBeginning or populated book), older reqId changes nothing")
    func newerReqIdSelfResetsWithoutResetBookAndOlderReqIdIsPassedOver() {
        var line: IBBroker.DepthLine? = IBBroker.DepthLine(contract: Self.apple, rows: 5)
        // Build a populated book on reqId 10.
        #expect(IBBroker.apply(IBMarketDepthRow(position: 0, operation: 0, side: 1, price: 100, size: 200), reqId: 10, to: &line) == .updated)
        #expect(IBBroker.apply(IBMarketDepthRow(position: 1, operation: 0, side: 1, price: 99, size: 300), reqId: 10, to: &line) == .updated)
        #expect(IBBroker.apply(IBMarketDepthRow(position: 0, operation: 0, side: 0, price: 101, size: 150), reqId: 10, to: &line) == .updated)

        // Older reqId 9 does nothing (no gap, no state change).
        #expect(IBBroker.apply(IBMarketDepthRow(position: 4, operation: 1, side: 1, price: 88, size: 999), reqId: 9, to: &line) == .ignored)
        #expect(line?.bids.map(\.price) == [100, 99])
        #expect(line?.asks.map(\.price) == [101])
        #expect(line?.lostBeginning == false)

        // Newer reqId 11 starts anew by itself WITHOUT resetBook() having been called.
        #expect(IBBroker.apply(IBMarketDepthRow(position: 0, operation: 0, side: 1, price: 200, size: 500), reqId: 11, to: &line) == .updated)
        #expect(line?.reqId == 11)
        #expect(line?.bids.map(\.price) == [200])
        #expect(line?.asks.isEmpty == true)

        // Older reqId 10 is now passed over completely.
        #expect(IBBroker.apply(IBMarketDepthRow(position: 3, operation: 1, side: 1, price: 95, size: 100), reqId: 10, to: &line) == .ignored)
        #expect(line?.bids.map(\.price) == [200])
        #expect(line?.lostBeginning == false)

        // True gap within reqId 11 sets lostBeginning; same reqId 11 insert at 0 stays empty; newer reqId 12 starts anew.
        #expect(IBBroker.apply(IBMarketDepthRow(position: 3, operation: 1, side: 1, price: 195, size: 100), reqId: 11, to: &line) == .lostBeginning(side: "bid", place: 3, count: 1))
        #expect(line?.lostBeginning == true)
        #expect(IBBroker.apply(IBMarketDepthRow(position: 0, operation: 0, side: 1, price: 201, size: 100), reqId: 11, to: &line) == .ignored)
        #expect(line?.bids.isEmpty == true)
        #expect(IBBroker.apply(IBMarketDepthRow(position: 0, operation: 0, side: 1, price: 300, size: 400), reqId: 12, to: &line) == .updated)
        #expect(line?.reqId == 12)
        #expect(line?.lostBeginning == false)
        #expect(line?.bids.map(\.price) == [300])
    }
}
