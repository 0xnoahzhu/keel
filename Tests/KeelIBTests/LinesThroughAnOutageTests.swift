import Foundation
import KeelDomain
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelIB
@testable import KeelMock

/// `PLAN.md` `A96`: the client and its queue around an outage, and after an error `100`.
@Suite("A96: lines and questions through an outage", .timeLimit(.minutes(1)))
struct LinesThroughAnOutageTests {
    private static func stock(_ number: Int) -> IBWireContract {
        IBWireContract(conId: Int32(10_000 + number), symbol: "S\(number)", secType: "STK", exchange: "SMART", currency: "USD")
    }

    private static func bars(_ number: Int32, size: String = "1 day") -> IBRequest {
        .reqHistoricalData(IBHistoricalDataRequest(
            reqId: number, contract: stock(Int(number)), barSizeSetting: size, duration: "1 Y", whatToShow: "TRADES"
        ))
    }

    private static func waits(_ condition: () async -> Bool) async {
        while await !condition(), !Task.isCancelled { await Task.yield() }
    }

    // MARK: - 7: a replay that was broken off

    @Test("IN2-7: 1101, and 1100 with 1102 while the lines are being asked for again: every line runs under its present number, once")
    func brokenReplay() async throws {
        let rig = try await BrokerRig.connected(configureClient: { $0.pacing.initialMaxMessagesPerSecond = 20 })
        let symbols = ["AAPL", "NVDA", "MSFT", "TSLA", "SPY"]
        await rig.broker.subscribeQuotes(try symbols.map { try Contract.stock($0) })
        for conId in 0..<60 { _ = try await rig.client.subscribePnLSingle(account: "DU0000000", conId: Int32(700_000 + conId)) }
        try await rig.until("everything runs") { await rig.gateway.openLines.filter { $0.hasPrefix("quotes") }.count == 5 }
        let asked = await rig.gateway.requests(named: "PnLSingleRequest").count

        await rig.gateway.loseServer()
        await rig.gateway.restoreServer(keepingData: false)
        try await rig.until("the replay has begun") { await rig.gateway.requests(named: "PnLSingleRequest").count > asked + 3 }
        #expect(await rig.gateway.openLines.filter { $0.hasPrefix("quotes") }.isEmpty, "the test comes too late")
        await rig.gateway.loseServer()
        await rig.gateway.restoreServer(keepingData: true)

        try await rig.until("the quotes run again") { await rig.gateway.openLines.filter { $0.hasPrefix("quotes") }.count == 5 }
        try await rig.until("it is connected") { await rig.broker.connectionState().isConnected }
        let present = Set(await rig.client.marketDataBudget.activeQuoteLines.compactMap { $0.reqId.map(Int.init) })
        let open = Set(await rig.gateway.openLines.filter { $0.hasPrefix("quotes") }.compactMap { $0.split(separator: " ").last.flatMap { Int($0) } })
        #expect(present == open)
        for number in present {
            #expect(await rig.gateway.requests(named: "MarketDataRequest").count { $0.integer("reqId") == number } == 1)
        }
        await rig.end()
    }

    @Test("IN2-7: a replay that has left whole is not repeated by the next 1102")
    func wholeReplay() {
        var book = IBOutageBook()
        let moment = Date(timeIntervalSince1970: 1_800_000_000)
        let first = book.beginReplay()
        book.endReplay(first)
        book.serversLost(at: moment)
        let isBrokenOff = book.serversReturned().wasBrokenOff
        #expect(!isBrokenOff)
        let second = book.beginReplay()
        book.serversLost(at: moment)
        book.endReplay(second)
        let (now, later) = (book.serversReturned().wasBrokenOff, book.serversReturned().wasBrokenOff)
        #expect(now && !later)
    }

    // MARK: - 8: the places of the history

    @Test("IN2-8: a question asked again under its number after a 100 gives back both places with its answer")
    func bothPlaces() async throws {
        let clock = TestClock()
        let pacing = PacingScheduler(
            configuration: IBPacingConfiguration(initialMaxMessagesPerSecond: 1_000, identicalHistoryCooldownSeconds: 0), clock: clock
        )
        for _ in 0..<2 { for number in Int32(1)...4 { try await pacing.acquire(for: Self.bars(number)) } }
        #expect(await pacing.metrics().openLargerHistory == 8)
        for number in Int32(1)...4 { await pacing.historyEnded(number, isAnswered: true) }
        #expect(await pacing.metrics().openLargerHistory == 0)
    }

    @Test("IN2-X4: after a short outage the places of unanswered questions are free at once")
    func placesAfterAShortOutage() async throws {
        let rig = try await BrokerRig.connected(configureClient: {
            $0.pacing.maxLargerHistoryAtOnce = 8
            // The clock runs far ahead of the test: an open question keeps its place.
            $0.pacing.openHistorySeconds = 1_000_000
        })
        let symbols = ["AAPL", "NVDA", "MSFT", "TSLA", "SPY", "QQQ", "AMZN", "META", "GOOG", "AMD"]
        var known: [String] = []
        for symbol in symbols where (try? await rig.broker.contractMetadata(for: try .stock(symbol))) != nil { known.append(symbol) }
        try #require(known.count >= 3)
        let listed = known
        for _ in 0..<8 { await rig.gateway.interruptNext("HistoricalDataRequest", .silence) }
        let before = await rig.gateway.requests(named: "HistoricalDataRequest").count
        let open = (0..<8).map { place in
            Task {
                try await rig.broker.bars(
                    contract: try .stock(listed[place % listed.count]), interval: .day1, query: .latest(count: 20 + place), extendedHours: false, keepUpToDate: false
                )
            }
        }
        try await rig.until("eight are on their way") { await rig.gateway.requests(named: "HistoricalDataRequest").count == before + 8 }
        await rig.gateway.loseServer()
        for one in open { await #expect(throws: (any Error).self) { try await one.value } }
        await rig.gateway.restoreServer(keepingData: true)
        try await rig.until("it is back") { await rig.broker.connectionState().isConnected }
        #expect(try await !rig.broker.bars(
            contract: try .stock(known[0]), interval: .hour1, query: .latest(count: 20), extendedHours: false, keepUpToDate: false
        ).isEmpty)
        await rig.end()
    }

    @Test("IN2-9: a clock set back by five minutes right after a burst stops nothing")
    func clockSetBack() async throws {
        let clock = TestClock()
        let pacing = PacingScheduler(clock: clock)
        for _ in 0..<44 { try await pacing.acquire(for: .reqPositions) }
        try await pacing.acquire(for: Self.bars(1))
        clock.setWallClock(to: clock.now.addingTimeInterval(-300))
        let cancel = Task { try await pacing.acquire(for: .cancelOrder(IBCancelOrderRequest(orderId: 7))) }
        await clock.waitForSleepers(atLeast: 1)
        for _ in 0..<3 {
            clock.advance(seconds: 1.6)
            for _ in 0..<50 { await Task.yield() }
        }
        try await cancel.value

        // The same question of the history waits its fifteen seconds and not five minutes more.
        let again = Task { try await pacing.acquire(for: Self.bars(1)) }
        await Self.waits { await pacing.queuedHistoricalRequestCount == 1 }
        for _ in 0..<12 {
            clock.advance(seconds: 1.6)
            for _ in 0..<50 { await Task.yield() }
        }
        #expect(await pacing.queuedHistoricalRequestCount == 0)
        try await again.value
    }

    @Test("IN2-10: questions that wait for their turn at a 1100 never leave")
    func questionsNobodyWaitsFor() async throws {
        let rig = try await BrokerRig.connected(configureClient: { $0.pacing.initialMaxMessagesPerSecond = 10 })
        let before = await rig.gateway.requests(named: "ContractDataRequest").count
        let asked = (0..<40).map { number in Task { try await rig.client.fetchContractDetails(Self.stock(number)) } }
        let searched = (0..<5).map { number in Task { try await rig.client.searchSymbols(pattern: "S\(number)") } }
        try await rig.until("some have left") { await rig.gateway.requests(named: "ContractDataRequest").count > before + 2 }
        await rig.gateway.loseServer()
        for one in asked { _ = await one.result }
        for one in searched { _ = await one.result }
        let left = await rig.gateway.requests(named: "ContractDataRequest").count
        let searches = await rig.gateway.requests(named: "MatchingSymbolsRequest").count
        #expect(left < before + 40, "the test comes too late")
        await rig.gateway.restoreServer(keepingData: true)
        try await rig.until("it is back") { await rig.broker.connectionState().isConnected }
        let now = rig.clock.now
        try await rig.until("a while went by") { rig.clock.now.timeIntervalSince(now) > 20 }
        #expect(await rig.gateway.requests(named: "ContractDataRequest").count <= left + 1)
        #expect(await rig.gateway.requests(named: "MatchingSymbolsRequest").count <= searches + 1)
        await rig.end()
    }

    // MARK: - 12: what A82 and A76 left

    @Test("A82: the end of a line that IB turned away with a 100 is said once more, and no line stays open")
    func cancelAfterTooMany() async throws {
        let rig = try await BrokerRig.connected()
        let apple = BrokerRig.apple
        await rig.broker.subscribeQuotes([apple])
        await rig.broker.subscribeDepth(apple, rows: 5)
        func open() async -> [String] { await rig.gateway.openLines.filter { $0.hasPrefix("quotes") || $0.hasPrefix("depth") } }
        try await rig.until("both run") { await open().count == 2 }
        // The first word of the quote line makes Keel ask for the letters of its exchanges. Answered after the ends and before the 100,
        // that question would say that the ends were heard (A232).
        try await rig.until("the letters are asked for") { await !rig.gateway.requests(named: "SmartComponentsRequest").isEmpty }
        for name in ["CancelMarketData", "CancelMarketDepth"] {
            await rig.gateway.interruptNext(name, .silence)
        }
        // A 100 is about the messages of the last two seconds, which are 40 ms of this clock: on a busy machine the cancels would be too old.
        rig.holdsClock(true)
        await rig.broker.unsubscribeQuotes([apple])
        await rig.broker.unsubscribeDepth(apple)
        await rig.gateway.waitForRequest("CancelMarketDepth")
        #expect(await open().count == 2)
        let start = await rig.log.count
        await rig.gateway.notify(100, "Max rate of messages per second has been exceeded:max=50 rec=51 (1)")
        try await rig.until("Keel has read it") { await rig.client.limits.again != nil }
        rig.holdsClock(false)
        try await rig.until("neither stays open") { await open().isEmpty }
        #expect(await rig.gateway.requests(named: "CancelMarketDepth").count == 2)
        // Said a second time to a Gateway that had heard it the first time, it says that it knows no such line: nobody has to know.
        let line = try #require(await rig.gateway.requests(named: "CancelMarketData").last?.integer("reqId"))
        await rig.gateway.notify(300, "Can't find EId with tickerId:\(line)", id: line)
        let now = rig.clock.now
        try await rig.until("a while went by") { rig.clock.now.timeIntervalSince(now) > 5 }
        #expect(await !rig.log.since(start).contains { if case .brokerNotice(300, _, _) = $0 { true } else { false } })
        await rig.end()
    }

    @Test("A76: after a reconnection the same tape is asked for again only when its fifteen seconds are over, and nothing waits for it")
    func tapeAfterTheSocket() async throws {
        let rig = try await BrokerRig.connected(configureClient: { $0.pacing.sameTapeSeconds = IBPacingConfiguration().sameTapeSeconds })
        await rig.broker.subscribeTimeAndSales(BrokerRig.apple)
        await rig.broker.subscribeQuotes([BrokerRig.apple])
        try await rig.until("the tape runs") { await rig.gateway.openLines.contains { $0.hasPrefix("tape") } }
        try await rig.after({ await rig.gateway.dropConnections() }) { if case .outageRecovered = $0 { true } else { nil } }
        #expect(await rig.gateway.openLines.contains { $0.hasPrefix("quotes") })
        try await rig.until("the tape runs again") { await rig.gateway.openLines.contains { $0.hasPrefix("tape") } }
        let times = await rig.gateway.requests.filter { $0.message.name == "TickByTickRequest" }.map(\.at)
        #expect(times.count == 2)
        #expect(times[1].timeIntervalSince(times[0]) >= 15)
        // Left while it waits, it is never asked for.
        try await rig.after({ await rig.gateway.dropConnections() }) { if case .outageRecovered = $0 { true } else { nil } }
        await rig.broker.unsubscribeTimeAndSales(BrokerRig.apple)
        let now = rig.clock.now
        try await rig.until("a while went by") { rig.clock.now.timeIntervalSince(now) > 40 }
        #expect(await rig.gateway.requests(named: "TickByTickRequest").count == 2)
        await rig.end()
    }
}
