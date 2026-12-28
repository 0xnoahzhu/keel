// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import AppKit
import Foundation
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelUI

/// A211: a chart without a price of now names none, whichever chart it is; one whose candles run keeps its price.
@Suite("Using the app (A211): no price is no price on every chart", .serialized, .timeLimit(.minutes(10)))
@MainActor
struct UsingNoPriceOnChartsA211Tests {
    /// The places with candles that take the shared rule. The order window has its own tests (`A184`).
    enum Place: String, CaseIterable, Sendable {
        case trade, tile, window, preview, newAlert
    }

    /// The canvas of a place, and the view that holds its head and its line of figures.
    struct Shown {
        let canvas: ChartCanvasView
        let head: NSView
    }

    private static let previousClose = 178.39
    private static let saturday = TradeDate(year: 2026, month: 12, day: 5).easternDate(hour: 11, minute: 0)

    /// Every way in which a quote can have no price of now.
    private static let withoutPrice: [(name: String, quote: Quote)] = [
        ("missing", Quote(symbol: "NVDA", last: nil)),
        ("zero", Quote(symbol: "NVDA", last: 0)),
        ("below zero", Quote(symbol: "NVDA", last: -12.5)),
        ("no number", Quote(symbol: "NVDA", last: .nan)),
        ("infinite", Quote(symbol: "NVDA", last: .infinity))
    ]

    private func settings(_ language: AppLanguageChoice = .english) -> KeelSettings {
        KeelSettings(language: language, autoLockTimeout: .never)
    }

    // MARK: - What Happens

    /// The broker says this quote, and no other one after it.
    private func say(_ quote: Quote, of contract: Contract, in user: AppUser) async {
        await user.broker.setHoldPrices(true)
        await user.store.market.settled()
        await user.store.flushBrokerEvents()
        await user.settle()
        await user.broker.say([.quoteUpdated(contractId: contract.id, quote: quote)])
        await user.store.flushBrokerEvents()
        await user.waits(.milliseconds(250))
        await user.settle()
    }

    /// The farm of the history is away: nothing keeps the candles up to date from here on, and they stay where they are.
    private func candlesStandStill(in user: AppUser) async {
        await user.broker.setHoldPrices(true)
        await user.waits(.seconds(1))
        user.store.market.historyFarmChanged([BrokerDataFarmStatus(name: "ushmds", connectivity: .broken, statusCode: 2_105, detail: "")])
        await user.waits(.seconds(1))
    }

    private func opens(_ place: Place, in user: AppUser) async throws -> Shown {
        switch place {
        case .trade:
            await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
            let page = user.controller.tradePageViewController
            #expect(await user.waits { !page.chartCanvasView.model.bars.isEmpty })
            await user.settle()
            return Shown(canvas: page.chartCanvasView, head: page.view)
        case .tile, .window:
            await user.press("3", .command)
            let set = try #require(user.store.watchlists.first { $0.id == "semis" })
            try await user.click(.named(set.localizedDisplayName(using: user.store.localizer), in: ChartsSetTabsView.self))
            let page = user.controller.chartsPageViewController
            #expect(await user.waits { page.gridView.tileViews.count == 4 })
            var grid = page.gridView
            if place == .window {
                let words = user.store.localizer
                try await user.chooses(words.string("menu.file"), words.string("menu.item.popOut"))
                #expect(await user.waits { !page.popOutWindows.isEmpty })
                await user.turns(to: try #require(page.popOutWindows.values.first?.window))
                grid = try #require(page.popOutPanes.values.first).gridView
            }
            #expect(await user.waits { grid.tileView(of: "NVDA")?.canvas?.model.bars.isEmpty == false })
            await user.settle()
            let tile = try #require(grid.tileView(of: "NVDA"))
            return Shown(canvas: try #require(tile.canvas), head: tile)
        case .preview:
            let rule = try #require(user.store.alertEngineState.rules.first { $0.subject.underlyingSymbol == "NVDA" && $0.chartLevelPrice != nil })
            user.store.setSelection(.alert(id: rule.id))
            user.store.openPeek()
            @MainActor func shown() -> PeekAlertPreviewView? { user.sight.views(of: PeekAlertPreviewView.self).first as? PeekAlertPreviewView }
            #expect(await user.waits { shown()?.chartCanvasView.model.bars.isEmpty == false })
            await user.settle()
            let view = try #require(shown())
            return Shown(canvas: view.chartCanvasView, head: view)
        case .newAlert:
            user.store.openAlertWindow(.symbol("NVDA"))
            #expect(await user.nowSees(.kind(AlertFormView.self)))
            @MainActor func shown() -> AlertPreviewChartView? { user.sight.views(of: AlertPreviewChartView.self).first as? AlertPreviewChartView }
            #expect(await user.waits { shown()?.canvas.model.bars.isEmpty == false })
            await user.settle()
            let chart = try #require(shown())
            var top: NSView = chart
            while let above = top.superview, !(top is AlertWindowBodyView) { top = above }
            return Shown(canvas: chart.canvas, head: top)
        }
    }

    // MARK: - What Is Drawn

    private func texts(in view: NSView, dark: Bool = false) -> [String] {
        var recorded: Set<DrawnText> = []
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            view.layoutSubtreeIfNeeded()
            DrawnTextRecorder.start()
            if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: rep) }
            recorded = DrawnTextRecorder.stop()
        }
        return recorded.sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }.map(\.text)
    }

    /// Everything of the chart but what is said of the price of now.
    private struct Rest: Equatable {
        let lines: [ChartTaggedLine]
        let included: [Double]
        let plot: CGRect
        let prices: [Double]
        let axis: CGRect
        let tags: [String]

        @MainActor
        init(_ canvas: ChartCanvasView) {
            let layout = canvas.currentLayout
            let frame = layout.frame
            lines = canvas.model.lines
            included = canvas.model.includePrices
            plot = CGRect(x: frame.plot.minX, y: frame.plot.minY, width: frame.plot.width, height: frame.plot.height)
            prices = [frame.minPrice, frame.maxPrice]
            axis = layout.priceAxisRect
            // A price of the axis under the tag comes to light without it.
            tags = canvas.currentOverlayPlan.placedTags.filter { $0.id != "axis-last-price" && !$0.id.hasPrefix("ytick-") }
                .map { "\($0.id) \($0.text) \($0.frame)" }
        }
    }

    private func expectNoPrice(_ shown: Shown, _ user: AppUser, _ name: String) throws {
        let plan = shown.canvas.currentOverlayPlan
        let last = try #require(shown.canvas.model.bars.last, "\(name): the candles stay")
        #expect(last.close > 100, "\(name): \(last)")
        #expect(plan.lastPriceTagRect == nil && plan.lastPriceLineY == nil, "\(name): no tag and no line of a price of now")
        #expect(!plan.placedTags.contains { $0.id == "axis-last-price" }, "\(name)")
        let words = texts(in: shown.head)
        #expect(!words.contains(user.store.localizer.string("trade.latest")), "\(name): \(words)")
    }

    private func expectPrice(_ price: Double, _ shown: Shown, _ name: String) {
        let plan = shown.canvas.currentOverlayPlan
        let text = KeelFormat.price(price, upTo: shown.canvas.model.decimals)
        #expect(plan.lastPriceTagRect != nil && plan.lastPriceLineY != nil, "\(name): the tag and the line of the price")
        #expect(plan.placedTags.contains { $0.id == "axis-last-price" && $0.text.contains(text) },
                "\(name): \(text) in \(plan.placedTags.filter { $0.id == "axis-last-price" }.map(\.text))")
    }

    // MARK: - 1. No Quote, and Candles That Stand

    @Test("Candles stand still and there is no quote: no tag, no line, not Latest, and the dash in the head", arguments: Place.allCases, [AppLanguageChoice.english, .simplifiedChinese])
    func noPriceAnywhere(_ place: Place, _ language: AppLanguageChoice) async throws {
        // The tabs of the sets have English names in both languages.
        try await AppUser.opensKeel(settings: settings(language), likeGateway: true) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let shown = try await opens(place, in: user)
            await candlesStandStill(in: user)
            await say(Self.withoutPrice[0].quote, of: nvda, in: user)
            try expectNoPrice(shown, user, "\(place)")
            let words = texts(in: shown.head)
            #expect(words.contains(KeelFormat.emDash), "\(place): \(words)")
            // One dash for the price is enough: its change is left out, and no second dash stands lower beside it.
            if place == .tile || place == .window { #expect(words.count { $0 == KeelFormat.emDash } == 1, "\(place): \(words)") }
            if place == .trade { #expect(user.controller.tradePageViewController.quoteHeaderView.shownChange.isEmpty) }
            #expect(!words.contains { $0.contains("away") || $0.contains("above the market") || $0.contains("below the market") }, "\(place): \(words)")
            // The candle keeps its figures.
            if place == .trade || place == .preview {
                let close = KeelFormat.price(try #require(shown.canvas.model.bars.last).close, upTo: shown.canvas.model.decimals)
                #expect(words.contains { $0.contains(close) }, "\(place): \(words)")
            }
        }
    }

    // MARK: - 2. It Goes and Comes Back

    @Test("The price goes and comes back: everything else stays at the same point", arguments: Place.allCases)
    func nothingElseMoves(_ place: Place) async throws {
        try await AppUser.opensKeel(settings: settings(), likeGateway: true) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let shown = try await opens(place, in: user)
            await candlesStandStill(in: user)
            // The price of the last candle: without it the candle is the same one.
            let closing = try #require(shown.canvas.model.bars.last?.close)
            let live = Quote(symbol: "NVDA", last: closing, previousClose: Self.previousClose, feedKind: .live, lastTradeTimestamp: user.clock.now)
            await say(live, of: nvda, in: user)
            expectPrice(closing, shown, "\(place) at first")
            let before = Rest(shown.canvas), candles = shown.canvas.model.bars
            // The rows under the sentence of the New Alert window stay under the pointer too.
            @MainActor func rows() -> [CGRect] { user.sight.views(of: AlertRepeatRulesView.self).map(\.frame) }
            let rowsBefore = rows()
            #expect(rowsBefore.isEmpty == (place != .newAlert))
            for (name, quote) in Self.withoutPrice {
                await say(quote, of: nvda, in: user)
                try expectNoPrice(shown, user, "\(place) \(name)")
                #expect(shown.canvas.model.bars == candles, "\(place) \(name)")
                #expect(rows() == rowsBefore, "\(place) \(name)")
                #expect(Rest(shown.canvas) == before, "\(place) \(name): \(Rest(shown.canvas)) \(before)")
                await say(live, of: nvda, in: user)
                expectPrice(closing, shown, "\(place) after \(name)")
                #expect(Rest(shown.canvas) == before, "\(place) after \(name)")
            }
        }
    }

    @Test("On a Saturday the candles of Friday are no price of now")
    func saturday() async throws {
        try await AppUser.opensKeel(settings: settings(), likeGateway: true) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let shown = try await opens(.trade, in: user)
            await user.broker.setHoldPrices(true)
            user.clock.setNow(Self.saturday)
            await user.settle()
            await say(Self.withoutPrice[0].quote, of: nvda, in: user)
            try expectNoPrice(shown, user, "Saturday")
        }
    }

    // MARK: - 3. Candles That Run

    @Test("An index without a quote keeps its price while its candles run, in every hour", arguments: ["SPX", "NDX", "RUT", "VIX"])
    func indexKeepsItsPrice(_ symbol: String) async throws {
        try await AppUser.opensKeel(settings: settings(), likeGateway: true) { user in
            user.marketMoves = false
            await user.store.selectSymbol(symbol, page: .trade, tradeSubView: .chart)
            let canvas = user.controller.tradePageViewController.chartCanvasView
            #expect(await user.waits { canvas.model.accessibilitySummary?.hasPrefix(symbol) == true && !canvas.model.bars.isEmpty })
            await user.settle()
            let index = try #require(user.store.equityOrIndexContract(forSymbol: symbol))
            let friday = TradeDate(year: 2026, month: 12, day: 4), tomorrow = TradeDate(year: 2026, month: 12, day: 7)
            await say(Quote(symbol: symbol, last: nil), of: index, in: user)
            for (name, moment) in [
                ("in the session", user.clock.now), ("after the close", friday.easternDate(hour: 16, minute: 30)),
                ("in the evening", friday.easternDate(hour: 18, minute: 0)), ("at the weekend", friday.addingCalendarDays(1).easternDate(hour: 11, minute: 0)),
                ("on Sunday night", friday.addingCalendarDays(2).easternDate(hour: 21, minute: 0)), ("before the open", tomorrow.easternDate(hour: 5, minute: 0))
            ] {
                user.clock.setNow(moment)
                await user.settle()
                await say(Quote(symbol: symbol, last: nil), of: index, in: user)
                let close = try #require(canvas.model.bars.last).close
                expectPrice(close, Shown(canvas: canvas, head: canvas), "\(symbol) \(name)")
            }
        }
    }

    @Test("On Charts the four indexes keep their prices without a quote, by day and in the evening")
    func indexTiles() async throws {
        try await AppUser.opensKeel(settings: settings(), likeGateway: true) { user in
            user.marketMoves = false
            let set = try #require(user.store.watchlists.first { $0.id == "semis" })
            for symbol in set.symbols { _ = try await user.store.watchlistStore.removeSymbol(symbol, fromListId: set.id) }
            for symbol in ["SPX", "NDX", "RUT", "VIX"] { _ = try await user.store.watchlistStore.addSymbol(symbol, toListId: set.id) }
            await user.store.refreshT16UndoAndWatchlists()
            await user.settle()
            await user.press("3", .command)
            try await user.click(.named("Semis", in: ChartsSetTabsView.self))
            let grid = user.controller.chartsPageViewController.gridView
            #expect(await user.waits { grid.tileViews.count == 4 && grid.tileViews.allSatisfy { $0.canvas?.model.bars.isEmpty == false } })
            for moment in [user.clock.now, TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 18, minute: 0)] {
                await user.broker.setHoldPrices(true)
                user.clock.setNow(moment)
                await user.settle()
                for view in grid.tileViews {
                    let symbol = view.content.tile.symbol
                    let index = try #require(user.store.equityOrIndexContract(forSymbol: symbol))
                    await say(Quote(symbol: symbol, last: nil), of: index, in: user)
                    let canvas = try #require(view.canvas)
                    expectPrice(try #require(canvas.model.bars.last).close, Shown(canvas: canvas, head: view), "\(symbol) at \(moment)")
                }
            }
        }
    }

    @Test("A stock whose candles run keeps its price without a quote", arguments: [Place.trade, .tile, .window, .preview])
    func runningCandles(_ place: Place) async throws {
        try await AppUser.opensKeel(settings: settings(), likeGateway: true) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            if place == .preview { _ = try await opens(.trade, in: user) }
            let shown = try await opens(place, in: user)
            await say(Self.withoutPrice[0].quote, of: nvda, in: user)
            expectPrice(try #require(shown.canvas.model.bars.last).close, shown, "\(place)")
        }
    }

    // MARK: - The Color of the Tag

    /// How the tag of the last price is drawn.
    private func look(_ canvas: ChartCanvasView) -> ResolvedAxisPill.Style? {
        canvas.currentOverlayPlan.priceAxisPills.first { $0.id == "axis-last-price" }?.style
    }

    @Test("Green says up and red says down: a price that nobody can compare, or that has not moved, has neither", arguments: Place.allCases)
    func colorOfTheTag(_ place: Place) async throws {
        try await AppUser.opensKeel(settings: settings(), likeGateway: true) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let shown = try await opens(place, in: user)
            try await expectsColors(of: shown.canvas, nvda, in: user, "\(place)")
            guard place != .newAlert else { return }
            // No quote at all, and candles that run: there is a price, and nothing to compare it with.
            await say(Self.withoutPrice[0].quote, of: nvda, in: user)
            let style = try #require(look(shown.canvas), "\(place)")
            #expect(style != .lastUp && style != .lastDown, "\(place) by its candles: \(style)")
        }
    }

    @Test("The chart of the order window colors its tag by the same rule")
    func colorOfTheTagWhileOrdering() async throws {
        try await AppUser.opensKeel(settings: settings(), likeGateway: true) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            _ = try await opens(.trade, in: user)
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderLeftChartAndBookView.self)))
            let left = try #require(user.sight.views(of: OrderLeftChartAndBookView.self).first as? OrderLeftChartAndBookView)
            #expect(await user.waits { !left.chartCanvasView.model.bars.isEmpty })
            try await expectsColors(of: left.chartCanvasView, nvda, in: user, "order window")
        }
    }

    private func expectsColors(of canvas: ChartCanvasView, _ contract: Contract, in user: AppUser, _ name: String) async throws {
        for (last, close, wanted) in [(180.0, Self.previousClose, ResolvedAxisPill.Style.lastUp), (170, Self.previousClose, .lastDown)] {
            await say(Quote(symbol: "NVDA", last: last, previousClose: close, feedKind: .live, lastTradeTimestamp: user.clock.now), of: contract, in: user)
            #expect(look(canvas) == wanted, "\(name): \(last) after \(close)")
        }
        for close in [nil, 180.0] {
            await say(Quote(symbol: "NVDA", last: 180, previousClose: close, feedKind: .live, lastTradeTimestamp: user.clock.now), of: contract, in: user)
            let style = try #require(look(canvas), "\(name): the tag stays")
            #expect(style != .lastUp && style != .lastDown, "\(name): 180 after \(close.map { "\($0)" } ?? "nothing"): \(style)")
        }
    }

    /// An old price does not rise or fall any more (A217): frozen at IBKR, or left over from before the connection was lost.
    @Test("The tag of an old price has the grey of old prices, whether it was up or down, and gets its color back with the next price", arguments: Place.allCases)
    func colorOfTheTagOfAnOldPrice(_ place: Place) async throws {
        try await AppUser.opensKeel(settings: settings(), likeGateway: true) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            try await expectsGreyOfOldPrices(of: try await opens(place, in: user).canvas, nvda, in: user, "\(place)")
        }
    }

    @Test("The chart of the order window has the same grey for an old price")
    func colorOfTheTagOfAnOldPriceWhileOrdering() async throws {
        try await AppUser.opensKeel(settings: settings(), likeGateway: true) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            _ = try await opens(.trade, in: user)
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderLeftChartAndBookView.self)))
            let left = try #require(user.sight.views(of: OrderLeftChartAndBookView.self).first as? OrderLeftChartAndBookView)
            #expect(await user.waits { !left.chartCanvasView.model.bars.isEmpty })
            try await expectsGreyOfOldPrices(of: left.chartCanvasView, nvda, in: user, "order window")
        }
    }

    private func expectsGreyOfOldPrices(of canvas: ChartCanvasView, _ contract: Contract, in user: AppUser, _ name: String) async throws {
        func quote(_ last: Double, _ kind: MarketDataFeedKind) -> Quote {
            Quote(symbol: "NVDA", last: last, previousClose: Self.previousClose, feedKind: kind, lastTradeTimestamp: user.clock.now)
        }
        for (last, wanted) in [(180.0, ResolvedAxisPill.Style.lastUp), (170, .lastDown)] {
            await say(quote(last, .frozen), of: contract, in: user)
            #expect(look(canvas) == .lastFrozen, "\(name): \(last), frozen: \(String(describing: look(canvas)))")
            await say(quote(last, .live), of: contract, in: user)
            #expect(look(canvas) == wanted, "\(name): \(last), live again")
        }
        await user.broker.setConnectionUp(false)
        #expect(await user.waits { !user.store.connectionState.isConnected })
        await user.settle()
        #expect(await user.waits { look(canvas) == .lastFrozen }, "\(name): without a connection: \(String(describing: look(canvas)))")
    }

    // MARK: - 4. An Old Price

    @Test("An old price stays with its mark, and the chart names its time where nothing else does", arguments: Place.allCases, [AppLanguageChoice.english, .simplifiedChinese])
    func oldPrice(_ place: Place, _ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: settings(language), likeGateway: true) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let shown = try await opens(place, in: user)
            await user.broker.setHoldPrices(true)
            let traded = user.clock.now.addingTimeInterval(-600)
            await say(
                Quote(symbol: "NVDA", last: 180, previousClose: Self.previousClose, feedKind: .frozen, lastTradeTimestamp: traded), of: nvda, in: user
            )
            expectPrice(180, shown, "\(place)")
            let localizer = user.store.localizer
            let words = texts(in: shown.head)
            let time = localizer.standingTime(traded, now: user.clock.now), asOf = localizer.format("phrase.asOf", time)
            if place == .trade {
                // The head says since when the price stands: it is not said twice.
                #expect(words.contains { $0.contains(time) } && !words.contains(asOf), "\(place): \(words)")
            } else {
                #expect(words.contains(asOf), "\(place): \(words)")
            }
            #expect(!words.contains(localizer.string("trade.latest")), "\(place): \(words)")

            // The connection is lost: Trade names the time since when itself, and nothing is said twice.
            guard place == .trade else { return }
            await user.broker.setConnectionUp(false)
            #expect(await user.waits { !user.store.connectionState.isConnected })
            await user.settle()
            let without = texts(in: shown.head)
            #expect(!without.contains { $0.hasPrefix(localizer.format("phrase.asOf", "").trimmingCharacters(in: .whitespaces)) }, "\(without)")
        }
    }

    // MARK: - 5. Just Opened

    @Test("From the opening to the first quote, and for another symbol, no chart loses the price it is about to show", arguments: [Place.trade, .tile])
    func noFlicker(_ place: Place) async throws {
        try await AppUser.opensKeel(settings: settings(), likeGateway: true) { user in
            var bare: [String] = []
            var drawn = 0
            @MainActor func look() {
                let canvases: [(String, ChartCanvasView)] = place == .trade
                    ? [(user.store.navigation.activeSymbol, user.controller.tradePageViewController.chartCanvasView)]
                    : user.controller.chartsPageViewController.gridView.tileViews.compactMap { view in view.canvas.map { (view.content.tile.symbol, $0) } }
                for (symbol, canvas) in canvases where !canvas.isHidden && !canvas.model.bars.isEmpty && canvas.bounds.width > 100 {
                    drawn += 1
                    if canvas.currentOverlayPlan.lastPriceTagRect == nil { bare.append(symbol) }
                }
            }
            let token = user.store.addObserver { look() }
            defer { user.store.removeObserver(token) }
            if place == .trade {
                for symbol in ["AMD", "SPX", "TSM", "NVDA"] {
                    async let chosen: Void = user.store.selectSymbol(symbol, page: .trade, tradeSubView: .chart)
                    for _ in 0..<40 {
                        try await Task.sleep(for: .milliseconds(3))
                        user.window.contentView?.layoutSubtreeIfNeeded()
                        look()
                    }
                    await chosen
                    await user.settle()
                    look()
                }
            } else {
                await user.press("3", .command)
                for name in ["Semis", "Index ETFs"] {
                    let tabs = user.controller.chartsPageViewController.setTabs
                    if tabs.tabs.contains(where: { $0.name == name }) {
                        try await user.click(.named(name, in: ChartsSetTabsView.self))
                    } else {
                        try await user.click(.named(tabs.overflowToolTip, in: ChartsSetTabsView.self))
                        try await user.click(.named(name, in: KeelMenuView.self))
                    }
                    for _ in 0..<40 {
                        try await Task.sleep(for: .milliseconds(3))
                        user.window.contentView?.layoutSubtreeIfNeeded()
                        look()
                    }
                    await user.settle()
                    look()
                }
            }
            #expect(drawn >= (place == .trade ? 4 : 8))
            #expect(bare.isEmpty, "\(bare.count) of \(drawn): \(Set(bare))")
        }
    }

    // MARK: - 6. A Replay

    @Test("In a replay the chart shows the price of the replay", arguments: [Place.trade, .tile])
    func replay(_ place: Place) async throws {
        try await AppUser.opensKeel(settings: settings(), likeGateway: true) { user in
            user.marketMoves = false
            let shown = try await opens(place, in: user)
            #expect(user.store.enterReplay(dayOffset: -1, relativeMinuteET: 700))
            #expect(await user.waits { user.store.replayEngine.isReplaying && !shown.canvas.model.bars.isEmpty })
            await user.settle()
            user.store.market.historyFarmChanged([BrokerDataFarmStatus(name: "ushmds", connectivity: .broken, statusCode: 2_105, detail: "")])
            await user.settle()
            let price = shown.canvas.model.lastPrice ?? shown.canvas.model.bars.last?.close
            expectPrice(try #require(price), shown, "\(place)")
        }
    }

    // MARK: - 7. The Sentences of an Alert

    @Test("Without a price no sentence of the New Alert window says how far it is", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func noDistance(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: settings(language), likeGateway: true) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            _ = try await opens(.newAlert, in: user)
            await candlesStandStill(in: user)
            for (name, quote) in Self.withoutPrice {
                let full = Quote(
                    symbol: "NVDA", last: quote.last, high: 185, low: 176, previousClose: Self.previousClose, feedKind: .live
                )
                await say(full, of: nvda, in: user)
                let model = try #require(AlertWindowViewModel(request: .symbol("NVDA"), store: user.store))
                await model.loadHistory()
                for kind in [
                    AlertKindId.risesAbove, .fallsBelow, .entersRange, .breaksTodayHigh, .breaksTodayLow, .crossesPreviousClose,
                    .upMoreThanPct, .downMoreThanPct, .pullbackFromHigh, .bounceFromLow, .movingAverage, .exponentialMovingAverage
                ] {
                    #expect(model.chooseKind(kind), "\(kind)")
                    #expect(model.nowText.isEmpty, "\(name) \(kind): \(model.nowText)")
                    #expect(!model.preview.countText.isEmpty, "\(name) \(kind)")
                }
                model.close()
            }
        }
    }

    @Test("A last price of zero or below, or none at all, leaves the newest candle as it came")
    func noFalseCandle() async throws {
        try await AppUser.opensKeel(settings: settings(), likeGateway: true) { user in
            user.marketMoves = false
            let shown = try await opens(.trade, in: user)
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let bars = shown.canvas.model.bars
            let last = try #require(bars.last)
            @MainActor func newest(_ price: Double?) -> Bar? {
                let quote = Quote(symbol: "NVDA", last: price, lastTradeTimestamp: user.store.clock.now)
                return user.store.followingPrice(bars, quote: quote, interval: .minute5, extendedHours: true, of: nvda).bars.last
            }
            for price in [nil, 0, -1, -12.5, Double.nan] { #expect(newest(price) == last, "\(String(describing: price))") }
            #expect(newest(last.close - 1)?.close == last.close - 1, "a price that is one still moves it")
        }
    }

    // MARK: - 8. Pictures

    @Test("Pictures", arguments: Place.allCases, ["price", "noprice", "oldprice", "noprice-zh"])
    func pictures(_ place: Place, _ kind: String) async throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent(".build/pictures-of-mine", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await AppUser.opensKeel(settings: settings(kind.hasSuffix("-zh") ? .simplifiedChinese : .english), likeGateway: true) { user in
            user.marketMoves = false
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let shown = try await opens(place, in: user)
            await candlesStandStill(in: user)
            let closing = try #require(shown.canvas.model.bars.last?.close)
            if kind.hasPrefix("noprice") {
                await say(Self.withoutPrice[0].quote, of: nvda, in: user)
            } else {
                await say(
                    Quote(
                        symbol: "NVDA", last: closing, previousClose: Self.previousClose, feedKind: kind == "oldprice" ? .frozen : .live,
                        lastTradeTimestamp: user.clock.now.addingTimeInterval(kind == "oldprice" ? -600 : 0)
                    ), of: nvda, in: user
                )
            }
            await user.waits(.seconds(1))
            let root = try #require(user.window.contentView)
            root.layoutSubtreeIfNeeded()
            _ = try OffscreenRenderer.renderLightAndDark(view: root, size: root.bounds.size, scale: 2.0, to: folder, name: "a211-\(place)-\(kind)")
        }
    }

    // MARK: - 9. Speed

    /// Measures only with a folder for the result in `KEEL_A211_SPEED`: the models of Trade and Charts after a tick, and the picture of the chart with them.
    @Test("The time of a tick on Trade and on Charts")
    func speed() async throws {
        guard let notes = ProcessInfo.processInfo.environment["KEEL_A211_SPEED"] else { return }
        try await AppUser.opensKeel(settings: settings(), likeGateway: true) { user in
            user.marketMoves = false
            _ = try await opens(.tile, in: user)
            _ = try await opens(.trade, in: user)
            let timer = ContinuousClock()
            var trade: [Double] = [], charts: [Double] = []
            func milliseconds(_ duration: Duration) -> Double { Double(duration.components.attoseconds) / 1e15 + Double(duration.components.seconds) * 1_000 }
            let box = ChartBox(x: 0, y: 0, width: 1160, height: 760)
            for turn in 0..<220 {
                await user.broker.stepTick()
                await user.store.flushBrokerEvents()
                var start = timer.now
                let model = await user.store.tradeChartViewModel(symbol: "NVDA")
                let first = milliseconds(timer.now - start)
                start = timer.now
                let grid = user.store.chartsGridViewModelImmediate(box: box)
                let tiles = grid.tiles.map { user.store.chartTileContext(for: $0) }
                let second = milliseconds(timer.now - start)
                #expect(!model.bars.isEmpty && !tiles.isEmpty)
                if turn >= 20 { trade.append(first); charts.append(second) }
            }
            func middle(_ values: [Double]) -> String { String(format: "%.4f ms", values.sorted()[values.count / 2]) }
            func quarter(_ values: [Double]) -> String { String(format: "%.4f ms", values.sorted()[values.count / 4]) }
            let text = "Trade \(middle(trade)) (quarter \(quarter(trade))), Charts \(middle(charts)) (quarter \(quarter(charts)))\n"
            try text.write(toFile: "\(notes)/a211-speed.txt", atomically: true, encoding: .utf8)
        }
    }
}
