import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI
import KeelTestSupport

/// G05: prices with more than cents in the table, and Portfolio before a connection, in front of the real window.
@Suite("Using the app: prices as they are")
@MainActor
struct UsingPricesTests {
    @Test("0.4567 and 184.355 are read as 0.4567 and 184.36, the points of a column stand under each other, and 2,000% is not cut", arguments: [1_800.0, 960])
    func table(width: CGFloat) async throws {
        let app = try await WholeWorkspace()
        let held: [(symbol: String, quantity: Decimal, price: Double)] = [
            ("ZZTA", 1_000, 0.4567), ("QRNX", 100, 184.355), ("KLYR", 100, 52.31), ("BRMX", 400_000, 400),
        ]
        func hold(_ held: [(symbol: String, quantity: Decimal, price: Double)]) async throws {
            await app.broker.setPositions(try held.map {
                try Position(
                    id: $0.symbol, accountId: OtherMarketBroker.accountId, contract: OtherMarketBroker.contract(for: $0.symbol),
                    quantity: $0.quantity, averagePrice: $0.price + 1, marketPrice: $0.price, unrealizedPnL: 0
                )
            })
            for one in held { await app.broker.emitQuote(for: OtherMarketBroker.contract(for: one.symbol), lastPrice: one.price) }
        }
        try await hold(held)
        app.window.workspaceRootView.frame = CGRect(x: 0, y: 0, width: width, height: width == 960 ? 600 : 900)
        await app.store.navigate(to: .portfolio)
        await app.store.setPortfolioColumnVisible(.percentOfNetLiq, isVisible: true)
        await app.settle()

        let table = app.window.portfolioPageViewController.tableView
        let drawn = try drawnTexts(of: table)
        func place(_ text: String) throws -> DrawnText {
            try #require(drawn.first { $0.text == text }, "\(text) is not drawn: \(drawn.map(\.text).sorted())")
        }
        let rows = table.portfolioViewModel.positionsTab.rows.map(\.cells)
        let share = try #require(rows.flatMap { $0 }.first { $0.columnKey == PortfolioColumnId.percentOfNetLiq.rawValue && $0.text.contains(",") })
        let dear = try place("184.36"), cheap = try place("0.4567"), cents = try place("52.31")
        // The narrow window has no room for this column.
        for one in try [dear, cheap, cents] + (width > 1_000 ? [place(share.text)] : []) {
            #expect(one.neededSize.width <= one.availableSize.width + 0.5, "\(one.text) is cut: \(one.availableSize)")
        }
        // Two digits more stand behind the point below a dollar: that much earlier the other prices end.
        let digits = KeelTypography.measureSingleLine("00", font: KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)).width
        #expect(abs(cheap.availableSize.width - cents.availableSize.width - digits) < 1.5, "\(cheap.availableSize) \(cents.availableSize)")
        // The next trade is at a whole cent: the columns stay where they are.
        try await hold([("ZZTA", 1_000, 1.02), ("QRNX", 100, 184.36), ("KLYR", 100, 52.31), ("BRMX", 400_000, 400)])
        await app.settle()
        let next = try drawnTexts(of: table)
        #expect(next.contains { $0.text == "1.02" } && !next.contains { $0.text == "0.4567" })
        #expect(next.first { $0.text == "52.31" }?.availableSize == cents.availableSize)
        await app.close()
    }

    @Test("A115: from a dollar on no page shows a third decimal, and none of the four below it is cut: the list at the side, the chart, the preview, the tiles and the notifications", arguments: [1_440.0, 960])
    func nothingIsCut(width: CGFloat) async throws {
        let app = try await WholeWorkspace()
        let held = [("ZZTA", 0.4567), ("QRNX", 184.355), ("BRMX", 1_184.3551)]
        let contracts = held.map { (OtherMarketBroker.contract(for: $0.0), $0.1) }
        await app.broker.setPositions(try contracts.map {
            try Position(id: $0.symbol, accountId: OtherMarketBroker.accountId, contract: $0, quantity: 100, averagePrice: $1, marketPrice: $1, unrealizedPnL: 1)
        })
        for (contract, price) in contracts { await app.broker.emitQuote(for: contract, lastPrice: price) }
        for (index, one) in contracts.enumerated() {
            await app.broker.emit(.orderUpdated(try Order(
                id: "o\(index)", orderId: index + 1, accountId: OtherMarketBroker.accountId, contract: one.0, side: .sell, orderType: "LMT",
                totalQuantity: 100, limitPrice: one.1 + 0.0011, tif: .gtc, status: .submitted
            )))
            await app.broker.emit(.executionRecorded(try OrderExecution(
                id: "f\(index)", execId: "f\(index)", orderId: 90 + index, accountId: OtherMarketBroker.accountId, contract: one.0, side: .buy, quantity: 10,
                price: one.1, venue: "NASDAQ", timestamp: OtherMarketBroker.referenceNow.addingTimeInterval(-60), commission: 1
            )))
        }
        app.window.workspaceRootView.frame = CGRect(x: 0, y: 0, width: width, height: width == 960 ? 600 : 900)
        let price = /\.\d{4}\b/
        var seen = 0
        // The owner, 2026-12-24: "For amounts it is enough to show two decimals."
        let tooFine = /[1-9][\d,]*\.\d{3,}/
        func look(_ place: String, isAlwaysCheap: Bool = true) async throws {
            await app.settle()
            let all = try drawnTexts(of: app.window.workspaceRootView)
            for one in all where one.text.contains(tooFine) { Issue.record("\(place): \(one.text) has more than two decimals") }
            let texts = all.filter { $0.text.contains(price) }
            seen += texts.count
            for one in texts {
                // Under A165, an order chip beside a symbol in the narrow docked preview shortens in place (full in tooltip & Orders).
                let isShortenedDockedChip = place == "preview" && width <= 960 && one.text.hasPrefix("Sell limit ") && one.availableSize.height <= 24
                if isShortenedDockedChip { continue }
                #expect(!one.isCutOff, "\(place): \(one.text) needs \(one.neededSize), has \(one.availableSize)")
            }
            #expect(!texts.isEmpty || !isAlwaysCheap, "\(place)")
        }
        for (contract, _) in contracts {
            await app.store.selectSymbol(contract.symbol, page: .trade, tradeSubView: .chart)
            for tab in [TradeDetailTabId.facts, .activity] {
                app.store.selectTradeDetailTab(tab)
                try await look("trade \(contract.symbol) \(tab)", isAlwaysCheap: contract.symbol == "ZZTA")
            }
        }
        await app.store.navigate(to: .portfolio)
        for tab in [PortfolioTabId.positions, .orders, .filled] {
            app.store.selectPortfolioTab(tab)
            for mode in [WorkspaceDisplayMode.list, .gallery] {
                app.store.setDisplayMode(mode, for: .portfolio)
                try await look("portfolio \(tab) \(mode)")
            }
        }
        app.store.selectPortfolioTab(.positions)
        app.store.setDisplayMode(.list, for: .portfolio)
        app.store.setSelection(.position(id: "BRMX"))
        app.store.openPeek()
        for _ in 0..<20 where try !drawnTexts(of: app.window.workspaceRootView).contains(where: { $0.text.contains("1,184.36 \u{00D7}") }) {
            await app.settle()
        }
        #expect(try drawnTexts(of: app.window.workspaceRootView).contains { $0.text.contains("1,184.36 \u{00D7}") })
        try await look("preview", isAlwaysCheap: false)
        app.store.closePeek()
        for page in [WorkspacePageId.charts, .notifications, .portfolio] {
            await app.store.navigate(to: page)
            try await look("\(page)", isAlwaysCheap: false)
        }
        #expect(seen > 10)
        await app.close()
    }

    @Test("A115: under the book stands what is missing, and neither it nor the name of an exchange is cut, in Trade and in the order window", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ], [1_440.0, 960])
    func bookIsReadWhole(language: AppLanguageChoice, width: CGFloat) async throws {
        let app = try await WholeWorkspace()
        try await app.store.setLanguage(language)
        app.window.workspaceRootView.frame = CGRect(x: 0, y: 0, width: width, height: 900)
        let contract = OtherMarketBroker.contract(for: "ZZTA")
        await app.broker.emitQuote(for: contract, lastPrice: 1_184.36)
        func level(_ price: Double, _ venue: String) -> DepthLevel { DepthLevel(price: price, size: 1_200, marketMaker: venue) }
        let book = OrderBookSnapshot(
            symbol: contract.symbol,
            bids: [level(1_184.35, "DRCTEDGE"), level(1_184.34, "NYSENAT")], asks: [level(1_184.37, "NASDAQ"), level(1_184.38, "DRCTEDGE")],
            isFullDepthSubscribed: true, note: "Without the depth of BATS, NASDAQ, ARCA, BEX, NYSE. Best bid and ask only: 15 more."
        )
        func look(_ place: String) async throws {
            var texts: Set<DrawnText> = []
            for _ in 0..<20 {
                await app.broker.emit(.depthUpdated(contractId: contract.id, book: book))
                await app.settle()
                texts = try drawnTexts(of: app.window.workspaceRootView)
                if texts.contains(where: { $0.text.contains("BATS") }) { break }
            }
            let ours = texts.filter { $0.text.contains("BATS") || $0.text == "DRCTEDGE" || $0.text == "Direct Edge" || $0.text == "NYSENAT" }
            let note = try #require(ours.first { $0.text.contains("BATS") }, "\(place): the line is not there")
            #expect(note.text.contains("15") && note.text.contains("NYSE") && (language == .english) == note.text.contains("Without"), "\(place): \(note.text)")
            #expect(ours.count >= 3, "\(place): \(ours.map(\.text))")
            for one in ours { #expect(!one.isCutOff, "\(place): \(one.text) needs \(one.neededSize), has \(one.availableSize)") }
        }
        app.store.selectTradeDetailTab(.book)
        try await look("Trade")
        #expect(await app.store.openOrderTicket(for: contract, side: .buy))
        try await look("the order window")
        await app.close()
    }

    private func drawnTexts(of view: NSView) throws -> Set<DrawnText> {
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        DrawnTextRecorder.start()
        view.cacheDisplay(in: view.bounds, to: picture)
        return DrawnTextRecorder.stop()
    }

    @Test("After a reset each tab says that Keel is not connected, and Connect in the line above the pages brings the account back")
    func notConnected() async throws {
        try await AppUser.opensKeel { user in
            #expect(await user.store.lockWorkspace())
            let lock = LockScreenViewModel(store: user.store)
            await lock.openReset()
            await lock.typeResetText("RESET")
            #expect(await lock.confirmReset())
            #expect(await user.waits { !user.store.isLocked })
            await user.settle()
            for tab in ["Orders", "Filled", "Cancelled", "Positions"] {
                try await user.click(.named(tab, in: KeelTabBar.self))
                #expect(await user.nowSees("Not connected"), "\(tab)")
                #expect(!user.drawnTexts().contains { $0.text.hasPrefix("No positions yet") || $0.text.hasPrefix("No working orders") })
            }
            try await user.click("Connect")
            #expect(await user.waits { user.store.connectionState.isConnected })
            #expect(await user.nowSees(.row("NVDA", in: PortfolioTableView.self)))
            #expect(await user.nowMisses("Not connected"))
        }
    }
}
