import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// `PLAN.md` A122 through the real window: the ring and the keys, the states of a price, and what jumped or lay on something else.
@Suite("Using what the testers found on Trade", .serialized)
@MainActor
struct UsingWhatTestersFoundOnTradeTests {
    private static let halted = Localizer.english.string("trade.halted")
    private static let delayed = Localizer.english.string("trade.delayedBadge")

    private func head(_ user: AppUser) throws -> TradeQuoteHeaderView {
        try #require(user.sight.views(of: TradeQuoteHeaderView.self).first as? TradeQuoteHeaderView)
    }

    private func detail(_ user: AppUser) -> TradeDetailViewModel {
        user.store.tradeDetailViewModelImmediate(box: ChartBox(x: 0, y: 0, width: 600, height: 160))
    }

    /// The market goes on beside the test, so the state of the price is said again with every look.
    private func waits(
        _ user: AppUser, _ symbol: String, isHalted: Bool = true, kind: MarketDataFeedKind = .live, until isSo: @MainActor () -> Bool
    ) async throws -> Bool {
        let contract = try #require(user.store.equityOrIndexContract(forSymbol: symbol))
        let last = try #require(user.store.quote(for: contract)?.last)
        return await user.waits {
            if isSo() { return true }
            user.broker.publishForTests([.quoteUpdated(contractId: contract.id, quote: Quote(
                symbol: symbol, last: last, bid: last - 0.01, ask: last + 0.01, previousClose: last - 2, isHalted: isHalted,
                feedKind: kind, lastTradeTimestamp: user.clock.now
            ))])
            return false
        }
    }

    // MARK: 1: the ring and the keys

    @Test("PRF-trade-1: a symbol outside the list leaves the gallery without a ring; after Space the ring, the preview and B are one stock")
    func ringAndKeys() async throws {
        try await AppUser.opensKeel { user in
            #expect(!user.symbolsOfList.contains("IWM"))
            await user.press("k", .command)
            await user.type("IWM")
            await user.press(.return)
            #expect(await user.waits { user.store.navigation.activeSymbol == "IWM" && user.store.navigation.page == .trade })
            try await user.chooses("View", "as Gallery")
            let gallery = user.controller.tradePageViewController.galleryView
            #expect(await user.waits { !gallery.isHiddenOrHasHiddenAncestor })
            @MainActor func rings() -> [String] { user.store.tradeGalleryViewModelImmediate().tiles.filter(\.isSelected).map(\.symbol) }
            #expect(rings().isEmpty, "IWM has no tile")
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen && rings().count == 1 })
            let ring = try #require(rings().first)
            #expect(user.store.peekPanelViewModel().head.eyebrowBold == ring)
            await user.press(.right)
            #expect(await user.waits { rings().first.map { $0 != ring } ?? false }, "the arrow moves the ring")
            let next = try #require(rings().first)
            await user.press(.space)
            #expect(await user.waits { !user.store.overlays.isPeekOpen })
            #expect(rings() == [next])
            await user.press("b")
            #expect(await user.waits { user.draft != nil })
            #expect(user.draft?.contract.symbol == next && user.draft?.side == .buy)
        }
    }

    @Test("PRF-trade-2: with the gallery open a search and a double click on a row of the list show the chart")
    func opensTheChart() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.chooses("View", "as Gallery")
            await user.press("k", .command)
            await user.type("IWM")
            await user.press(.return)
            #expect(await user.waits { user.store.navigation.activeSymbol == "IWM" && user.store.navigation.tradeDisplayMode == .list })
            #expect(await user.nowSees(.kind(TradeQuoteHeaderView.self)))
            #expect(await user.waits { (try? head(user))?.displayModel?.symbol == "IWM" })
            try await user.chooses("View", "as Gallery")
            try await user.doubleClick(.row("AAPL", in: ListPaneView.self))
            #expect(await user.waits { user.store.navigation.activeSymbol == "AAPL" && user.store.navigation.tradeDisplayMode == .list })
            // From Portfolio too: a row with Return.
            try await user.chooses("View", "as Gallery")
            await user.press("1", .command)
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.return)
            #expect(await user.waits { user.store.navigation.page == .trade && user.store.navigation.activeSymbol == "NVDA" })
            #expect(user.store.navigation.tradeDisplayMode == .list)
        }
    }

    @Test("PRF-trade-2: a tile of Charts and one of Portfolio show the chart of their stock with Return")
    func tilesOpenTheChart() async throws {
        try await AppUser.opensKeel { user in
            @MainActor func isChart(of symbol: String) -> Bool {
                let place = user.store.navigation
                return place.page == .trade && place.activeSymbol == symbol && place.tradeDisplayMode == .list && place.tradeSubView == .chart
            }
            // Trade was left on the chain of options, and its chart as a gallery.
            try await user.chooses("Trade", "Option Chain")
            user.store.setDisplayMode(.gallery, for: .trade)
            await user.press("3", .command)
            await user.settle()
            await user.press(.right)
            let grid = await user.store.chartsGridViewModel()
            let chosen = try #require(grid.tiles.first(where: \.isSelected)?.symbol)
            await user.press(.return)
            #expect(await user.waits { isChart(of: chosen) }, "\(chosen): \(user.store.navigation)")

            user.store.setDisplayMode(.gallery, for: .trade)
            await user.press("1", .command)
            user.store.setDisplayMode(.gallery, for: .portfolio)
            await user.settle()
            let tile = try #require(await user.store.portfolioViewModel().gallery.tiles.dropFirst().first)
            user.store.setSelection(tile.selectionTarget)
            await user.settle()
            await user.press(.return)
            #expect(await user.waits { isChart(of: tile.underlyingSymbol) }, "\(tile.underlyingSymbol): \(user.store.navigation)")
        }
    }

    // MARK: 2: the states of a price

    @Test("PRF-trade-4: Halted and Delayed stand in the head at every width, beside the docked preview too", arguments: [1440.0, 1100, 960])
    func badgesInTheHead(width: Double) async throws {
        try await AppUser.opensKeel(width: width) { user in
            await user.press("2", .command)
            let head = try head(user), symbol = user.store.navigation.activeSymbol
            for opensPreview in [false, true] {
                if opensPreview {
                    await user.press(.space)
                    #expect(await user.waits { user.store.overlays.isPeekOpen })
                    await user.settle()
                }
                for (isHalted, kind, badge) in [(true, MarketDataFeedKind.live, "Hal"), (false, .delayed, "Del")] {
                    #expect(try await waits(user, symbol, isHalted: isHalted, kind: kind) {
                        head.display()
                        return head.shownBadges.contains { $0.hasPrefix(badge) }
                    }, "\(badge) at \(width), preview \(opensPreview): \(head.shownBadges), \(head.trailingControlsStartX) points for \(head.shownChange)")
                    #expect(head.drawnEnd <= head.trailingControlsStartX, "\(head.drawnEnd) of \(head.trailingControlsStartX)")
                }
            }
        }
    }

    @Test("PRF-trade-7: the list, the gallery, Charts and the option chain say that a stock is halted")
    func haltedEverywhere() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("Trade", "Option Chain")
            let symbol = user.store.navigation.activeSymbol
            let chain = user.controller.tradePageViewController.optionChainViewController
            #expect(try await waits(user, symbol) { user.drawnTexts(in: chain.view).contains { $0.text == Self.halted } })
            let list = user.store.isSidebarVisible ? user.controller.sidebarViewController.listPaneView : user.controller.tradePageViewController.listPaneView
            #expect(try await waits(user, symbol) { list.markTips(ofSymbol: symbol).contains(Localizer.english.haltedHelp(symbol)) })
            await user.store.selectSymbol(symbol, page: .trade, tradeSubView: .chart)
            try await user.chooses("View", "as Gallery")
            let gallery = user.controller.tradePageViewController.galleryView
            #expect(try await waits(user, symbol) { user.drawnTexts(in: gallery).contains { $0.text == Self.halted } })
            let name = try #require(user.drawnTexts(in: gallery).first { $0.text == symbol })
            #expect(!name.isCutOff, "the mark leaves the symbol whole: \(name)")
            await user.press("3", .command)
            let grid = user.controller.chartsPageViewController.gridView
            #expect(try await waits(user, symbol) { user.drawnTexts(in: grid).contains { $0.text == Self.halted } })
        }
    }

    @Test("PRF-trade-7: Halted stands beside the price of the chain at every width; the name gives way", arguments: [960.0, 1100])
    func haltedInTheNarrowChain(width: Double) async throws {
        try await AppUser.opensKeel(width: width) { user in
            try await user.chooses("Trade", "Option Chain")
            let symbol = user.store.navigation.activeSymbol
            let chain = user.controller.tradePageViewController.optionChainViewController
            #expect(try await waits(user, symbol) { user.drawnTexts(in: chain.view).contains { $0.text == Self.halted } }, "\(width)")
            let texts = user.drawnTexts(in: chain.view), tag = try #require(texts.first { $0.text == Self.halted })
            #expect(!tag.isCutOff && texts.contains { $0.text == symbol })
            #expect(texts.contains { $0.text.contains("%)") && !$0.isCutOff }, "the change is the last to go: \(texts.prefix(6).map(\.text))")
        }
    }

    @Test("PRF-trade-5: a tile of Charts without a change in its price is red below the close before and green above it")
    func colourOfATile() async throws {
        try await AppUser.opensKeel { user in
            await user.press("3", .command)
            let store = user.store
            #expect(await user.waits { !store.chartsGridState.activeSetId.isEmpty })
            let tiles = await store.chartsGridViewModel().tiles
            for tile in tiles {
                guard let change = store.chartQuote(forSymbol: tile.symbol)?.change, change != 0, !tile.symbol.hasPrefix("VIX") else { continue }
                #expect(tile.lineTone == (change < 0 ? .negative : .positive), "\(tile.symbol) \(change)")
            }
            let symbol = try #require(tiles.first { !$0.bars.isEmpty }?.symbol)
            let contract = try #require(store.equityOrIndexContract(forSymbol: symbol))
            for (close, tone) in [(1.0, SemanticValueTone.positive), (100_000, .negative)] {
                var seen: SemanticValueTone?
                for _ in 0..<20 where seen != tone {
                    // A close before and no last price: what IBKR sends before the first trade of a session.
                    await user.broker.say([.quoteUpdated(contractId: contract.id, quote: Quote(symbol: symbol, previousClose: close))])
                    seen = await store.chartsGridViewModel().tiles.first { $0.symbol == symbol }?.lineTone
                }
                #expect(seen == tone, "previous close \(close)")
            }
        }
    }

    @Test("PRF-trade-8, PRF-strategies-4: beside Delayed the words about the streams have room or are left out; an index has none")
    func captionOfTheTape() async throws {
        try await AppUser.opensKeel(width: 960, height: 600) { user in
            await user.press("2", .command)
            try await user.click("Book")
            let symbol = user.store.navigation.activeSymbol
            let tape = try #require(user.sight.views(of: TimeAndSalesPaneView.self).first as? TimeAndSalesPaneView)
            #expect(try await waits(user, symbol, isHalted: false, kind: .delayed) { user.drawnTexts(in: tape).contains { $0.text.hasPrefix("Del") } })
            // The caption, the title and the tags have a line of the pane together.
            func width(_ text: String, _ size: CGFloat) -> CGFloat { KeelTypography.measureSingleLine(text, font: KeelTypography.systemFont(ofSize: size)).width }
            let tag = KeelTagView.measuredSize(for: KeelTagModel(text: Self.delayed, tone: .warning, isCompact: false)).width
            if !tape.shownCaption.isEmpty { #expect(width(tape.shownCaption, 11) + tag + width("Time & sales", 12) < tape.bounds.width, "\(tape.bounds.width)") }

            await user.store.selectSymbol("SPX", page: .trade)
            await user.settle()
            #expect(detail(user).tape.caption.isEmpty)
            #expect(tape.shownCaption.isEmpty)
        }
    }

    // MARK: 3: what jumped or lay on something else

    @Test("PRF-trade-6: Vol keeps its place in the head whatever sizes the market shows")
    func volumeStands() {
        let sizes = ["1 \u{00D7} 1", "13 \u{00D7} 200", "1,250 \u{00D7} 18,300", "88,888 \u{00D7} 88,888"]
        let font = KeelTypography.systemFont(ofSize: 11, tabularDigits: true)
        let room = KeelTypography.measureSingleLine(HeadFigures.widestSizes, font: font).width
        for text in sizes { #expect(KeelTypography.measureSingleLine(text, font: font).width <= room, "\(text)") }
    }

    @Test("PRF-trade-10 / A157: in a narrow window Tools folds into one menu while Extended Hours stays in sight, and the preview changes nothing of it")
    func toolsInTheMenu() async throws {
        try await AppUser.opensKeel(width: 960) { user in
            await user.press("2", .command)
            await user.settle()
            let bar = try #require(user.sight.views(of: ChartToolbarView.self).first as? ChartToolbarView)
            for frame in bar.visibleGroupFrames {
                #expect(frame.maxX <= bar.bounds.width, "\(frame) in \(bar.bounds.width)")
            }
            #expect(bar.toolsGroupView.isCollapsed && !bar.extendedHoursButton.isHidden)
            // The preview lies over the page and changes nothing under it (A225).
            let framesBefore = bar.visibleGroupFrames
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            await user.settle()
            #expect(bar.visibleGroupFrames == framesBefore && bar.toolsGroupView.isCollapsed)
            user.store.closePeek()
            #expect(await user.waits { !user.store.overlays.isPeekOpen })
            await user.settle()
            let before = user.store.tradeChartState.showExtendedHours
            try await user.click(.named("Extended Hours", in: ChartToolbarView.self))
            #expect(await user.waits { user.store.tradeChartState.showExtendedHours != before })
            // What was three tool buttons stands in the Tools menu beside its names.
            try await user.click(.named("Tools", in: ChartToolbarView.self))
            let menu = try #require(user.sight.views(of: KeelMenuView.self).first)
            #expect(menu.bounds.height < 200, "\(menu.bounds.height): it has to have room in the lowest window")
            try await user.click(.row("Measure"))
            try await user.click(.row("Ruler"))
            #expect(await user.waits { bar.displayModel?.activeTool == .measure(.ruler) })
            if !bar.clearToolButton.isHidden {
                #expect(bar.clearToolButton.frame.minX >= bar.extendedHoursButton.frame.maxX, "\(bar.clearToolButton.frame)")
                try await user.click(.named("Clear", in: ChartToolbarView.self))
            } else {
                try await user.click(.named("Tools", in: ChartToolbarView.self))
                try await user.click(.row("Measure"))
                try await user.click(.row("Ruler"))
            }
            #expect(await user.waits { bar.displayModel?.activeTool == nil })
            #expect(!user.store.overlays.isPeekOpen)
            // At 1020 wide without docked preview: Tools stays folded and Clear has room behind Extended Hours.
            user.window.setContentSize(NSSize(width: 1_020, height: 900))
            await user.settle()
            #expect(bar.toolsGroupView.isCollapsed && !bar.extendedHoursButton.isHidden)
            try await user.click(.named("Tools", in: ChartToolbarView.self))
            try await user.click(.row("Measure"))
            try await user.click(.row("Ruler"))
            #expect(await user.waits { !bar.clearToolButton.isHidden })
            #expect(bar.clearToolButton.frame.minX >= bar.extendedHoursButton.frame.maxX, "\(bar.clearToolButton.frame)")
            try await user.click(.named("Clear", in: ChartToolbarView.self))
            #expect(await user.waits { bar.displayModel?.activeTool == nil })
        }
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            let bar = try #require(user.sight.views(of: ChartToolbarView.self).first as? ChartToolbarView)
            #expect(!bar.toolsGroupView.isCollapsed && !bar.extendedHoursButton.isHidden, "in a wide window everything stands in the row")
        }
    }

    @Test("PRF-trade-9: what was added moves no row, also under the results of the add field")
    func noteBelowTheResults() async throws {
        try await AppUser.opensKeel { user in
            await user.press("a")
            #expect(await user.waits { user.store.watchlistUIState.isAddFieldActive })
            let before = user.symbolsOfList
            await user.type("pld")
            await user.press(.return)
            #expect(await user.waits { user.symbolsOfList == before + ["PLD"] })
            let list = try #require(user.sight.views(of: ListPaneView.self).first as? ListPaneView)
            await user.settle()
            @MainActor func topOfRows() -> CGFloat? { list.subviews.first { $0 is KeelScrollView }?.frame.minY }
            let top = try #require(topOfRows())
            await user.type("p")
            #expect(await user.waits { user.controller.addSymbolPopoverView != nil })
            await user.settle()
            #expect(topOfRows() == top, "the rows stand still")
            await user.press(.escape)
            await user.settle()
            #expect(topOfRows() == top && user.notes("PLD").isEmpty, "the list shows it")
        }
    }

    @Test("PRF-strategies-2: two presses at one place both belong to the + of the same leg")
    func plusStaysUnderThePointer() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("Trade", "Option Chain")
            let pane = user.controller.tradePageViewController.optionChainViewController.strategyBuilderView
            try await user.click(.named("Iron condor", in: StrategyBuilderView.self))
            #expect(await user.waits { pane.builder.legRows.count == 4 })
            await user.settle()
            let plus = try await user.finds(.named("Add one more", in: StrategyBuilderView.self)).frame
            let place = CGPoint(x: plus.midX, y: plus.midY)
            for _ in 0..<2 {
                try await user.click(.at(place.x, place.y))
                await user.settle()
            }
            let counts = pane.builder.legs.map { abs($0.quantity) }
            #expect(counts.sorted() == [1, 1, 1, 3], "\(counts)")
        }
    }

    @Test("PRF-strategies-7: Filled shows strike and right of an option when the table is narrow")
    func contractInFilled() async throws {
        try await AppUser.opensKeel(width: 960) { user in
            let option = try Contract.option(underlying: "NVDA", expiry: "20270115", strike: 187.5, right: .call)
            _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: option, side: .buy, orderType: "MKT", quantity: 1))
            for _ in 0..<3 { await user.marketMovesOnce() }
            #expect(await user.waits { user.store.shownFills.contains { $0.contract.id == option.id } })
            await user.press("1", .command)
            user.store.selectPortfolioTab(.filled)
            await user.settle()
            let table = user.controller.portfolioPageViewController.tableView
            #expect(await user.waits { user.drawnTexts(in: table).contains { $0.text.contains("187.5") } }, "\(user.drawnTexts(in: table).map(\.text))")
            let name = try #require(user.drawnTexts(in: table).first { $0.text.contains("187.5") })
            #expect(!name.isCutOff, "\(name)")
        }
    }

    @Test("PRF-strategies-10: a review without After the fill gives the room of its foot to the table")
    func footOfAReview() async throws {
        try await AppUser.opensKeel(width: 960, height: 600) { user in
            try await user.chooses("Trade", "Option Chain")
            try await user.click(.named("Iron condor", in: StrategyBuilderView.self))
            try await user.click(.named("Review\u{2026}", in: StrategyBuilderView.self))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            await user.settle()
            let review = try #require(user.sight.views(of: OrderReviewView.self).first)
            let below = try #require(user.button("Confirm"))
            let gap = try await user.frame(of: .view(below)).minY - (user.sight.visibleFrame(of: review)?.maxY ?? 0)
            #expect(gap < 30, "\(gap) points are empty above the buttons")
        }
    }

    // MARK: 4: strategies

    @Test("PRF-strategies-5, -6: the preview of a cancelled strategy has its symbol once and its legs; a fill of an option is named in Chinese",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func previews(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            let low = try Contract.option(underlying: "NVDA", expiry: "20270115", strike: 170, right: .call)
            let high = try Contract.option(underlying: "NVDA", expiry: "20270115", strike: 180, right: .call)
            let order = try await user.broker.placeOrder(BrokerOrderRequest(
                contract: try Contract.stock("NVDA"), comboLegs: [
                    try ComboOrderLeg(conId: 0, ratio: 1, side: .buy, contract: low), try ComboOrderLeg(conId: 0, ratio: 1, side: .sell, contract: high)
                ],
                side: .buy, orderType: "LMT", quantity: 1, limitPrice: 0.05
            ))
            #expect(await user.waits { user.store.liveOpenOrders.contains { $0.id == order.id } })
            try await user.broker.cancelOrder(id: order.id)
            #expect(await user.waits { user.store.liveCompletedOrders.contains { $0.order.id == order.id } })
            _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: low, side: .buy, orderType: "MKT", quantity: 1))
            for _ in 0..<3 { await user.marketMovesOnce() }
            #expect(await user.waits { user.store.shownFills.contains { $0.contract.id == low.id } })
            await user.press("1", .command)

            user.store.selectPortfolioTab(.cancelled)
            user.store.setSelection(.cancelledOrder(id: order.id))
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            let strategy = user.store.peekPanelViewModel()
            #expect(strategy.head.eyebrowBold == "NVDA" && !strategy.head.eyebrowMuted.contains("NVDA"), "\(strategy.head.eyebrowMuted)")
            for strike in ["170", "180"] {
                #expect(strategy.overviewFacts.contains { "\($0.kind)".contains(strike) }, "\(strike) in \(strategy.overviewFacts.map(\.kind))")
            }
            await user.press(.space)

            user.store.selectPortfolioTab(.filled)
            let fill = try #require(user.store.shownFills.first { $0.contract.id == low.id })
            user.store.setSelection(.fill(id: fill.id))
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen && user.store.peekPanelViewModel().head.eyebrowMuted.contains("170") })
            let name = user.store.peekPanelViewModel().head.eyebrowMuted
            #expect(!name.contains("NVDA") && name.contains("Jan") == (language == .english), "\(name)")
        }
    }

    @Test("PRF-strategies-8: GTC belongs to the strategy it was chosen for: after Clear the next template starts as Settings say")
    func timeInForceOfTheNext() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("Trade", "Option Chain")
            let pane = user.controller.tradePageViewController.optionChainViewController.strategyBuilderView
            try await user.click(.named("Long call", in: StrategyBuilderView.self))
            #expect(await user.waits { pane.builder.legRows.count == 1 && pane.builder.draft.tif == .day })
            try await user.click(.named("GTC", in: StrategyBuilderView.self))
            #expect(await user.waits { pane.builder.draft.tif == .gtc })
            try await user.click(.named("Clear", in: StrategyBuilderView.self))
            try await user.click(.named("Iron condor", in: StrategyBuilderView.self))
            #expect(await user.waits { pane.builder.legRows.count == 4 })
            #expect(pane.builder.draft.tif == .day)
        }
    }

    @Test("PRF-trade-15: in a replay the head of Time & sales does not speak of the book")
    func tapeInAReplay() async throws {
        try await AppUser.opensKeel { user in
            await user.press("2", .command)
            #expect(user.store.enterReplay(dayOffset: 0, relativeMinuteET: 700))
            await user.settle()
            let detail = detail(user)
            #expect(!detail.tape.bannerNotes.isEmpty)
            for note in detail.tape.bannerNotes { #expect(!note.lowercased().contains("book"), "\(note)") }
        }
    }

    // MARK: 2: the small tiles

    @Test("PRF-trade-16: a curve of one candle is a point that can be seen")
    func oneCandle() throws {
        let day = TradeDate(year: 2026, month: 12, day: 22), box = ChartBox(x: 0, y: 0, width: 200, height: 60)
        func pixels(_ bars: [Bar]) throws -> Data {
            let frame = ChartGeometry.mini(bars: bars, box: box, previousClose: nil, decimals: 2)
            let image = try #require(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 60, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ))
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
            MiniLineDrawing(frame: frame, isRising: true).draw(in: CGRect(x: 0, y: 0, width: 200, height: 60), theme: .default)
            return try #require(image.tiffRepresentation)
        }
        let one = Bar(timestamp: day.easternDate(hour: 9, minute: 30), open: 100, high: 101, low: 99, close: 100, volume: 10)
        #expect(try pixels([]) != pixels([one]))
    }
}
