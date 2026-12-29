import Foundation
import Testing
import KeelCore
import KeelDomain
import KeelStorage
@testable import KeelIB
@testable import KeelMock
import KeelWire

/// Who has a market data line, who has lost it, and who learns of it: `IBBroker`, and the hub of the app over it, against the mock gateway.
@Suite("A34: what is shown as live is live", .timeLimit(.minutes(2)))
struct MarketLineTests {
    private static let apple = BrokerRig.apple
    private static let nvidia = try! Contract.stock("NVDA")
    private static let tesla = try! Contract.stock("TSLA")
    private static let microsoft = try! Contract.stock("MSFT")

    private static func budget(lines: Int) -> IBMarketDataBudgetConfiguration {
        IBMarketDataBudgetConfiguration(softMarketDataLinesLimit: lines, hardMarketDataLinesLimit: 100)
    }

    /// The symbols the Gateway was asked for a standing quote of, in order.
    private static func asked(_ rig: BrokerRig) async -> [String] {
        await rig.gateway.requests(named: "MarketDataRequest").filter { !$0.flag("snapshot") }.compactMap { $0.group("contract")?.text("symbol") }
    }

    private static func lastQuote(_ rig: BrokerRig, _ contract: Contract, since start: Int = 0) async -> Quote? {
        await rig.log.since(start).compactMap { event -> Quote? in
            if case .quoteUpdated(contract.id, let quote) = event { quote } else { nil }
        }.last
    }

    private static func isLive(_ rig: BrokerRig, _ contract: Contract, since start: Int = 0) async -> Bool {
        guard let quote = await lastQuote(rig, contract, since: start) else { return false }
        return quote.last != nil && !quote.feedKind.isFrozen
    }

    // MARK: - Quotes

    @Test("client-1: the quote that loses its line stands as frozen, and whoever opens it again gets a line")
    func evictedQuote() async throws {
        let rig = try await BrokerRig.connected(budget: Self.budget(lines: 2))
        await rig.broker.subscribeQuotes([Self.apple])
        try await rig.until("Apple is live") { await Self.isLive(rig, Self.apple) }
        await rig.broker.subscribeQuotes([Self.nvidia])
        await rig.broker.subscribeQuotes([Self.tesla])
        try await rig.until("Apple is frozen") { await Self.lastQuote(rig, Self.apple)?.feedKind == .frozen }
        #expect(await Self.lastQuote(rig, Self.apple)?.last == 221.26, "The price stays readable.")
        #expect(await rig.client.currentDataBudget().marketDataLinesUsed == 2)

        let start = await rig.log.count
        await rig.broker.subscribeQuotes([Self.apple])
        try await rig.until("it is asked for again") { await Self.asked(rig) == ["AAPL", "NVDA", "TSLA", "AAPL"] }
        try await rig.until("Apple is live again") { await Self.isLive(rig, Self.apple, since: start) }
        await rig.end()
    }

    @Test("client-1: a line that is free goes to the quote that waits, by itself")
    func evictedQuoteComesBack() async throws {
        let rig = try await BrokerRig.connected(budget: Self.budget(lines: 2))
        for contract in [Self.apple, Self.nvidia, Self.tesla] { await rig.broker.subscribeQuotes([contract]) }
        let start = await rig.log.count
        await rig.broker.unsubscribeQuotes([Self.tesla])
        try await rig.until("Apple is live again") { await Self.isLive(rig, Self.apple, since: start) }
        #expect(await rig.client.currentDataBudget().marketDataLinesUsed == 2)
        for contract in [Self.apple, Self.nvidia] { await rig.broker.unsubscribeQuotes([contract]) }
        #expect(await rig.client.currentDataBudget().marketDataLinesUsed == 0)
        await rig.end()
    }

    @Test("client-3: a reader that leaves before its request was sent does not take the line of the next one with it")
    func cancelledFirstReader() async throws {
        let rig = try await BrokerRig.connected()
        let broker = rig.broker
        let first = Task { await broker.subscribeQuotes([Self.apple], for: .alert) }
        first.cancel()
        await first.value
        await broker.subscribeQuotes([Self.apple], for: .foreground)
        try await rig.until("Apple is live") { await Self.isLive(rig, Self.apple) }
        #expect(await Self.asked(rig) == ["AAPL"])
        await rig.end()
    }

    @Test("client-9: an alert that gets no line says so")
    func deferredAlert() async throws {
        let rig = try await BrokerRig.connected(budget: Self.budget(lines: 2))
        await rig.broker.subscribeQuotes([Self.apple, Self.nvidia])
        let message: String = try await rig.after { await rig.broker.subscribeQuotes([Self.tesla], for: .alert) } until: {
            if case .brokerNotice(101, let message, _) = $0 { message } else { nil }
        }
        #expect(message.contains("TSLA"))
        await rig.end()
    }

    @Test("client-1: what an order is written on keeps its line, whoever comes")
    func orderKeepsItsLine() async throws {
        let rig = try await BrokerRig.connected(budget: Self.budget(lines: 2))
        await rig.broker.subscribeQuotes([Self.apple], for: .order)
        for contract in [Self.nvidia, Self.tesla, Self.microsoft] {
            await rig.broker.subscribeQuotes([contract])
            try await rig.until("\(contract.symbol) is live") { await Self.isLive(rig, contract) }
        }
        try await rig.until("Nvidia and Tesla had to go") {
            let nvidia = await Self.lastQuote(rig, Self.nvidia)?.feedKind, tesla = await Self.lastQuote(rig, Self.tesla)?.feedKind
            return nvidia == .frozen && tesla == .frozen
        }
        #expect(await Self.lastQuote(rig, Self.apple)?.feedKind == .live)
        #expect(await Self.asked(rig) == ["AAPL", "NVDA", "TSLA", "MSFT"])
        await rig.end()
    }

    // MARK: - Books

    private static func lastBook(_ rig: BrokerRig, _ contract: Contract, since start: Int = 0) async -> OrderBookSnapshot? {
        await rig.log.since(start).compactMap { event -> OrderBookSnapshot? in
            if case .depthUpdated(contract.id, let book) = event { book } else { nil }
        }.last
    }

    @Test("client-1: the book that has to go says that it waits, and has rows again when a line is free")
    func evictedBook() async throws {
        let rig = try await BrokerRig.connected()
        let contracts = [Self.apple, Self.nvidia, Self.tesla, Self.microsoft]
        for contract in contracts.dropLast() {
            await rig.broker.subscribeDepth(contract, rows: 5)
            try await rig.until("\(contract.symbol) has rows") { await Self.lastBook(rig, contract)?.bids.isEmpty == false }
        }
        await rig.broker.subscribeDepth(Self.microsoft, rows: 5)
        try await rig.until("Apple waits") {
            guard let book = await Self.lastBook(rig, Self.apple) else { return false }
            return book.bids.isEmpty && !book.isFullDepthSubscribed && book.note == "IBKR allows 3 order books at a time."
        }
        let start = await rig.log.count
        await rig.broker.unsubscribeDepth(Self.nvidia)
        try await rig.until("Apple has rows again") {
            guard let book = await Self.lastBook(rig, Self.apple, since: start) else { return false }
            return !book.bids.isEmpty && book.note == nil
        }
        await rig.end()
    }

    @Test("client-1: a book that IB halts (316) is asked for again")
    func haltedBook() async throws {
        let rig = try await BrokerRig.connected()
        await rig.broker.subscribeDepth(Self.apple, rows: 5)
        try await rig.until("Apple has rows") { await Self.lastBook(rig, Self.apple)?.bids.isEmpty == false }
        let request = try #require(await rig.gateway.requests(named: "MarketDepthRequest").first?.integer("reqId"))
        let start = await rig.log.count
        await rig.gateway.notify(316, "Market depth data has been HALTED. Please re-subscribe.", id: request)
        // Rows of the first answer can still come in after `start`: they are not what is waited for.
        try await rig.until("Apple is asked for again") { await rig.gateway.requests(named: "MarketDepthRequest").count > 1 }
        try await rig.until("Apple has rows again") { await Self.lastBook(rig, Self.apple, since: start)?.bids.isEmpty == false }
        #expect(await rig.gateway.requests(named: "MarketDepthRequest").count == 2)
        await rig.end()
    }

    // MARK: - Tapes

    @Test("A29: the running bars of a chart of one second are built from the tape, for IB keeps none under five seconds")
    func oneSecondBars() async throws {
        let rig = try await BrokerRig.connected()
        let history = try await rig.broker.bars(
            contract: Self.apple, interval: .second1, query: .latest(), extendedHours: true, keepUpToDate: true
        )
        #expect(await rig.gateway.requests(named: "HistoricalDataRequest").allSatisfy { !$0.flag("keepUpToDate") })
        let last = try #require(history.last)
        func bar(close: Double) async -> Bar? {
            await rig.log.since(0).compactMap { event -> Bar? in
                if case .liveBarUpdated(let contract, .second1, true, let bar) = event, contract.id == Self.apple.id { bar } else { nil }
            }.last { $0.close == close }
        }
        rig.clock.advance(seconds: 5)
        // The clock of the rig runs by itself, so the test asks for the figures of whichever second a trade fell into.
        for price in [221.50, 221.70, 221.40] { await rig.gateway.trade("AAPL", price: price, size: 100) }
        try await rig.until("the bar of the last of them") { await bar(close: 221.40) != nil }
        let built = try #require(await bar(close: 221.40))
        #expect(built.timestamp > last.timestamp && built.timestamp.timeIntervalSince1970.truncatingRemainder(dividingBy: 1) == 0)
        let whole: [Double: (high: Double, volume: Int)] = [221.50: (221.70, 300), 221.70: (221.70, 200), 221.40: (221.40, 100)]
        let expected = try #require(whole[built.open])
        #expect(built.low == 221.40 && built.high == expected.high && built.volume == expected.volume)
        rig.clock.advance(seconds: 1)
        await rig.gateway.trade("AAPL", price: 221.45, size: 100)
        try await rig.until("the next bar") { await bar(close: 221.45) != nil }
        #expect(try #require(await bar(close: 221.45)).timestamp > built.timestamp)
        #expect(await bar(close: 221.45)?.volume == 100)
        await rig.broker.stopLiveBars(contract: Self.apple, interval: .second1, extendedHours: true)
        let budget = await rig.client.currentDataBudget()
        #expect(budget.tickByTickStreamsUsed == 0 && budget.marketDataLinesUsed == 0)
        await rig.end()
    }

    @Test("client-10: three tapes run at a time, and the one that has to go is told")
    func evictedTape() async throws {
        var limits = MockGateway.Limits.none
        limits.tickByTickLines = MockGateway.Limits().tickByTickLines
        let rig = try await BrokerRig.connected(limits: limits)
        let contracts = try ["AAPL", "NVDA", "TSLA"].map { try Contract.stock($0) }
        for contract in contracts { await rig.broker.subscribeTimeAndSales(contract) }
        let print: TradePrint = try await rig.after { await rig.gateway.trade("AAPL", price: 221.50, size: 700) } until: {
            if case .tradePrint(Self.apple.id, let print) = $0, print.price == 221.50 { print } else { nil }
        }
        #expect(print.size == 700)
        let message: String = try await rig.after { await rig.broker.subscribeTimeAndSales(try Contract.etf("SPY")) } until: {
            if case .brokerNotice(10_190, let message, _) = $0 { message } else { nil }
        }
        #expect(message.contains("AAPL"))
        let back: TradePrint = try await rig.after {
            await rig.broker.unsubscribeTimeAndSales(Self.nvidia)
            try await rig.until("it is asked for again") { await rig.gateway.requests(named: "TickByTickRequest").count == 5 }
            await rig.gateway.trade("AAPL", price: 221.60, size: 900)
        } until: { if case .tradePrint(Self.apple.id, let print) = $0, print.price == 221.60 { print } else { nil } }
        #expect(back.size == 900)
        await rig.end()
    }

    // MARK: - The client

    @Test("client-8: running bars nobody wants any more are not asked for when their turn comes")
    func barsGivenUpWhileTheyWait() async throws {
        var configuration = MockGatewayRig.wideOpen()
        configuration.pacing.identicalHistoryCooldownSeconds = 15
        configuration.heartbeatIntervalSeconds = 1_000_000
        let rig = await MockGatewayRig(configuration: configuration)
        _ = try await rig.client.connect()
        let key = IBLiveBarStreamKey(
            target: IBSubscriptionTarget(wireContract: IBWireContract(symbol: "AAPL"), contractId: "stock:AAPL"), barSizeSetting: "5 mins"
        )
        try await rig.client.subscribeLiveBars(streamKey: key)
        try await rig.client.unsubscribeLiveBars(streamKey: key)
        rig.clock.advance(seconds: 6)
        let sleepers = rig.clock.pendingSleeperCount
        let client = rig.client
        let second = Task { _ = try? await client.subscribeLiveBars(streamKey: key) }
        try await rig.sleepers(sleepers + 1)
        rig.clock.advance(seconds: 2)
        try await rig.client.unsubscribeLiveBars(streamKey: key)
        rig.clock.advance(seconds: 12)
        await second.value
        _ = try await rig.heard()
        #expect(await rig.gateway.requests(named: "HistoricalDataRequest").count == 1)
        #expect(await rig.client.currentDataBudget().marketDataLinesUsed == 0)
        await rig.end()
    }

    @Test("client-12: a one-time quote refused with 101 fails at once and costs nobody a line")
    func refusedSnapshot() async throws {
        let rig = await MockGatewayRig()
        _ = try await rig.client.connect()
        for (number, symbol) in ["AAPL", "NVDA", "TSLA", "MSFT"].enumerated() {
            try await rig.client.subscribeMarketData(
                target: IBSubscriptionTarget(wireContract: IBWireContract(symbol: symbol), contractId: "stock:\(symbol)"),
                role: number < 2 ? .foreground : .alert
            )
        }
        // The refusal is meant for the fifth one.
        await rig.gateway.waitForRequest("MarketDataRequest", count: 4)
        await rig.gateway.refuseNext("MarketDataRequest", code: 101, text: "Max number of tickers has been reached")
        let reqId = await rig.client.allocateRequestId()
        await #expect(throws: IBClientError.self) {
            _ = try await rig.client.answer(
                to: .reqMktData(IBMarketDataRequest(reqId: reqId, contract: IBWireContract(symbol: "SPY"), snapshot: true)), reqId: reqId
            ) { if case .tickSnapshotEnd(let end) = $0, end.reqId == reqId { .end } else { .pass } }
        }
        let budget = await rig.client.marketDataBudget
        #expect(budget.activeQuoteLines.count == 4 && budget.deferredAlertLines.isEmpty)
        #expect(budget.effectiveSharedLineCeiling == IBMarketDataBudgetConfiguration().softMarketDataLinesLimit)
        await rig.end()
    }

    @Test("client-11: the pause of another session ends with the first price that comes again")
    func pauseEnds() async throws {
        let rig = try await BrokerRig.connected()
        await rig.broker.subscribeQuotes([Self.apple])
        try await rig.until("Apple is live") { await Self.isLive(rig, Self.apple) }
        await rig.gateway.compete(true)
        try await rig.until("the pane says so") { await rig.broker.gatewayInfo().usEquitiesPermission == .competingSessionPaused }
        try await rig.until("the price stands") { await Self.lastQuote(rig, Self.apple)?.feedKind == .frozen }
        await rig.gateway.compete(false)
        await rig.gateway.trade("AAPL", price: 221.40)
        try await rig.until("the pause is over") { await rig.broker.gatewayInfo().usEquitiesPermission == .streaming }
        try await rig.until("the price moves") { await Self.lastQuote(rig, Self.apple).map { $0.last == 221.40 && $0.feedKind == .live } ?? false }
        #expect(await rig.client.currentDataBudget().isPausedByCompetingSession == false)
        await rig.end()
    }

    @Test("10197 for one line, or for a request that is over: this line stands still, the others go on, and nothing is said of the login")
    func oneLineStops() async throws {
        let rig = try await BrokerRig.connected()
        let all = [Self.apple, Self.nvidia, Self.tesla]
        await rig.broker.subscribeQuotes(all)
        for contract in all { try await rig.until("\(contract.symbol) is live") { await Self.isLive(rig, contract) } }

        await rig.gateway.stopQuote(nil)
        await rig.gateway.stopQuote("AAPL")
        try await rig.until("Apple stands") { await Self.lastQuote(rig, Self.apple)?.feedKind == .frozen }
        try await rig.clock.sleep(seconds: 20)
        #expect(await rig.broker.gatewayInfo().usEquitiesPermission == .streaming)
        #expect(await rig.client.currentDataBudget().isPausedByCompetingSession == false)
        for contract in [Self.nvidia, Self.tesla] {
            #expect(await Self.isLive(rig, contract), "Nothing has become of \(contract.symbol).")
        }

        await rig.gateway.trade("AAPL", price: 221.40)
        try await rig.until("its next price") { await Self.lastQuote(rig, Self.apple).map { $0.last == 221.40 && $0.feedKind == .live } ?? false }
        await rig.end()
    }

    @Test("10197 for most of the lines: the others still bring prices, or nothing comes any more", arguments: [true, false])
    func mostLinesStop(_ onePriceComes: Bool) async throws {
        let rig = try await BrokerRig.connected()
        await rig.broker.subscribeQuotes([Self.apple, Self.nvidia, Self.tesla])
        for contract in [Self.apple, Self.nvidia, Self.tesla] { try await rig.until("\(contract.symbol) is live") { await Self.isLive(rig, contract) } }
        rig.holdsClock(true)
        await rig.gateway.stopQuote("AAPL")
        await rig.gateway.stopQuote("NVDA")
        for contract in [Self.apple, Self.nvidia] {
            try await rig.until("\(contract.symbol) stands") { await Self.lastQuote(rig, contract)?.feedKind == .frozen }
        }
        if onePriceComes {
            await rig.gateway.trade("TSLA", price: 250.10)
            try await rig.until("Tesla goes on") { await Self.lastQuote(rig, Self.tesla)?.last == 250.10 }
        }
        rig.holdsClock(false)
        if onePriceComes {
            try await rig.clock.sleep(seconds: 20)
            #expect(await rig.broker.gatewayInfo().usEquitiesPermission == .streaming)
        } else {
            try await rig.until("the login has lost them") { await rig.broker.gatewayInfo().usEquitiesPermission == .competingSessionPaused }
        }
        await rig.end()
    }

    // MARK: - What comes over the lines

    @Test("client-13: a farm keeps its whole name")
    func farmNames() {
        #expect(IBErrorClassifier.parseFarmName(from: "Market data farm connection is OK:usfarm.nj") == "usfarm.nj")
        #expect(IBErrorClassifier.parseFarmName(from: "Market data farm connection is OK:usfarm") == "usfarm")
        #expect(IBErrorClassifier.parseFarmName(
            from: "HMDS data farm connection is inactive but should be available upon demand.ushmds"
        ) == "ushmds")
    }

    @Test("messages-6: a trade that is no last price counts for the volume and moves nothing else")
    func uncountedTrade() async throws {
        let rig = try await BrokerRig.connected()
        await rig.broker.subscribeQuotes([Self.apple])
        try await rig.until("Apple is live") { await Self.isLive(rig, Self.apple) }
        let before = try #require(await Self.lastQuote(rig, Self.apple))
        await rig.gateway.reportUncounted("AAPL", price: 218.40, size: 5_000)
        try await rig.until("the volume has it") {
            await Self.lastQuote(rig, Self.apple)?.volume == before.volume.map { $0 + 5_000 }
        }
        _ = await rig.broker.gatewayInfo()
        await rig.gateway.trade("AAPL", price: 221.30)
        try await rig.until("the next trade came") { await Self.lastQuote(rig, Self.apple)?.last == 221.30 }
        let prices = await rig.log.since(0).compactMap { event -> Double? in
            if case .quoteUpdated(Self.apple.id, let quote) = event { quote.last } else { nil }
        }
        #expect(!prices.contains(218.40))
        await rig.end()
    }

    @Test("messages-7: a delta of exactly -1 is a value; -2 is none")
    func fullDelta() throws {
        let tick = IBTickOptionComputationEvent(reqId: 1, tickType: 13, impliedVol: -1, delta: -1, gamma: 0, vega: -2, theta: -2)
        #expect(tick.delta == -1 && tick.gamma == 0 && tick.vega == nil && tick.theta == nil && tick.impliedVol == nil)
        var writer = ProtoWriter()
        tick.encodeProto(into: &writer)
        var reader = ProtoReader(data: writer.data)
        #expect(try IBTickOptionComputationEvent.decodeProto(from: &reader).delta == -1)
    }

    @Test("messages-8: an article that comes as a PDF is said to be one, and its letters are not shown")
    func pdfArticle() async throws {
        let rig = try await BrokerRig.connected()
        await rig.gateway.publish(WireHeadline(
            at: rig.clock.now, provider: "BRFG", article: "BRFG$pdf", text: "A study of chips", symbols: ["AAPL"],
            body: "JVBERi0xLjcKJeLjz9MKMSAwIG9iago8PC9UeXBl", articleType: 1
        ))
        await #expect(throws: BrokerError.articleIsPDF) { _ = try await rig.broker.newsArticle(providerCode: "BRFG", articleId: "BRFG$pdf") }
        await rig.end()
    }

    // MARK: - The hub over the broker

    @Test("client-2: one reader in the app is one reader in the broker, also over an outage", arguments: [false, true])
    @MainActor
    func outageCountsNobodyTwice(isTransport: Bool) async throws {
        let rig = try await BrokerRig.connected()
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-lines")
        defer { try? FileManager.default.removeItem(at: folder) }
        let hub = MarketHub(broker: rig.broker, clock: rig.clock, diskStore: try DiskStore(rootDirectory: folder))
        await hub.start()
        let needs: Set<MarketNeed> = [.quote(Self.apple), .book(Self.apple), .trades(Self.apple), .quote(Self.nvidia)]
        hub.setNeeds(needs, for: .tradeChart)
        try await rig.until("everything is open") {
            let budget = await rig.client.currentDataBudget()
            return budget.marketDataLinesUsed == 2 && budget.depthLinesUsed == 1 && budget.tickByTickStreamsUsed == 1
        }
        try await rig.until("the book has rows") { hub.book(Self.apple).value?.bids.isEmpty == false }

        if isTransport { await rig.gateway.dropConnections() } else { await rig.gateway.loseServer() }
        try await rig.until("the connection is gone") { await !rig.broker.connectionState().isConnected }
        // One page closes while nothing answers.
        hub.setNeeds(needs.subtracting([.quote(Self.nvidia)]), for: .tradeChart)
        if !isTransport { await rig.gateway.restoreServer(keepingData: false) }
        try await rig.until("the connection is back") { await rig.broker.connectionState().isConnected }
        try await rig.until("Apple is live") { hub.quote(Self.apple).value?.feedKind == .live }
        try await rig.until("the page that closed gave its line back") { await rig.client.currentDataBudget().marketDataLinesUsed == 1 }

        hub.setNeeds([], for: .tradeChart)
        try await rig.until("everything is given back") {
            let budget = await rig.client.currentDataBudget()
            return budget.marketDataLinesUsed == 0 && budget.depthLinesUsed == 0 && budget.tickByTickStreamsUsed == 0
        }
        await hub.stop()
        await rig.end()
    }

    @Test("A234: an evicted order book announces its line back after unsubscribe and resubscribe")
    func depthLineBackAfterShedUnsubscribeAndResubscribe() async throws {
        let rig = try await BrokerRig.connected()
        rig.holdsClock(true)
        for contract in [Self.apple, Self.nvidia, Self.tesla] {
            await rig.broker.subscribeDepth(contract, rows: 5)
            try await rig.until("\(contract.symbol) has rows") { await Self.lastBook(rig, contract)?.bids.isEmpty == false }
        }
        let beforeEvict = await rig.log.count
        await rig.broker.subscribeDepth(Self.microsoft, rows: 5)
        try await rig.until("Apple book told without a line") {
            await rig.log.since(beforeEvict).contains(.marketLineChanged(contractId: Self.apple.id, line: .book, hasLine: false))
        }

        await rig.broker.unsubscribeDepth(Self.apple)
        let beforeReopen = await rig.log.count
        await rig.broker.subscribeDepth(Self.apple, rows: 5)
        try await rig.until("Apple book has rows again") {
            await Self.lastBook(rig, Self.apple, since: beforeReopen)?.bids.isEmpty == false
        }
        let eventsAfterReopen = await rig.log.since(beforeReopen)
        #expect(
            eventsAfterReopen.contains(.marketLineChanged(contractId: Self.apple.id, line: .book, hasLine: true)),
            "IBBroker must tell MarketHub the book has a line again, or a late hasLine: false leaves it stuck."
        )
        await rig.end()
    }

    @Test("A234: an evicted tape announces its line back after unsubscribe and resubscribe")
    func tapeLineBackAfterShedUnsubscribeAndResubscribe() async throws {
        var limits = MockGateway.Limits.none
        limits.tickByTickLines = MockGateway.Limits().tickByTickLines
        let rig = try await BrokerRig.connected(limits: limits)
        rig.holdsClock(true)
        for contract in [Self.apple, Self.nvidia, Self.tesla] {
            await rig.broker.subscribeTimeAndSales(contract)
        }
        try await rig.until("3 tapes opened") { await rig.gateway.requests(named: "TickByTickRequest").count == 3 }
        let beforeEvict = await rig.log.count
        await rig.broker.subscribeTimeAndSales(try Contract.etf("SPY"))
        try await rig.until("Apple tape told without a line") {
            await rig.log.since(beforeEvict).contains(.marketLineChanged(contractId: Self.apple.id, line: .trades, hasLine: false))
        }

        await rig.broker.unsubscribeTimeAndSales(Self.apple)
        let beforeReopen = await rig.log.count
        await rig.broker.unsubscribeTimeAndSales(Self.nvidia)
        await rig.broker.subscribeTimeAndSales(Self.apple)
        try await rig.until("Apple tape reopened on wire") {
            await rig.gateway.requests(named: "TickByTickRequest").dropFirst(4).contains { $0.group("contract")?.text("symbol") == "AAPL" }
        }
        await rig.gateway.trade("AAPL", price: 221.65, size: 500)
        try await rig.until("Apple tape prints again") {
            await rig.log.since(beforeReopen).contains {
                if case .tradePrint(Self.apple.id, let print) = $0 { print.price == 221.65 } else { false }
            }
        }
        let eventsAfterReopen = await rig.log.since(beforeReopen)
        #expect(
            eventsAfterReopen.contains(.marketLineChanged(contractId: Self.apple.id, line: .trades, hasLine: true)),
            "IBBroker must tell MarketHub the tape has a line again, or a late hasLine: false leaves it stuck."
        )
        await rig.end()
    }

    @Test("A234: MarketHub recovers book and tape lines after 309/10190 and an unfinished outage")
    @MainActor
    func depthAndTapeRecoverInMarketHubAfterUnfinishedOutage() async throws {
        let rig = try await BrokerRig.connected()
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a234-lines")
        defer { try? FileManager.default.removeItem(at: folder) }
        let hub = MarketHub(broker: rig.broker, clock: rig.clock, diskStore: try DiskStore(rootDirectory: folder))
        await hub.start()
        hub.setNeeds([.book(Self.apple, rows: 5), .trades(Self.apple)], for: .tradeBook)
        try await rig.until("book has rows and tape subscribed on wire") {
            let hasRows = hub.book(Self.apple).value?.bids.isEmpty == false
            let tapeCount = await rig.gateway.requests(named: "TickByTickRequest").count
            return hasRows && tapeCount == 1
        }
        let depthReq = try #require(await rig.gateway.requests(named: "MarketDepthRequest").first?.integer("reqId"))
        let tapeReq = try #require(await rig.gateway.requests(named: "TickByTickRequest").first?.integer("reqId"))

        await rig.gateway.notify(309, "Max number of market depth requests has been reached", id: depthReq)
        await rig.gateway.notify(10_190, "Max number of tick-by-tick requests has been reached.", id: tapeReq)
        try await rig.until("MarketHub records both lines as without line") {
            hub.contractIdsWithoutLine[.book]?.contains(Self.apple.id) == true
                && hub.contractIdsWithoutLine[.trades]?.contains(Self.apple.id) == true
        }

        // An outage that ends in a final refusal leaves `unfinishedOutage`; connecting again runs `openLinesAgain(all: true)`.
        await rig.gateway.setAccountsList("U0000001")
        await rig.gateway.dropConnections()
        try await rig.until("Keel gave up after final refusal") { await rig.broker.connectionState() == .disconnected }

        let beforeReconnect = await rig.log.count
        await rig.gateway.setAccountsList(nil)
        try await rig.broker.connect()
        try await rig.until("reconnected and fresh depth snapshot published") {
            let hasDepth = await Self.lastBook(rig, Self.apple, since: beforeReconnect)?.bids.isEmpty == false
            let tapeCount = await rig.gateway.requests(named: "TickByTickRequest").count
            return hub.connectionState.isConnected && hasDepth && tapeCount >= 2
        }
        await rig.gateway.trade("AAPL", price: 222.40, size: 100)
        try await rig.until("fresh print reached MarketHub") {
            hub.trades(Self.apple).value?.contains { $0.price == 222.40 } == true
        }
        await hub.settled()
        #expect(hub.contractIdsWithoutLine[.book]?.contains(Self.apple.id) != true, "Book must clear without-line state after cold reconnect")
        #expect(hub.contractIdsWithoutLine[.trades]?.contains(Self.apple.id) != true, "Tape must clear without-line state after cold reconnect")
        #expect(hub.book(Self.apple).value?.bids.isEmpty == false, "Book snapshots must not be dropped after cold reconnect")
        await hub.stop()
        await rig.end()
    }
}
