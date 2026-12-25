import Foundation
import KeelDomain
import KeelStorage
import KeelTestSupport
import KeelWire
import Synchronization
import Testing
@testable import KeelCore
@testable import KeelIB
@testable import KeelMock

/// `PLAN.md` `A110`: the hub of the app over the broker over the mock. Whatever was opened and closed while the connection was away, and
/// however long IBKR's history stays away: what is in sight goes on.
@Suite("A110: the candles in sight always go on", .timeLimit(.minutes(2)))
@MainActor
struct CandlesAlwaysGoOnTests {
    private static let question = "HistoricalDataRequest"
    private static let chart = MarketBarSeriesKey(contract: BrokerRig.apple, interval: .minute5, isLive: true)
    private static let other = MarketBarSeriesKey(contract: BrokerRig.apple, interval: .minute1, isLive: true)

    private struct Rig {
        let broker: BrokerRig
        let hub: MarketHub
        let folder: URL

        @MainActor
        func shows(_ key: MarketBarSeriesKey?, on surface: MarketSurface) {
            hub.setNeeds(key.map { [.bars($0, count: 40)] } ?? [], for: surface)
        }

        func questions() async -> [WireMessage] { await broker.gateway.requests(named: CandlesAlwaysGoOnTests.question) }

        /// What is traded from now on moves the last candle, within the price that no other one had.
        @MainActor
        func runs(_ key: MarketBarSeriesKey, at price: Double, _ way: String) async throws {
            try await broker.until("\(way): the candles are there") { hub.bars(key).isReady }
            try await broker.until("\(way): the candles go on") {
                await broker.gateway.trade(key.contract.symbol, price: price)
                return hub.bars(key).value?.last?.close == price
            }
        }

        func end() async {
            await hub.stop()
            await broker.end()
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func rig(
        _ scenario: WireScenario = WireScenarioBuilder.paperDay(), answerSeconds: Double = 1_000_000, lines: Int? = nil
    ) async throws -> Rig {
        var budget = IBMarketDataBudgetConfiguration()
        if let lines { budget.softMarketDataLinesLimit = lines }
        let broker = try await BrokerRig.connected(scenario, budget: budget, configure: { @Sendable in $0.answerSeconds = answerSeconds })
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-goes-on")
        let hub = MarketHub(broker: broker.broker, clock: broker.clock, diskStore: try DiskStore(rootDirectory: folder), configuration: .ofTheApp)
        await hub.start()
        return Rig(broker: broker, hub: hub, folder: folder)
    }

    // MARK: - 1: an outage

    enum Outage: String, CaseIterable, Sendable { case dataKept, dataLost, historyAway }

    /// Every way through `leaveBarsBehind`, `endKeptSeries`, `runsSinceTheOutage` and `askHistoryQuestionsAgain`, one after the other in
    /// one session, as a day has them. Each one ends with the same question: do the candles go on?
    @Test("PRF-outage-1: whichever pages were opened and closed while IBKR was away, the candles in sight go on", arguments: Outage.allCases)
    func walkThroughTheOutages(_ kind: Outage) async throws {
        let rig = try await rig()
        let (hub, broker) = (rig.hub, rig.broker)
        var price = 231.0
        func outage(_ meanwhile: () async throws -> Void) async throws {
            await broker.gateway.loseServer()
            try await broker.until("the hub knows that it is away") { !hub.connectionState.isConnected }
            try await meanwhile()
            await broker.gateway.restoreServer(keepingData: kind != .dataLost, withoutHistory: kind == .historyAway)
            try await broker.until("the hub knows that it is back") { hub.connectionState.isConnected }
        }
        func goesOn(_ way: String, _ key: MarketBarSeriesKey = Self.chart) async throws {
            if kind == .historyAway { await broker.gateway.setHistoryFarm(isConnected: true) }
            price += 0.25
            try await rig.runs(key, at: price, way)
        }

        rig.shows(Self.chart, on: .tradeChart)
        try await goesOn("before all")

        try await outage {}
        try await goesOn("the page stayed open")

        rig.shows(nil, on: .tradeChart)
        try await outage {}
        rig.shows(Self.chart, on: .tradeChart)
        try await goesOn("left before, opened after")

        rig.shows(nil, on: .tradeChart)
        try await outage { rig.shows(Self.chart, on: .tradeChart) }
        try await goesOn("left before, opened meanwhile")

        try await outage {
            rig.shows(nil, on: .tradeChart)
            rig.shows(Self.chart, on: .tradeChart)
        }
        try await goesOn("left and opened again meanwhile")

        try await outage { rig.shows(nil, on: .tradeChart) }
        rig.shows(Self.chart, on: .tradeChart)
        try await goesOn("left meanwhile, opened after")

        // The find of the proof: another chart is looked at only while nothing answers, and later again.
        try await outage {
            rig.shows(Self.other, on: .tradeChart)
            try await broker.until("nothing answered") { hub.activeTaskByGenerationKey.keys.allSatisfy { !$0.hasPrefix("bars|") } }
            rig.shows(Self.chart, on: .tradeChart)
        }
        try await goesOn("another one was looked at meanwhile")
        rig.shows(Self.other, on: .tradeChart)
        try await goesOn("the one that was looked at meanwhile", Self.other)

        // Two pages with the same candles: one goes while nothing answers.
        rig.shows(Self.chart, on: .tradeChart)
        rig.shows(Self.chart, on: .peek)
        try await outage { rig.shows(nil, on: .tradeChart) }
        try await goesOn("the other page stayed")
        rig.shows(Self.chart, on: .tradeChart)
        rig.shows(nil, on: .peek)
        try await goesOn("the first page is back")

        // Two outages in a row, the second right after the first.
        try await outage { rig.shows(nil, on: .tradeChart) }
        try await outage { rig.shows(Self.chart, on: .tradeChart) }
        try await goesOn("twice in a row")

        // The connection itself, not only the servers behind it.
        await broker.gateway.failConnections(with: .connectionRefused("away"))
        await broker.gateway.dropConnections()
        try await broker.until("the hub knows that the Gateway is gone") { !hub.connectionState.isConnected }
        try await broker.until("the lines are gone with the socket") { await broker.broker.barLines.isEmpty }
        rig.shows(nil, on: .tradeChart)
        rig.shows(Self.chart, on: .tradeChart)
        await broker.gateway.failConnections(with: nil)
        try await broker.until("Keel is connected again") { hub.connectionState.isConnected }
        try await goesOn("the Gateway was gone")

        try await broker.until("Only what is in sight, and what was a moment ago, runs.") {
            await broker.gateway.openLines.count { $0.hasPrefix("bars") } <= 2
        }
        await rig.end()
    }

    // MARK: - 2: a line that ends with nothing to show

    @Test("PRF-candles-10: a chart that is opened or asked for again as the hour turns, and gets \u{201C}no data\u{201D}, runs with the first trade")
    func noDataIsAskedAgain() async throws {
        let rig = try await rig()
        rig.shows(Self.chart, on: .tradeChart)
        rig.hub.setNeeds([.quote(BrokerRig.apple)], for: .tradeQuoteHeader)
        try await rig.runs(Self.chart, at: 231, "before")
        // The line is ended by IBKR, and its next two questions find nothing yet.
        let text = "Historical Market Data Service error message:HMDS query returned no data: AAPL@SMART Trades"
        let before = await rig.questions().count
        for _ in 0..<2 { await rig.broker.gateway.refuseNext(Self.question, code: 162, text: text) }
        await rig.broker.gateway.endLiveBars(code: 162, text: text)
        try await rig.broker.until("both questions found nothing") { await rig.questions().count >= before + 2 }
        try await rig.runs(Self.chart, at: 231.5, "after the first trade")
        #expect(rig.hub.bars(Self.chart).error == nil)
        await rig.end()
    }

    /// The moments at which a session of a stock changes, with the exchange that trades it then.
    struct Change: Sendable, CustomTestStringConvertible {
        let name: String, day: Int, minute: Int, venue: String
        var testDescription: String { name }
    }

    /// Dec 22 is a Tuesday, Dec 25 a holiday on a Friday; the weekend session goes to Sunday, 9 PM.
    private nonisolated static let changes = [
        Change(name: "8 PM, EARLY begins", day: 22, minute: 1_200, venue: "EARLY"),
        Change(name: "9 PM, OVERNIGHT begins", day: 22, minute: 1_260, venue: "SMART"),
        Change(name: "4 AM", day: 23, minute: 240, venue: "SMART"),
        Change(name: "9:30 AM", day: 23, minute: 570, venue: "SMART"),
        Change(name: "4 PM", day: 23, minute: 960, venue: "SMART"),
        Change(name: "the weekend begins", day: 25, minute: 1_200, venue: "EARLY"),
        Change(name: "the weekend ends", day: 27, minute: 1_260, venue: "SMART"),
    ]

    @Test("PRF-candles-10: as a session changes and IBKR has nothing to show yet, the open chart and the candles of an alert go on", arguments: changes)
    func sessionsChange(_ change: Change) async throws {
        var scenario = WireScenarioBuilder.upgradedEvening()
        let moment = TradeDate(year: 2026, month: 12, day: change.day).easternDate(minuteOfDay: change.minute)
        scenario.moment = moment.addingTimeInterval(-300)
        let rig = try await rig(scenario)
        rig.broker.holdsClock(true)
        let (hub, gateway, clock) = (rig.hub, rig.broker.gateway, rig.broker.clock)
        let chart = MarketBarSeriesKey(contract: BrokerRig.apple, interval: .minute5, extendedHours: true, isLive: true)
        hub.setNeeds([.quote(BrokerRig.apple)], for: .tradeQuoteHeader)
        rig.shows(chart, on: .tradeChart)
        // An alert reads the same series, and another one that no page shows.
        let ofAlert = MarketBarSeriesKey(contract: BrokerRig.apple, interval: .day1, isLive: true)
        #expect(try await hub.bars(ofDays: 10, chart)?.isEmpty == false)
        _ = try await hub.bars(ofDays: 60, ofAlert)
        try await rig.broker.until("the candles are there") {
            guard hub.bars(chart).isReady else { return false }
            return await rig.broker.broker.barLines.count == 2
        }
        #expect(clock.now < moment, "The change is still to come.")
        // IBKR ends what runs, and the first questions after the change find nothing.
        let text = "Historical Market Data Service error message:HMDS query returned no data: AAPL@SMART Trades"
        let before = await rig.questions().count
        for _ in 0..<3 { await gateway.refuseNext(Self.question, code: 162, text: text) }
        clock.setNow(moment.addingTimeInterval(1))
        await gateway.endLiveBars(code: 162, text: text)
        rig.broker.holdsClock(false)
        try await rig.broker.until("they found nothing") { await rig.questions().count >= before + 3 }
        let price = try #require(hub.bars(chart).value?.last?.close) + 0.5
        let start = await rig.broker.log.count
        try await rig.runs(chart, at: price, change.name)
        #expect(hub.bars(chart).value?.last.map { $0.timestamp >= moment } == true, "It has candles of the new session.")
        #expect(await rig.questions().last { $0.flag("keepUpToDate") && $0.text("barSizeSetting") == "5 mins" }?.group("contract")?.text("exchange") == change.venue)
        // The day of the alert has candles of the regular hours only: it runs, and moves from 9:30 AM on.
        try await rig.broker.until("both series run") {
            let lines = await rig.broker.broker.barLines.values
            return lines.count == 2 && lines.allSatisfy { !$0.waitsToAsk && !$0.isReplaying && $0.stoodStillAt == nil }
        }
        if change.minute == 570 {
            try await rig.broker.until("the candle of the alert goes on") {
                await gateway.trade("AAPL", price: price)
                return await rig.broker.log.since(start).contains { if case .liveBarUpdated(_, .day1, _, let bar) = $0 { bar.close == price } else { false } }
            }
        }
        // Three found nothing and one for each series was answered; no time is measured, the clock of the test runs ahead of a busy machine.
        let asked = await rig.questions().dropFirst(before).count { $0.flag("keepUpToDate") }
        #expect(asked <= 5, "\(asked) questions for two series")
        await rig.end()
    }

    @Test("A series that hears of a lost history server, with no word about the farm, is asked for again after a minute")
    func cutOffWithoutAWord() async throws {
        let rig = try await rig()
        rig.shows(Self.chart, on: .tradeChart)
        try await rig.runs(Self.chart, at: 231, "before")
        await rig.broker.gateway.losesHistory()
        await rig.broker.gateway.answersHistoryAgain()
        try await rig.runs(Self.chart, at: 231.5, "after a minute")
        await rig.end()
    }

    // MARK: - 3: a history that stays away

    @Test("The two lists of farms in the text of 1102 count as reports of the farms")
    func farmsInTheText() {
        let text = "Connectivity between IBKR and Trader Workstation has been restored - data maintained. All data farms are connected: usfarm."
        let farms = IBErrorClassifier.farmsNamedOnReturn(in: "Connectivity has been restored - data maintained." + MockGateway.namesOfFarms(withoutHistory: true))
        #expect(farms.filter { $0.connectivity == .broken }.map(\.name) == ["ushmds"])
        #expect(farms.filter { $0.connectivity == .connected }.map(\.name) == ["usfarm.nj", "hfarm", "usopt", "usfarm", "apachmds", "secdefhk"])
        #expect(farms.historyFarm?.connectivity == .broken)
        #expect(IBErrorClassifier.farmsNamedOnReturn(in: "Connectivity has been restored - data maintained.").isEmpty)
        #expect(IBErrorClassifier.farmsNamedOnReturn(in: text).allSatisfy { $0.connectivity == .connected })
    }

    @Test("While the farm is away only the trial asks, all say since when, and with 2106 everything in sight is there without a wait")
    func historyStaysAway() async throws {
        let rig = try await rig(answerSeconds: 10)
        let (hub, broker) = (rig.hub, rig.broker)
        let nvidia = MarketBarSeriesKey(contract: try .stock("NVDA"), interval: .minute5, isLive: true)
        rig.shows(Self.chart, on: .tradeChart)
        try await rig.runs(Self.chart, at: 231, "before")
        await broker.gateway.loseServer()
        try await broker.until("it is away") { !hub.connectionState.isConnected }
        await broker.gateway.restoreServer(keepingData: true, withoutHistory: true)
        try await broker.until("the farm is known to be away") { hub.isHistoryFarmAway }
        let since = try #require(hub.historySilentSince)

        let before = await rig.questions().count
        hub.setNeeds([.bars(nvidia, count: 40), .volatility(nvidia.contract), .scan("TOP_PERC_GAIN"), .headlines(symbol: "NVDA", limit: 5)], for: .peek)
        let start = broker.clock.now
        try await broker.until("ten minutes went by") { broker.clock.now.timeIntervalSince(start) > 600 }
        #expect(hub.historySilentSince == since)
        #expect(!hub.bars(nvidia).isReady && !hub.seriesStore.barsBeforeTheAnswer(for: Self.chart).isEmpty, "What there was stays in sight.")
        // One trial at a time, at most one every ten seconds that it takes to go unanswered; nothing for each chart, tile and figure.
        let kinds = await rig.questions().dropFirst(before).map { $0.text("whatToShow") }
        #expect(kinds.count <= 45 && kinds.allSatisfy { $0 == "TRADES" }, "\(kinds)")
        #expect(await broker.gateway.requests(named: "ScannerSubscriptionRequest").isEmpty)
        #expect(await broker.gateway.requests(named: "HistoricalNewsRequest").isEmpty)

        await broker.gateway.setHistoryFarm(isConnected: true)
        let back = broker.clock.now
        try await broker.until("everything is there") {
            hub.bars(nvidia).isReady && hub.volatility(nvidia.contract).isReady && hub.scan("TOP_PERC_GAIN").value?.isEmpty == false
                && hub.headlines("NVDA").isReady
        }
        #expect(broker.clock.now.timeIntervalSince(back) < 60)
        #expect(hub.historySilentSince == nil)
        try await rig.runs(Self.chart, at: 232, "the chart after it")
        try await rig.runs(nvidia, at: 188, "the other one after it")
        await rig.end()
    }

    /// Holds back the word that the history is away until Keel counts as connected: IB Gateway says it in the same moment.
    private struct LateWord: IBTransport {
        let inner: any IBTransport
        let isOpen: @Sendable () async -> Bool

        var isConnected: Bool { get async { await inner.isConnected } }
        func connect() async throws { try await inner.connect() }
        func send(_ data: Data) async throws { try await inner.send(data) }
        func close() async { await inner.close() }
        func receive() async throws -> Data? {
            let chunk = try await inner.receive()
            if let chunk, chunk.range(of: Data("connection is broken".utf8)) != nil {
                while await !isOpen() { await Task.yield() }
            }
            return chunk
        }
    }

    @Test("What IBKR says of its farms in the moment of the connection is not lost to the list that the connection began with")
    func farmsOfTheFirstMoment() async throws {
        let client = Mutex<IBClient?>(nil)
        let rig = await BrokerRig(wrap: { inner in
            LateWord(inner: inner) { await client.withLock { $0 }?.state.isConnectedToGateway ?? true }
        })
        client.withLock { $0 = rig.client }
        await rig.gateway.losesHistory()
        for round in 1...40 {
            try await rig.broker.connect()
            #expect(await rig.broker.farms.historyFarm?.connectivity == .broken, "connection \(round)")
            await rig.broker.disconnect()
        }
        await rig.end()
    }

    @Test("Candles that are left in the moment they are asked for leave no line behind, and whoever asks next gets an answer")
    func leftInTheSameMoment() async throws {
        let rig = try await BrokerRig.connected(configure: { @Sendable in $0.answerSeconds = 30 })
        let broker = rig.broker
        func ask() async throws -> BarAnswer {
            try await broker.barAnswer(
                contract: BrokerRig.apple, interval: .minute5, query: .latest(count: 40), extendedHours: false, keepUpToDate: true
            )
        }
        @Sendable func stop() async { await broker.stopLiveBars(contract: BrokerRig.apple, interval: .minute5, extendedHours: false) }
        for round in 1...30 {
            let question = Task { try await ask() }
            await withTaskGroup { group in
                for wait in 0..<16 {
                    group.addTask {
                        for _ in 0..<wait { await Task.yield() }
                        await stop()
                    }
                }
            }
            // One that came after all of them is read by somebody, who leaves now.
            if (try? await question.value) != nil { await stop() }
            try await rig.until("round \(round): no line is open") { await rig.gateway.openLines.allSatisfy { !$0.hasPrefix("bars") } }
        }
        #expect(try await !ask().bars.isEmpty)
        await rig.end()
    }

    @Test("A client that connects while the farm is away hears it at once, and its first chart is there when it is back")
    func connectedWhileAway() async throws {
        let rig = try await rig(answerSeconds: 10)
        await rig.broker.gateway.losesHistory()
        await rig.broker.broker.disconnect()
        try await rig.broker.broker.connect()
        try await rig.broker.until("it is known") { rig.hub.isHistoryFarmAway }
        rig.shows(Self.chart, on: .tradeChart)
        rig.hub.setNeeds([.trades(BrokerRig.apple)], for: .tradeBook)
        try await rig.broker.until("the trades are asked for") { await rig.broker.gateway.requests(named: "TickByTickRequest").count == 1 }
        #expect(!rig.hub.bars(Self.chart).isReady)
        await rig.broker.gateway.setHistoryFarm(isConnected: true)
        try await rig.runs(Self.chart, at: 231, "the first chart")
        try await rig.broker.until("and so are the trades") {
            await rig.broker.gateway.trade("AAPL", price: 231.75)
            return rig.hub.trades(BrokerRig.apple).value?.first?.price == 231.75
        }
        await rig.end()
    }

    @Test("A tape that IBKR refuses because of streams that are not Keel's is asked for again by itself, as long as somebody wants it")
    func tapeRefused() async throws {
        let rig = try await rig()
        for _ in 0..<2 {
            await rig.broker.gateway.refuseNext("TickByTickRequest", code: 10_190, text: "Max number of tick-by-tick requests has been reached.")
        }
        func open() async -> Int { await rig.broker.gateway.openLines.count { $0.hasPrefix("tape") } }
        let start = rig.broker.clock.now
        rig.hub.setNeeds([.trades(BrokerRig.apple)], for: .tradeBook)
        try await rig.broker.until("the third question has its place") { await open() == 1 }
        #expect(rig.broker.clock.now.timeIntervalSince(start) >= 90, "after half a minute, then after a minute")
        try await rig.broker.until("the page has its trades") {
            await rig.broker.gateway.trade("AAPL", price: 231.75)
            return rig.hub.trades(BrokerRig.apple).value?.first?.price == 231.75
        }
        await rig.end()
    }

    @Test("Trades that were asked for while the history was away come when it is back, and nobody asks for them twice")
    func tapeAfterTheSilence() async throws {
        let rig = try await rig(answerSeconds: 10)
        let (hub, gateway) = (rig.hub, rig.broker.gateway)
        await gateway.loseServer()
        try await rig.broker.until("it is away") { !hub.connectionState.isConnected }
        await gateway.restoreServer(keepingData: true, withoutHistory: true)
        try await rig.broker.until("the farm is known to be away") { hub.isHistoryFarmAway }
        hub.setNeeds([.trades(BrokerRig.apple)], for: .tradeBook)
        try await rig.broker.until("they are asked for") { await gateway.requests(named: "TickByTickRequest").count == 1 }
        for _ in 0..<20 { await gateway.trade("AAPL", price: 231) }
        #expect(hub.trades(BrokerRig.apple).value?.isEmpty ?? true)
        await gateway.setHistoryFarm(isConnected: true)
        try await rig.broker.until("the page has its trades") {
            await gateway.trade("AAPL", price: 231.75)
            return hub.trades(BrokerRig.apple).value?.first?.price == 231.75
        }
        #expect(await gateway.requests(named: "TickByTickRequest").count == 2)
        // The farm goes and comes, and the trades have gone on all the time: they are not asked for again.
        await gateway.setHistoryFarm(isConnected: false)
        try await rig.broker.until("the farm is known to be away") { hub.isHistoryFarmAway }
        try await rig.broker.until("a trade came meanwhile") {
            await gateway.trade("AAPL", price: 232)
            return hub.trades(BrokerRig.apple).value?.first?.price == 232
        }
        await gateway.setHistoryFarm(isConnected: true)
        try await rig.broker.until("it is back") { !hub.isHistoryFarmAway }
        #expect(await gateway.requests(named: "TickByTickRequest").count == 2)
        await rig.end()
    }

    @Test("Prices that need the line of a chart nobody sees any more do not wait for its candles, which do not come")
    func linesOfAQuestionWithoutAnswer() async throws {
        let rig = try await rig(lines: 10)
        let (hub, gateway) = (rig.hub, rig.broker.gateway)
        rig.shows(Self.other, on: .tradeChart)
        try await rig.runs(Self.other, at: 231, "before")
        await gateway.losesHistory()
        let asked = await rig.questions().count
        // With the hours around the regular ones it also asks for the night on EARLY, whose answer is kept for others.
        rig.shows(MarketBarSeriesKey(contract: BrokerRig.apple, interval: .minute5, extendedHours: true, isLive: true), on: .tradeChart)
        try await rig.broker.until("the trial asks, on both venues") {
            let venues = await rig.questions().dropFirst(asked).compactMap { $0.group("contract")?.text("exchange") }
            return Set(venues).isSuperset(of: ["SMART", "EARLY"])
        }
        rig.shows(nil, on: .tradeChart)
        let contracts = try ["AAPL", "NVDA", "MSFT", "TSLA", "AMD", "META", "SPY", "QQQ", "TSM", "GOOGL"].map { try Contract.stock($0) }
        hub.setNeeds(Set(contracts.map { .quote($0) }), for: .optionChain)
        #expect(hub.marketDataLinesLimit == 10)
        // Without an answer the trial waits as long as the test runs.
        try await rig.broker.until("the lines are asked for") { await gateway.requests(named: "MarketDataRequest").count >= contracts.count }
        #expect(!(await gateway.requests(named: "CancelHistoricalData").isEmpty), "IBKR was told that nobody waits for the candles.")
        await rig.end()
    }

    // MARK: - 6: running through a list

    @Test("JN4-L3: running through a list with Facts and News open asks for nothing of the symbols only passed")
    func passedSymbols() async throws {
        let rig = try await rig()
        let symbols = ["AAPL", "NVDA", "MSFT", "TSLA", "AMD", "META"]
        func open(_ symbol: String) throws {
            let contract = try Contract.stock(symbol)
            rig.hub.setNeeds([.bars(.init(contract: contract, interval: .minute5, isLive: true), count: 40)], for: .tradeChart)
            rig.hub.setNeeds([.volatility(contract), .headlines(symbol: symbol, limit: 12)], for: .tradeDetail)
        }
        func asked(_ name: String) async -> Int { await rig.broker.gateway.requests(named: name).count }
        try open("AAPL")
        try await rig.broker.until("the first one is there") {
            rig.hub.volatility(BrokerRig.apple).isReady && rig.hub.headlines("AAPL").isReady
        }
        let (news, history) = (await asked("HistoricalNewsRequest"), await rig.questions().count { $0.text("whatToShow") == "OPTION_IMPLIED_VOLATILITY" })
        rig.broker.holdsClock(true)
        for symbol in symbols.dropFirst() { try open(symbol) }
        rig.broker.holdsClock(false)
        try await rig.broker.until("the last one is there") {
            rig.hub.volatility(try .stock("META")).isReady && rig.hub.headlines("META").isReady
        }
        #expect(await asked("HistoricalNewsRequest") <= news + 2)
        #expect(await rig.questions().count { $0.text("whatToShow") == "OPTION_IMPLIED_VOLATILITY" } <= history + 2)
        // Back to the first one within minutes: what was there stands there.
        let again = await asked("HistoricalNewsRequest")
        try open("AAPL")
        #expect(rig.hub.volatility(BrokerRig.apple).isReady && rig.hub.headlines("AAPL").isReady)
        let start = rig.broker.clock.now
        try await rig.broker.until("a while later") { rig.broker.clock.now.timeIntervalSince(start) > 20 }
        #expect(await asked("HistoricalNewsRequest") == again)
        await rig.end()
    }
}
