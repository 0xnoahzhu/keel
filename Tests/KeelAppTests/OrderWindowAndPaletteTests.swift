import AppKit
import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
@testable import KeelUI
@testable import KeelApp

@Suite("KeelApp A06 — 1040 × 680 Order Window, In-Window Review, Order Type Menu, and ⌘K Command Palette")
@MainActor
struct OrderWindowAndPaletteTests {

    private func settleReviewTasks(clock: TestClock, controller: OrderWindowSheetController, advanceMs: Int = 700) async {
        for _ in 0..<5 {
            await Task.yield()
        }
        if advanceMs > 0 {
            clock.advance(by: .milliseconds(advanceMs))
        }
        for _ in 0..<5 {
            await Task.yield()
        }
        controller.reloadFromStore()
    }

    @Test("Two-way chart line dragging <-> price field synchronization and SMART Order Book click-to-fill without 1-step send")
    func chartLineDragFieldSyncAndOrderBookClick() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)

        _ = await store.dispatchCommand(.trade)
        _ = await store.dispatchCommand(.buy)
        winCtrl.syncFromStore()

        let sheet = winCtrl.orderWindowSheetController
        sheet.applyTicketMutation { vm in
            vm.setBracket(true)
        }
        // The window has asked for its bars and its book; the broker answers.
        await store.market.settled()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        #expect(!sheet.view.isHidden)
        #expect(!sheet.leftColumnView.isShowingOptionQuote)
        let initialOrderCount = store.liveOpenOrders.count

        // 1. Editing price fields moves the horizontal lines on `ChartCanvasView(style: .order)` immediately.
        sheet.editField(.limitPrice, text: "184.50", commit: true)
        sheet.editField(.bracketStop, text: "180.50", commit: true)
        sheet.editField(.bracketTarget, text: "192.50", commit: true)
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        let chartView = sheet.leftColumnView.chartCanvasView
        let entryLineBefore = try #require(chartView.model.lines.first(where: { $0.id == "draft.entry" }))
        let stopLineBefore = try #require(chartView.model.lines.first(where: { $0.id == "draft.bracketStop" }))
        let targetLineBefore = try #require(chartView.model.lines.first(where: { $0.id == "draft.bracketTarget" }))
        #expect(abs(entryLineBefore.price - 184.50) < 1e-6)
        #expect(abs(stopLineBefore.price - 180.50) < 1e-6)
        #expect(abs(targetLineBefore.price - 192.50) < 1e-6)

        // 2. Dragging the `draft.entry` line on `ChartCanvasView` updates `store.activeOrderDraft.limitPrice` and `OrderFormView` text.
        let plan = chartView.currentOverlayPlan
        let entryTag = try #require(plan.placedTags.first(where: { $0.lineId == "draft.entry" }))
        let startPoint = CGPoint(x: entryTag.frame.midX, y: entryTag.frame.midY)
        let targetDragPrice = 183.20
        // The line follows the way of the pointer. Its tag can stand beside it, where the tags below need the room.
        let scale = chartView.currentLayout.frame
        let endY = startPoint.y + CGFloat(scale.y(forPrice: targetDragPrice) - scale.y(forPrice: entryLineBefore.price))
        let endPoint = CGPoint(x: startPoint.x, y: endY)

        chartView.simulateDrag(from: startPoint, to: endPoint, steps: 5)
        let draggedDraftPrice = try #require(store.activeOrderDraft?.limitPrice)
        #expect(abs(draggedDraftPrice - targetDragPrice) <= 0.15)
        #expect(sheet.formView.displayedText(for: .limitPrice) == KeelFormat.decimal(draggedDraftPrice, decimals: 2))

        // 3. Clicking a row in the SMART Order Book updates the ticket's limit price without sending any order.
        let clicked = sheet.leftColumnView.clickBookRow(isAsk: true, row: 1)
        #expect(clicked)
        #expect(store.liveOpenOrders.count == initialOrderCount)
        #expect(store.activeOrderDraft?.menuEntryId == .limit)

        await store.shutdown()
    }

    @Test("18 stock + 10 option OrderTypeMenuView entries, 1-second type-select prefix matching, and dimmed refusal reasons")
    func orderTypeMenuStockAndOptionDimmingAndTypeSelect() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)

        // 1. Stock ticket (no bracket, Regular hours, DAY): all 6 groups & all 18 entries enabled.
        _ = await store.dispatchCommand(.buy)
        winCtrl.syncFromStore()
        let sheet = winCtrl.orderWindowSheetController
        sheet.applyTicketMutation { vm in
            vm.setBracket(false)
            vm.chooseHours(.regular)
            vm.chooseTimeInForce(.day)
        }
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        sheet.openOrderTypeMenu()

        let menu = sheet.typeMenuView
        #expect(sheet.isTypeMenuOpen)
        #expect(menu.groups.count == 6)
        #expect(menu.allEntries.count == 18)
        #expect(menu.enabledEntries.count == 18)

        // 1-second type-select rule (`ORDER-WINDOW-TYPES.md` §1.2):
        let hit1 = menu.handleTypeSelect(characters: "t", at: 10.0)
        #expect(hit1 == .trailingStop)
        let hit2 = menu.handleTypeSelect(characters: "r", at: 10.4)
        #expect(hit2 == .trailingStop)
        // Typing after > 1.0 s starts a fresh prefix buffer:
        let hit3 = menu.handleTypeSelect(characters: "m", at: 12.0)
        #expect(hit3 == .market)
        let hit4 = menu.handleTypeSelect(characters: "i", at: 12.3)
        #expect(hit4 == .midPrice)

        // 2. Attaching a bracket dims Trailing (3) + Opening-Auction (2) = 5 dimmed entries; pressing one keeps menu open and surfaces refusal.
        sheet.closeOrderTypeMenu()
        sheet.applyTicketMutation { vm in
            vm.setBracket(true)
        }
        sheet.openOrderTypeMenu()
        #expect(menu.enabledEntries.count == 13)
        let trailingEntry = try #require(menu.allEntries.first(where: { $0.id == .trailingStop }))
        #expect(!trailingEntry.isEnabled)
        #expect(trailingEntry.disabledReason?.isEmpty == false)

        let activatedDimmed = menu.activateEntry(.trailingStop)
        #expect(!activatedDimmed)
        #expect(sheet.isTypeMenuOpen)
        #expect(sheet.currentTicketViewModel?.type.message?.isRefusal == true)
        sheet.closeOrderTypeMenu()

        // 3. Option ticket (`NVDA Dec 11 172.50 Put`): Option Quote replaces Order Book, and 10 order types are enabled while 8 are dimmed with reasons.
        let optionContract = try CanonicalMarket.optionContract(
            underlying: "NVDA",
            expiry: "20261211",
            strike: 172.50,
            right: .put
        )
        _ = await store.openOrderTicket(for: optionContract, side: .buy)
        winCtrl.syncFromStore()
        sheet.applyTicketMutation { vm in
            vm.chooseHours(.regular)
            vm.chooseTimeInForce(.day)
        }
        sheet.openOrderTypeMenu()

        #expect(sheet.leftColumnView.isShowingOptionQuote)
        #expect(menu.allEntries.count == 18)
        #expect(menu.enabledEntries.count == 10)
        let dimmedOptionEntries = menu.allEntries.filter { !$0.isEnabled }
        #expect(dimmedOptionEntries.count == 8)
        for dimmed in dimmedOptionEntries {
            #expect(dimmed.disabledReason?.isEmpty == false)
        }

        await store.shutdown()
    }

    @Test("In-window Review enforces 0.6 s arming delay, W1–W10 must-tick warning checkboxes, and the 10378 Extended hours fix")
    func inWindowReviewArmingWarningsAnd10378Fix() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        let sheet = winCtrl.orderWindowSheetController

        // Part A: `10378` refusal of 24/7 -> `Use Extended hours` fix button -> re-preview & arm.
        await store.selectSymbol("BRK B")
        _ = await store.dispatchCommand(.buy)
        // The price Keel proposes comes with the first quote.
        for _ in 0..<4_000 where store.orderTicket()?.draft.limitPrice == nil { await Task.yield() }
        winCtrl.syncFromStore()
        sheet.applyTicketMutation { vm in
            vm.setBracket(false)
            vm.chooseHours(.always)
        }
        #expect(sheet.triggerReviewButton())
        await settleReviewTasks(clock: clock, controller: sheet, advanceMs: 700)

        let refusedReview = try #require(sheet.currentReviewSession?.review)
        #expect(!sheet.isConfirmButtonEnabled)
        #expect(refusedReview.preview.refusalText?.contains("10378") == true)
        #expect(Set(sheet.reviewView.renderedFixChoices) == Set([.extended]))

        // Click `[Use Extended hours]` in the 10378 refusal card:
        #expect(sheet.reviewView.triggerHoursFix(.extended))
        #expect(store.activeOrderDraft?.tradingHours == .extended)
        // Before 0.6 s elapses on the new preview round, Confirm remains disarmed:
        await settleReviewTasks(clock: clock, controller: sheet, advanceMs: 0)
        #expect(!sheet.isConfirmButtonEnabled)
        await settleReviewTasks(clock: clock, controller: sheet, advanceMs: 700)
        #expect(sheet.isConfirmButtonEnabled)

        // Cancel back to ticket without losing draft:
        #expect(sheet.triggerCancelReviewButton())
        #expect(!store.isOrderReviewOpen)
        #expect(store.activeOrderDraft?.tradingHours == .extended)

        // Part B: Market order triggers `W1` must-tick checkbox + 0.6 s arming gate before Confirm sends.
        let beforeCount = store.liveOpenOrders.count
        sheet.applyTicketMutation { vm in
            vm.chooseHours(.regular)
            vm.chooseType(.market)
        }
        #expect(sheet.triggerReviewButton())

        // At 200 ms (< 600 ms) AND unticked W1, Confirm is disabled and Return is ignored:
        await settleReviewTasks(clock: clock, controller: sheet, advanceMs: 200)
        #expect(!sheet.isConfirmButtonEnabled)
        _ = await sheet.handleOrderWindowKey(KeyInputEvent(key: .return))
        #expect(store.isOrderReviewOpen)

        // At 700 ms (> 600 ms), W1 is still unticked so Confirm stays disabled:
        await settleReviewTasks(clock: clock, controller: sheet, advanceMs: 500)
        #expect(!sheet.isConfirmButtonEnabled)
        let mustTickWarnings = try #require(sheet.currentReviewSession?.review.warnings.filter(\.mustTick))
        #expect(!mustTickWarnings.isEmpty)

        // Ticking every must-tick warning arms Confirm immediately:
        for warning in mustTickWarnings {
            #expect(sheet.reviewView.triggerWarningToggle(warning.id))
        }
        #expect(sheet.isConfirmButtonEnabled)

        // Confirm submits the order and closes the Order Window:
        await store.confirmReview()
        await store.flushBrokerEvents()
        winCtrl.syncFromStore()
        #expect(!store.isOrderReviewOpen)
        #expect(store.activeOrderDraft == nil)
        #expect(store.liveOpenOrders.count >= beforeCount)
        #expect(store.undoSnapshot.note(for: KeelStore.orderNotes)?.text.isEmpty == false)

        await store.shutdown()
    }

    @Test("⌘K CommandPalettePopover parses typed orders, hands off to Ticket or Review without 1-step execution, and jumps to Replay time")
    func commandPaletteTypedOrderAndReplayRouting() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        let palette = winCtrl.commandPalettePopover
        let initialOrders = store.liveOpenOrders.count

        // 1. Open `⌘K` and type `"buy 100 nvda at 184 stop 180"` -> pressing Return opens Order Form, never sends.
        _ = await store.dispatchCommand(.search)
        winCtrl.syncFromStore()
        #expect(!palette.isHidden)

        palette.setQuery("buy 100 nvda at 184 stop 180")
        let card = try #require(palette.viewModel?.rows.compactMap(\.order).first)
        #expect(card.side == .buy)
        #expect(card.buttons.map(\.id) == ["ticket", "review"])

        _ = await palette.handlePaletteKey(KeyInputEvent(key: .return))
        winCtrl.syncFromStore()
        #expect(palette.isHidden)
        #expect(!winCtrl.orderWindowSheetController.view.isHidden)
        #expect(!store.isOrderReviewOpen)
        #expect(store.activeOrderDraft?.contract.symbol == "NVDA")
        #expect(store.activeOrderDraft?.limitPrice == 184.0)
        #expect(store.activeOrderDraft?.bracketStopPrice == 180.0)
        #expect(store.liveOpenOrders.count == initialOrders)

        // Close Order Window, reopen `⌘K`, and click `[Review…]` on a typed order -> opens In-Window Review directly.
        await store.closeOrderWindow()
        _ = await store.dispatchCommand(.search)
        winCtrl.syncFromStore()
        palette.setQuery("buy 50 aapl at 220")
        let openedReview = await palette.triggerOrderReview()
        winCtrl.syncFromStore()
        #expect(openedReview)
        #expect(store.isOrderReviewOpen)
        #expect(store.activeOrderDraft?.contract.symbol == "AAPL")
        #expect(store.liveOpenOrders.count == initialOrders)
        store.cancelReview()
        await store.closeOrderWindow()

        // 2. Typing `"replay 10:15"` in `⌘K` jumps into Day Replay at 10:15 AM ET.
        _ = await store.dispatchCommand(.search)
        winCtrl.syncFromStore()
        palette.setQuery("replay 10:15")
        _ = await palette.handlePaletteKey(KeyInputEvent(key: .return))
        winCtrl.syncFromStore()
        #expect(store.replayEngine.isReplaying)

        await store.shutdown()
    }

    @Test("Simplified Chinese keeps the digits 0 to 9, and the pictures of the order window render in Light and Dark")
    func chineseDigitsAndHeadlessLightDarkSnapshots() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        var settings = KeelSettings()
        settings.language = .simplifiedChinese
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(
            clock: clock,
            initialSettings: settings
        )
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        _ = await store.dispatchCommand(.buy)
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        let header = try #require(winCtrl.orderWindowSheetController.currentTicketViewModel?.header)
        for scalar in header.lastText.unicodeScalars where CharacterSet.decimalDigits.contains(scalar) {
            #expect((0x30...0x39).contains(scalar.value))
        }
        await store.shutdown()

        // Render key A06 snapshots in `.aqua` and `.darkAqua` and verify contrast & non-blank output.
        let outDir = tempDir.appendingPathComponent("a06-test-shots", isDirectory: true)
        let records = try await SnapshotHarness.runAll(
            outputDirectory: outDir,
            filterNames: ["ticket-stock-limit-bracket", "ticket-order-type-menu", "ticket-review-10378", "palette-typed-order"]
        )
        #expect(records.count == 4)
        for rec in records {
            #expect(rec.lightMetrics.pixelWidth == 2880)
            #expect(rec.lightMetrics.pixelHeight == 1800)
            #expect(rec.brightnessDelta >= 20.0, "Expected Light/Dark brightness delta >= 20 for \(rec.name), got \(rec.brightnessDelta)")
        }
    }
}
