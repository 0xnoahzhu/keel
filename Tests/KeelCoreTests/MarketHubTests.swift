import Foundation
import Testing
@testable import KeelDomain
import KeelTestSupport
@testable import KeelStorage
@testable import KeelCore

@Suite("KeelCore T27 — MarketHub, Declarative Needs, Depth/Trade Limits, Outages, Disk Facts, Series Paging, and OtherMarketBroker")
struct MarketHubTests {

    @MainActor
    private func makeHarness(
        now: Date = OtherMarketBroker.referenceNow,
        mode: OtherMarketBroker.Mode = .normal,
        rootURL existingRoot: URL? = nil,
        configuration: MarketHubConfiguration = MarketHubConfiguration(),
        connectOnStart: Bool = true
    ) async throws -> (
        clock: TestClock,
        broker: OtherMarketBroker,
        disk: DiskStore,
        hub: MarketHub,
        rootURL: URL
    ) {
        let clock = TestClock(now: now)
        let broker = OtherMarketBroker(clock: clock, mode: mode)
        let rootURL = try existingRoot ?? DiskStore.makeTemporaryRootDirectory(prefix: "keel-market-hub")
        let disk = try DiskStore(rootDirectory: rootURL)
        if connectOnStart {
            try await broker.connect()
        }
        let hub = MarketHub(
            broker: broker,
            clock: clock,
            diskStore: disk,
            configuration: configuration
        )
        await hub.start()
        return (clock, broker, disk, hub, rootURL)
    }

    @Test("A question in its pause is not on its way: settled() returns on a clock that stands still, and waits when the pause is over", .timeLimit(.minutes(1)))
    @MainActor
    func settledDoesNotWaitForAPause() async throws {
        let (clock, _, _, hub, rootURL) = try await makeHarness(configuration: .ofTheApp)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let (first, second) = (OtherMarketBroker.contract(for: "ZZTA"), OtherMarketBroker.contract(for: "QRNX"))

        hub.setNeeds([.bars(first, interval: .minute5, extendedHours: false, live: true, count: 20)], for: .tradeChart)
        await hub.settled()
        #expect(hub.bars(first, interval: .minute5, live: true).isReady)

        hub.setNeeds([.bars(second, interval: .minute5, extendedHours: false, live: true, count: 20)], for: .tradeChart)
        await hub.settled()
        #expect(hub.bars(second, interval: .minute5, live: true).isWaiting)
        clock.advance(by: .milliseconds(400))
        await hub.settled()
        #expect(hub.bars(second, interval: .minute5, live: true).isReady)
        await hub.stop()
    }

    // MARK: - 1. Shared Needs Across Surfaces & 3-Second Release Grace

    @Test("Two surfaces needing the same market data ask the broker once, hold 3 seconds on release, and ask nothing again if re-needed within 3 seconds")
    @MainActor
    func sharedNeedsDeduplicationAndThreeSecondGraceWindow() async throws {
        let (clock, broker, _, hub, rootURL) = try await makeHarness()
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let zztaRich = OtherMarketBroker.contract(for: "ZZTA")
        let zztaBare = try Contract.stock("ZZTA")
        let qrnx = OtherMarketBroker.contract(for: "QRNX")

        // Pure readers never wait and start nothing when no surface has declared a need.
        #expect(hub.quote(zztaRich) == .waiting)
        #expect(hub.book(zztaRich) == .waiting)
        #expect(hub.bars(zztaRich, interval: .minute5, live: true) == .waiting)
        #expect((await broker.counts()).subscribeQuotes == 0)
        #expect((await broker.counts()).subscribeDepth == 0)
        #expect((await broker.counts()).bars == 0)

        // Surface 1 and Surface 2 declare overlapping needs (even using bare vs enriched Contract with the same Contract.id).
        hub.setNeeds(
            [
                .facts("ZZTA"),
                .quote(zztaBare),
                .book(zztaBare),
                .trades(zztaBare),
                .bars(zztaBare, interval: .minute5, extendedHours: false, live: true, count: 20),
                .volumeByPrice(zztaBare),
                .pastSessions(zztaBare, lastDays: 10),
                .volatility(zztaBare, kind: .implied, lastDays: 30),
                .expirations("ZZTA"),
                .chain("ZZTA", expiry: "20270618"),
                .headlines("ZZTA"),
                .scan("MOST_ACTIVE")
            ],
            for: .tradeChart
        )
        hub.setNeeds(
            [
                .facts("ZZTA"),
                .quote(zztaRich),
                .alertQuote(zztaRich),
                .book(zztaRich),
                .trades(zztaRich),
                .bars(zztaRich, interval: .minute5, extendedHours: false, live: true, count: 20),
                .volumeByPrice(zztaRich),
                .pastSessions(zztaRich, lastDays: 10),
                .volatility(zztaRich, kind: .implied, lastDays: 30),
                .expirations("ZZTA"),
                .chain("ZZTA", expiry: "20270618"),
                .headlines("ZZTA"),
                .scan("MOST_ACTIVE")
            ],
            for: .peek
        )
        await hub.settled()

        let c1 = await broker.counts()
        #expect(c1.contractMetadata == 1)
        #expect(c1.subscribeQuotes == 1)
        #expect(c1.subscribeQuotesForeground == 1)
        #expect(c1.subscribeDepth == 1)
        #expect(c1.subscribeTimeAndSales == 1)
        #expect(c1.bars == 1)
        #expect(c1.volumeProfile == 1)
        #expect(c1.tradingSchedule == 1)
        #expect(c1.volatilitySeries == 1)
        #expect(c1.optionExpirations == 1)
        #expect(c1.optionChain == 1)
        #expect(c1.headlines == 1)
        #expect(c1.runScanner == 1)

        #expect(hub.quote(zztaRich).value?.last == 7.34)
        #expect(hub.facts("ZZTA").value?.contract.name == "Zeta Turbine Corp")
        #expect(hub.contract("ZZTA").value?.conId == 910_001)
        #expect(hub.book(zztaRich).isReady)
        #expect(hub.trades(zztaRich).isReady)
        #expect(hub.bars(zztaRich, interval: .minute5, live: true).value?.count == 20)
        #expect(hub.volumeByPrice(zztaRich).isReady)
        #expect(hub.pastSessions(zztaRich).value?.count == 10)
        #expect(hub.volatility(zztaRich, kind: .implied).value?.count == 30)
        #expect(hub.expirations("ZZTA").value?.count == 3)
        #expect(hub.chain("ZZTA", expiry: "20270618").isReady)
        #expect(hub.headlines("ZZTA").value?.first?.relatedSymbols == ["ZZTA"])
        #expect(hub.scan("MOST_ACTIVE").isReady)

        // Releasing one surface while the other still needs the data releases nothing even after 5 seconds.
        hub.release(.peek)
        clock.advance(seconds: 5.0)
        await hub.settled()
        let cAfterOneRelease = await broker.counts()
        #expect(cAfterOneRelease.unsubscribeQuotes == 0)
        #expect(cAfterOneRelease.unsubscribeDepth == 0)
        #expect(cAfterOneRelease.unsubscribeTimeAndSales == 0)
        #expect(cAfterOneRelease.stopLiveBars == 0)

        // Releasing the last surface and coming back within 2.0 s (< 3.0 s) neither unsubscribes nor re-asks!
        hub.release(.tradeChart)
        clock.advance(seconds: 2.0)
        await hub.settled()
        #expect((await broker.counts()).unsubscribeQuotes == 0)

        hub.setNeeds(
            [
                .quote(zztaRich),
                .book(zztaRich),
                .trades(zztaRich),
                .bars(zztaRich, interval: .minute5, extendedHours: false, live: true, count: 20)
            ],
            for: .orderWindow
        )
        clock.advance(seconds: 2.5)
        await hub.settled()

        let cRescued = await broker.counts()
        #expect(cRescued.subscribeQuotes == 1)
        #expect(cRescued.unsubscribeQuotes == 0)
        #expect(cRescued.subscribeDepth == 1)
        #expect(cRescued.unsubscribeDepth == 0)
        #expect(cRescued.subscribeTimeAndSales == 1)
        #expect(cRescued.unsubscribeTimeAndSales == 0)
        #expect(cRescued.bars == 1)
        #expect(cRescued.stopLiveBars == 0)

        // Alert-only quote role upgrades to foreground when a UI surface requests the same contract.
        hub.setNeeds([.alertQuote(qrnx)], for: .alerts)
        await hub.settled()
        #expect((await broker.activeQuoteRoles())[qrnx.id] == .alert)
        hub.setNeeds([.quote(qrnx)], for: .watchlist)
        await hub.settled()
        #expect((await broker.activeQuoteRoles())[qrnx.id] == .foreground)
        hub.release(.alerts)
        hub.release(.watchlist)

        // Now release `.orderWindow` and advance the full 3.0 seconds: everything is given back to the broker.
        hub.release(.orderWindow)
        clock.advance(seconds: 2.9)
        await hub.settled()
        #expect((await broker.counts()).unsubscribeQuotes == 0)

        clock.advance(seconds: 0.2)
        await hub.settled()
        #expect(await broker.activeQuoteContractIds().isEmpty)
        #expect(await broker.activeDepthContractIds().isEmpty)
        // A running series costs no question while it stays: five minutes (`A100`), looked at below.
        #expect(await broker.activeLiveBarSeriesKeys().count == 1)
        // The trades stay for 15 seconds: IBKR takes the question for them once in that time (G08).
        #expect(await broker.activeTimeAndSalesContractIds().count == 1)
        clock.advance(seconds: 12)
        await hub.settled()
        #expect(await broker.activeTimeAndSalesContractIds().isEmpty)

        await hub.stop()
    }

    // MARK: - 2. Fourth Order Book, First-Rows Cancel Rule, and Sixth Trade Stream

    @Test("At most 3 books and 5 trade streams stay open; the 4th book evicts the oldest with reason and defers cancel until first rows arrive")
    @MainActor
    func fourthBookEvictionFirstRowsGateAndSixthTradesLimit() async throws {
        let (clock, broker, _, hub, rootURL) = try await makeHarness()
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let c1 = OtherMarketBroker.contract(for: "ZZTA")
        let c2 = OtherMarketBroker.contract(for: "QRNX")
        let c3 = OtherMarketBroker.contract(for: "VLTX")
        let c4 = OtherMarketBroker.contract(for: "KLYR")
        let c5 = OtherMarketBroker.contract(for: "BRMX")
        let c6 = OtherMarketBroker.contract(for: "ZNTH")

        // Open 3 order books in sequence across 3 surfaces.
        hub.setNeeds([.book(c1)], for: MarketSurface("book-1"))
        hub.setNeeds([.book(c2)], for: MarketSurface("book-2"))
        hub.setNeeds([.book(c3)], for: MarketSurface("book-3"))
        await hub.settled()

        #expect(hub.book(c1).isReady)
        #expect(hub.book(c2).isReady)
        #expect(hub.book(c3).isReady)
        #expect((await broker.activeDepthContractIds()).count == 3)

        // Asking for a 4th book gives the slot to the newest surface (`book-4`) and evicts the oldest (`c1`) with an explicit reason.
        hub.setNeeds([.book(c4)], for: MarketSurface("book-4"))
        await hub.settled()

        #expect(hub.book(c4).isReady)
        #expect(hub.book(c2).isReady)
        #expect(hub.book(c3).isReady)
        #expect((await broker.activeDepthContractIds()) == Set([c2.id, c3.id, c4.id]))

        if case .refused(let err) = hub.book(c1) {
            #expect(err == .gatewayError(code: MarketHub.bookLimitErrorCode, message: MarketHub.bookLimitRefusalMessage))
            #expect(err.description.contains("three order books"))
        } else {
            Issue.record("Expected oldest book c1 to report the 3-book limit refusal")
        }

        // Releasing `book-4` and advancing 3.0 s frees the slot and restores `c1` automatically because `book-1` still needs it.
        hub.release(MarketSurface("book-4"))
        clock.advance(seconds: 3.0)
        await hub.settled()
        #expect(hub.book(c1).isReady)
        #expect((await broker.activeDepthContractIds()) == Set([c1.id, c2.id, c3.id]))

        // Clean up books before testing IB's "cancel only after first rows arrive" depth rule.
        hub.release(MarketSurface("book-1"))
        hub.release(MarketSurface("book-2"))
        hub.release(MarketSurface("book-3"))
        clock.advance(seconds: 3.0)
        await hub.settled()
        #expect(await broker.activeDepthContractIds().isEmpty)

        // Suppress initial depth snapshot so `c5`'s book has NOT received its first rows yet.
        await broker.setSuppressInitialDepthSnapshot(true)
        let unsubBefore = (await broker.counts()).unsubscribeDepth

        hub.setNeeds([.book(c5)], for: .tradeBook)
        await hub.settled()
        #expect(hub.book(c5) == .waiting)
        #expect((await broker.activeDepthContractIds()) == Set([c5.id]))

        // Release `.tradeBook` and advance past 3.0 s BEFORE first rows arrive: IB ignores an early cancel, so hub must wait!
        hub.release(.tradeBook)
        clock.advance(seconds: 4.0)
        await hub.settled()
        #expect((await broker.counts()).unsubscribeDepth == unsubBefore)
        #expect((await broker.activeDepthContractIds()) == Set([c5.id]))

        // As soon as the first rows arrive, `MarketHub` immediately sends `unsubscribeDepth` and frees the slot!
        await broker.emitDepthSnapshot(for: c5)
        await hub.settled()
        #expect((await broker.counts()).unsubscribeDepth == unsubBefore + 1)
        #expect(await broker.activeDepthContractIds().isEmpty)

        // Also verify 4th-book eviction while all 3 existing books are STILL waiting for their first rows:
        // IB never sees > 3 concurrent depth subscriptions, and `c4` subscribes the instant `c1`'s first rows arrive.
        hub.setNeeds([.book(c1)], for: MarketSurface("slow-b1"))
        hub.setNeeds([.book(c2)], for: MarketSurface("slow-b2"))
        hub.setNeeds([.book(c3)], for: MarketSurface("slow-b3"))
        await hub.settled()
        #expect((await broker.activeDepthContractIds()).count == 3)

        hub.setNeeds([.book(c4)], for: MarketSurface("slow-b4"))
        await hub.settled()
        #expect(hub.book(c1).isRefused)
        #expect((await broker.activeDepthContractIds()) == Set([c1.id, c2.id, c3.id]))

        await broker.emitDepthSnapshot(for: c1)
        await hub.settled()
        #expect((await broker.activeDepthContractIds()) == Set([c2.id, c3.id, c4.id]))
        await broker.emitDepthSnapshot(for: c2)
        await broker.emitDepthSnapshot(for: c3)
        await broker.emitDepthSnapshot(for: c4)
        await hub.settled()
        #expect(hub.book(c4).isReady)
        #expect(hub.book(c1).isRefused)

        hub.release(MarketSurface("slow-b1"))
        hub.release(MarketSurface("slow-b2"))
        hub.release(MarketSurface("slow-b3"))
        hub.release(MarketSurface("slow-b4"))
        clock.advance(seconds: 3.0)
        await hub.settled()
        #expect(await broker.activeDepthContractIds().isEmpty)
        await broker.setSuppressInitialDepthSnapshot(false)

        // Notice 2152 annotates active order books without failing them.
        hub.setNeeds([.book(c1)], for: .tradeBook)
        await hub.settled()
        await broker.emitNotice(code: 2_152, message: "Book: IEX only. NASDAQ and ARCA need depth subscriptions.")
        await hub.settled()
        #expect(hub.lastDepthSubscriptionNotice == "Book: IEX only. NASDAQ and ARCA need depth subscriptions.")
        #expect(hub.book(c1).value?.note == "Book: IEX only. NASDAQ and ARCA need depth subscriptions.")
        hub.release(.tradeBook)
        clock.advance(seconds: 3.0)
        await hub.settled()

        // Open 5 streams of trades, then a 6th: the 6th wins and the oldest (`c1`) loses its slot with explicit reason.
        let tradeContracts = [c1, c2, c3, c4, c5]
        for (idx, contract) in tradeContracts.enumerated() {
            hub.setNeeds([.trades(contract)], for: MarketSurface("trades-\(idx + 1)"))
        }
        await hub.settled()
        #expect((await broker.activeTimeAndSalesContractIds()).count == 5)
        #expect(hub.trades(c1).isReady)

        hub.setNeeds([.trades(c6)], for: MarketSurface("trades-6"))
        await hub.settled()
        #expect((await broker.activeTimeAndSalesContractIds()).count == 5)
        #expect(hub.trades(c6).isReady)
        if case .refused(let err) = hub.trades(c1) {
            #expect(err == .gatewayError(code: MarketHub.tradesLimitErrorCode, message: MarketHub.tradesLimitRefusalMessage))
            #expect(err.description.contains("five streams of trades"))
        } else {
            Issue.record("Expected oldest trade stream c1 to report the 5-stream limit refusal")
        }

        await hub.stop()
    }

    // MARK: - 2b. Lines That Are Lost and Come Back (A34)

    @Test("A34: a book and a tape without a line say so until they have it again, and a surface that opens a waiting symbol asks for its line")
    @MainActor
    func linesThatComeAndGo() async throws {
        let (_, broker, _, hub, rootURL) = try await makeHarness()
        defer { try? FileManager.default.removeItem(at: rootURL) }
        let zzta = OtherMarketBroker.contract(for: "ZZTA")
        hub.setNeeds([.quote(zzta), .book(zzta), .trades(zzta)], for: .tradeChart)
        await hub.settled()
        #expect(hub.book(zzta).isReady && hub.trades(zzta).isReady)

        for line in MarketLineKind.allCases { await broker.emitLine(line, of: zzta, hasLine: false) }
        await hub.settled()
        #expect(hub.contractIdsWithoutLine[.quote] == [zzta.id])
        #expect(hub.book(zzta).error == .gatewayError(code: 309, message: "IB gives three order books at a time."))
        #expect(hub.trades(zzta).error == .gatewayError(code: 10_190, message: "IB gives five streams of trades at a time."))
        // Another need of the same surface changes nothing about it.
        hub.setNeeds([.quote(zzta), .book(zzta), .trades(zzta), .headlines("ZZTA")], for: .tradeChart)
        await hub.settled()
        #expect(hub.book(zzta).error != nil && hub.trades(zzta).error != nil)

        let before = await broker.counts()
        hub.setNeeds([.quote(zzta)], for: .watchlist)
        await hub.settled()
        let after = await broker.counts()
        #expect(after.subscribeQuotes == before.subscribeQuotes + 1)
        #expect(after.unsubscribeQuotes == before.unsubscribeQuotes + 1, "The reader that asked leaves again: one in the app is one there.")

        await broker.emitLine(.book, of: zzta, hasLine: true)
        await broker.emitLine(.trades, of: zzta, hasLine: true)
        await broker.emitLine(.quote, of: zzta, hasLine: true)
        await hub.settled()
        let waiting = hub.contractIdsWithoutLine.values.reduce(0) { $0 + $1.count }
        #expect(waiting == 0)
        #expect(hub.book(zzta).error == nil && hub.trades(zzta).error == nil)
        await hub.stop()
    }

    // MARK: - 3. Outage Survival & Automatic Re-Subscription After Reconnect

    @Test("After a lost connection, prior values remain readable with their original asOf timestamp and active needs are asked again on reconnect")
    @MainActor
    func outagePreservesPriorReadingsWithTimestampAndReasksOnReconnect() async throws {
        let t0 = OtherMarketBroker.referenceNow
        let (clock, broker, _, hub, rootURL) = try await makeHarness(now: t0)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let zzta = OtherMarketBroker.contract(for: "ZZTA")
        let qrnx = OtherMarketBroker.contract(for: "QRNX")

        hub.setNeeds(
            [
                .facts("ZZTA"),
                .quote(zzta),
                .book(zzta),
                .trades(zzta),
                .bars(qrnx, interval: .minute5, extendedHours: false, live: true, count: 12),
                .headlines("ZZTA"),
                .scan("TOP_PERC_GAIN")
            ],
            for: .tradeChart
        )
        await hub.settled()

        #expect(hub.quote(zzta).asOf == t0)
        #expect(hub.quote(zzta).value?.last == 7.34)
        #expect(hub.quote(zzta).value?.feedKind == .live)
        #expect(hub.bars(qrnx, interval: .minute5, live: true).asOf == t0)
        #expect(hub.book(zzta).asOf == t0)

        let countsBeforeOutage = await broker.counts()
        #expect(countsBeforeOutage.contractMetadata == 1)
        #expect(countsBeforeOutage.subscribeQuotes == 1)
        #expect(countsBeforeOutage.subscribeDepth == 1)
        #expect(countsBeforeOutage.subscribeTimeAndSales == 1)
        #expect(countsBeforeOutage.bars == 1)
        #expect(countsBeforeOutage.headlines == 1)
        #expect(countsBeforeOutage.runScanner == 1)

        // Drop connection 45 seconds later: everything already received stays readable with `asOf == t0` (quote marked frozen).
        clock.advance(seconds: 45.0)
        await broker.setConnectionUp(false)
        await hub.settled()

        #expect(hub.quote(zzta).value?.last == 7.34)
        #expect(hub.quote(zzta).value?.feedKind == .frozen)
        #expect(hub.quote(zzta).asOf == t0)
        #expect(hub.book(zzta).isReady)
        #expect(hub.book(zzta).asOf == t0)
        #expect(hub.trades(zzta).isReady)
        #expect(hub.trades(zzta).asOf == t0)
        #expect(hub.bars(qrnx, interval: .minute5, live: true).value?.count == 12)
        #expect(hub.bars(qrnx, interval: .minute5, live: true).asOf == t0)
        #expect(hub.headlines("ZZTA").asOf == t0)
        #expect(hub.scan("TOP_PERC_GAIN").asOf == t0)

        // Restore connection 30 seconds later on a slow broker so we can observe old `t0` data STILL readable while re-requests are in flight!
        clock.advance(seconds: 30.0)
        let tReconnect = clock.now
        let sleepersBeforeReconnect = clock.pendingSleeperCount
        await broker.setMode(.slow(.seconds(2)))
        await broker.stepTick()
        await broker.setConnectionUp(true)

        // Wait deterministically until all 6 re-requested operations are parked inside the slow broker's 2 s delay. The seventh is the
        // hub itself, which waits for a while without another outage (`A100`).
        await clock.waitForSleepers(atLeast: sleepersBeforeReconnect + 7)

        // Before the 2-second slow response arrives, the pre-outage `t0` reading is STILL readable (never blanked to `.waiting`).
        #expect(hub.quote(zzta).value?.last == 7.34)
        #expect(hub.quote(zzta).asOf == t0)
        #expect(hub.bars(qrnx, interval: .minute5, live: true).asOf == t0)

        // Advance the 2-second slow broker response and wait for `settled()`.
        clock.advance(seconds: 2.0)
        await hub.settled()
        let tDelivered = clock.now
        #expect(tDelivered > tReconnect)

        let countsAfterReconnect = await broker.counts()
        // Facts were already fetched on today's trade date, so `contractMetadata` stays 1 while live streams and queries were re-asked!
        #expect(countsAfterReconnect.contractMetadata == 1)
        // The broker keeps the readers over an outage (`KeelBroker`): asked twice, each of them would count twice there.
        #expect(countsAfterReconnect.subscribeQuotes == 1)
        #expect(countsAfterReconnect.subscribeDepth == 1)
        #expect(countsAfterReconnect.subscribeTimeAndSales == 1)
        #expect(countsAfterReconnect.bars == 2)
        #expect(countsAfterReconnect.headlines == 2)
        #expect(countsAfterReconnect.runScanner == 2)

        #expect(hub.quote(zzta).value?.last == 7.40)
        #expect(hub.quote(zzta).value?.feedKind == .live)
        #expect(hub.quote(zzta).asOf == tDelivered)
        #expect(hub.bars(qrnx, interval: .minute5, live: true).asOf == tDelivered)

        await hub.stop()
    }

    // MARK: - 4. Late Answers Never Overwrite Newer Requests

    @Test("A late answer for a request that has been asked again since never overwrites the newer reading")
    @MainActor
    func lateAnswerNeverReplacesNewerOne() async throws {
        let (clock, broker, _, hub, rootURL) = try await makeHarness()
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let qrnx = OtherMarketBroker.contract(for: "QRNX")

        // Arm manual interception for the first `bars` request (`gen 1`), then declare the need.
        let interceptTask = Task { await broker.interceptNextBarsCall() }
        await Task.yield()

        hub.setNeeds([.bars(qrnx, interval: .minute5, extendedHours: false, live: false, count: 5)], for: .tradeChart)
        let firstReply = await interceptTask.value
        #expect(hub.bars(qrnx, interval: .minute5, live: false) == .waiting)

        // Simulate a brief outage & reconnect while Request #1 is still stuck in flight: Request #2 (`gen 2`) goes out and answers at stepped price!
        clock.advance(seconds: 10.0)
        await broker.setConnectionUp(false)
        await hub.settled()
        await broker.stepTick()
        clock.advance(seconds: 5.0)
        await broker.setConnectionUp(true)
        await hub.settled()

        let newerBars = try #require(hub.bars(qrnx, interval: .minute5, live: false).value)
        let newerClose = try #require(newerBars.last?.close)
        #expect(newerClose > 3_040.0)
        let newerAsOf = try #require(hub.bars(qrnx, interval: .minute5, live: false).asOf)

        // Now deliver a stale bar array (`close = 1_111.11`) to Request #1's held continuation!
        let staleBar = Bar(
            timestamp: OtherMarketBroker.referenceNow,
            open: 1_111.11,
            high: 1_111.11,
            low: 1_111.11,
            close: 1_111.11,
            volume: 10,
            interval: .minute5
        )
        firstReply.deliver([staleBar])
        await hub.settled()

        // The stale late answer MUST NOT replace Request #2's newer bars!
        #expect(hub.bars(qrnx, interval: .minute5, live: false).value == newerBars)
        #expect(hub.bars(qrnx, interval: .minute5, live: false).asOf == newerAsOf)

        await hub.stop()
    }

    // MARK: - 5. Silent and Refusing Brokers

    @Test("Silent broker returns waiting with zero fabricated numbers, and refusing broker surfaces exact BrokerError")
    @MainActor
    func silentBrokerGivesWaitingAndRefusingBrokerReportsReason() async throws {
        let (_, silentBroker, _, silentHub, rootURL1) = try await makeHarness(mode: .silent)
        defer { try? FileManager.default.removeItem(at: rootURL1) }

        let zzta = OtherMarketBroker.contract(for: "ZZTA")
        silentHub.setNeeds(
            [
                .facts("ZZTA"),
                .quote(zzta),
                .book(zzta),
                .trades(zzta),
                .bars(zzta, interval: .minute5),
                .volumeByPrice(zzta),
                .pastSessions(zzta),
                .volatility(zzta),
                .expirations("ZZTA"),
                .chain("ZZTA", expiry: "20270618"),
                .headlines("ZZTA"),
                .scan("MOST_ACTIVE")
            ],
            for: .tradeChart
        )
        // Yield so all requests dispatch into `silentBroker`, then read synchronously: every single reading is `.waiting` with no number.
        for _ in 0..<6 { await Task.yield() }

        #expect(silentHub.facts("ZZTA") == .waiting)
        #expect(silentHub.contract("ZZYZX") == .waiting)
        #expect(silentHub.quote(zzta) == .waiting)
        #expect(silentHub.quote(zzta).value == nil)
        #expect(silentHub.book(zzta) == .waiting)
        #expect(silentHub.trades(zzta) == .waiting)
        #expect(silentHub.bars(zzta, interval: .minute5) == .waiting)
        #expect(silentHub.volumeByPrice(zzta) == .waiting)
        #expect(silentHub.pastSessions(zzta) == .waiting)
        #expect(silentHub.volatility(zzta) == .waiting)
        #expect(silentHub.expirations("ZZTA") == .waiting)
        #expect(silentHub.chain("ZZTA", expiry: "20270618") == .waiting)
        #expect(silentHub.headlines("ZZTA") == .waiting)
        #expect(silentHub.scan("MOST_ACTIVE") == .waiting)
        #expect((await silentBroker.counts()).subscribeQuotes == 1)

        await silentHub.stop()

        // Refusing broker reports `.refused(BrokerError)` with the Gateway's sentence.
        let expectedError = BrokerError.gatewayError(code: 354, message: "Requested market data is not subscribed.")
        let (_, _, _, refusingHub, rootURL2) = try await makeHarness(mode: .refusing(expectedError))
        defer { try? FileManager.default.removeItem(at: rootURL2) }

        refusingHub.setNeeds(
            [
                .facts("ZZTA"),
                .bars(zzta, interval: .minute5),
                .chain("ZZTA", expiry: "20270618"),
                .headlines("ZZTA"),
                .scan("MOST_ACTIVE")
            ],
            for: .tradeChart
        )
        await refusingHub.settled()

        #expect(refusingHub.facts("ZZTA") == .refused(expectedError))
        #expect(refusingHub.bars(zzta, interval: .minute5) == .refused(expectedError))
        #expect(refusingHub.chain("ZZTA", expiry: "20270618") == .refused(expectedError))
        #expect(refusingHub.headlines("ZZTA") == .refused(expectedError))
        #expect(refusingHub.scan("MOST_ACTIVE") == .refused(expectedError))

        await refusingHub.stop()
    }

    // MARK: - 6. Disk-Cached Symbol Facts Across Restarts & Once-Per-Trade-Date Refresh

    @Test("Symbol facts persist in contracts.json and market-rules.json, load on next start without asking the broker, and refresh on the next trade date")
    @MainActor
    func symbolFactsPersistToDiskAcrossStartsAndRefreshOnNewTradeDate() async throws {
        let tStart = OtherMarketBroker.referenceNow
        let (clock1, broker1, disk1, hub1, rootURL) = try await makeHarness(now: tStart)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        hub1.setNeeds([.facts("ZZTA"), .facts("QRNX")], for: .tradeFacts)
        await hub1.settled()

        #expect((await broker1.counts()).contractMetadata == 2)
        #expect(hub1.facts("ZZTA").value?.contract.conId == 910_001)
        #expect(hub1.facts("ZZTA").value?.priceIncrementRule.ruleId == 901)
        #expect(hub1.facts("QRNX").value?.contract.conId == 910_002)
        #expect(hub1.facts("QRNX").value?.priceIncrementRule.ruleId == 902)

        // Verify `contracts.json` and `market-rules.json` exist on disk inside `DiskStore`.
        #expect(FileManager.default.fileExists(atPath: disk1.contractsCacheFileURL.path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: disk1.marketRulesCacheFileURL.path(percentEncoded: false)))

        // Releasing and re-needing later on the same trade date asks 0 additional times.
        hub1.release(.tradeFacts)
        clock1.advance(seconds: 60.0)
        hub1.setNeeds([.facts("ZZTA")], for: .tradeFacts)
        await hub1.settled()
        #expect((await broker1.counts()).contractMetadata == 2)
        await hub1.stop()

        // Start a brand-new `MarketHub` on the SAME `rootURL` later on the same trade date (`2:15 PM ET`, May 18 2027).
        let sameDayAfternoon = OtherMarketBroker.referenceTradeDate.easternDate(hour: 14, minute: 15)
        let (clock2, broker2, _, hub2, _) = try await makeHarness(now: sameDayAfternoon, rootURL: rootURL)

        // Immediately after `start()`, BEFORE any surface even sets needs, facts and contracts are ready from disk!
        #expect(hub2.contract("ZZTA").value?.conId == 910_001)
        #expect(hub2.contract("ZZTA").value?.name == "Zeta Turbine Corp")
        #expect(hub2.facts("ZZTA").value?.priceIncrementRule.ruleId == 901)
        #expect(hub2.facts("ZZTA").asOf == tStart)

        // Setting `.facts("ZZTA")` and `.facts("QRNX")` on the same trade date asks `broker2` ZERO times!
        hub2.setNeeds([.facts("ZZTA"), .facts("QRNX")], for: .tradeFacts)
        await hub2.settled()
        #expect((await broker2.counts()).contractMetadata == 0)

        // Advance `clock2` past the 8:00 PM ET trade-date roll (`8:05 PM ET`, May 18 -> Wednesday May 19 trade date).
        let nextTradeDateMoment = OtherMarketBroker.referenceTradeDate.easternDate(hour: 20, minute: 5)
        clock2.setNow(nextTradeDateMoment)
        hub2.release(.tradeFacts)
        hub2.setNeeds([.facts("ZZTA")], for: .tradeFacts)
        await hub2.settled()

        #expect((await broker2.counts()).contractMetadata == 1)
        #expect(hub2.facts("ZZTA").asOf == nextTradeDateMoment)

        await hub2.stop()
    }

    // MARK: - 7. Gap-Free Bar Paging (`loadOlder`), Live Movement, Retention Caps, Search Throttling, and `settled()`

    @Test("loadOlder joins pages with no gap or double bar; liveBarUpdated, quote-following series, option Greeks, 60-series/500-trade caps, search throttling, and KeelStore wiring work end to end")
    @MainActor
    func barPagingLiveMovementRetentionCapsSearchAndStoreWiring() async throws {
        let (clock, broker, _, hub, rootURL) = try await makeHarness()
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let zzta = OtherMarketBroker.contract(for: "ZZTA")
        let qrnx = OtherMarketBroker.contract(for: "QRNX")
        let zztaCall = try Contract.option(underlying: "ZZTA", expiry: "20270618", strike: 7.5, right: .call, conId: 950_001)

        // 1. Paging back (`loadOlder`) joins strictly contiguous 5-minute bars with zero gaps and zero duplicates.
        let pagedKey = MarketBarSeriesKey(contract: zzta, interval: .minute5, extendedHours: false, isLive: true)
        hub.setNeeds([.bars(pagedKey, count: 10)], for: .tradeChart)
        await hub.settled()

        let initialBars = try #require(hub.bars(pagedKey).value)
        #expect(initialBars.count == 10)

        hub.loadOlder(pagedKey, count: 8)
        await hub.settled()
        let afterFirstPage = try #require(hub.bars(pagedKey).value)
        #expect(afterFirstPage.count == 18)

        hub.loadOlder(pagedKey, count: 8)
        await hub.settled()
        let afterSecondPage = try #require(hub.bars(pagedKey).value)
        #expect(afterSecondPage.count == 26)

        for idx in 1..<afterSecondPage.count {
            let delta = afterSecondPage[idx].timestamp.timeIntervalSince(afterSecondPage[idx - 1].timestamp)
            #expect(delta == 300.0, "Expected exact 300 s spacing with no gap and no duplicate bar at index \(idx)")
        }

        // 2. `liveBarUpdated` replaces matching last timestamp and appends newer timestamp;
        //    meanwhile a series WITHOUT a live stream (`isLive: false`) follows `quoteUpdated`!
        let nonLiveKey = MarketBarSeriesKey(contract: qrnx, interval: .minute5, extendedHours: false, isLive: false)
        hub.setNeeds([.bars(nonLiveKey, count: 6), .quote(qrnx)], for: .chartsGrid)
        await hub.settled()

        let lastLiveBar = try #require(hub.bars(pagedKey).value?.last)
        let replacedBar = Bar(
            timestamp: lastLiveBar.timestamp,
            open: lastLiveBar.open,
            high: 7.99,
            low: lastLiveBar.low,
            close: 7.88,
            volume: lastLiveBar.volume + 900,
            interval: .minute5
        )
        await broker.emitLiveBar(for: zzta, interval: .minute5, extendedHours: false, bar: replacedBar)
        await hub.settled()
        #expect(hub.bars(pagedKey).value?.count == 26)
        #expect(hub.bars(pagedKey).value?.last?.close == 7.88)

        let appendedBar = Bar(
            timestamp: lastLiveBar.timestamp.addingTimeInterval(300.0),
            open: 7.88,
            high: 8.05,
            low: 7.85,
            close: 8.02,
            volume: 2_100,
            interval: .minute5
        )
        await broker.emitLiveBar(for: zzta, interval: .minute5, extendedHours: false, bar: appendedBar)
        await hub.settled()
        #expect(hub.bars(pagedKey).value?.count == 27)
        #expect(hub.bars(pagedKey).value?.last?.close == 8.02)

        // Emit a quote for `QRNX` at `3,099.75`: the non-live series' last bar close and high follow the quote!
        await broker.emitQuote(for: qrnx, lastPrice: 3_099.75)
        await hub.settled()
        #expect(hub.bars(nonLiveKey).value?.last?.close == 3_099.75)
        #expect((hub.bars(nonLiveKey).value?.last?.high ?? 0) >= 3_099.75)

        // 3. Stock vs Option `Contract.id` isolation & `optionGreeksUpdated` propagation to `greeks`, `quote`, and `chain`.
        hub.setNeeds(
            [
                .quote(zzta),
                .quote(zztaCall),
                .chain("ZZTA", expiry: "20270618")
            ],
            for: .optionChain
        )
        await hub.settled()
        #expect(hub.quote(zzta).value?.last != hub.quote(zztaCall).value?.last)

        let updatedGreeks = OptionGreeks(
            impliedVolatility: 0.63,
            delta: 0.61,
            gamma: 0.08,
            theta: -0.04,
            vega: 0.12,
            optionPrice: 0.77,
            underlyingPrice: 7.45
        )
        await broker.emitOptionGreeks(for: zztaCall, greeks: updatedGreeks)
        await hub.settled()
        #expect(hub.greeks(zztaCall).value == updatedGreeks)
        #expect(hub.quote(zztaCall).value?.greeks == updatedGreeks)
        let row75 = hub.chain("ZZTA", expiry: "20270618").value?.rows.first { abs($0.strike - 7.5) < 1e-6 }
        #expect(row75?.call.delta == 0.61)
        #expect(row75?.call.impliedVolatility == 0.63)

        // 4. Retention caps: up to 60 unneeded bar series and last 500 trade prints per contract.
        hub.release(.tradeChart)
        hub.release(.chartsGrid)
        hub.release(.optionChain)
        for idx in 0..<68 {
            let day = TradeDate(year: 2027, month: 1, day: 4).addingCalendarDays(idx)
            let k = MarketBarSeriesKey(contract: zzta, interval: .minute15, extendedHours: false, isLive: false, tradeDate: day)
            hub.seriesStore.storeInitialBars(
                [Bar(timestamp: day.easternDate(hour: 10, minute: 0), open: 7, high: 7.2, low: 6.9, close: 7.1, volume: 100, interval: .minute15)],
                for: k,
                asOf: clock.now
            )
        }
        #expect(hub.seriesStore.unneededSeriesCount == 60)

        hub.setNeeds([.trades(zzta)], for: .tradeBook)
        await hub.settled()
        for idx in 1...540 {
            await broker.emitTradePrint(for: zzta, price: 7.00 + Double(idx) * 0.001, size: idx)
        }
        await hub.settled()
        let storedTrades = try #require(hub.trades(zzta).value)
        #expect(storedTrades.count == 500)
        #expect(storedTrades.first?.size == 540)
        #expect(storedTrades.last?.size == 41)

        // 5. Symbol search throttling (`1 question / second`, newest text wins) + `article(_:)` + `settled()` on slow broker.
        await broker.resetCounts()
        _ = hub.search("Z")
        clock.advance(seconds: 0.2)
        _ = hub.search("ZZ")
        clock.advance(seconds: 0.2)
        _ = hub.search("ZZT")
        clock.advance(seconds: 0.2)
        _ = hub.search("ZZTA")
        await hub.settled()

        // Only `"Z"` went out at `t = 0`; `"ZZ"` and `"ZZT"` were coalesced behind `"ZZTA"` waiting for the 1.0 s mark!
        #expect(await broker.recordedSearchQueries() == ["Z"])

        clock.advance(seconds: 0.5)
        await hub.settled()
        #expect(await broker.recordedSearchQueries() == ["Z", "ZZTA"])
        #expect(hub.search("ZZTA").value?.first?.symbol == "ZZTA")

        // Story fetch via `article(_:)` on a slow broker is tracked by `settled()`.
        let sleepersBeforeArticle = clock.pendingSleeperCount
        await broker.setMode(.slow(.seconds(1)))
        let initialArticleReading = hub.article(providerCode: "BRFG", articleId: "ART-701")
        #expect(initialArticleReading == .waiting)
        let settleTask = Task { @MainActor in
            await hub.settled()
        }
        await clock.waitForSleepers(atLeast: sleepersBeforeArticle + 1)
        clock.advance(seconds: 1.0)
        await settleTask.value
        #expect(hub.article(providerCode: "BRFG", articleId: "ART-701").value?.paragraphs.count == 2)

        await hub.stop()

        // 6. `KeelStore.market` integration: owns `market`, starts/stops it, forwards broker events, and notifies observers.
        let storeClock = TestClock(now: OtherMarketBroker.referenceNow)
        let storeBroker = OtherMarketBroker(clock: storeClock)
        let (store, storeRoot) = try await KeelStore.makeInMemoryTestStore(
            clock: storeClock,
            broker: storeBroker,
            seedCanonicalData: false
        )
        defer { try? FileManager.default.removeItem(at: storeRoot) }

        try await store.start()
        #expect(store.market.isStarted == true)

        var observerCalls = 0
        let obsId = store.addObserver {
            observerCalls += 1
        }

        store.market.setNeeds([.quote(zzta), .bars(zzta, interval: .minute5, live: false, count: 8)], for: .tradeChart)
        await store.market.settled()

        #expect(observerCalls > 0)
        #expect(store.market.quote(zzta).value?.last == 7.34)
        #expect(store.market.bars(zzta, interval: .minute5, live: false).value?.count == 8)

        let callsBeforeTick = observerCalls
        await storeBroker.stepTick()
        await store.market.settled()
        #expect(observerCalls > callsBeforeTick)
        #expect(store.market.quote(zzta).value?.last == 7.40)

        store.removeObserver(obsId)
        await store.shutdown()
        #expect(store.market.isStarted == false)
    }
}
