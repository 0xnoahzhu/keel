import Foundation
import KeelDomain
import KeelTestSupport
import KeelSimulate
import KeelStorage
import Testing

@testable import KeelCore

/// `PLAN.md` `A18`: the store, the lists, the strip and the Portfolio page show what the broker sent and nothing else. The
/// broker of these tests has another market than the sample: other symbols, prices, account and day.
@Suite("A18: the store, the lists, the strip and the Portfolio from the broker")
@MainActor
struct StoreFromTheBrokerTests {
    private struct Fixture {
        let clock: TestClock
        let broker: OtherMarketBroker
        let store: KeelStore
        let root: URL

        func close() async {
            await store.shutdown()
            try? FileManager.default.removeItem(at: root)
        }
    }

    private static let ownLists = FirstStartContent(lists: [
        Watchlist(id: "mine", name: "Mine", symbols: ["ZZTA", "QRNX", "KLYR"]),
        Watchlist(id: "funds", name: "Funds", symbols: ["ZNTH", "MVRK"])
    ])

    private func makeFixture(
        firstStart: FirstStartContent = ownLists,
        mode: OtherMarketBroker.Mode = .normal,
        refuse operation: OtherMarketBroker.OperationKind? = nil,
        settings: KeelSettings? = nil,
        settles: Bool = true
    ) async throws -> Fixture {
        let clock = TestClock(now: OtherMarketBroker.referenceNow)
        let broker = OtherMarketBroker(clock: clock, mode: mode)
        if let operation {
            await broker.setRefusal(.gatewayError(code: 354, message: "Not subscribed"), for: operation)
        }
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a18")
        let disk = try DiskStore(rootDirectory: root)
        if let settings { try await disk.writeJSON(settings, to: disk.settingsFileURL) }
        let store = try KeelStore(
            broker: broker, clock: clock, diskStore: disk, effects: .silent(),
            firstStart: firstStart
        )
        try await store.start()
        if settles { await store.market.settled() }
        return Fixture(clock: clock, broker: broker, store: store, root: root)
    }

    /// Everything the surfaces of this step show, as one text.
    private func shownText(_ store: KeelStore) async -> String {
        let list = await store.watchlistViewModel()
        let page = await store.portfolioViewModel()
        return [String(describing: list), String(describing: page), String(describing: store.marketStrip),
                String(describing: store.accountHeaderViewModel()), String(describing: store.toolbarStatus)].joined(separator: "\n")
    }

    /// Words that only the sample day has.
    private func expectNothingOfTheSample(_ text: String, _ comment: Comment, location: SourceLocation = #_sourceLocation) {
        for word in ["NVDA", "AAPL", "TSLA", "MSFT", "AMZN", "META", "AVGO", "DU0000000", "Dec 4", "Dec 18", "184.", "2026"] {
            #expect(!text.contains(word), "\(comment): \(word)", sourceLocation: location)
        }
    }

    // MARK: - First Start

    @Test("a first start without demo content has one empty list, the index strip, no alert and no notification")
    func firstStart() async throws {
        let f = try await makeFixture(firstStart: .empty)
        #expect(f.store.watchlists.filter { !$0.isAutomatic }.map(\.name) == ["Mine"])
        #expect(f.store.alertEngineState.rules.isEmpty)
        #expect(f.store.notificationEntries.isEmpty)
        #expect(f.store.marketStrip.items.map(\.baseSymbol) == ["SPX", "NDX", "RUT", "VIX"])
        #expect(f.store.activeSymbol == "ZZTA")
        let list = await f.store.watchlistViewModel()
        #expect(list.listName == "Mine")
        #expect(list.isEmpty)
        #expect(list.emptyText == f.store.localizer.string("watchlist.emptyUser"))
        expectNothingOfTheSample(await shownText(f.store), "first start")
        await f.close()
    }

    @Test("the demo content comes only with the simulated broker's store")
    func demoContent() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        #expect(store.activeSymbol == "NVDA")
        #expect(store.alertEngineState.rules.map(\.id) == DemoContent.alerts.map(\.id))
        #expect(store.watchlists.map(\.id) == DemoContent.lists.map(\.id))
        #expect(store.notificationEntries.count == DemoContent.notifications.count)
        await store.shutdown()
    }

    // MARK: - Lists

    @Test("the rows show the broker's names and prices, and its next prices after a step")
    func listRows() async throws {
        let f = try await makeFixture()
        var list = await f.store.watchlistViewModel()
        #expect(list.rows.map(\.symbol) == ["ZZTA", "QRNX", "KLYR"])
        #expect(list.rows.map(\.companyName) == ["Zeta Turbine Corp", "Quorion Matrix Inc", "Klyra Optical Holdings"])
        #expect(list.rows[0].cells.map(\.text) == ["7.34", "+0.24", "+3.38%"])
        #expect(list.rows[2].cells.first?.text == "2,890.25")
        #expect(f.store.quote(for: OtherMarketBroker.contract(for: "KLYR"))?.previousClose == 2_850)
        expectNothingOfTheSample(await shownText(f.store), "with lists")

        await f.broker.stepTick()
        await f.store.market.settled()
        list = await f.store.watchlistViewModel()
        #expect(list.rows[0].cells.first?.text == "7.40")
        #expect(list.rows[0].cells.first?.flashDirection == 1)
        f.clock.advance(seconds: 2)
        list = await f.store.watchlistViewModel()
        #expect(list.rows[0].cells.first?.flashDirection == 0)
        await f.close()
    }

    @Test("a list asks for its quotes when it is shown and gives them back when it is hidden, locked or changed")
    func listNeeds() async throws {
        let f = try await makeFixture()
        let klyr = OtherMarketBroker.contract(for: "KLYR")
        let znth = OtherMarketBroker.contract(for: "ZNTH")
        #expect(f.store.market.needs(for: .watchlist).contains(.quote(klyr)))
        #expect(!f.store.market.isQuoteNeeded(znth))
        #expect(f.store.quote(for: znth) == nil)

        _ = await f.store.selectWatchlist(id: "funds")
        await f.store.market.settled()
        #expect(f.store.market.needs(for: .watchlist).contains(.quote(znth)))
        #expect(!f.store.market.isQuoteNeeded(klyr))
        #expect((await f.store.watchlistViewModel()).rows.map { $0.cells.first?.text } == ["3,115.80", "7.95"])

        await f.store.setSidebarVisible(false)
        #expect(f.store.market.needs(for: .watchlist).isEmpty)
        // Seen again within the three seconds for which a subscription outlives its reader, or not: the broker is told.
        f.clock.advance(seconds: 4)
        await f.store.market.settled()
        #expect(await !f.broker.activeQuoteContractIds().contains(znth.id))
        // A position keeps its quote whatever is on screen.
        #expect(await f.broker.activeQuoteContractIds().contains(OtherMarketBroker.contract(for: "QRNX").id))
        await f.close()
    }

    @Test("a broker that says nothing leaves dashes, and the start does not wait for it")
    func silentBroker() async throws {
        let f = try await makeFixture(mode: .silent, settles: false)
        let list = await f.store.watchlistViewModel()
        #expect(list.rows.map(\.symbol) == ["ZZTA", "QRNX", "KLYR"])
        #expect(list.rows[2].cells.first?.text == "\u{2014}")
        #expect(list.rows[2].companyName == "KLYR")
        #expect(list.rows[2].refusalText == nil)
        let strip = f.store.marketStrip
        #expect(strip.items.allSatisfy { $0.miniChart == nil })
        // The account and the positions have come: their figures stand.
        #expect(f.store.accountHeaderViewModel().tiles.first?.formattedValue == "184,501.00")
        await f.close()
    }

    @Test("a refusal is one sentence at the row, in the scan and in the search, in both languages")
    func refusals() async throws {
        let f = try await makeFixture(refuse: .contractMetadata)
        let row = try #require((await f.store.watchlistViewModel()).rows.last)
        #expect(row.symbol == "KLYR")
        #expect(row.refusalText == "IB Gateway does not send this (error 354: Not subscribed).")
        #expect(row.cells.first?.text == "\u{2014}")
        await f.close()

        let g = try await makeFixture(refuse: .runScanner, settings: KeelSettings(language: .simplifiedChinese))
        _ = await g.store.createWatchlistScanner(preset: .mostActive)
        await g.store.market.settled()
        let scan = await g.store.watchlistViewModel()
        #expect(scan.rows.isEmpty)
        #expect(scan.emptyText.contains("354"))
        #expect(scan.emptyText.hasPrefix("IB Gateway \u{4E0D}"))
        await g.close()

        let h = try await makeFixture(refuse: .searchSymbols)
        _ = await h.store.openWatchlistAddSymbolField()
        h.store.updateWatchlistAddQuery("BRMX")
        await h.store.market.settled()
        #expect((await h.store.watchlistViewModel()).addResultsPopover.emptyText.contains("354"))
        await h.close()
    }

    @Test("a scanner list takes its members and figures from the scan of the broker")
    func scannerList() async throws {
        let f = try await makeFixture()
        _ = try #require(await f.store.createWatchlistScanner(preset: .topPercentGainers))
        #expect((await f.store.watchlistViewModel()).emptyText == f.store.localizer.string("watchlist.scanWaiting"))
        await f.store.market.settled()
        let list = await f.store.watchlistViewModel()
        #expect(list.rows.map(\.symbol) == ["ZZTA", "QRNX", "VLTX", "KLYR", "BRMX", "ZNTH", "MVRK"])
        #expect(list.rows[2].cells.first?.text == "8.12")
        #expect(f.store.scannerName(code: WatchlistScannerPreset.topPercentGainers.rawValue) == "Top % gainers")
        expectNothingOfTheSample(String(describing: list), "scanner")
        await f.close()
    }

    @Test("the rows of a scan ask for prices only, and the one that is opened for its contract")
    func scannerRowsAskForNoDetails() async throws {
        let f = try await makeFixture()
        func withDetails() -> [String] { ["ZZTA", "QRNX", "VLTX", "KLYR", "BRMX", "ZNTH", "MVRK"].filter { f.store.market.facts($0).value != nil } }
        let before = withDetails()
        #expect(!before.contains("BRMX"))
        _ = try #require(await f.store.createWatchlistScanner(preset: .topPercentGainers))
        await f.store.market.settled()
        let rows = await f.store.watchlistViewModel().rows
        #expect(rows.first { $0.symbol == "BRMX" }?.cells.first?.text != KeelFormat.emDash)
        #expect(withDetails() == before, "fifty at once took the paper Gateway 83 seconds")
        await f.store.selectSymbol("BRMX", page: .trade, tradeSubView: .chart)
        await f.store.market.settled()
        #expect(withDetails().contains("BRMX"))
        await f.close()
    }

    // MARK: - Search

    @Test("a search shows the symbols of the lists at once and what IB finds after them")
    func search() async throws {
        let f = try await makeFixture()
        _ = await f.store.openWatchlistAddSymbolField()
        await f.store.market.settled()
        #expect(f.store.searchWatchlistCandidates(query: "z").map(\.symbol) == ["ZNTH", "ZZTA"])
        #expect(f.store.searchWatchlistCandidates(query: "brim").isEmpty)
        f.store.updateWatchlistAddQuery("brim")
        #expect(f.store.addSymbolEmptyText(query: "brim") == f.store.localizer.string("watchlist.searchingIB"))
        await f.store.market.settled()
        let popover = (await f.store.watchlistViewModel()).addResultsPopover
        #expect(popover.rows.map(\.symbol) == ["BRMX"])
        #expect(popover.rows.map(\.displayName) == ["Brimex Logistics Corp"])
        f.clock.advance(seconds: 2)
        f.store.updateWatchlistAddQuery("NVDA")
        await f.store.market.settled()
        #expect((await f.store.watchlistViewModel()).addResultsPopover.emptyText == f.store.localizer.format("watchlist.noMatchQuery", "NVDA"))
        await f.close()
    }

    @Test("Return before IB has answered adds the symbol when the answer comes, also while the next text is typed already")
    func returnBeforeTheAnswer() async throws {
        let f = try await makeFixture(firstStart: FirstStartContent(lists: Array(Self.ownLists.lists.prefix(1))))
        _ = await f.store.openWatchlistAddSymbolField()
        await f.store.market.settled()
        f.store.updateWatchlistAddQuery("BRMX")
        #expect(await f.store.commitWatchlistAddSymbol() == false)
        await f.store.market.settled()
        #expect(f.store.watchlists.first { $0.id == "mine" }?.symbols == ["ZZTA", "QRNX", "KLYR", "BRMX"])
        #expect(f.store.equityOrIndexQuote(forSymbol: "BRMX")?.last == 6.85)
        #expect(f.store.watchlistUIState.addQuery.isEmpty)

        // VLTX is known from a working order, so it stands at once; MVRK has to be found.
        #expect(f.store.searchWatchlistCandidates(query: "vlt").map(\.symbol) == ["VLTX"])
        f.clock.advance(seconds: 2)
        f.store.updateWatchlistAddQuery("Maver")
        #expect(await f.store.commitWatchlistAddSymbol() == false)
        #expect(f.store.watchlistUIState.addQuery.isEmpty, "the field is free for the next symbol")
        f.store.updateWatchlistAddQuery("Something else")
        f.clock.advance(seconds: 2)
        await f.store.market.settled()
        // The Return was for `Maver`; what is typed since was not sent, and stays (`PLAN.md` A102, REH-T7).
        #expect(f.store.watchlists.first { $0.id == "mine" }?.symbols == ["ZZTA", "QRNX", "KLYR", "BRMX", "MVRK"])
        #expect(f.store.watchlistUIState.addQuery == "Something else")
        await f.close()
    }

    // MARK: - Strip

    @Test("the strip shows the broker's indices, their charts, and the ETF of an index outside regular hours")
    func strip() async throws {
        var settings = KeelSettings()
        settings.showMarketStripMiniChart = true
        let f = try await makeFixture(settings: settings)
        let spx = try #require(f.store.marketStrip.items.first)
        #expect(spx.formattedLast == "6,820.40")
        #expect(spx.formattedChangePercent == "+0.37%")
        #expect(spx.name == Contract.builtInIndices.first { $0.symbol == "SPX" }?.name)
        #expect((spx.miniChart?.points.count ?? 0) == MarketStripViewModel.miniChartSampleCount)
        let vix = try #require(f.store.marketStrip.items.last)
        #expect(vix.isRising == false)
        #expect(vix.tone == .favorable)

        await f.broker.stepTick()
        await f.store.market.settled()
        #expect(f.store.marketStrip.items.first?.lastPrice != 6_820.40)

        f.clock.setNow(OtherMarketBroker.referenceTradeDate.easternDate(hour: 17, minute: 5))
        let evening = f.store.marketStrip
        #expect(evening.items.map(\.displaySymbol) == ["SPY", "QQQ", "IWM", "VIX"])
        #expect(evening.items.map(\.isClosed) == [false, false, false, true])
        await f.close()
    }

    @Test("a cell of the strip without a quote has dashes and no direction")
    func stripWithoutQuotes() {
        let strip = MarketStripViewModel.build(
            settings: KeelSettings(),
            timestamp: OtherMarketBroker.referenceNow,
            replayMoment: nil,
            instruments: ["SPX": MarketStripInstrument(contract: Contract.builtInIndices[0], refusal: "Refused.")]
        )
        #expect(strip.items.count == 4)
        #expect(strip.items.allSatisfy { $0.formattedLast == "\u{2014}" && $0.formattedChangePercent == "\u{2014}" })
        #expect(strip.items.allSatisfy { $0.tone == .neutral && $0.colorRole == .neutral && $0.lastPrice == nil })
        #expect(strip.items[0].tooltip == "Refused.")
    }

    @Test("a hidden strip needs nothing, a shown one the indices and their ETFs")
    func stripNeeds() async throws {
        let f = try await makeFixture()
        let needs = f.store.market.needs(for: .marketStrip)
        for index in Contract.builtInIndices { #expect(needs.contains(.quote(index))) }
        #expect(needs.contains(.facts("SPY")))
        try await f.store.setShowMarketStrip(false)
        #expect(f.store.market.needs(for: .marketStrip).isEmpty)
        await f.close()
    }

    // MARK: - Portfolio

    @Test("the Portfolio page shows the account and the positions of the broker, and the next figures after a step")
    func portfolio() async throws {
        let f = try await makeFixture()
        let page = await f.store.portfolioViewModel()
        #expect(page.accountHeader.tiles.first?.formattedValue == "184,501.00")
        #expect(f.store.toolbarStatus.account == OtherMarketBroker.accountId)
        #expect(page.accountHeader.marginOutlook.upcomingDayTrades.map(\.dayLabel) == ["Wed", "Thu", "Fri", "Mon"])
        // This account holds no option that expires: the part about it is not there (A116).
        #expect(page.accountHeader.marginOutlook.postExpirationTitle.isEmpty)
        let rows = f.store.currentPortfolioPositionRows()
        #expect(rows.map(\.underlyingSymbol).sorted() == ["QRNX", "ZZTA"])
        #expect(rows.first { $0.underlyingSymbol == "ZZTA" }?.lastPrice == 7.34)

        await f.broker.stepTick()
        await f.store.market.settled()
        #expect(f.store.currentPortfolioPositionRows().first { $0.underlyingSymbol == "ZZTA" }?.lastPrice == 7.40)
        await f.close()
    }

    @Test("the gallery draws the five-minute bars of the broker, and keeps an empty frame until they are there")
    func gallery() async throws {
        let f = try await makeFixture()
        let zzta = OtherMarketBroker.contract(for: "ZZTA")
        await f.broker.setRefusal(.gatewayError(code: 162, message: "No data"), for: .bars)
        f.store.setDisplayMode(.gallery, for: .portfolio)
        await f.store.market.settled()
        #expect(f.store.market.needs(for: .portfolioGallery).contains(.smallChart(zzta, extendedHours: true)))
        var tile = try #require((await f.store.portfolioViewModel()).gallery.tiles.first { $0.underlyingSymbol == "ZZTA" })
        #expect(tile.sparkline?.points.isEmpty == true)
        #expect(tile.headerRightText == "7.34")
        f.store.setDisplayMode(.list, for: .portfolio)
        #expect(f.store.market.needs(for: .portfolioGallery).isEmpty)
        await f.close()

        let g = try await makeFixture()
        g.store.setDisplayMode(.gallery, for: .portfolio)
        await g.store.market.settled()
        tile = try #require((await g.store.portfolioViewModel()).gallery.tiles.first { $0.underlyingSymbol == "ZZTA" })
        #expect(tile.sparkline?.points.count == 202)
        #expect(tile.changeText == "\u{25B2} +3.38%")
        await g.close()
    }

    @Test("before the account has come every figure is a dash")
    func accountBeforeArrival() async throws {
        let clock = TestClock(now: OtherMarketBroker.referenceNow)
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a18-early")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try KeelStore(
            broker: OtherMarketBroker(clock: clock), clock: clock, diskStore: DiskStore(rootDirectory: root), effects: .silent()
        )
        let header = store.accountHeaderViewModel()
        #expect(header.tiles.allSatisfy { $0.formattedValue == "\u{2014}" && $0.subtitle == nil })
        #expect(header.detailFigures.allSatisfy { $0.formattedValue == "\u{2014}" })
        #expect(header.freshnessStamp == "Waiting for the account from IB")
        #expect(store.toolbarStatus.account == nil)
    }

    // MARK: - Alerts

    @Test("a new alert has its quote before it is judged, also when the broker is silent about everything else")
    func newAlert() async throws {
        let f = try await makeFixture()
        let brmx = OtherMarketBroker.contract(for: "BRMX")
        let rule = try AlertRule(id: "brmx", subject: .symbol(brmx), condition: .priceAbove(9), createdAt: f.clock.now)
        try await f.store.addOrReplaceAlertRule(rule)
        #expect(f.store.quote(for: brmx)?.last == 6.85)
        #expect(f.store.market.needs(for: .alerts).contains(.alertQuote(brmx)))
        #expect(await f.broker.activeQuoteRoles()[brmx.id] == .alert)
        await f.store.market.settled()
        await f.close()

        let g = try await makeFixture(mode: .silent, settles: false)
        try await g.store.addOrReplaceAlertRule(rule)
        #expect(g.store.alertEngineState.rules.map(\.id) == ["brmx"])
        await g.close()
    }

    // MARK: - A Past Moment

    @Test("a replayed quote comes from the bars of that day and looks at nothing after its moment")
    func pastQuote() async throws {
        let f = try await makeFixture()
        let zzta = OtherMarketBroker.contract(for: "ZZTA")
        #expect(f.store.enterReplay(dayOffset: -1, relativeMinuteET: 600))
        #expect(f.store.quote(for: zzta) == nil)
        await f.store.market.settled()

        let moment = f.store.replayEngine.moment
        let key = MarketBarSeriesKey(contract: zzta, interval: .minute1, extendedHours: true, tradeDate: moment.tradeDate)
        let day = try #require(f.store.market.bars(key).value)
        let quote = try #require(f.store.quote(for: zzta))
        #expect(quote.last == BarStatistics.price(at: moment.timestamp, in: day))
        let before = day.filter { $0.timestamp < moment.timestamp }
        #expect((quote.high ?? .infinity) <= (before.map(\.high).max() ?? 0))
        #expect(quote.previousClose == f.store.market.close(of: zzta, before: moment.tradeDate))
        #expect(quote.bid == nil && quote.ask == nil)
        await f.close()
    }

    // MARK: - Bars and Beta

    @Test("the last five-minute bar follows the quote, the next one begins on time, and no trade of the evening joins the day")
    func smallChartBars() throws {
        let zzta = OtherMarketBroker.contract(for: "ZZTA")
        let key = MarketBarSeriesKey(contract: zzta, interval: .minute5)
        let start = OtherMarketBroker.referenceNow
        let store = SeriesStore()
        store.storeInitialBars(
            [Bar(timestamp: start, open: 7, high: 7.1, low: 6.9, close: 7, volume: 10, interval: .minute5, session: "rth")],
            for: key, asOf: start
        )
        func trade(_ price: Double, after seconds: TimeInterval) {
            _ = store.applyQuoteToNonLiveSeries(
                contractId: zzta.id,
                quote: Quote(symbol: "ZZTA", last: price, previousClose: 7, lastTradeTimestamp: start.addingTimeInterval(seconds)),
                asOf: start.addingTimeInterval(seconds)
            )
        }
        trade(7.3, after: 60)
        #expect(store.reading(for: key).value?.map(\.close) == [7.3])
        trade(7.5, after: 660)
        let bars = try #require(store.reading(for: key).value)
        #expect(bars.map(\.timestamp) == [start, start.addingTimeInterval(600)])
        #expect(bars.map(\.high) == [7.3, 7.5])
        trade(9, after: 7 * 3_600)
        #expect(store.reading(for: key).value?.map(\.close) == [7.3, 7.5])
    }

    @Test("beta is IB's figure, or worked out from the daily bars of the symbol and the benchmark")
    func beta() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let nvda = try #require(store.knownContract(forSymbol: "NVDA"))
        #expect(store.market.beta(of: nvda, against: nil) == store.market.facts(nvda).value?.beta)
        await store.shutdown()

        let f = try await makeFixture()
        let zzta = OtherMarketBroker.contract(for: "ZZTA")
        let znth = OtherMarketBroker.contract(for: "ZNTH")
        if f.store.market.facts(zzta).value?.beta == nil {
            #expect(f.store.market.beta(of: zzta, against: znth) == nil)
            f.store.market.setNeeds([.dailyHistory(zzta), .dailyHistory(znth)], for: .portfolio)
            await f.store.market.settled()
            #expect(f.store.market.beta(of: zzta, against: znth) != nil)
        }
        await f.close()
    }
}
