import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// `A128`: core tests for `PRF-fates-3`, `PRF-fates-4`/`PRF-chain-13`, `PRF-chain-2`, `PRF-chain-4`,
/// `PRF-fates-13`, `PRF-fates-14`, `PRF-chain-12`, `PRF-outage-3`, `PRF-outage-4` and `PRF-candles-5`.
@Suite("A128: replay, chain, outage and tile details")
@MainActor
struct ProofLeftOpenCoreTests {
    private static let start = OtherMarketBroker.referenceNow
    private static let zzta = OtherMarketBroker.contract(for: "ZZTA")

    @MainActor
    private final class Harness {
        let clock = TestClock(now: ProofLeftOpenCoreTests.start)
        let broker: OtherMarketBroker
        let root: URL
        let store: KeelStore

        init(mode: OtherMarketBroker.Mode = .normal) async throws {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("keel-a128-\(UUID().uuidString)", isDirectory: true)
            let disk = try DiskStore(rootDirectory: root)
            try await disk.noteMarketsAreApart()
            broker = OtherMarketBroker(clock: clock, mode: mode)
            store = try KeelStore(broker: broker, clock: clock, diskStore: disk, effects: .silent())
            try await store.start()
            await settle()
        }

        func settle() async { for _ in 0..<30 { await store.flushBrokerEvents() } }

        func close() async {
            await store.shutdown()
            try? FileManager.default.removeItem(at: root)
        }
    }

    // MARK: - PRF-fates-3

    @Test("PRF-fates-3: a working order arriving later via ordersSnapshot is hidden when replaying an earlier moment of today")
    func snapshotOrderHiddenBeforePlacement() async throws {
        let h = try await Harness()
        let beforeIds = Set(h.store.liveOpenOrders.map(\.id))
        let lateOrder = try Order(
            id: "late-snap-order",
            orderId: 901,
            clientId: 7,
            accountId: OtherMarketBroker.accountId,
            contract: Self.zzta,
            side: .buy,
            orderType: "LMT",
            totalQuantity: 50,
            limitPrice: 6.50,
            tif: .day,
            status: .submitted
        )
        await h.broker.emit(.ordersSnapshot(
            accountId: OtherMarketBroker.accountId,
            open: h.store.liveOpenOrders + [lateOrder],
            completed: h.store.liveCompletedOrders
        ))
        await h.settle()
        #expect(h.store.effectiveOpenOrders.contains { $0.id == lateOrder.id })

        #expect(h.store.enterReplay(dayOffset: 0, relativeMinuteET: 590))
        await h.store.market.settled()
        #expect(!h.store.effectiveOpenOrders.contains { $0.id == lateOrder.id }, "Order that arrived at live clock must not appear at 9:50 AM")
        #expect(Set(h.store.effectiveOpenOrders.map(\.id)) == beforeIds)

        _ = h.store.returnToLive()
        #expect(h.store.effectiveOpenOrders.contains { $0.id == lateOrder.id })
        await h.close()
    }

    // MARK: - PRF-fates-4 & PRF-chain-13

    @Test("PRF-fates-4, PRF-chain-13: in a replay the strategy builder never mixes a replayed share price or bid/ask with today's option chain")
    func strategyBuilderNeverMixesReplayWithToday() throws {
        var environment = try OptionsFixture.environment()
        // Chain is today's (spot 184.12); inject a mismatched replayed stock quote (178.55, bid 178.50, ask 178.60) as if from a past day.
        environment.quote = Quote(symbol: "NVDA", last: 178.55, bid: 178.50, ask: 178.60, previousClose: 176.00)
        environment.isReplaying = true
        var builder = StrategyBuilderViewModel(environment: environment, expiryId: "20261211")
        let applied = builder.apply(.coveredCall)
        _ = try #require(applied)

        let stockLeg = try #require(builder.legs.first { $0.kind == .stock })
        let callLeg = try #require(builder.legs.first { $0.kind == .option })
        #expect(stockLeg.price == 184.12, "Stock leg must take today's chain spot (184.12), not replayed 178.55")
        #expect(stockLeg.bid != 178.50 && stockLeg.ask != 178.60, "Replayed bid/ask must not leak into today's combo quote")
        let summary = try #require(builder.summary)
        let expectedMid = 184.12 - (callLeg.price ?? 0)
        #expect(abs(abs(summary.comboQuote.mid) - expectedMid) < 0.05, "Combo mid \(summary.comboQuote.mid) mixed replay with today")
        #expect(abs(abs(summary.comboQuote.bid) - expectedMid) < 0.25, "Combo bid \(summary.comboQuote.bid) leaked replayed share bid/ask")
        #expect(abs(abs(summary.comboQuote.ask) - expectedMid) < 0.25, "Combo ask \(summary.comboQuote.ask) leaked replayed share bid/ask")
    }

    @Test("PRF-fates-4, PRF-chain-13: chainEnvironment during a replay keeps today's positions and orders beside today's chain")
    func chainEnvironmentInReplayIsAllOfToday() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.market.settled()
        let nvda = try #require(store.brokerContract(forSymbol: "NVDA"))
        let livePositions = store.livePositions
        let liveOrders = store.liveOpenOrders
        let livePrice = try #require(store.liveQuote(for: nvda)?.last)

        #expect(store.enterReplay(dayOffset: -1, relativeMinuteET: 700))
        await store.market.settled()
        let env = store.chainEnvironment(for: nvda)
        #expect(env.isReplaying)
        #expect(env.quote?.last == livePrice)
        #expect(env.positions == livePositions)
        #expect(env.workingOrders == liveOrders)
        await store.shutdown()
    }

    // MARK: - PRF-chain-2

    @Test("PRF-chain-2: chain header hides live contract count when quotes are standing still")
    func chainHeaderHidesLiveCountWhenStanding() throws {
        var environment = try OptionsFixture.environment()
        let frozen = Quote(symbol: "NVDA", last: 184.12, bid: 184.10, ask: 184.15, previousClose: 182.00)
            .standing(QuoteStanding(since: TradingFixture.now, reason: .otherSession))
        environment.quote = frozen
        environment.strikeLines = StrikeLines(live: 33, wanted: 50, ceiling: 50)
        let model = OptionChainViewModel(environment: environment)
        let notices = model.header.notices.map(\.text)
        #expect(!notices.contains { $0.contains("live") }, "Standing quotes must not show live contract count: \(notices)")
    }

    // MARK: - PRF-chain-4

    @Test("PRF-chain-4: portfolio Last cell does not flash while quotes are frozen or standing still")
    func portfolioDoesNotFlashWhileFrozen() async throws {
        let h = try await Harness()
        let pos = try #require(h.store.livePositions.first { $0.contract.symbol == "ZZTA" })
        // Trigger a price change while connected so flash tracking records a flash timestamp.
        await h.broker.emit(.quoteUpdated(contractId: pos.contract.id, quote: Quote(symbol: "ZZTA", last: 10.00, previousClose: 9.50)))
        await h.settle()
        _ = await h.store.portfolioViewModel()
        await h.broker.emit(.quoteUpdated(contractId: pos.contract.id, quote: Quote(symbol: "ZZTA", last: 10.50, previousClose: 9.50)))
        await h.settle()
        let liveVM = await h.store.portfolioViewModel()
        let liveLast = liveVM.positionsTab.rows.first { $0.positionId == pos.id }?.cells.first { $0.columnKey == "last" }
        #expect(liveLast?.flashDirection == 1)

        // Now freeze via competing session / standing quote: flash must be suppressed immediately.
        await h.broker.emit(.quoteUpdated(
            contractId: pos.contract.id,
            quote: Quote(symbol: "ZZTA", last: 10.50, previousClose: 9.50, feedKind: .frozen)
        ))
        await h.settle()
        let frozenVM = await h.store.portfolioViewModel()
        let frozenLast = frozenVM.positionsTab.rows.first { $0.positionId == pos.id }?.cells.first { $0.columnKey == "last" }
        #expect(frozenLast?.flashDirection == 0, "Standing/frozen Last cell must not flash")
        await h.close()
    }

    // MARK: - PRF-fates-13 & PRF-fates-14

    @Test("PRF-fates-13, PRF-fates-14: Trade Info hides all figures of now in a replay, and Activity uses the past-day sentence in both languages")
    func tradeInfoAndActivityInReplay() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
        await store.market.settled()

        #expect(store.enterReplay(dayOffset: -1, relativeMinuteET: 700))
        await store.market.settled()
        let detail = await store.tradeDetailViewModel()
        let rows = detail.facts.sections.flatMap(\.rows)
        let byId = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.value) })
        for id in ["vlt:iv", "vlt:hv", "vlt:diff", "vol:avg", "price:52w", "short:status"] {
            #expect(byId[id] == KeelFormat.emDash, "\(id) leaked figure of now: \(byId[id] ?? "missing")")
        }
        #expect(byId["short:fee"] == nil, "Borrow fee of now must not appear in a replay")
        #expect(byId["evt:yield"] == nil, "Yield mixing dividend of now with price of then must not appear in a replay")
        #expect(detail.activity.dayGroups.flatMap(\.rows).allSatisfy { $0.sourceLabel == "Keel" }, "No IBKR orders/fills on a past day")

        // On a symbol without prior Keel alerts (MSFT), Activity shows the same past-day sentence as Portfolio.
        await store.selectSymbol("MSFT", page: .trade, tradeSubView: .chart)
        let msftDetail = await store.tradeDetailViewModel()
        #expect(msftDetail.activity.emptyMessage == store.localizer.string("portfolio.past.text"))

        // Simplified Chinese uses the exact same localized past-day sentence as Portfolio.
        try await store.setLanguage(.simplifiedChinese)
        let zhDetail = await store.tradeDetailViewModel()
        #expect(zhDetail.activity.emptyMessage == store.localizer.string("portfolio.past.text"))
        #expect(zhDetail.activity.emptyMessage?.contains("\u{5F53}\u{5929}") == true) // "of today" in Chinese
        await store.shutdown()
    }

    // MARK: - PRF-chain-12

    @Test("PRF-chain-12: multi-leg strategy builder displays exact option mids matching the review and summing to net")
    func multiLegBuilderPricesMatchReviewAndSumToNet() throws {
        // Long 185 Call mid 3.93, Short 190 Call mid 2.03 -> net debit 1.90.
        // Option price rule has 0.05 steps at >= $3.00 (which would wrongly snap 3.93 -> 3.95).
        let nickels = try PriceIncrementRule(ruleId: 1, bands: [
            PriceIncrementBand(lowEdge: 0, increment: 0.01),
            PriceIncrementBand(lowEdge: 3, increment: 0.05)
        ])
        let c185 = OptionChainQuote(bid: 3.91, ask: 3.95, last: 3.93, mark: 3.93, impliedVolatility: 0.45, delta: 0.52, gamma: 0.03, theta: -0.20, vega: 0.10, openInterest: 5_000, volume: 400)
        let c190 = OptionChainQuote(bid: 2.01, ask: 2.05, last: 2.03, mark: 2.03, impliedVolatility: 0.44, delta: 0.35, gamma: 0.03, theta: -0.18, vega: 0.09, openInterest: 4_000, volume: 300)
        let dummyPut = OptionsFixture.quote(4.00, strike: 185, right: .put)
        let rows = [
            OptionChainRow(strike: 185, call: c185, put: dummyPut, spot: 184.12, expectedMove: 12.33),
            OptionChainRow(strike: 190, call: c190, put: dummyPut, spot: 184.12, expectedMove: 12.33)
        ]
        let chain = OptionChainSnapshot(
            chain: OptionChain(
                symbol: "NVDA", expiryId: "20261211", expiryLabel: "Dec 11", dte: 7, spot: 184.12,
                impliedVolatility: 0.45, ivRank: 50, expectedMove: 12.33, strikeStep: 5, rows: rows
            ),
            historicalVolatility: 0.40
        )
        var environment = try OptionsFixture.environment(chains: ["20261211": chain])
        let call185Contract = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 185, right: .call)
        let call190Contract = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 190, right: .call)
        environment.priceRules[call185Contract.id] = nickels
        environment.priceRules[call190Contract.id] = nickels

        var builder = StrategyBuilderViewModel(environment: environment, expiryId: "20261211")
        builder.add(.option(right: .call, strike: 185, quantity: 1, expiryId: "20261211", symbol: "NVDA"), quantity: 1)
        builder.add(.option(right: .call, strike: 190, quantity: -1, expiryId: "20261211", symbol: "NVDA"), quantity: -1)

        #expect(builder.legRows.map(\.priceText) == ["3.93", "2.03"])
        #expect(builder.net.fieldText == "1.90")
        let subject = try #require(builder.reviewSubject)
        let review = try OrderReviewViewModel.combination(subject, environment: TradingFixture.environment(subject.draft.contract))
        #expect(review.legs.map(\.priceText) == ["3.93", "2.03"])
    }

    // MARK: - PRF-outage-3

    @Test("PRF-outage-3: when only IBKR's servers are away, alerts status, active outage timeline and bell title all name IBKR")
    func serversAwayWordingEverywhere() async throws {
        let h = try await Harness()
        await h.broker.emit(.gatewayInfoUpdated(GatewayInfoSnapshot(accountId: OtherMarketBroker.accountId, problem: .serversAway)))
        await h.broker.emit(.connectionChanged(.reconnecting(lostAt: h.clock.now, attempt: 1)))
        await h.settle()

        let vm = NotificationsViewModel(store: h.store)
        let alertsFrozen = try #require(vm.alertsFrozenText)
        #expect(alertsFrozen.contains("IBKR") && !alertsFrozen.contains("IB Gateway"), "Alerts frozen line blamed IB Gateway: \(alertsFrozen)")

        let entry = try #require(h.store.notificationEntries.first { $0.item.kind == .connection }?.item)
        #expect(entry.title == "IBKR connection lost", "Bell title blamed IB Gateway: \(entry.title)")
        vm.chooseCategory(.all)
        await vm.select(entry.id)
        let steps = vm.reader(width: 1_000)?.timeline.map(\.text) ?? []
        #expect(!steps.contains { $0 == Localizer.english.string("notifications.step.waiting") }, "Active timeline step blamed IB Gateway: \(steps)")
        #expect(steps.contains { $0.contains("IBKR") }, "Active timeline step should name IBKR: \(steps)")

        // Simplified Chinese as well.
        try await h.store.setLanguage(.simplifiedChinese)
        let zhVM = NotificationsViewModel(store: h.store)
        let zhAlertsFrozen = try #require(zhVM.alertsFrozenText)
        #expect(zhAlertsFrozen.contains("IBKR") && !zhAlertsFrozen.contains("IB Gateway"), "Chinese alerts frozen line: \(zhAlertsFrozen)")
        await h.close()
    }

    // MARK: - PRF-outage-4

    @Test("PRF-outage-4: Charts tiles and Peek show connection text during an outage, never waiting for IB history")
    func chartsAndPeekShowConnectionTextDuringOutage() async throws {
        let h = try await Harness(mode: .silent)
        let key = MarketBarSeriesKey(contract: Self.zzta, interval: .hour1, extendedHours: false, isLive: true)
        // Store silence before disconnect (simulating gateway.sh sleep -> silence -> disconnect).
        h.store.market.seriesStore.setNeededKeys([key])
        h.store.market.seriesStore.storeSilence(MarketHub.silence, for: key)
        h.store.market.historyFarmChanged([BrokerDataFarmStatus(name: "ushmds", connectivity: .broken)])

        // Disconnect (IB Gateway lost).
        await h.broker.emit(.connectionChanged(.reconnecting(lostAt: h.clock.now, attempt: 1)))
        await h.settle()

        #expect(h.store.waitingForCandlesText == h.store.noConnectionText)
        #expect(h.store.refusalText(for: MarketHub.silence) == h.store.noConnectionText)
        let silentSeries = ChartSeries(bars: [], status: .refused(MarketHub.silence), key: key)
        #expect(h.store.shortHistoryNote(silentSeries) == h.store.noConnectionText)
        let waitingSeries = ChartSeries(bars: [], status: .waiting, keelWaits: "Keel waits", key: key)
        #expect(h.store.chartSeriesMessage(waitingSeries) == h.store.noConnectionText)

        // Peek during outage must also show connection text, not "Waiting for IB history".
        h.store.setSelection(.symbol("ZZTA"))
        let peek = h.store.peekPanelViewModel()
        #expect(peek.stage.statusText == h.store.noConnectionText, "Peek status during outage: \(String(describing: peek.stage.statusText))")

        // With only IBKR's servers away, the same surfaces name IBKR.
        await h.broker.emit(.gatewayInfoUpdated(GatewayInfoSnapshot(accountId: OtherMarketBroker.accountId, problem: .serversAway)))
        await h.settle()
        #expect(h.store.noConnectionText.contains("IBKR"))
        #expect(h.store.refusalText(for: MarketHub.silence) == h.store.noConnectionText)
        #expect(h.store.shortHistoryNote(silentSeries) == h.store.noConnectionText)
        await h.close()
    }

    // MARK: - PRF-candles-5

    @Test("PRF-candles-5: Charts tiles use a short waiting note that keeps the time even under pacing waits")
    func chartsTileKeepsShortNoteUnderPacing() async throws {
        let h = try await Harness()
        let bar = Bar(
            timestamp: h.clock.now.addingTimeInterval(-600),
            open: 10, high: 12, low: 9, close: 10, volume: 5, interval: .minute5
        )
        let key = MarketBarSeriesKey(contract: Self.zzta, interval: .minute5, extendedHours: true, isLive: true)
        let paced = ChartSeries(
            bars: [bar],
            status: .ready,
            lacksEnd: true,
            keelWaits: "Keel has asked IBKR for as many candles as it may in ten minutes. Candles until 10:42 AM ET, the rest at about 10:48 AM ET.",
            key: key
        )
        let note = try #require(h.store.shortHistoryNote(paced))
        #expect(note.hasPrefix("Candles until "), "Expected short tile note, got: \(note)")
        #expect(note.count <= 32, "Tile note too long to fit without cutting time: \(note)")
        await h.close()
    }
}
