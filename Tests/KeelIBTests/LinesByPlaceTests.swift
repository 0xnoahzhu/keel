import Foundation
@testable import KeelCore
import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelStorage
import KeelWire
import Testing

/// Who keeps a line when there are too few: only the places of the app decide (`PLAN.md` `A97`).
@Suite("A97: the lines go by their places")
struct LinesByPlaceTests {
    private static func target(_ symbol: String) -> IBSubscriptionTarget {
        IBSubscriptionTarget(wireContract: IBWireContract(symbol: symbol, secType: "STK", exchange: "SMART", currency: "USD"), contractId: symbol)
    }

    private static func budget(lines: Int) -> MarketDataBudget {
        var configuration = IBMarketDataBudgetConfiguration()
        configuration.softMarketDataLinesLimit = lines
        return MarketDataBudget(configuration: configuration)
    }

    private static func places(_ places: [String: QuotePlace]) -> [String: QuotePlace] {
        Dictionary(uniqueKeysWithValues: places.map { (target($0.key).key, $0.value) })
    }

    private static func live(_ budget: MarketDataBudget) -> Set<String> { Set(budget.activeQuoteLines.map(\.target.symbol)) }

    @Test("The stock of the page keeps its line however many strikes are asked for after it")
    func pageBeforeStrikes() {
        var next: Int32 = 0
        func number() -> Int32 { next += 1; return next }
        var budget = Self.budget(lines: 4)
        var places: [String: QuotePlace] = ["PAGE": QuotePlace(.page, order: 1), "HELD": QuotePlace(.held, order: 2)]
        for index in 0..<8 { places["K\(index)"] = QuotePlace(.strikes, order: -index) }
        _ = budget.rank(Self.places(places), allocateReqId: number)
        for symbol in ["PAGE", "HELD"] + (0..<8).reversed().map({ "K\($0)" }) {
            _ = budget.acquireQuote(target: Self.target(symbol), allocateReqId: number)
        }
        #expect(Self.live(budget) == ["PAGE", "HELD", "K0", "K1"], "The nearest strikes, though they were asked for last.")

        // Somebody asks once more for a strike far out: it takes no line of a higher place.
        #expect(budget.claimQuote(target: Self.target("K7"), allocateReqId: number)?.wireRequests.isEmpty == true)
        #expect(Self.live(budget) == ["PAGE", "HELD", "K0", "K1"])
    }

    @Test("New places move the lines at once, and say who lost one")
    func newPlaces() {
        var next: Int32 = 0
        func number() -> Int32 { next += 1; return next }
        var budget = Self.budget(lines: 2)
        _ = budget.rank(Self.places(["A": QuotePlace(.rows, order: 3), "B": QuotePlace(.rows, order: 2), "C": QuotePlace(.rows, order: 1)]), allocateReqId: number)
        for symbol in ["A", "B", "C"] { _ = budget.acquireQuote(target: Self.target(symbol), allocateReqId: number) }
        #expect(Self.live(budget) == ["A", "B"])
        let moved = budget.rank(
            Self.places(["A": QuotePlace(.outOfSight, order: 3), "B": QuotePlace(.rows, order: 2), "C": QuotePlace(.page, order: 1)]), allocateReqId: number
        )
        #expect(Self.live(budget) == ["B", "C"])
        #expect(moved.shed.map(\.target.symbol) == ["A"] && moved.requests.count == 2)
        #expect(budget.rank(Self.places(["A": QuotePlace(.outOfSight, order: 3), "B": QuotePlace(.rows, order: 2), "C": QuotePlace(.page, order: 1)]), allocateReqId: number).requests.isEmpty)
    }

    @Test("An alert with a place of its own is not the first to go, and an order never goes")
    func alertsAndOrders() {
        var next: Int32 = 0
        func number() -> Int32 { next += 1; return next }
        var budget = Self.budget(lines: 2)
        _ = budget.rank(Self.places(["ALERT": QuotePlace(.held, order: 1), "ROW": QuotePlace(.rows, order: 2), "ORDER": QuotePlace(.strikes)]), allocateReqId: number)
        _ = budget.acquireQuote(target: Self.target("ALERT"), role: .alert, allocateReqId: number)
        _ = budget.acquireQuote(target: Self.target("ROW"), allocateReqId: number)
        _ = budget.acquireQuote(target: Self.target("ORDER"), role: .order, allocateReqId: number)
        #expect(Self.live(budget) == ["ALERT", "ORDER"])
    }

    @Test("A quote that IBKR refuses for good gives its line to the next one, is not ended, and is asked for anew with a new reader or connection")
    func refusedForGood() {
        var next: Int32 = 0
        func number() -> Int32 { next += 1; return next }
        var budget = Self.budget(lines: 1)
        _ = budget.rank(Self.places(["A": QuotePlace(.page), "B": QuotePlace(.strikes)]), allocateReqId: number)
        for symbol in ["A", "B"] { _ = budget.acquireQuote(target: Self.target(symbol), allocateReqId: number) }
        #expect(Self.live(budget) == ["A"])
        let refused = budget.refuseQuote(target: Self.target("A"), allocateReqId: number)
        #expect(refused.ended == 1 && refused.requests.count == 1 && Self.live(budget) == ["B"])
        // Its reader goes: there is nothing to end.
        var other = budget
        #expect(other.releaseQuote(target: Self.target("A"), allocateReqId: number).isEmpty)
        #expect(other.buildFullRestoreReplayRequests(allocateReqId: number).count == 1)
        _ = budget.releaseQuote(target: Self.target("B"), allocateReqId: number)
        #expect(Self.live(budget).isEmpty)
        var again = budget
        #expect(again.buildFullRestoreReplayRequests(allocateReqId: number).count == 1 && Self.live(again) == ["A"])
        #expect(budget.acquireQuote(target: Self.target("A"), allocateReqId: number).wireRequests.count == 1 && Self.live(budget) == ["A"])
    }

    @Test("A price under the number of a refused quote gives it its line again: it is counted and ended like every other one")
    func refusedAndThenAPrice() throws {
        var next: Int32 = 0
        func number() -> Int32 { next += 1; return next }
        var budget = Self.budget(lines: 2)
        _ = budget.acquireQuote(target: Self.target("A"), allocateReqId: number)
        let refused = budget.refuseQuote(target: Self.target("A"), allocateReqId: number)
        let ended = try #require(refused.ended)
        #expect(Self.live(budget).isEmpty && budget.quoteEntry(forReqId: ended)?.target.key == Self.target("A").key)
        let isAnother = budget.refusedQuoteGivesPrices(reqId: ended + 1)
        #expect(!isAnother && Self.live(budget).isEmpty)
        let isBack = budget.refusedQuoteGivesPrices(reqId: ended)
        #expect(isBack && Self.live(budget) == ["A"])
        let isBackTwice = budget.refusedQuoteGivesPrices(reqId: ended)
        #expect(!isBackTwice && Self.live(budget) == ["A"])
        let end = budget.releaseQuote(target: Self.target("A"), allocateReqId: number)
        guard case .cancelMktData(let request)? = end.first else { Issue.record("\(end)"); return }
        #expect(end.count == 1 && request.reqId == ended && Self.live(budget).isEmpty)
    }

    @Test("After a new connection the highest place is asked for first")
    func restoredInOrder() {
        var next: Int32 = 0
        func number() -> Int32 { next += 1; return next }
        var budget = Self.budget(lines: 3)
        for symbol in ["STRIKE", "ROW", "PAGE"] { _ = budget.acquireQuote(target: Self.target(symbol), allocateReqId: number) }
        _ = budget.rank(Self.places(["STRIKE": QuotePlace(.strikes), "ROW": QuotePlace(.rows), "PAGE": QuotePlace(.page)]), allocateReqId: number)
        let asked = budget.buildFullRestoreReplayRequests(allocateReqId: number).compactMap { request in
            if case .reqMktData(let line) = request { line.contract.symbol } else { nil }
        }
        #expect(asked == ["PAGE", "ROW", "STRIKE"])
    }

    @Test("The budget tells the ceiling that holds")
    func ceilingThatHolds() {
        #expect(Self.budget(lines: 50).brokerDataBudget().marketDataLinesLimit == 50)
    }
}

/// The hub over the broker and the mock gateway: twenty lines for a page, a strip, a list and a chain (`PLAN.md` `A97`).
@Suite("A97: the hub gives the lines their places", .timeLimit(.minutes(2)))
@MainActor
struct PlacesInTheHubTests {
    private static let ceiling = 20

    private func withHub(
        grace: Double = 3, _ work: (MarketHub, BrokerRig, _ expiries: [String]) async throws -> Void
    ) async throws {
        var budget = IBMarketDataBudgetConfiguration()
        budget.softMarketDataLinesLimit = Self.ceiling
        let scenario = WireScenarioBuilder.paperDay()
        let rig = try await BrokerRig.connected(scenario, budget: budget)
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-places")
        defer { try? FileManager.default.removeItem(at: folder) }
        let hub = MarketHub(
            broker: rig.broker, clock: rig.clock, diskStore: try DiskStore(rootDirectory: folder),
            configuration: MarketHubConfiguration(releaseGraceSeconds: grace, tradesGraceSeconds: max(15, grace))
        )
        await hub.start()
        let listed = try await rig.broker.optionExpirations(underlying: "AAPL").map(\.id)
        try await work(hub, rig, Array(listed.dropFirst()))
        await hub.stop()
        await rig.end()
    }

    private func strikes(_ hub: MarketHub, _ expiry: String) -> [Double] { hub.chain("AAPL", expiry: expiry).value?.chain.rows.map(\.strike) ?? [] }

    private func options(_ strikes: [Double], _ expiry: String) throws -> [Contract] {
        try strikes.flatMap { strike in
            try [OptionRight.call, .put].map { try Contract.option(underlying: "AAPL", expiry: expiry, strike: strike, right: $0) }
        }
    }

    private func isLive(_ hub: MarketHub, _ contract: Contract) -> Bool {
        guard hub.contractIdsWithoutLine[.quote]?.contains(contract.id) != true, hub.linePlan.lined.contains(contract.id) else { return false }
        return hub.quote(contract).value.map { !$0.feedKind.isFrozen && !$0.awaitsPrices } ?? false
    }

    @Test("The page, the strip and the legs keep their lines; the strikes share the rest from the money outwards, the others are asked for in turn")
    func strikesTakeTheRest() async throws {
        try await withHub { hub, rig, expiries in
            let expiry = try #require(expiries.first)
            let strip = try ["SPY", "QQQ"].map { try Contract.stock($0) }
            let leg = try #require(expiries.last)
            hub.setNeeds(strip.map { .quote($0) }, for: .marketStrip)
            hub.setNeeds([.quote(BrokerRig.apple), .chain("AAPL", expiry: expiry), .chain("AAPL", expiry: leg)], for: .optionChain)
            try await rig.until("both chains") { !strikes(hub, expiry).isEmpty && !strikes(hub, leg).isEmpty }
            #expect(hub.marketDataLinesLimit == Self.ceiling)
            let spot = 221.26
            let near = strikes(hub, expiry).sorted { abs($0 - spot) < abs($1 - spot) }.prefix(12)
            let farLeg = try options([strikes(hub, leg)[0]], leg)
            hub.setNeeds(farLeg.map { .quote($0) }, for: .strategyBuilder)
            let shown = hub.fromTheMoney(try options(near.sorted(), expiry), spot: spot)
            #expect(shown.first?.option?.strike == near.first)
            hub.setNeeds([.quote(BrokerRig.apple), .chain("AAPL", expiry: expiry), .chain("AAPL", expiry: leg)] + shown.map { .quote($0) }, for: .optionChain)

            // 20 lines: one for the stock, two for the strip, two for the legs, fifteen for strikes.
            #expect(hub.linePlan.strikesWithoutLine.map(\.id) == shown.dropFirst(15).map(\.id))
            let kept = [BrokerRig.apple] + strip + farLeg + shown.prefix(15)
            try await rig.until("all of them have prices") { kept.allSatisfy { isLive(hub, $0) } }
            #expect(hub.strikeLines == StrikeLines(live: 15, wanted: shown.count, ceiling: 20))
            #expect(await rig.client.currentDataBudget().marketDataLinesUsed == 20)
            // The nearest are asked for first, though all of them waited for the places.
            let asked = await rig.gateway.requests(named: "MarketDataRequest").filter { !$0.flag("snapshot") }.compactMap { $0.group("contract") }
                .filter { $0.text("lastTradeDateOrContractMonth") == expiry }.compactMap { Double($0.text("strike")) }
            #expect(Set(asked.prefix(6)) == Set(near.prefix(3)), "\(asked)")
            try await rig.until("the others were asked for once and say since when they stand") {
                shown.dropFirst(15).allSatisfy { contract in
                    guard let option = contract.option else { return false }
                    let quote = hub.chain("AAPL", expiry: expiry).value?.chain.quote(strike: option.strike, right: option.right)
                    return quote?.bid != nil && quote?.standingSince != nil
                }
            }
            // And again, in turn.
            let last = try #require(shown.last)
            let first = try #require(hub.linePlan.askedOnce[last.id])
            try await rig.until("renewed") { hub.linePlan.askedOnce[last.id].map { $0 > first } ?? false }

            // Another expiry: the legs and the page go on.
            hub.setNeeds([.quote(BrokerRig.apple), .chain("AAPL", expiry: leg)], for: .optionChain)
            #expect(([BrokerRig.apple] + strip + farLeg).allSatisfy { isLive(hub, $0) })
        }
    }

    @Test("A page that is opened takes the lines of the rows, the oldest first, and gives them back")
    func pageBeforeRows() async throws {
        try await withHub { hub, rig, _ in
            let stocks = try [
                "NVDA", "MSFT", "AMZN", "META", "TSLA", "AMD", "SPY", "QQQ", "AVGO", "TSM", "IWM", "GOOGL", "NFLX", "INTC", "KO", "TLT", "SMCI"
            ].map { try Contract.stock($0) }
            let budget = 20 - stocks.count
            hub.setNeeds(stocks.map { .quote($0) }, for: .watchlist)
            try await rig.until("the list") { stocks.allSatisfy { isLive(hub, $0) } }
            let indices = Contract.builtInIndices.prefix(budget + 1)
            hub.setNeeds(indices.map { .quote($0) }, for: .marketStrip)
            hub.setNeeds([.quote(BrokerRig.apple)], for: .activeSymbol)
            try await rig.until("the page and the strip") { ([BrokerRig.apple] + indices).allSatisfy { isLive(hub, $0) } }
            try await rig.until("the last two rows gave way") {
                hub.contractIdsWithoutLine[.quote] == Set(stocks.suffix(2).map(\.id))
            }
            // A row out of sight gives way to one in sight.
            hub.setOutOfSight(["NVDA", "MSFT"], for: .watchlist)
            try await rig.until("the rows in sight have the lines") {
                hub.contractIdsWithoutLine[.quote] == Set(stocks.prefix(2).map(\.id))
            }
            hub.release(.marketStrip)
            try await rig.until("everything has a line again") { hub.contractIdsWithoutLine[.quote]?.isEmpty != false }
        }
    }

    @Test("Rows of a list that cannot be seen leave their lines to the strikes in sight, and take them back when they come into sight")
    func strikesBeforeRowsOutOfSight() async throws {
        try await withHub { hub, rig, expiries in
            // No timer needs to run here: holding the test clock keeps background one-time quote turns from racing the line changes.
            rig.holdsClock(true)
            let expiry = try #require(expiries.first)
            let rows = try ["NVDA", "MSFT", "AMZN", "META", "TSLA", "AMD", "SPY", "QQQ", "AVGO", "TSM"].map { try Contract.stock($0) }
            hub.setNeeds(rows.map { .quote($0) }, for: .watchlist)
            hub.setNeeds([.quote(BrokerRig.apple), .chain("AAPL", expiry: expiry)], for: .optionChain)
            try await rig.until("the chain and ceiling") { !strikes(hub, expiry).isEmpty && hub.marketDataLinesLimit == Self.ceiling }
            let near = strikes(hub, expiry).sorted { abs($0 - 221.26) < abs($1 - 221.26) }.prefix(12)
            let shown = hub.fromTheMoney(try options(Array(near), expiry), spot: 221.26)
            hub.setNeeds([.quote(BrokerRig.apple), .chain("AAPL", expiry: expiry)] + shown.map { .quote($0) }, for: .optionChain)
            // Twenty lines: the stock, ten rows, nine strikes.
            try await rig.until("nine strikes have prices") {
                ([BrokerRig.apple] + rows + shown.prefix(9)).allSatisfy { isLive(hub, $0) }
                    && hub.strikeLines == StrikeLines(live: 9, wanted: 24, ceiling: 20)
            }

            hub.setOutOfSight(Set(rows.suffix(6).map(\.symbol)), for: .watchlist)
            try await rig.until("fifteen strikes have prices, and the rows in sight too") {
                (shown.prefix(15) + rows.prefix(4)).allSatisfy { isLive(hub, $0) } && hub.strikeLines?.live == 15
            }
            #expect(hub.contractIdsWithoutLine[.quote] == Set(rows.suffix(6).map(\.id)))

            // Running candles take a line as well, and give it back to a strike by themselves when they end.
            let candles = MarketBarSeriesKey(contract: rows[0], interval: .minute1, extendedHours: false, isLive: true)
            hub.setNeeds([.bars(candles, count: 60)], for: .tradeChart)
            try await rig.until("candles run") {
                let used = await rig.client.currentDataBudget().liveBarStreamsUsed
                return hub.bars(candles).isReady && hub.barLeasesByKey[candles]?.isLiveSubscribed == true && used == 1
            }
            hub.reconcileLines()
            #expect(hub.strikeLines?.live == 14)
            hub.release(.tradeChart)
            try await rig.until("the line of the candles belongs to a strike") {
                let used = await rig.client.currentDataBudget().liveBarStreamsUsed
                return hub.strikeLines?.live == 15 && isLive(hub, shown[14]) && used == 0
            }

            hub.setOutOfSight([], for: .watchlist)
            #expect(hub.strikeLines?.live == 9)
            try await rig.until("the rows have their lines again") { rows.allSatisfy { isLive(hub, $0) } }
        }
    }

    @Test("A chain seen a minute ago is there at once and is not asked for again; one that was left before it came is taken back")
    func comingBack() async throws {
        try await withHub { hub, rig, expiries in
            let expiry = try #require(expiries.first)
            func questions() async -> Int { await rig.gateway.requests(named: "SecDefOptParamsRequest").count }
            hub.setNeeds([.expirations("AAPL"), .chain("AAPL", expiry: expiry)], for: .optionChain)
            try await rig.until("the chain") { !strikes(hub, expiry).isEmpty && hub.expirations("AAPL").value != nil }
            let asked = await questions()
            hub.release(.optionChain)
            let left = rig.clock.now
            try await rig.until("a minute is over") { rig.clock.now.timeIntervalSince(left) > 60 }
            hub.setNeeds([.expirations("AAPL"), .chain("AAPL", expiry: expiry)], for: .optionChain)
            #expect(!strikes(hub, expiry).isEmpty)
            await hub.settled()
            #expect(await questions() == asked)

            let others = expiries.dropFirst().prefix(3)
            for other in others { hub.setNeeds([.expirations("AAPL"), .chain("AAPL", expiry: other)], for: .optionChain) }
            #expect(hub.activeTaskByGenerationKey.keys.filter { $0.hasPrefix("chain|") } == ["chain|AAPL|\(others.last ?? "")"])
        }
    }

    @Test("What nobody reads any more is struck out while the connection is away: afterwards it is neither opened nor ended")
    func leftBeforeAnOutage() async throws {
        // By itself no line would ever be given back here.
        try await withHub(grace: 1_000_000_000) { hub, rig, _ in
            let gone = try ["NVDA", "MSFT"].map { try Contract.stock($0) }
            let goneLater = try Contract.stock("TSLA"), kept = BrokerRig.apple
            hub.setNeeds(([kept, goneLater] + gone).map { .quote($0) }, for: .watchlist)
            // The page of the first one has its order book and its trades as well.
            hub.setNeeds([.book(gone[0], rows: 10), .trades(gone[0])], for: .tradeBook)
            try await rig.until("prices") { ([kept, goneLater] + gone).allSatisfy { isLive(hub, $0) } }
            try await rig.until("the book and the trades") { hub.book(gone[0]).value?.bids.isEmpty == false && hub.trades(gone[0]).value != nil }
            func symbols() async -> [String] {
                await rig.gateway.requests(named: "MarketDataRequest").compactMap { $0.group("contract")?.text("symbol") }
            }
            func ended() async -> Int {
                var count = 0
                for name in ["CancelMarketData", "CancelMarketDepth", "CancelTickByTick"] { count += await rig.gateway.requests(named: name).count }
                return count
            }
            func booksAndTrades() async -> Int {
                await rig.gateway.requests(named: "MarketDepthRequest").count + rig.gateway.requests(named: "TickByTickRequest").count
            }
            #expect(await booksAndTrades() == 2)

            // Left a moment ago, their lines are still open: then the connection goes, and one more is left during the outage.
            hub.setNeeds([.quote(kept), .quote(goneLater)], for: .watchlist)
            hub.release(.tradeBook)
            await rig.gateway.loseServer()
            try await rig.until("away") { !hub.connectionState.isConnected }
            hub.setNeeds([.quote(kept)], for: .watchlist)
            try await rig.until("nothing is left of them") { !gone.contains { hub.linePlan.lined.contains($0.id) } && hub.quoteSlotsByContractId.count == 1 }
            await hub.settled()
            let (asked, endedBefore) = (await symbols().count, await ended())
            await rig.gateway.restoreServer(keepingData: false)
            try await rig.until("back") { hub.connectionState.isConnected && isLive(hub, kept) }
            await hub.settled()
            #expect(Set(await symbols().dropFirst(asked)) == ["AAPL"])
            #expect(await ended() == endedBefore)
            #expect(await booksAndTrades() == 2)
        }
    }

    @Test("The mock ends a one-time quote as late as IB does")
    func lateEnd() async throws {
        #expect(MockGateway.Timing.recorded.snapshotEnd == 11)
        var timing = MockGateway.Timing.immediate
        timing.snapshotEnd = 11
        let rig = await MockGatewayRig(timing: timing)
        _ = try await rig.client.connect()
        let (client, clock) = (rig.client, rig.clock)
        let reqId = await client.allocateRequestId()
        let start = clock.now
        let question = Task {
            _ = try await client.answer(
                to: .reqMktData(IBMarketDataRequest(reqId: reqId, contract: IBWireContract(symbol: "SPY"), snapshot: true)), reqId: reqId
            ) { if case .tickSnapshotEnd(let end) = $0, end.reqId == reqId { .end } else { .pass } }
            return clock.now.timeIntervalSince(start)
        }
        await rig.gateway.waitForRequest("MarketDataRequest", count: 1)
        let ticker = Task { while (try? await Task.sleep(for: .milliseconds(5))) != nil { clock.advance(by: .milliseconds(500)) } }
        #expect(try await question.value >= 11)
        ticker.cancel()
        await rig.end()
    }

    @Test("A line of the log names the whole option")
    func nameInTheLog() {
        var contract = IBWireContract(symbol: "NVDA", secType: "OPT", lastTradeDateOrContractMonth: "20270115", strike: 182.5, right: "C", multiplier: 100)
        #expect(IBLogbook.fields(of: contract)["contract"] == .text("20270115 182.50 C"))
        contract.localSymbol = "NVDA  270115C00182500"
        #expect(IBLogbook.fields(of: contract)["contract"] == .text("NVDA  270115C00182500"))
        #expect(IBLogbook.fields(of: IBWireContract(symbol: "NVDA"))["contract"] == nil)
    }

    @Test("A quote told without a line announces its line back after unsubscribe and resubscribe")
    func lineBackAfterShedUnsubscribeAndResubscribe() async throws {
        var budget = IBMarketDataBudgetConfiguration()
        budget.softMarketDataLinesLimit = 2
        let rig = try await BrokerRig.connected(WireScenarioBuilder.paperDay(), budget: budget)
        rig.holdsClock(true)
        let nvda = try Contract.stock("NVDA")
        let msft = try Contract.stock("MSFT")
        await rig.broker.rankQuotes([
            BrokerRig.apple.id: QuotePlace(.page, order: 1),
            nvda.id: QuotePlace(.rows, order: 2),
            msft.id: QuotePlace(.outOfSight, order: 3)
        ])
        await rig.broker.subscribeQuotes([BrokerRig.apple, nvda, msft])
        try await rig.until("msft lost its line") {
            await rig.log.all.contains(.marketLineChanged(contractId: msft.id, line: .quote, hasLine: false))
        }

        // Shed NVDA as `.left` before unsubscribing it, then resubscribe it with a higher place.
        let beforeShed = await rig.log.count
        await rig.broker.rankQuotes([
            BrokerRig.apple.id: QuotePlace(.page, order: 1),
            msft.id: QuotePlace(.outOfSight, order: 3),
            nvda.id: QuotePlace(.left, order: 4)
        ])
        try await rig.until("nvda told without a line") {
            await rig.log.since(beforeShed).contains(.marketLineChanged(contractId: nvda.id, line: .quote, hasLine: false))
        }
        await rig.broker.unsubscribeQuotes([nvda])
        let beforeReopen = await rig.log.count
        await rig.broker.rankQuotes([
            BrokerRig.apple.id: QuotePlace(.page, order: 1),
            nvda.id: QuotePlace(.rows, order: 2),
            msft.id: QuotePlace(.outOfSight, order: 3)
        ])
        await rig.broker.subscribeQuotes([nvda])
        try await rig.until("nvda has a live quote again") {
            await rig.log.since(beforeReopen).contains { event in
                if case .quoteUpdated(nvda.id, let quote) = event { !quote.feedKind.isFrozen && !quote.awaitsPrices } else { false }
            }
        }
        let eventsAfterReopen = await rig.log.since(beforeReopen)
        #expect(
            eventsAfterReopen.contains(.marketLineChanged(contractId: nvda.id, line: .quote, hasLine: true)),
            "IBBroker must tell MarketHub the quote has a line again, or a late hasLine: false leaves it stuck."
        )
        await rig.end()
    }

    @Test("Cancelling live bars while they are opening leaves no leaked live-bar line in the budget")
    func cancelledLiveBarsLeaveNoLeakedLine() async throws {
        actor Gate {
            private var arrived = false
            private var released = false
            private var arriveWaiters: [CheckedContinuation<Void, Never>] = []
            private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

            func enterAndWait() async {
                arrived = true
                for waiter in arriveWaiters { waiter.resume() }
                arriveWaiters.removeAll()
                if !released { await withCheckedContinuation { releaseWaiters.append($0) } }
            }

            func waitUntilEntered() async {
                if !arrived { await withCheckedContinuation { arriveWaiters.append($0) } }
            }

            func release() {
                released = true
                for waiter in releaseWaiters { waiter.resume() }
                releaseWaiters.removeAll()
            }
        }

        var budget = IBMarketDataBudgetConfiguration()
        budget.softMarketDataLinesLimit = 2
        let rig = try await BrokerRig.connected(WireScenarioBuilder.paperDay(), budget: budget)
        rig.holdsClock(true)
        let nvda = try Contract.stock("NVDA")
        let gate = Gate()
        await rig.broker.setBeforeSubscribeLiveBars { await gate.enterAndWait() }
        let broker = rig.broker
        let openTask = Task {
            try? await broker.bars(contract: nvda, interval: .minute1, query: .latest(count: 60), extendedHours: false, keepUpToDate: true)
        }
        // Wait until `openAtClient` has passed `guard barLines[key]?.id == id` and is paused right before `client.subscribeLiveBars`.
        await gate.waitUntilEntered()
        // Cancel the opener so `endReader` runs `client.unsubscribeLiveBars` before `openAtClient` calls `client.subscribeLiveBars`.
        openTask.cancel()
        _ = await openTask.value
        await rig.broker.setBeforeSubscribeLiveBars(nil)
        await gate.release()

        try await rig.until("the open task finishes reaching the gateway") {
            await rig.gateway.requests(named: "HistoricalDataRequest").count >= 1
        }
        try await rig.until("the cancelled live-bar line is released") {
            let used = await rig.client.currentDataBudget().liveBarStreamsUsed
            let cancels = await rig.gateway.requests(named: "CancelHistoricalData").count
            return used == 0 && cancels >= 1
        }
        let used = await rig.client.currentDataBudget().liveBarStreamsUsed
        #expect(used == 0, "A cancelled live-bar open leaked \(used) live-bar line(s) in IBClient.")
        await rig.end()
    }
}
