import Foundation
import Synchronization
import Testing
import KeelDomain
import KeelGateway
import KeelIB
import KeelMock
import KeelRehearsalKit
import KeelSimulate
import KeelTestSupport
@testable import KeelApp
@testable import KeelCore
@testable import KeelStorage

/// Deterministic async gate: holds the caller until `open()` is called, with zero sleeping.
private final class StartGate: Sendable {
    private struct State {
        var reached = false
        var opened = false
        var reachedWaiters: [CheckedContinuation<Void, Never>] = []
        var openWaiters: [CheckedContinuation<Void, Never>] = []
    }
    private let state = Mutex(State())

    func arriveAndWait() async {
        await withCheckedContinuation { cont in
            let wakeReached: [CheckedContinuation<Void, Never>] = state.withLock { s in
                s.reached = true
                let w = s.reachedWaiters
                s.reachedWaiters = []
                if s.opened {
                    cont.resume()
                } else {
                    s.openWaiters.append(cont)
                }
                return w
            }
            for w in wakeReached { w.resume() }
        }
    }

    func waitUntilReached() async {
        await withCheckedContinuation { cont in
            let resumeNow = state.withLock { s -> Bool in
                if s.reached { return true }
                s.reachedWaiters.append(cont)
                return false
            }
            if resumeNow { cont.resume() }
        }
    }

    func open() {
        let waiters: [CheckedContinuation<Void, Never>] = state.withLock { s in
            s.opened = true
            let w = s.openWaiters
            s.openWaiters = []
            return w
        }
        for w in waiters { w.resume() }
    }
}

/// Captures broker events emitted on a spy stream before Keel subscribes, with deterministic waiters (no sleeping).
private actor EventSpy {
    var firstMarketEventAt: ContinuousClock.Instant?
    var quotedContractIds: Set<String> = []
    var bookContractIds: Set<String> = []
    var greeksContractIds: Set<String> = []
    var refusedQuoteIds: Set<String> = []
    var refusedBookIds: Set<String> = []
    var refusedTradesIds: Set<String> = []
    private var waiters: [(predicate: @Sendable (EventSpySnapshot) -> Bool, cont: CheckedContinuation<Void, Never>)] = []

    struct EventSpySnapshot: Sendable {
        let quotedContractIds: Set<String>
        let bookContractIds: Set<String>
        let greeksContractIds: Set<String>
        let refusedQuoteIds: Set<String>
        let refusedBookIds: Set<String>
        let refusedTradesIds: Set<String>
    }

    func record(_ event: BrokerEvent, at instant: ContinuousClock.Instant) {
        switch event {
        case .quoteUpdated(let id, let q) where q.hasPrice || q.previousClose != nil:
            if firstMarketEventAt == nil { firstMarketEventAt = instant }
            quotedContractIds.insert(id)
        case .depthUpdated(let id, let book) where !book.bids.isEmpty || !book.asks.isEmpty:
            if firstMarketEventAt == nil { firstMarketEventAt = instant }
            bookContractIds.insert(id)
        case .optionGreeksUpdated(let contract, _):
            if firstMarketEventAt == nil { firstMarketEventAt = instant }
            greeksContractIds.insert(contract.id)
        case .marketLineRefused(let id, .quote, _, let msg) where msg != nil:
            if firstMarketEventAt == nil { firstMarketEventAt = instant }
            refusedQuoteIds.insert(id)
        case .marketLineRefused(let id, .book, _, let msg) where msg != nil:
            if firstMarketEventAt == nil { firstMarketEventAt = instant }
            refusedBookIds.insert(id)
        case .marketLineRefused(let id, .trades, _, let msg) where msg != nil:
            if firstMarketEventAt == nil { firstMarketEventAt = instant }
            refusedTradesIds.insert(id)
        default:
            return
        }
        let snap = snapshot()
        var remaining: [(predicate: @Sendable (EventSpySnapshot) -> Bool, cont: CheckedContinuation<Void, Never>)] = []
        for waiter in waiters {
            if waiter.predicate(snap) {
                waiter.cont.resume()
            } else {
                remaining.append(waiter)
            }
        }
        waiters = remaining
    }

    func snapshot() -> EventSpySnapshot {
        EventSpySnapshot(
            quotedContractIds: quotedContractIds,
            bookContractIds: bookContractIds,
            greeksContractIds: greeksContractIds,
            refusedQuoteIds: refusedQuoteIds,
            refusedBookIds: refusedBookIds,
            refusedTradesIds: refusedTradesIds
        )
    }

    func wait(until predicate: @escaping @Sendable (EventSpySnapshot) -> Bool) async {
        if predicate(snapshot()) { return }
        await withCheckedContinuation { cont in
            waiters.append((predicate, cont))
        }
    }
}

@Suite("A177 Part 1 — Prove first prices are lost before Keel listens", .serialized, .timeLimit(.minutes(4)))
@MainActor
struct FirstWordInGapA177Tests {
    private static func makeWeekendScenario() -> WireScenario {
        // Saturday Dec 12, 2026 11:00 AM ET: weekend, market closed; MockGateway sends each quote ONCE and never again.
        let saturday = TradeDate(year: 2026, month: 12, day: 12).easternDate(minuteOfDay: 11 * 60)
        return WireScenarioBuilder.rehearsalDay(at: saturday, clientId: 41)
    }

    /// Populates a folder the way a prior run of Keel leaves it (cached contracts, watchlist, and an option alert),
    /// so `store.open()` subscribes watchlist, strip, active symbol, option Greeks, and a refused line before connecting.
    private static func seedFolderLikePriorRun(
        root: URL,
        scenario: WireScenario,
        clock: any KeelClock
    ) async throws -> (optionContract: Contract, refusedContract: Contract, nvdaContract: Contract, spxContract: Contract) {
        let disk = try DiskStore(rootDirectory: root, clock: clock)
        try await disk.keepMarketsApart()

        var cached: [CachedContractRecord] = []
        let watchlistSymbols = ["NVDA", "AAPL", "MSFT", "META", "SPY", "QQQ", "AMD", "TSM", "ZZZZ"]
        for sym in watchlistSymbols where sym != "ZZZZ" {
            guard let inst = scenario.instrument(sym) else { continue }
            let kind: AssetKind = ["SPY", "QQQ", "IWM"].contains(sym) ? .etf : .stock
            let c = try Contract(conId: inst.id, symbol: inst.symbol, name: inst.name, kind: kind)
            cached.append(CachedContractRecord(contract: c, timeZoneId: "US/Eastern", cachedAt: clock.now))
        }
        // A delisted/unknown contract cached from a prior run: MockGateway immediately replies 200 ("No security definition") during openLinesAgain.
        let refusedContract = try Contract.stock("ZZZZ", conId: 999_999, name: "Delisted Corp")
        cached.append(CachedContractRecord(contract: refusedContract, timeZoneId: "US/Eastern", cachedAt: clock.now))
        for builtIn in Contract.builtInIndices {
            if let inst = scenario.instrument(builtIn.symbol) {
                let c = try Contract.index(
                    builtIn.symbol, conId: inst.id, name: inst.name, exchange: builtIn.exchange, proxyETFSymbol: builtIn.proxyETFSymbol
                )
                cached.append(CachedContractRecord(contract: c, timeZoneId: "US/Eastern", cachedAt: clock.now))
            }
        }
        let optionPos = try #require(scenario.positions.compactMap { scenario.instrument($0.conId) }.first { $0.kind == .option })
        let optionContract = try Contract.option(
            underlying: optionPos.symbol,
            expiry: try #require(optionPos.option?.expiry),
            strike: try #require(optionPos.option?.strike),
            right: optionPos.option?.isCall == true ? .call : .put,
            conId: optionPos.id
        )
        cached.append(CachedContractRecord(contract: optionContract, timeZoneId: "US/Eastern", cachedAt: clock.now))
        try await disk.cacheContracts(cached)

        let wl = WatchlistSet(id: "a177-wl", name: "Weekend", symbols: watchlistSymbols)
        try await disk.writeJSON(WatchlistWorkspaceSnapshot(lists: [wl], selectedListId: wl.id), to: disk.watchlistsFileURL)

        let optRule = try AlertRule(
            id: "a177-opt-rule",
            subject: .option(contract: optionContract, position: nil),
            condition: AlertCondition(kind: .optionPriceAbove, parameters: [.value: .number(999.0)]),
            repeatRule: .onlyOnce,
            hours: .regularOnly,
            isEnabled: true
        )
        try await disk.saveAlerts([optRule], for: nil)

        let nvdaInst = try #require(scenario.instrument("NVDA"))
        let spxInst = try #require(scenario.instrument("SPX"))
        let nvdaContract = try Contract.stock("NVDA", conId: nvdaInst.id, name: nvdaInst.name)
        let spxContract = try Contract.index("SPX", conId: spxInst.id, name: spxInst.name, exchange: "CBOE", proxyETFSymbol: "SPY")
        return (optionContract, refusedContract, nvdaContract, spxContract)
    }

    private static func makeWeekendStore(
        root: URL,
        port: Int,
        clock: any KeelClock
    ) throws -> (store: KeelStore, broker: any KeelBroker & BrokerGatewayControl) {
        let disk = try DiskStore(rootDirectory: root, clock: clock)
        let place = GatewayPlace(host: SocketListener.host, port: port, clientId: 41)
        let broker = GatewayMarket.broker(
            place: place,
            isReadOnly: true,
            isForced: false,
            autoReconnect: false,
            clock: clock,
            log: .silent
        )
        let choice = GatewayChoice(host: SocketListener.host, port: port, clientId: 41, isReadOnly: true)
        let store = try KeelStore(
            broker: broker,
            clock: clock,
            diskStore: disk,
            effects: .silent(),
            gateway: GatewayRun(choice: choice, control: broker, isForced: false)
        )
        return (store, broker)
    }

    @Test("Part 1a (SimulatedBroker, gated, no sleeping): quote emitted before Keel listens is present afterwards")
    func simulatedQuoteBeforeListeningSurvivesGate() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a177-sim-gate")
        defer { try? FileManager.default.removeItem(at: root) }

        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let disk = try DiskStore(rootDirectory: root, clock: clock)
        let store = try KeelStore(
            broker: broker,
            clock: clock,
            diskStore: disk,
            effects: .silent(),
            firstStart: DemoContent.sampleDay
        )

        // Open registers watchlist, strip, alerts, and active symbol in MarketHub before connecting.
        await store.open()
        await store.market.settled()
        await store.market.linesAnswered()

        let gate = StartGate()
        store.beforeListeningHook = { await gate.arriveAndWait() }

        let connecting = Task { await store.connect() }
        // Deterministic wait: SimulatedBroker.connect() has returned and published all initial quotes.
        await gate.waitUntilReached()
        gate.open()
        await connecting.value
        await store.flushBrokerEvents()
        await store.market.settled()

        let aapl = try #require(store.knownContract(forSymbol: "AAPL"))
        let nvda = try #require(store.knownContract(forSymbol: "NVDA"))
        let spx = try #require(store.knownContract(forSymbol: "SPX"))

        let aaplLast = store.quote(for: aapl)?.last
        let nvdaLast = store.quote(for: nvda)?.last
        let spxLast = store.quote(for: spx)?.last
        let alertVM = AlertWindowViewModel(request: .symbol("AAPL"), store: store)
        let saved = await alertVM?.save() ?? false

        await store.shutdown()

        #expect(aaplLast != nil, "AAPL quote lost in start gap")
        #expect(nvdaLast != nil, "NVDA quote lost in start gap")
        #expect(spxLast != nil, "SPX quote lost in start gap")
        #expect(saved, "AAPL alert could not be saved because AAPL quote was lost")
    }

    @Test("Part 1b (IBBroker over loopback MockGateway, weekend, gated, no sleeping): watchlist, positions, strip, chart header, book, Greeks, and refused line survive start gap")
    func realPathWeekendOverLoopbackGated() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a177-ib-gate")
        defer { try? FileManager.default.removeItem(at: root) }

        let scenario = Self.makeWeekendScenario()
        let clock = SampleDayClock(startDate: scenario.moment)
        let seeded = try await Self.seedFolderLikePriorRun(root: root, scenario: scenario, clock: clock)

        let gateway = MockGateway(scenario, clock: clock, timing: .immediate, limits: .none)
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        let (store, broker) = try Self.makeWeekendStore(root: root, port: listener.port, clock: clock)

        let spy = EventSpy()
        let spyStream = broker.events()
        let spyTask = Task {
            for await event in spyStream {
                await spy.record(event, at: ContinuousClock.now)
            }
        }
        defer { spyTask.cancel() }

        await store.open()
        store.market.setNeeds([.book(seeded.nvdaContract)], for: .tradeBook)
        await store.market.linesAnswered()

        let gate = StartGate()
        store.beforeListeningHook = { await gate.arriveAndWait() }

        let connecting = Task { await store.connect() }
        await gate.waitUntilReached()

        // While held right before broker.eventFeed(), wait deterministically for MockGateway's one-time answers.
        await spy.wait { snap in
            snap.quotedContractIds.contains(seeded.nvdaContract.id)
                && snap.quotedContractIds.contains(seeded.spxContract.id)
                && snap.bookContractIds.contains(seeded.nvdaContract.id)
                && snap.greeksContractIds.contains(seeded.optionContract.id)
                && snap.refusedQuoteIds.contains(seeded.refusedContract.id)
        }
        let heldSnap = await spy.snapshot()
        print("A177 GATED REAL PATH spy before eventFeed: quotes=\(heldSnap.quotedContractIds.count) books=\(heldSnap.bookContractIds.count) greeks=\(heldSnap.greeksContractIds.count) refused=\(heldSnap.refusedQuoteIds.count)")

        gate.open()
        await connecting.value
        await store.flushBrokerEvents()
        await store.market.settled()

        let watchlist = await store.watchlistViewModel()
        let portfolio = store.portfolioViewModelImmediate()
        let strip = store.marketStrip
        let chart = store.tradeChartViewModelImmediate(box: ChartBox(x: 0, y: 0, width: 860, height: 500))

        let wlNVDA = watchlist.rows.first { $0.symbol == "NVDA" }?.cells.first { $0.id == .last }?.text ?? ""
        let wlAAPL = watchlist.rows.first { $0.symbol == "AAPL" }?.cells.first { $0.id == .last }?.text ?? ""
        let posRows = portfolio.positionsTab.rows.filter { $0.kind == .position && ["NVDA", "AAPL", "MSFT"].contains($0.underlyingSymbol) }
        let posLasts = posRows.compactMap { row in row.cells.first { $0.columnKey == "last" }?.text }
        let stripWithPrice = strip.items.filter { $0.lastPrice != nil }
        let bookReady = store.market.book(seeded.nvdaContract).value?.bids.isEmpty == false
        let greeksReady = store.market.greeks(seeded.optionContract).value != nil
        let refusedRecorded = store.market.quoteRefusal(contractId: seeded.refusedContract.id) != nil

        print("A177 GATED REAL PATH after connect: wlNVDA=\(wlNVDA) wlAAPL=\(wlAAPL) posLasts=\(posLasts) chartLast=\(chart.quoteHeader.lastText) strip=\(stripWithPrice.count)/\(strip.items.count) bookReady=\(bookReady) greeksReady=\(greeksReady) refusedRecorded=\(refusedRecorded)")

        await store.shutdown()
        await listener.end()
        await gateway.shutDown()

        #expect(wlNVDA != "\u{2014}" && !wlNVDA.isEmpty, "Watchlist NVDA missing price")
        #expect(wlAAPL != "\u{2014}" && !wlAAPL.isEmpty, "Watchlist AAPL missing price")
        #expect(chart.quoteHeader.lastText != "\u{2014}" && !chart.quoteHeader.lastText.isEmpty, "Chart header missing price")
        #expect(stripWithPrice.count == strip.items.count, "Market strip missing prices: \(stripWithPrice.count)/\(strip.items.count)")
        #expect(!posLasts.isEmpty && posLasts.allSatisfy { $0 != "\u{2014}" && !$0.isEmpty }, "Positions missing prices: \(posLasts)")
        #expect(bookReady, "Order book lost in gap")
        #expect(greeksReady, "Option Greeks lost in gap")
        #expect(refusedRecorded, "Refused line (ZZZZ 200) lost in gap")
    }

    @Test("Refused quote, book, and prints in the gap show as no data everywhere, never waiting forever")
    func refusedQuoteBookAndPrintsInGapShowNoDataNotWaiting() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a177-refused-gap")
        defer { try? FileManager.default.removeItem(at: root) }

        let scenario = Self.makeWeekendScenario()
        let clock = SampleDayClock(startDate: scenario.moment)
        let seeded = try await Self.seedFolderLikePriorRun(root: root, scenario: scenario, clock: clock)

        let gateway = MockGateway(scenario, clock: clock, timing: .immediate, limits: .none)
        await gateway.refuseNext("MarketDepthRequest", code: 354, text: "Requested market data is not subscribed.")
        await gateway.refuseNext("TickByTickRequest", code: 10_189, text: "Failed to request tick-by-tick data: No market data permissions.")
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        let (store, broker) = try Self.makeWeekendStore(root: root, port: listener.port, clock: clock)

        let spy = EventSpy()
        let spyStream = broker.events()
        let spyTask = Task {
            for await event in spyStream {
                await spy.record(event, at: ContinuousClock.now)
            }
        }
        defer { spyTask.cancel() }

        await store.open()
        store.market.setNeeds([.book(seeded.nvdaContract), .trades(seeded.nvdaContract)], for: .tradeBook)
        await store.market.linesAnswered()

        let gate = StartGate()
        store.beforeListeningHook = { await gate.arriveAndWait() }
        let connecting = Task { await store.connect() }
        await gate.waitUntilReached()

        await spy.wait { snap in
            snap.refusedQuoteIds.contains(seeded.refusedContract.id)
                && snap.refusedBookIds.contains(seeded.nvdaContract.id)
                && snap.refusedTradesIds.contains(seeded.nvdaContract.id)
        }

        gate.open()
        await connecting.value
        await store.flushBrokerEvents()
        await store.market.settled()

        // 1. Refused quote (ZZZZ, code 200): shown as refused / no data in Watchlist, Trade/Order Ticket, and Peek — never waiting.
        #expect(store.market.quote(seeded.refusedContract).error != nil)
        #expect(store.refusal(ofSymbol: "ZZZZ") != nil)
        #expect(store.priceReason(for: seeded.refusedContract) != nil)
        #expect(store.reasonForNoPrice(of: seeded.refusedContract) != nil)
        let watchlist = await store.watchlistViewModel()
        let refusedRow = try #require(watchlist.rows.first { $0.symbol == "ZZZZ" })
        #expect(refusedRow.refusalText != nil)

        // 2. Refused book (NVDA, code 354): shown as no data / refusal in Trade Detail, Order Ticket, and Peek — never "Loading the order book…".
        let bookReading = store.market.book(seeded.nvdaContract)
        #expect(!bookReading.isWaiting, "Refused book in gap must not remain .waiting")
        #expect(bookReading.error != nil || bookReading.value?.note != nil)

        await store.selectSymbol("NVDA", page: .trade)
        let detailVM = store.tradeDetailViewModelImmediate(box: ChartBox(x: 0, y: 0, width: 900, height: 312))
        #expect(detailVM.book.isUnavailable)
        #expect(detailVM.book.unavailableMessage != store.localizer.string("detail.book.loading"))
        #expect(detailVM.book.unavailableMessage?.isEmpty == false)

        // 3. Refused prints / Time & Sales (NVDA, code 10189): shown as refusal in Trade Detail and Peek — never "Loading the trades…".
        let tradesReading = store.market.trades(seeded.nvdaContract)
        #expect(tradesReading.error != nil, "Refused prints in gap must be .refused, not .waiting")
        #expect(!tradesReading.isWaiting)
        #expect(detailVM.tape.isUnavailable)
        #expect(detailVM.tape.unavailableMessage != store.localizer.string("detail.tape.loading"))
        #expect(detailVM.tape.unavailableMessage?.isEmpty == false)

        // 4. Trade Chart header and Peek on refused quote, book, and prints: show refusal/no data, never waiting.
        await store.selectSymbol("ZZZZ", page: .trade)
        let refusedChart = store.tradeChartViewModelImmediate(box: ChartBox(x: 0, y: 0, width: 860, height: 500))
        #expect(refusedChart.quoteHeader.frozenText != nil)
        #expect(refusedChart.quoteHeader.frozenTooltip != nil)
        let peekData = PeekMarketData(
            needs: [.quote(seeded.refusedContract), .book(seeded.nvdaContract), .trades(seeded.nvdaContract)],
            hub: store.market,
            replayDate: nil,
            staleAsOf: [:]
        )
        #expect(store.peekPriceReasons(of: peekData)["ZZZZ"] != nil)
        #expect(!peekData.book("NVDA").isWaiting)
        #expect(peekData.trades("NVDA").error != nil)

        await store.shutdown()
        await listener.end()
        await gateway.shutDown()
    }

    @Test("Part 1b natural probe (NO gate, NO delay): measure real path over loopback MockGateway across 10 runs")
    func realPathNaturalUngatedProbe() async throws {
        let totalRuns = 10
        var runsLosingQuotes = 0
        var runsLosingStrip = 0
        var runsLosingPositions = 0
        var runsLosingChart = 0
        var runsLosingBook = 0
        var runsLosingGreeks = 0
        var runsLosingRefused = 0
        var gapMsList: [Double] = []

        for run in 1...totalRuns {
            let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a177-natural-\(run)")
            defer { try? FileManager.default.removeItem(at: root) }

            let scenario = Self.makeWeekendScenario()
            let clock = SampleDayClock(startDate: scenario.moment)
            let seeded = try await Self.seedFolderLikePriorRun(root: root, scenario: scenario, clock: clock)

            let timing: MockGateway.Timing = run <= 5 ? .immediate : .recorded
            let gateway = MockGateway(scenario, clock: clock, timing: timing, limits: .none)
            let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
            let (store, broker) = try Self.makeWeekendStore(root: root, port: listener.port, clock: clock)

            let spy = EventSpy()
            let spyStream = broker.events()
            let spyTask = Task {
                for await event in spyStream {
                    await spy.record(event, at: ContinuousClock.now)
                }
            }

            // Record exact instant takeOverConnection() calls broker.eventFeed(), WITHOUT blocking.
            let listenedInstant = Mutex<ContinuousClock.Instant?>(nil)
            store.beforeListeningHook = {
                listenedInstant.withLock { $0 = ContinuousClock.now }
            }

            await store.open()
            store.market.setNeeds([.book(seeded.nvdaContract)], for: .tradeBook)
            await store.market.linesAnswered()

            await store.connect()
            await store.flushBrokerEvents()
            await store.market.settled()

            let firstAt = await spy.firstMarketEventAt
            let listenAt = listenedInstant.withLock { $0 }
            var gapMs: Double?
            if let firstAt, let listenAt {
                let dur = firstAt.duration(to: listenAt)
                gapMs = Double(dur.components.seconds) * 1_000.0 + Double(dur.components.attoseconds) / 1e15
                if let gapMs { gapMsList.append(gapMs) }
            }

            let watchlist = await store.watchlistViewModel()
            let portfolio = store.portfolioViewModelImmediate()
            let strip = store.marketStrip
            let chart = store.tradeChartViewModelImmediate(box: ChartBox(x: 0, y: 0, width: 860, height: 500))

            let wlMissing = watchlist.rows.filter { $0.symbol != "ZZZZ" }.filter { row in
                let t = row.cells.first { $0.id == .last }?.text ?? ""
                return t.isEmpty || t == "\u{2014}"
            }.map(\.symbol)
            let posMissing = portfolio.positionsTab.rows.filter { $0.kind == .position }.filter { row in
                let t = row.cells.first { $0.columnKey == "last" }?.text ?? ""
                return t.isEmpty || t == "\u{2014}"
            }.map(\.underlyingSymbol)
            let stripMissing = strip.items.filter { $0.lastPrice == nil }.map(\.baseSymbol)
            let chartLost = chart.quoteHeader.lastText.isEmpty || chart.quoteHeader.lastText == "\u{2014}"
            let bookLost = store.market.book(seeded.nvdaContract).value?.bids.isEmpty != false
            let greeksLost = store.market.greeks(seeded.optionContract).value == nil
            let refusedLost = store.market.quoteRefusal(contractId: seeded.refusedContract.id) == nil

            if !wlMissing.isEmpty { runsLosingQuotes += 1 }
            if !stripMissing.isEmpty { runsLosingStrip += 1 }
            if !posMissing.isEmpty { runsLosingPositions += 1 }
            if chartLost { runsLosingChart += 1 }
            if bookLost { runsLosingBook += 1 }
            if greeksLost { runsLosingGreeks += 1 }
            if refusedLost { runsLosingRefused += 1 }

            let spySnap = await spy.snapshot()
            print("A177 NATURAL run=\(run) timing=\(run <= 5 ? "immediate" : "recorded") gapMs=\(gapMs.map { String(format: "%.1f", $0) } ?? "nil") wlMissing=\(wlMissing) posMissing=\(posMissing) stripMissing=\(stripMissing) chartLost=\(chartLost) bookLost=\(bookLost) greeksLost=\(greeksLost) refusedLost=\(refusedLost) spy=(q:\(spySnap.quotedContractIds.count),b:\(spySnap.bookContractIds.count),g:\(spySnap.greeksContractIds.count),r:\(spySnap.refusedQuoteIds.count))")

            spyTask.cancel()
            await store.shutdown()
            await listener.end()
            await gateway.shutDown()
        }

        let sorted = gapMsList.sorted()
        let minGap = sorted.first ?? 0
        let medGap = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
        let maxGap = sorted.last ?? 0
        print("A177 NATURAL SUMMARY: wlLost=\(runsLosingQuotes)/\(totalRuns) posLost=\(runsLosingPositions)/\(totalRuns) stripLost=\(runsLosingStrip)/\(totalRuns) chartLost=\(runsLosingChart)/\(totalRuns) bookLost=\(runsLosingBook)/\(totalRuns) greeksLost=\(runsLosingGreeks)/\(totalRuns) refusedLost=\(runsLosingRefused)/\(totalRuns) gapMs=(min:\(String(format: "%.2f", minGap)),med:\(String(format: "%.2f", medGap)),max:\(String(format: "%.2f", maxGap)))")
    }
}
