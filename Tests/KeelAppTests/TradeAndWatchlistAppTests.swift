import AppKit
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
@testable import KeelUI
@testable import KeelApp
import KeelTestSupport

@Suite("KeelApp A03 — Watchlist Pane, Manage Lists, Popovers, and Core Graphics Interactive Chart")
@MainActor
struct TradeAndWatchlistAppTests {

    @Test("Trade page renders crisp Core Graphics in Light, Dark, and ud-swap without NaN, with zero tag collisions")
    func crispCoreGraphicsRenderingLightDarkAndUdSwap() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        _ = await store.dispatchCommand(.trade)
        _ = await store.dispatchCommand(.vap)
        await winCtrl.tradePageViewController.refreshAsyncState()
        // The candles are looked for on the disk before the broker is asked.
        await store.market.settled()
        await winCtrl.tradePageViewController.refreshAsyncState()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        let tradeVC = winCtrl.tradePageViewController
        let canvas = tradeVC.chartCanvasView
        #expect(canvas.frame.width > 400)
        #expect(canvas.frame.height > 160)
        #expect(!canvas.model.bars.isEmpty)
        #expect(canvas.model.volumeProfile != nil)

        // Verify zero NaN coordinates across resolved frame and non-overlapping placed tags
        let layout = canvas.currentLayout
        #expect(layout.frame.minPrice.isFinite)
        #expect(layout.frame.maxPrice.isFinite)
        #expect(layout.frame.step.isFinite && layout.frame.step > 0)

        let tags = canvas.placedTags
        #expect(!tags.isEmpty)
        for i in 0..<tags.count {
            #expect(tags[i].frame.minX.isFinite && tags[i].frame.minY.isFinite)
            for j in (i + 1)..<tags.count where tags[i].category == tags[j].category {
                #expect(!tags[i].frame.insetBy(dx: 0.5, dy: 0.5).intersects(tags[j].frame.insetBy(dx: 0.5, dy: 0.5)))
            }
        }

        let snapOut = tempDir.appendingPathComponent("render-check", isDirectory: true)
        let normalRender = try OffscreenRenderer.renderLightAndDark(
            view: winCtrl.workspaceRootView,
            size: KeelMetrics.windowDefaultSize,
            to: snapOut,
            name: "trade-normal"
        )
        #expect(!normalRender.lightMetrics.isBlank)
        #expect(!normalRender.darkMetrics.isBlank)
        #expect(normalRender.lightMetrics.meanBrightness - normalRender.darkMetrics.meanBrightness >= 20.0)

        // Swap rise/fall polarity (`ud-swap`) and switch to filled candles (`hollow`)
        _ = await store.dispatchCommand(.udSwap)
        _ = await store.dispatchCommand(.hollow)
        await tradeVC.refreshAsyncState()
        winCtrl.syncFromStore()
        #expect(winCtrl.theme.riseAndFallSwapped)
        #expect(canvas.model.candleFillStyle == .filled)

        let swappedRender = try OffscreenRenderer.renderLightAndDark(
            view: winCtrl.workspaceRootView,
            size: KeelMetrics.windowDefaultSize,
            to: snapOut,
            name: "trade-swapped"
        )
        #expect(!swappedRender.lightMetrics.isBlank)
        #expect(!swappedRender.darkMetrics.isBlank)

        await store.shutdown()
    }

    @Test("Click-to-pin bar readout (Esc unpins), order/alert line drag interactions, and 0.05-snapped instant alert + Undo")
    func chartPinBarLineDragAndInstantAlertWithUndo() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        _ = await store.dispatchCommand(.trade)
        await winCtrl.tradePageViewController.refreshAsyncState()
        // The page has asked for its bars; they come when the broker answers.
        await store.market.settled()
        await winCtrl.tradePageViewController.refreshAsyncState()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        let tradeVC = winCtrl.tradePageViewController
        let canvas = tradeVC.chartCanvasView

        // The candles are looked for on the disk before the broker is asked.
        await store.market.settled()
        await tradeVC.refreshAsyncState()

        // 1. Click-to-pin bar readout -> shows `Pinned` tag, then `Esc` unpins back to `Latest`.
        #expect(tradeVC.chartReadoutView.displayModel?.tagText == "Latest")
        let clickPt = CGPoint(x: canvas.bounds.width * 0.65, y: 80)
        canvas.simulateClick(at: clickPt)
        await tradeVC.refreshAsyncState()
        #expect(store.tradeChartState.instance().pinnedBar != nil)
        #expect(tradeVC.chartReadoutView.displayModel?.isPinned == true)
        #expect(tradeVC.chartReadoutView.displayModel?.tagText == "Pinned")

        #expect(canvas.simulateEscape() == true)
        await tradeVC.refreshAsyncState()
        #expect(store.tradeChartState.instance().pinnedBar == nil)
        #expect(tradeVC.chartReadoutView.displayModel?.tagText == "Latest")

        // 2. Dragging an alert tag moves the alert price level and records `"Move Alert"` on UndoStack; dragging a working order stages a pending modification without sending to broker.
        // Place a close-in working limit order on NVDA (`182.00`) so its line is inside the visible price plot.
        let nvdaContract = try #require(CanonicalMarket.contract(for: "NVDA"))
        let placedOrder = try await store.placeOrder(
            BrokerOrderRequest(
                contract: nvdaContract,
                side: .buy,
                orderType: "LMT",
                quantity: 100,
                limitPrice: 182.00,
                tif: .day
            )
        )
        await store.stepSimulatedTick(count: 1)

        let initialAlertCount = store.alertEngineState.rules.count
        let createdAlert = try #require(await store.createInstantPriceAlert(symbol: "NVDA", atRawPrice: 183.123))
        // `183.123` snaps to `0.05` increment -> `183.10`!
        #expect(abs((createdAlert.chartLevelPrice ?? 0) - 183.10) < 1e-6)
        #expect(store.alertEngineState.rules.count == initialAlertCount + 1)
        #expect(store.undoSnapshot.notesByArea[.alerts]?.canUndo == true)

        await tradeVC.refreshAsyncState()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        // Drag the alert tag on ChartCanvasView upward by 24 pt
        let alertTag = try #require(canvas.placedTags.first(where: { $0.lineId == "a:\(createdAlert.id)" }))
        let startAlertPt = CGPoint(x: alertTag.frame.midX, y: alertTag.frame.midY)
        canvas.simulateDrag(from: startAlertPt, to: CGPoint(x: startAlertPt.x, y: startAlertPt.y - 24), steps: 4)
        await tradeVC.refreshAsyncState()
        let movedRule = try #require(store.alertEngineState.rules.first(where: { $0.id == createdAlert.id }))
        #expect((movedRule.chartLevelPrice ?? 0) > 183.10)

        // Undo restores `183.10`, and a second Undo removes the instant alert completely!
        _ = await store.dispatchCommand(.undo)
        let restoredRule = try #require(store.alertEngineState.rules.first(where: { $0.id == createdAlert.id }))
        #expect(abs((restoredRule.chartLevelPrice ?? 0) - 183.10) < 1e-6)

        _ = await store.dispatchCommand(.undo)
        #expect(store.alertEngineState.rules.count == initialAlertCount)

        // Drag the working order tag (`o:<id>`) -> stages pending modification in `store.portfolioState.pendingModificationsByOrderId` without sending to broker!
        await tradeVC.refreshAsyncState()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        let orderTag = try #require(canvas.placedTags.first(where: { $0.lineId == "o:\(placedOrder.id)" }))
        let startOrdPt = CGPoint(x: orderTag.frame.midX, y: orderTag.frame.midY)
        canvas.simulateDrag(from: startOrdPt, to: CGPoint(x: startOrdPt.x, y: startOrdPt.y - 20), steps: 4)
        await tradeVC.refreshAsyncState()

        let pending = try #require(store.portfolioState.pendingModificationsByOrderId[placedOrder.id])
        #expect((pending.patch.limitPrice ?? 0) > 182.00)
        // Broker order itself remains untouched at `182.00` before Review confirmation!
        let brokerOpen = await store.broker.openOrders()
        let brokerOrd = try #require(brokerOpen.first(where: { $0.id == placedOrder.id }))
        #expect(brokerOrd.limitPrice == 182.00)

        // Option-click on chart canvas creates a `0.05`-snapped instant alert directly
        canvas.simulateClick(at: CGPoint(x: 160, y: 90), modifiers: [.option])
        await tradeVC.refreshAsyncState()
        #expect(store.alertEngineState.rules.count == initialAlertCount + 1)
        let optRule = try #require(store.alertEngineState.rules.last)
        let optPrice = try #require(optRule.chartLevelPrice)
        let remainder = (optPrice * 20.0).rounded() - (optPrice * 20.0)
        #expect(abs(remainder) < 1e-6)

        await store.shutdown()
    }

    @Test("Watchlist column min/max bounds, double-click reset, column move keeping Symbol first, and Manage Lists drag reorder")
    func watchlistColumnBoundsSymbolDragAndManageListsReorder() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        // Widen sidebar to `340 pt` so columns have full room up to their individual maximums (`Last: 48...132`, `Chg: 44...120`, `Chg %: 48...120`).
        winCtrl.setSidebarWidth(340)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        let listPane = winCtrl.sidebarViewController.listPaneView
        await listPane.refreshAsyncState()

        // 1. Default widths (`Last = 60`, `Chg = 50`, `Chg % = 54`)
        #expect(listPane.resolvedColumnLayout.widthsByColumn[.last] == 60)
        #expect(listPane.resolvedColumnLayout.widthsByColumn[.change] == 50)
        #expect(listPane.resolvedColumnLayout.widthsByColumn[.changePercent] == 54)

        // 2. Shrink `Last` past minimum -> clamps strictly to `48 pt`; Esc during resize cancels!
        await listPane.simulateColumnResize(column: .last, deltaX: 90.0)
        #expect(listPane.resolvedColumnLayout.widthsByColumn[.last] == 48)

        await listPane.simulateColumnResize(column: .last, deltaX: -200.0, cancelWithEscape: true)
        #expect(listPane.resolvedColumnLayout.widthsByColumn[.last] == 48)

        // Expand `Last` past maximum -> clamps to `<= 132 pt` while preserving `Symbol >= 72 pt`
        await listPane.simulateColumnResize(column: .last, deltaX: -200.0)
        let widenedLast = try #require(listPane.resolvedColumnLayout.widthsByColumn[.last])
        #expect(widenedLast <= 132 && widenedLast > 60)
        #expect(listPane.resolvedColumnLayout.symbolWidth >= 72)

        // Double-click left edge resets `Last` back to `60 pt`
        await listPane.simulateColumnDoubleClickReset(column: .last)
        #expect(listPane.resolvedColumnLayout.widthsByColumn[.last] == 60)

        // 3. Column drag reorder moves `Chg %` ahead of `Last`, while `Symbol` stays pinned first
        await listPane.simulateColumnMove(column: .changePercent, toVisibleIndex: 1)
        #expect(listPane.visibleColumns.first == .symbol)
        #expect(listPane.visibleColumns[1] == .changePercent)
        await store.resetAllWatchlistColumns()
        await listPane.refreshAsyncState()
        #expect(listPane.visibleColumns == [.symbol, .last, .change, .changePercent])

        // 4. Accessible column headers expose spoken sort direction (`"Change %, sorted, largest first"`)
        await store.cycleWatchlistSort(column: .changePercent)
        await listPane.refreshAsyncState()
        let pctHeader = try #require(listPane.columnHeaderModels.first(where: { $0.id == .changePercent }))
        #expect(pctHeader.isBold)
        #expect(pctHeader.accessibilityLabel == "Change %, sorted, largest first")

        // Dragging a symbol in a sorted list changes nothing and posts `"Sorted by Change %."` refusal note with `My Order`
        let sortedSymbolsBefore = store.watchlists.first(where: { $0.id == "mine" })?.symbols
        await listPane.simulateSymbolRowDrag(fromIndex: 0, toIndex: 3)
        #expect(store.watchlistUIState.sortedDragRefusal?.actionButtonTitle == "My Order")
        #expect(store.watchlists.first(where: { $0.id == "mine" })?.symbols == sortedSymbolsBefore)

        // Reset back to My Order and drag symbol row `0` (`NVDA`) to `2` + Esc revert + drop Undo
        await store.resetWatchlistSortToMyOrder()
        await listPane.refreshAsyncState()
        await listPane.simulateSymbolRowDrag(fromIndex: 0, toIndex: 2, cancelWithEscape: true)
        #expect(store.watchlists.first(where: { $0.id == "mine" })?.symbols.first == "NVDA")

        await listPane.simulateSymbolRowDrag(fromIndex: 0, toIndex: 2)
        let afterMove = try #require(store.watchlists.first(where: { $0.id == "mine" })?.symbols)
        #expect(afterMove[2] == "NVDA")
        _ = await store.dispatchCommand(.undo)
        #expect(store.watchlists.first(where: { $0.id == "mine" })?.symbols.first == "NVDA")

        // 5. `Manage Lists` sheet has NO `New List` button and reorders lists cleanly with 1-step Undo
        store.openManageWatchlistsSheet()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        let manageSheet = try #require(winCtrl.manageListsSheetView)
        #expect(manageSheet.hasNewListButton == false)
        let originalIds = manageSheet.rows.map(\.id)
        #expect(originalIds.count >= 7)

        // Drag `"semis"` (index 4) up to index 2 (`Esc` reverts; drop commits & Undoes)
        await manageSheet.simulateReorderRow(fromIndex: 4, toIndex: 2, cancelWithEscape: true)
        #expect(manageSheet.rows.map(\.id) == originalIds)

        await manageSheet.simulateReorderRow(fromIndex: 4, toIndex: 2)
        #expect(manageSheet.rows[2].id == originalIds[4])

        _ = await store.performUndo()
        manageSheet.reloadFromStore()
        #expect(manageSheet.rows.map(\.id) == originalIds)

        await store.shutdown()
    }

    @Test("A14: in a narrow line above the chart the date goes first, then the volume; the averages stay")
    func narrowReadout() {
        let model = ChartReadoutDisplayModel(
            isPinned: false, tagText: "Latest", timeLabel: "Fri, Dec 4 \u{00B7} 1:50 PM ET",
            openText: "184.94", highText: "185.06", lowText: "184.30", closeText: "184.35",
            changeSummaryText: "\u{2212}0.59 (\u{2212}0.32%)", volumeText: "804.8K", direction: -1,
            movingAverages: [
                .init(period: 20, label: "MA 20", formattedValue: "184.41"),
                .init(period: 50, label: "MA 50", formattedValue: "183.40")
            ]
        )
        func parts(_ width: CGFloat) -> [Bool] {
            let shown = ChartReadoutView.shownParts(of: model, volumeLabel: "Vol", width: width)
            return [shown.time, shown.volume]
        }
        let widths = stride(from: CGFloat(1_200), through: 300, by: -10)
        var seen: [[Bool]] = []
        for width in widths where seen.last != parts(width) { seen.append(parts(width)) }
        #expect(seen == [[true, true], [false, true], [false, false]])
    }

    @Test("A14: while the panel previews a symbol, the sidebar marks its row on every page")
    func sidebarMarksPreviewedSymbol() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        let list = winCtrl.sidebarViewController.listPaneView
        store.setSelection(.symbol("AMZN"))
        winCtrl.syncFromStore()
        #expect(!list.marksPreviewedRow)
        store.openPeek()
        winCtrl.syncFromStore()
        #expect(list.marksPreviewedRow)
        store.closePeek()
        winCtrl.syncFromStore()
        #expect(!list.marksPreviewedRow)

        // The store changes while the menu is open: the menu stays, with its submenu (A14, A27).
        store.setOpenMenu(.view)
        winCtrl.syncFromStore()
        let menu = try #require(winCtrl.openMenuOverlayView)
        let row = try #require(menu.rows.firstIndex { if case .item(let item) = $0 { item.submenuRows != nil } else { false } })
        #expect(menu.openSubmenu(atRow: row, focusFirstItem: true))
        winCtrl.syncFromStore()
        #expect(winCtrl.openMenuOverlayView === menu)
        #expect(winCtrl.openMenuOverlayView?.openSubmenuRowIndex == row)
        store.setOpenMenu(nil)
        winCtrl.syncFromStore()
        #expect(winCtrl.openMenuOverlayView == nil)

        await winCtrl.shutdown()
        await store.shutdown()
    }
}
