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

@Suite("KeelApp A07 — Option Chain, Multi-Leg Strategy Builder, Payoff Canvas, and Exercise Flow")
@MainActor
struct OptionChainAndStrategyTests {

    private static func armReview(_ session: OrderReviewSession, clock: TestClock) async {
        for _ in 0..<60 where session.review.arming.previewPhase == .asking {
            await Task.yield()
        }
        for _ in 0..<5 where session.review.arming.elapsedSeconds < 0.6 {
            // The window of this test is never on a screen: every refresh of the store says so again.
            session.noteDrawn(version: session.contentVersion, isVisible: true)
            for _ in 0..<20 { await Task.yield() }
            clock.advance(by: .milliseconds(650))
            for _ in 0..<20 where session.review.arming.elapsedSeconds < 0.6 {
                await Task.yield()
            }
        }
        for warning in session.review.warnings where warning.mustTick && !warning.isTicked {
            session.toggleWarning(warning.id)
        }
    }

    @Test("Trade Options view (⌘O) loads expirations, steps ←/→ across chips, exposes DTE/expected-move/Weekly/Monthly metadata, and routes SPX index to SPY")
    func expiryChipSteppingUnderlyingHeaderAndIndexFallback() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        #expect(winCtrl.window == nil)
        #expect(NSApplication.shared.activationPolicy() == .prohibited)

        _ = await store.dispatchCommand(.chain)
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        let oc = winCtrl.tradePageViewController.optionChainViewController
        await oc.ensureChainLoaded()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        #expect(!oc.view.isHidden)
        #expect(!oc.strategyBuilderView.isHidden)
        #expect(abs(oc.strategyBuilderView.frame.width - StrategyBuilderView.paneWidth) < 1)

        // Underlying header exposes IV, HV, IV rank, expected move, Buy/Sell Shares
        let head = oc.viewModel.header
        #expect(head.symbol == "NVDA")
        #expect(head.impliedVolatilityText?.contains("IV") == true)
        #expect(head.historicalVolatilityText?.contains("HV") == true)
        #expect(head.impliedVolatilityRank != nil)
        #expect(head.expectedMoveText?.contains("\u{00B1}$") == true)
        #expect(head.tradeDisabledReason == nil)

        // Expiry chips expose DTE, ± expected move, Weekly/Monthly kind, and valid frames
        let initialExpiry = try #require(oc.viewModel.expiryId)
        let chips = oc.expiryStripView.strip.chips
        #expect(chips.count >= 4)
        #expect(chips.contains(where: { $0.isSelected && $0.id == initialExpiry }))
        #expect(chips.allSatisfy { $0.moveText.hasPrefix("\u{00B1}") && !$0.kindText.isEmpty })
        let selectedFrame = try #require(oc.expiryStripView.chipFrame(forExpiryId: initialExpiry))
        #expect(selectedFrame.width >= OptionExpiryStripView.minimumChipWidth)

        // Keyboard → / ← steps across expirations and loads each chain
        let rightOutcome = await oc.handleChainKey(KeyInputEvent(key: .arrowRight))
        #expect(rightOutcome == .handled)
        let nextExpiry = try #require(oc.viewModel.expiryId)
        #expect(nextExpiry != initialExpiry)
        #expect(oc.viewModel.phase == .chain)

        let leftOutcome = await oc.handleChainKey(KeyInputEvent(key: .arrowLeft))
        #expect(leftOutcome == .handled)
        #expect(oc.viewModel.expiryId == initialExpiry)

        // Index (`SPX`) hides Strategy Builder split pane and offers proxy ETF (`Open SPY Options`)
        await store.selectSymbol("SPX", page: .trade, tradeSubView: .optionChain)
        await oc.ensureChainLoaded()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        if case .index(_, let btnTitle, let proxy) = oc.viewModel.phase {
            #expect(proxy == "SPY")
            #expect(btnTitle.contains("SPY"))
        } else {
            Issue.record("Expected .index phase for SPX")
        }
        #expect(oc.strategyBuilderView.isHidden)

        await store.perform(.openChain(symbol: "SPY"))
        await oc.ensureChainLoaded()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        #expect(oc.viewModel.environment.underlying.symbol == "SPY")
        #expect(oc.viewModel.phase == .chain)
        #expect(!oc.strategyBuilderView.isHidden)

        await store.shutdown()
    }

    @Test("OptionChainTableView renders ±1σ expected-move boundaries, centered Strike column, held (+5C/−2P), working (W), and Adj tags, and OptionColumnChooserPopover")
    func expectedMoveBoundariesStrikeTagsAndColumnChooser() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)

        await store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
        let oc = winCtrl.tradePageViewController.optionChainViewController
        await oc.ensureChainLoaded()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        // Buy 5 NVDA Dec 11 190 Calls (+5C) and place 1 working limit order on Dec 11 195 Call (W)
        let expId = try #require(oc.viewModel.expiryId)
        let call190 = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: expId, strike: 190.0, right: .call)
        let call195 = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: expId, strike: 195.0, right: .call)
        _ = try await store.placeOrder(BrokerOrderRequest(contract: call190, side: .buy, orderType: "MKT", quantity: 5))
        await store.stepSimulatedTick(count: 1)
        _ = try await store.placeOrder(BrokerOrderRequest(contract: call195, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 0.15))
        await store.flushBrokerEvents()
        await oc.ensureChainLoaded()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        let strikeRows: [OptionStrikeRow] = oc.chainTableView.rows.compactMap {
            if case .strike(let r) = $0 { return r }
            return nil
        }
        #expect(strikeRows.contains(where: { $0.isFirstInside }))
        #expect(strikeRows.contains(where: { $0.isLastInside }))
        #expect(strikeRows.contains(where: { $0.isInsideExpectedMove }))
        #expect(strikeRows.contains(where: { $0.isAtTheMoney }))

        let row190 = try #require(strikeRows.first(where: { abs($0.id - 190.0) < 1e-6 }))
        #expect(row190.tags.contains(where: { $0.id == .heldCall && $0.text == "+5C" }))

        let row195 = try #require(strikeRows.first(where: { abs($0.id - 195.0) < 1e-6 }))
        #expect(row195.tags.contains(where: { $0.id == .working && $0.text == "W" }))

        // Verify non-standard `Adj` tag renders cleanly in OptionChainTableView
        let nvdaContract = try #require(store.equityOrIndexContract(forSymbol: "NVDA"))
        if let modelChain = OptionChain.buildModelChain(
            for: nvdaContract,
            expiryDate: .init(year: 2026, month: 12, day: 11),
            spot: 184.35,
            impliedVolatility: 0.48,
            adjustedNonStandardStrikes: [167.5]
        ) {
            var adjEnv = oc.viewModel.environment
            adjEnv.chains["20261211"] = OptionChainSnapshot(chain: modelChain)
            let adjVM = OptionChainViewModel(environment: adjEnv, expiryId: "20261211")
            let adjRows = adjVM.rows(width: 835)
            let hasAdj = adjRows.contains { item in
                if case .strike(let sr) = item {
                    return sr.tags.contains(where: { $0.id == .adjusted && $0.text == "Adj" })
                }
                return false
            }
            #expect(hasAdj)
        }

        // Strike column sits dead-center between mirrored Call and Put columns
        let geom = OptionChainColumnGeometry.resolve(
            calls: oc.chainTableView.columnHeads.calls,
            puts: oc.chainTableView.columnHeads.puts,
            totalWidth: oc.chainTableView.bounds.width
        )
        #expect(abs(geom.strikeRect.midX - oc.chainTableView.bounds.width * 0.5) <= 1.5)

        // Canonical short TSLA put (`−2P`) badge appears on TSLA Dec 18 2026 340 strike
        await store.selectSymbol("TSLA", page: .trade, tradeSubView: .optionChain)
        await oc.ensureChainLoaded()
        _ = await oc.selectExpiry("20261218")
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        let tslaStrikes: [OptionStrikeRow] = oc.chainTableView.rows.compactMap {
            if case .strike(let r) = $0 { return r }
            return nil
        }
        let tsla340 = try #require(tslaStrikes.first(where: { abs($0.id - 340.0) < 1e-6 }))
        #expect(tsla340.tags.contains(where: { $0.id == .heldPut && $0.text == "\u{2212}2P" }))

        // Column chooser popover keeps Bid & Ask locked and toggles optional Greek columns
        oc.toggleColumnChooserPopover()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        #expect(store.overlays.popover?.id == OptionColumnChooserPopover.popoverId)
        #expect(oc.columnChooserPopover.superview === winCtrl.workspaceRootView)
        #expect(oc.columnChooserPopover.toggleChoice(.bid) == false)
        #expect(oc.columnChooserPopover.toggleChoice(.ask) == false)
        #expect(oc.columnChooserPopover.toggleChoice(.gamma) == true)
        #expect(oc.viewModel.chosenColumns.contains(.gamma))
        #expect(oc.columnChooserPopover.droppedColumnsText != nil)

        oc.columnChooserPopover.onClose?()
        winCtrl.syncFromStore()
        #expect(store.overlays.popover == nil)

        await store.shutdown()
    }

    @Test("Ask/Bid clicks stack and net option legs, Spot row Buy 100 sh / Sell 100 sh builds buy-write/collar legs, and keyboard cursor opens single-leg Option Ticket")
    func askBidStackingSpotStockLegsAndKeyboardNavigation() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)

        await store.selectSymbol("AAPL", page: .trade, tradeSubView: .optionChain)
        let oc = winCtrl.tradePageViewController.optionChainViewController
        await oc.ensureChainLoaded()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        let atmStrike = try #require(oc.viewModel.snapshot?.chain.rows[oc.viewModel.snapshot?.chain.atmIndex ?? 0].strike)

        // Click Ask twice -> +2; click Bid once -> +1; click Bid again -> 0 (removed)
        #expect(oc.clickOptionCell(strike: atmStrike, right: .call, side: .buy))
        #expect(oc.clickOptionCell(strike: atmStrike, right: .call, side: .buy))
        #expect(oc.viewModel.builder.legs.count == 1)
        #expect(oc.viewModel.builder.legs.first?.quantity == 2)

        #expect(oc.clickOptionCell(strike: atmStrike, right: .call, side: .sell))
        #expect(oc.viewModel.builder.legs.first?.quantity == 1)

        #expect(oc.clickOptionCell(strike: atmStrike, right: .call, side: .sell))
        #expect(oc.viewModel.builder.legs.isEmpty)

        // Spot `Buy 100 sh` + short call + long put builds a 3-leg Collar
        #expect(oc.chainTableView.spotBuyButtonFrame() != nil)
        #expect(oc.chainTableView.spotSellButtonFrame() != nil)
        oc.addStockLeg(.buy)
        let spotItem = try #require(oc.chainTableView.rows.compactMap {
            if case .spot(let s) = $0 { return s }
            return nil
        }.first)
        #expect(spotItem.legText == "+100 sh")

        let step = oc.viewModel.snapshot?.chain.strikeStep ?? 2.5
        #expect(oc.clickOptionCell(strike: atmStrike + step, right: .call, side: .sell))
        #expect(oc.clickOptionCell(strike: atmStrike - step, right: .put, side: .buy))
        #expect(oc.viewModel.builder.legRows.count == 3)

        // Leg stepper (+ / - / flip / remove)
        let stkId = oc.viewModel.builder.legRows[0].id
        oc.strategyBuilderView.onIncreaseLeg?(stkId)
        #expect(oc.viewModel.builder.legs.first(where: { $0.kind == .stock })?.quantity == 200)
        oc.strategyBuilderView.onDecreaseLeg?(stkId)
        #expect(oc.viewModel.builder.legs.first(where: { $0.kind == .stock })?.quantity == 100)
        oc.strategyBuilderView.onRemoveLeg?(stkId)
        #expect(oc.viewModel.builder.legRows.count == 2)

        // Keyboard cursor: ⌥→ moves cell, ↓ moves strike, B opens single-leg Option Ticket without sending
        let ordersBefore = store.liveOpenOrders.count
        _ = await oc.handleChainKey(KeyInputEvent(key: .arrowRight, modifiers: [.option]))
        _ = await oc.handleChainKey(KeyInputEvent(key: .arrowDown))
        let bOutcome = await oc.handleChainKey(KeyInputEvent(key: .character("b")))
        if case .perform(.openTicket(let ticketContract, let side)) = bOutcome {
            #expect(ticketContract.kind == .option)
            #expect(side == .buy)
        } else {
            Issue.record("Expected B key on focused chain to open single-leg option ticket")
        }
        #expect(store.overlays.sheet?.id == "orderWindow")
        #expect(store.activeOrderDraft?.contract.kind == .option)
        #expect(store.liveOpenOrders.count == ordersBefore)

        await store.shutdown()
    }

    @Test("StrategyBuilderView templates (Held Covered Call & Iron Condor), StrategyPayoffCanvasView hover readout, Undo Clear, and Order Window Combo Review handoff")
    func strategyTemplatesPayoffHoverUndoAndComboReviewHandoff() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)

        await store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
        let oc = winCtrl.tradePageViewController.optionChainViewController
        await oc.ensureChainLoaded()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        // 1. Covered Call uses the 600 held NVDA shares
        #expect(await oc.applyStrategyTemplate(.coveredCall))
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        #expect(oc.viewModel.builder.legRows.count == 2)
        #expect(oc.viewModel.builder.heldSharesText == "Uses the 600 NVDA shares you hold.")
        #expect(oc.strategyBuilderView.quietLine == nil && store.undoSnapshot.canUndo)

        // 2. Iron Condor builds 4 legs, 9 risk/greek figures, DTE warning, and interactive payoff chart
        #expect(await oc.applyStrategyTemplate(.ironCondor))
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
        #expect(oc.viewModel.builder.legRows.count == 4)
        #expect(oc.viewModel.builder.figures.count == 9)
        #expect(!oc.viewModel.builder.warnings.isEmpty)

        let payoffView = oc.strategyBuilderView.payoffCanvasView
        let idleReadout = try #require(payoffView.section?.readingText)
        #expect(idleReadout.contains("Point at the chart"))
        #expect(payoffView.section?.breakevens.count == 2)

        payoffView.setHoverX(payoffView.plotRect.width * 0.52)
        let hoverSection = try #require(payoffView.section)
        #expect(hoverSection.pointer != nil)
        #expect(hoverSection.readingText.contains("NVDA at"))
        #expect(hoverSection.readingText.contains("at expiry"))
        #expect(hoverSection.readingText.contains("today"))

        payoffView.setHoverX(nil)
        #expect(payoffView.section?.pointer == nil)

        // 3. Clear + Undo restores the 4-leg Iron Condor
        #expect(await oc.clearStrategy())
        #expect(oc.viewModel.builder.legRows.isEmpty)
        #expect(await store.performUndo())
        oc.syncFromStore()
        #expect(oc.viewModel.builder.legRows.count == 4)

        // 4. Handoff to Order Window Combo Review, 0.6 s arming gate, and confirm placement
        let openCountBefore = store.liveOpenOrders.count
        // Review waits until every leg has a price of now (`A98`).
        await SnapshotHarness.settle(winCtrl, store: store)
        #expect(oc.viewModel.builder.reviewDisabledReason == nil)
        #expect(await oc.openComboReviewFromBuilder())
        winCtrl.syncFromStore()
        #expect(!winCtrl.orderWindowSheetController.view.isHidden)

        let reviewSession = try #require(store.openedReview())
        #expect(reviewSession.review.kind == .combo)
        #expect(!reviewSession.review.footer.isConfirmEnabled)

        await Self.armReview(reviewSession, clock: clock)
        await store.flushBrokerEvents()
        #expect(reviewSession.review.footer.isConfirmEnabled)

        await store.confirmReview(shown: reviewSession.shownIdentity)
        await store.flushBrokerEvents()
        #expect(store.liveOpenOrders.count == openCountBefore + 1)
        #expect(store.liveOpenOrders.contains(where: { $0.isCombo && $0.contract.symbol == "NVDA" && $0.comboLegs.count == 4 }))

        await store.shutdown()
    }

    @Test("Contract context menu gates unheld/short Exercise and hands off held long options to armed Exercise Option confirmation")
    func contractContextMenuAndEarlyExerciseConfirmation() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let (store, tempDir) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try await store.start()

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)

        // 1. Unheld NVDA put has Exercise… disabled in its contract menu
        await store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
        let oc = winCtrl.tradePageViewController.optionChainViewController
        await oc.ensureChainLoaded()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        #expect(oc.presentContextMenuForContract(strike: 170.0, right: .put))
        let unheldExerciseSpec = try #require(store.overlays.contextMenu?.items.first(where: { $0.id == "exercise" }))
        #expect(!unheldExerciseSpec.isEnabled)
        #expect(unheldExerciseSpec.disabledReason?.isEmpty == false)
        store.presentContextMenu(nil)

        // 2. Short TSLA Dec 18 2026 340 Put refuses Exercise… with short-contract explanation
        await store.selectSymbol("TSLA", page: .trade, tradeSubView: .optionChain)
        await oc.ensureChainLoaded()
        _ = await oc.selectExpiry("20261218")
        #expect(oc.presentContextMenuForContract(strike: 340.0, right: .put))
        let shortExerciseSpec = try #require(store.overlays.contextMenu?.items.first(where: { $0.id == "exercise" }))
        #expect(!shortExerciseSpec.isEnabled)
        #expect(shortExerciseSpec.disabledReason?.contains("short") == true)
        store.presentContextMenu(nil)

        // 3. Buy 2 NVDA Dec 11 170 Puts -> Exercise… becomes enabled -> opens armed Exercise Option review -> exercises 200 NVDA shares
        await store.selectSymbol("NVDA", page: .trade, tradeSubView: .optionChain)
        await oc.ensureChainLoaded()
        let initialNVDAShares = try #require(store.effectivePositions.first(where: { $0.contract.symbol == "NVDA" && $0.contract.kind == .stock })).quantity
        let nvdaPut170 = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261211", strike: 170.0, right: .put)
        _ = try await store.placeOrder(BrokerOrderRequest(contract: nvdaPut170, side: .buy, orderType: "MKT", quantity: 2))
        await store.stepSimulatedTick(count: 1)
        await store.flushBrokerEvents()
        await oc.ensureChainLoaded()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        #expect(oc.presentContextMenuForContract(strike: 170.0, right: .put))
        let heldExerciseSpec = try #require(store.overlays.contextMenu?.items.first(where: { $0.id == "exercise" }))
        #expect(heldExerciseSpec.isEnabled)

        #expect(await oc.invokeContractMenuItem(id: "exercise"))
        winCtrl.syncFromStore()
        #expect(!winCtrl.orderWindowSheetController.view.isHidden)

        let exerciseSession = try #require(store.openedReview())
        #expect(exerciseSession.review.kind == .exercise)
        #expect(!exerciseSession.review.footer.isConfirmEnabled)

        await Self.armReview(exerciseSession, clock: clock)
        #expect(exerciseSession.review.footer.isConfirmEnabled)

        await store.confirmReview(shown: exerciseSession.shownIdentity)
        await store.flushBrokerEvents()
        #expect(store.effectivePositions.contains(where: { $0.contract.id == nvdaPut170.id && $0.quantity != 0 }) == false)
        let afterNVDAShares = try #require(store.effectivePositions.first(where: { $0.contract.symbol == "NVDA" && $0.contract.kind == .stock })).quantity
        #expect(afterNVDAShares == initialNVDAShares - 200)

        await store.shutdown()
    }

    @Test("All registered A07 snapshots render headless 2x Light and Dark PNGs with brightnessDelta >= 20 and zero windows (Rule 15)")
    func allRegisteredOptionsSnapshotsRenderCleanly() async throws {
        let outDir = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a07-snapshots")
        defer { try? FileManager.default.removeItem(at: outDir) }

        let names = Set(OptionsSnapshots.cases.map(\.name))
        #expect(names.count == 10)
        let records = try await SnapshotHarness.runAll(outputDirectory: outDir, filterNames: names)
        #expect(records.count == OptionsSnapshots.cases.count)
        for rec in records {
            #expect(rec.lightMetrics.pixelWidth == 2880)
            #expect(rec.lightMetrics.pixelHeight == 1800)
            #expect(rec.darkMetrics.pixelWidth == 2880)
            #expect(rec.darkMetrics.pixelHeight == 1800)
            #expect(rec.lightMetrics.distinctQuantizedColors >= 24)
            #expect(rec.darkMetrics.distinctQuantizedColors >= 24)
            #expect(rec.brightnessDelta >= 20.0, "Expected Light/Dark delta >= 20 for \(rec.name), got \(rec.brightnessDelta)")
        }
        #expect(AppUserStage.screenIsEmpty)
        #expect(NSApplication.shared.activationPolicy() == .prohibited)
    }
}
