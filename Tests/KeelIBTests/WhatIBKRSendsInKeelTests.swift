import Foundation
@testable import KeelCore
import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelStorage
import Testing

/// A92 as the person meets it: Keel itself over the broker of IB Gateway and the mock gateway.
@Suite("A92: what IBKR sends, in Keel", .timeLimit(.minutes(2)))
@MainActor
struct WhatIBKRSendsInKeelTests {
    @MainActor private struct Desk {
        let rig: BrokerRig
        let store: KeelStore
        let root: URL

        init(_ scenario: WireScenario = WireScenarioBuilder.paperDay(), root old: URL? = nil, hasHistory: Bool = true) async throws {
            rig = await BrokerRig(scenario)
            if !hasHistory { await rig.gateway.setHistoryFarm(isConnected: false) }
            (store, root) = try await KeelStore.makeIsolated(broker: rig.broker, clock: rig.clock, rootDirectory: old)
            try await store.start()
        }

        func openFacts(_ symbol: String) async throws {
            await store.selectSymbol(symbol, page: .trade, tradeSubView: .chart)
            store.selectTradeDetailTab(.facts)
            try await rig.until("the facts of \(symbol) are there") {
                store.syncTradeDetailNeeds(isVisible: true)
                return store.market.facts(symbol).isReady && store.market.quote(symbol: symbol).value?.last != nil
            }
        }

        var facts: TradeFactsViewModel { store.tradeDetailViewModelImmediate(box: ChartBox(x: 0, y: 0, width: 900, height: 420)).facts }

        func value(_ id: String) -> String? { facts.sections.flatMap(\.rows).first { $0.id == id }?.value }

        func end(keepingFiles: Bool = false) async {
            await store.shutdown()
            await rig.gateway.shutDown()
            if !keepingFiles { try? FileManager.default.removeItem(at: root) }
        }
    }

    private func scenario(_ change: (inout WireInstrument) -> Void, of symbol: String = "AAPL") throws -> WireScenario {
        var scenario = WireScenarioBuilder.paperDay()
        let id = try #require(scenario.instrument(symbol)?.id)
        change(&scenario.instruments[id]!)
        return scenario
    }

    // MARK: - Dividend

    @Test("A dividend that comes after the facts stands in them, and is there again after a restart")
    func dividend() async throws {
        let quiet = try scenario { $0.dividends = "" }
        let desk = try await Desk(quiet)
        try await desk.openFacts("AAPL")
        #expect(desk.value("evt:divNone") == KeelFormat.emDash, "Nobody has said that none is expected.")
        await desk.rig.gateway.change("AAPL") { $0.dividends = "0.83,0.92,20270219,0.23" }
        try await desk.rig.until("the date stands in the facts") { desk.value("evt:div")?.contains("0.23") == true }
        try await desk.rig.until("it is on the disk") {
            try await desk.store.diskStore.allCachedContracts().contains { $0.facts?.dividendReport?.next?.nextAmount == 0.23 }
        }
        await desk.end(keepingFiles: true)

        let again = try await Desk(quiet, root: desk.root)
        try await again.openFacts("AAPL")
        #expect(again.value("evt:div")?.contains("0.23") == true, "The Gateway of the second run has not said a word about it.")
        await again.end()
    }

    @Test("None expected is said only when IBKR said so")
    func noDividend() async throws {
        let desk = try await Desk(scenario { $0.dividends = "0.83,0.92,," })
        try await desk.openFacts("AAPL")
        try await desk.rig.until("IBKR's word is there") { desk.value("evt:divNone") == Localizer.english.string("tradeDetail.fact.dividendNone") }
        #expect(desk.value("evt:yield") != nil)
        await desk.end()
    }

    @Test("A borrow fee that IBKR could not answer is asked for again, as long as somebody reads the facts")
    func borrowFeeLater() async throws {
        let desk = try await Desk(hasHistory: false)
        try await desk.openFacts("AAPL")
        let first = try #require(desk.store.market.facts("AAPL").value)
        #expect(first.borrowFeeRate == nil && first.isBorrowFeeOpen == true)
        await desk.rig.gateway.setHistoryFarm(isConnected: true)
        try await desk.rig.until("the fee is there") { desk.store.market.facts("AAPL").value?.borrowFeeRate == 0.25 }
        #expect(desk.store.market.facts("AAPL").value?.isBorrowFeeOpen != true)
        await desk.end()
    }

    // MARK: - Auction and value of a fund

    @Test("The auction has a row once its figures have come, and nothing promises it before")
    func auction() async throws {
        let desk = try await Desk()
        try await desk.openFacts("AAPL")
        try await desk.rig.until("the line asks for it") {
            await desk.rig.gateway.requests(named: "MarketDataRequest").contains { $0.text("genericTickList").contains("225") }
        }
        #expect(!desk.facts.sections.contains { $0.id == "auction" })
        await desk.rig.gateway.change("AAPL") { $0.auction = WireAuction(shares: 2_100_000, price: 243.05, imbalance: 310_000) }
        try await desk.rig.until("the row has all its parts, which come one by one") { desk.value("auction:ind")?.contains("imbalance") == true }
        #expect(desk.value("auction:ind") == "2.10M at 243.05 \u{00B7} imbalance 310.0K")
        await desk.end()
    }

    @Test("A fund has a row for its value once it has come, and none before")
    func fundValue() async throws {
        let desk = try await Desk()
        try await desk.openFacts("SPY")
        #expect(desk.value("price:nav") == nil)
        try await desk.rig.until("the line asks for it") {
            await desk.rig.gateway.requests(named: "MarketDataRequest").contains { $0.text("genericTickList").contains("577") }
        }
        await desk.rig.gateway.change("SPY") { $0.indicativeValue = $0.quote.last }
        try await desk.rig.until("the row is there") { desk.value("price:nav") != nil }
        await desk.end()
    }

    // MARK: - Earnings

    @Test("The estimated date of the earnings stands in the facts, once a day, and is kept")
    func earnings() async throws {
        var market = WireScenarioBuilder.paperDay()
        let day = market.calendar.tradeDate(at: market.moment).addingCalendarDays(52)
        let id = try #require(market.instrument("AAPL")?.id)
        market.instruments[id]?.earningsAt = day.easternDate(minuteOfDay: 960)
        let desk = try await Desk(market)
        try await desk.openFacts("AAPL")
        try await desk.rig.until("the date is there") { desk.value("evt:earn")?.contains("(") == true }
        #expect(desk.value("evt:earn")?.contains(day.shortLabel) == true, "\(desk.value("evt:earn") ?? "")")
        let scans = await desk.rig.gateway.requests(named: "ScannerSubscriptionRequest").count
        // Closed and opened again: the answer of the day is there.
        desk.store.syncTradeDetailNeeds(isVisible: false)
        try await desk.openFacts("AAPL")
        desk.rig.clock.advance(by: .seconds(30))
        #expect(await desk.rig.gateway.requests(named: "ScannerSubscriptionRequest").count == scans)
        // Expiries after the date carry it, those before it do not.
        let chain = desk.store.chainEnvironment(for: BrokerRig.apple)
        #expect(chain.earnings?.fallsBefore(day.addingCalendarDays(1)) == true && chain.earnings?.fallsBefore(day.addingCalendarDays(-1)) == false)
        try await desk.rig.until("it is on the disk") {
            try await desk.store.diskStore.allCachedContracts().contains { $0.facts?.earningsSearch?.day == day }
        }
        await desk.end()
    }

    @Test("An estimate without an hour reads right in the preview, in both languages")
    func previewWords() {
        let chinese = PeekWording(localizer: Localizer(language: .simplifiedChinese), now: TestClock.canonicalNow)
        let (day, hour) = (chinese.text("Jan 25 (est.)"), chinese.text("Jan 25, after close (est.)"))
        #expect(!day.contains("est") && !day.contains("Jan") && !hour.contains("est") && !hour.contains("close"), "\(day), \(hour)")
        #expect(PeekWording(localizer: .english, now: TestClock.canonicalNow).text("Jan 25 (est.)") == "Jan 25 (est.)")
    }

    @Test("What the scan does not find is a dash")
    func noEarnings() async throws {
        let desk = try await Desk()
        try await desk.openFacts("AAPL")
        try await desk.rig.until("the search is over") { desk.store.market.facts("AAPL").value?.earningsSearch != nil }
        #expect(desk.value("evt:earn") == KeelFormat.emDash)
        await desk.end()
    }

    // MARK: - Scanner lists

    @Test("The figure of a scanner list comes from the quote of its row, follows it, and is sorted with the missing ones last")
    func scannerFigure() async throws {
        let desk = try await Desk()
        let preset = WatchlistScannerPreset.mostActive
        let list = try #require(await desk.store.createWatchlistScanner(preset: preset))
        _ = await desk.store.selectWatchlist(id: list.id)
        var rows: [WatchlistSymbolRowViewModel] = []
        try await desk.rig.until("every row has its figure") {
            desk.store.updateMarketNeeds()
            rows = await desk.store.watchlistViewModel(containerWidth: 300).rows
            return rows.count > 3 && rows.allSatisfy { $0.cells.contains { $0.isScannerFigure && $0.text != KeelFormat.emDash } }
        }
        for row in rows {
            let volume = try #require(desk.store.market.quote(symbol: row.symbol).value?.volume)
            #expect(row.cells.first { $0.isScannerFigure }?.text == preset.formatScannerFigure(Double(volume)))
        }
        let expected = rows.map { desk.store.market.quote(symbol: $0.symbol).value?.volume ?? 0 }
        for ascending in [true, false] {
            await desk.store.sortWatchlist(WatchlistSortState(field: .scannerFigure, ascending: ascending), forListId: list.id)
            let sorted = await desk.store.watchlistViewModel(containerWidth: 300).rows.compactMap { desk.store.market.quote(symbol: $0.symbol).value?.volume }
            #expect(sorted == expected.sorted { ascending ? $0 < $1 : $0 > $1 }, "ascending: \(ascending)")
        }
        // The next quote of a row moves its figure.
        let first = try #require(rows.first?.symbol)
        let old = try #require(desk.store.market.quote(symbol: first).value?.volume)
        await desk.rig.gateway.trade(first, price: desk.store.market.quote(symbol: first).value?.last ?? 1, size: 5_000_000)
        try await desk.rig.until("the volume has grown") { (desk.store.market.quote(symbol: first).value?.volume ?? 0) > old }
        let grown = try #require(desk.store.market.quote(symbol: first).value?.volume)
        let row = await desk.store.watchlistViewModel(containerWidth: 300).rows.first { $0.symbol == first }
        #expect(row?.cells.first { $0.isScannerFigure }?.text == preset.formatScannerFigure(Double(grown)))
        await desk.end()
    }

    @Test("A row without a figure has a dash and stands last, whichever way the list is sorted")
    func missingFigureLast() async throws {
        var market = WireScenarioBuilder.paperDay()
        let mute = try #require(market.instrument("KO")?.id)
        market.instruments[mute]?.access = .none
        let desk = try await Desk(market)
        let list = try #require(await desk.store.createWatchlistScanner(preset: .mostActive))
        _ = await desk.store.selectWatchlist(id: list.id)
        for ascending in [true, false] {
            await desk.store.sortWatchlist(WatchlistSortState(field: .scannerFigure, ascending: ascending), forListId: list.id)
            var rows: [WatchlistSymbolRowViewModel] = []
            try await desk.rig.until("all but one have their figure") {
                desk.store.updateMarketNeeds()
                rows = await desk.store.watchlistViewModel(containerWidth: 300).rows
                return rows.count > 3 && rows.count { $0.cells.contains { $0.isScannerFigure && $0.text == KeelFormat.emDash } } == 1
            }
            #expect(rows.last?.symbol == "KO", "ascending: \(ascending), \(rows.map(\.symbol))")
        }
        await desk.end()
    }

    @Test("The figure of each of the four scanners")
    func figures() {
        let quote = Quote(
            symbol: "AAPL", last: 110, open: 105, previousClose: 100, volume: 3_000_000, averageVolume: 1_500_000, optionImpliedVolatility: 0.42
        )
        #expect(WatchlistScannerPreset.mostActive.figure(of: quote, fallback: nil) == 3_000_000)
        #expect(WatchlistScannerPreset.hotByVolume.figure(of: quote, fallback: nil) == 2)
        #expect(abs((WatchlistScannerPreset.gapUpAtOpen.figure(of: quote, fallback: nil) ?? 0) - 5) < 0.0001)
        #expect(WatchlistScannerPreset.highestOptionIV.figure(of: quote, fallback: nil) == 0.42)
        for preset in WatchlistScannerPreset.allCases { #expect(preset.figure(of: nil, fallback: nil) == nil) }
    }

    // MARK: - Exchanges and book

    @Test("The line under the book names the exchanges of IBKR's ticks, and is missing without them")
    func venues() async throws {
        let desk = try await Desk()
        #expect(desk.store.venuesLine(of: try Contract.stock("ZZZZ")) == nil)
        await desk.rig.gateway.setBook("AAPL", bids: [.init(239, 100, "IEX")], asks: [.init(241, 100, "IEX")])
        try await desk.openFacts("AAPL")
        try await desk.rig.until("the letters are known") { desk.store.venuesLine(of: BrokerRig.apple)?.contains("NASDAQ") == true }
        let line = try #require(desk.store.venuesLine(of: BrokerRig.apple))
        #expect(line.hasPrefix("At bid: NASDAQ") && !line.contains("IEX"), "\(line)")
        await desk.end()
    }

    // MARK: - The cap on a price

    @Test("The row of an order says that IBKR capped its price, in both languages, until the cap is gone")
    func cap() async throws {
        let desk = try await Desk()
        let order = try await desk.store.placeOrder(
            BrokerOrderRequest(contract: BrokerRig.apple, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 200)
        )
        let number = try #require(await desk.rig.gateway.book.working.last?.orderId)
        func text() async -> String? {
            await desk.store.portfolioViewModel().ordersTab.workingRows.first { $0.orderId == order.id }?.statusDetailText
        }
        await desk.rig.gateway.capPrice(ofOrder: number, at: 181.2)
        try await desk.rig.until("the row says it") { await text()?.contains("181.20") == true }
        let chinese = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: desk.rig.clock.now)
        let sentence = chinese.line("IBKR capped this order\u{2019}s price at 181.20; it may not fill")
        #expect(sentence.contains("181.20") && !sentence.contains("capped"), "\(sentence)")
        await desk.rig.gateway.capPrice(ofOrder: number, at: 0)
        try await desk.rig.until("the row says it no more") { await text()?.contains("181.20") == false }
        await desk.end()
    }
}
