import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage

/// A225 core selection and preview-overlay rules (`ROW-BUTTONS.md` §§5 & 8):
/// - No table row is selected at start or after restart with saved state.
/// - Page changes, Portfolio tab changes, and Esc clear row selections (and multi-selection), while leaving
///   Trade's symbol, Charts, and an open Space preview untouched.
/// - Commands leading to a specific row navigate/switch tab first and then select that row.
/// - With nothing selected, Down selects the first row and Up selects the last row.
/// - Opening the docked preview reserves zero width (`dockedReservationWidth == 0`, `fittedPositionsTable == nil`).
@Suite("A225 row selection clearing and preview layout")
@MainActor
struct RowSelectionA225Tests {
    private func makeStore(root: URL? = nil) async throws -> (store: KeelStore, root: URL) {
        let (store, dir) = try await KeelStore.makeInMemoryTestStore(rootDirectory: root)
        try await store.start()
        await store.flushBrokerEvents()
        return (store, dir)
    }

    @Test("Start and restart with saved state keep no table row selected")
    func startAndRestartKeepNoRowSelected() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("keel-a225-restart-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        do {
            let (store, _) = try await makeStore(root: root)
            #expect(store.selection == nil)
            #expect(store.multiSelectedPositionIds.isEmpty)

            store.setSelection(.position(id: "MSFT"))
            #expect(store.selection == .position(id: "MSFT"))
            await store.shutdown()
        }

        // Restart against the exact same persisted workspace directory.
        let (restarted, _) = try await makeStore(root: root)
        #expect(restarted.selection == nil, "Restarting with saved state must not pre-select any table row")
        #expect(restarted.multiSelectedPositionIds.isEmpty)
        await restarted.shutdown()
    }

    @Test("Page change, Portfolio tab change, back/forward, and Esc clear row selections while preserving Trade symbol and open Space preview")
    func clearSelectionOnNavigationTabAndEscape() async throws {
        let (store, root) = try await makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        // 1. Portfolio tab change clears single and multi-row selection.
        store.setT17SelectionAndMulti(selection: .position(id: "MSFT"), multiIds: ["MSFT", "AAPL"])
        #expect(!store.multiSelectedPositionIds.isEmpty)
        store.selectPortfolioTab(.orders)
        #expect(store.selection == nil)
        #expect(store.multiSelectedPositionIds.isEmpty)

        // 2. Switching back to Positions stays unselected.
        let firstOrderId = try #require(store.effectiveOpenOrders.first?.id)
        store.setSelection(.order(id: firstOrderId))
        store.selectPortfolioTab(.filled)
        #expect(store.selection == nil)
        store.selectPortfolioTab(.cancelled)
        #expect(store.selection == nil)
        store.selectPortfolioTab(.positions)
        #expect(store.selection == nil)

        // 3. Page change clears row selection and does NOT touch Trade's activeSymbol.
        await store.selectSymbol("AMD", page: .trade)
        #expect(store.navigation.activeSymbol == "AMD")
        await store.navigate(to: .portfolio)
        store.setSelection(.position(id: "MSFT"))
        await store.navigate(to: .history)
        #expect(store.selection == nil)
        #expect(store.navigation.activeSymbol == "AMD", "Clearing Portfolio row selection must not alter Trade's activeSymbol")

        // Back / forward clears History row selection too.
        if let firstTrade = store.tradeHistory.content.trades.first {
            store.setSelection(.trade(firstTrade.id))
            #expect(store.selection == .trade(firstTrade.id))
            let wentBack = await store.navigateBack()
            #expect(wentBack)
            #expect(store.navigation.page == .portfolio)
            #expect(store.selection == nil)
        }

        // 4. Open Space preview stays open with the same symbol across tab and page switches, with no row selected.
        store.setSelection(.position(id: "NVDA"))
        store.openPeek()
        #expect(store.overlays.isPeekOpen)
        #expect(store.peekPanelViewModel().target.primarySymbol == "NVDA")

        store.selectPortfolioTab(.cancelled)
        #expect(store.overlays.isPeekOpen)
        #expect(store.selection == nil)
        #expect(store.peekPanelViewModel().target.primarySymbol == "NVDA")

        await store.navigate(to: .history)
        #expect(store.overlays.isPeekOpen)
        #expect(store.selection == nil)
        #expect(store.peekPanelViewModel().target.primarySymbol == "NVDA")

        // 5. Esc: first Esc closes preview without clearing a newly selected row; second Esc clears the row selection.
        await store.navigate(to: .portfolio)
        store.selectPortfolioTab(.positions)
        store.setSelection(.position(id: "MSFT"))
        #expect(store.overlays.isPeekOpen)
        #expect(await store.handleEscape() == .closedPeekPanel)
        #expect(!store.overlays.isPeekOpen)
        #expect(store.selection == .position(id: "MSFT"), "First Esc closes preview without clearing row selection")
        #expect(await store.handleEscape() == .clearedSelection)
        #expect(store.selection == nil, "Second Esc clears row selection")

        // 6. Esc on Trade does NOT clear Trade's activeSymbol.
        await store.selectSymbol("AMD", page: .trade)
        #expect(store.navigation.activeSymbol == "AMD")
        _ = await store.handleEscape()
        #expect(store.navigation.activeSymbol == "AMD")

        await store.shutdown()
    }

    @Test("Commands leading to a specific row navigate first and then select that row; arrows select first or last from nil")
    func targetedJumpsAndArrowsFromNil() async throws {
        let (store, root) = try await makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        // Down from nil selects the first position; Up from nil selects the last position.
        store.setSelection(nil)
        let rows = store.currentPortfolioRowsForPeek()
        #expect(rows.count >= 2)
        #expect(store.walkPeekSelection(key: .down))
        #expect(store.selection == rows.first, "Down from no selection must select the first row")
        store.setSelection(nil)
        #expect(store.walkPeekSelection(key: .up))
        #expect(store.selection == rows.last, "Up from no selection must select the last row")

        // Risk jump navigates to Portfolio Positions first and then selects that position.
        await store.navigate(to: .trade)
        let notifVM = NotificationsViewModel(store: store)
        if let risk = store.positionRisks().first {
            await notifVM.showRiskInPortfolio(risk.id)
            #expect(store.navigation.page == .portfolio)
            #expect(store.portfolioState.activeTab == .positions)
            #expect(store.selection == .position(id: risk.positionId))
        }

        // Order chip jump switches to Orders tab first and then selects that order.
        if let nvdaOrder = store.effectiveOpenOrders.first(where: { $0.contract.symbol == "NVDA" }) {
            store.selectPortfolioTab(.orders, symbolFilter: "NVDA")
            store.setSelection(.order(id: nvdaOrder.id))
            #expect(store.portfolioState.activeTab == .orders)
            #expect(store.selection == .order(id: nvdaOrder.id))
        }

        await store.shutdown()
    }

    @Test("Part 2: docked preview geometry reserves zero width and keeps 560 x 610 at right edge 14, top 66")
    func dockedPreviewGeometryCoversPageDirectly() async throws {
        let (store, root) = try await makeStore()
        defer { try? FileManager.default.removeItem(at: root) }

        store.setSelection(.position(id: "NVDA"))
        store.openPeek()
        for width in [960.0, 1280.0, 1440.0] {
            let vm = await store.settledPeekPanel(windowWidth: width, windowHeight: 900.0)
            #expect(vm.isDocked)
            #expect(vm.layout.dockedReservationWidth == 0.0)
            #expect(vm.layout.isTightDockedTable == false)
            #expect(vm.layout.chartsGridDockedToolbarAllowance == 0.0)
            #expect(vm.layout.fittedPositionsTable == nil)
            #expect(vm.layout.panelRect.width == 560.0)
            #expect(vm.layout.panelRect.x == width - 560.0 - 14.0)
            #expect(vm.layout.panelRect.y == 66.0)
        }
        await store.shutdown()
    }
}
