import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage

/// `PLAN.md` A122, point 1: a key never acts on another stock than the one that a page marks.
@MainActor
@Suite("A122: the ring and the keys")
struct RingAndKeysTests {
    /// Everything that the page in front, and the list beside it, draw as chosen.
    private func marks(of store: KeelStore) async -> [String] {
        var marks = await store.watchlistViewModel().rows.filter(\.isSelected).map { "list \($0.symbol)" }
        switch (store.navigation.page, store.navigation.activeDisplayMode) {
        case (.trade, .gallery?):
            marks += store.tradeGalleryViewModelImmediate().tiles.filter(\.isSelected).map { "gallery \($0.symbol)" }
        case (.charts, _):
            marks += await store.chartsGridViewModel().tiles.filter(\.isSelected).map { "tile \($0.symbol)" }
        case (.portfolio, .gallery?):
            marks += await store.portfolioViewModel().gallery.tiles.filter { $0.isSelected && $0.kind != .fillTradeDay }.map { "tile \($0.underlyingSymbol)" }
        case (.portfolio, _):
            let page = await store.portfolioViewModel()
            switch store.portfolioState.activeTab {
            case .positions: marks += page.positionsTab.rows.filter(\.isSelected).map { "row \($0.underlyingSymbol)" }
            case .orders:
                marks += page.ordersTab.workingRows.filter(\.isSelected).map { "row \($0.underlyingSymbol)" }
                marks += page.ordersTab.doneTodayRows.filter(\.isSelected).map { "row \($0.underlyingSymbol)" }
            case .filled: marks += page.filledTab.daySections.flatMap(\.rows).filter(\.isSelected).map { "row \($0.underlyingSymbol)" }
            case .cancelled: marks += page.cancelledTab.rows.filter(\.isSelected).map { "row \($0.underlyingSymbol)" }
            }
        case (.notifications, _):
            if case .notification(let id)? = store.previewSelection, let symbol = store.symbolOfSelection(.notification(id: id)) {
                marks.append("notification \(symbol)")
            }
        default: break
        }
        return marks
    }

    /// The pages, and what of them can be in front.
    private static let places: [(name: String, go: @MainActor (KeelStore) async -> Void)] = {
        var places: [(name: String, go: @MainActor (KeelStore) async -> Void)] = []
        for mode in [WorkspaceDisplayMode.list, .gallery] {
            for tab in PortfolioTabId.allCases {
                places.append(("Portfolio \(tab) \(mode)", { store in
                    await store.navigate(to: .portfolio)
                    store.setDisplayMode(mode, for: .portfolio)
                    store.selectPortfolioTab(tab)
                }))
            }
            places.append(("Trade \(mode)", { store in
                await store.navigate(to: .trade)
                store.setDisplayMode(mode, for: .trade)
            }))
        }
        for page in [WorkspacePageId.charts, .notifications, .history] {
            places.append(("\(page)", { await $0.navigate(to: page) }))
        }
        return places
    }()

    @Test("Whatever is selected, and wherever: what the page then in front marks is what Buy, Sell, the alert and Close Position are about")
    func everywhere() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        // A symbol on the page that is in none of the lists, as in the report of the testers.
        await store.selectSymbol("KO", page: .trade, tradeSubView: .chart)
        let mine = try #require(store.watchlists.first { $0.id == store.selectedWatchlistId }?.symbols)
        #expect(!mine.contains("KO"))

        var things: [WorkspaceSelection?] = [nil, .symbol("KO"), .index("SPX")]
        things += mine.prefix(2).map { .symbol($0) }
        things += store.effectivePositions.prefix(4).map { .position(id: $0.id) }
        things += store.effectiveOpenOrders.prefix(2).map { .order(id: $0.id) }
        things += store.shownFills.prefix(2).map { .fill(id: $0.id) }
        things += store.effectiveCompletedOrders.prefix(2).map { .cancelledOrder(id: $0.order.id) }
        things += store.alertEngineState.rules.prefix(1).map { .alert(id: $0.id) }
        things += store.notificationEntries.prefix(2).map { .notification(id: $0.id) }
        #expect(things.count > 14)

        var marked = 0
        for from in Self.places where ["Portfolio positions list", "Portfolio orders gallery", "Trade list", "Trade gallery", "charts", "notifications"].contains(from.name) {
            for thing in things {
                await from.go(store)
                store.setSelection(thing)
                for to in Self.places {
                    await to.go(store)
                    let marks = await marks(of: store), symbols = Set(marks.compactMap { $0.split(separator: " ").last.map(String.init) })
                    let place = "\(thing.map { "\($0)" } ?? "nothing") selected on \(from.name), then \(to.name): \(marks)"
                    #expect(symbols.count <= 1, "\(place)")
                    guard let symbol = symbols.first else { continue }
                    marked += 1
                    #expect(store.effectiveTradeSymbol == symbol, "\(place), the keys act on \(store.effectiveTradeSymbol)")
                    #expect(store.commandMenuState().tradeSymbol == symbol, "\(place)")
                    if let position = store.positionForTradeMenu { #expect(position.contract.symbol == symbol, "\(place)") }
                    if let option = store.optionForTradeMenu { #expect(option.symbol == symbol, "\(place)") }
                }
            }
        }
        // A225 clears table row selections across page and Portfolio tab changes, leaving ~127 marked combinations across pages.
        #expect(marked > 100, "\(marked)")
    }

    @Test("PRF-trade-1: a symbol that the list does not have gives no tile a ring; the preview chooses one, and then the keys act on it")
    func noTileOfTheSymbol() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.selectSymbol("KO", page: .trade, tradeSubView: .chart)
        store.setDisplayMode(.gallery, for: .trade)
        #expect(store.tradeGalleryViewModelImmediate().tiles.allSatisfy { !$0.isSelected })
        #expect(store.effectiveTradeSymbol == "KO")
        #expect(await !store.activateSelectedTradeGalleryTile())

        store.togglePeek()
        let ring = try #require(store.tradeGalleryViewModelImmediate().tiles.first { $0.isSelected })
        #expect(store.effectiveTradeSymbol == ring.symbol)
        store.closeQuickLook()
        #expect(store.tradeGalleryViewModelImmediate().tiles.filter(\.isSelected).map(\.symbol) == [store.effectiveTradeSymbol])
        _ = await store.dispatchCommand(.buy)
        #expect(store.activeOrderDraft?.contract.symbol == ring.symbol)
    }

    @Test("An index with the ring cannot be bought, and no other stock is bought in its place; Back takes the keys back too")
    func indexAndBack() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
        store.setDisplayMode(.gallery, for: .trade)
        store.setSelection(.index("SPX"))
        #expect(store.effectiveTradeSymbol == "SPX" && !store.commandMenuState().isTradeSymbolTradable)
        _ = await store.dispatchCommand(.buy)
        #expect(store.activeOrderDraft == nil)

        await store.selectSymbol("AAPL", page: .trade, tradeSubView: .chart)
        await store.navigateBack()
        #expect(store.navigation.activeSymbol == "NVDA" && store.effectiveTradeSymbol == "NVDA")
    }

    @Test("PRF-trade-2: a symbol found in the search and Return in the list show their chart, from the gallery too")
    func opensTheChart() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.navigate(to: .trade)
        store.setDisplayMode(.gallery, for: .trade)
        await store.openFromSearch(try Contract.stock("IWM"))
        #expect(store.navigation.tradeDisplayMode == .list && store.navigation.activeSymbol == "IWM")
        store.setDisplayMode(.gallery, for: .trade)
        store.setSelection(.symbol("AAPL"))
        #expect(await store.handleWatchlistKeyEvent(KeyInputEvent(key: .return)))
        #expect(store.navigation.tradeDisplayMode == .list && store.navigation.activeSymbol == "AAPL")
    }
}
