import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
import KeelTestSupport

@Suite("KeelCore T16 — Watchlist, Trade Chart, Trade Detail, and Multi-Chart Grid View Models")
struct TradeAndChartsViewModelTests {

    // MARK: - 1. Watchlist Single-List Model, Scanners, New List -> Rename -> Add, Sort Cycle, Pointer Hold, Reorder, & < 248 pt Columns

    @Test("WatchlistViewModel enforces single-list model, scanners, New List -> rename -> add, 3-click sort, pointer hold, reorder rules, and < 248 pt omission")
    @MainActor
    func watchlistSingleListScannersSortPointerHoldReorderAndWidths() async throws {
        let clock = TestClock()
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        try await store.start()

        let initial = await store.watchlistViewModel()
        #expect(initial.listId == "mine")
        #expect(initial.columnHeaders.map(\.id) == [.symbol, .last, .change, .changePercent])
        #expect(initial.columnHeaders.first(where: { $0.id == .last })?.width == 66)
        #expect(initial.columnHeaders.first(where: { $0.id == .change })?.width == 54)
        #expect(initial.columnHeaders.first(where: { $0.id == .changePercent })?.width == 60)
        #expect((initial.columnHeaders.first(where: { $0.id == .symbol })?.width ?? 0) >= 72)

        // Manage Lists sheet has no New List button (`ANSWERS.md`).
        #expect(initial.manageListsSheet.hasNewListButton == false)

        // Hidden sidebar automatically reveals when opening Add Symbol (`ANSWERS.md`).
        await store.setSidebarVisible(false)
        #expect(store.settings.showSidebar == false)
        #expect(await store.openWatchlistAddSymbolField() == true)
        #expect(store.settings.showSidebar == true)
        store.closeWatchlistAddSymbolField()

        // New List -> inline title rename -> committing opens "Add to <list>", and Return keeps add field open!
        let created = try #require(await store.startNewWatchlistFlow())
        #expect(created.name == "New List")
        #expect(store.watchlistUIState.renamingTitleListId == created.id)
        store.updateWatchlistTitleRenameText("Focus Tech")
        await store.commitWatchlistTitleRename()
        let afterRename = await store.watchlistViewModel()
        #expect(afterRename.listName == "Focus Tech")
        #expect(afterRename.isAddingInTitle == true)
        #expect(afterRename.addPlaceholderText == "Add to Focus Tech")

        store.updateWatchlistAddQuery("AVGO")
        await store.market.settled()
        #expect(await store.commitWatchlistAddSymbol() == true)
        // Add field remains open for the next symbol!
        #expect(store.watchlistUIState.isAddFieldActive == true)
        #expect(await store.commitWatchlistAddSymbol("COST") == true)
        store.closeWatchlistAddSymbolField()
        #expect((await store.watchlistViewModel()).rows.map(\.symbol) == ["AVGO", "COST"])

        // 3-click sort cycle: numbers largest first -> smallest first -> My Order; Symbol A..Z -> Z..A -> My Order.
        _ = await store.selectWatchlist(id: "semis")
        await store.cycleWatchlistSort(column: .last)
        let sortedLastDesc = await store.watchlistViewModel()
        #expect(sortedLastDesc.activeSort == WatchlistSortState(field: .last, ascending: false))
        let lastHeadDesc = try #require(sortedLastDesc.columnHeaders.first(where: { $0.id == .last }))
        #expect(lastHeadDesc.accessibilityLabel == "Last, sorted, largest first")

        await store.cycleWatchlistSort(column: .last)
        let sortedLastAsc = await store.watchlistViewModel()
        #expect(sortedLastAsc.activeSort == WatchlistSortState(field: .last, ascending: true))
        let lastHeadAsc = try #require(sortedLastAsc.columnHeaders.first(where: { $0.id == .last }))
        #expect(lastHeadAsc.accessibilityLabel == "Last, sorted, smallest first")

        await store.cycleWatchlistSort(column: .last)
        #expect((await store.watchlistViewModel()).activeSort.field == .myOrder)

        await store.cycleWatchlistSort(column: .symbol)
        let sortedSymAZ = await store.watchlistViewModel()
        #expect(sortedSymAZ.activeSort == WatchlistSortState(field: .symbol, ascending: true))
        let symHeadAZ = try #require(sortedSymAZ.columnHeaders.first(where: { $0.id == .symbol }))
        #expect(symHeadAZ.accessibilityLabel == "Symbol, sorted, A to Z")

        // Per-list sort memory: switching to `mine` has its own independent sort state.
        _ = await store.selectWatchlist(id: "mine")
        #expect((await store.watchlistViewModel()).activeSort.field == .myOrder)
        _ = await store.selectWatchlist(id: "semis")
        #expect((await store.watchlistViewModel()).activeSort.field == .symbol)

        // Attempt to drag a symbol in a sorted list posts `"Sorted by Symbol."` + `[My Order]` button.
        await store.beginWatchlistSymbolPress(atRowIndex: 0, startY: 100.0)
        await store.updateWatchlistReorderDrag(currentY: 132.0)
        let sortedRefusalVM = await store.watchlistViewModel()
        #expect(sortedRefusalVM.sortedDragRefusalNote?.text == "Sorted by Symbol.")
        #expect(sortedRefusalVM.sortedDragRefusalNote?.actionButtonTitle == "My Order")
        await store.resetWatchlistSortToMyOrder()
        #expect((await store.watchlistViewModel()).activeSort.field == .myOrder)

        // Live pointer hold (`"Order held while you point"`): freezes row order while pointing during price ticks.
        await store.cycleWatchlistSort(column: .changePercent)
        await store.setWatchlistRowsPointerHovered(true)
        let heldVM = await store.watchlistViewModel()
        #expect(heldVM.isOrderHeldOverlayVisible == true)
        #expect(heldVM.orderHeldOverlayText == "Order held while you point")
        let heldSymbols = heldVM.rows.map(\.symbol)
        await store.stepSimulatedTick(count: 2)
        #expect((await store.watchlistViewModel()).rows.map(\.symbol) == heldSymbols)
        await store.setWatchlistRowsPointerHovered(false)
        await store.resetWatchlistSortToMyOrder()

        // < 4 pt press is a click; >= 4 pt drags and supports Esc cancel + Undo.
        let semisOrderBefore = (await store.watchlistViewModel()).rows.map(\.symbol)
        await store.beginWatchlistSymbolPress(atRowIndex: 0, startY: 50.0)
        await store.updateWatchlistReorderDrag(currentY: 115.0)
        // Esc cancels drag without mutating order:
        await store.endWatchlistReorderDrag(cancelled: true)
        #expect((await store.watchlistViewModel()).rows.map(\.symbol) == semisOrderBefore)

        // Commit drag + Undo:
        await store.beginWatchlistSymbolPress(atRowIndex: 0, startY: 50.0)
        await store.updateWatchlistReorderDrag(currentY: 115.0)
        await store.endWatchlistReorderDrag(cancelled: false)
        let semisOrderAfter = (await store.watchlistViewModel()).rows.map(\.symbol)
        #expect(semisOrderAfter != semisOrderBefore)
        #expect(await store.performUndo() == true)
        #expect((await store.watchlistViewModel()).rows.map(\.symbol) == semisOrderBefore)

        // Automatic list (`Held`) allows user reordering and appends new dynamic members at the end (`ANSWERS.md`).
        _ = await store.selectWatchlist(id: WatchlistSet.automaticHeldId)
        let heldOrderInitial = (await store.watchlistViewModel()).rows.map(\.symbol)
        _ = try await store.watchlistStore.reorderSymbol(
            heldOrderInitial[2],
            inListId: WatchlistSet.automaticHeldId,
            toIndex: 0,
            heldSymbols: heldOrderInitial
        )
        let snapWithAutoOrder = try await store.watchlistStore.snapshot()
        let resolvedHeldWithNew = try #require(
            snapWithAutoOrder
                .resolvedLists(heldSymbols: heldOrderInitial + ["AVGO"], activeAlertSymbols: nil)
                .first(where: { $0.id == WatchlistSet.automaticHeldId })
        )
        #expect(resolvedHeldWithNew.symbols.first == heldOrderInitial[2])
        #expect(resolvedHeldWithNew.symbols.last == "AVGO")

        // Scanner list (`Most active` -> `Vol` figure column, `IB` badge, and scanner-rank drag refusal).
        let scannerList = try #require(await store.createWatchlistScanner(preset: .mostActive))
        await store.market.settled()
        let scannerVM = await store.watchlistViewModel()
        #expect(scannerVM.listId == scannerList.id)
        #expect(scannerVM.showsIBScannerTag == true)
        #expect(scannerVM.columnHeaders.first(where: { $0.id == .change })?.label == "Vol")
        await store.beginWatchlistSymbolPress(atRowIndex: 0, startY: 40.0)
        await store.updateWatchlistReorderDrag(currentY: 96.0)
        let scannerWarn = store.undoSnapshot.note(for: .lists)?.text ?? ""
        #expect(scannerWarn == "IB\u{2019}s scanner ranks Most active: its order cannot be changed.")

        // Narrow sidebar (< 276 pt): omits `Chg` normally, or omits `Chg %` when `Chg`/`scannerFigure` sorts the list!
        store.setWatchlistSidebarWidth(WatchlistColumnLayout.minSidebarWidth)
        let narrowDefault = await store.watchlistViewModel()
        #expect(narrowDefault.resolvedColumnLayout.omittedColumn == .change)
        #expect(narrowDefault.columnHeaders.map(\.id) == [.symbol, .last, .changePercent])

        await store.cycleWatchlistSort(column: .change) // sorts by scannerFigure (`Vol`)
        let narrowSortedByFig = await store.watchlistViewModel()
        #expect(narrowSortedByFig.resolvedColumnLayout.omittedColumn == .changePercent)
        #expect(narrowSortedByFig.columnHeaders.map(\.id) == [.symbol, .last, .change])
        store.setWatchlistSidebarWidth(WatchlistColumnLayout.defaultSidebarWidth)

        // Hidden lists keep their places when visible lists are reordered.
        await store.setWatchlistHidden(id: "macro", isHidden: true)
        let allIdsBeforeMove = try await store.watchlistStore.snapshot().lists.map(\.id)
        let macroIndexBefore = try #require(allIdsBeforeMove.firstIndex(of: "macro"))
        let visibleBefore = try await store.watchlistStore.snapshot().visibleLists.map(\.id)
        _ = try await store.watchlistStore.moveVisibleList(shownIds: visibleBefore, from: 0, to: 2)
        let allIdsAfterMove = try await store.watchlistStore.snapshot().lists.map(\.id)
        #expect(allIdsAfterMove.firstIndex(of: "macro") == macroIndexBefore)

        await store.shutdown()
    }

    // MARK: - 2. Trade Chart Header, Intervals, Pin Bar, Tag Drag, 0.05 Instant Alert + Undo, Tools, Hide Details (`⇧⌘Y`), & Gallery

    @Test("TradeChartViewModel covers quote header, 22 intervals & 7 ranges, pins, bar pin, tag drag (order/alert/draft), 0.05 instant alert + Undo, tools, Hide Details, and Gallery")
    @MainActor
    func tradeChartHeaderIntervalsPinTagDragInstantAlertToolsHideDetailsAndGallery() async throws {
        let clock = TestClock()
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        try await store.start()

        await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
        let chartBox = ChartBox(x: 0.0, y: 0.0, width: 860.0, height: 420.0)
        let initialChart = await store.tradeChartViewModel(box: chartBox)
        #expect(initialChart.symbol == "NVDA")
        #expect(initialChart.quoteHeader.isReadOnlyIndex == false)
        #expect(initialChart.quoteHeader.buyButton?.isEnabled == true)
        #expect(initialChart.quoteHeader.sellButton?.isEnabled == true)
        #expect(ChartIntervalCatalog.all.count == 22)
        #expect(ChartRangeCatalog.all.count == 7)
        #expect(initialChart.toolbar.intervalMenuGroups.count == 4)
        #expect(initialChart.readout.source == .latest)
        #expect(initialChart.readout.tagText == "Latest")

        // Read-only index (`SPX`) explains why it cannot be traded, offers ETF proxy `SPY`, and blocks instant alerts.
        await store.selectSymbol("SPX", page: .trade, tradeSubView: .chart)
        let spxChart = await store.tradeChartViewModel(box: chartBox)
        #expect(spxChart.quoteHeader.isReadOnlyIndex == true)
        #expect(spxChart.quoteHeader.buyButton == nil)
        #expect(spxChart.quoteHeader.proxyETFSymbol == "SPY")
        #expect(spxChart.quoteHeader.readOnlyIndexExplanation?.contains("An index cannot be traded") == true)
        #expect(await store.createInstantPriceAlert(symbol: "SPX", atRawPrice: 6050.12) == nil)

        // Switch back to NVDA; test ★ interval pin/unpin & Volume Profile toggle.
        await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
        store.togglePinnedChartInterval("4h")
        #expect(store.tradeChartState.pinnedIntervals.contains("4h") == true)
        store.selectTradeChartInterval("4h")
        await store.setVolumeProfileVisible(true)
        store.setTradeChartVisible(chartBox)
        await store.market.settled()
        let vpChart = await store.tradeChartViewModel(box: chartBox)
        #expect(vpChart.toolbar.activeIntervalId == "4h")
        #expect(vpChart.volumeProfile != nil)
        #expect(vpChart.volumeProfile?.pointOfControl != nil)
        store.selectTradeChartInterval("5m")
        await store.market.settled()

        // Click-to-pin a bar switches readout to "Pinned" with highlighted volume column; Escape unpins!
        let midPlotX = vpChart.plotWidth * 0.45
        let pinnedAnchor = store.clickTradeChartToTogglePinBar(atX: midPlotX, in: chartBox)
        #expect(pinnedAnchor != nil)
        let pinnedChart = await store.tradeChartViewModel(box: chartBox)
        #expect(pinnedChart.readout.source == .pinned)
        #expect(pinnedChart.readout.tagText == "Pinned")
        #expect(pinnedChart.pinnedVolumeHighlight?.calloutLabel.hasPrefix("Vol ") == true)
        #expect(store.handleTradeChartEscape() == true)
        #expect((await store.tradeChartViewModel(box: chartBox)).readout.source == .latest)

        // Right-click 0.05-snapped instant alert + Undo / Redo (`186.13 -> 186.15`).
        let alertsBefore = store.alertEngineState.rules.count
        let instantRule = try #require(await store.createInstantPriceAlert(symbol: "NVDA", atRawPrice: 186.13))
        #expect(instantRule.chartLevelPrice == 186.15)
        #expect(instantRule.createdViaGesture == true)
        #expect(store.alertEngineState.rules.count == alertsBefore + 1)

        // Dragging the alert tag on the chart moves its level and records `"Move Alert"` on UndoStack.
        let alertTagId = "a:\(instantRule.id)"
        let chartWithAlert = await store.tradeChartViewModel(box: chartBox)
        let alertLine = try #require(chartWithAlert.horizontalLevels.first(where: { $0.id == alertTagId }))
        #expect(alertLine.isDraggable == true)
        #expect(store.beginTradeChartTagDrag(tagId: alertTagId, startY: alertLine.lineY, in: chartBox) == true)
        store.updateTradeChartTagDrag(currentY: alertLine.lineY - 24.0, in: chartBox)
        await store.endTradeChartTagDrag(cancelled: false)
        let movedLevel = try #require(store.alertEngineState.rules.first(where: { $0.id == instantRule.id })?.chartLevelPrice)
        #expect(movedLevel > 186.15)

        // Undo Move Alert -> back to 186.15; Undo Add Alert -> removes the gesture alert!
        #expect(await store.performUndo() == true)
        #expect(store.alertEngineState.rules.first(where: { $0.id == instantRule.id })?.chartLevelPrice == 186.15)
        #expect(await store.performUndo() == true)
        #expect(store.alertEngineState.rules.count == alertsBefore)
        #expect(await store.performRedo() == true)
        #expect(store.alertEngineState.rules.count == alertsBefore + 1)

        // Dragging a working order tag stages pending modification ("→ <px> · Modify…") without sending to broker!
        if let nvdaOrder = store.liveOpenOrders.first(where: { $0.contract.symbol == "NVDA" && $0.clientId == 0 && $0.status.isWorking }) {
            let ordChart = await store.tradeChartViewModel(box: chartBox)
            if let ordTag = ordChart.horizontalLevels.first(where: { $0.id == "o:\(nvdaOrder.id)" }), ordTag.isDraggable {
                let brokerPriceBefore = nvdaOrder.limitPrice ?? nvdaOrder.auxPrice
                #expect(store.beginTradeChartTagDrag(tagId: ordTag.id, startY: ordTag.lineY, in: chartBox) == true)
                store.updateTradeChartTagDrag(currentY: ordTag.lineY - 20.0, in: chartBox)
                await store.endTradeChartTagDrag(cancelled: false)
                #expect(store.portfolioState.pendingModificationsByOrderId[nvdaOrder.id] != nil)
                let brokerAfterDrag = try #require(await store.broker.openOrders().first(where: { $0.id == nvdaOrder.id }))
                #expect((brokerAfterDrag.limitPrice ?? brokerAfterDrag.auxPrice) == brokerPriceBefore)
                store.discardPendingOrderModification(orderId: nvdaOrder.id)
            }
        }

        // Dragging an OrderDraft tag syncs directly with activeOrderDraft + bracket zones.
        #expect(store.openOrderTicket(symbol: "NVDA", side: .buy) == true)
        if var draft = store.activeOrderDraft {
            draft.hasBracket = true
            draft.bracketStopPrice = 178.00
            draft.bracketTargetPrice = 194.00
            draft.isTouched = true
            store.replaceT16ActiveOrderDraft(draft)
        }
        let draftChart = await store.tradeChartViewModel(box: chartBox)
        #expect(draftChart.zones.contains(where: { $0.kind == .bracketLoss }))
        #expect(draftChart.zones.contains(where: { $0.kind == .bracketGain }))
        let entryLine = try #require(draftChart.horizontalLevels.first(where: { $0.id == "d:entry" }))
        let oldLimit = store.activeOrderDraft?.limitPrice
        #expect(store.beginTradeChartTagDrag(tagId: "d:entry", startY: entryLine.lineY, in: chartBox) == true)
        store.updateTradeChartTagDrag(currentY: entryLine.lineY - 18.0, in: chartBox)
        await store.endTradeChartTagDrag(cancelled: false)
        #expect(store.activeOrderDraft?.limitPrice != oldLimit)
        store.closeOrderWindowParkingDraft()

        // Measure & Pattern tools + Escape clearing.
        await store.market.settled()
        store.setTradeChartTool(.measure(.ruler))
        #expect(store.beginTradeChartToolDrag(startX: 120.0, startY: 220.0, in: chartBox) == true)
        store.updateTradeChartToolDrag(currentX: 420.0, currentY: 150.0, in: chartBox)
        store.endTradeChartToolDrag()
        let rulerChart = await store.tradeChartViewModel(box: chartBox)
        #expect(rulerChart.toolOverlay?.measurement != nil)
        #expect(rulerChart.toolOverlay?.ruleLines.count == 2)

        store.setTradeChartTool(.pattern(.elliottWave5))
        #expect(store.beginTradeChartToolDrag(startX: 80.0, startY: 240.0, in: chartBox) == true)
        store.updateTradeChartToolDrag(currentX: 620.0, currentY: 120.0, in: chartBox)
        store.endTradeChartToolDrag()
        let patternChart = await store.tradeChartViewModel(box: chartBox)
        #expect(patternChart.toolOverlay?.patternAnalysis?.pivots.count == 6)
        #expect(store.handleTradeChartEscape() == true)
        #expect((await store.tradeChartViewModel(box: chartBox)).toolOverlay == nil)

        // Hide Details (`⇧⌘Y`): expands chart height and hides lower detail pane!
        let heightWithDetails = (await store.tradeChartViewModel(viewportHeight: 796.0)).box.height
        await store.toggleTradeDetails()
        let hiddenDetailVM = await store.tradeDetailViewModel()
        let expandedChartVM = await store.tradeChartViewModel(viewportHeight: 796.0)
        #expect(hiddenDetailVM.isVisible == false)
        #expect(expandedChartVM.areDetailsVisible == false)
        #expect(expandedChartVM.box.height > heightWithDetails)
        await store.toggleTradeDetails()

        // Trade Gallery mode (`⌥⌘2`): renders selected watchlist symbols as sparkline tiles and opens chart on Return.
        store.setDisplayMode(.gallery, for: .trade)
        let tradeGal = (await store.tradeChartViewModel()).gallery
        #expect(tradeGal.isActive == true)
        #expect(!tradeGal.tiles.isEmpty)
        #expect(await store.walkTradeGallery(direction: .right) == true)
        #expect(await store.activateSelectedTradeGalleryTile() == true)
        #expect(store.navigation.tradeDisplayMode == .list)

        await store.shutdown()
    }

    // MARK: - 3. Trade Detail (`Book` Click -> Draft, Tape Hover Pause & Flush, `News` `{A:...}!` Stripping & Reader, `Facts`, & `Activity`)

    @Test("TradeDetailViewModel handles Book click-to-draft, Tape hover pause & flush, News {A:...}! stripping & reader, SOXL Facts & hours, and Activity")
    @MainActor
    func tradeDetailBookTapePauseNewsStrippingFactsAndActivity() async throws {
        let clock = TestClock()
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        try await store.start()

        await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
        /// What the pane does when it can be seen: it says what it needs, and the broker answers.
        func show(_ symbol: String) async {
            store.syncTradeDetailNeeds(isVisible: true, symbol: symbol)
            await store.market.settled()
        }
        await show("NVDA")
        let detail = await store.tradeDetailViewModel()
        #expect(detail.isVisible == true)
        #expect(detail.book.isUnavailable == false)
        #expect(!detail.book.asksTop.isEmpty)
        #expect(!detail.book.bids.isEmpty)
        #expect(detail.book.spreadText?.hasPrefix("Spread ") == true)

        // Clicking an ask level populates OrderDraft with that limit price and never places a broker order!
        let openOrdersBefore = await store.broker.openOrders().count
        let topAsk = try #require(detail.book.asksTop.first)
        #expect(store.clickOrderBookLevel(side: .ask, price: topAsk.price, symbol: "NVDA") == true)
        #expect(store.activeOrderDraft?.contract.symbol == "NVDA")
        #expect(store.activeOrderDraft?.side == .buy)
        #expect(store.activeOrderDraft?.limitPrice == topAsk.price)
        #expect(await store.broker.openOrders().count == openOrdersBefore)
        store.closeOrderWindowParkingDraft()

        // Option book & tape show verbatim IBKR limitation sentences.
        let heldPut = CanonicalMarket.heldTSLAPutContract
        let optDetail = await store.tradeDetailViewModel(contract: heldPut)
        #expect(optDetail.book.isUnavailable == true)
        #expect(optDetail.book.unavailableMessage == "IBKR sends no order book for options.")
        #expect(optDetail.tape.isUnavailable == true)
        #expect(optDetail.tape.unavailableMessage == "IBKR sends no time and sales for options.")

        // Index tape shows verbatim read-only sentence.
        let spxDetail = await store.tradeDetailViewModel(symbol: "SPX")
        #expect(spxDetail.tape.isUnavailable == true)
        #expect(spxDetail.tape.unavailableMessage == "An index has no trades: IB sends its value only.")

        // Time & Sales hover pause freezes displayed rows, queues incoming ticks, and flushes on pointer leave!
        store.setTapePointerHovered(true, symbol: "NVDA")
        let pausedVM1 = (await store.tradeDetailViewModel(symbol: "NVDA")).tape
        #expect(pausedVM1.isPausedOnHover == true)
        #expect(pausedVM1.caption == "Paused while you point here")
        let frozenFirstPrint = pausedVM1.rows.first

        await store.stepSimulatedTick(count: 4)
        await store.market.settled()
        let pausedVM2 = (await store.tradeDetailViewModel(symbol: "NVDA")).tape
        #expect(pausedVM2.rows.first == frozenFirstPrint)
        #expect(pausedVM2.queuedPrintsCount >= 4)

        store.setTapePointerHovered(false, symbol: "NVDA")
        let unpausedVM = (await store.tradeDetailViewModel(symbol: "NVDA")).tape
        #expect(unpausedVM.isPausedOnHover == false)
        #expect(unpausedVM.queuedPrintsCount == 0)

        // News: `{A:...}!` IB wire metadata stripping, provider filtering, article reader, & Escape close.
        let rawWired = "{A:800015:L:en:K:n/a:C:0.89}!Semiconductors lead the Nasdaq higher at midday"
        #expect(TradeDetailViewModel.stripIBHeadlineMetadata(rawWired) == "Semiconductors lead the Nasdaq higher at midday")

        store.selectTradeDetailTab(.news)
        await show("NVDA")
        store.setTradeNewsProviderFilter("DJNL")
        let djNews = (await store.tradeDetailViewModel(symbol: "NVDA")).news
        #expect(!djNews.headlines.isEmpty)
        #expect(djNews.headlines.allSatisfy { $0.providerCode == "DJNL" })
        store.setTradeNewsProviderFilter(nil)

        let allNews = (await store.tradeDetailViewModel(symbol: "NVDA")).news
        let firstHeadline = try #require(allNews.headlines.first)
        #expect(firstHeadline.isRead == false)
        #expect(await store.openNewsArticle(id: firstHeadline.id) == true)
        let readerNews = (await store.tradeDetailViewModel(symbol: "NVDA")).news
        #expect(readerNews.openArticle?.id == firstHeadline.articleId)
        #expect((readerNews.openArticle?.paragraphs.count ?? 0) >= 2)
        #expect(readerNews.headlines.first(where: { $0.id == firstHeadline.id })?.isRead == true)
        #expect(!readerNews.bulletins.isEmpty)
        #expect(store.handleTradeDetailEscape() == true)
        #expect((await store.tradeDetailViewModel(symbol: "NVDA")).news.openArticle == nil)

        // Facts: SOXL complex-product ineligibility, SPY ETF Indicative NAV, & Today's trading hours CoverageBar.
        store.selectTradeDetailTab(.facts)
        await show("SOXL")
        let soxlFacts = (await store.tradeDetailViewModel(symbol: "SOXL")).facts
        let acctSec = try #require(soxlFacts.sections.first(where: { $0.title == "Your account" }))
        #expect(acctSec.rows.first?.value.contains("Leveraged ETFs need the complex products permission") == true)
        #expect(!soxlFacts.tradingHoursCoverageBar.segments.isEmpty)

        await show("SPY")
        let spyFacts = (await store.tradeDetailViewModel(symbol: "SPY")).facts
        let spyPriceSec = try #require(spyFacts.sections.first(where: { $0.title == "Price" }))
        #expect(spyPriceSec.rows.contains(where: { $0.label == "Indicative NAV" }))

        // Activity: trade-date grouped orders, fills, cancelled orders, & alerts for NVDA.
        store.selectTradeDetailTab(.activity)
        await show("NVDA")
        let nvdaActivity = (await store.tradeDetailViewModel(symbol: "NVDA")).activity
        #expect(!nvdaActivity.dayGroups.isEmpty)

        await store.shutdown()
    }

    // MARK: - 4. Multi-Chart `Charts` Grid (1–16 Layout, Lens 2.2x, Sync Interval & Crosshair, Arrange, +N Overflow, 16-Cap, Frozen, & Pop Outs)

    @Test("ChartsGridViewModel enforces set/sidebar selection rules, +N overflow, 1-16 layout, Lens, cross-interval Crosshair sync, Arrange, 16-cap, Frozen, and multiple Pop Outs")
    @MainActor
    func chartsGridLayoutLensSyncArrangeOverflowCapFrozenAndPopOuts() async throws {
        let clock = TestClock()
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        try await store.start()

        await store.navigate(to: .charts)
        #expect(store.selectedWatchlistId == "mine")

        // ANSWERS.md: Choosing a set tab on Charts does NOT change selectedWatchlistId in the sidebar!
        store.selectChartsGridSet(id: "semis")
        #expect(store.chartsGridState.activeSetId == "semis")
        #expect(store.selectedWatchlistId == "mine")

        // ANSWERS.md: Choosing a list in the sidebar while on Charts DOES update activeSetId on Charts!
        _ = await store.selectWatchlist(id: "etfs")
        #expect(store.selectedWatchlistId == "etfs")
        #expect(store.chartsGridState.activeSetId == "etfs")

        // +N overflow tab fitting: absent when wide, holds ONLY non-fitting sets when narrow while keeping active set visible.
        let wideGrid = await store.chartsGridViewModel(availableTabsWidth: 900.0)
        #expect(wideGrid.hasOverflowMenu == false)
        #expect(wideGrid.overflowButtonLabel == nil)

        let narrowGrid = await store.chartsGridViewModel(availableTabsWidth: 180.0)
        #expect(narrowGrid.hasOverflowMenu == true)
        #expect(narrowGrid.visibleTabSets.contains(where: { $0.setId == "etfs" }))
        #expect(!narrowGrid.overflowSets.contains(where: { $0.setId == "etfs" }))
        #expect(narrowGrid.visibleTabSets.count + narrowGrid.overflowSets.count == wideGrid.visibleTabSets.count)

        // Set-tab context menu has zero Move Left/Move Right items (`ANSWERS.md`).
        let tabMenu = await store.chartsSetContextMenu(setId: "semis", present: false)
        #expect(tabMenu.contains(where: { $0.title.contains("Move") }) == false)

        // <= 4 tiles (`semis` = 4) render `.detailedCandles`; > 4 tiles (`mine` = 9) render `.miniSparkline`.
        store.selectChartsGridSet(id: "semis")
        let semisGrid = await store.chartsGridViewModel()
        #expect(semisGrid.tileCount == 4)
        #expect(semisGrid.tiles.allSatisfy { $0.renderMode == .detailedCandles })

        store.selectChartsGridSet(id: "mine")
        let mineGrid = await store.chartsGridViewModel()
        #expect(mineGrid.tileCount == 9)
        #expect(mineGrid.tiles.allSatisfy { $0.renderMode == .miniSparkline })

        // Incomplete final row auto-stretches (`etfs` + 2 symbols = 5 tiles -> row 0 has 3 cols, row 1 has 2 wider cols filling full width).
        let fiveCells = GridLayout.cells(count: 5, box: ChartBox(x: 0.0, y: 0.0, width: 900.0, height: 600.0))
        #expect(fiveCells[3].width > fiveCells[0].width)
        #expect(abs((fiveCells[3].width + fiveCells[4].width + GridLayout.defaultGap) - 900.0) < 1.0)

        // Lens (`factor = 2.2`): hovering/pinning tile 0 on 9-tile `mine` enlarges it and upgrades it to `.detailedCandles`; arrow keys walk it; Esc unpins!
        #expect(await store.toggleChartsLens() == true)
        await store.clickChartsTile(at: 0) // pins Lens at index 0
        let lensGrid = await store.chartsGridViewModel()
        #expect(lensGrid.isLensPinned == true)
        #expect(lensGrid.tiles[0].isLensFocused == true)
        #expect(lensGrid.tiles[0].renderMode == .detailedCandles)
        #expect(lensGrid.tiles[0].cell.width > lensGrid.tiles[1].cell.width)
        #expect(await store.walkChartsGrid(direction: .right) == true)
        #expect(store.chartsGridState.pinnedLensIndex == 1)
        #expect(store.handleChartsGridEscape() == true)
        #expect(store.chartsGridState.pinnedLensIndex == nil)
        _ = await store.toggleChartsLens()

        // Separate Interval & Crosshair Sync across `1m`, `15m`, and `1D` simultaneously!
        store.setChartsIntervalSync(false)
        store.setChartsTileInterval(symbol: "NVDA", interval: .minute1)
        store.setChartsTileInterval(symbol: "AAPL", interval: .minute15)
        store.setChartsTileInterval(symbol: "MSFT", interval: .day1)

        // The page needs the bars of the tiles it shows, as each interval asks for its own series.
        let shownGrid = await store.chartsGridViewModel()
        store.setChartsTilesVisible(shownGrid.tiles, setId: shownGrid.activeSetId)
        await store.market.settled()
        let multiIvGrid = await store.chartsGridViewModel()
        let nvdaTileBefore = try #require(multiIvGrid.tiles.first(where: { $0.symbol == "NVDA" }))
        #expect(nvdaTileBefore.interval == .minute1)
        await store.hoverChartsTileBar(symbol: "NVDA", barIndex: max(0, nvdaTileBefore.bars.count - 3))

        let syncedGrid = await store.chartsGridViewModel()
        let nvdaSynced = try #require(syncedGrid.tiles.first(where: { $0.symbol == "NVDA" }))
        let aaplSynced = try #require(syncedGrid.tiles.first(where: { $0.symbol == "AAPL" }))
        let msftSynced = try #require(syncedGrid.tiles.first(where: { $0.symbol == "MSFT" }))
        #expect(nvdaSynced.syncedCrosshair != nil)
        #expect(aaplSynced.syncedCrosshair != nil)
        #expect(msftSynced.syncedCrosshair != nil)
        store.clearChartsSyncedCrosshair()
        store.setChartsIntervalSync(true)

        // Arrange (`By Change`, `Position Size`) reorders tiles for display without mutating WatchlistSet.symbols.
        let persistedMineSymbols = try #require(try await store.watchlistStore.snapshot().lists.first(where: { $0.id == "mine" })?.symbols)
        store.setChartsArrangeMode(.positionSize)
        let arrangedGrid = await store.chartsGridViewModel()
        #expect(arrangedGrid.arrangeMode == .positionSize)
        let afterArrangePersisted = try #require(try await store.watchlistStore.snapshot().lists.first(where: { $0.id == "mine" })?.symbols)
        #expect(afterArrangePersisted == persistedMineSymbols)
        store.setChartsArrangeMode(.myOrder)

        // 16-symbol cap on `+ Add symbol`: fills `mine` (9 -> 16) and blocks the 17th!
        let extraCandidates = ["AVGO", "TSM", "IWM", "GOOGL", "NFLX", "INTC", "MU", "QCOM"]
        for sym in extraCandidates.prefix(7) {
            #expect(await store.commitChartsAddSymbol(sym) == true)
        }
        let full16Grid = await store.chartsGridViewModel()
        #expect(full16Grid.tileCount == 16)
        #expect(full16Grid.tileCounterText == "16/16")
        #expect(full16Grid.canAddSymbol == false)
        #expect(full16Grid.addSymbolTooltip == "A set holds up to 16 symbols. Remove one first.")
        #expect(await store.commitChartsAddSymbol("QCOM") == false)

        // Outage marks tiles Frozen, but not one that never had a price or a candle (A94).
        await store.setSimulatedConnection(up: false)
        let frozenGrid = await store.chartsGridViewModel()
        #expect(frozenGrid.tiles.contains { $0.isFrozen })
        #expect(frozenGrid.tiles.allSatisfy { $0.isFrozen == ($0.lastText != "\u{2014}" || !$0.bars.isEmpty) })
        await store.setSimulatedConnection(up: true)

        // Multiple simultaneous Pop Out windows (640x460 remembered frame, Keep on Top, Back to Main Window).
        #expect(await store.popOutChartsSet(id: "semis") == true)
        #expect(await store.popOutChartsSet(id: "etfs") == true)
        store.moveChartsPopOutWindow(setId: "semis", x: 512.0, y: 210.0)
        store.toggleChartsPopOutKeepOnTop(setId: "semis")

        let twoPopGrid = await store.chartsGridViewModel(availableTabsWidth: 900.0)
        #expect(twoPopGrid.poppedOutWindows.count == 2)
        let semisPop = try #require(twoPopGrid.poppedOutWindows.first(where: { $0.setId == "semis" }))
        #expect(semisPop.keepOnTop == true)
        #expect(semisPop.keepOnTopButtonLabel == "Keep on Top: On")
        #expect(semisPop.frame.x == 512.0)
        #expect(semisPop.frame.width == 640.0)
        #expect(semisPop.frame.height == 460.0)
        #expect(twoPopGrid.visibleTabSets.first(where: { $0.setId == "semis" })?.isPoppedOut == true)

        // Close and re-pop remembers moved frame; Back to Main Window closes pop-out and focuses set on Charts without touching sidebar selection!
        store.closeChartsPopOutWindow(setId: "semis")
        #expect(await store.popOutChartsSet(id: "semis") == true)
        let reopenedPop = try #require((await store.chartsGridViewModel()).poppedOutWindows.first(where: { $0.setId == "semis" }))
        #expect(reopenedPop.frame.x == 512.0)

        let sidebarBeforeReturn = store.selectedWatchlistId
        await store.returnChartsPopOutToMainWindow(setId: "semis")
        #expect(store.chartsGridState.activeSetId == "semis")
        #expect(store.selectedWatchlistId == sidebarBeforeReturn)
        #expect((await store.chartsGridViewModel()).poppedOutWindows.count == 1)

        await store.shutdown()
    }

    @Test("A14 — Confirming Delete List via answerConfirmationAlert deletes the list and cancelling clears pendingDeleteListId")
    @MainActor
    func deleteWatchlistConfirmationRoutesThroughAnswerConfirmationAlert() async throws {
        let clock = TestClock()
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        try await store.start()

        // Create a list with a unique symbol so deletion asks for confirmation
        let extra = try #require(await store.startNewWatchlistFlow())
        store.updateWatchlistTitleRenameText("Unique Picks")
        await store.commitWatchlistTitleRename()
        #expect(await store.commitWatchlistAddSymbol("PLTR") == true)
        store.closeWatchlistAddSymbolField()

        // First cancel: list stays and pendingDeleteListId is cleared
        #expect(await store.requestDeleteWatchlist(id: extra.id) == true)
        #expect(store.overlays.confirmationAlert != nil)
        await store.answerConfirmationAlert(id: store.overlays.confirmationAlert?.id, buttonIndex: 0)
        #expect(store.watchlistUIState.pendingDeleteListId == nil)
        #expect(store.watchlists.contains(where: { $0.id == extra.id }))

        // Second confirm: list is removed
        #expect(await store.requestDeleteWatchlist(id: extra.id) == true)
        let deleteIdx = try #require(store.overlays.confirmationAlert?.buttons.firstIndex(where: { $0.id == "deleteList" }))
        await store.answerConfirmationAlert(id: store.overlays.confirmationAlert?.id, buttonIndex: deleteIdx)
        #expect(store.watchlistUIState.pendingDeleteListId == nil)
        #expect(!store.watchlists.contains(where: { $0.id == extra.id }))

        await store.shutdown()
    }

    @Test("A14: Activity lists an alert on the day it was set, and scanner lists are sets of Charts that go into the pull-down first")
    @MainActor
    func alertDayAndScannerSets() async throws {
        let clock = TestClock()
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        try await store.start()

        let groups = (await store.tradeDetailViewModel(symbol: "NVDA")).activity.dayGroups
        let alertGroup = try #require(groups.first { group in group.rows.contains { $0.kind == .alert } })
        #expect(alertGroup.title.contains("Nov 30"))
        #expect(!alertGroup.title.contains("today"))

        let gainers = try #require(await store.createWatchlistScanner(preset: .topPercentGainers))
        let active = try #require(await store.createWatchlistScanner(preset: .mostActive))
        store.chartsGridState.activeSetId = "semis"
        let wide = await store.chartsGridViewModel(availableTabsWidth: 1_200)
        #expect(wide.visibleTabSets.suffix(2).map(\.setId) == [gainers.id, active.id])
        #expect(wide.overflowSets.isEmpty)
        let fitted = await store.chartsGridViewModel(availableTabsWidth: 540)
        #expect(fitted.overflowSets.map(\.setId) == [gainers.id, active.id])
        #expect(fitted.overflowButtonLabel == "+2")

        // A window may stand left of the main one, or far beyond 1440 points: only the app knows the screens.
        #expect(await store.popOutChartsSet(id: "semis"))
        store.moveChartsPopOutWindow(setId: "semis", x: -700, y: 1_300)
        let frame = try #require(await store.chartsGridViewModel().poppedOutWindows.first?.frame)
        #expect(frame.x == -700)
        #expect(frame.y == 1_300)

        await store.shutdown()
    }
}
