import AppKit
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
@testable import KeelUI
@testable import KeelApp

/// What the details pane, the option chain and the order window ask of the broker while they can be seen, and only then.
@Suite("KeelApp A19 — Needs of What Is on Screen")
@MainActor
struct A19VisibleNeedsTests {

    private func withWindow(_ body: @MainActor (KeelStore, MainWindowController, _ settle: @MainActor () async -> Void) async throws -> Void) async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let window = MainWindowController(store: store, createLiveWindow: false)
        window.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        try await body(store, window) {
            for _ in 0..<2 {
                window.syncFromStore()
                window.workspaceRootView.layoutSubtreeIfNeeded()
                await store.market.settled()
            }
            window.syncFromStore()
        }
        await window.shutdown()
        await store.shutdown()
    }

    private func books(_ store: KeelStore, _ surface: MarketSurface) -> [String] {
        store.market.needs(for: surface).compactMap { if case .book(let contract, _) = $0 { contract.symbol } else { nil } }
    }

    private func optionQuotes(_ store: KeelStore) -> Set<Double> {
        Set(store.market.needs(for: .optionChain).compactMap {
            if case .quote(let contract) = $0 { contract.option?.strike } else { nil }
        })
    }

    @Test("The book follows the quote and the trades grow; without the pane nothing is asked")
    func bookMovesWithTheQuote() async throws {
        try await withWindow { store, window, settle in
            _ = await store.dispatchCommand(.trade)
            store.selectTradeDetailTab(.book)
            await settle()
            let pane = window.tradePageViewController.detailViewController.bookAndTapeView
            let firstTrades = try #require(pane.tapePane.viewModel).rows
            #expect(!firstTrades.isEmpty)

            for _ in 0..<5 {
                await store.stepSimulatedTick(count: 3)
                await settle()
                let contract = try #require(store.brokerContract(forSymbol: "NVDA"))
                let quote = try #require(store.liveQuote(for: contract))
                let rungs = pane.bookPane.rowPlacements.map(\.row)
                #expect(rungs.filter { $0.side == .ask }.map(\.price).min() == quote.ask)
                #expect(rungs.filter { $0.side == .bid }.map(\.price).max() == quote.bid)
            }
            let trades = try #require(pane.tapePane.viewModel).rows
            #expect(trades.first != firstTrades.first)

            #expect(books(store, .tradeDetail) == ["NVDA"])
            store.selectTradeDetailTab(.facts)
            await settle()
            #expect(books(store, .tradeDetail).isEmpty)
            store.selectTradeDetailTab(.book)
            await settle()
            #expect(books(store, .tradeDetail) == ["NVDA"])
            await store.navigate(to: .portfolio)
            await settle()
            #expect(store.market.needs(for: .tradeDetail).isEmpty)
        }
    }

    @Test("The chain quotes the rows in view, other rows when the scrolling rests, and none on another page")
    func chainQuotesRowsInView() async throws {
        try await withWindow { store, window, settle in
            // Low enough that the chain has more rows than fit.
            window.workspaceRootView.frame = CGRect(x: 0, y: 0, width: 960, height: 500)
            await store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
            await settle()
            let page = window.tradePageViewController.optionChainViewController
            await page.ensureChainLoaded()
            await settle()
            let shown = Set(page.chainTableView.visibleStrikes)
            #expect(!shown.isEmpty)
            #expect(optionQuotes(store) == shown)
            #expect(books(store, .tradeDetail).isEmpty)

            let scroll = try #require(page.chainTableView.subviews.compactMap { $0 as? NSScrollView }.first)
            let document = try #require(scroll.documentView)
            try #require(
                document.frame.height > scroll.contentView.bounds.height + 60,
                "\(document.frame.height) in \(scroll.contentView.bounds)"
            )
            let atTop = scroll.contentView.bounds.minY < 1
            scroll.contentView.scroll(to: CGPoint(x: 0, y: atTop ? document.frame.height - scroll.contentView.bounds.height : 0))
            scroll.reflectScrolledClipView(scroll.contentView)
            let after = Set(page.chainTableView.visibleStrikes)
            // The header speaks of the options at the money, wherever the chain was scrolled to (`A93`).
            let head = Set(store.market.needs(for: .optionChainHead).compactMap {
                if case .quote(let contract) = $0 { contract.option?.strike } else { nil }
            })
            #expect(head.count == 1)
            #expect(after != shown)
            #expect(optionQuotes(store) == shown, "While the chain moves nothing is asked.")
            let clock = try #require(store.clock as? TestClock)
            for _ in 0..<200 where optionQuotes(store) != after.union(head) {
                clock.advance(by: .milliseconds(50))
                try await Task.sleep(for: .milliseconds(1))
            }
            #expect(optionQuotes(store) == after.union(head), "It rests: the rows in view and what the header needs, and no others.")

            _ = await store.dispatchCommand(.charts)
            await settle()
            #expect(store.market.needs(for: .optionChain).isEmpty && store.market.needs(for: .optionChainHead).isEmpty)
        }
    }

    @Test("The order window asks for the book and the bars of its contract and gives them back when it closes")
    func orderWindowNeeds() async throws {
        try await withWindow { store, window, settle in
            _ = await store.dispatchCommand(.trade)
            _ = await store.dispatchCommand(.buy)
            await settle()
            #expect(books(store, .orderWindow) == ["NVDA"])
            #expect(!window.orderWindowSheetController.leftColumnView.chartCanvasView.model.bars.isEmpty)
            store.closeOrderWindowParkingDraft()
            await settle()
            #expect(store.market.needs(for: .orderWindow).isEmpty)
        }
    }
}
