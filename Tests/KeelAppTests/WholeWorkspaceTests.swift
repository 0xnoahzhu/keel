import AppKit
import Foundation
import Testing
@testable import KeelDomain
import KeelSimulate
import KeelTestSupport
@testable import KeelStorage
@testable import KeelCore
@testable import KeelUI
@testable import KeelApp

/// The whole workspace without a window on a broker that knows nothing of the sample day: every page, tab, popover, sheet and
/// window is opened, drawn and read (`PLAN.md` `A22`, points 3 to 5).
@MainActor
final class WholeWorkspace {
    let broker: OtherMarketBroker
    let clock: TestClock
    let store: KeelStore
    let window: MainWindowController
    private let root: URL
    private var isSilent: Bool

    init(mode: OtherMarketBroker.Mode = .normal) async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        clock = TestClock(now: OtherMarketBroker.referenceNow)
        broker = OtherMarketBroker(clock: clock, mode: mode)
        isSilent = mode == .silent
        (store, root) = try await KeelStore.makeIsolated(
            broker: broker, clock: clock, firstStart: .empty, refreshInterval: .milliseconds(200)
        )
        try await store.start()
        for symbol in ["ZZTA", "QRNX", "VLTX", "KLYR", "BRMX", "MVRK"] {
            _ = try await store.watchlistStore.addSymbol(symbol, toListId: WatchlistSet.defaultSelectedId)
        }
        _ = try await store.watchlistStore.createList(name: "Second", symbols: ["ZNTH", "BRMX"])
        await store.refreshT16UndoAndWatchlists()
        await store.selectWatchlist(id: WatchlistSet.defaultSelectedId)
        await store.selectSymbol("ZZTA", page: .trade, tradeSubView: .chart)
        window = MainWindowController(store: store, createLiveWindow: false)
        window.workspaceRootView.frame = CGRect(origin: .zero, size: CGSize(width: 1_440, height: 900))
        await settle()
    }

    /// Lets the questions of what is on screen be asked and answered, and the answers reach the screen.
    func settle() async {
        var asked: [MarketSurface: Set<MarketNeed>] = [:]
        for _ in 0..<5 {
            await store.flushBrokerEvents()
            clock.advance(by: .milliseconds(200))
            await store.flushBrokerEvents()
            window.syncFromStore()
            window.workspaceRootView.layoutSubtreeIfNeeded()
            if !isSilent { await store.market.settled() }
            try? await Task.sleep(for: .milliseconds(5))
            let needs = Dictionary(uniqueKeysWithValues: store.market.activeSurfaces.map { ($0, store.market.needs(for: $0)) })
            if needs == asked { break }
            asked = needs
        }
        await store.flushBrokerEvents()
        window.syncFromStore()
    }

    /// Every text on screen: drawn, written in fields, or spoken by VoiceOver, in the window and in a chart window beside it.
    func texts() throws -> Set<String> {
        var found = try texts(in: window.workspaceRootView)
        for pane in window.chartsPageViewController.popOutPanes.values {
            pane.setFrameSize(NSSize(width: 900, height: 600))
            pane.layoutSubtreeIfNeeded()
            found.formUnion(try texts(in: pane))
        }
        return found
    }

    /// Every text of one part of the window.
    func texts(in view: NSView) throws -> Set<String> {
        DrawnTextRecorder.start()
        defer { _ = DrawnTextRecorder.stop() }
        _ = try OffscreenRenderer.renderBitmap(view: view, size: view.frame.size, appearance: .aqua, scale: 1)
        return Set(DrawnTextRecorder.stop().map(\.text)).union(AppearanceAndAccessibilityApplier.spokenTexts(in: view))
    }

    /// The streams that are open at the broker.
    struct Streams: Equatable {
        var quotes: Set<String>
        var books: Set<String>
        var trades: Set<String>
        var bars: Set<String>
    }

    func openStreams() async -> Streams {
        Streams(
            quotes: await broker.activeQuoteContractIds(), books: await broker.activeDepthContractIds(),
            trades: await broker.activeTimeAndSalesContractIds(), bars: await broker.activeLiveBarSeriesKeys()
        )
    }

    /// Waits until the hub has given back what was held for a moment after its surface had closed; the running
    /// candles are held longest, five minutes (`A100`).
    func letGo() async {
        for _ in 0..<9 {
            clock.advance(by: .seconds(40))
            await settle()
        }
        // Candles that run stay for five minutes (`A100`).
        clock.advance(by: .seconds(MarketHubConfiguration().runningGraceSeconds))
        await settle()
    }

    /// Whether something lies over the page, or beside it.
    var isSomethingOpen: Bool {
        let overlays = store.overlays
        return overlays.popover != nil || overlays.sheet != nil || overlays.auxiliaryWindow != nil || overlays.isPeekOpen
            || store.isLocked || store.replayEngine.isReplaying || !store.chartsGridState.poppedOutWindows.isEmpty
    }

    /// Backs out of everything that lies open, then stands on `page`.
    func reset(to page: CommandId) async {
        if store.isLocked { _ = await store.enterLockPINText("123456") }
        for _ in 0..<12 {
            if await store.handleEscape() == .none { break }
        }
        if store.replayEngine.isReplaying { _ = store.returnToLive() }
        for chartWindow in store.chartsGridState.poppedOutWindows {
            _ = await store.returnChartsPopOutToMainWindow(setId: chartWindow.setId)
        }
        if store.navigation.tradeDisplayMode != .list { store.setDisplayMode(.list, for: .trade) }
        if store.navigation.portfolioDisplayMode != .list { store.setDisplayMode(.list, for: .portfolio) }
        if store.isWhatIfOpen { store.setWhatIfOpen(false) }
        if store.portfolioState.activeTab != .positions { store.selectPortfolioTab(.positions) }
        await store.setTradeDetailsVisible(false)
        if store.navigation.activeSymbol != "ZZTA" { await store.selectSymbol("ZZTA", page: .trade, tradeSubView: .chart) }
        _ = await store.dispatchCommand(page)
        await settle()
    }

    func close() async {
        await broker.setMode(.normal)
        await window.shutdown()
        await store.shutdown()
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Every Surface

    struct Stop {
        let name: String
        var page: CommandId = .trade
        /// A page or a part of one: nothing lies over it.
        var isPage = false
        let open: @MainActor (WholeWorkspace) async -> Void
    }

    private static let anchor = OverlayAnchorRect(x: 600, y: 200, width: 40, height: 20)

    private static let option = try! Contract.option(
        underlying: "ZZTA", expiry: "20270618", strike: 7.5, right: .call
    )

    private static func popover(_ id: String, _ page: CommandId = .trade, argument: String? = nil) -> Stop {
        Stop(name: id, page: page) { $0.store.togglePopover(id, anchor: anchor, argument: argument) }
    }

    private static func peek(_ name: String, tab: PeekTabId = .overview, _ choose: @escaping @MainActor (KeelStore) -> WorkspaceSelection?) -> Stop {
        Stop(name: "peek \(name) \(tab.rawValue)", page: .portfolio) { workspace in
            guard let selection = choose(workspace.store) else { return }
            // The row is selected in its own tab: the preview shows nothing that is not in front.
            switch selection {
            case .order: workspace.store.selectPortfolioTab(.orders)
            case .fill: workspace.store.selectPortfolioTab(.filled)
            case .tradeDay:
                workspace.store.selectPortfolioTab(.filled)
                workspace.store.setDisplayMode(.gallery, for: .portfolio)
            case .cancelledOrder: workspace.store.selectPortfolioTab(.cancelled)
            default: workspace.store.selectPortfolioTab(.positions)
            }
            workspace.store.setSelection(selection)
            workspace.store.openPeek()
            await workspace.settle()
            if tab != .overview { workspace.store.selectPeekTab(tab) }
        }
    }

    static let stops: [Stop] = {
        var stops: [Stop] = []
        for tab in PortfolioTabId.allCases {
            for mode in [WorkspaceDisplayMode.list, .gallery] {
                stops.append(Stop(name: "portfolio \(tab.rawValue) \(mode.rawValue)", page: .portfolio, isPage: true) {
                    $0.store.selectPortfolioTab(tab)
                    $0.store.setDisplayMode(mode, for: .portfolio)
                })
            }
        }
        stops += [
            popover("account.margin", .portfolio), popover("portfolio.columns", .portfolio),
            Stop(name: "portfolio.modify", page: .portfolio) { workspace in
                for order in workspace.store.liveOpenOrders
                where workspace.store.openModifyOrderPopover(orderId: order.id, anchor: anchor) { return }
            },
            Stop(name: "what if", page: .portfolio, isPage: true) {
                $0.store.selectPortfolioTab(.positions)
                $0.store.setWhatIfOpen(true)
            }
        ]
        for tab in TradeDetailTabId.allCases {
            stops.append(Stop(name: "trade \(tab.rawValue)", isPage: true) {
                await $0.store.setTradeDetailsVisible(true)
                $0.store.selectTradeDetailTab(tab)
            })
        }
        stops += [
            Stop(name: "trade gallery", isPage: true) { $0.store.setDisplayMode(.gallery, for: .trade) },
            Stop(name: "trade gallery tile") {
                $0.store.setDisplayMode(.gallery, for: .trade)
                await $0.settle()
                $0.store.togglePopover("tradeGallery.tile", anchor: anchor, argument: "QRNX")
            },
            Stop(name: "replay") { _ = $0.store.enterReplay(dayOffset: -1, relativeMinuteET: 700) },
            Stop(name: "news provider") {
                $0.store.selectTradeDetailTab(.news)
                await $0.settle()
                $0.store.togglePopover("detail.newsProvider", anchor: anchor)
            },
            Stop(name: "news story") {
                $0.store.selectTradeDetailTab(.news)
                await $0.settle()
                let id = $0.window.tradePageViewController.detailViewController.viewModel.news.headlines.first?.id
                $0.store.togglePopover("detail.news", anchor: anchor, argument: id)
            },
            Stop(name: "activity row") {
                $0.store.selectTradeDetailTab(.activity)
                await $0.settle()
                let id = $0.window.tradePageViewController.detailViewController.viewModel.activity.dayGroups.first?.rows.first?.id
                $0.store.togglePopover("detail.activity", anchor: anchor, argument: id)
            },
            Stop(name: "replay event") {
                let id = $0.store.replayTimelineViewModel(trackWidth: 800, trackHeight: 40).eventPins.first?.event.id
                $0.store.togglePopover("timeline.event", anchor: anchor, argument: id)
            },
            Stop(name: "watchlist.add") {
                _ = await $0.store.openWatchlistAddSymbolField()
                $0.store.updateWatchlistAddQuery("m", anchor: anchor)
            },
            popover("chart.iv"), popover("timeline.calendar"), popover("palette"), popover("notifications.bell"),
            popover("watchlist.pick"),
            Stop(name: "palette with a name") {
                _ = await $0.store.dispatchCommand(.search)
                await $0.settle()
                $0.window.commandPalettePopover.setQuery("zeta")
            },
            Stop(name: "chain", page: .chain, isPage: true) { _ in }, popover("options.cols", .chain),
            Stop(name: "strategy", page: .chain, isPage: true) {
                _ = await $0.window.tradePageViewController.optionChainViewController.applyStrategyTemplate(.ironCondor)
            },
            Stop(name: "charts", page: .charts, isPage: true) { _ in },
            popover("grid.sync", .charts), popover("grid.arrange", .charts), popover("grid.add", .charts),
            popover("grid.tile", .charts, argument: "QRNX"),
            popover("grid.chart", .charts, argument: "QRNX"),
            Stop(name: "grid.set", page: .charts) {
                $0.store.togglePopover("grid.set", anchor: anchor, argument: $0.store.chartsGridState.activeSetId)
            },
            Stop(name: "chart window", page: .charts) { _ = await $0.store.popOutChartsSet() },
            Stop(name: "notifications", page: .notifications, isPage: true) { _ in },
            Stop(name: "buy", page: .buy) { _ in },
            Stop(name: "sell", page: .sell) { _ in },
            Stop(name: "review", page: .buy) {
                if let ticket = $0.store.orderTicket() { _ = $0.store.openReview(of: ticket) }
            },
            Stop(name: "closing review", page: .portfolio) {
                guard let held = $0.store.livePositions.first else { return }
                _ = await $0.store.openClosingReview(contractId: held.contract.id)
            },
            Stop(name: "option order") { _ = await $0.store.openOrderTicket(for: option, side: .buy) },
            Stop(name: "alert on an option") {
                _ = await $0.store.openOrderTicket(for: option, side: .buy)
                await $0.store.closeOrderWindow()
                $0.store.openAlertWindow(.option(contractId: option.id))
            },
            Stop(name: "change order") {
                if let order = $0.store.liveOpenOrders.first { _ = await $0.store.openOrderChange(id: order.id) }
            },
            Stop(name: "alert") { $0.store.openAlertWindow(.symbol("ZZTA")) },
            Stop(name: "alert on a position") { workspace in
                if let id = workspace.store.livePositions.first?.id { workspace.store.openAlertWindow(.position(id: id)) }
            },
            Stop(name: "alert on the account") { $0.store.openAlertWindow(.account) },
            Stop(name: "manage lists", page: .manageLists) { _ in },
            Stop(name: "shortcuts", page: .shortcuts) { _ in },
            Stop(name: "about", page: .about) { _ in },
            Stop(name: "locked", page: .lock) { _ in },
            Stop(name: "locked with the list", page: .lock) { await $0.window.lockScreenCoverView.viewModel.togglePicker() }
        ]
        for pane in SettingsPane.allCases {
            stops.append(Stop(name: "settings \(pane.rawValue)") { $0.store.openSettings(pane: pane) })
        }
        for tab in PeekTabId.allCases {
            stops.append(peek("stock", tab: tab) { store in
                store.livePositions.first { $0.contract.kind != .option }.map { .position(id: $0.id) }
            })
        }
        stops += [
            peek("symbol") { _ in .symbol("QRNX") },
            peek("index") { _ in .index("SPX") },
            peek("order") { store in store.liveOpenOrders.first.map { .order(id: $0.id) } },
            peek("fill") { store in store.liveExecutions.first.map { .fill(id: $0.id) } },
            peek("day") { _ in .tradeDay(id: "d-1") }
        ]
        return stops
    }()

    /// Opens a surface while the clock runs: a broker that never answers holds nothing up for longer than ten seconds.
    private func open(_ stop: Stop) async throws {
        var isOpen = false
        let opening = Task {
            await stop.open(self)
            isOpen = true
        }
        for round in 0..<200 where !isOpen {
            try await Task.sleep(for: .milliseconds(5))
            if round >= 100 { clock.advance(by: .milliseconds(100)) }
        }
        #expect(isOpen, "'\(stop.name)' waits for the broker without a limit")
        if isOpen { await opening.value } else { throw StuckSurface(name: stop.name) }
    }

    struct StuckSurface: Error { let name: String }

    func walk(_ visit: (Stop) async throws -> Void) async throws {
        for stop in Self.stops {
            await reset(to: stop.page)
            try await open(stop)
            await settle()
            try await visit(stop)
        }
    }
}

@Suite("A22: the whole workspace on another market", .serialized)
@MainActor
struct WholeWorkspaceTests {
    /// Words of the sample that Keel itself says on every market: the stocks of the lock screen (`design/docs/LOCK-SPEC.md`),
    /// the examples of an order, and the fund that stands in for an index.
    private static let keelsOwnWords: [(stop: String, text: String)] = [
        ("settings trading", "Buy 100 NVDA at 184.30 or better, good for the day"),
        ("peek index overview", "An index cannot be traded. Trade SPY or its options."),
        ("peek index overview", "View only \u{00B7} SPY follows this index"),
        ("peek index overview", "Open SPY"), ("peek index overview", "SPY"),
        // What two columns are measured against (A123).
        ("portfolio.columns", "Against SPY, counted by Keel from IB\u{2019}s daily candles; IB Gateway has no beta"),
        ("portfolio.columns", "The position\u{2019}s delta in SPY shares, weighted by beta"),
        // What VoiceOver hears of the same button and the same line.
        ("peek index overview", "Open SPY on Trade"), ("peek index overview", "Open SPY on Trade (Return)"),
        ("peek index overview", "SPY, the ETF Keel trades for this index")
    ]
    private static let stopsWithTheLockList: Set<String> = ["locked", "locked with the list", "settings privacy"]

    /// The account of the sample, its days, and what NVDA and the account stood at.
    private static let sampleFigures = expression(of: [
        CanonicalMarket.accountId.text, CanonicalMarket.accountId.masked, "Dec 3", "Dec 4", "December 4", "Dec 11", "Dec 18", "248,840", "184.30"
    ])

    /// The same, and the symbols and names of the sample.
    private static let sampleWords: NSRegularExpression = {
        let instruments = CanonicalMarket.allInstruments.filter { !CanonicalMarket.indexSymbols.contains($0.symbol) }
        return expression(of: instruments.flatMap { [$0.symbol, $0.name] }.filter { $0.count > 1 }, and: sampleFigures.pattern)
    }()

    private static func expression(of words: [String], and other: String? = nil) -> NSRegularExpression {
        let own = "\\b(?:" + words.map(NSRegularExpression.escapedPattern(for:)).joined(separator: "|") + ")\\b"
        return try! NSRegularExpression(pattern: [own, other].compactMap { $0 }.joined(separator: "|"))
    }

    @Test("nothing of the sample appears on any page, tab, popover, sheet or window, and nothing stays subscribed")
    func anotherMarket() async throws {
        let workspace = try await WholeWorkspace()
        await workspace.reset(to: .portfolio)
        await workspace.letGo()
        let before = await workspace.openStreams()
        let kept = Set(["ZZTA", "QRNX", "VLTX", "KLYR", "BRMX", "MVRK", "SPX", "NDX", "RUT", "VIX"].map { OtherMarketBroker.contract(for: $0).id })
        #expect(before.quotes == kept, "the positions, the order, the list and the strip")
        #expect(before.books.isEmpty && before.trades.isEmpty)

        var spoken = 0
        try await workspace.walk { stop in
            let texts = try workspace.texts()
            spoken += texts.count
            #expect(stop.isPage || workspace.isSomethingOpen, "'\(stop.name)' opened")
            let own = Set(Self.keelsOwnWords.filter { $0.stop == stop.name }.map(\.text))
            let words = Self.stopsWithTheLockList.contains(stop.name) ? Self.sampleFigures : Self.sampleWords
            let strangers = texts.subtracting(own).filter {
                words.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil
            }
            #expect(strangers.isEmpty, "'\(stop.name)' shows \(strangers.sorted())")
        }
        #expect(spoken > 5_000, "the texts were read")

        await workspace.reset(to: .portfolio)
        await workspace.letGo()
        let after = await workspace.openStreams()
        #expect(after == before, "every surface gave back what it had asked for")

        workspace.store.openSettings(pane: .dataBudget)
        await workspace.settle()
        let texts = try workspace.texts()
        let lines = after.quotes.count + after.bars.count
        #expect(texts.contains("Market data lines: \(lines) of 100 (shared with TWS)"))
        #expect(texts.contains { $0.hasPrefix("Depth lines 0 of 3") })
        await workspace.close()
    }

    /// Numbers that Keel makes itself when the market is silent, and from what.
    private static let keelsOwnNumbers: [(stop: String, numbers: Set<String>)] = [
        // The stress of the positions and of the account that the broker sent, five percent down.
        ("what if", ["176,494.36", "182,832.95", "2,890.38", "6.97", "699,638.85", "8.8", "91.2", "1,097.05", "867.05", "1,521.25",
                     "1,668.05", "146.80", "5.0"]),
        // The order that the broker sent: its value, what IBKR may take for it, and the scale around its price.
        ("peek order overview", ["1,570.00", "0.70", "1.34"]), ("change order", ["7.825", "7.850", "7.875", "1,570.00", "0.01"]),
        // The fill that the broker sent: 100 at 7.20, and with its commission.
        ("peek fill overview", ["720.00", "721.00"]),
        // The position that the broker sent: 400 at 6.90. The account that it sent: its cushion.
        ("peek stock details", ["2,760.00"]), ("account.margin", ["96.4"]),
        // The share of that position in the account: a column of Positions that gives way at this width of the window.
        ("peek stock overview", ["1.6"]),
        // Keel's estimate of the order that closes it, until IBKR answers: from the position and the account that it sent.
        // What is left to buy with is worked out from the margin of the preview.
        ("closing review", ["184,500.00", "26,000.00", "26,587.20", "31,000.00", "31,734.00", "587.20", "734.00", "1.25", "701,707.00"]),
        // The least step of a US stock, not said to be IBKR's; what the first move of an alert is, its least number, and the strike,
        // which the order window writes in full.
        ("buy", ["0.01"]), ("sell", ["0.01"]), ("option order", ["0.01", "7.5", "7.50"]), ("review", ["0.01"]),
        ("alert", ["1.5", "0.01"]), ("alert on a position", ["1.5"]), ("alert on an option", ["1.5", "7.5", "0.1"]),
        // Keel, the Gateway and the settings.
        ("about", ["0.0"]), ("settings about", ["0.0"]), ("settings connection", ["127.0", "0.1", "10.53"]), ("settings trading", ["0.6", "184.30"])
    ]

    @Test("with a silent broker no surface waits for ever, and none shows a number that nobody sent")
    func silentBroker() async throws {
        let workspace = try await WholeWorkspace(mode: .silent)
        // The Portfolio page shows the account, the positions, the orders and the fills: the broker has sent those.
        var sent: Set<String> = []
        try await workspace.walk { stop in
            let texts = try workspace.texts()
            let numbers = numbers(in: texts)
            if stop.name.hasPrefix("portfolio ") {
                sent.formUnion(numbers)
                return
            }
            let own = Self.keelsOwnNumbers.first { $0.stop == stop.name }?.numbers ?? []
            let invented = numbers.subtracting(sent).subtracting(own)
            #expect(invented.isEmpty, "'\(stop.name)' shows \(invented.sorted()) in \(texts.filter { text in invented.contains(where: text.contains) }.sorted())")
        }
        await workspace.close()
    }

    @Test("one step of the market changes every surface that shows prices")
    func oneStep() async throws {
        let workspace = try await WholeWorkspace()
        let window = workspace.window
        let trade = window.tradePageViewController
        let surfaces: [(name: String, stop: WholeWorkspace.Stop, view: @MainActor () -> NSView)] = [
            ("list", stop("portfolio positions list"), { window.sidebarViewController.listPaneView }),
            ("strip", stop("portfolio positions list"), { window.marketStripView }),
            ("positions", stop("portfolio positions list"), { window.portfolioPageViewController.tableView }),
            ("positions as tiles", stop("portfolio positions gallery"), { window.portfolioPageViewController.galleryView }),
            ("account", stop("portfolio positions list"), { window.portfolioPageViewController.accountSummaryView }),
            ("quote", stop("trade book"), { trade.quoteHeaderView }),
            ("chart", stop("trade book"), { trade.chartCanvasView }),
            ("book and trades", stop("trade book"), { trade.detailViewController.bookAndTapeView }),
            ("gallery of Trade", stop("trade gallery"), { trade.galleryView }),
            ("chain", stop("chain"), { trade.optionChainViewController.view }),
            ("small charts", stop("charts"), { window.chartsPageViewController.gridView }),
            ("order window", stop("buy"), { window.orderWindowSheetController.view }),
            ("preview", stop("peek stock overview"), { window.peekContainerController.cardView })
        ]
        for surface in surfaces {
            await workspace.reset(to: surface.stop.page)
            await surface.stop.open(workspace)
            await workspace.settle()
            await workspace.settle()
            let before = numbers(in: try workspace.texts(in: surface.view()))
            #expect(!before.isEmpty, "'\(surface.name)' shows prices")
            await workspace.settle()
            #expect(numbers(in: try workspace.texts(in: surface.view())) == before, "'\(surface.name)' stands still with the market")
            await workspace.broker.stepTick()
            await workspace.settle()
            let after = numbers(in: try workspace.texts(in: surface.view()))
            #expect(before != after, "'\(surface.name)' shows the new prices")
        }
        await workspace.close()
    }

    @Test("a replay asks for the past of the rows in sight, and of the others when they are scrolled into it")
    func scrolledIntoSight() async throws {
        let workspace = try await WholeWorkspace()
        let store = workspace.store
        // So low that only a few of the six rows can be seen below the pages.
        workspace.window.workspaceRootView.setFrameSize(NSSize(width: 1_440, height: 362))
        await workspace.reset(to: .trade)
        #expect(store.enterReplay(dayOffset: -1, relativeMinuteET: 700))
        await workspace.settle()
        let first = store.listRowsInSight
        #expect(first.first == "ZZTA" && (2...5).contains(first.count))
        #expect(!first.contains("MVRK"))
        func asked() -> Set<String> {
            Set(store.market.needs(for: .past).compactMap { need in
                if case .bars(let key, _) = need { return key.contract.symbol }
                return nil
            })
        }
        #expect(asked().isSuperset(of: first))
        #expect(!asked().contains("MVRK"))

        let scroll = try #require(
            workspace.window.sidebarViewController.listPaneView.subviews.lazy.compactMap { $0 as? NSScrollView }.first
        )
        let rows = try #require(scroll.documentView)
        rows.scroll(NSPoint(x: 0, y: rows.frame.height - scroll.contentView.bounds.height))
        await workspace.settle()
        #expect(store.listRowsInSight.contains("MVRK"))
        #expect(asked().contains("MVRK"))
        await workspace.close()
    }

    /// The numbers with a decimal point: prices, amounts, percentages.
    private func numbers(in texts: Set<String>) -> Set<String> {
        Set(texts.flatMap { $0.matches(of: /[0-9][0-9,]*\.[0-9]+/).map { String($0.output) } })
    }

    private func stop(_ name: String) -> WholeWorkspace.Stop {
        WholeWorkspace.stops.first { $0.name == name }!
    }
}
