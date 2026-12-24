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

@Suite("KeelApp A02 — Portfolio Page: Account Figures, Margin Outlook, What-If, Tables, Gallery, Popovers, and Cancel Safety")
@MainActor
struct PortfolioPageTests {

    @Test("AccountSummaryView renders 6 hero tiles, cushion meter, 7 collapsible detail figures, Docked Peek wrap, MarginOutlookPopover, and WhatIfStressView")
    func accountSummaryMarginOutlookAndWhatIfViews() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        let pvc = winCtrl.portfolioPageViewController
        #expect(winCtrl.window == nil)
        #expect(NSApplication.shared.activationPolicy() == .prohibited)

        // 6 hero tiles laid out with valid non-empty frames & 7 expanded detail figures
        #expect(pvc.accountSummaryView.viewModel.tiles.count == 6)
        #expect(pvc.accountSummaryView.viewModel.detailFigures.count == 7)
        let excessRect = try #require(pvc.accountSummaryView.tileFrame(for: .excessLiquidity))
        #expect(excessRect.width > 80)
        #expect(excessRect.height >= 60)

        // Collapsing detail figures shrinks AccountSummaryView height; dismissing Quick Look hint hides note bar
        let fullW = pvc.view.bounds.width
        let expandedH = pvc.accountSummaryView.preferredHeight(forWidth: fullW)
        pvc.accountSummaryView.onToggleDetailsExpanded?(false)
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        let collapsedH = pvc.accountSummaryView.preferredHeight(forWidth: fullW)
        #expect(collapsedH < expandedH)
        pvc.accountSummaryView.onToggleDetailsExpanded?(true)

        #expect(pvc.isQuickLookHintVisible == true)
        pvc.accountSummaryView.onDismissQuickLookHint?()
        #expect(pvc.isQuickLookHintVisible == false)

        // Docked Peek narrows PortfolioPageViewController and wraps the 6 hero tiles cleanly into 3 columns
        _ = await store.dispatchCommand(.quickLook)
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        let dockedW = pvc.view.bounds.width
        #expect(dockedW < 700)
        #expect(pvc.accountSummaryView.preferredHeight(forWidth: dockedW) > pvc.accountSummaryView.preferredHeight(forWidth: fullW))
        _ = await store.dispatchCommand(.quickLook)
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        // Clicking Excess Liquidity opens the 320 pt MarginOutlookPopover attached on workspaceRootView
        pvc.accountSummaryView.onToggleMarginOutlook?(.excessLiquidity, excessRect)
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        #expect(store.overlays.popover?.id == AccountHeroTileViewModel.marginOutlookPopoverId)
        #expect(pvc.marginOutlookPopover.superview === winCtrl.workspaceRootView)
        #expect(abs(pvc.marginOutlookPopover.preferredBodySize.width - 320) < 1)
        #expect(pvc.marginOutlookPopover.viewModel.upcomingDayTrades.count == 4)

        pvc.marginOutlookPopover.onClose?()
        winCtrl.syncFromStore()
        #expect(store.overlays.popover == nil)
        #expect(pvc.marginOutlookPopover.superview == nil)

        // Opening What-If reveals the 250 pt stress bar and adds Scenario / Scenario P&L / Margin Delta columns
        store.setSelection(.position(id: "NVDA"))
        store.setWhatIfOpen(true)
        pvc.whatIfStressView.onChangeMovePercent?(-5.0)
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        #expect(!pvc.whatIfStressView.isHidden)
        #expect(pvc.whatIfStressView.frame.height == WhatIfStressView.preferredBarHeight)
        #expect(pvc.viewModel.accountHeader.whatIf.focusUnderlyingSymbol == "NVDA")
        let headerIds = pvc.viewModel.positionsTab.headers.map(\.id)
        #expect(headerIds.contains("pf-th-spx"))
        #expect(headerIds.contains("pf-th-spnl"))
        #expect(headerIds.contains("pf-th-share"))

        pvc.whatIfStressView.onSelectWholeAccount?()
        #expect(pvc.viewModel.accountHeader.whatIf.focusUnderlyingSymbol == nil)
        pvc.whatIfStressView.onCloseWhatIf?()
        winCtrl.syncFromStore()
        #expect(pvc.whatIfStressView.isHidden)

        await store.shutdown()
    }

    @Test("PortfolioTableView enforces >4pt column drag with Symbol pinned first, <=640pt resize, double-click reset, Esc revert, Undo, and ColumnChooserPopover")
    func columnDragResizeDoubleClickResetEscAndUndo() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        let pvc = winCtrl.portfolioPageViewController
        pvc.isQuickLookHintVisible = false
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        // Genuine AppKit NSTableViews back all 4 Portfolio tabs
        #expect(pvc.tableView.positionsTableView.numberOfRows >= 8)
        #expect(pvc.tableView.positionsTableView.tableColumns.first?.title == "Symbol")

        let initialOrder = store.portfolioState.columnLayout.visibleColumns
        #expect(initialOrder.first == .symbol)

        // 1. Movement <= 4 pt treats header interaction as a sort click, not a drag
        pvc.tableView.onBeginColumnDrag?(.dayPnL, 300.0)
        pvc.tableView.onUpdateColumnDrag?(303.5, [])
        await store.endPortfolioColumnDrag(cancelled: false)
        #expect(store.portfolioState.sort?.column == .dayPnL)
        #expect(store.portfolioState.columnLayout.visibleColumns == initialOrder)

        // 2. Movement > 4 pt drags column; Symbol stays pinned at index 0
        let midpoints: [(column: PortfolioColumnId, leftX: Double, rightX: Double)] = [
            (.symbol, 8, 178),
            (.quantity, 178, 250),
            (.last, 250, 326),
            (.dayPnL, 326, 412),
            (.marketValue, 412, 508)
        ]
        pvc.tableView.onBeginColumnDrag?(.marketValue, 450.0)
        pvc.tableView.onUpdateColumnDrag?(190.0, midpoints)
        #expect(pvc.viewModel.positionsTab.activeColumnDragLabel == PortfolioColumnId.marketValue.label)
        await store.endPortfolioColumnDrag(cancelled: false)
        #expect(store.portfolioState.columnLayout.visibleColumns[0] == .symbol)
        #expect(store.portfolioState.columnLayout.visibleColumns[1] == .marketValue)

        // Attempting to drag Symbol (> 4 pt) never unpins index 0
        pvc.tableView.onBeginColumnDrag?(.symbol, 40.0)
        pvc.tableView.onUpdateColumnDrag?(380.0, midpoints)
        await store.endPortfolioColumnDrag(cancelled: false)
        #expect(store.portfolioState.columnLayout.visibleColumns[0] == .symbol)

        // 3. Escape during active column drag reverts cleanly without mutating layout
        let beforeEscOrder = store.portfolioState.columnLayout.visibleColumns
        pvc.tableView.onBeginColumnDrag?(.last, 280.0)
        pvc.tableView.onUpdateColumnDrag?(490.0, midpoints)
        await store.endPortfolioColumnDrag(cancelled: true)
        #expect(store.portfolioState.columnLayout.visibleColumns == beforeEscOrder)

        // 4. Undo restores original column order
        #expect(await store.performUndo() == true)
        #expect(store.portfolioState.columnLayout.visibleColumns == initialOrder)

        // 5. Right-edge column resize clamps strictly to [defaultWidth ... 640 pt], Esc reverts, double-click resets to default
        let defaultLastW = PortfolioColumnId.last.defaultWidth
        pvc.tableView.onBeginColumnResize?(.last, 260.0)
        pvc.tableView.onUpdateColumnResize?(1_200.0) // far past 640 pt cap
        #expect(store.portfolioState.columnLayout.width(for: .last) == 640.0)
        pvc.tableView.onUpdateColumnResize?(20.0) // below defaultWidth floor
        #expect(store.portfolioState.columnLayout.width(for: .last) == defaultLastW)

        // Escape cancels active resize back to previous width
        pvc.tableView.onUpdateColumnResize?(520.0)
        await store.endPortfolioColumnResize(cancelled: true)
        #expect(store.portfolioState.columnLayout.width(for: .last) == defaultLastW)

        // Committed resize up to 640 pt + double-click reset back to default width
        pvc.tableView.onBeginColumnResize?(.last, 200.0)
        pvc.tableView.onUpdateColumnResize?(900.0)
        await store.endPortfolioColumnResize(cancelled: false)
        #expect(store.portfolioState.columnLayout.width(for: .last) == 640.0)

        await store.resetPortfolioColumnWidth(.last)
        #expect(store.portfolioState.columnLayout.width(for: .last) == defaultLastW)

        // 6. ColumnChooserPopover (520 pt two-column chooser, >= 4 pt reorder controller, show/hide, Reset to Default)
        let colAnchor = pvc.tableView.columnsButtonAnchorRect(in: pvc.tableView)
        pvc.tableView.onToggleColumnsPopover?(colAnchor)
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        #expect(store.overlays.popover?.id == PortfolioColumnChooserViewModel.popoverId)
        #expect(pvc.columnChooserPopover.superview === winCtrl.workspaceRootView)
        #expect(abs(pvc.columnChooserPopover.preferredBodySize.width - 520) < 1)
        #expect(pvc.columnChooserPopover.reorderController.dragThreshold == 4.0)

        await store.setPortfolioColumnVisible(.beta, isVisible: true)
        #expect(store.portfolioState.columnLayout.visibleColumns.contains(.beta))
        await store.resetAllPortfolioColumns()
        #expect(store.portfolioState.columnLayout == .default)

        await store.shutdown()
    }

    @Test("Pointer-hover keepOrder freezes Positions row order while live quotes tick and flashes Last cells")
    func hoverRowOrderFreezeAndTickFlash() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        let pvc = winCtrl.portfolioPageViewController

        // Sort by live `Day P&L` and hover the Positions table
        store.togglePortfolioSort(column: .dayPnL)
        pvc.tableView.onPositionsHoverChanged?(true)
        #expect(pvc.viewModel.positionsTab.isOrderHeldWhilePointing == true)
        #expect(pvc.viewModel.positionsTab.topHintText?.contains("Order held while you point here") == true)

        let orderBeforeTicks = pvc.viewModel.positionsTab.rows
            .filter { $0.kind == .position }
            .compactMap(\.positionId)

        await store.stepSimulatedTick(count: 3)
        pvc.syncFromStore()

        let orderDuringHover = pvc.viewModel.positionsTab.rows
            .filter { $0.kind == .position }
            .compactMap(\.positionId)
        #expect(orderDuringHover == orderBeforeTicks)

        // At least one live stock quote ticked and populated flashTickDirection on the `Last` cell
        let flashedCells = pvc.viewModel.positionsTab.rows
            .filter { $0.kind == .position }
            .flatMap(\.cells)
            .filter { $0.columnKey == PortfolioColumnId.last.rawValue && $0.flashDirection != 0 }
        #expect(!flashedCells.isEmpty)

        pvc.tableView.onPositionsHoverChanged?(false)
        #expect(pvc.viewModel.positionsTab.isOrderHeldWhilePointing == false)

        await store.shutdown()
    }

    @Test("Cell pencil-edit and row actions hand off to Order Window or Review without ever 1-click transmitting an order")
    func cellPencilEditAndRowActionOrderWindowHandoff() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        let pvc = winCtrl.portfolioPageViewController

        let initialBrokerOrders = await store.broker.openOrders()
        store.setPortfolioInlineEditMode(true)
        pvc.syncFromStore()

        // 1. Pencil-edit Qty on MSFT + Cmd-Return handoff -> opens OrderWindowSheetController with pre-filled draft, 0 orders sent
        let msftPos = try #require(store.livePositions.first(where: { $0.contract.symbol == "MSFT" }))
        #expect(pvc.tableView.onBeginCellEdit?(msftPos.id, .quantity) == true)
        pvc.tableView.onUpdateCellEditText?("\(msftPos.quantity + 50)")
        let handedOff = await pvc.commitCellEditAndHandoff(openOrderWindowAfterCommit: true)
        winCtrl.syncFromStore()

        #expect(handedOff == true)
        #expect(!winCtrl.orderWindowSheetController.view.isHidden)
        #expect(store.activeOrderDraft?.contract.symbol == "MSFT")
        #expect(store.activeOrderDraft?.quantity == 50)
        #expect(await store.broker.openOrders().count == initialBrokerOrders.count)

        store.closeOrderWindowParkingDraft()
        winCtrl.syncFromStore()
        #expect(winCtrl.orderWindowSheetController.view.isHidden)

        // 2. Pencil-edit existing Stop on NVDA + handoff -> stages pending modification & opens Review, 0 broker mutations sent yet
        let nvdaPos = try #require(store.livePositions.first(where: { $0.contract.symbol == "NVDA" }))
        #expect(pvc.tableView.onBeginCellEdit?(nvdaPos.id, .stop) == true)
        pvc.tableView.onUpdateCellEditText?("173.50")
        let stopHandedOff = await pvc.commitCellEditAndHandoff(openOrderWindowAfterCommit: true)
        winCtrl.syncFromStore()

        #expect(stopHandedOff == true)
        #expect(store.isOrderReviewOpen == true)
        #expect(!winCtrl.orderWindowSheetController.view.isHidden)
        let brokerStop = try #require(await store.broker.openOrders().first(where: { $0.id == "o1" }))
        #expect(brokerStop.auxPrice == 172.00) // Unchanged at broker until confirmed in Review

        _ = await store.handleEscape()
        store.dropPendingOrderModification(orderId: "o1")

        // 3. Position row action `Add…` on held option opens Order Window pre-filled for 1 option contract without sending
        let tslaOptPos = try #require(store.livePositions.first(where: { $0.contract.kind == .option }))
        pvc.tableView.onPositionRowAction?(tslaOptPos.id, .add)
        winCtrl.syncFromStore()
        #expect(!winCtrl.orderWindowSheetController.view.isHidden)
        #expect(store.activeOrderDraft?.contract.id == tslaOptPos.contract.id)
        #expect(store.activeOrderDraft?.quantity == 1)
        #expect(await store.broker.openOrders().count == initialBrokerOrders.count)

        await store.shutdown()
    }

    @Test("ModifyOrderPopover transitions to Review, two-step Cancel All arms cleanly, and CancelOrderAlert has zero default Return button (R5)")
    func modifyOrderPopoverAndCancelOrderAlertNoDefaultReturn() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        let pvc = winCtrl.portfolioPageViewController

        // 1. ModifyOrderPopover (`MODK`) on AMD Buy limit 134.00 (`o2`) -> Review… opens Order Review without sending
        store.selectPortfolioTab(.orders)
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        let modRect = pvc.tableView.modifyAnchorRect(forOrderId: "o2", in: pvc.tableView) ?? CGRect(x: 900, y: 120, width: 62, height: 22)
        pvc.tableView.onOpenModifyOrderPopover?("o2", modRect)
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        #expect(store.overlays.popover?.id == PortfolioModifyPopoverViewModel.popoverId)
        #expect(pvc.modifyOrderPopover.superview === winCtrl.workspaceRootView)
        #expect(pvc.modifyOrderPopover.viewModel.priceInputText == "134.00")

        pvc.modifyOrderPopover.onPriceTextChanged?("134.50")
        pvc.modifyOrderPopover.onReview?()
        winCtrl.syncFromStore()

        #expect(store.overlays.popover == nil)
        #expect(store.isOrderReviewOpen == true)
        #expect(store.portfolioState.pendingModificationsByOrderId["o2"]?.displayPrice == 134.50)
        // Broker order `o2` is still 134.00 until Review confirms
        let brokerO2 = try #require(await store.broker.openOrders().first(where: { $0.id == "o2" }))
        #expect(brokerO2.limitPrice == 134.00)
        _ = await store.handleEscape()

        // 2. Single-order `CancelOrderAlert` has NO default Return button (`LIQUID-GLASS-RULES.md` R5)
        #expect(CancelOrderAlert.presentSingleOrderCancel(orderId: "o1", in: store) == true)
        let singleOverlay = try #require(store.overlays.confirmationAlert)
        #expect(singleOverlay.message.contains("Sell 600 NVDA, stop 172.00"))
        #expect(singleOverlay.message.contains("It may still fill until IBKR confirms the cancel."))
        #expect(singleOverlay.buttons.allSatisfy { $0.role != .default })

        var keptCount = 0
        var cancelledCount = 0
        let alertControl = CancelOrderAlert(
            overlay: singleOverlay,
            onKeepOrders: { keptCount += 1 },
            onConfirmCancel: { _ in cancelledCount += 1 }
        )
        #expect(alertControl.hasDefaultReturnButton == false)

        // Pressing Return (keyCode 36) and Enter (keyCode 76) cancels NOTHING (`cancelledCount == 0`)
        _ = alertControl.handleKeyEvent(keyCode: 36, characters: "\r")
        _ = alertControl.handleKeyEvent(keyCode: 76, characters: "\r")
        #expect(cancelledCount == 0)
        #expect(keptCount == 0)

        // Pressing Escape (keyCode 53) triggers Keep Order (`keptCount == 1`)
        #expect(alertControl.handleKeyEvent(keyCode: 53) == true)
        #expect(keptCount == 1)
        #expect(cancelledCount == 0)

        // Also verify KeelStore keyboard dispatch swallows Return without cancelling or dismissing when no `.default` button exists
        let storeReturnOutcome = await store.handleKeyEvent(KeyInputEvent(key: .return))
        #expect(storeReturnOutcome == .handledByAlertDefault)
        #expect(store.overlays.confirmationAlert != nil)
        #expect(await store.broker.openOrders().contains(where: { $0.id == "o1" }))
        _ = await store.handleEscape()
        #expect(store.overlays.confirmationAlert == nil)
        #expect(await store.broker.openOrders().contains(where: { $0.id == "o1" }))

        // 3. Two-step Cancel All arms inline bar, then presents CancelAll alert with zero `.default` button
        pvc.tableView.onArmCancelAll?()
        #expect(pvc.viewModel.ordersTab.isCancelAllArmed == true)
        pvc.tableView.onConfirmArmedCancelAll?()
        let cancelAllOverlay = try #require(store.overlays.confirmationAlert)
        #expect(cancelAllOverlay.kind == .cancelAllOrders)
        #expect(cancelAllOverlay.buttons.allSatisfy { $0.role != .default })
        #expect(CancelOrderAlert(overlay: cancelAllOverlay).hasDefaultReturnButton == false)

        await store.shutdown()
    }

    @Test("Filled trade-date ledger groups, Cancelled today-only T23 layout, 4-tab PortfolioGalleryView walk, and A02 Light/Dark snapshots")
    func filledCancelledGalleryAndSnapshots() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        let pvc = winCtrl.portfolioPageViewController

        // 1. Filled: the one group of today with its three fills
        store.selectPortfolioTab(.filled)
        pvc.syncFromStore()
        #expect(pvc.viewModel.filledTab.daySections.map(\.rows.count) == [3])
        #expect(pvc.tableView.filledTableView.numberOfRows > 3)

        // 2. Cancelled tab shows today-only T23 provenance sentence and canonical cancelled rows with zero date-range filter
        store.selectPortfolioTab(.cancelled)
        pvc.syncFromStore()
        #expect(pvc.viewModel.cancelledTab.provenanceSentence == "Cancelled orders come from IBKR and cover today only.")
        #expect(pvc.viewModel.cancelledTab.rows.count == 2)
        #expect(pvc.tableView.cancelledTableView.numberOfRows == 2)

        // 3. PortfolioGalleryView renders tiles across the tabs and walks Finder reading order
        store.selectPortfolioTab(.positions)
        store.setDisplayMode(.gallery, for: .portfolio)
        store.setSelection(.position(id: "NVDA"))
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        #expect(!pvc.galleryView.isHidden)
        #expect(pvc.tableView.isHidden)
        #expect(pvc.viewModel.gallery.tiles.count >= 7)

        let cols = pvc.galleryView.currentColumnsCount
        #expect(cols >= 3)
        _ = await store.walkPortfolioGallery(direction: .right, columnsCount: cols)
        #expect(store.selection == pvc.viewModel.gallery.tiles[1].selectionTarget)

        await store.shutdown()

        // 4. All 14 A02 PortfolioSnapshots, the one of A14, the one of A18, the three of A42 that are not of the page History, the one of G01, the one of G05 and the four of A58 are registered and sample A02 cases render valid Light & Dark PNGs
        #expect(PortfolioSnapshots.cases.count == 25)
        // A59: the pictures of the old tab went, the page has its own, with the two of A62.
        #expect(HistorySnapshots.cases.count == 11 && HistorySnapshots.cases.contains { $0.name == "history-other-account-line" })
        #expect(PortfolioSnapshots.cases.contains { $0.name == "portfolio-peek-narrow" })
        let outDir = tempDir.appendingPathComponent("a02-snaps", isDirectory: true)
        let sampleRecords = try await SnapshotHarness.runAll(
            outputDirectory: outDir,
            filterNames: ["portfolio-positions", "portfolio-whatif", "portfolio-with-option"],
            scale: 1.0
        )
        #expect(sampleRecords.count == 3)
        for rec in sampleRecords {
            #expect(rec.brightnessDelta >= 20.0)
            #expect(!rec.lightMetrics.isBlank)
            #expect(!rec.darkMetrics.isBlank)
        }
        #expect(AppUserStage.screenIsEmpty)
    }

    @Test("A14: the menus of the page stay in the content view of its window, and Space opens Quick Look once")
    func overlayHostAndSpace() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        // A14: overlayHostView stops at windowContentView rather than climbing into outer theme frames
        let simulatedThemeFrame = NSView(frame: CGRect(x: 0, y: 0, width: 1440, height: 928))
        simulatedThemeFrame.addSubview(winCtrl.workspaceRootView)
        let host = PortfolioPageViewController.overlayHostView(
            for: winCtrl.portfolioPageViewController.view,
            windowContentView: winCtrl.workspaceRootView
        )
        #expect(host === winCtrl.workspaceRootView)
        winCtrl.workspaceRootView.removeFromSuperview()

        // A14: pressing Space while PortfolioGalleryView handles keys toggles Quick Look once (does not open and close)
        store.setDisplayMode(.gallery, for: .portfolio)
        store.setSelection(.position(id: "NVDA"))
        winCtrl.syncFromStore()
        #expect(store.overlays.isPeekOpen == false)
        let spaceEvent = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 1,
            windowNumber: 0,
            context: nil,
            characters: " ",
            charactersIgnoringModifiers: " ",
            isARepeat: false,
            keyCode: 49
        ))
        _ = await winCtrl.handleAppKitKeyEvent(spaceEvent)
        winCtrl.portfolioPageViewController.galleryView.keyDown(with: spaceEvent)
        #expect(store.overlays.isPeekOpen == true)

        await winCtrl.shutdown()
        await store.shutdown()
    }

    @Test("A14: beside the docked panel the row buttons have 198 pt of their own, the tabs' tools stay inside, the account figures take two rows")
    func dockedLayout() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()
        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        let root = winCtrl.workspaceRootView
        root.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        store.setSelection(.position(id: "NVDA"))
        store.openPeek()
        winCtrl.syncFromStore()
        root.layoutSubtreeIfNeeded()

        let table = winCtrl.portfolioPageViewController.tableView
        table.layoutSubtreeIfNeeded()
        let unrealized = try #require(table.positionHeaderRect(for: .unrealized))
        #expect(table.bounds.width < 700)
        #expect(unrealized.maxX + PortfolioTableView.dockedActionsWidth <= table.bounds.width)
        #expect(table.columnsButtonAnchorRect(in: table).maxX <= table.bounds.width - 14)
        #expect(table.columnsButtonAnchorRect(in: table).minY < 40)

        let account = winCtrl.portfolioPageViewController.accountSummaryView
        let open = account.preferredHeight(forWidth: account.bounds.width)
        account.onToggleDetailsExpanded?(false)
        let closed = account.preferredHeight(forWidth: account.bounds.width)
        // Two rows of 19 pt and 12 pt around them, instead of the closed line of 22 pt.
        #expect(open - closed == 28.0)

        await winCtrl.shutdown()
        await store.shutdown()
    }
}
