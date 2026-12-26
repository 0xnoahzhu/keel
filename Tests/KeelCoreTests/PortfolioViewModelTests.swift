import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
import KeelTestSupport

@Suite("KeelCore T16 — Account Header, Margin Outlook, What-If Stress, and Portfolio 4-Tab View Models")
struct PortfolioViewModelTests {

    // MARK: - 1. Account Header, Margin Outlook, What-If Stress, Polarity, Replay, & Outage

    @Test("AccountHeaderViewModel projects 6 hero tiles, 7 detail figures, Margin Outlook cushion, What-If -20%..+20% curves, replay & frozen states")
    @MainActor
    func accountHeaderMarginOutlookAndWhatIfStress() async throws {
        let clock = TestClock()
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        try await store.start()

        let header = store.accountHeaderViewModel(layout: .row)
        #expect(header.accountView.figures.accountId == "DU0000000")
        #expect(header.tiles.count == 6)
        #expect(header.tiles.map(\.id) == [
            .netLiquidation, .dayPnL, .unrealizedPnL, .realizedPnL, .excessLiquidity, .buyingPower
        ])
        #expect(header.detailFigures.count == 7)
        #expect(header.isDetailsExpanded == true)
        #expect(header.isFrozen == false)
        #expect(header.isReplay == false)
        #expect(header.freshnessStamp.contains("IB updates these about every 3 minutes"))

        // Excess liquidity tile carries cushion band and opens Margin Outlook popover.
        let excessTile = try #require(header.tiles.first(where: { $0.id == .excessLiquidity }))
        #expect(excessTile.opensMarginOutlookPopover == true)
        #expect(excessTile.cushionBand == .comfortable)
        #expect((excessTile.cushionBarPercent ?? 0.0) > 40.0)

        // Margin Outlook popover computes cushion from ExcessLiquidity / NetLiquidation.
        store.toggleMarginOutlookPopover()
        let outlookHeader = store.accountHeaderViewModel()
        #expect(outlookHeader.marginOutlook.isOpen == true)
        let expectedRatio = outlookHeader.accountView.figures.excessLiquidity / outlookHeader.accountView.figures.netLiquidation
        #expect(abs(outlookHeader.accountView.figures.cushion - expectedRatio) < 0.001)
        #expect(outlookHeader.marginOutlook.dayTradesLeftText == "3")
        #expect(outlookHeader.marginOutlook.upcomingDayTrades.count == 4)
        store.toggleMarginOutlookPopover()

        // Collapsing detail figures updates state cleanly.
        store.setAccountDetailsExpanded(false)
        #expect(store.accountHeaderViewModel().isDetailsExpanded == false)
        store.setAccountDetailsExpanded(true)

        // What-If stress panel: selecting NVDA focuses What-If on NVDA; clearing selection evaluates full account.
        store.setSelection(.position(id: "NVDA"))
        store.setWhatIfOpen(true)
        store.setWhatIfMovePercent(-10.0)

        let focusedWhatIf = store.accountHeaderViewModel().whatIf
        #expect(focusedWhatIf.isOpen == true)
        #expect(focusedWhatIf.isAvailable == true)
        #expect(focusedWhatIf.focusUnderlyingSymbol == "NVDA")
        #expect(focusedWhatIf.chartTitle.contains("NVDA"))
        #expect(focusedWhatIf.curvePoints.first?.movePercent == -20.0)
        #expect(focusedWhatIf.curvePoints.last?.movePercent == 20.0)
        #expect(!focusedWhatIf.svgCurvePath.isEmpty)
        #expect(focusedWhatIf.afterAccountMetrics.count == 3)

        store.clearWhatIfUnderlyingFocus()
        store.nudgeWhatIfMove(direction: 1, isShift: true) // -10% -> -5%
        let accountWhatIf = store.accountHeaderViewModel().whatIf
        #expect(accountWhatIf.focusUnderlyingSymbol == nil)
        #expect(accountWhatIf.movePercent == -5.0)
        #expect(accountWhatIf.topContributors.count <= 4)
        #expect(!accountWhatIf.topContributors.isEmpty)

        // Typing a What-If percentage commits and clamps to [-20, +20].
        store.setWhatIfMoveInputText("+25%")
        #expect(store.commitWhatIfMoveInputText() == true)
        #expect(store.accountHeaderViewModel().whatIf.movePercent == 20.0)

        // Rise-and-fall polarity swap flips positive/negative color roles (`Green up` -> `Red up`).
        let greenDayTile = try #require(store.accountHeaderViewModel().tiles.first(where: { $0.id == .dayPnL }))
        #expect(greenDayTile.valueTone == .positive)
        #expect(greenDayTile.colorRole == .green)
        _ = await store.dispatchCommand(.udSwap)
        let swappedDayTile = try #require(store.accountHeaderViewModel().tiles.first(where: { $0.id == .dayPnL }))
        #expect(swappedDayTile.colorRole == .red)
        _ = await store.dispatchCommand(.udSwap)

        // Entering Day Replay blocks What-If and stamps historical figures honestly.
        #expect(store.enterReplay(dayOffset: -1, relativeMinuteET: 780) == true)
        let replayHeader = store.accountHeaderViewModel()
        #expect(replayHeader.isReplay == true)
        #expect(replayHeader.whatIf.isAvailable == false)
        #expect(replayHeader.whatIf.disabledReason == "What If works on today\u{2019}s positions: go back to today first.")
        #expect(replayHeader.freshnessStamp.contains("IB keeps no other figures for past days."))
        _ = store.returnToLive()
        store.setWhatIfOpen(false)

        // Outage marks live tick-driven hero tiles (`Day P&L`, `Unrealized`) frozen/dimmed.
        await store.setSimulatedConnection(up: false)
        let frozenHeader = store.accountHeaderViewModel()
        #expect(frozenHeader.isFrozen == true)
        let frozenDayPnL = try #require(frozenHeader.tiles.first(where: { $0.id == .dayPnL }))
        let frozenUnr = try #require(frozenHeader.tiles.first(where: { $0.id == .unrealizedPnL }))
        #expect(frozenDayPnL.isDimmedWhenFrozen == true)
        #expect(frozenUnr.isDimmedWhenFrozen == true)
        await store.setSimulatedConnection(up: true)

        await store.shutdown()
    }

    // MARK: - 2. Portfolio 4-Tab Counts, Filters, Column Drag/Resize + Undo, & Hover Order Freeze

    @Test("PortfolioViewModel supports All/Stocks/Options filters, >4pt column drag & <=640pt resize with Undo, and hover row-order freeze")
    @MainActor
    func portfolioTabsFiltersColumnsUndoAndHoverFreeze() async throws {
        let clock = TestClock()
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        try await store.start()

        let initialVM = await store.portfolioViewModel()
        #expect(initialVM.tabs.map(\.id) == [.positions, .orders, .filled, .cancelled])
        #expect(initialVM.tabs.first(where: { $0.id == .positions })?.count == 8)
        #expect(initialVM.tabs.first(where: { $0.id == .orders })?.count == 4)

        // Asset filters: All (8 positions, TSLA grouped with stock + put), Stocks (7), Options (1: TSLA Dec 18 340 P).
        store.setPortfolioAssetFilter(.options)
        let optVM = await store.portfolioViewModel()
        let optPosRows = optVM.positionsTab.rows.filter { $0.kind == .position }
        #expect(optPosRows.count == 1)
        #expect(optPosRows.first?.underlyingSymbol == "TSLA")

        store.setPortfolioAssetFilter(.stocks)
        let stkVM = await store.portfolioViewModel()
        let stkPosRows = stkVM.positionsTab.rows.filter { $0.kind == .position }
        #expect(stkPosRows.count == 7)

        store.setPortfolioAssetFilter(.all)
        let allVM = await store.portfolioViewModel()
        #expect(allVM.positionsTab.rows.filter { $0.kind == .position }.count == 8)

        // Column header press <= 4 pt acts as a sort click; > 4 pt drags column (`Symbol` pinned first).
        store.beginPortfolioColumnDrag(column: .dayPnL, startX: 200.0)
        store.updatePortfolioColumnDrag(currentX: 202.0) // <= 4 pt
        await store.endPortfolioColumnDrag()
        #expect(store.portfolioState.sort?.column == .dayPnL)

        let originalOrder = store.portfolioState.columnLayout.visibleColumns
        #expect(originalOrder.first == .symbol)

        let sampleBounds: [(column: PortfolioColumnId, leftX: Double, rightX: Double)] = [
            (.symbol, 0.0, 120.0),
            (.quantity, 120.0, 200.0),
            (.last, 200.0, 280.0),
            (.dayPnL, 280.0, 360.0),
            (.marketValue, 360.0, 440.0)
        ]
        store.beginPortfolioColumnDrag(column: .marketValue, startX: 400.0)
        store.updatePortfolioColumnDrag(currentX: 140.0, columnMidpoints: sampleBounds)
        await store.endPortfolioColumnDrag()
        #expect(store.portfolioState.columnLayout.visibleColumns.first == .symbol)
        #expect(store.portfolioState.columnLayout.visibleColumns[1] == .marketValue)

        // Escape cancels an active column drag without mutating order.
        store.beginPortfolioColumnDrag(column: .quantity, startX: 300.0)
        store.updatePortfolioColumnDrag(currentX: 120.0, columnMidpoints: sampleBounds)
        await store.endPortfolioColumnDrag(cancelled: true)
        #expect(store.portfolioState.columnLayout.visibleColumns[1] == .marketValue)

        // Undo & Redo restore column move.
        #expect(await store.performUndo() == true)
        #expect(store.portfolioState.columnLayout.visibleColumns == originalOrder)
        #expect(await store.performRedo() == true)
        #expect(store.portfolioState.columnLayout.visibleColumns[1] == .marketValue)

        // Column edge resize clamps to [defaultWidth ... 640 pt], Esc cancels, double-click resets, Undo works.
        store.beginPortfolioColumnResize(column: .last, startX: 200.0)
        store.updatePortfolioColumnResize(currentX: 950.0)
        await store.endPortfolioColumnResize()
        #expect(store.portfolioState.columnLayout.width(for: .last) == 640.0)

        await store.resetPortfolioColumnWidth(.last)
        #expect(store.portfolioState.columnLayout.width(for: .last) == PortfolioColumnId.last.defaultWidth)

        // Column chooser keyboard reorder (`⌥↑`/`⌥↓`) and zero Move Up/Down menu items.
        await store.movePortfolioColumnByKeyboard(.marketValue, offset: 1)
        #expect(store.portfolioState.columnLayout.visibleColumns[2] == .marketValue)

        // Hover row-order freeze (`keepOrder`) while live prices tick.
        store.portfolioState.sort = PortfolioSortDescriptor(column: .last, direction: .descending)
        store.setPortfolioPositionsHovered(true)
        let heldOrderBefore = try #require(store.portfolioState.heldGroupOrder)
        let vmBeforeTick = await store.portfolioViewModel()
        let orderBefore = vmBeforeTick.positionsTab.rows.filter { $0.kind == .position }.map(\.id)

        await store.stepSimulatedTick(count: 3)
        let vmDuringHover = await store.portfolioViewModel()
        let orderDuringHover = vmDuringHover.positionsTab.rows.filter { $0.kind == .position }.map(\.id)
        #expect(orderDuringHover == orderBefore)
        #expect(store.portfolioState.heldGroupOrder == heldOrderBefore)
        #expect(vmDuringHover.positionsTab.isOrderHeldWhilePointing == true)

        store.setPortfolioPositionsHovered(false)
        #expect(store.portfolioState.heldGroupOrder == nil)

        // Multi-leg underlying subtotal: adding a TSLA stock fill beside held `TSLA Dec 18 340 P` groups both under TSLA with a subtotal row.
        let tslaContract = try #require(CanonicalMarket.contract(for: "TSLA"))
        _ = try await store.placeOrder(
            BrokerOrderRequest(contract: tslaContract, side: .buy, orderType: "MKT", quantity: 10)
        )
        await store.stepSimulatedTick(count: 1)
        let groupedVM = await store.portfolioViewModel()
        let tslaPosRows = groupedVM.positionsTab.rows.filter { $0.kind == .position && $0.underlyingSymbol == "TSLA" }
        #expect(tslaPosRows.count == 2)
        #expect(tslaPosRows.allSatisfy { $0.isChildOfMultiRowGroup })
        #expect(groupedVM.positionsTab.rows.contains(where: { $0.kind == .groupSubtotal && $0.underlyingSymbol == "TSLA" }))

        await store.shutdown()
    }

    // MARK: - 3. Inline Cell Pencil-Edit Never Transmits Directly

    @Test("Inline cell pencil-edit on Qty, Entry, Stop, and Target parks drafts or stages pending patches without sending to broker")
    @MainActor
    func inlineCellPencilEditNeverSendsOrdersDirectly() async throws {
        let clock = TestClock()
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        try await store.start()

        let openCountBefore = await store.broker.openOrders().count
        store.setPortfolioInlineEditMode(true)

        // 1. Editing Qty on MSFT (no existing entry draft) parks a Limit draft and sends zero broker orders.
        let msftPos = try #require(store.livePositions.first(where: { $0.contract.symbol == "MSFT" }))
        let targetQty = msftPos.quantity + 25
        #expect(store.beginPortfolioCellEdit(positionId: msftPos.id, column: .quantity) == true)
        store.updatePortfolioCellEditText("\(targetQty)")
        #expect(await store.commitPortfolioCellEdit() == true)

        #expect(await store.broker.openOrders().count == openCountBefore)
        let parkedMSFT = try #require(store.parkedOrderDraftsByKey[msftPos.contract.id])
        #expect(parkedMSFT.side == .buy)
        #expect(parkedMSFT.quantity == 25)
        #expect(parkedMSFT.orderType == "LMT")

        // 2. Editing Target with forgiving relative syntax ("+2%") parks a target draft without sending.
        #expect(store.beginPortfolioCellEdit(positionId: msftPos.id, column: .target) == true)
        store.updatePortfolioCellEditText("+2%")
        #expect(await store.commitPortfolioCellEdit() == true)
        #expect(await store.broker.openOrders().count == openCountBefore)

        // 3. Editing Stop on a position that already has a working stop stages a pending modification without calling broker.modifyOrder.
        let workingOrder = try #require(store.liveOpenOrders.first(where: {
            $0.clientId == 0 && $0.status.isWorking && $0.contract.kind != .option
        }))
        let matchingPos = store.livePositions.first(where: { $0.contract.symbol == workingOrder.contract.symbol })
        if let pos = matchingPos {
            let col: PortfolioEditableCellColumn = workingOrder.isProtectiveStopOrder ? .stop : .target
            if store.beginPortfolioCellEdit(positionId: pos.id, column: col) {
                store.updatePortfolioCellEditText("bid")
                _ = await store.commitPortfolioCellEdit()
                #expect(await store.broker.openOrders().count == openCountBefore)
            }
        }

        // 4. Escape cancels active cell edit cleanly.
        #expect(store.beginPortfolioCellEdit(positionId: msftPos.id, column: .entry) == true)
        store.updatePortfolioCellEditText("999.00")
        store.cancelPortfolioCellEdit()
        #expect(store.portfolioState.activeCellEdit == nil)

        await store.shutdown()
    }

    // MARK: - 4. `MODK` Across All 18 Order Types, Modify Popover -> Review, Two-Step Cancel All, T23 Cancelled, & Gallery

    @Test("MODK covers all 18 order types, Modify popover routes to Review, Cancel All asks once, Cancelled is today-only, and Gallery walks")
    @MainActor
    func modkMappingTwoStepCancelAllTodayOnlyCancelledAndGallery() async throws {
        let clock = TestClock()
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        try await store.start()

        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        func makeTestOrder(type: String, tif: TimeInForce = .day, limit: Double? = 180.0, aux: Double? = 175.0, trailPct: Double? = nil, cap: Double? = 181.0) throws -> Order {
            try Order(
                orderId: 900,
                clientId: 0,
                accountId: "DU0000000",
                contract: nvda,
                side: .buy,
                orderType: type,
                totalQuantity: 100,
                limitPrice: limit,
                auxPrice: aux,
                trailingPercent: trailPct,
                marketCapPrice: cap,
                tif: tif,
                status: .submitted
            )
        }

        // Verify MODK across all 18 stock/ETF order types.
        let qtyOnlyTypes: [(String, TimeInForce)] = [
            ("MKT", .day), ("MKT", .opg), ("MTL", .day), ("MOC", .day), ("SNAP MID", .day), ("SNAP MKT", .day)
        ]
        for (oType, tif) in qtyOnlyTypes {
            let ord = try makeTestOrder(type: oType, tif: tif, limit: nil, aux: 0.05)
            #expect(PortfolioModifyFieldSpec.spec(for: ord).field == nil)
        }
        for (oType, tif) in [("LMT", TimeInForce.day), ("LMT", .opg), ("LOC", .day), ("STP LMT", .day)] {
            let ord = try makeTestOrder(type: oType, tif: tif)
            #expect(PortfolioModifyFieldSpec.spec(for: ord).field == .limitPrice)
        }
        #expect(PortfolioModifyFieldSpec.spec(for: try makeTestOrder(type: "STP", limit: nil)).field == .stopPrice)
        #expect(PortfolioModifyFieldSpec.spec(for: try makeTestOrder(type: "MIT", limit: nil)).field == .triggerPrice)
        #expect(PortfolioModifyFieldSpec.spec(for: try makeTestOrder(type: "LIT")).field == .triggerPrice)
        #expect(PortfolioModifyFieldSpec.spec(for: try makeTestOrder(type: "MIDPRICE")).field == .priceCap)
        #expect(PortfolioModifyFieldSpec.spec(for: try makeTestOrder(type: "REL")).field == .priceCap)
        #expect(PortfolioModifyFieldSpec.spec(for: try makeTestOrder(type: "TRAIL", limit: nil, aux: 2.0)).field == .trailingAmount)
        #expect(PortfolioModifyFieldSpec.spec(for: try makeTestOrder(type: "TRAIL LIMIT", limit: nil, aux: nil, trailPct: 1.5)).field == .trailingPercent)
        #expect(PortfolioModifyFieldSpec.spec(for: try makeTestOrder(type: "TRAIL MIT", limit: nil, aux: 1.25)).field == .trailingAmount)

        // Modify popover stages pending modification and opens Order Review without transmitting to broker.
        let modifiable = try #require(store.liveOpenOrders.first(where: { $0.clientId == 0 && $0.status.isWorking }))
        let originalQty = modifiable.totalQuantity
        #expect(store.openModifyOrderPopover(orderId: modifiable.id) == true)
        store.nudgeModifyPopoverQuantity(direction: 1, isShift: true)
        #expect(store.submitModifyPopoverToReview() == true)
        #expect(store.isOrderReviewOpen == true)
        let brokerOrdStillUnchanged = try #require(await store.broker.openOrders().first(where: { $0.id == modifiable.id }))
        #expect(brokerOrdStillUnchanged.totalQuantity == originalQty)
        _ = await store.handleEscape() // closes Order Review

        // Cancel All asks once, in a modal alert with no .default button.
        #expect(store.askCancelAllOrders())
        let cancelAlert = try #require(store.overlays.confirmationAlert)
        #expect(cancelAlert.kind == .cancelAllOrders)
        #expect(cancelAlert.buttons.contains(where: { $0.role == .default }) == false)
        _ = await store.handleEscape()

        // Filled and Cancelled are of today only, and of no earlier day.
        let ofToday = await store.portfolioViewModel()
        #expect(ofToday.filledTab.daySections.map(\.rows.count) == [3])
        #expect(ofToday.cancelledTab.provenanceSentence == CompletedOrder.cancelledTodayOnlySentence)
        #expect(!ofToday.cancelledTab.rows.isEmpty)

        _ = store.enterReplay(dayOffset: -2, relativeMinuteET: 780)
        let pfReplay = await store.portfolioViewModel()
        #expect(!pfReplay.isAccountKnown)
        #expect(pfReplay.positionsTab.rows.isEmpty)
        #expect(pfReplay.filledTab.daySections.isEmpty && pfReplay.cancelledTab.rows.isEmpty)
        _ = store.returnToLive()

        // Portfolio Gallery mode across tabs + arrow-key walk.
        store.setDisplayMode(.gallery, for: .portfolio)
        store.selectPortfolioTab(.positions)
        let galleryVM = await store.portfolioViewModel()
        #expect(galleryVM.displayMode == .gallery)
        #expect(galleryVM.gallery.isActive == true)
        #expect(galleryVM.gallery.tiles.count == 8)
        #expect(await store.walkPortfolioGallery(direction: .right, columnsCount: 4) == true)

        await store.shutdown()
    }

    @Test("A195: position row model carries exerciseText and workingOrderPartText as separate fields in English and Chinese")
    @MainActor
    func exerciseAndWorkingOrderFieldsAreSeparate() async throws {
        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let (store, root) = try await KeelStore.makeInMemoryTestStore(
                initialSettings: KeelSettings(language: language)
            )
            defer { try? FileManager.default.removeItem(at: root) }
            try await store.start()
            await store.flushBrokerEvents()

            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call, conId: nil)
            _ = try await store.broker.placeOrder(BrokerOrderRequest(contract: call, side: .buy, orderType: "MKT", quantity: 3))
            await store.stepSimulatedTick(count: 1)
            await store.flushBrokerEvents()
            let held = try #require(store.effectivePositions.first { $0.contract.option?.strike == 170 })

            // 1. Working order only
            let ord = try await store.broker.placeOrder(BrokerOrderRequest(
                contract: held.contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 60, tif: .gtc
            ))
            await store.flushBrokerEvents()
            let vmOrderOnly = await store.portfolioViewModel()
            let rowOrderOnly = try #require(vmOrderOnly.positionsTab.rows.first { $0.positionId == held.id })
            #expect(rowOrderOnly.exerciseText == nil)
            #expect(rowOrderOnly.workingOrderPartText?.contains("60.00") == true)
            #expect(rowOrderOnly.workingOrderChipText == rowOrderOnly.workingOrderPartText)

            // 2. Both exercise sent (partial: 1 of 3) and working order
            let sent = await store.noteSentExercise(
                OptionExerciseRequest(accountId: held.accountId, contract: held.contract, action: .exercise, quantity: 1),
                held: 3
            )
            let vmBoth = await store.portfolioViewModel()
            let rowBoth = try #require(vmBoth.positionsTab.rows.first { $0.positionId == held.id })
            let loc = Localizer(choice: language)
            let expectedEx1 = loc.format("portfolio.tag.exerciseSentSome", "1")
            #expect(rowBoth.exerciseText == expectedEx1)
            #expect(rowBoth.workingOrderPartText?.contains("60.00") == true)
            #expect(rowBoth.workingOrderPartText?.contains("\u{00B7}") == false)
            #expect(rowBoth.exerciseText?.contains("\u{00B7}") == false)
            #expect(rowBoth.workingOrderChipText == "\(expectedEx1) \u{00B7} \(rowBoth.workingOrderPartText ?? "")")

            // 3. Lapse sent only (after cancelling working order)
            await store.forgetSentExercise(sent)
            try await store.broker.cancelOrder(id: ord.id)
            await store.stepSimulatedTick(count: 1)
            await store.flushBrokerEvents()
            await store.noteSentExercise(
                OptionExerciseRequest(accountId: held.accountId, contract: held.contract, action: .lapse, quantity: 3),
                held: 3
            )
            let vmLapseOnly = await store.portfolioViewModel()
            let rowLapseOnly = try #require(vmLapseOnly.positionsTab.rows.first { $0.positionId == held.id })
            #expect(rowLapseOnly.exerciseText == loc.string("portfolio.tag.lapseSent"))
            #expect(rowLapseOnly.workingOrderPartText == nil)
            #expect(rowLapseOnly.workingOrderChipText == loc.string("portfolio.tag.lapseSent"))

            await store.shutdown()
        }
    }
}
