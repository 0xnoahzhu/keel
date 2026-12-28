import Foundation
import KeelDomain
import KeelStorage
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelCore
@testable import KeelIB
@testable import KeelMock

/// A118, points 5, 6, 8 and 10, over the mock gateway.
@Suite("A118: first questions, hours and one-time quotes", .timeLimit(.minutes(2)))
@MainActor
struct FirstQuestionsAndHoursTests {
    private static let apple = BrokerRig.apple

    // MARK: 5

    @Test("The facts of a contract do not wait for the calendar of its hours: the price step is there, and the hours come later")
    func factsWithoutTheCalendar() async throws {
        let rig = try await BrokerRig.connected()
        let known = try #require(try await rig.broker.searchSymbols(query: "AAPL").first { $0.contract.conId == 265_598 }).contract
        // The fee and the calendar are both questions to the history.
        for _ in 0..<2 { await rig.gateway.interruptNext("HistoricalDataRequest", .silence) }
        let facts = try await rig.broker.contractMetadata(for: known)
        #expect(!facts.priceIncrementRule.bands.isEmpty && facts.areHoursOpen == true)
        #expect(facts.schedule.coverage(
            for: .regular, tif: .day, tradeDate: facts.schedule.tradeDate(at: rig.clock.now), now: rig.clock.now
        ).segments.isEmpty == false, "The hours of the contract stand in.")
        await rig.end()
    }

    // MARK: 6

    @Test("However many are asked for at once, the questions leave with the highest place first")
    func highestPlaceFirst() async throws {
        let rig = try await BrokerRig.connected()
        let symbols = ["NVDA", "MSFT", "AMZN", "META", "TSLA", "AMD", "SPY", "QQQ"]
        let contracts = try symbols.map { try Contract.stock($0) }
        // IBKR has said what they are: one that it has to be asked about first lets the others go before it.
        for contract in contracts { _ = try await rig.broker.resolved(contract) }
        for contract in contracts { #expect(await rig.broker.isInTheBook(contract), "\(contract.symbol)") }
        await rig.broker.rankQuotes(Dictionary(uniqueKeysWithValues: contracts.enumerated().map { ($1.id, QuotePlace(.rows, order: -$0)) }))
        // Within one moment: a turn that takes too long ends by itself, and the clock of the test runs far ahead of a busy machine.
        rig.holdsClock(true)
        await rig.broker.expectQuotes(contracts.map(\.id))
        await withTaskGroup(of: Void.self) { group in
            // The lowest asks first.
            for contract in contracts.reversed() { group.addTask { await rig.broker.subscribeQuotes([contract]) } }
        }
        try await rig.until("all are asked for") { await rig.gateway.requests(named: "MarketDataRequest").count { !$0.flag("snapshot") } >= symbols.count }
        rig.holdsClock(false)
        let asked = await rig.gateway.requests(named: "MarketDataRequest").compactMap { $0.group("contract")?.text("symbol") }.filter(symbols.contains)
        #expect(asked == symbols, "\(asked)")
        await rig.end()
    }

    @Test("Somebody who was announced and never comes keeps nobody waiting for good")
    func announcedAndNeverAsked() async throws {
        let rig = try await BrokerRig.connected()
        let (first, second) = (try Contract.stock("NVDA"), try Contract.stock("KO"))
        await rig.broker.rankQuotes([first.id: QuotePlace(.page), second.id: QuotePlace(.rows)])
        await rig.broker.expectQuotes([first.id, second.id])
        await rig.broker.subscribeQuotes([second])
        try await rig.until("the second has its line") {
            await rig.gateway.requests(named: "MarketDataRequest").contains { $0.group("contract")?.text("symbol") == "KO" }
        }
        await rig.end()
    }

    // MARK: 8

    @Test("PRF-chain-18: a round of one-time quotes is one line of the log")
    func oneLineForARound() async throws {
        let room = try LoggedGatewayTests.Room()
        let rig = try await BrokerRig.connected(keelLog: room.writer.log, lastMinutes: room.minutes)
        let expiry = "20270115"
        let options = try [200.0, 210, 220, 230, 240].flatMap { strike in
            try [OptionRight.call, .put].map { try Contract.option(underlying: "AAPL", expiry: expiry, strike: strike, right: $0) }
        }
        for option in options { _ = await rig.broker.quoteOnce(of: option) }
        /// Every line about a quote that is not one of the round.
        func others() -> [LogLine] {
            [LogKind.question, .in, .out].flatMap { room.lines($0) }.filter { line in
                line.event.hasPrefix("tick") || line.event.contains("MktData") || line.event == "marketDataType" || line["message"]?.text == "reqMktData"
            }
        }
        // One after the other, they can stand in more than one line. What no line has told yet would be counted with the next round.
        try await rig.until("the first ones are all told") {
            room.lines(.question, "one-time-quotes").reduce(0) { $0 + ($1["asked"]?.integer ?? 0) } == options.count
        }
        let rounds = room.lines(.question, "one-time-quotes").count
        rig.holdsClock(true)
        await withTaskGroup(of: Void.self) { group in for option in options { group.addTask { _ = await rig.broker.quoteOnce(of: option) } } }
        rig.holdsClock(false)
        try await rig.until("the round is told") { room.lines(.question, "one-time-quotes").count > rounds }
        #expect(room.lines(.question, "one-time-quotes").count == rounds + 1)
        #expect(others().isEmpty, "\(others().prefix(5))")
        let round = try #require(room.lines(.question, "one-time-quotes").last)
        #expect(round["asked"]?.integer == options.count && round["answered"]?.integer == options.count, "\(round)")
        await rig.end()
        room.end()
    }

    // MARK: 10

    @Test("JN4-L-X1: while the history is silent nobody asks again for fees and hours; they come when it is back, and a chart before them")
    func openFactsWaitForTheHistory() async throws {
        let rig = try await BrokerRig.connected()
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a118")
        defer { try? FileManager.default.removeItem(at: folder) }
        let hub = MarketHub(broker: rig.broker, clock: rig.clock, diskStore: try DiskStore(rootDirectory: folder), configuration: MarketHubConfiguration())
        await hub.start()
        let symbols = ["NVDA", "MSFT", "AMZN", "META", "TSLA", "AMD", "SPY", "QQQ"]
        let chart = MarketBarSeriesKey(contract: Self.apple, interval: .day1, extendedHours: false, isLive: false)
        func asked(_ show: String) async -> Int {
            await rig.gateway.requests(named: "HistoricalDataRequest").count { $0.text("whatToShow") == show }
        }
        func isAnyOpen() -> Bool { symbols.contains { hub.symbolDirectory.facts(forSymbol: $0).value?.isAnswerOpen == true } }
        /// Long times: the clock runs in steps of five seconds.
        func waits(_ seconds: TimeInterval, orUntil isDone: () -> Bool = { false }) async throws {
            let end = rig.clock.now.addingTimeInterval(seconds)
            while rig.clock.now < end, !isDone() {
                rig.clock.advance(by: .seconds(5))
                try await Task.sleep(for: .milliseconds(4))
            }
        }
        await rig.gateway.setHistoryFarm(isConnected: false)
        hub.setNeeds([.bars(chart, count: 20)], for: .tradeChart)
        try await rig.until("the history is silent") { hub.historySilence != nil }
        // What it costs to borrow a stock is asked for where the facts are open, not for a row of a list.
        hub.setNeeds(Set(try symbols.flatMap { [.facts($0), .figures(try Contract.stock($0))] }), for: .tradeFacts)
        try await rig.until("the names are there") { symbols.allSatisfy { hub.symbolDirectory.facts(forSymbol: $0).value != nil } }
        #expect(isAnyOpen())
        // The facts wait a second for the hours; the question itself can leave after that. The first round is over when each has been asked for.
        try await rig.until("the hours have been asked for") { await asked("SCHEDULE") >= symbols.count }
        let (fees, hours) = await (asked("FEE_RATE"), asked("SCHEDULE"))
        try await waits(600)
        #expect(hub.historySilence != nil)
        let (feesNow, hoursNow) = await (asked("FEE_RATE"), asked("SCHEDULE"))
        #expect(feesNow == fees && hoursNow == hours, "Ten minutes of silence, and no question more.")
        await rig.gateway.setHistoryFarm(isConnected: true)
        try await rig.until("the chart is there") { hub.bars(chart).isReady }
        #expect(isAnyOpen(), "The chart does not wait for the fees.")
        try await waits(900) { !isAnyOpen() }
        #expect(!isAnyOpen())
        await hub.stop()
        await rig.end()
    }

    @Test("Something filled while IBKR was away and the lines were kept: Close… asks for what is held now, and that is what is sold")
    func closingAfterFillsOfTheOutage() async throws {
        let desk = try await ClosingAllTheWayTests.Desk(), store = desk.store
        await desk.rig.gateway.loseServer()
        try await desk.rig.until("Keel knows of the loss") { !store.connectionState.isConnected }
        await desk.rig.gateway.fill(permId: Int64(try #require(store.liveOpenOrders.first { $0.id == desk.stop.id }?.permId)), shares: 100, price: 190)
        await desk.rig.gateway.restoreServer(keepingData: true)
        try await desk.rig.until("Keel is connected again and knows the 200") {
            store.connectionState.isConnected && store.arePositionsKnown && store.livePositions.contains { $0.contract.id == Self.apple.id && $0.quantity == 200 }
        }
        let session = try await desk.review()
        #expect(session.review.ticket?.draft.quantity == 200)
        await store.confirmReview(shown: session.shownIdentity)
        let sale = try #require(await desk.rig.gateway.requests(named: "PlaceOrderRequest").last?.group("order"))
        #expect(sale.text("action") == "SELL" && sale.quantity("totalQuantity") == 200)
        await desk.end()
    }

    @Test("Cancel All a second time: the parts of an entry that had filled in part work on after the first, and go with the second")
    func cancelAllTwice() async throws {
        let desk = try await ClosingAllTheWayTests.Desk(), store = desk.store
        let entry = try await store.placeOrder(BrokerOrderRequest(
            accountId: try #require(store.shownAccount), contract: Self.apple, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 180,
            bracket: BrokerBracketAttachment(stopPrice: 170, stopOrderType: "STP", targetPrice: 250)
        ))
        try await desk.rig.until("both parts are there") { store.liveOpenOrders.count { $0.parentId == entry.orderId } == 2 }
        let number = Int64(try #require(store.liveOpenOrders.first { $0.id == entry.id }?.permId))
        await desk.rig.gateway.fill(permId: number, shares: 4, price: 180)
        try await desk.rig.until("four are bought") { store.liveOpenOrders.contains { $0.id == entry.id && $0.filledQuantity == 4 } }
        let asked = await desk.sent("GlobalCancelRequest")
        await store.cancelAllAndTell()
        try await desk.rig.until("the entry has ended") { !store.liveOpenOrders.contains { $0.id == entry.id } }
        await store.cancelAllAndTell()
        try await desk.rig.until("nothing works any more") { store.ordersOfCancelAll.isEmpty }
        let sent = await desk.sent("GlobalCancelRequest") - asked
        #expect(sent == 1 || sent == 2, "\(sent)")
        #expect(store.liveCompletedOrders.count { $0.order.parentId == entry.orderId && $0.outcome == .filled } == 0)
        #expect(!store.liveOpenOrders.contains { $0.parentId == entry.orderId })
        await desk.end()
    }
}
