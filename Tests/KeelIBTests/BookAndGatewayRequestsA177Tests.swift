import Foundation
import Synchronization
import Testing
import KeelDomain
import KeelSimulate
import KeelStorage
import KeelTestSupport
import KeelWire
@testable import KeelCore
@testable import KeelIB
@testable import KeelMock

private final class BookLogCollector: LogSink {
    private let state = Mutex<(entries: [LogEntry], number: Int)>(([], 0))

    var bookGapEntries: [LogEntry] {
        state.withLock { $0.entries.filter { $0.kind == .line && $0.event == "book-gap" } }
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

private struct SplitMix64 {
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

@Suite("A177 — Incomplete books after a lost beginning, Gateway request parity, and bounded broker memory", .serialized, .timeLimit(.minutes(2)))
struct BookAndGatewayRequestsA177Tests {
    private static let apple = try! Contract.stock("AAPL")
    private static let nvidia = try! Contract.stock("NVDA")
    private static let msft = try! Contract.stock("MSFT")

    // MARK: - Added #2: A book that lost its beginning is no book

    @Test("A book whose beginning was lost followed by ten changes is treated as no data until reset and rebuilt whole")
    @MainActor
    func bookWithLostBeginningAndTenChangesIsNoBook() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a177-lost-book")
        defer { try? FileManager.default.removeItem(at: root) }

        let rig = try await BrokerRig.connected()
        // Suppress the initial rows so the Gateway sends no beginning on subscribeDepth.
        await rig.gateway.setBook("AAPL", bids: [], asks: [])

        let disk = try DiskStore(rootDirectory: root, clock: rig.clock)
        let store = try KeelStore(broker: rig.broker, clock: rig.clock, diskStore: disk, effects: .silent())
        try await store.start()
        await store.selectSymbol("AAPL", page: .trade)
        store.market.setNeeds([.book(Self.apple, rows: 5)], for: .tradeBook)
        try await rig.until("depth requested") { await rig.gateway.requests(named: "MarketDepthRequest").count == 1 }
        let reqId = try #require(await rig.gateway.requests(named: "MarketDepthRequest").first?.integer("reqId"))

        let eventStart = await rig.log.count

        // Send 10 incremental changes after a lost initial book:
        // updates, deletes, inserts beyond count, AND an insert at position 0 after the book is already known to have lost its beginning.
        let tenChanges: [(pos: Int, op: Int, side: Int, price: Double, size: Decimal, venue: String)] = [
            (0, 1, 1, 221.20, 300, "NASDAQ"), // update bid 0 (missing) -> proves beginning lost
            (2, 1, 0, 221.32, 400, "ARCA"),   // update ask 2
            (3, 0, 1, 221.17, 500, "BATS"),   // insert bid 3 beyond empty book
            (1, 2, 1, 0, 0, ""),              // delete bid 1
            (0, 0, 1, 221.21, 200, "IEX"),    // insert bid 0 AFTER beginning was lost -> still not whole!
            (0, 0, 0, 221.29, 250, "NASDAQ"), // insert ask 0 AFTER beginning was lost -> still not whole!
            (1, 1, 1, 221.19, 100, "ARCA"),   // update bid 1
            (2, 0, 0, 221.31, 600, "BATS"),   // insert ask 2
            (0, 1, 1, 221.22, 350, "NASDAQ"), // update bid 0
            (0, 2, 0, 0, 0, "")               // delete ask 0
        ]
        for change in tenChanges {
            await rig.gateway.say(WireMessage("MarketDepthL2", [
                "reqId": reqId,
                "marketDepthData": WireMessage("MarketDepthData", [
                    "position": change.pos, "operation": change.op, "side": change.side,
                    "price": change.price, "size": change.size, "marketMaker": change.venue, "isSmartDepth": true
                ])
            ]))
        }
        // Synchronize through the wire using an unrelated trade so all 10 depth messages are guaranteed processed.
        await rig.gateway.trade("AAPL", price: 221.25)
        try await rig.until("trade synced") { await rig.log.since(eventStart).contains { if case .quoteUpdated(Self.apple.id, let q) = $0 { q.last == 221.25 } else { false } } }
        await store.flushBrokerEvents()

        // Zero corrupted/partial depthUpdated events published.
        let depthEvents = await rig.log.since(eventStart).compactMap { event -> OrderBookSnapshot? in
            if case .depthUpdated(Self.apple.id, let book) = event { book } else { nil }
        }
        #expect(depthEvents.isEmpty, "No partial book should be published after a lost beginning: \(depthEvents)")
        #expect(store.market.book(Self.apple).value == nil, "MarketHub must treat lost-beginning book as no data (.waiting)")

        let detailVM = store.tradeDetailViewModelImmediate(box: ChartBox(x: 0, y: 0, width: 900, height: 312))
        #expect(detailVM.book.isUnavailable)
        #expect(detailVM.book.bids.isEmpty && detailVM.book.asksTop.isEmpty)
        #expect(detailVM.book.spreadText == nil)
        #expect(detailVM.book.unavailableMessage == store.localizer.string("detail.book.loading"))

        // A183: a true gap triggers a renewal to a new reqId. Wait for that renewal and verify IBKR resetting (317)
        // and sending a clean whole beginning on the active reqId restores the book.
        try await rig.until("gap triggered renewal") { await rig.gateway.requests(named: "MarketDepthRequest").count == 2 }
        let activeReqId = try #require(await rig.gateway.requests(named: "MarketDepthRequest").last?.integer("reqId"))
        #expect(activeReqId > reqId)

        // Now IBKR resets the active book (317) and sends a clean whole beginning (positions 0..1 on each side).
        await rig.gateway.notify(317, "Market depth data has been RESET. Please empty deep book contents before applying any new entries.", id: activeReqId)
        for (pos, price) in [(0, 221.20), (1, 221.19)] {
            await rig.gateway.say(WireMessage("MarketDepthL2", [
                "reqId": activeReqId,
                "marketDepthData": WireMessage("MarketDepthData", [
                    "position": pos, "operation": 0, "side": 1,
                    "price": price, "size": Decimal(300), "marketMaker": "NASDAQ", "isSmartDepth": true
                ])
            ]))
        }
        for (pos, price) in [(0, 221.30), (1, 221.31)] {
            await rig.gateway.say(WireMessage("MarketDepthL2", [
                "reqId": activeReqId,
                "marketDepthData": WireMessage("MarketDepthData", [
                    "position": pos, "operation": 0, "side": 0,
                    "price": price, "size": Decimal(400), "marketMaker": "ARCA", "isSmartDepth": true
                ])
            ]))
        }
        try await rig.until("whole book restored") {
            guard let book = store.market.book(Self.apple).value else { return false }
            return book.bids.count == 2 && book.asks.count == 2
        }
        let restoredVM = store.tradeDetailViewModelImmediate(box: ChartBox(x: 0, y: 0, width: 900, height: 312))
        #expect(!restoredVM.book.isUnavailable)
        #expect(restoredVM.book.bids.count == 2 && restoredVM.book.asksTop.count == 2)
        #expect(restoredVM.book.spreadText != nil)

        await store.shutdown()
        await rig.end()
    }

    @Test("When an insert at position 0 arrives first and an out-of-range delta follows, the partial row is retracted to no data")
    @MainActor
    func partialInsertFollowedByOutOfRangeDeltaRetractsToWaiting() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a177-retract-book")
        defer { try? FileManager.default.removeItem(at: root) }

        let rig = try await BrokerRig.connected()
        await rig.gateway.setBook("AAPL", bids: [], asks: [])

        let disk = try DiskStore(rootDirectory: root, clock: rig.clock)
        let store = try KeelStore(broker: rig.broker, clock: rig.clock, diskStore: disk, effects: .silent())
        try await store.start()
        await store.selectSymbol("AAPL", page: .trade)
        store.market.setNeeds([.book(Self.apple, rows: 5)], for: .tradeBook)
        try await rig.until("depth requested") { await rig.gateway.requests(named: "MarketDepthRequest").count == 1 }
        let reqId = try #require(await rig.gateway.requests(named: "MarketDepthRequest").first?.integer("reqId"))

        // Change 1: insert at 0 (looks plausible alone); Change 2: update at 2 (proves beginning was lost), then 8 more changes.
        await rig.gateway.say(WireMessage("MarketDepthL2", [
            "reqId": reqId,
            "marketDepthData": WireMessage("MarketDepthData", [
                "position": 0, "operation": 0, "side": 1, "price": 221.20, "size": Decimal(100), "marketMaker": "IEX", "isSmartDepth": true
            ])
        ]))
        try await rig.until("row 0 temporarily present") { store.market.book(Self.apple).value?.bids.count == 1 }

        for i in 0..<9 {
            let pos = (i == 0) ? 2 : (i % 3)
            let op = (i == 0) ? 1 : (i % 3)
            await rig.gateway.say(WireMessage("MarketDepthL2", [
                "reqId": reqId,
                "marketDepthData": WireMessage("MarketDepthData", [
                    "position": pos, "operation": op, "side": i % 2, "price": 221.10 + Double(i) * 0.01, "size": Decimal(200),
                    "marketMaker": "NASDAQ", "isSmartDepth": true
                ])
            ]))
        }
        try await rig.until("retracted to waiting") { store.market.book(Self.apple).value == nil }
        let detailVM = store.tradeDetailViewModelImmediate(box: ChartBox(x: 0, y: 0, width: 900, height: 312))
        #expect(detailVM.book.isUnavailable)
        #expect(detailVM.book.bids.isEmpty && detailVM.book.asksTop.isEmpty)
        #expect(detailVM.book.unavailableMessage == store.localizer.string("detail.book.loading"))

        await store.shutdown()
        await rig.end()
    }

    // MARK: - Round 2 Point 1: A healthy book must never go blank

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

    private static func syncBookWire(_ rig: BrokerRig, price: Double) async throws {
        let start = await rig.log.count
        await rig.gateway.trade("AAPL", price: price)
        try await rig.until("wire synced at \(price)") {
            await rig.log.since(start).contains {
                if case .quoteUpdated(Self.apple.id, let q) = $0 { q.last == price } else { false }
            }
        }
    }

    @Test("Round 2 (a): 5 rows asked for, 5 there, insert at 0, then delete at 5, update at 5 -> right five rows stand")
    func healthyBookInsertAtZeroThenDeleteAndUpdateAtLimit() async throws {
        let logSink = BookLogCollector()
        let rig = try await BrokerRig.connected(keelLog: KeelLog(sink: logSink))
        await rig.gateway.setBook("AAPL", bids: [], asks: [])
        await rig.broker.subscribeQuotes([Self.apple])
        await rig.broker.subscribeDepth(Self.apple, rows: 5)
        try await rig.until("depth requested") { await rig.gateway.requests(named: "MarketDepthRequest").count == 1 }
        let reqId = try #require(await rig.gateway.requests(named: "MarketDepthRequest").first?.integer("reqId"))

        let bidPrices = [221.20, 221.19, 221.18, 221.17, 221.16]
        let askPrices = [221.30, 221.31, 221.32, 221.33, 221.34]
        for i in 0..<5 {
            await Self.sendDepth(rig, reqId: reqId, pos: i, op: 0, side: 1, price: bidPrices[i], size: Decimal(100 + i))
            await Self.sendDepth(rig, reqId: reqId, pos: i, op: 0, side: 0, price: askPrices[i], size: Decimal(200 + i))
        }
        // Insert new best bid at 0 (pushes old index 4 off the 5-row window), then delete at 5 and update at 5.
        await Self.sendDepth(rig, reqId: reqId, pos: 0, op: 0, side: 1, price: 221.21, size: 150)
        await Self.sendDepth(rig, reqId: reqId, pos: 5, op: 2, side: 1, price: 0, size: 0, venue: "")
        await Self.sendDepth(rig, reqId: reqId, pos: 5, op: 1, side: 1, price: 221.10, size: 999)
        await Self.sendDepth(rig, reqId: reqId, pos: -1, op: 1, side: 1, price: 221.00, size: 1)
        try await Self.syncBookWire(rig, price: 221.25)

        let events = await rig.log.since(0).compactMap { ev -> OrderBookSnapshot? in
            if case .depthUpdated(Self.apple.id, let b) = ev { b } else { nil }
        }
        let latest = try #require(events.last)
        #expect(latest.bids.map(\.price) == [221.21, 221.20, 221.19, 221.18, 221.17])
        #expect(latest.asks.map(\.price) == askPrices)
        #expect(logSink.bookGapEntries.isEmpty)
        await rig.end()
    }

    @Test("Round 2 (b): after insert at 0 with a full side, delete at 2 then update at 4 yields five rows, none twice")
    func healthyBookInsertAtZeroDeleteAtTwoUpdateAtFour() async throws {
        let logSink = BookLogCollector()
        let rig = try await BrokerRig.connected(keelLog: KeelLog(sink: logSink))
        await rig.gateway.setBook("AAPL", bids: [], asks: [])
        await rig.broker.subscribeQuotes([Self.apple])
        await rig.broker.subscribeDepth(Self.apple, rows: 5)
        try await rig.until("depth requested") { await rig.gateway.requests(named: "MarketDepthRequest").count == 1 }
        let reqId = try #require(await rig.gateway.requests(named: "MarketDepthRequest").first?.integer("reqId"))

        for (i, px) in [221.20, 221.19, 221.18, 221.17, 221.16].enumerated() {
            await Self.sendDepth(rig, reqId: reqId, pos: i, op: 0, side: 1, price: px)
        }
        await Self.sendDepth(rig, reqId: reqId, pos: 0, op: 0, side: 1, price: 221.21)
        await Self.sendDepth(rig, reqId: reqId, pos: 2, op: 2, side: 1, price: 0, size: 0, venue: "")
        await Self.sendDepth(rig, reqId: reqId, pos: 4, op: 1, side: 1, price: 221.16)
        try await Self.syncBookWire(rig, price: 221.28)

        let latest = try #require(await rig.log.since(0).compactMap { ev -> OrderBookSnapshot? in
            if case .depthUpdated(Self.apple.id, let b) = ev { b } else { nil }
        }.last)
        #expect(latest.bids.map(\.price) == [221.21, 221.20, 221.18, 221.17, 221.16])
        #expect(Set(latest.bids.map(\.price)).count == 5)
        #expect(logSink.bookGapEntries.isEmpty)
        await rig.end()
    }

    @Test("Round 2 (c): all rows of one side deleted, delete at 0 once more, insert at 0 -> side is back and other side never left")
    func healthyBookOneSideEmptiedExtraDeleteThenRebuiltKeepsOtherSide() async throws {
        let logSink = BookLogCollector()
        let rig = try await BrokerRig.connected(keelLog: KeelLog(sink: logSink))
        await rig.gateway.setBook("AAPL", bids: [], asks: [])
        await rig.broker.subscribeQuotes([Self.apple])
        await rig.broker.subscribeDepth(Self.apple, rows: 5)
        try await rig.until("depth requested") { await rig.gateway.requests(named: "MarketDepthRequest").count == 1 }
        let reqId = try #require(await rig.gateway.requests(named: "MarketDepthRequest").first?.integer("reqId"))

        await Self.sendDepth(rig, reqId: reqId, pos: 0, op: 0, side: 0, price: 221.30)
        await Self.sendDepth(rig, reqId: reqId, pos: 1, op: 0, side: 0, price: 221.31)
        await Self.sendDepth(rig, reqId: reqId, pos: 0, op: 0, side: 1, price: 221.20)
        await Self.sendDepth(rig, reqId: reqId, pos: 1, op: 0, side: 1, price: 221.19)
        try await Self.syncBookWire(rig, price: 221.24)
        let afterInit = await rig.log.count

        await Self.sendDepth(rig, reqId: reqId, pos: 0, op: 2, side: 1, price: 0, size: 0, venue: "")
        await Self.sendDepth(rig, reqId: reqId, pos: 0, op: 2, side: 1, price: 0, size: 0, venue: "")
        await Self.sendDepth(rig, reqId: reqId, pos: 0, op: 2, side: 1, price: 0, size: 0, venue: "")
        await Self.sendDepth(rig, reqId: reqId, pos: 0, op: 0, side: 1, price: 221.22)
        try await Self.syncBookWire(rig, price: 221.27)

        let books = await rig.log.since(afterInit).compactMap { ev -> OrderBookSnapshot? in
            if case .depthUpdated(Self.apple.id, let b) = ev { b } else { nil }
        }
        #expect(!books.isEmpty)
        #expect(books.allSatisfy { $0.asks.map(\.price) == [221.30, 221.31] }, "Ask side must never leave the screen")
        #expect(books.last?.bids.map(\.price) == [221.22])
        #expect(logSink.bookGapEntries.isEmpty)
        await rig.end()
    }

    @Test("Round 2 (d): a true gap empties the book and logs one book-gap line with symbol, side, place, and count")
    @MainActor
    func trueGapEmptiesBookAndLogsOnce() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a177-true-gap")
        defer { try? FileManager.default.removeItem(at: root) }

        let logSink = BookLogCollector()
        let rig = try await BrokerRig.connected(keelLog: KeelLog(sink: logSink))
        await rig.gateway.setBook("AAPL", bids: [], asks: [])

        let disk = try DiskStore(rootDirectory: root, clock: rig.clock)
        let store = try KeelStore(broker: rig.broker, clock: rig.clock, diskStore: disk, effects: .silent())
        try await store.start()
        await store.selectSymbol("AAPL", page: .trade)
        store.market.setNeeds([.book(Self.apple, rows: 5)], for: .tradeBook)
        try await rig.until("depth requested") { await rig.gateway.requests(named: "MarketDepthRequest").count == 1 }
        let reqId = try #require(await rig.gateway.requests(named: "MarketDepthRequest").first?.integer("reqId"))

        await Self.sendDepth(rig, reqId: reqId, pos: 0, op: 0, side: 1, price: 221.20)
        await Self.sendDepth(rig, reqId: reqId, pos: 1, op: 0, side: 1, price: 221.19)
        await Self.sendDepth(rig, reqId: reqId, pos: 0, op: 0, side: 0, price: 221.30)
        await Self.sendDepth(rig, reqId: reqId, pos: 1, op: 0, side: 0, price: 221.31)
        try await rig.until("initial book ready") { store.market.book(Self.apple).value?.bids.count == 2 }

        // Passed-over negative place does not break the book or log.
        await Self.sendDepth(rig, reqId: reqId, pos: -1, op: 1, side: 1, price: 221.00)
        // True gap: place 3 > count 2 (< rows 5) -> gives up book and logs ONCE.
        await Self.sendDepth(rig, reqId: reqId, pos: 3, op: 1, side: 1, price: 221.15)
        // Subsequent deltas must not log again or revive the book.
        await Self.sendDepth(rig, reqId: reqId, pos: 4, op: 0, side: 1, price: 221.14)
        await Self.sendDepth(rig, reqId: reqId, pos: 0, op: 0, side: 1, price: 221.21)
        try await rig.until("book retracted on true gap") { store.market.book(Self.apple).value == nil }

        let gapLogs = logSink.bookGapEntries
        #expect(gapLogs.count == 1, "Expected exactly one book-gap log entry, got \(gapLogs.count)")
        let fields = Dictionary(uniqueKeysWithValues: (gapLogs.first?.fields.all ?? []).map { ($0.key, $0.value) })
        #expect(fields["symbol"]?.text == "AAPL")
        #expect(fields["side"]?.text == "bid")
        #expect(fields["place"]?.integer == 3)
        #expect(fields["count"]?.integer == 2)

        await store.shutdown()
        await rig.end()
    }

    @Test("Round 2 (e): 2,000 random legal depth changes over wire match reference model and never blank the book")
    func twoThousandRandomLegalDepthChangesMatchReferenceModel() async throws {
        let rows = 5
        var rng = SplitMix64(state: 0xA177_2026_1226)
        var refBids: [DepthLevel] = []
        var refAsks: [DepthLevel] = []
        var refBidsBegun = false
        var refAsksBegun = false
        var directLine: IBBroker.DepthLine? = IBBroker.DepthLine(contract: Self.apple, rows: rows)

        let logSink = BookLogCollector()
        let rig = try await BrokerRig.connected(keelLog: KeelLog(sink: logSink))
        await rig.gateway.setBook("AAPL", bids: [], asks: [])
        await rig.broker.subscribeQuotes([Self.apple])
        await rig.broker.subscribeDepth(Self.apple, rows: rows)
        try await rig.until("depth requested") { await rig.gateway.requests(named: "MarketDepthRequest").count == 1 }
        let reqId = try #require(await rig.gateway.requests(named: "MarketDepthRequest").first?.integer("reqId"))

        let venues = ["NASDAQ", "ARCA", "BATS", "IEX", "EDGX"]

        for step in 0..<2_000 {
            let side = (step == 0) ? 1 : (step == 1) ? 0 : rng.int(in: 0...1)
            let isBid = (side == 1)
            let begun = isBid ? refBidsBegun : refAsksBegun
            var levels = isBid ? refBids : refAsks
            let count = levels.count

            let op: Int
            let pos: Int
            if !begun {
                // Legal beginning: insert at 0 (or occasional negative place which is passed over).
                op = 0
                pos = 0
            } else {
                let kind = rng.int(in: 0...9)
                switch kind {
                case 0: // negative place -> passed over
                    op = rng.int(in: 0...2)
                    pos = -1
                case 1: // at or above rows -> passed over
                    op = rng.int(in: 0...2)
                    pos = rng.int(in: rows...(rows + 2))
                case 2...4: // insert at 0...count
                    op = 0
                    pos = count == 0 ? 0 : rng.int(in: 0...min(count, rows - 1))
                case 5...7: // update at 0...min(count, rows - 1) (includes append when pos == count < rows)
                    op = 1
                    pos = rng.int(in: 0...min(count, rows - 1))
                default: // delete at 0...min(count, rows - 1) (includes no-op delete at pos == count)
                    op = 2
                    pos = rng.int(in: 0...min(count, rows - 1))
                }
            }

            let price = isBid
                ? (220.00 + Double(rng.int(in: 1...199)) * 0.01)
                : (222.00 + Double(rng.int(in: 1...199)) * 0.01)
            let size = rng.int(in: 100...900)
            let venue = venues[rng.int(in: 0...(venues.count - 1))]

            // Independent reference step.
            if pos >= 0 {
                if !begun {
                    if op == 0 && pos == 0 {
                        if isBid { refBidsBegun = true } else { refAsksBegun = true }
                        levels.insert(DepthLevel(price: price, size: size, marketMaker: venue), at: 0)
                        if levels.count > rows { levels.removeLast(levels.count - rows) }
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
                    default:
                        break
                    }
                }
                if isBid { refBids = levels } else { refAsks = levels }
            }

            // Step-by-step check on IBBroker.apply + wire frame through MockGateway.
            let wireRow = IBMarketDepthRow(
                position: Int32(pos),
                operation: Int32(op),
                side: Int32(side),
                price: price,
                size: Decimal(size),
                marketMaker: venue,
                isSmartDepth: true
            )
            let outcome = IBBroker.apply(wireRow, to: &directLine)
            if case .lostBeginning = outcome {
                Issue.record("Legal change at step \(step) (op=\(op), pos=\(pos), side=\(side), count=\(count)) must never lose book")
            }
            #expect(directLine?.lostBeginning == false)
            #expect(directLine?.bids == refBids)
            #expect(directLine?.asks == refAsks)

            await Self.sendDepth(rig, reqId: reqId, pos: pos, op: op, side: side, price: price, size: Decimal(size), venue: venue)
        }

        // Sync the wire and verify the book never emitted a reset/blank snapshot and matches the reference model.
        try await Self.syncBookWire(rig, price: 221.29)
        let allBooks = await rig.log.since(0).compactMap { ev -> OrderBookSnapshot? in
            if case .depthUpdated(Self.apple.id, let b) = ev { b } else { nil }
        }
        #expect(!allBooks.isEmpty)
        #expect(allBooks.allSatisfy { $0.isFullDepthSubscribed }, "Healthy book must never emit a blank reset snapshot")
        let latest = try #require(allBooks.last)
        #expect(latest.bids == refBids)
        #expect(latest.asks == refAsks)
        #expect(logSink.bookGapEntries.isEmpty)
        await rig.end()
    }

    // MARK: - Round 2 Point 2: Weekend frozen quote timestamp & Option chain merging

    @Test("Round 2 Point 2: weekend frozen option quote arriving after chain fetch merges bid, ask, and Greeks and preserves trade timestamp")
    @MainActor
    func weekendFrozenOptionQuoteMergesIntoChainAndPreservesTradeTime() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a177-frozen-chain")
        defer { try? FileManager.default.removeItem(at: root) }

        let fridayClose = TradeDate(year: 2026, month: 12, day: 11).easternDate(minuteOfDay: 16 * 60)
        let saturdayMorning = TradeDate(year: 2026, month: 12, day: 12).easternDate(minuteOfDay: 11 * 60)
        let clock = TestClock(now: saturdayMorning)
        let broker = SimulatedBroker(clock: clock)
        let disk = try DiskStore(rootDirectory: root, clock: clock)
        let hub = MarketHub(broker: broker, clock: clock, diskStore: disk)
        await hub.start()

        let opt = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 185, right: .call, conId: 48_157_470)
        let legFromChain = OptionChainQuote(bid: 5.00, ask: 5.20, mid: 5.10, last: 5.10)
            .standing(since: saturdayMorning, because: .notYet)

        // Advance clock by 2 seconds after chain fetch; quote is frozen with Friday close lastTradeTimestamp.
        clock.advance(by: .seconds(2))
        let frozenGreeks = OptionGreeks(impliedVolatility: 0.44, delta: 0.54, gamma: 0.03, theta: -0.09, vega: 0.13, optionPrice: 5.30, underlyingPrice: 184.35)
        let frozenQuote = Quote(
            symbol: "NVDA", last: 5.30, bid: 5.25, ask: 5.35, greeks: frozenGreeks,
            feedKind: .frozen, lastTradeTimestamp: fridayClose
        )
        hub.handle(.quoteUpdated(contractId: opt.id, quote: frozenQuote))

        let reading = hub.quote(opt)
        #expect(reading.asOf == clock.now, "MarketReading.asOf stays arrival time (now), not Friday close")
        #expect(reading.value?.lastTradeTimestamp == fridayClose, "Quote keeps its own trade timestamp")
        #expect(reading.value?.feedKind == MarketDataFeedKind.frozen)

        let merged = MarketHub.mergingQuote(frozenQuote, into: legFromChain, asOf: try #require(reading.asOf))
        #expect(merged.bid == 5.25 && merged.ask == 5.35 && merged.delta == 0.54 && merged.impliedVolatility == 0.44)

        // Where neither IBKR nor Keel knows a standing moment, nothing is invented.
        #expect(Localizer.english.frozenSince(nil, now: clock.now) == Localizer.english.string("phrase.frozen"))
        await hub.stop()
    }

    private static func drainInitialEvents(from feed: BrokerEventFeed) async -> [BrokerEvent] {
        let mark = feed.mark()
        let collected = Mutex<[BrokerEvent]>([])
        let reader = Task {
            for await event in feed.events {
                collected.withLock { $0.append(event) }
            }
        }
        while !mark() {
            await Task.yield()
        }
        reader.cancel()
        _ = await reader.value
        return collected.withLock { $0 }
    }

    // MARK: - Added #3: Ask the Gateway for nothing more

    @Test("Gateway request counts for quotes, books, and prints are exact across start, extra listeners, 1102, 1101, and new login")
    func gatewayRequestCountsStayMinimalAcrossLifecycle() async throws {
        let rig = await BrokerRig()

        // Subscribe before connect: 2 quotes (AAPL, NVDA), 1 book (AAPL), 1 tape (AAPL; tape shares AAPL quote line).
        await rig.broker.subscribeQuotes([Self.apple, Self.nvidia])
        await rig.broker.subscribeDepth(Self.apple, rows: 5)
        await rig.broker.subscribeTimeAndSales(Self.apple)

        try await rig.broker.connect()
        try await rig.until("initial lines answered") {
            let mkt = await rig.gateway.requests(named: "MarketDataRequest").count
            let depth = await rig.gateway.requests(named: "MarketDepthRequest").count
            let tape = await rig.gateway.requests(named: "TickByTickRequest").count
            let events = await rig.log.since(0)
            let hasAAPL = events.contains { if case .quoteUpdated(Self.apple.id, let q) = $0 { q.last != nil } else { false } }
            let hasNVDA = events.contains { if case .quoteUpdated(Self.nvidia.id, let q) = $0 { q.last != nil } else { false } }
            let hasBook = events.contains { if case .depthUpdated(Self.apple.id, let b) = $0 { !b.bids.isEmpty } else { false } }
            return mkt == 2 && depth == 1 && tape == 1 && hasAAPL && hasNVDA && hasBook
        }

        let startMkt = await rig.gateway.requests(named: "MarketDataRequest").count
        let startDepth = await rig.gateway.requests(named: "MarketDepthRequest").count
        let startTape = await rig.gateway.requests(named: "TickByTickRequest").count
        #expect(startMkt == 2)
        #expect(startDepth == 1)
        #expect(startTape == 1)

        // Attaching multiple late listeners (events + eventFeed) must send ZERO extra requests to the Gateway.
        let lateFeed = rig.broker.eventFeed()
        let lateStream = rig.broker.events()
        let lateEvents = await Self.drainInitialEvents(from: lateFeed)
        _ = lateStream
        #expect(lateEvents.contains { if case .quoteUpdated(Self.apple.id, let q) = $0 { q.last != nil } else { false } })
        #expect(lateEvents.contains { if case .quoteUpdated(Self.nvidia.id, let q) = $0 { q.last != nil } else { false } })
        #expect(lateEvents.contains { if case .depthUpdated(Self.apple.id, let b) = $0 { !b.bids.isEmpty } else { false } })

        #expect(await rig.gateway.requests(named: "MarketDataRequest").count == startMkt)
        #expect(await rig.gateway.requests(named: "MarketDepthRequest").count == startDepth)
        #expect(await rig.gateway.requests(named: "TickByTickRequest").count == startTape)

        // 1102 (lines kept): 0 new quote requests, 0 new tape requests, 1 book renewal.
        await rig.gateway.loseServer()
        try await rig.until("reconnecting") { await rig.broker.connectionState().isReconnecting }
        await rig.gateway.restoreServer(keepingData: true)
        try await rig.until("back after 1102") { await rig.broker.connectionState().isConnected }
        try await rig.until("book renewed on 1102") { await rig.gateway.requests(named: "MarketDepthRequest").count == startDepth + 1 }
        #expect(await rig.gateway.requests(named: "MarketDataRequest").count == startMkt)
        #expect(await rig.gateway.requests(named: "MarketDepthRequest").count == startDepth + 1)
        #expect(await rig.gateway.requests(named: "TickByTickRequest").count == startTape)

        // 1101 (lines lost): exactly 1 re-request per open line (2 quotes, 1 book, 1 tape).
        let before1101Mkt = await rig.gateway.requests(named: "MarketDataRequest").count
        let before1101Depth = await rig.gateway.requests(named: "MarketDepthRequest").count
        let before1101Tape = await rig.gateway.requests(named: "TickByTickRequest").count
        await rig.gateway.loseServer()
        try await rig.until("reconnecting for 1101") { await rig.broker.connectionState().isReconnecting }
        await rig.gateway.restoreServer(keepingData: false)
        try await rig.until("back after 1101") { await rig.broker.connectionState().isConnected }
        try await rig.until("1101 reopened") {
            let mkt = await rig.gateway.requests(named: "MarketDataRequest").count
            let depth = await rig.gateway.requests(named: "MarketDepthRequest").count
            let tape = await rig.gateway.requests(named: "TickByTickRequest").count
            return mkt == before1101Mkt + 2 && depth == before1101Depth + 1 && tape == before1101Tape + 1
        }
        #expect(await rig.gateway.requests(named: "MarketDataRequest").count == before1101Mkt + 2)
        #expect(await rig.gateway.requests(named: "MarketDepthRequest").count == before1101Depth + 1)
        #expect(await rig.gateway.requests(named: "TickByTickRequest").count == before1101Tape + 1)

        // New login: drops connection, reconnects to another account -> exactly 1 request per open line, no duplicates.
        let beforeLoginMkt = await rig.gateway.requests(named: "MarketDataRequest").count
        let beforeLoginDepth = await rig.gateway.requests(named: "MarketDepthRequest").count
        let beforeLoginTape = await rig.gateway.requests(named: "TickByTickRequest").count
        var nextScenario = WireScenarioBuilder.paperDay()
        nextScenario.accountId = "DU0000100"
        await rig.gateway.signIn(to: nextScenario)
        try await rig.until("reconnected on new login") { await rig.broker.connectionState().accountId?.text == "DU0000100" }
        try await rig.until("new login lines opened") {
            let mkt = await rig.gateway.requests(named: "MarketDataRequest").count
            let depth = await rig.gateway.requests(named: "MarketDepthRequest").count
            let tape = await rig.gateway.requests(named: "TickByTickRequest").count
            return mkt == beforeLoginMkt + 2 && depth == beforeLoginDepth + 1 && tape == beforeLoginTape + 1
        }
        #expect(await rig.gateway.requests(named: "MarketDataRequest").count == beforeLoginMkt + 2)
        #expect(await rig.gateway.requests(named: "MarketDepthRequest").count == beforeLoginDepth + 1)
        #expect(await rig.gateway.requests(named: "TickByTickRequest").count == beforeLoginTape + 1)

        await rig.end()
    }

    @Test("2,000 contracts opened and closed on SimulatedBroker leave nothing behind in its hub")
    func simulatedBrokerBoundedMemoryAcrossTwoThousandContracts() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        try await broker.connect()

        let contracts = try (0..<2_000).map { i in
            try Contract.stock("SIM\(i)", conId: 400_000 + i, name: "Sim \(i)")
        }
        for batchStart in stride(from: 0, to: 2_000, by: 50) {
            let slice = Array(contracts[batchStart..<min(batchStart + 50, 2_000)])
            await broker.subscribeQuotes(slice)
            await broker.unsubscribeQuotes(slice)
        }

        // After closing all 2,000 contracts, a new listener receives zero quote/book/refusal events.
        let received = await Self.drainInitialEvents(from: broker.eventFeed())
        let marketEvents = received.filter { event in
            switch event {
            case .quoteUpdated, .optionGreeksUpdated, .depthUpdated, .marketLineChanged, .marketLineRefused: true
            default: false
            }
        }
        #expect(marketEvents.isEmpty, "Closed lines leaked into new listener: \(marketEvents.count)")
        await broker.disconnect()
    }

    @Test("2,000 contracts opened and closed on IBBroker leave nothing behind in its hub")
    func ibBrokerBoundedMemoryAcrossTwoThousandContracts() async throws {
        let rig = try await BrokerRig.connected()
        let contracts = try (0..<2_000).map { i in
            try Contract.stock("IB\(i)", conId: 500_000 + i, name: "IB \(i)")
        }
        for batchStart in stride(from: 0, to: 2_000, by: 100) {
            let slice = Array(contracts[batchStart..<min(batchStart + 100, 2_000)])
            await rig.broker.subscribeQuotes(slice)
            await rig.broker.unsubscribeQuotes(slice)
        }
        let received = await Self.drainInitialEvents(from: rig.broker.eventFeed())
        let marketEvents = received.filter { event in
            switch event {
            case .quoteUpdated, .optionGreeksUpdated, .depthUpdated, .marketLineChanged, .marketLineRefused: true
            default: false
            }
        }
        #expect(marketEvents.isEmpty, "Closed IBBroker lines leaked into new listener: \(marketEvents.count)")
        await rig.end()
    }
}
