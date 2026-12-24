import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// `PLAN.md` `A110`: what the pages say while IBKR's history stays away, until when there are candles, and a replay of its moment.
@Suite("A110: a history that is away, and a replay of its moment")
@MainActor
struct HistoryAwayAndReplayTests {
    private typealias Market = OtherMarketChartsAndReplayTests
    private static let contract = OtherMarketBroker.contract(for: "ZZTA")

    private func farm(_ state: BrokerFarmConnectivity) -> [BrokerDataFarmStatus] {
        [BrokerDataFarmStatus(name: "ushmds", connectivity: state)]
    }

    // MARK: - 3: the words

    @Test("Chart, tiles, a scanner list and Facts say that IBKR's history does not answer and since when; no page says that the Gateway is away")
    func wordsWhileAway() async throws {
        try await Market.withStore(mode: .silent) { market in
            let store = market.store
            store.setTradeChartVisible(Market.box)
            store.market.historyFarmChanged(farm(.broken))
            for _ in 0..<20 { await Task.yield() }
            let since = store.localizer.moment(store.clock.now, now: store.clock.now)
            let chart = await store.tradeChartViewModel(box: Market.box)
            #expect(chart.emptyState?.message.contains(since) == true, "\(String(describing: chart.emptyState))")
            #expect(chart.emptyState?.message.contains("Gateway") != true)
            #expect(store.scansAwayNote?.contains(since) == true)
            // A tile whose candles stand still names the same cause as one that never had any.
            let last = Self.standing(at: store.clock.now)
            var tile = ChartSeries(bars: [last], status: .ready, lacksEnd: true)
            #expect(store.shortHistoryNote(tile)?.contains(since) == true && store.shortHistoryNote(tile)?.contains("IBKR") == true)
            tile.status = .waiting
            #expect(store.shortHistoryNote(tile)?.contains("IBKR") == true)
            let away = await store.tradeDetailViewModel().facts.sections.flatMap(\.rows).first { $0.id == "vlt:away" }
            #expect(away?.value.contains(since) == true)
            store.market.historyFarmChanged(farm(.connected))
            #expect(store.market.historySilentSince == nil && store.scansAwayNote == nil)
            tile.status = .ready
            #expect(store.shortHistoryNote(tile)?.hasPrefix("Candles until") == true)
        }
    }

    private static func standing(at now: Date) -> Bar {
        Bar(timestamp: now.addingTimeInterval(-600), open: 10, high: 12, low: 9, close: 10, volume: 5, interval: .minute5)
    }

    // MARK: - 4: until when, one candle a month, Done today

    private func bar(_ day: TradeDate, _ interval: BarInterval, close: Double) -> Bar { bar(day.easternDate(minuteOfDay: 0), interval, close: close) }

    private func bar(_ start: Date, _ interval: BarInterval, close: Double = 10) -> Bar {
        Bar(timestamp: start, open: 10, high: 12, low: 9, close: close, volume: 5, interval: interval)
    }

    @Test("PRF-candles-2: the candle of a month that IBKR sends under another day of it takes the place of the last one")
    func oneCandleAMonth() throws {
        let store = SeriesStore()
        let day = { TradeDate(year: 2026, month: $0, day: $1) }
        for (interval, dates, next) in [
            (BarInterval.month1, [day(11, 30), day(12, 21)], day(12, 22)), (.week1, [day(12, 14), day(12, 21)], day(12, 22)),
        ] {
            let key = MarketBarSeriesKey(contract: Self.contract, interval: interval, isLive: true)
            store.setNeededKeys([key])
            store.storeInitialBars(dates.map { bar($0, interval, close: 10) }, for: key, asOf: day(12, 21).easternDate(minuteOfDay: 600))
            _ = store.applyLiveBar(contractId: Self.contract.id, interval: interval, extendedHours: false, bar: bar(next, interval, close: 11), asOf: day(12, 22).easternDate(minuteOfDay: 600))
            let bars = store.reading(for: key).value ?? []
            #expect(bars.count == 2 && bars.last?.close == 11, "\(interval): \(bars.map(\.timestamp))")
            // The next period begins a candle of its own.
            let later = interval == .month1 ? day(12, 31).addingCalendarDays(1) : day(12, 28)
            _ = store.applyLiveBar(contractId: Self.contract.id, interval: interval, extendedHours: false, bar: bar(later, interval, close: 12), asOf: later.easternDate(minuteOfDay: 600))
            #expect(store.reading(for: key).value?.count == 3, "\(interval)")
        }
    }

    @Test("PRF-candles-3: after 8 PM Done today has the fills of the day, as the tab Filled and as its cancelled orders")
    func doneTodayInTheEvening() async throws {
        let clock = TestClock()
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let before = await store.portfolioViewModel()
        #expect(!before.ordersTab.doneTodayRows.isEmpty)
        clock.advance(by: .seconds(store.newYorkDay.easternDate(hour: 20, minute: 30).timeIntervalSince(clock.now)))
        for _ in 0..<50 { await Task.yield() }
        await store.flushBrokerEvents()
        let after = await store.portfolioViewModel()
        func fills(_ page: PortfolioViewModel) -> [String] { page.ordersTab.doneTodayRows.filter { $0.kind == .fill }.map(\.id) }
        #expect(!fills(before).isEmpty && fills(after) == fills(before))
        await store.shutdown()
    }

    @Test("PRF-candles-11: the first question for a chart takes a whole day and what the longest average needs before it")
    func averagesFromTheFirstPicture() {
        var request = ChartSeriesRequest(contract: Self.contract, interval: .minute5, extendedHours: true, visibleCount: 100)
        request.warmUpCount = 200
        #expect(request.wantedCount == 300)
        request.needsWholeDay = true
        #expect(request.wantedCount == 288 + 200)
        // Twelve candles of the evening are shown, and the averages still have all that lie before them.
        let start = TradeDate(year: 2026, month: 12, day: 22).easternDate(minuteOfDay: 1_200)
        let bars = (-288..<12).map { bar(start.addingTimeInterval(Double($0) * 300), .minute5) }
        let shown = request.shownBars(of: bars) { TradeDate(year: 2026, month: 12, day: $0.timestamp < start ? 22 : 23) }
        #expect(bars.count - shown.count >= 200)
    }

    // MARK: - 5: a replay is of its moment

    @Test("PRF-fates-2: the net liquidation of a moment stands while only prices of now move")
    func netLiquidationStands() async throws {
        try await Market.withStore { market in
            let store = market.store
            store.setReplayBarVisible(true, showsTrack: true)
            await store.market.settled()
            #expect(store.enterReplay(dayOffset: 0, relativeMinuteET: 590))
            await store.market.settled()
            let first = store.replayEngine.replayedAccount()
            #expect(first.isKnown)
            for step in 1...3 {
                await market.broker.emitQuote(for: Self.contract, lastPrice: 7 + Double(step))
                await store.flushBrokerEvents()
                await store.market.settled()
                #expect(store.replayEngine.replayedAccount().netLiquidation == first.netLiquidation, "step \(step)")
            }
        }
    }

    @Test("PRF-fates-2: right after a trade the positions are ahead of the account figures, and their old values are not taken for the new ones")
    func balanceRightAfterATrade() throws {
        let last = try #require(CanonicalMarket.executions.map(\.timestamp).max())
        let sample = CanonicalMarket.accountFigures(tick: 0), positions = CanonicalMarket.positions(tick: 0)
        let value = positions.reduce(0.0) { $0 + Double($1.quantity) * Double($1.multiplier) * ($1.marketPrice ?? 0) }
        func balance(sentAt: Date) throws -> Double? {
            let account = try AccountFigures(
                accountId: sample.accountId, netLiquidation: 500_000, dayPnL: 0, unrealizedPnL: 0, realizedPnL: 0, excessLiquidity: 0, buyingPower: 0,
                initialMargin: 0, maintenanceMargin: 0, cash: 0, stockMarketValue: value * 0.99, optionMarketValue: 0, equityWithLoan: 0,
                availableFunds: 0, leverage: 1, dayTradesRemaining: 3, asOfTimestamp: sentAt
            )
            return PastAccount(
                accountNow: account, positionsNow: positions, executions: CanonicalMarket.executions, knownTradeDates: [],
                now: CanonicalMarket.canonicalTimestamp, schedule: .usEquities, countsCommissions: false
            ).balanceNow { _, _ in nil }
        }
        let before = try #require(try balance(sentAt: last.addingTimeInterval(-1))), after = try #require(try balance(sentAt: last.addingTimeInterval(1)))
        #expect(abs(before - (500_000 - value)) < 0.01, "the values of before the trade are not those of these positions")
        #expect(abs(after - (500_000 - value * 0.99)) < 0.01, "IBKR's own values belong to its net liquidation")
    }

    @Test("PRF-fates-3: a working order that came later is not in the replay, and the others are said to be those of now")
    func workingOrdersOfNow() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let order = try #require(store.liveOpenOrders.first)
        #expect(await store.portfolioViewModel().ordersTab.caption == nil)
        #expect(store.enterReplay(dayOffset: 0, relativeMinuteET: 600))
        await store.market.settled()
        #expect(store.effectiveOpenOrders.contains { $0.id == order.id })
        #expect(await store.portfolioViewModel().ordersTab.caption?.contains("work now") == true)
        store.ordersCameAt[order.id] = store.clock.now
        #expect(!store.effectiveOpenOrders.contains { $0.id == order.id })
        _ = store.returnToLive()
        #expect(store.effectiveOpenOrders.contains { $0.id == order.id })
        #expect(await store.portfolioViewModel().ordersTab.caption == nil)
        await store.shutdown()
    }

    @Test("PRF-fates-4, -13, -14: the figures of now are not in the facts of a past moment, and an unknown day says why it has no activity")
    func factsAndActivityOfTheMoment() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.market.settled()
        #expect(store.enterReplay(dayOffset: -1, relativeMinuteET: 700))
        await store.market.settled()
        #expect(store.noActivityOfPastDay == store.localizer.string("portfolio.past.text"))
        let rows = await store.tradeDetailViewModel().facts.sections.flatMap(\.rows)
        for id in ["vlt:iv", "vlt:hv", "vol:avg"] {
            #expect(rows.first { $0.id == id }.map { $0.value == KeelFormat.emDash } ?? true, "\(id)")
        }
        _ = store.returnToLive()
        #expect(store.noActivityOfPastDay == nil)
        await store.shutdown()
    }
}
