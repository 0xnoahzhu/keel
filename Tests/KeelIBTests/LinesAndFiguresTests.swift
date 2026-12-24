import Foundation
import Testing
@testable import KeelCore
import KeelDomain
import KeelStorage
@testable import KeelIB
@testable import KeelMock
import KeelWire

/// The account, the candles and the lines themselves: `docs/dev/reviews/READ-1.md`, the findings IN, OUT-3, OUT-8 and OUT-X4.
@Suite("A73: figures, candles and lines after an outage", .timeLimit(.minutes(2)))
struct LinesAndFiguresTests {
    private static let apple = BrokerRig.apple
    private static let nvidia = try! Contract.stock("NVDA")

    // MARK: - The account

    @Test("IN-9: while IB resets the account the last good figures stay and say so; after it only what comes anew counts")
    func accountReset() async throws {
        let rig = try await BrokerRig.connected()
        let before = try #require(await rig.broker.accountFigures(of: .sample))
        #expect(before.isAccountReady && before.netLiquidation > 0)
        let reset: AccountFigures = try await rig.after {
            await rig.gateway.setAccount(money: ["NetLiquidation": 0, "BuyingPower": 0], plain: ["AccountReady": "false"])
        } until: { if case .accountUpdated(let figures) = $0, !figures.isAccountReady { figures } else { nil } }
        #expect(reset.netLiquidation == before.netLiquidation && reset.buyingPower == before.buyingPower)

        let after: AccountFigures = try await rig.after {
            await rig.gateway.setAccount(money: ["NetLiquidation": 250_000, "BuyingPower": 400_000], plain: ["AccountReady": "true"])
        } until: { if case .accountUpdated(let figures) = $0, figures.isAccountReady, figures.netLiquidation == 250_000 { figures } else { nil } }
        #expect(after.buyingPower == 400_000)
        let told = await rig.log.since(0).compactMap { if case .accountUpdated(let figures) = $0 { figures.netLiquidation } else { nil } }
        #expect(!told.contains(0), "The figure of the reset was never shown.")
        await rig.end()
    }

    @Test("IN-9: the first delivery that is not ready is shown with its notice, and values of the reset do not come back with the word that it is over")
    func accountResetAtFirst() throws {
        var account = IBAccountAggregator(accountId: .sample)
        func value(_ key: String, _ value: String) -> IBAccountValueEvent {
            IBAccountValueEvent(key: key, value: value, currency: key == "AccountReady" ? "" : "USD", accountName: AccountNumber.sample.text)
        }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        account.apply(value("AccountReady", "false"), at: now)
        account.apply(value("NetLiquidation", "90000"), at: now)
        #expect(try account.figures().netLiquidation == 90_000)
        #expect(try !account.figures().isAccountReady)
        account.apply(value("AccountReady", "true"), at: now)
        #expect(try account.figures().isAccountReady)
        account.apply(value("AccountReady", "false"), at: now)
        account.apply(value("NetLiquidation", "0"), at: now)
        #expect(try account.figures().netLiquidation == 90_000)
        #expect(try !account.figures().isAccountReady)
        account.apply(value("AccountReady", "true"), at: now)
        #expect(try account.figures().netLiquidation == 90_000)
        account.apply(value("NetLiquidation", "91000"), at: now)
        #expect(try account.figures().netLiquidation == 91_000)
    }

    @Test("IN-10: what IB did not send is said to be missing, and no buying power is invented")
    func missingFigures() throws {
        let tags = [("NetLiquidation", "50000"), ("AvailableFunds", "20000")].map { RawIBAccountTagValue(key: $0.0, value: $0.1, currency: "USD") }
        let figures = try AccountProjection.normalizeIBAccountTags(accountId: .sample, tags: tags, livePnL: nil).figures
        #expect(figures.missing.isSuperset(of: [.buyingPower, .sma, .stockValue, .accruedDividends, .dayPnL]))
        #expect(figures.buyingPower == 20_000, "What is available, never four times that.")
        let view = AccountProjection.project(snapshot: figures)
        for id in [AccountFigureId.buyingPower, .sma, .stockValue, .accruedDividends, .dayPnL] {
            let entry = try #require(view.allFigures.first { $0.id == id })
            #expect(entry.formattedValue == KeelFormat.emDash && entry.rawValue == nil, "\(id)")
        }
        let live = AccountProjection.project(snapshot: figures, livePnL: LiveAccountPnLUpdate(dayPnL: 0))
        #expect(live.allFigures.first { $0.id == .dayPnL }?.rawValue == 0, "A profit of nothing that IB has sent is a figure.")
        let copy = try JSONDecoder().decode(AccountFigures.self, from: JSONEncoder().encode(figures))
        #expect(copy == figures)
    }

    @Test("IN-8: the price of a position comes from the size its value was sent with")
    func priceRightAfterAFill() throws {
        var book = IBPositionBook(accountId: .sample)
        let contract = IBWireContract(conId: 265_598, symbol: "AAPL", secType: "STK", exchange: "SMART", currency: "USD")
        book.apply(IBPositionEvent(account: AccountNumber.sample.text, contract: contract, position: 100, avgCost: 50))
        book.apply(IBPnLSingleEvent(reqId: 1, position: 200, value: 10_000), conId: 265_598, multiplier: 1)
        #expect(book.rows[265_598]?.marketPrice == 50)
        book.apply(IBPnLSingleEvent(reqId: 1, position: nil, value: 5_100), conId: 265_598, multiplier: 1)
        #expect(book.rows[265_598]?.marketPrice == 51, "Without a size of its own that of the position counts.")
    }

    @Test("IN-18: positions that are late are not told as none")
    func latePositions() async throws {
        let rig = await BrokerRig(configure: { $0.loadSeconds = 15 })
        await rig.gateway.interruptNext("PositionsRequest", .silence)
        try await rig.broker.connect()
        func lists() async -> [[Position]] {
            await rig.log.since(0).compactMap { if case .positionsUpdated(_, let positions) = $0 { positions } else { nil } }
        }
        #expect(await lists().isEmpty)
        await rig.gateway.say(WireMessage("PositionEnd", [:]))
        try await rig.until("the list is told") { await lists().count == 1 }
        #expect(await lists() == [[]], "Now it is known that there are none.")
        await rig.end()
    }

    @Test("IN-15, IN-16 and OUT-8: after 1101 no line of the account runs twice, and that of a closed position ends under its new number")
    func accountLinesAfterDataLost() async throws {
        let rig = try await BrokerRig.connected()
        func open(_ kind: String) async -> Int { await rig.gateway.openLines.count { $0.hasPrefix("\(kind) ") } }
        let positions = await rig.broker.positions(of: .sample).count
        #expect(await open("summary") == 1)
        for round in 1...3 {
            await rig.gateway.loseServer()
            try await rig.until("it is away") { await !rig.broker.connectionState().isConnected }
            await rig.gateway.restoreServer(keepingData: false)
            try await rig.until("it is back") { await rig.broker.connectionState().isConnected }
            try await rig.until("everything runs again") { await rig.gateway.requests(named: "PnLSingleRequest").count == positions * (round + 1) }
            #expect(await open("summary") == 1)
            #expect(await open("profit") == 1)
            #expect(await open("single profit") == positions)
        }
        let closed = try #require(await rig.broker.positions(of: .sample).first?.contract)
        let conId = try #require(closed.conId)
        await rig.gateway.say(WireMessage("Position", [
            "account": AccountNumber.sample.text, "position": Decimal(0), "avgCost": 0.0,
            "contract": WireMessage("Contract", ["conId": conId, "symbol": closed.symbol, "secType": closed.kind == .option ? "OPT" : "STK", "exchange": "SMART", "currency": "USD"])
        ]))
        try await rig.until("its line has ended") { await open("single profit") == positions - 1 }
        await rig.end()
    }

    @Test("IN-17: a contract whose details came too late once is asked for again")
    func detailsLater() async throws {
        let rig = try await BrokerRig.connected()
        await rig.broker.forgetWhatWasLearned()
        let held = try #require(await rig.broker.positions(of: .sample).first { $0.contract.kind == .stock }?.contract.conId)
        #expect(await rig.broker.kind(of: held) == nil)
        for _ in 0..<200 { await rig.gateway.refuseNext("ContractDataRequest", code: 321, text: "Error validating request.") }
        await rig.broker.learnGuessedContracts()
        #expect(await rig.broker.unknownConIds.isEmpty)
        #expect(await rig.broker.kind(of: held) == nil)
        await rig.gateway.answerEverythingAgain()
        await rig.broker.learnGuessedContracts()
        #expect(await rig.broker.kind(of: held) == .stock)
        await rig.end()
    }

    // MARK: - Candles

    private static func bars(_ rig: BrokerRig, since start: Int) async -> [Bar] {
        await rig.log.since(start).compactMap { if case .liveBarUpdated(apple, .minute1, _, let bar) = $0 { bar } else { nil } }
    }

    @Test("IN-6: a running series that an error ends is asked for once more, and its gap is filled", arguments: [162, 10_225])
    func seriesEnded(code: Int) async throws {
        let rig = try await BrokerRig.connected()
        let history = try await rig.broker.bars(contract: Self.apple, interval: .minute1, query: .latest(), extendedHours: false, keepUpToDate: true)
        func asked() async -> Int { await rig.gateway.requests(named: "HistoricalDataRequest").count { $0.flag("keepUpToDate") } }
        #expect(await asked() == 1)
        let start = await rig.log.count
        await rig.gateway.endLiveBars(code: code, text: code == 162
            ? "Historical Market Data Service error message:HMDS server disconnect occurred.  Attempting reconnection..."
            : "Bust event occurred, current subscription is deactivated. Please resubscribe real-time bars immediately")
        // Traded while nothing runs: only the history of the next question knows it.
        await rig.gateway.trade("AAPL", price: 223.45)
        try await rig.until("it is asked for again") { await asked() == 2 }
        try await rig.until("the gap is filled") { await Self.bars(rig, since: start).contains { $0.high == 223.45 } }
        #expect(await Self.bars(rig, since: start).allSatisfy { $0.timestamp >= history.last?.timestamp ?? .distantFuture })
        await rig.gateway.trade("AAPL", price: 222.22)
        try await rig.until("it runs") { await Self.bars(rig, since: start).last?.close == 222.22 }
        // A long time without another error: nobody asks any more.
        let moment = rig.clock.now
        try await rig.until("ten minutes later") { rig.clock.now.timeIntervalSince(moment) > 600 }
        #expect(await asked() == 2)
        await rig.end()
    }

    @Test("IN-6: a series that ends again and again is asked for after pauses that grow, and at once when the farm is back")
    func seriesEndsAgain() async throws {
        let rig = try await BrokerRig.connected()
        _ = try await rig.broker.bars(contract: Self.apple, interval: .minute1, query: .latest(), extendedHours: false, keepUpToDate: true)
        func asked() async -> [WireMessage] { await rig.gateway.requests(named: "HistoricalDataRequest").filter { $0.flag("keepUpToDate") } }
        for _ in 0..<3 { await rig.gateway.refuseNext("HistoricalDataRequest", code: 162, text: "Historical Market Data Service error message:HMDS server disconnect occurred") }
        let began = rig.clock.now
        await rig.gateway.endLiveBars(code: 162, text: "Historical Market Data Service error message:HMDS server disconnect occurred")
        try await rig.until("three attempts failed") { await asked().count == 4 }
        #expect(rig.clock.now.timeIntervalSince(began) >= 5 + 15 + 60)
        try await rig.until("the fourth pause has begun") { await rig.broker.barLines.values.first?.endings == 4 }
        let broken = rig.clock.now
        // While the farm is away nothing is asked for (`A110`): its return asks.
        await rig.gateway.notify(2105, "HMDS data farm connection is broken:ushmds")
        try await rig.until("the broker knows it") { await rig.broker.isHistoryAway }
        #expect(await asked().count == 4)
        await rig.gateway.notify(2106, "HMDS data farm connection is OK:ushmds")
        try await rig.until("it is asked for at once") { await asked().count == 5 }
        #expect(rig.clock.now.timeIntervalSince(broken) < 200, "It does not wait for the five minutes.")
        await rig.end()
    }

    @Test("IN-13: a live chart that waits in Keel's own queue has not run out of time")
    func waitsInTheQueue() async throws {
        let rig = try await BrokerRig.connected(configure: { $0.answerSeconds = 60 }, configureClient: {
            $0.pacing.identicalHistoryCooldownSeconds = 400
        })
        _ = try await rig.broker.bars(contract: Self.apple, interval: .minute1, query: .latest(), extendedHours: false, keepUpToDate: true)
        await rig.broker.stopLiveBars(contract: Self.apple, interval: .minute1, extendedHours: false)
        let began = rig.clock.now
        let bars = try await rig.broker.bars(contract: Self.apple, interval: .minute1, query: .latest(), extendedHours: false, keepUpToDate: true)
        #expect(!bars.isEmpty)
        #expect(rig.clock.now.timeIntervalSince(began) > 90, "The question did wait.")
        await rig.end()
    }

    @Test("IN-13: a live chart whose question has left and has no answer does run out of time")
    func noAnswerIsNoAnswer() async throws {
        let rig = try await BrokerRig.connected(configure: { $0.answerSeconds = 60 })
        // The hours of the stock are asked for with the same message, once.
        _ = try await rig.broker.bars(contract: Self.apple, interval: .minute5, query: .latest(), extendedHours: false, keepUpToDate: false)
        await rig.gateway.interruptNext("HistoricalDataRequest", .silence)
        await #expect(throws: BrokerError.self) {
            _ = try await rig.broker.bars(contract: Self.apple, interval: .minute1, query: .latest(), extendedHours: false, keepUpToDate: true)
        }
        #expect(await rig.client.currentDataBudget().marketDataLinesUsed == 0)
        await rig.end()
    }

    @Test("IN-19: of several farms with candles the American ones count")
    @MainActor
    func historyFarms() async throws {
        let rig = try await BrokerRig.connected()
        let (hub, folder) = try await ShownAsItIsTests.hub(over: rig)
        defer { try? FileManager.default.removeItem(at: folder) }
        func farm(_ name: String, _ state: BrokerFarmConnectivity) -> BrokerDataFarmStatus { BrokerDataFarmStatus(name: name, connectivity: state) }
        try await rig.until("the hub is connected") { hub.connectionState.isConnected }
        hub.historyFarmChanged([farm("euhmds", .broken), farm("ushmds", .connected)])
        #expect(hub.historySilence == nil, "A foreign farm carries none of the candles here.")
        hub.historyFarmChanged([farm("euhmds", .connected), farm("ushmds", .broken)])
        #expect(hub.historySilence != nil)
        hub.historyFarmChanged([farm("euhmds", .connected), farm("ushmds", .connected)])
        #expect(hub.historySilence == nil)
        await hub.stop()
        await rig.end()
    }

    // MARK: - Lines

    @Test("IN-14 and OUT-3: after a 101 the ceiling rises again, and a quote that waits gets its line")
    func ceilingRises() async throws {
        var limits = MockGateway.Limits.none
        limits.quoteLines = 2
        let rig = try await BrokerRig.connected(limits: limits)
        let contracts = try ["AAPL", "NVDA", "TSLA", "MSFT"].map { try Contract.stock($0) }
        for contract in contracts { await rig.broker.subscribeQuotes([contract]) }
        func open() async -> [String] { await rig.gateway.openLines.filter { $0.hasPrefix("quotes") } }
        // Keel has counted them, and the Gateway has heard of it: what is on its way there changes its lines once more.
        try await rig.until("two have to do") {
            let budget = await rig.client.marketDataBudget
            let numbers = budget.activeQuoteLines.compactMap(\.reqId).sorted()
            let heard = await open()
            return numbers.count == 2 && budget.effectiveSharedLineCeiling == 2 && heard == numbers.map { "quotes \($0)" }
        }
        func frozen() async -> Int {
            var count = 0
            for contract in contracts where await ShownAsItIsTests.lastQuote(rig, contract).map({ $0.feedKind.isFrozen }) ?? true { count += 1 }
            return count
        }
        // The other program keeps its lines: every try is refused, and costs nobody the line he has.
        let held = await open()
        let moment = rig.clock.now
        try await rig.until("three minutes later") { rig.clock.now.timeIntervalSince(moment) > 190 }
        let after = await open()
        #expect(after == held)

        await rig.gateway.setLimits(.none)
        try await rig.until("everything has a line") { await rig.client.currentDataBudget().marketDataLinesUsed == 4 }
        try await rig.until("everything is live") { await frozen() == 0 }
        try await rig.until("the ceiling is gone") { await rig.client.marketDataBudget.dynamicError101Ceiling == nil }
        await rig.end()
    }

    // MARK: - The connection

    @Test("OUT-X4: Reconnect Now in the middle of an attempt ends that attempt: one client, one connection")
    func reconnectDuringAttempt() async throws {
        let rig = try await BrokerRig.connected()
        let number = try #require(await rig.gateway.connectedClients.first)
        await rig.gateway.setWelcome(.silent)
        await rig.gateway.dropConnections()
        try await rig.until("an attempt waits for the Gateway") {
            guard case .connecting = await rig.client.state else { return false }
            return await rig.gateway.connectedClients == [number]
        }
        await rig.gateway.setWelcome(.usual)
        try await rig.broker.connect()
        #expect(await rig.broker.connectionState().isConnected)
        #expect(await rig.gateway.connectedClients == [number])
        let moment = rig.clock.now
        try await rig.until("a minute later") { rig.clock.now.timeIntervalSince(moment) > 60 }
        #expect(await rig.gateway.connectedClients == [number])
        #expect(await rig.broker.connectionState().isConnected)
        await rig.end()
    }

    // MARK: - All of it

    private enum Loss: String, CaseIterable, Sendable { case kept, lost, socket, farm }

    @Test("What was open before an outage is open once after it", arguments: Loss.allCases)
    @MainActor
    private func everythingOnce(_ loss: Loss) async throws {
        let (scenario, expiry) = try ShownAsItIsTests.optionScenario()
        let rig = try await BrokerRig.connected(scenario)
        let (hub, folder) = try await ShownAsItIsTests.hub(over: rig)
        defer { try? FileManager.default.removeItem(at: folder) }
        let option = try Contract.option(underlying: "AAPL", expiry: expiry, strike: 221, right: .call)
        let candles = MarketBarSeriesKey(contract: Self.apple, interval: .minute5, extendedHours: false, isLive: true)
        let common: Set<MarketNeed> = [
            .quote(Self.apple), .quote(option), .book(Self.apple), .trades(Self.apple), .chain("AAPL", expiry: expiry), .bars(candles)
        ]
        let tesla = try Contract.stock("TSLA")
        var second = Self.nvidia
        hub.setNeeds(common.union([.quote(second)]), for: .tradeChart)

        /// What the Gateway sends without being asked again, by kind.
        func open() async -> [String: Int] {
            Dictionary(grouping: await rig.gateway.openLines) { $0.split(separator: " ").dropLast($0.last?.isNumber == true ? 1 : 0).joined(separator: " ") }
                .mapValues(\.count)
        }
        func isWhole() -> Bool {
            [Self.apple, second, option].allSatisfy { hub.quote($0).value.map { $0.last != nil && !$0.feedKind.isFrozen } ?? false }
                && hub.book(Self.apple).value?.bids.isEmpty == false && hub.bars(candles).isReady
                && hub.chain("AAPL", expiry: expiry).value?.chain.quote(strike: 221, right: .call)?.standingSince == nil && hub.chain("AAPL", expiry: expiry).isReady
        }
        try await rig.until("everything is there") { isWhole() }
        try await rig.until("the tape is open") { await open()["tape"] == 1 }
        let before = await open()
        #expect(before["quotes"] == 3 && before["depth"] == 1 && before["bars"] == 1 && before["summary"] == 1)
        let bids = hub.book(Self.apple).value?.bids

        /// Somebody goes on using the app while nothing answers: one stock is closed, another is opened.
        func moveOn() {
            second = tesla
            hub.setNeeds(common.union([.quote(second)]), for: .tradeChart)
        }
        switch loss {
        case .kept, .lost:
            await rig.gateway.loseServer()
            try await rig.until("it is away") { !hub.connectionState.isConnected }
            #expect(hub.quote(Self.apple).value?.feedKind == .frozen)
            moveOn()
            await rig.gateway.restoreServer(keepingData: loss == .kept)
        case .socket:
            await rig.gateway.dropConnections()
            try await rig.until("it is away") { !hub.connectionState.isConnected }
            #expect(hub.quote(Self.apple).value?.feedKind == .frozen)
            moveOn()
        case .farm:
            // The options have a farm of their own (`A98`).
            await rig.gateway.notify(2103, "Market data farm connection is broken:usfarm")
            await rig.gateway.notify(2103, "Market data farm connection is broken:usopt")
            try await rig.until("the prices stand") { [Self.apple, Self.nvidia, option].allSatisfy { hub.quote($0).value?.feedKind == .frozen } }
            #expect(hub.chain("AAPL", expiry: expiry).value?.chain.quote(strike: 221, right: .call)?.standingSince != nil)
            await rig.gateway.notify(2104, "Market data farm connection is OK:usfarm")
            await rig.gateway.notify(2104, "Market data farm connection is OK:usopt")
        }
        try await rig.until("it is back") { hub.connectionState.isConnected }
        await rig.gateway.trade("AAPL", price: 221.31)
        await rig.gateway.trade("NVDA", price: 180.11)
        await rig.gateway.trade("TSLA", price: 250.11)
        try await rig.until("everything is there again") { isWhole() }
        while await open() != before {
            guard !Task.isCancelled else { Issue.record("Lines before \(before), after \(await open())"); return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        // And it stays so.
        let moment = rig.clock.now
        try await rig.until("two minutes later") { rig.clock.now.timeIntervalSince(moment) > 120 }
        #expect(await open() == before)
        #expect(isWhole())
        #expect(hub.book(Self.apple).value?.bids.count == bids?.count)
        await hub.stop()
        await rig.end()
    }
}

private extension MockGateway {
    func answerEverythingAgain() { scripted = [] }
}

private extension IBBroker {
    func kind(of conId: Int) -> AssetKind? { book.contract(conId: conId)?.kind }

    /// As if the contracts of the account had never been described.
    func forgetWhatWasLearned() {
        book = IBContractBook()
        unknownConIds = []
    }
}
