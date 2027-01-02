import Foundation
import KeelDomain
import KeelStorage
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelCore
@testable import KeelIB
@testable import KeelMock

/// Step A250: prices come again after an outage where price farms broke before `1102`, without restarting Keel.
@Suite("A250: prices come again after an outage, without a restart of Keel", .timeLimit(.minutes(2)))
@MainActor
struct PricesAfterOutageA250Tests {
    private nonisolated static let apple = BrokerRig.apple
    private nonisolated static let nvidia = try! Contract.stock("NVDA")
    private nonisolated static let host = "127.0.0.1"
    private nonisolated static let port = 9
    private nonisolated static let clientId = 7

    @MainActor
    private final class Desk {
        let clock: TestClock
        let gateway: MockGateway
        let client: IBClient
        let broker: IBBroker
        let store: KeelStore
        let root: URL
        let sounds: SilentSoundOutput
        let log = BrokerEventLog()
        let room: LoggedGatewayTests.Room?
        private let logTask: Task<Void, Never>

        init(
            scenario: WireScenario = WireScenarioBuilder.paperDay(),
            timing: MockGateway.Timing = .immediate,
            limits: MockGateway.Limits = .none,
            withLog: Bool = false,
            configureBroker: (inout IBBrokerConfiguration) -> Void = { _ in },
            configureClient: (inout IBClientConfiguration) -> Void = { _ in }
        ) async throws {
            let clock = TestClock(now: scenario.moment)
            let room = withLog ? try LoggedGatewayTests.Room(macClock: clock) : nil
            let gateway = MockGateway(scenario, clock: clock, timing: timing, limits: limits)
            var clientConfig = MockGatewayRig.wideOpen()
            clientConfig.clientId = Int32(PricesAfterOutageA250Tests.clientId)
            clientConfig.isReadOnly = false
            clientConfig.heartbeatIntervalSeconds = 1_000_000
            clientConfig.handshakeTimeoutSeconds = 10
            clientConfig.requestAnswerSeconds = 60
            configureClient(&clientConfig)
            let place = GatewayPlace(
                host: PricesAfterOutageA250Tests.host,
                port: PricesAfterOutageA250Tests.port,
                clientId: PricesAfterOutageA250Tests.clientId
            )
            let client = IBClient(
                place: place,
                transportTo: { _ in try await gateway.openTransport() },
                configuration: clientConfig,
                clock: clock,
                log: room?.writer.log ?? .silent,
                lastMinutes: room?.minutes
            )
            var brokerConfig = IBBrokerConfiguration(host: place.host, port: place.port)
            brokerConfig.autoReconnect = true
            configureBroker(&brokerConfig)
            let broker = IBBroker(client: client, configuration: brokerConfig)
            let sounds = SilentSoundOutput()
            let choice = GatewayChoice(host: place.host, port: place.port, clientId: place.clientId, isReadOnly: false)
            let (store, root) = try await KeelStore.makeIsolated(
                broker: broker,
                clock: clock,
                effects: .silent(sound: sounds),
                gateway: GatewayRun(choice: choice, control: broker)
            )
            let stream = broker.events()
            let eventLog = log
            logTask = Task { for await event in stream { await eventLog.record(event) } }
            self.clock = clock
            self.gateway = gateway
            self.client = client
            self.broker = broker
            self.store = store
            self.root = root
            self.sounds = sounds
            self.room = room
            await store.open()
        }

        func drain() async { await settle(store, gateway, log) }

        @discardableResult
        func stepClock(upTo maxSeconds: Double, step: Double = 1.0, until stop: () async -> Bool = { false }) async -> Double {
            let start = clock.now
            await drain()
            while !(await stop()), clock.now.timeIntervalSince(start) < maxSeconds - 0.000_1 {
                let remaining = maxSeconds - clock.now.timeIntervalSince(start)
                clock.advance(seconds: min(step, remaining))
                await drain()
            }
            return clock.now.timeIntervalSince(start)
        }

        func connect() async throws {
            let task = Task { await self.store.connect() }
            _ = await stepClock(upTo: 5.0, step: 0.1) { self.store.connectionState.isConnected }
            await task.value
            await drain()
        }

        func quoteRequests(for symbol: String? = nil) async -> Int {
            await gateway.requests(named: "MarketDataRequest").count { req in
                guard !req.flag("snapshot") else { return false }
                if let symbol { return req.group("contract")?.text("symbol") == symbol }
                return true
            }
        }

        func end() async {
            #expect(await gateway.wireFaults == [])
            logTask.cancel()
            await store.shutdown()
            await gateway.shutDown()
            room?.end()
            try? FileManager.default.removeItem(at: root)
        }
    }

    /// Asserts a log line contains no price numbers in its fields.
    private static func expectNoPrices(in line: LogLine, prices: [Double]) {
        let rendered = String(describing: line.fields)
        for price in prices {
            #expect(!rendered.contains(String(format: "%.2f", price)), "Log line must not contain price \(price): \(rendered)")
        }
        for key in ["price", "bid", "ask", "last", "mark", "markPrice"] {
            #expect(line[key] == nil, "Log line must not carry field \(key)")
        }
    }

    // MARK: - 1. First test: full store recovers live prices after A250 outage without reconnecting

    @Test("First test (reproduces A250): whole store over mock Gateway recovers live prices after price farms break before 1102, without reconnecting")
    func wholeStoreRecoversAfterPriceFarmOutageBefore1102() async throws {
        let desk = try await Desk(withLog: true)
        try await desk.connect()
        _ = await desk.store.selectWatchlist(id: Watchlist.automaticHeldId)
        await desk.store.selectSymbol("AAPL", page: .trade)
        desk.store.updateMarketNeeds()
        _ = await desk.stepClock(upTo: 2.0, step: 0.1) {
            let aapl = desk.store.liveQuote(for: Self.apple)
            let spx = desk.store.marketStrip.items.first { $0.baseSymbol == "SPX" }
            return aapl?.last != nil && aapl?.standstill == nil && spx?.lastPrice != nil && spx?.isFrozen == false
        }

        let beforePortfolio = await desk.store.portfolioViewModel()
        let beforeWatchlist = await desk.store.watchlistViewModel()
        let beforeTrade = await desk.store.tradeChartViewModel(symbol: "AAPL")
        let beforeStrip = desk.store.marketStrip
        #expect(!beforePortfolio.isFrozen)
        #expect(!beforeWatchlist.isFrozen)
        #expect(!beforeTrade.quoteHeader.isFrozen)
        #expect(!beforeStrip.isFrozen)
        let connectionsBefore = await desk.gateway.requests(named: "StartApiRequest").count
        #expect(connectionsBefore == 1)
        let budgetBefore = await desk.client.currentDataBudget().marketDataLinesUsed

        // Play the A250 outage: 1100, price farms break and return with standing figures only, 1102; old lines stay silent.
        await desk.gateway.outageWithSilentOldLines()
        _ = await desk.stepClock(upTo: 3.0, step: 0.1) {
            desk.store.connectionState.isConnected && desk.store.lastOutageRecovery != nil
        }

        // A new trade arrives on AAPL and on SPX after 1102.
        await desk.gateway.trade("AAPL", price: 226.50, size: 100)
        await desk.gateway.trade("SPX", price: 6_162.50, size: 0)
        _ = await desk.stepClock(upTo: 3.0, step: 0.1) {
            let aapl = desk.store.liveQuote(for: Self.apple)
            let spx = desk.store.marketStrip.items.first { $0.baseSymbol == "SPX" }
            return aapl?.last == 226.50 && aapl?.standstill == nil && spx?.lastPrice == 6_162.50 && spx?.isFrozen == false
        }

        // Positions, watchlist, head of Trade, and market strip are no longer frozen and show the new prices, on the same connection.
        let afterPortfolio = await desk.store.portfolioViewModel()
        let aaplPositionRow = try #require(afterPortfolio.positionsTab.rows.first { $0.underlyingSymbol == "AAPL" && $0.kind == .position })
        let aaplPositionLast = try #require(aaplPositionRow.cells.first { $0.columnKey == "last" })
        #expect(!afterPortfolio.isFrozen)
        #expect(!aaplPositionLast.isFrozen)
        #expect(aaplPositionLast.text == "226.50")

        let afterWatchlist = await desk.store.watchlistViewModel()
        let aaplWatchRow = try #require(afterWatchlist.rows.first { $0.symbol == "AAPL" })
        let aaplWatchLast = try #require(aaplWatchRow.cells.first { $0.id == .last })
        #expect(!afterWatchlist.isFrozen)
        #expect(!aaplWatchRow.isFrozen)
        #expect(aaplWatchLast.text == "226.50")

        let afterTrade = await desk.store.tradeChartViewModel(symbol: "AAPL")
        #expect(!afterTrade.quoteHeader.isFrozen)
        #expect(afterTrade.quoteHeader.lastText == "226.50")

        let afterStrip = desk.store.marketStrip
        let spxCell = try #require(afterStrip.items.first { $0.baseSymbol == "SPX" })
        #expect(!afterStrip.isFrozen)
        #expect(!spxCell.isFrozen)
        #expect(spxCell.lastPrice == 6_162.50)

        #expect(await desk.gateway.requests(named: "StartApiRequest").count == connectionsBefore)
        #expect(await desk.client.currentDataBudget().marketDataLinesUsed == budgetBefore)

        let back = try #require(desk.room?.lines(.gateway, "ibkr-back").last)
        #expect(back["keptTheLines"]?.flag == false)
        #expect(back["priceFarmBroke"]?.flag == true)
        #expect(back["brokeOffAReplay"]?.flag == false)
        Self.expectNoPrices(in: back, prices: [226.50, 6_162.50])
        await desk.end()
    }

    // MARK: - 2. P1: Price farm break timing & farm kinds

    @Test("P1: price farm that broke <= 10 s before 1100 (even if already back) causes 1102 to re-ask lines; > 10 s keeps them")
    func farmBrokeJustBefore1100() async throws {
        let desk = try await Desk(withLog: true)
        try await desk.connect()
        await desk.broker.subscribeQuotes([Self.apple])
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { desk.store.liveQuote(for: Self.apple)?.last != nil }

        // (a) Price farm breaks and recovers 6 seconds before 1100 -> 1102 treats lines as lost.
        let askedBefore = await desk.quoteRequests(for: "AAPL")
        await desk.gateway.notify(2_103, "Market data farm connection is broken:usfarm")
        await desk.drain()
        _ = await desk.stepClock(upTo: 2.0, step: 1.0)
        await desk.gateway.notify(2_104, "Market data farm connection is OK:usfarm")
        await desk.drain()
        _ = await desk.stepClock(upTo: 4.0, step: 1.0)
        await desk.gateway.loseServer()
        await desk.drain()
        await desk.gateway.silenceOpenQuotes(sendStanding: true)
        await desk.gateway.restoreServer(keepingData: true, tellsLines: false)
        _ = await desk.stepClock(upTo: 3.0, step: 0.1) {
            await desk.quoteRequests(for: "AAPL") > askedBefore && desk.store.connectionState.isConnected
        }
        #expect(await desk.quoteRequests(for: "AAPL") == askedBefore + 1)
        let firstBack = try #require(desk.room?.lines(.gateway, "ibkr-back").last)
        #expect(firstBack["keptTheLines"]?.flag == false)
        #expect(firstBack["priceFarmBroke"]?.flag == true)

        await desk.gateway.trade("AAPL", price: 224.25)
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { desk.store.liveQuote(for: Self.apple)?.last == 224.25 }

        // (b) Price farm breaks and recovers 15 seconds before 1100 -> outside the 10 s window, lines are kept.
        let askedBeforeSecond = await desk.quoteRequests(for: "AAPL")
        await desk.gateway.notify(2_103, "Market data farm connection is broken:usfarm")
        await desk.drain()
        _ = await desk.stepClock(upTo: 2.0, step: 1.0)
        await desk.gateway.notify(2_104, "Market data farm connection is OK:usfarm")
        await desk.drain()
        _ = await desk.stepClock(upTo: 13.0, step: 1.0)
        await desk.gateway.loseServer()
        await desk.drain()
        await desk.gateway.restoreServer(keepingData: true)
        _ = await desk.stepClock(upTo: 3.0, step: 0.1) { desk.store.connectionState.isConnected }
        #expect(await desk.quoteRequests(for: "AAPL") == askedBeforeSecond)
        let secondBack = try #require(desk.room?.lines(.gateway, "ibkr-back").last)
        #expect(secondBack["keptTheLines"]?.flag == true)
        #expect(secondBack["priceFarmBroke"]?.flag == false)
        await desk.end()
    }

    @Test("P1: price farm still broken at 1102 and coming back later heals cleanly without reconnecting")
    func farmStillBrokenAt1102ComesBackLater() async throws {
        let desk = try await Desk(withLog: true)
        try await desk.connect()
        await desk.broker.subscribeQuotes([Self.apple])
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { desk.store.liveQuote(for: Self.apple)?.last != nil }
        let askedBefore = await desk.quoteRequests(for: "AAPL")

        await desk.gateway.loseServer()
        await desk.drain()
        await desk.gateway.setPriceFarm(isConnected: false)
        await desk.drain()
        // 1102 arrives while price farm is still broken.
        await desk.gateway.restoreServer(keepingData: true, tellsLines: false)
        _ = await desk.stepClock(upTo: 3.0, step: 0.1) {
            await desk.quoteRequests(for: "AAPL") > askedBefore && desk.store.connectionState.isConnected
        }
        #expect(await desk.quoteRequests(for: "AAPL") == askedBefore + 1)
        let back = try #require(desk.room?.lines(.gateway, "ibkr-back").last)
        #expect(back["keptTheLines"]?.flag == false)
        #expect(back["priceFarmBroke"]?.flag == true)
        // Old price stays readable and standing still until the price farm returns.
        #expect(desk.store.liveQuote(for: Self.apple)?.standstill != nil)

        // Price farm returns later: newly asked lines receive live prices at once, and a new trade shows live.
        await desk.gateway.setPriceFarm(isConnected: true)
        _ = await desk.stepClock(upTo: 2.0, step: 0.1) { desk.store.liveQuote(for: Self.apple)?.standstill == nil }
        await desk.gateway.trade("AAPL", price: 227.10)
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { desk.store.liveQuote(for: Self.apple)?.last == 227.10 }
        #expect(desk.store.liveQuote(for: Self.apple)?.standstill == nil)
        #expect(await desk.gateway.requests(named: "StartApiRequest").count == 1)
        await desk.end()
    }

    @Test("P1: price farm named only as not connected in 1102 text triggers line replay")
    func farmOnlyNamedNotConnectedIn1102Text() async throws {
        let desk = try await Desk(withLog: true)
        try await desk.connect()
        await desk.broker.subscribeQuotes([Self.apple])
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { desk.store.liveQuote(for: Self.apple)?.last != nil }
        let askedBefore = await desk.quoteRequests(for: "AAPL")

        await desk.gateway.notify(1_100, "Connectivity between IBKR and Trader Workstation has been lost.")
        await desk.drain()
        await desk.gateway.silenceOpenQuotes()
        // Send 1102 whose text names `usfarm` as not connected (without any separate 2103).
        await desk.gateway.notify(
            1_102,
            "Connectivity between IBKR and Trader Workstation has been restored - data maintained. "
                + "The following farms are connected: usopt; ushmds. The following farms are not connected: usfarm."
        )
        _ = await desk.stepClock(upTo: 3.0, step: 0.1) {
            await desk.quoteRequests(for: "AAPL") > askedBefore && desk.store.connectionState.isConnected
        }
        #expect(await desk.quoteRequests(for: "AAPL") == askedBefore + 1)
        let back = try #require(desk.room?.lines(.gateway, "ibkr-back").last)
        #expect(back["keptTheLines"]?.flag == false)
        #expect(back["priceFarmBroke"]?.flag == true)
        await desk.gateway.trade("AAPL", price: 225.55)
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) {
            desk.store.liveQuote(for: Self.apple)?.last == 225.55 && desk.store.liveQuote(for: Self.apple)?.standstill == nil
        }
        #expect(desk.store.liveQuote(for: Self.apple)?.last == 225.55)
        await desk.end()
    }

    @Test("P1: only a history farm or secdef farm breaks -> lines kept, no new market data question")
    func onlyHistoryAndSecdefFarmBreakKeepsLines() async throws {
        let desk = try await Desk(withLog: true)
        try await desk.connect()
        await desk.broker.subscribeQuotes([Self.apple])
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { desk.store.liveQuote(for: Self.apple)?.last != nil }
        let askedBefore = await desk.quoteRequests(for: "AAPL")

        await desk.gateway.loseServer()
        await desk.drain()
        await desk.gateway.notify(2_105, "HMDS data farm connection is broken:ushmds")
        await desk.gateway.notify(2_157, "Sec-def data farm connection is broken:secdefhk")
        await desk.drain()
        await desk.gateway.restoreServer(keepingData: true, withoutHistory: true)
        _ = await desk.stepClock(upTo: 3.0, step: 0.1) { desk.store.connectionState.isConnected }

        #expect(await desk.quoteRequests(for: "AAPL") == askedBefore)
        let back = try #require(desk.room?.lines(.gateway, "ibkr-back").last)
        #expect(back["keptTheLines"]?.flag == true)
        #expect(back["priceFarmBroke"]?.flag == false)
        await desk.end()
    }

    @Test("P1 & P3: clean 1100/1102 without a broken farm keeps lines and sends no new questions even past 60 s")
    func clean1100And1102KeepsLines() async throws {
        let desk = try await Desk(withLog: true)
        try await desk.connect()
        await desk.broker.subscribeQuotes([Self.apple])
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { desk.store.liveQuote(for: Self.apple)?.last != nil }
        let askedBefore = await desk.quoteRequests(for: "AAPL")

        await desk.gateway.loseServer()
        await desk.drain()
        await desk.gateway.restoreServer(keepingData: true)
        _ = await desk.stepClock(upTo: 2.0, step: 0.1) { desk.store.connectionState.isConnected }
        // Advance past the 60 s safety-net window: tellWhatStands delivered a real price, so nothing is re-asked.
        _ = await desk.stepClock(upTo: 65.0, step: 5.0)

        #expect(await desk.quoteRequests(for: "AAPL") == askedBefore)
        let back = try #require(desk.room?.lines(.gateway, "ibkr-back").last)
        #expect(back["keptTheLines"]?.flag == true)
        #expect(back["priceFarmBroke"]?.flag == false)
        let checked = try #require(desk.room?.lines(.gateway, "lines-checked").last)
        #expect(checked["result"]?.text == "alive")
        #expect(checked["why"]?.text == "1102")
        Self.expectNoPrices(in: checked, prices: [221.26])
        await desk.end()
    }

    @Test("P1: several 1100 in one outage, outage inside replay, and IBOutageBook clearing by 1101/1102/connectionEnded")
    func multiple1100AndOutageBookLifecycle() {
        var book = IBOutageBook()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let usfarmBroken = BrokerDataFarmStatus(name: "usfarm", connectivity: .broken, statusCode: 2_103, detail: "broken")
        let usfarmOK = BrokerDataFarmStatus(name: "usfarm", connectivity: .connected, statusCode: 2_104, detail: "ok")
        let ushmdsBroken = BrokerDataFarmStatus(name: "ushmds", connectivity: .broken, statusCode: 2_105, detail: "broken")
        let secdefBroken = BrokerDataFarmStatus(name: "secdefhk", connectivity: .broken, statusCode: 2_157, detail: "broken")

        // Several 1100 in one outage with a broken price farm between them.
        book.serversLost(at: t0)
        book.farmStatus(usfarmBroken, at: t0.addingTimeInterval(1))
        book.serversLost(at: t0.addingTimeInterval(5))
        book.farmStatus(usfarmOK, at: t0.addingTimeInterval(6))
        let back1 = book.serversReturned()
        #expect(!back1.wasBrokenOff && back1.priceFarmBroke)

        // Memory cleared by 1102: immediate next clean 1100/1102 does not remember the old break.
        book.serversLost(at: t0.addingTimeInterval(7))
        let back2 = book.serversReturned()
        #expect(!back2.wasBrokenOff && !back2.priceFarmBroke)

        // History and secdef farms never count.
        book.serversLost(at: t0.addingTimeInterval(20))
        book.farmStatus(ushmdsBroken, at: t0.addingTimeInterval(21))
        book.farmStatus(secdefBroken, at: t0.addingTimeInterval(21))
        let back3 = book.serversReturned()
        #expect(!back3.wasBrokenOff && !back3.priceFarmBroke)

        // Outage inside a replay: serversLost sets wasBrokenOff; connectionEnded clears everything.
        let replay = book.beginReplay()
        book.serversLost(at: t0.addingTimeInterval(30))
        book.endReplay(replay)
        let back4 = book.serversReturned()
        #expect(back4.wasBrokenOff && !back4.priceFarmBroke)

        book.farmStatus(usfarmBroken, at: t0.addingTimeInterval(40))
        book.connectionEnded()
        book.serversLost(at: t0.addingTimeInterval(41))
        let back5 = book.serversReturned()
        #expect(!back5.wasBrokenOff && !back5.priceFarmBroke)
    }

    // MARK: - 3. P2: Safety net after kept 1102 and after 2104 without an outage

    @Test("P2: safety net acts once at 60 s for silent lines after kept 1102 (ignoring mark/shortable/volume/close) and never loops")
    func safetyNetActsOnceIgnoringMarkPriceAndNeverLoops() async throws {
        let desk = try await Desk(withLog: true)
        try await desk.connect()
        await desk.broker.subscribeQuotes([Self.apple])
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { desk.store.liveQuote(for: Self.apple)?.last != nil }
        let askedBefore = await desk.quoteRequests(for: "AAPL")
        let reqIdBefore = try #require(
            await desk.gateway.requests(named: "MarketDataRequest").last {
                !$0.flag("snapshot") && $0.group("contract")?.text("symbol") == "AAPL"
            }?.integer("reqId")
        )

        // Clean 1100/1102 (no 2103), but old lines become silent carrying only mark price and shortable shares.
        await desk.gateway.loseServer()
        await desk.drain()
        await desk.gateway.silenceOpenQuotes()
        await desk.gateway.restoreServer(keepingData: true, tellsLines: false)
        _ = await desk.stepClock(upTo: 2.0, step: 0.1) { desk.store.connectionState.isConnected }
        let recoveredEventsBefore = await desk.log.all.count { if case .outageRecovered = $0 { true } else { false } }
        #expect(recoveredEventsBefore == 1)

        // During the 60 s wait, send mark price (37), shortable shares (89), volume (8), RTVolume (48), and close (9).
        _ = await desk.stepClock(upTo: 25.0, step: 5.0)
        await desk.gateway.trade("AAPL", price: 225.80, size: 100) // old line sends mark (37) + shortable (89) only
        await desk.gateway.say(WireMessage("TickSize", ["reqId": reqIdBefore, "tickType": 8, "size": Decimal(500_000)]))
        await desk.gateway.say(WireMessage("TickPrice", ["reqId": reqIdBefore, "tickType": 9, "price": 220.00, "size": Decimal(0), "attrMask": 0]))
        await desk.gateway.say(WireMessage("TickString", ["reqId": reqIdBefore, "tickType": 48, "value": "225.80;100;1796400000000;500000;225.00;true"]))
        _ = await desk.stepClock(upTo: 30.0, step: 5.0)
        // Still before 60 s total (~57 s): net has not fired yet.
        #expect(await desk.quoteRequests(for: "AAPL") == askedBefore)

        // Cross 60 s: net fires ONCE, cancels old line and asks for AAPL anew; new line is alive.
        _ = await desk.stepClock(upTo: 6.0, step: 1.0) { await desk.quoteRequests(for: "AAPL") > askedBefore }
        #expect(await desk.quoteRequests(for: "AAPL") == askedBefore + 1)
        _ = await desk.stepClock(upTo: 2.0, step: 0.1) {
            desk.store.liveQuote(for: Self.apple)?.last == 225.80 && desk.store.liveQuote(for: Self.apple)?.standstill == nil
        }
        #expect(desk.store.liveQuote(for: Self.apple)?.last == 225.80)

        let actedLines = desk.room?.lines(.gateway, "lines-checked") ?? []
        #expect(actedLines.count == 1)
        #expect(actedLines.first?["result"]?.text == "asked-again")
        #expect(actedLines.first?["why"]?.text == "1102")
        if let line = actedLines.first { Self.expectNoPrices(in: line, prices: [225.80, 220.00]) }

        // No second outage recovery event or notification because of the safety net.
        let recoveredEventsAfter = await desk.log.all.count { if case .outageRecovered = $0 { true } else { false } }
        #expect(recoveredEventsAfter == 1)

        // Even if the renewed line goes completely silent for another 5 minutes, the net never loops.
        await desk.gateway.silenceOpenQuotes()
        _ = await desk.stepClock(upTo: 300.0, step: 30.0)
        #expect(await desk.quoteRequests(for: "AAPL") == askedBefore + 1)
        let linesCheckedAfterWait = desk.room?.lines(.gateway, "lines-checked") ?? []
        #expect(linesCheckedAfterWait.count == 1)
        await desk.end()
    }

    @Test("P2: safety net acts once at 60 s after 2104 without an outage when lines stay silent")
    func safetyNetAfter2104WithoutOutage() async throws {
        let desk = try await Desk(withLog: true)
        try await desk.connect()
        await desk.broker.subscribeQuotes([Self.apple])
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { desk.store.liveQuote(for: Self.apple)?.last != nil }
        let askedBefore = await desk.quoteRequests(for: "AAPL")

        // 2103 -> 2104 without 1100; old lines stay silent carrying only mark/shortable.
        await desk.gateway.notify(2_103, "Market data farm connection is broken:usfarm")
        await desk.drain()
        _ = await desk.stepClock(upTo: 3.0, step: 1.0)
        await desk.gateway.silenceOpenQuotes(sendStanding: true)
        await desk.gateway.notify(2_104, "Market data farm connection is OK:usfarm")
        await desk.drain()

        // Trade during the 60 s only sends mark/shortable on the old line.
        _ = await desk.stepClock(upTo: 30.0, step: 5.0)
        await desk.gateway.trade("AAPL", price: 228.40, size: 100)
        _ = await desk.stepClock(upTo: 25.0, step: 5.0)
        #expect(await desk.quoteRequests(for: "AAPL") == askedBefore)

        // At 60 s after 2104: safety net acts once and restores live prices.
        _ = await desk.stepClock(upTo: 8.0, step: 1.0) { await desk.quoteRequests(for: "AAPL") > askedBefore }
        #expect(await desk.quoteRequests(for: "AAPL") == askedBefore + 1)
        _ = await desk.stepClock(upTo: 2.0, step: 0.1) {
            desk.store.liveQuote(for: Self.apple)?.last == 228.40 && desk.store.liveQuote(for: Self.apple)?.standstill == nil
        }
        let checked = try #require(desk.room?.lines(.gateway, "lines-checked").last)
        #expect(checked["why"]?.text == "2104")
        #expect(checked["result"]?.text == "asked-again")
        await desk.end()
    }

    @Test("P2: one living line among watched lines suppresses renewal and logs alive")
    func safetyNetWithOneLivingLineDoesNothing() async throws {
        let desk = try await Desk(withLog: true)
        try await desk.connect()
        await desk.broker.subscribeQuotes([Self.apple, Self.nvidia])
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) {
            desk.store.liveQuote(for: Self.apple)?.last != nil && desk.store.liveQuote(for: Self.nvidia)?.last != nil
        }
        let askedBefore = await desk.quoteRequests()
        let aaplReqId = try #require(
            await desk.gateway.requests(named: "MarketDataRequest").last {
                !$0.flag("snapshot") && $0.group("contract")?.text("symbol") == "AAPL"
            }?.integer("reqId")
        )

        await desk.gateway.loseServer()
        await desk.drain()
        await desk.gateway.silenceOpenQuotes()
        await desk.gateway.restoreServer(keepingData: true, tellsLines: false)
        _ = await desk.stepClock(upTo: 2.0, step: 0.1) { desk.store.connectionState.isConnected }

        // Only AAPL receives one real bid price; NVDA stays silent.
        _ = await desk.stepClock(upTo: 20.0, step: 5.0)
        await desk.gateway.say(WireMessage("TickPrice", ["reqId": aaplReqId, "tickType": 1, "price": 221.30, "size": Decimal(100), "attrMask": 1]))
        _ = await desk.stepClock(upTo: 50.0, step: 5.0)

        #expect(await desk.quoteRequests() == askedBefore)
        let checked = try #require(desk.room?.lines(.gateway, "lines-checked").last)
        #expect(checked["result"]?.text == "alive")
        Self.expectNoPrices(in: checked, prices: [221.30])
        await desk.end()
    }

    @Test("P2: no line with a price in the 5 minutes before loss, closed lines, new outage within 60 s, and closed client")
    func safetyNetGuardCases() async throws {
        // (a) Last real price > 5 minutes before 1100 -> net does nothing.
        do {
            let desk = try await Desk(withLog: true)
            try await desk.connect()
            await desk.broker.subscribeQuotes([Self.apple])
            _ = await desk.stepClock(upTo: 1.0, step: 0.1) { desk.store.liveQuote(for: Self.apple)?.last != nil }
            let askedBefore = await desk.quoteRequests(for: "AAPL")

            _ = await desk.stepClock(upTo: 310.0, step: 31.0)
            await desk.gateway.loseServer()
            await desk.drain()
            await desk.gateway.silenceOpenQuotes()
            await desk.gateway.restoreServer(keepingData: true, tellsLines: false)
            _ = await desk.stepClock(upTo: 2.0, step: 0.1) { desk.store.connectionState.isConnected }
            _ = await desk.stepClock(upTo: 70.0, step: 10.0)
            #expect(await desk.quoteRequests(for: "AAPL") == askedBefore)
            let checked = desk.room?.lines(.gateway, "lines-checked") ?? []
            #expect(checked.isEmpty)
            await desk.end()
        }

        // (b) Watched line closed during the 60 s wait -> does not count, net does nothing.
        do {
            let clock = TestClock(now: WireScenarioBuilder.paperDay().moment)
            let room = try LoggedGatewayTests.Room(macClock: clock)
            let gateway = MockGateway(WireScenarioBuilder.paperDay(), clock: clock, timing: .immediate, limits: .none)
            let client = IBClient(
                transportFactory: gateway.transportFactory,
                configuration: MockGatewayRig.wideOpen(),
                clock: clock,
                log: room.writer.log
            )
            let broker = IBBroker(client: client, configuration: IBBrokerConfiguration(host: Self.host, port: Self.port))
            let log = BrokerEventLog()
            let stream = broker.events()
            let logTask = Task { for await event in stream { await log.record(event) } }
            try await broker.connect()
            await broker.subscribeQuotes([Self.apple])
            for _ in 0..<40 where await gateway.openLines.filter({ $0.hasPrefix("quotes") }).isEmpty {
                try? await Task.sleep(for: .milliseconds(5))
            }
            let askedBefore = await gateway.requests(named: "MarketDataRequest").count { !$0.flag("snapshot") }
            #expect(askedBefore == 1)

            await gateway.loseServer()
            for _ in 0..<40 where await broker.connectionState().isConnected {
                try? await Task.sleep(for: .milliseconds(5))
            }
            await gateway.silenceOpenQuotes()
            await gateway.restoreServer(keepingData: true, tellsLines: false)
            for _ in 0..<40 where await !broker.connectionState().isConnected {
                try? await Task.sleep(for: .milliseconds(5))
            }
            clock.advance(seconds: 20)
            await broker.unsubscribeQuotes([Self.apple])
            for _ in 0..<40 where await !gateway.openLines.filter({ $0.hasPrefix("quotes") }).isEmpty {
                try? await Task.sleep(for: .milliseconds(5))
            }
            clock.advance(seconds: 50)
            for _ in 0..<30 {
                await Task.yield()
                try? await Task.sleep(for: .milliseconds(2))
            }
            #expect(await gateway.requests(named: "MarketDataRequest").count { !$0.flag("snapshot") } == askedBefore)
            #expect(room.lines(.gateway, "lines-checked").isEmpty)
            logTask.cancel()
            await broker.disconnect()
            await gateway.shutDown()
            room.end()
        }

        // (c) New outage inside the 60 s cancels the waiting check.
        do {
            let desk = try await Desk(withLog: true)
            try await desk.connect()
            await desk.broker.subscribeQuotes([Self.apple])
            _ = await desk.stepClock(upTo: 1.0, step: 0.1) { desk.store.liveQuote(for: Self.apple)?.last != nil }
            let askedBefore = await desk.quoteRequests(for: "AAPL")

            await desk.gateway.loseServer()
            await desk.drain()
            await desk.gateway.silenceOpenQuotes()
            await desk.gateway.restoreServer(keepingData: true, tellsLines: false)
            _ = await desk.stepClock(upTo: 2.0, step: 0.1) { desk.store.connectionState.isConnected }
            _ = await desk.stepClock(upTo: 30.0, step: 5.0)

            // New 1100 inside the 60 s window cancels the pending check.
            await desk.gateway.loseServer()
            await desk.drain()
            #expect(await desk.client.silentLineCheckTask == nil)
            // Stay in the second outage past the original 60 s mark -> nothing fires.
            _ = await desk.stepClock(upTo: 40.0, step: 10.0)
            #expect(await desk.quoteRequests(for: "AAPL") == askedBefore)
            let checked = desk.room?.lines(.gateway, "lines-checked") ?? []
            #expect(checked.isEmpty)

            // Closing the client cancels any waiting check as well.
            await desk.gateway.restoreServer(keepingData: true, tellsLines: false)
            _ = await desk.stepClock(upTo: 2.0, step: 0.1) { desk.store.connectionState.isConnected }
            #expect(await desk.client.silentLineCheckTask != nil)
            await desk.broker.disconnect()
            await desk.drain()
            #expect(await desk.client.silentLineCheckTask == nil)
            await desk.end()
        }
    }

    // MARK: - 4. P3: Books, tapes (15 s rule, 316, 309), running candles, orders & pending order questions

    @Test("P1 & P3: open books, tapes (15 s rule) and running candles survive price-farm 1102 and fill candle holes")
    func booksTapesAndRunningCandlesThroughP1Outage() async throws {
        var limits = MockGateway.Limits.none
        limits.depthLines = 1
        let desk = try await Desk(
            limits: limits,
            configureClient: { $0.pacing.sameTapeSeconds = IBPacingConfiguration().sameTapeSeconds }
        )
        try await desk.connect()
        await desk.broker.subscribeQuotes([Self.apple])
        await desk.broker.subscribeDepth(Self.apple, rows: 5)
        await desk.broker.subscribeTimeAndSales(Self.apple)
        _ = try await desk.broker.bars(
            contract: Self.apple, interval: .minute1, query: .latest(), extendedHours: false, keepUpToDate: true
        )
        _ = await desk.stepClock(upTo: 2.0, step: 0.1) {
            let open = await desk.gateway.openLines
            return open.contains { $0.hasPrefix("quotes") }
                && open.contains { $0.hasPrefix("depth") }
                && open.contains { $0.hasPrefix("tape") }
                && open.contains { $0.hasPrefix("bars") }
        }
        let openQuotesBefore = await desk.gateway.openLines.count { $0.hasPrefix("quotes") }
        let budgetBefore = await desk.client.currentDataBudget()

        // Outage with broken price farms, 2 minutes of trades missed while away.
        await desk.gateway.loseServer()
        await desk.drain()
        await desk.gateway.notify(2_103, "Market data farm connection is broken:usfarm")
        await desk.drain()
        _ = await desk.stepClock(upTo: 1.0, step: 1.0)
        // Advance 2 minutes and trade while servers are away -> creates a candle hole.
        desk.clock.advance(seconds: 60)
        await desk.gateway.trade("AAPL", price: 223.40, size: 100)
        desk.clock.advance(seconds: 60)
        await desk.gateway.trade("AAPL", price: 223.90, size: 100)
        await desk.gateway.notify(2_104, "Market data farm connection is OK:usfarm")
        await desk.gateway.silenceOpenQuotes(sendStanding: true)
        await desk.gateway.restoreServer(keepingData: true, tellsLines: false)

        let backfilledBar = await desk.stepClock(upTo: 5.0, step: 0.1) {
            await desk.log.all.contains { event in
                if case .liveBarUpdated(let c, .minute1, _, let bar) = event, c.id == Self.apple.id {
                    return bar.close == 223.40 || bar.high == 223.40 || bar.close == 223.90
                }
                return false
            }
        }
        _ = backfilledBar
        #expect(await desk.log.all.contains { event in
            if case .liveBarUpdated(let c, .minute1, _, let bar) = event, c.id == Self.apple.id {
                return bar.close == 223.40 || bar.high == 223.40 || bar.close == 223.90
            }
            return false
        })

        // No duplicate open lines, budget unchanged.
        let openAfter = await desk.gateway.openLines
        #expect(openAfter.count { $0.hasPrefix("quotes") } == openQuotesBefore)
        #expect(openAfter.count { $0.hasPrefix("depth") } == 1)
        #expect(openAfter.count { $0.hasPrefix("tape") } == 1)
        #expect(openAfter.count { $0.hasPrefix("bars") } == 1)
        let budgetAfter = await desk.client.currentDataBudget()
        #expect(budgetAfter.marketDataLinesUsed == budgetBefore.marketDataLinesUsed)
        #expect(budgetAfter.depthLinesUsed == budgetBefore.depthLinesUsed)
        #expect(budgetAfter.tickByTickStreamsUsed == budgetBefore.tickByTickStreamsUsed)

        // Book 309 waits for a free slot, and 316 renewal still works on the renewed depth line.
        await desk.broker.subscribeDepth(Self.nvidia, rows: 5)
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) {
            await desk.client.marketDataBudget.waitingDepthLines.count == 1
        }
        #expect(await desk.client.marketDataBudget.waitingDepthLines.count == 1)
        await desk.broker.unsubscribeDepth(Self.nvidia)
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) {
            await desk.client.marketDataBudget.waitingDepthLines.isEmpty
        }

        let depthReqId = try #require(
            await desk.gateway.requests(named: "MarketDepthRequest").last {
                $0.group("contract")?.text("symbol") == "AAPL"
            }?.integer("reqId")
        )
        let depthCountBefore316 = await desk.gateway.requests(named: "MarketDepthRequest").count
        await desk.gateway.notify(316, "Market depth data has been HALTED. Please re-subscribe.", id: depthReqId)
        _ = await desk.stepClock(upTo: 2.0, step: 0.1) {
            await desk.gateway.requests(named: "MarketDepthRequest").count > depthCountBefore316
        }
        #expect(await desk.gateway.requests(named: "MarketDepthRequest").count == depthCountBefore316 + 1)

        // Tape 15-second rule still holds on a quick second outage.
        await desk.gateway.outageWithSilentOldLines()
        _ = await desk.stepClock(upTo: 2.0, step: 0.1) { desk.store.connectionState.isConnected }
        // Tape is postponed until 15 s after the previous TickByTickRequest.
        _ = await desk.stepClock(upTo: 16.0, step: 1.0) {
            await desk.gateway.requests(named: "TickByTickRequest").count == 3
        }
        let tapeTimes = await desk.gateway.requests.filter { $0.message.name == "TickByTickRequest" }.map(\.at)
        #expect(tapeTimes.count == 3)
        #expect(tapeTimes[2].timeIntervalSince(tapeTimes[1]) >= 15)
        await desk.end()
    }

    @Test("P2 & P3: safety net renews books, tapes (respecting 15 s rule), and running candles (filling their hole), without disturbing a pending order preview")
    func safetyNetRenewsStreamsAndKeepsPendingOrderQuestion() async throws {
        var timing = MockGateway.Timing()
        timing.previewMargins = 10.0
        let desk = try await Desk(
            timing: timing,
            configureClient: { $0.pacing.sameTapeSeconds = IBPacingConfiguration().sameTapeSeconds }
        )
        try await desk.connect()
        await desk.broker.subscribeQuotes([Self.apple])
        await desk.broker.subscribeDepth(Self.apple, rows: 5)
        await desk.broker.subscribeTimeAndSales(Self.apple)
        _ = try await desk.broker.bars(
            contract: Self.apple, interval: .minute1, query: .latest(), extendedHours: false, keepUpToDate: true
        )
        _ = await desk.stepClock(upTo: 2.0, step: 0.1) {
            let open = await desk.gateway.openLines
            return open.contains { $0.hasPrefix("quotes") }
                && open.contains { $0.hasPrefix("depth") }
                && open.contains { $0.hasPrefix("tape") }
                && open.contains { $0.hasPrefix("bars") }
        }
        let openQuotesBefore = await desk.gateway.openLines.count { $0.hasPrefix("quotes") }
        let budgetBefore = await desk.client.currentDataBudget()

        // Clean 1100/1102 with a missed minute during the outage and silent old lines after 1102.
        await desk.gateway.loseServer()
        await desk.drain()
        desk.clock.advance(seconds: 60)
        await desk.gateway.trade("AAPL", price: 224.60, size: 100)
        await desk.gateway.silenceOpenQuotes()
        await desk.gateway.restoreServer(keepingData: true, tellsLines: false)
        _ = await desk.stepClock(upTo: 2.0, step: 0.1) { desk.store.connectionState.isConnected }

        // Advance to 55 s, then start a pending order preview (takes 10 s to receive margins -> straddles the 60 s safety net!).
        _ = await desk.stepClock(upTo: 55.0, step: 5.0)
        let previewTask = Task {
            try await desk.broker.previewOrder(
                BrokerOrderRequest(contract: Self.apple, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 200)
            )
        }
        let startLog = await desk.log.count

        // Step across 60 s (safety net fires) and 65 s (order preview completes).
        _ = await desk.stepClock(upTo: 15.0, step: 1.0) {
            await desk.log.since(startLog).contains { event in
                if case .liveBarUpdated(let c, .minute1, _, let bar) = event, c.id == Self.apple.id {
                    return bar.close == 224.60 || bar.high == 224.60
                }
                return false
            }
        }
        let preview = try await previewTask.value
        #expect(preview.initMarginChange != nil || preview.commission != nil)

        // Running candles filled the hole, no duplicate lines, budget identical, no second recovery event.
        #expect(await desk.log.since(startLog).contains { event in
            if case .liveBarUpdated(let c, .minute1, _, let bar) = event, c.id == Self.apple.id {
                return bar.close == 224.60 || bar.high == 224.60
            }
            return false
        })
        let openAfter = await desk.gateway.openLines
        #expect(openAfter.count { $0.hasPrefix("quotes") } == openQuotesBefore)
        #expect(openAfter.count { $0.hasPrefix("depth") } == 1)
        #expect(openAfter.count { $0.hasPrefix("tape") } == 1)
        #expect(openAfter.count { $0.hasPrefix("bars") } == 1)
        let budgetAfter = await desk.client.currentDataBudget()
        #expect(budgetAfter.marketDataLinesUsed == budgetBefore.marketDataLinesUsed)
        #expect(await desk.log.since(startLog).allSatisfy { if case .outageRecovered = $0 { false } else { true } })
        await desk.end()
    }

    @Test("P3: open order that fills during the outage is told and counted once")
    func openOrderFillDuringOutageToldOnce() async throws {
        let desk = try await Desk()
        try await desk.connect()
        await desk.broker.subscribeQuotes([Self.apple])
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) { desk.store.liveQuote(for: Self.apple)?.last != nil }

        let order = try await desk.broker.placeOrder(
            BrokerOrderRequest(contract: Self.apple, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 200)
        )
        let startLog = await desk.log.count

        // Outage where price farms break and return before 1102; the working order fills during the outage.
        await desk.gateway.loseServer()
        await desk.drain()
        await desk.gateway.notify(2_103, "Market data farm connection is broken:usfarm")
        await desk.gateway.fill(orderId: order.orderId, clientId: Self.clientId, price: 200)
        await desk.gateway.notify(2_104, "Market data farm connection is OK:usfarm")
        await desk.gateway.silenceOpenQuotes(sendStanding: true)
        await desk.gateway.restoreServer(keepingData: true, tellsLines: false)

        _ = await desk.stepClock(upTo: 5.0, step: 0.1) {
            desk.store.connectionState.isConnected
                && desk.store.lastOutageRecovery != nil
                && desk.store.livePositions.first { $0.contract.symbol == "AAPL" }?.quantity == 305
        }

        let events = await desk.log.since(startLog)
        let fills = events.filter { if case .executionRecorded(let fill) = $0 { fill.orderId == order.orderId } else { false } }
        let recoveries = events.compactMap { event -> BrokerOutageRecoverySummary? in
            if case .outageRecovered(let summary) = event { summary } else { nil }
        }
        #expect(fills.count == 1)
        #expect(recoveries.count == 1)
        #expect(recoveries.first?.missedFillsCount == 1)
        #expect(desk.store.livePositions.first { $0.contract.symbol == "AAPL" }?.quantity == 305)

        // Prices also live on the renewed line.
        await desk.gateway.trade("AAPL", price: 229.00)
        _ = await desk.stepClock(upTo: 1.0, step: 0.1) {
            desk.store.liveQuote(for: Self.apple)?.last == 229.00 && desk.store.liveQuote(for: Self.apple)?.standstill == nil
        }
        #expect(desk.store.liveQuote(for: Self.apple)?.last == 229.00)
        await desk.end()
    }

    // MARK: - 5. P2 delayed prices & P5 mock contract

    @Test("P2: delayed real prices (66/67/68 > 0) count in the five-minute window and as a sign of life")
    func safetyNetCountsDelayedRealPrices() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        let id = try #require(scenario.instrument("AAPL")?.id)
        scenario.instruments[id]?.access = .delayed
        let desk = try await Desk(scenario: scenario, withLog: true)
        try await desk.connect()
        await desk.broker.subscribeQuotes([Self.apple])
        _ = await desk.stepClock(upTo: 2.0, step: 0.1) {
            desk.store.liveQuote(for: Self.apple)?.last != nil && desk.store.liveQuote(for: Self.apple)?.feedKind == .delayed
        }
        let askedBefore = await desk.quoteRequests(for: "AAPL")

        // Kept 1102 with silent old line -> delayed line had a real delayed price before 1100, so 60 s later net renews it.
        await desk.gateway.loseServer()
        await desk.drain()
        await desk.gateway.silenceOpenQuotes()
        await desk.gateway.restoreServer(keepingData: true, tellsLines: false)
        _ = await desk.stepClock(upTo: 2.0, step: 0.1) { desk.store.connectionState.isConnected }
        _ = await desk.stepClock(upTo: 65.0, step: 5.0) { await desk.quoteRequests(for: "AAPL") > askedBefore }
        #expect(await desk.quoteRequests(for: "AAPL") == askedBefore + 1)
        _ = await desk.stepClock(upTo: 2.0, step: 0.1) {
            desk.store.liveQuote(for: Self.apple)?.standstill == nil && desk.store.liveQuote(for: Self.apple)?.feedKind == .delayed
        }
        let acted = try #require(desk.room?.lines(.gateway, "lines-checked").last)
        #expect(acted["result"]?.text == "asked-again")

        // Second kept 1102 where one delayedLast (68) arrives -> net sees prices alive and sends no new request.
        let askedAfterFirst = await desk.quoteRequests(for: "AAPL")
        let delayedReqId = try #require(
            await desk.gateway.requests(named: "MarketDataRequest").last {
                !$0.flag("snapshot") && $0.group("contract")?.text("symbol") == "AAPL"
            }?.integer("reqId")
        )
        await desk.gateway.loseServer()
        await desk.drain()
        await desk.gateway.silenceOpenQuotes()
        await desk.gateway.restoreServer(keepingData: true, tellsLines: false)
        _ = await desk.stepClock(upTo: 2.0, step: 0.1) { desk.store.connectionState.isConnected }
        await desk.gateway.say(WireMessage("TickPrice", ["reqId": delayedReqId, "tickType": 68, "price": 222.10, "size": Decimal(100), "attrMask": 1]))
        _ = await desk.stepClock(upTo: 65.0, step: 5.0)
        #expect(await desk.quoteRequests(for: "AAPL") == askedAfterFirst)
        #expect(desk.room?.lines(.gateway, "lines-checked").last?["result"]?.text == "alive")
        await desk.end()
    }

    @Test("P5: mock outageWithSilentOldLines sends 2103/2119/2104 + standing figures before 1102, keeps old lines to mark/shortable, and keeps new lines alive")
    nonisolated func mockPlaysOutageWithSilentOldLines() async throws {
        let rig = await MockGatewayRig()
        _ = try await rig.client.connect()
        let wire = IBWireContract(symbol: "AAPL", secType: "STK", exchange: "SMART", currency: "USD")
        let reqIdOld: Int32 = 9001
        _ = try await rig.heard {
            try await rig.client.send(.reqMktData(IBMarketDataRequest(reqId: reqIdOld, contract: wire, genericTickList: "100,105,165,221,236")))
        }

        // Play the A250 outage directly on the mock (raw wire request not in client's budget, so client does not renew reqIdOld).
        let outageEvents = try await rig.heard { await rig.gateway.outageWithSilentOldLines() }
        let errorCodes = outageEvents.compactMap { event -> Int? in
            if case .errorMessage(let err) = event { Int(err.errorCode) } else { nil }
        }
        let idx1100 = try #require(errorCodes.firstIndex(of: 1_100))
        let idx2103 = try #require(errorCodes.firstIndex(of: 2_103))
        let idx2119 = try #require(errorCodes.firstIndex(of: 2_119))
        let idx2104 = try #require(errorCodes.firstIndex(of: 2_104))
        let idx1102 = try #require(errorCodes.firstIndex(of: 1_102))
        #expect(idx1100 < idx2103 && idx2103 < idx2119 && idx2119 < idx2104 && idx2104 < idx1102)

        // Standing figures came on reqIdOld with NO bid (1), ask (2), last (4), sizes (0/3/5), or volume (8).
        let tickTypesInOutage: [Int32] = outageEvents.compactMap { event in
            switch event {
            case .tickPrice(let t) where t.reqId == reqIdOld: t.tickType
            case .tickSize(let t) where t.reqId == reqIdOld: t.tickType
            default: nil
            }
        }
        #expect(tickTypesInOutage.contains(37))
        #expect(tickTypesInOutage.contains(89))
        #expect(tickTypesInOutage.allSatisfy { ![0, 1, 2, 3, 4, 5, 8].contains($0) })

        // Afterwards: a trade sends ONLY mark price (37) and shortable shares (89) on the old line, while a fresh line receives full live prices.
        let reqIdNew: Int32 = 9002
        _ = try await rig.heard {
            try await rig.client.send(.reqMktData(IBMarketDataRequest(reqId: reqIdNew, contract: wire, genericTickList: "221,236")))
        }
        let tradeEvents = try await rig.heard { await rig.gateway.trade("AAPL", price: 231.50, size: 100) }
        let oldTradeTicks: [Int32] = tradeEvents.compactMap { event in
            switch event {
            case .tickPrice(let t) where t.reqId == reqIdOld: t.tickType
            case .tickSize(let t) where t.reqId == reqIdOld: t.tickType
            default: nil
            }
        }
        let newTradePrices: [Double] = tradeEvents.compactMap { event in
            if case .tickPrice(let t) = event, t.reqId == reqIdNew, t.tickType == 4 { t.rawPrice } else { nil }
        }
        #expect(Set(oldTradeTicks) == [37, 89])
        #expect(newTradePrices.contains(231.50))
        await rig.end()
    }

    @Test("P1: an outage inside a price-farm replay still recovers every line once under its present number")
    nonisolated func outageInsidePriceFarmReplay() async throws {
        let rig = try await BrokerRig.connected(configureClient: { $0.pacing.initialMaxMessagesPerSecond = 20 })
        let symbols = ["AAPL", "NVDA", "MSFT", "TSLA", "SPY"]
        await rig.broker.subscribeQuotes(try symbols.map { try Contract.stock($0) })
        for conId in 0..<60 { _ = try await rig.client.subscribePnLSingle(account: "DU0000000", conId: Int32(700_000 + conId)) }
        try await rig.until("everything runs") { await rig.gateway.openLines.filter { $0.hasPrefix("quotes") }.count == 5 }
        let asked = await rig.gateway.requests(named: "PnLSingleRequest").count

        // Outage 1: price farm breaks before 1102 -> starts replay.
        await rig.gateway.outageWithSilentOldLines()
        try await rig.until("the replay has begun") { await rig.gateway.requests(named: "PnLSingleRequest").count > asked + 3 }
        #expect(await rig.gateway.openLines.filter { $0.hasPrefix("quotes") }.isEmpty, "the test comes too late")

        // Outage 2 (clean 1100/1102 without 2103) arrives mid-replay -> brokeOffAReplay finishes every line cleanly.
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
}
