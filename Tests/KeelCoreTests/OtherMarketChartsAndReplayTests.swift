import Foundation
import KeelDomain
import KeelTestSupport
import KeelStorage
import Testing
@testable import KeelCore

/// The charts, the replay, the alert window, the notifications and the lock screen with a broker that knows nothing of the
/// sample: account DU7744110, stocks of other names, May 2027 (`PLAN.md` A17).
@Suite("Charts and replay with another market")
@MainActor
struct OtherMarketChartsAndReplayTests {
    struct Fixture {
        let store: KeelStore
        let broker: OtherMarketBroker
        let clock: TestClock
    }

    static let box = ChartBox(width: 1_100, height: 440)
    static let waiting = Localizer.english.string("phrase.waitingHistory")
    static let refusal = BrokerError.gatewayError(code: 162, message: "Historical Market Data Service error message")

    static func withStore(
        mode: OtherMarketBroker.Mode = .normal,
        symbol: String = "ZZTA",
        _ body: @MainActor (Fixture) async throws -> Void
    ) async throws {
        let clock = TestClock(now: OtherMarketBroker.referenceNow)
        let broker = OtherMarketBroker(clock: clock)
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-other-market")
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = try DiskStore(rootDirectory: root)
        let store = try KeelStore(
            broker: broker,
            clock: clock,
            diskStore: disk,
            effects: .silent()
        )
        _ = try await store.lockManager.setInitialPIN("123456", lockImmediately: false)
        try await store.start()
        await store.market.settled()
        let list = try await store.watchlistStore.createList(name: "Other", symbols: ["ZZTA", "QRNX"])
        await store.selectWatchlist(id: list.id)
        await store.selectSymbol(symbol, page: .trade, tradeSubView: .chart)
        await broker.setMode(mode)
        try await body(Fixture(store: store, broker: broker, clock: clock))
        await broker.setMode(.normal)
        await store.shutdown()
    }

    /// Nothing of the sample may be found in what a surface shows.
    static func expectNoSample(_ shown: Any, sourceLocation: SourceLocation = #_sourceLocation) {
        let text = String(describing: shown)
        for word in ["NVDA", "NVIDIA", "TSLA", "184.35", "Dec 4", "DU1234567", "2026"] {
            #expect(!text.contains(word), "\(word) comes from the sample", sourceLocation: sourceLocation)
        }
    }

    // MARK: - Trade Chart

    @Test("The trade chart shows the bars and numbers of the broker, and the next ones after a step")
    func tradeChart() async throws {
        try await Self.withStore { market in
            let store = market.store
            store.setTradeChartVisible(Self.box)
            let waiting = await store.tradeChartViewModel(box: Self.box)
            #expect(waiting.bars.isEmpty)
            #expect(waiting.emptyState?.message == Self.waiting)
            #expect(waiting.frame.yTicks.isEmpty, "no prices beside an empty chart")
            await store.market.settled()

            let chart = await store.tradeChartViewModel(box: Self.box)
            #expect(chart.symbol == "ZZTA")
            #expect(chart.quoteHeader.lastText == "7.34")
            #expect(chart.emptyState == nil)
            // Tuesday began on Monday at 8:00 PM ET; it is 10:40 AM.
            #expect(chart.bars.count == 177)
            #expect(chart.bars.last?.timestamp == OtherMarketBroker.referenceNow)
            #expect(chart.bars.last?.close == 7.34)
            #expect(chart.bars.allSatisfy { $0.high < 8 && $0.low > 6 })
            Self.expectNoSample(chart)

            await market.broker.stepTick()
            await store.market.settled()
            let next = await store.tradeChartViewModel(box: Self.box)
            #expect(next.quoteHeader.lastText == "7.40")
            #expect(next.bars.last?.close == 7.40)
            #expect(next.lastPriceTag?.priceLabel == "7.40")
            Self.expectNoSample(next)
        }
    }

    @Test("A silent broker leaves dashes and the sentence of a chart that waits; a refusal gives its own sentence")
    func tradeChartWithoutAnswers() async throws {
        try await Self.withStore(mode: .silent, symbol: "BRMX") { market in
            let store = market.store
            store.setTradeChartVisible(Self.box)
            for _ in 0..<20 { await Task.yield() }
            let chart = await store.tradeChartViewModel(box: Self.box)
            #expect(chart.bars.isEmpty)
            #expect(chart.quoteHeader.lastText == KeelFormat.emDash)
            #expect(chart.quoteHeader.changePercentText == KeelFormat.emDash)
            #expect(chart.quoteHeader.directionArrow.isEmpty)
            #expect(chart.emptyState?.message == Self.waiting)
            #expect(chart.volumeProfile == nil)
            Self.expectNoSample(chart)
            store.setTradeChartVisible(nil)
        }
        try await Self.withStore(mode: .refusing(Self.refusal)) { market in
            let store = market.store
            store.setTradeChartVisible(Self.box)
            await store.market.settled()
            let chart = await store.tradeChartViewModel(box: Self.box)
            #expect(chart.bars.isEmpty)
            #expect(chart.emptyState?.message == store.explained(Self.refusal.description))
            #expect(chart.emptyState?.message.contains("Historical Market Data Service") == true)

            // Asked again once the chart comes back into sight.
            await market.broker.setMode(.normal)
            store.setTradeChartVisible(nil)
            store.setTradeChartVisible(Self.box)
            await store.market.settled()
            #expect(await store.tradeChartViewModel(box: Self.box).bars.count == 177)
        }
    }

    @Test("Each interval, the hours and the comparison ask for their own series; a hidden chart needs nothing")
    func tradeChartNeeds() async throws {
        try await Self.withStore { market in
            let store = market.store
            @MainActor func series() -> [MarketBarSeriesKey] {
                store.market.needs(for: .tradeChart).compactMap { need in
                    guard case .bars(let key, _) = need else { return nil }
                    return key
                }
            }
            #expect(series().isEmpty)
            store.setTradeChartVisible(Self.box)
            #expect(series().map(\.interval) == [.minute5])
            #expect(series().allSatisfy { $0.isLive && $0.extendedHours && $0.contract.symbol == "ZZTA" })

            store.selectTradeChartInterval("15m")
            #expect(series().map(\.interval) == [.minute15])
            #expect(series().map(\.extendedHours) == [true])
            store.selectTradeChartInterval("1D")
            #expect(series().map(\.interval) == [.day1])
            #expect(series().map(\.extendedHours) == [false])

            store.setTradeChartVisible(nil)
            #expect(store.market.needs(for: .tradeChart).isEmpty)
            // Three seconds later the running series has ended as well.
            await store.market.settled()
            for _ in 0..<200 where await !market.broker.activeLiveBarSeriesKeys().isEmpty {
                market.clock.advance(by: .milliseconds(100))
                try await Task.sleep(for: .milliseconds(1))
            }
            #expect(await market.broker.activeLiveBarSeriesKeys().isEmpty)
        }
    }

    @Test("At the left edge the older bars come in front, and the newest stays where it was")
    func olderBars() async throws {
        try await Self.withStore { market in
            let store = market.store
            store.setTradeChartVisible(Self.box)
            await store.market.settled()
            let before = await store.tradeChartViewModel(box: Self.box).bars
            store.showOlderTradeChartBars(instanceId: ChartInstanceState.mainInstanceId, in: Self.box)
            await store.market.settled()
            let after = await store.tradeChartViewModel(box: Self.box).bars
            #expect(after.count > before.count)
            #expect(after.last?.timestamp == before.last?.timestamp)
            #expect(after.first.map { first in before.first.map { first.timestamp < $0.timestamp } ?? false } == true)
            #expect(zip(after, after.dropFirst()).allSatisfy { $0.timestamp < $1.timestamp })
        }
    }

    @Test("IB has no daily, weekly or monthly bars of an option: those intervals say so")
    func optionIntervals() async throws {
        try await Self.withStore { market in
            let store = market.store
            let option = try Contract.option(
                underlying: "ZZTA", expiry: "20270618", strike: 7.5, right: .call, conId: 880_001
            )
            let stock = store.chartContract(forSymbol: "ZZTA")
            for spec in ChartIntervalCatalog.all {
                #expect(store.chartIntervalRefusal(spec.barInterval, for: stock) == nil)
                #expect((store.chartIntervalRefusal(spec.barInterval, for: option) == nil) == spec.barInterval.isIntraday, "\(spec.id)")
            }
            let request = ChartSeriesRequest(contract: option, interval: .day1, extendedHours: false, visibleCount: 100)
            #expect(store.chartSeriesNeeds(request).isEmpty, "nothing is asked that IB would refuse")
            guard case .unavailable(let reason) = store.chartSeries(request, quote: nil).status else {
                Issue.record("a daily chart of an option cannot be ready")
                return
            }
            #expect(reason == store.localizer.string("charts.optionNoDailyBars"))
        }
    }

    @Test("A day chart shows its day, a short morning the bars before it, and a zoomed out or scrolled chart more")
    func shownBars() throws {
        let contract = OtherMarketBroker.contract(for: "ZZTA")
        let day = OtherMarketBroker.referenceTradeDate
        func bars(today: Int, before: Int) -> [Bar] {
            (0..<(today + before)).map { index in
                let isToday = index >= before
                let start = isToday ? day.easternDate(minuteOfDay: 0) : day.addingCalendarDays(-1).easternDate(minuteOfDay: 0)
                return Bar(
                    timestamp: start.addingTimeInterval(Double(isToday ? index - before : index) * 300),
                    open: 7, high: 8, low: 6, close: 7, volume: 1, interval: .minute5
                )
            }
        }
        func dates(_ bar: Bar) -> TradeDate { SessionSchedule.usEquities.tradeDate(at: bar.timestamp) }
        var request = ChartSeriesRequest(contract: contract, interval: .minute5, extendedHours: true, visibleCount: 60)
        #expect(request.shownBars(of: bars(today: 100, before: 150), tradeDate: dates).count == 100)
        // The first hours of a day: always four hours of candles, and never a jump.
        for today in 1...60 {
            #expect(request.shownBars(of: bars(today: today, before: 150), tradeDate: dates).count == max(today, 48), "\(today) of today")
        }
        request.olderCount = 30
        #expect(request.shownBars(of: bars(today: 100, before: 150), tradeDate: dates).count == 130)
        request.isZoomedOut = true
        request.visibleCount = 200
        #expect(request.shownBars(of: bars(today: 100, before: 150), tradeDate: dates).count >= 200)
        #expect(request.shownBars(of: [], tradeDate: dates).isEmpty)
    }

    // MARK: - Charts Page

    @Test("The tiles of the Charts page show this market, then the next numbers, and give their needs back")
    func chartsPage() async throws {
        try await Self.withStore { market in
            let store = market.store
            store.chartsGridState.activeSetId = store.selectedWatchlistId
            let first = await store.chartsGridViewModel()
            #expect(first.tiles.map(\.symbol) == ["ZZTA", "QRNX"])
            store.setChartsTilesVisible(first.tiles, setId: first.activeSetId)
            #expect((await store.chartsGridViewModel()).tiles.allSatisfy { $0.messageText == Self.waiting })
            await store.market.settled()

            let grid = await store.chartsGridViewModel()
            #expect(grid.tiles.map(\.lastText) == ["7.34", "3,042.50"])
            #expect(grid.tiles.allSatisfy { !$0.bars.isEmpty && $0.messageText == nil })
            grid.tiles.forEach { Self.expectNoSample($0) }
            await market.broker.stepTick()
            await store.market.settled()
            #expect((await store.chartsGridViewModel()).tiles.map(\.lastText) == ["7.40", "3,045.75"])

            store.setChartsTilesVisible([], setId: nil)
            #expect(store.market.needs(for: .chartsGrid).isEmpty)
        }
    }

    // MARK: - Replay

    @Test("A past day shows its candles, and nothing of the account; the calendar has no dot without trades")
    func replayOfAPastDay() async throws {
        try await Self.withStore { market in
            let store = market.store
            store.setTradeChartVisible(Self.box)
            store.setReplayBarVisible(true, showsTrack: true)
            #expect(store.enterReplay(dayOffset: -1, relativeMinuteET: 600))
            #expect(store.replayEngine.moment.tradeDate == TradeDate(year: 2027, month: 5, day: 17))
            await store.market.settled()

            let chart = await store.tradeChartViewModel(box: Self.box)
            let tenOClock = TradeDate(year: 2027, month: 5, day: 17).easternDate(hour: 10, minute: 0)
            #expect(!chart.bars.isEmpty)
            #expect(chart.bars.allSatisfy { $0.timestamp <= tenOClock })
            #expect(chart.quoteHeader.bidAskText == nil, "a past day has no bid and no ask, and no dashes for them")
            #expect(store.replayEngine.replayedPositions().isEmpty)
            #expect(!store.replayEngine.replayedAccount().isKnown)

            let bar = store.replayEngine.timelineViewModel(trackWidth: 800, localizer: store.localizer)
            #expect(!bar.isDayPnLKnown)
            #expect(bar.formattedDayPnL == KeelFormat.emDash)
            #expect(bar.pnlCurvePoints.isEmpty)
            #expect(bar.dateLabel == "Mon, May 17")
            let calendar = store.replayEngine.calendarViewModel(localizer: store.localizer)
            #expect(calendar.title.contains("2027"))
            let monday = try #require(calendar.weeks.flatMap { $0 }.first { $0.dayOffset == -1 })
            #expect(monday.isSelectable)
            #expect(monday.tradeCount == 0)
            Self.expectNoSample(bar)
            Self.expectNoSample(calendar)
        }
    }

    @Test("Today is replayed out of the fills of the day: the account and the positions are those of the moment")
    func replayOfToday() async throws {
        try await Self.withStore { market in
            let store = market.store
            store.setReplayBarVisible(true, showsTrack: true)
            await store.market.settled()
            // 100 of the 400 shares were bought at 9:45 AM.
            #expect(store.enterReplay(dayOffset: 0, relativeMinuteET: 580))
            await store.market.settled()
            #expect(store.replayEngine.replayedPositions().first { $0.contract.symbol == "ZZTA" }?.quantity == 300)
            #expect(store.enterReplay(dayOffset: 0, relativeMinuteET: 590))
            await store.market.settled()
            let positions = store.replayEngine.replayedPositions()
            #expect(positions.first { $0.contract.symbol == "ZZTA" }?.quantity == 400)
            #expect(positions.first { $0.contract.symbol == "QRNX" }?.quantity == 10)
            #expect(store.replayEngine.replayedAccount().isKnown)
            let events = store.replayEngine.timelineEvents()
            #expect(events.filter { $0.kind == .fill }.map(\.symbol) == ["ZZTA"])
            Self.expectNoSample(events)
        }
    }

    @Test("A past day with imported trades has a dot, and its marks are those trades; the account of that day stays unknown")
    func replayOfADayWithTrades() async throws {
        try await Self.withStore { market in
            let store = market.store
            let friday = TradeDate(year: 2027, month: 5, day: 14)
            #expect(await store.tradeHistory.importStatement(StatementWriter(
                account: OtherMarketBroker.accountId.text, period: "May 1, 2027 - May 17, 2027", generated: "2027-05-18, 06:00:00 EDT",
                rows: [
                    .init(symbol: "ZZTA", time: "2027-05-14, 11:00:00", quantity: "200", price: "7.05"),
                    .init(symbol: "ZZTA", time: "2027-05-14, 14:00:00", quantity: "-100", price: "7.10", profit: "4", code: "C"),
                    .init(symbol: "QRNX", time: "2027-05-14, 15:00:00", quantity: "5", price: "80")
                ]
            ).data))
            store.setReplayBarVisible(true, showsTrack: true)
            #expect(store.enterReplay(dayOffset: -4, relativeMinuteET: 700))
            await store.market.settled()
            #expect(store.replayEngine.moment.tradeDate == friday)
            #expect(!store.replayEngine.replayedAccount().isKnown && store.replayEngine.replayedPositions().isEmpty)
            #expect(store.replayEngine.timelineEvents().filter { $0.kind == .fill }.compactMap(\.symbol).sorted() == ["QRNX", "ZZTA", "ZZTA"])
            let calendar = store.replayEngine.calendarViewModel(localizer: store.localizer)
            let days = calendar.weeks.flatMap { $0 }
            // Today has its dot too, for the fill that Keel has kept (`A247`), although the replay stands on an earlier day.
            #expect(days.filter { $0.tradeCount > 0 }.map(\.dayOffset) == [-4, 0])
            #expect(days.first { $0.dayOffset == 0 }?.tradeCount == 1)
            let day = try #require(days.first { $0.dayOffset == -4 })
            #expect(day.tradeCount == 3 && day.tooltip.contains("3 trades"))
        }
    }

    @Test("A surface that needs more than the question on its way asks for gets all of it")
    func largerNeedWhileASmallerOneIsOnItsWay() async throws {
        try await Self.withStore { market in
            let hub = market.store.market
            let contract = OtherMarketBroker.contract(for: "KLYR")
            let key = MarketBarSeriesKey(contract: contract, interval: .day1)
            hub.setNeeds([.bars(key, count: 5), .headlines(symbol: nil, limit: 1), .pastSessions(contract, lastDays: 3)], for: .peek)
            hub.setNeeds([.bars(key, count: 60), .headlines(symbol: nil, limit: 2), .pastSessions(contract, lastDays: 30)], for: .tradeChart)
            await hub.settled()
            #expect(hub.bars(key).value?.count == 60)
            #expect((hub.headlines(nil).value?.count ?? 0) == 2)
            #expect((hub.pastSessions(contract).value?.count ?? 0) > 10)
        }
    }

    @Test("A surface that reads the hub while it is told of a refusal finds the refusal")
    func readingWhileARefusalArrives() async throws {
        try await Self.withStore(mode: .refusing(Self.refusal)) { market in
            let hub = market.store.market
            let contract = OtherMarketBroker.contract(for: "KLYR")
            var refusals = 0
            let observer = market.store.addObserver {
                let readings = [hub.pastSessions(contract).error, hub.volumeByPrice(contract, regularHoursOnly: true).error]
                refusals = max(refusals, readings.compactMap { $0 }.count)
            }
            hub.setNeeds([.pastSessions(contract), .volumeByPrice(contract, regularHoursOnly: true)], for: .tradeChart)
            await hub.settled()
            #expect(refusals == 2)
            market.store.removeObserver(observer)
        }
    }

    // MARK: - Alert Window, Notifications, Lock Screen

    @Test("The preview of the alert window is made of the broker's bars; closing gives them back, a refusal is said")
    func alertWindow() async throws {
        try await Self.withStore { market in
            let store = market.store
            // A few daily bars are there already, as a chart left them; the window waits for all that it asked for.
            let contract = OtherMarketBroker.contract(for: "ZZTA")
            store.market.setNeeds([.bars(contract, interval: .day1, live: false, count: 5)], for: .peek)
            await store.market.settled()
            let window = try #require(AlertWindowViewModel(request: .symbol("ZZTA"), store: store))
            await window.loadHistory()
            _ = window.chooseKind(.movingAverage)
            #expect(window.nowText.contains("7."), "the 20-day average needs more than those five")
            let preview = window.preview
            #expect(preview.placeholder == nil)
            #expect(preview.frame != nil)
            Self.expectNoSample(preview)
            Self.expectNoSample(window.sentenceText)
            #expect(!store.market.needs(for: .alertWindow).isEmpty)
            window.close()
            #expect(store.market.needs(for: .alertWindow).isEmpty)
        }
        try await Self.withStore(mode: .refusing(Self.refusal)) { market in
            let window = try #require(AlertWindowViewModel(request: .symbol("ZZTA"), store: market.store))
            await window.loadHistory()
            #expect(window.preview.placeholder == market.store.explained(Self.refusal.description))
            window.close()
        }
        try await Self.withStore(mode: .silent) { market in
            let window = try #require(AlertWindowViewModel(request: .symbol("ZZTA"), store: market.store))
            let loading = Task { await window.loadHistory() }
            for _ in 0..<20 { await Task.yield() }
            #expect(window.preview.placeholder == Self.waiting)
            window.close()
            await loading.value
        }
    }

    @Test("A notification of an alert shows the five-minute bars of its day out of the hub, and gives them back")
    func notificationSparkline() async throws {
        try await Self.withStore { market in
            let store = market.store
            _ = await store.createInstantPriceAlert(symbol: "ZZTA", atRawPrice: 7.45)
            for _ in 0..<3 {
                await market.broker.stepTick()
                await store.market.settled()
            }
            let model = NotificationsViewModel(store: store)
            await store.navigate(to: .notifications)
            model.chooseCategory(.all)
            let entry = try #require(store.notificationEntries.first { $0.item.kind == .priceAlert })
            await model.select(entry.id)
            #expect(model.reader(width: 600)?.sparkline == nil, "nothing is drawn before IB answers")
            model.needSparkline()
            await store.market.settled()
            let sparkline = try #require(model.reader(width: 600)?.sparkline)
            #expect(sparkline.caption.contains("ZZTA") && sparkline.caption.contains("7.45"))
            Self.expectNoSample(sparkline)
            model.releaseSparkline()
            #expect(store.market.needs(for: .notifications).isEmpty)
        }
    }

    @Test("The lock screen draws the broker's 15-minute bars, and an empty chart while it is silent")
    func lockScreen() async throws {
        for isSilent in [false, true] {
            try await Self.withStore(mode: isSilent ? .silent : .normal) { market in
                let store = market.store
                try await store.addLockSymbol(LockSymbolEntry(symbol: "ZZTA", name: "Zeta Test", primaryExchange: "NYSE"))
                let lock = LockScreenViewModel(store: store)
                #expect(await store.lockWorkspace())
                await lock.chooseStock("ZZTA")
                await lock.tick()
                if !isSilent { await store.market.settled() }
                #expect(lock.symbol == "ZZTA")
                let chart = lock.chart(width: 1_200, height: 500)
                #expect(chart.candles.isEmpty == isSilent)
                #expect(chart.lastPrice?.text == (isSilent ? nil : "7.34"))
                await lock.stop()
                #expect(store.market.needs(for: .lockScreen).isEmpty)
            }
        }
    }
}
