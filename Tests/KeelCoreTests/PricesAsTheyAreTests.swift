import Foundation
import KeelDomain
import KeelSimulate
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelCore

/// A stock at 0.4567 and a fill at 184.355 read the same in every part of the app (`PLAN.md` G05).
@MainActor
@Suite("KeelCore G05: prices as they are")
struct PricesAsTheyAreTests {
    private struct Market {
        let store: KeelStore
        let broker: OtherMarketBroker
        let cheap = OtherMarketBroker.contract(for: "ZZTA")
        let dear = OtherMarketBroker.contract(for: "QRNX")
    }

    /// 1,000 ZZTA at 0.4567, 100 QRNX of an average cost of 176.2033, and an option of each volatility.
    private func inMarket(_ language: SupportedLanguage = .english, _ body: (Market) async throws -> Void) async throws {
        let clock = TestClock(now: OtherMarketBroker.referenceNow)
        let broker = OtherMarketBroker(clock: clock)
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-g05")
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = try DiskStore(rootDirectory: root)
        try await disk.writeJSON(KeelSettings(language: language == .english ? .english : .simplifiedChinese), to: disk.settingsFileURL)
        let store = try KeelStore(
            broker: broker, clock: clock, diskStore: disk, effects: .silent(), firstStart: .empty
        )
        let market = Market(store: store, broker: broker)
        let id = OtherMarketBroker.accountId
        await broker.setPositions([
            try Position(id: "ZZTA", accountId: id, contract: market.cheap, quantity: 1_000, averagePrice: 0.41255, marketPrice: 0.4567, unrealizedPnL: 44.15),
            try Position(id: "QRNX", accountId: id, contract: market.dear, quantity: 100, averagePrice: 176.2033, marketPrice: 184.355, unrealizedPnL: 815.17),
            try Position(id: "calm", accountId: id, contract: option(100), quantity: 1, averagePrice: 2, marketPrice: 2.15,
                         greeks: OptionGreeks(impliedVolatility: 0.45, delta: 0.5)),
            try Position(id: "wild", accountId: id, contract: option(300), quantity: 1, averagePrice: 2, marketPrice: 2.15,
                         greeks: OptionGreeks(impliedVolatility: 2.5, delta: 0.5))
        ])
        try await store.start()
        await store.market.settled()
        await broker.emitQuote(for: market.cheap, lastPrice: 0.4567)
        await broker.emitQuote(for: market.dear, lastPrice: 184.355)
        await store.flushBrokerEvents()
        do { try await body(market) } catch {
            await store.shutdown()
            throw error
        }
        await store.shutdown()
    }

    private func option(_ strike: Double) throws -> Contract {
        try .option(underlying: "KLYR", expiry: "20270618", strike: strike, right: .call, conId: Int(strike) + 5_000)
    }

    private func order(_ market: Market, _ id: Int, _ type: String, limit: Double? = nil, aux: Double? = nil, cap: Double? = nil, status: IBOrderStatus = .submitted) throws -> Order {
        try Order(
            id: "o\(id)", orderId: id, accountId: OtherMarketBroker.accountId, contract: market.cheap, side: .sell, orderType: type,
            totalQuantity: 100, limitPrice: limit ?? cap, auxPrice: aux, tif: .gtc, status: status
        )
    }

    @Test("Positions: last, average cost, the values stay money, and the volatility of 250% is no guess")
    func positions() async throws {
        try await inMarket { market in
            for column in [PortfolioColumnId.averageCost, .impliedVolatility, .bid] { await market.store.setPortfolioColumnVisible(column, isVisible: true) }
            _ = await market.store.portfolioViewModel()
            await market.store.market.settled()
            for (strike, volatility) in [(100.0, 0.45), (300, 2.5)] {
                await market.broker.emit(.quoteUpdated(contractId: try option(strike).id, quote: Quote(
                    symbol: "KLYR", last: 2.15, bid: 2.1, ask: 2.2, greeks: OptionGreeks(impliedVolatility: volatility, delta: 0.5)
                )))
            }
            await market.store.flushBrokerEvents()
            let tab = await market.store.portfolioViewModel().positionsTab
            func text(_ id: String, _ column: PortfolioColumnId) throws -> String {
                let index = try #require(tab.headers.firstIndex { $0.columnId == column }, "\(column) is not shown")
                return try #require(tab.rows.first { $0.positionId == id }).cells[index - 1].text
            }
            try #expect(text("ZZTA", .last) == "0.4567")
            try #expect(text("ZZTA", .averageCost) == "0.4126")
            try #expect(text("QRNX", .last) == "184.3550")
            try #expect(text("QRNX", .averageCost) == "176.20")
            try #expect(text("ZZTA", .marketValue) == "456.70")
            try #expect(text("calm", .impliedVolatility) == "45.0%")
            try #expect(text("wild", .impliedVolatility) == "250.0%")
        }
    }

    @Test("Orders: title, price, distance, and the Relative of the language file", arguments: [SupportedLanguage.english, .simplifiedChinese])
    func orders(language: SupportedLanguage) async throws {
        try await inMarket(language) { market in
            for order in [
                try order(market, 1, "LMT", limit: 0.4777), try order(market, 2, "TRAIL", aux: 0.005), try order(market, 3, "REL", aux: 0.01, cap: 0.4444),
                try order(market, 4, "STP", aux: 0.4321, status: .preSubmitted)
            ] {
                await market.broker.emit(.orderUpdated(order))
            }
            await market.store.flushBrokerEvents()
            let rows = await market.store.portfolioViewModel().ordersTab.workingRows
            let limit = try #require(rows.first { $0.orderId == "o1" })
            #expect(limit.priceCellText == "0.4777" && limit.titleText.hasSuffix("0.4777"), "\(limit.titleText)")
            let trail = try #require(rows.first { $0.orderId == "o2" })
            #expect(trail.distanceText.contains("0.0050") && trail.titleText.contains("0.0050"), "\(trail.distanceText), \(trail.titleText)")
            #expect(trail.priceCellText == "0.4517", "\(trail.priceCellText)")
            let relative = try #require(rows.first { $0.orderId == "o3" })
            let word = language == .english ? "Rel" : "\u{76F8}\u{5BF9}"
            // The column State names the price that the stop waits for.
            let stop = try #require(rows.first { $0.orderId == "o4" })
            #expect(stop.statusDetailText.contains("(0.4321)") || stop.statusDetailText.contains("\u{FF08}0.4321\u{FF09}"), "\(stop.statusDetailText)")
            #expect(relative.priceCellText == "\(word) \u{2264} 0.4444", "\(relative.priceCellText)")
        }
    }

    @Test("The price of a cell that is opened is the price of the order: Return without a change changes nothing, an arrow goes one step")
    func cellEdit() async throws {
        try await inMarket { market in
            let store = market.store
            await market.broker.emit(.orderUpdated(try order(market, 1, "LMT", limit: 0.4777)))
            await store.flushBrokerEvents()
            #expect(store.beginPortfolioCellEdit(positionId: "ZZTA", column: .target))
            #expect(store.portfolioState.activeCellEdit?.text == "0.4777")
            #expect(await store.commitPortfolioCellEdit() == false)
            #expect(store.portfolioState.pendingModificationsByOrderId.isEmpty)

            #expect(store.beginPortfolioCellEdit(positionId: "ZZTA", column: .target))
            store.stepPortfolioCellEdit(direction: 1)
            let next = OrderPriceGrid.step(OrderPriceGrid.snap(0.4777, contract: market.cheap), direction: 1, contract: market.cheap)
            #expect(store.portfolioState.activeCellEdit?.text == KeelFormat.price(next))
            #expect(await store.commitPortfolioCellEdit())
            #expect(store.portfolioState.pendingModificationsByOrderId["o1"]?.displayPrice == next)
        }
    }

    @Test("A fill at 184.355: list, gallery, preview, Activity, notification and what is read aloud", arguments: [
        SupportedLanguage.english, .simplifiedChinese
    ])
    func fill(language: SupportedLanguage) async throws {
        try await inMarket(language) { market in
            let store = market.store
            await market.broker.emit(.executionRecorded(try OrderExecution(
                id: "f1", execId: "f1", orderId: 9, accountId: OtherMarketBroker.accountId, contract: market.dear, side: .buy, quantity: 10,
                price: 184.355, venue: "NASDAQ", timestamp: OtherMarketBroker.referenceNow.addingTimeInterval(-60), commission: 1
            )))
            await store.flushBrokerEvents()
            store.selectPortfolioTab(.filled)
            let page = await store.portfolioViewModel()
            #expect(page.filledTab.daySections.first?.rows.first?.priceText == "184.3550")
            #expect(page.filledTab.daySections.first?.rows.first?.commissionText == "1.00")
            #expect(page.ordersTab.doneTodayRows.first?.summaryLine.contains("184.3550") == true)

            store.setDisplayMode(.gallery, for: .portfolio)
            let tile = try #require(await store.portfolioViewModel().gallery.tiles.first)
            #expect(tile.lines.first?.rightValueText == "184.3550")

            let notice = try #require(store.notificationEntries.first { $0.id == "fill-f1" })
            #expect(notice.item.title.contains("184.3550"), "\(notice.item.title)")

            store.setSelection(.fill(id: "f1"))
            store.openPeek()
            let panel = String(describing: await store.settledPeekPanel())
            #expect(panel.contains("184.3550") && panel.firstMatch(of: /184\.3[56]\b/) == nil, "the preview rounds the price")
            store.closePeek()

            await store.selectSymbol("QRNX", page: .trade)
            store.selectTradeDetailTab(.activity)
            let activity = String(describing: await store.tradeDetailViewModel().activity)
            #expect(activity.contains("184.3550"), "\(activity)")
        }
    }

    @Test("The preview of a position names the last price and the average cost as the table does")
    func preview() async throws {
        try await inMarket { market in
            market.store.setSelection(.position(id: "QRNX"))
            market.store.openPeek()
            let dear = String(describing: await market.store.settledPeekPanel())
            #expect(dear.contains("184.3550") && dear.contains("176.20") && !dear.contains("176.2033"))
            market.store.setSelection(.position(id: "ZZTA"))
            let cheap = String(describing: await market.store.settledPeekPanel())
            #expect(cheap.contains("0.4567") && cheap.contains("0.4126"))
        }
    }

    @Test("Gallery: the percent stands beside the profit of a stock position alone, not of a stock with options")
    func gallery() async throws {
        try await inMarket { market in
            market.store.setDisplayMode(.gallery, for: .portfolio)
            let tiles = await market.store.portfolioViewModel().gallery.tiles
            let alone = try #require(tiles.first { $0.underlyingSymbol == "QRNX" })
            #expect(alone.headerRightText == "184.3550" && alone.averageCostLabel == "176.20")
            #expect(alone.statusOrPnLText.wholeMatch(of: /\+[\d,.]+ \+4\.63%/) != nil, "\(alone.statusOrPnLText)")
            let options = try #require(tiles.first { $0.underlyingSymbol == "KLYR" })
            #expect(!options.statusOrPnLText.contains("%"), "\(options.statusOrPnLText)")
        }
    }

    @Test("The note of a sent order names the price of its fill")
    func sentNote() throws {
        var note = SentOrderNote(orderId: "a", sentence: "Buy 10 QRNX")
        note.follow(open: [], completed: [], update: try Order(
            id: "a", orderId: 1, contract: OtherMarketBroker.contract(for: "QRNX"), side: .buy, orderType: "MKT", totalQuantity: 10,
            averageFillPrice: 184.355, status: .filled
        ))
        #expect(note.text(.english).contains("184.3550"))
    }

    // MARK: - Before a Connection

    @Test("After a reset every tab says that Keel is not connected; counts and sums are dashes; Connect brings the account")
    func notConnected() async throws {
        try await KeelStore.withStoreForNotConnected { store in
            #expect(await store.lockWorkspace())
            let lock = LockScreenViewModel(store: store)
            await lock.openReset()
            await lock.typeResetText("RESET")
            #expect(await lock.confirmReset())
            for tab in [PortfolioTabId.positions, .orders, .filled, .cancelled] {
                store.selectPortfolioTab(tab)
                let page = await store.portfolioViewModel()
                #expect(page.isNotConnectedYet && page.isAccountKnown)
                #expect(page.tabs.filter { $0.id != .history }.allSatisfy { $0.countText == KeelFormat.emDash }, "\(page.tabs.map(\.countText))")
                #expect(page.accountHeader.tiles.allSatisfy { $0.formattedValue == KeelFormat.emDash }, "\(page.accountHeader.tiles.map(\.formattedValue))")
                #expect(!store.isPreviewPossible)
            }
            store.selectPortfolioTab(.history)
            #expect(store.isPreviewPossible)
            await store.connectFromPortfolio()
            let page = await store.portfolioViewModel()
            #expect(!page.isNotConnectedYet && page.positionsTab.rows.isEmpty == false)
            #expect(page.tabs.first?.countText == "\(store.effectivePositions.count)")
        }
    }

    @Test("Before the first connection the page says the same, and Connect starts Keel; a lost connection keeps the last figures")
    func beforeTheFirstConnection() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(await store.portfolioViewModel().isNotConnectedYet)
        await store.connectFromPortfolio()
        #expect(store.isStarted && store.connectionState.isConnected)
        await store.setSimulatedConnection(up: false)
        let page = await store.portfolioViewModel()
        #expect(!page.isNotConnectedYet && !page.positionsTab.rows.isEmpty)
        await store.shutdown()
    }

    @Test("Two presses of Connect connect once")
    func twoPresses() async throws {
        let clock = TestClock(now: OtherMarketBroker.referenceNow)
        let broker = OtherMarketBroker(clock: clock)
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-g05")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try KeelStore(
            broker: broker, clock: clock, diskStore: try DiskStore(rootDirectory: root), effects: .silent(),
            firstStart: .empty
        )
        async let first: Void = store.connectFromPortfolio()
        async let second: Void = store.connectFromPortfolio()
        _ = await (first, second)
        #expect(store.isStarted)
        #expect(await broker.counts().connect == 1)
        await store.shutdown()
    }
}

private extension KeelStore {
    /// A store on the sample day that can be reset: its PIN exists, and the PIN goes with the reset.
    static func withStoreForNotConnected(_ body: (KeelStore) async throws -> Void) async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        do { try await body(store) } catch {
            await store.shutdown()
            throw error
        }
        await store.shutdown()
    }
}
