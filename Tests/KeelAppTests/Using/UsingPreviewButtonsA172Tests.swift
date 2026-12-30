import AppKit
import Darwin
import Foundation
import ObjectiveC
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// A172: "The Preview's Buttons" — real-window tests reproducing and verifying Points 1 to 5 across
/// docked, floating, and gallery layouts; order, position, option, alert, news/notification kinds;
/// English and Simplified Chinese; keyboard and VoiceOver preservation; and quote instruction cost.
@Suite("Using the app: A172 preview button safety", .serialized)
@MainActor
struct UsingPreviewButtonsA172Tests {
    // MARK: - Helpers

    private func bar(_ user: AppUser) -> PeekCommandBarView {
        user.controller.peekContainerController.commandBarView
    }

    private func peek(_ user: AppUser) -> PeekContainerController {
        user.controller.peekContainerController
    }

    /// Top-left window coordinate (for `Spot.at`) of a drawn command button by id in `PeekCommandBarView`.
    private func commandButtonTopLeft(
        id: String,
        in user: AppUser,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> CGPoint {
        let cmdBar = bar(user)
        cmdBar.layoutSubtreeIfNeeded()
        let entry = try #require(
            cmdBar.buttonHitRects.first(where: { $0.button.id == id }),
            "Command button '\(id)' not found in drawn rects: \(cmdBar.buttonHitRects.map(\.button.id))",
            sourceLocation: sourceLocation
        )
        let localCenter = CGPoint(x: entry.rect.midX, y: entry.rect.midY)
        let winPt = cmdBar.convert(localCenter, to: nil)
        return CGPoint(x: winPt.x, y: user.window.frame.height - winPt.y)
    }

    /// Top-left window coordinate (for `Spot.at`) of the `More` button in `PeekCommandBarView`.
    private func moreButtonTopLeft(
        in user: AppUser,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> CGPoint {
        let cmdBar = bar(user)
        cmdBar.layoutSubtreeIfNeeded()
        try #require(!cmdBar.moreButtonRect.isEmpty, "More button rect is empty", sourceLocation: sourceLocation)
        let localCenter = CGPoint(x: cmdBar.moreButtonRect.midX, y: cmdBar.moreButtonRect.midY)
        let winPt = cmdBar.convert(localCenter, to: nil)
        return CGPoint(x: winPt.x, y: user.window.frame.height - winPt.y)
    }

    /// Sends real `leftMouseDown` and `leftMouseUp` through the real window at `topLeft` without moving the pointer first.
    private func pressAndReleaseAtRestingSpot(
        _ topLeft: CGPoint,
        in user: AppUser,
        clicks: Int = 1,
        between: (@MainActor () async throws -> Void)? = nil
    ) async throws {
        let appKitPt = CGPoint(x: topLeft.x, y: user.window.frame.height - topLeft.y)
        let down = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: appKitPt,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: user.window.windowNumber,
            context: nil,
            eventNumber: 101,
            clickCount: clicks,
            pressure: 1
        ))
        user.window.sendEvent(down)
        await user.settle()
        if let between { try await between() }
        let up = try #require(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: appKitPt,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: user.window.windowNumber,
            context: nil,
            eventNumber: 102,
            clickCount: clicks,
            pressure: 0
        ))
        user.window.sendEvent(up)
        await user.settle()
    }

    /// Sends a real `mouseMoved` event through the window to `topLeft`.
    private func sendMouseMoved(to topLeft: CGPoint, in user: AppUser) async throws {
        try await user.hover(over: .at(topLeft.x, topLeft.y))
    }

    /// Fills a working order via price override + broker tick and waits until Peek updates to a different target.
    @discardableResult
    private func fillWorkingOrderInPeek(
        _ order: Order,
        in user: AppUser,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> Date {
        let targetPrice: Double
        if let limit = order.limitPrice {
            targetPrice = order.side == .buy ? max(0.05, limit - 1.0) : limit + 1.0
        } else if let stop = order.auxPrice {
            targetPrice = order.side == .sell ? max(0.05, stop - 1.0) : stop + 1.0
        } else {
            targetPrice = 100.0
        }
        await user.broker.setPriceOverride(targetPrice, for: order.contract)
        defer { Task { await user.broker.setPriceOverride(nil, for: order.contract) } }
        var changedAt = user.clock.now
        for _ in 0..<6 {
            changedAt = user.clock.now
            await user.broker.stepTick()
            await user.store.flushBrokerEvents(cycles: 3)
            if !user.store.liveOpenOrders.contains(where: { $0.id == order.id && $0.status.isWorking }) {
                break
            }
        }
        let updated = await user.waits {
            let gone = !user.store.liveOpenOrders.contains { $0.id == order.id && $0.status.isWorking }
            let movedOn = self.peek(user).viewModel.target != .workingOrder(id: order.id, symbol: order.contract.symbol)
            return gone && movedOn && !self.bar(user).needsLayout
        }
        try #require(updated, "Filled order \(order.id) did not leave Peek", sourceLocation: sourceLocation)
        await user.broker.setPriceOverride(nil, for: order.contract)
        return changedAt
    }

    private func advanceToJustBeforeGuardEnd(from changeStart: Date, in user: AppUser) {
        let elapsed = user.clock.now.timeIntervalSince(changeStart)
        let remainingMs = max(0, Int(((0.59 - elapsed) * 1000.0).rounded(.down)))
        if remainingMs > 0 {
            user.clock.advance(by: .milliseconds(remainingMs))
        }
    }

    private func advancePastGuardEnd(from changeDrawn: Date, in user: AppUser) {
        let target = changeDrawn.addingTimeInterval(0.62)
        let neededMs = max(20, Int(((target.timeIntervalSince(user.clock.now)) * 1000.0).rounded(.up)))
        user.clock.advance(by: .milliseconds(neededMs))
    }

    private static func currentProcessInstructions() -> UInt64 {
        var info = rusage_info_v4()
        let rc = withUnsafeMutablePointer(to: &info) { ptr in
            proc_pid_rusage(getpid(), RUSAGE_INFO_V4, UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: rusage_info_t?.self))
        }
        precondition(rc == 0, "proc_pid_rusage failed with \(rc)")
        return info.ri_instructions
    }

    // MARK: - Point 1: Order fill / cancel under resting pointer + mid-press release

    @Test("Point 1A: order fills or cancels under resting pointer — mid-press release and 0.59s click do nothing; 0.61s acts")
    func orderFillAndCancelUnderRestingPointer() async throws {
        // 1. Order fills -> Peek moves from working order to fill (Replay / Sell Again… slides under Cancel Order… spot)
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.click("Orders 4")
            let tv = user.controller.portfolioPageViewController.tableView
            let working = tv.portfolioViewModel.ordersTab.workingRows
            #expect(working.count >= 3)
            let order1Id = working[0].orderId
            let order1 = try #require(user.store.liveOpenOrders.first { $0.id == order1Id })

            user.store.setSelection(.order(id: order1Id))
            await user.press(.space)
            try #require(await user.waits {
                self.peek(user).viewModel.target == .workingOrder(id: order1Id, symbol: order1.contract.symbol)
            })

            let cancelSpot = try commandButtonTopLeft(id: "cmd-cancel", in: user)
            try await sendMouseMoved(to: cancelSpot, in: user)

            // (a) Mid-press fill: pressed on order 1's Cancel Order…, order 1 fills before release -> letting go does nothing!
            try await pressAndReleaseAtRestingSpot(cancelSpot, in: user) {
                #expect(user.store.overlays.confirmationAlert == nil, "Cancel Order… must not act on mouseDown")
                try await fillWorkingOrderInPeek(order1, in: user)
            }
            #expect(user.store.overlays.confirmationAlert == nil)
            #expect(user.draft == nil && !user.store.replayEngine.isReplaying, "Letting go after fill must not fire replacement button")
        }

        // 2. Working order departs -> Peek follows to its symbol (Sell… slides under Cancel Order… spot),
        // AND arrow key on Orders tab swaps from working order 1 -> working order 2 (Cancel Order… at EXACT same spot!):
        // Tests BOTH mid-press release AND exact 0.59s vs 0.61s resting-pointer guard!
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.click("Orders 4")
            let tv = user.controller.portfolioPageViewController.tableView
            let working = tv.portfolioViewModel.ordersTab.workingRows
            #expect(working.count >= 3)
            let ord0 = working[0]
            let ord1 = working[1]
            let ord2 = working[2]
            let account = try #require(user.store.shownAccount)

            user.store.setSelection(.order(id: ord0.orderId))
            await user.press(.space)
            try #require(await user.waits {
                self.peek(user).viewModel.target == .workingOrder(id: ord0.orderId, symbol: ord0.underlyingSymbol)
            })

            let cancelSpot = try commandButtonTopLeft(id: "cmd-cancel", in: user)
            try await sendMouseMoved(to: cancelSpot, in: user)

            // (a) Mid-press: Down arrow switches Peek from ord0 -> ord1 (Cancel Order… at the EXACT same spot) -> letting go cancels nothing!
            try await pressAndReleaseAtRestingSpot(cancelSpot, in: user) {
                await user.press(.down)
                try #require(await user.waits {
                    self.peek(user).viewModel.target == .workingOrder(id: ord1.orderId, symbol: ord1.underlyingSymbol)
                        && !self.bar(user).needsLayout
                })
            }
            #expect(user.store.overlays.confirmationAlert == nil, "Letting go after Down arrow moved Peek to ord1 must not open Cancel alert for ord1")
            #expect(user.store.liveOpenOrders.contains { $0.id == ord1.orderId && $0.status.isWorking })

            user.clock.advance(by: .milliseconds(650))
            await user.settle()

            // (b) Resting pointer on ord1's Cancel Order…; Down arrow moves to ord2 (Cancel Order… at same spot)!
            let cancelSpot2 = try commandButtonTopLeft(id: "cmd-cancel", in: user)
            try await sendMouseMoved(to: cancelSpot2, in: user)
            let tBeforeSwap = user.clock.now
            await user.press(.down)
            try #require(await user.waits {
                self.peek(user).viewModel.target == .workingOrder(id: ord2.orderId, symbol: ord2.underlyingSymbol)
                    && !self.bar(user).needsLayout
            })
            let tAfterSwap = user.clock.now

            // Press at 0.59s (even with 2pt wiggle and held past 0.62s) -> must do nothing!
            advanceToJustBeforeGuardEnd(from: tBeforeSwap, in: user)
            let wiggled = CGPoint(x: cancelSpot2.x + 2, y: cancelSpot2.y)
            try await sendMouseMoved(to: wiggled, in: user)
            try await pressAndReleaseAtRestingSpot(wiggled, in: user) {
                advancePastGuardEnd(from: tAfterSwap, in: user)
            }
            #expect(user.store.overlays.confirmationAlert == nil, "Press started at 0.59s must do nothing even if released after 0.61s")

            // Fresh press past 0.61s -> acts and opens Cancel alert for ord2!
            try await pressAndReleaseAtRestingSpot(cancelSpot2, in: user)
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)))
            #expect(user.store.overlays.confirmationAlert?.kind == .cancelSingleOrder(orderId: ord2.orderId))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelConfirmationAlertView.self)))

            // (c) Working order leaves openOrders -> Peek switches to its symbol (Sell… slides under Cancel Order… spot)!
            try await sendMouseMoved(to: cancelSpot2, in: user)
            let tBeforeDepart = user.clock.now
            let remaining = user.store.liveOpenOrders.filter { $0.id != ord2.orderId }
            await user.broker.say([.ordersSnapshot(accountId: account, open: remaining, completed: user.store.liveCompletedOrders)])
            try #require(await user.waits {
                self.peek(user).viewModel.target != .workingOrder(id: ord2.orderId, symbol: ord2.underlyingSymbol)
                    && !self.bar(user).needsLayout
            })
            let tAfterDepart = user.clock.now

            advanceToJustBeforeGuardEnd(from: tBeforeDepart, in: user)
            try await pressAndReleaseAtRestingSpot(cancelSpot2, in: user)
            #expect(user.draft == nil && user.store.overlays.confirmationAlert == nil,
                    "Replacement button after order departed must be guarded at 0.59s")
            advancePastGuardEnd(from: tAfterDepart, in: user)
        }

        // 3. Broker cancellation under resting pointer (working order becomes cancelled order -> Place Again… slides under Modify…/Cancel…)
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.click("Orders 4")
            let tv = user.controller.portfolioPageViewController.tableView
            let working = tv.portfolioViewModel.ordersTab.workingRows
            #expect(working.count >= 2)
            let order1Id = working[0].orderId
            let account = try #require(user.store.shownAccount)

            user.store.setSelection(.order(id: order1Id))
            await user.press(.space)
            try #require(await user.waits {
                self.peek(user).viewModel.target == .workingOrder(id: order1Id, symbol: working[0].underlyingSymbol)
            })

            let modifySpot = try commandButtonTopLeft(id: "cmd-modify", in: user)
            try await sendMouseMoved(to: modifySpot, in: user)

            let tBeforeCancel = user.clock.now
            try await user.broker.cancelOrder(id: order1Id, in: account)
            await user.broker.stepTick()
            try #require(await user.waits {
                self.peek(user).viewModel.target != .workingOrder(id: order1Id, symbol: working[0].underlyingSymbol)
                    && !self.bar(user).needsLayout
            })
            let tAfterCancel = user.clock.now

            advanceToJustBeforeGuardEnd(from: tBeforeCancel, in: user)
            try await pressAndReleaseAtRestingSpot(modifySpot, in: user)
            #expect(user.draft == nil && user.store.overlays.confirmationAlert == nil,
                    "Button sliding under resting pointer after broker cancellation must be guarded at 0.59s")

            advancePastGuardEnd(from: tAfterCancel, in: user)
            try await pressAndReleaseAtRestingSpot(modifySpot, in: user)
            #expect(await user.waits { user.draft != nil || user.store.overlays.confirmationAlert != nil },
                    "Button after broker cancellation must act past 0.61s")
            await user.press(.escape)
        }
    }

    // MARK: - Point 1B: Arrows, deletion, another row chosen; Close/Reduce/Buy/Sell/Add Stop; quotes & title changes never arm

    @Test("Point 1B: arrows, deletion, external row change guard Close…, Reduce…, Buy…, Sell…, More (Add Stop…); quotes and same-button title changes never arm")
    func arrowsDeletionQuotesAndTitleChangesAcrossKinds() async throws {
        // 1. Stock positions (Close Position…, Reduce…, More/Add Stop…) + quote/P&L immunity + option position
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            try #require(await user.waits { self.peek(user).viewModel.target == .stockPosition(id: "NVDA", symbol: "NVDA") })

            // Rest pointer on Close Position…; press Down arrow -> AAPL comes under resting pointer.
            let closeSpot = try commandButtonTopLeft(id: "cmd-close", in: user)
            try await sendMouseMoved(to: closeSpot, in: user)
            let tBeforeArrow = user.clock.now
            await user.press(.down)
            try #require(await user.waits {
                self.peek(user).viewModel.target == .stockPosition(id: "AAPL", symbol: "AAPL") && !self.bar(user).needsLayout
            })
            let tAfterArrow = user.clock.now

            advanceToJustBeforeGuardEnd(from: tBeforeArrow, in: user)
            try await pressAndReleaseAtRestingSpot(closeSpot, in: user)
            #expect(!user.store.isOrderReviewOpen && user.draft == nil, "Close Position… must not act at 0.59s after Down arrow")

            advancePastGuardEnd(from: tAfterArrow, in: user)
            try await pressAndReleaseAtRestingSpot(closeSpot, in: user)
            #expect(await user.waits { user.store.isOrderReviewOpen }, "Close Position… must act after 0.61s")
            await user.press(.escape)
            #expect(await user.waits { !user.store.isOrderReviewOpen })

            // Reduce… mid-press arrow change does nothing; quote/P&L tick NEVER arms Reduce…!
            let reduceSpot = try commandButtonTopLeft(id: "cmd-reduce", in: user)
            try await sendMouseMoved(to: reduceSpot, in: user)
            try await pressAndReleaseAtRestingSpot(reduceSpot, in: user) {
                await user.press(.up)
                try #require(await user.waits { self.peek(user).viewModel.target == .stockPosition(id: "NVDA", symbol: "NVDA") })
            }
            #expect(user.draft == nil, "Holding Reduce… across Up arrow must open no order ticket")

            user.clock.advance(by: .milliseconds(650))
            await user.settle()
            let reduceSpotNvda = try commandButtonTopLeft(id: "cmd-reduce", in: user)
            try await sendMouseMoved(to: reduceSpotNvda, in: user)
            // Quote & P&L update for NVDA must NEVER arm the guard!
            let nvdaContract = try #require(user.store.knownContract(forSymbol: "NVDA"))
            let basePx = user.store.quote(for: nvdaContract)?.last ?? 185.0
            user.broker.publishForTests([
                .quoteUpdated(contractId: nvdaContract.id, quote: Quote(
                    symbol: "NVDA", last: basePx + 2.50, bid: basePx + 2.49, ask: basePx + 2.51,
                    previousClose: 180.0, lastTradeTimestamp: user.clock.now
                ))
            ])
            await user.store.flushBrokerEvents(cycles: 3)
            await user.settle()
            try await pressAndReleaseAtRestingSpot(reduceSpotNvda, in: user)
            #expect(await user.waits { user.draft != nil }, "New quote/P&L for the same position must never arm the guard")
            await user.press(.escape)
            #expect(await user.waits { user.draft == nil })

            // Another row chosen while pointer rests on More (⋯ leading to Add Stop…): guarded within 0.6s!
            let moreSpot = try moreButtonTopLeft(in: user)
            try await sendMouseMoved(to: moreSpot, in: user)
            let tBeforeOtherRow = user.clock.now
            user.store.setSelection(.position(id: "MSFT"))
            try #require(await user.waits {
                self.peek(user).viewModel.target == .stockPosition(id: "MSFT", symbol: "MSFT") && !self.bar(user).needsLayout
            })
            let tAfterOtherRow = user.clock.now
            advanceToJustBeforeGuardEnd(from: tBeforeOtherRow, in: user)
            try await pressAndReleaseAtRestingSpot(moreSpot, in: user)
            #expect(!user.store.overlays.isPeekMoreMenuOpen, "More (Add Stop…) must not open at 0.59s after another row was chosen under resting pointer")
            advancePastGuardEnd(from: tAfterOtherRow, in: user)
            try await pressAndReleaseAtRestingSpot(moreSpot, in: user)
            #expect(await user.waits { user.store.overlays.isPeekMoreMenuOpen }, "More must open after 0.61s")
            #expect(peek(user).viewModel.commandBar.moreItems.contains { $0.id == "more-stop" })
            await user.press(.escape)
            #expect(await user.waits { !user.store.overlays.isPeekMoreMenuOpen })

            // Option position (Buy to Close… / Sell to Close…): switching onto option position under resting pointer guards cmd-close.
            let optPos = try #require(user.store.effectivePositions.first { $0.contract.kind == .option })
            user.store.setSelection(.position(id: optPos.id))
            try #require(await user.waits {
                self.peek(user).viewModel.target == .optionPosition(id: optPos.id, underlyingSymbol: optPos.contract.symbol)
                    && !self.bar(user).needsLayout
            })
            let optCloseSpot = try commandButtonTopLeft(id: "cmd-close", in: user)
            user.store.setSelection(.position(id: "NVDA"))
            try #require(await user.waits {
                self.peek(user).viewModel.target == .stockPosition(id: "NVDA", symbol: "NVDA") && !self.bar(user).needsLayout
            })
            user.clock.advance(by: .milliseconds(650))
            await user.settle()
            try await sendMouseMoved(to: optCloseSpot, in: user)
            let tBeforeBackToOpt = user.clock.now
            user.store.setSelection(.position(id: optPos.id))
            try #require(await user.waits {
                self.peek(user).viewModel.target == .optionPosition(id: optPos.id, underlyingSymbol: optPos.contract.symbol)
                    && !self.bar(user).needsLayout
            })
            let tAfterBackToOpt = user.clock.now
            advanceToJustBeforeGuardEnd(from: tBeforeBackToOpt, in: user)
            try await pressAndReleaseAtRestingSpot(optCloseSpot, in: user)
            #expect(!user.store.isOrderReviewOpen && user.draft == nil, "Option position Close… must be guarded at 0.59s")
            advancePastGuardEnd(from: tAfterBackToOpt, in: user)
            try await pressAndReleaseAtRestingSpot(optCloseSpot, in: user)
            #expect(await user.waits { user.store.isOrderReviewOpen || user.draft != nil }, "Option position Close… must act after 0.61s")
            await user.press(.escape)
            await user.press(.escape)
        }

        // 2. Trade Watchlist symbols (Buy…, Sell…), News tab, arrow keys, and Delete key deletion!
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("2", .command)
            try await user.click(.row("NVDA", in: ListPaneView.self))
            await user.press(.space)
            try #require(await user.waits { self.peek(user).viewModel.kind == .symbol })
            // Switch Peek to the News tab to cover the News preview view too.
            user.store.selectPeekTab(.news)
            try #require(await user.waits { self.peek(user).viewModel.isNewsVisible })

            let firstSym = try #require(peek(user).viewModel.target.primarySymbol)
            let buySpot = try commandButtonTopLeft(id: "cmd-buy", in: user)
            try await sendMouseMoved(to: buySpot, in: user)

            let tBeforeDown = user.clock.now
            await user.press(.down)
            try #require(await user.waits {
                self.peek(user).viewModel.target.primarySymbol != firstSym && !self.bar(user).needsLayout
            })
            let secondSym = try #require(peek(user).viewModel.target.primarySymbol)
            let tAfterDown = user.clock.now

            advanceToJustBeforeGuardEnd(from: tBeforeDown, in: user)
            try await pressAndReleaseAtRestingSpot(buySpot, in: user)
            #expect(user.draft == nil, "Buy… on News tab must be guarded at 0.59s after Down arrow")

            advancePastGuardEnd(from: tAfterDown, in: user)
            try await pressAndReleaseAtRestingSpot(buySpot, in: user)
            #expect(await user.waits { user.draft?.contract.symbol == secondSym && user.draft?.side == .buy })
            await user.press(.escape)
            #expect(await user.waits { user.draft == nil })

            // Sell… under arrow walk on News tab:
            let sellSpot = try commandButtonTopLeft(id: "cmd-sell", in: user)
            try await sendMouseMoved(to: sellSpot, in: user)
            let tBeforeSellWalk = user.clock.now
            await user.press(.down)
            try #require(await user.waits {
                self.peek(user).viewModel.target.primarySymbol != secondSym && !self.bar(user).needsLayout
            })
            let thirdSym = try #require(peek(user).viewModel.target.primarySymbol)
            let tAfterSellWalk = user.clock.now

            advanceToJustBeforeGuardEnd(from: tBeforeSellWalk, in: user)
            try await pressAndReleaseAtRestingSpot(sellSpot, in: user)
            #expect(user.draft == nil, "Sell… must be guarded at 0.59s after Down arrow")

            advancePastGuardEnd(from: tAfterSellWalk, in: user)
            try await pressAndReleaseAtRestingSpot(sellSpot, in: user)
            #expect(await user.waits { user.draft?.contract.symbol == thirdSym && user.draft?.side == .sell })
            await user.press(.escape)
        }

        // 2b. Deletion via Delete key on Notifications page under resting pointer!
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("n", [.command, .shift])
            try #require(await user.waits { user.store.listedNotificationEntries.count >= 2 })
            let n1 = user.store.listedNotificationEntries[0]
            let n2 = user.store.listedNotificationEntries[1]
            user.store.setSelection(.notification(id: n1.id))
            await user.press(.space)
            try #require(await user.waits {
                if case .notification(let id, _) = self.peek(user).viewModel.target { return id == n1.id && !self.bar(user).needsLayout }
                return false
            })

            let readSpot = try commandButtonTopLeft(id: "cmd-read", in: user)
            try await sendMouseMoved(to: readSpot, in: user)
            let wasN2Unread = n2.item.isUnread

            let tBeforeDel = user.clock.now
            await user.press(.delete)
            try #require(await user.waits {
                if case .notification(let id, _) = self.peek(user).viewModel.target { return id == n2.id && !self.bar(user).needsLayout }
                return false
            })
            let tAfterDel = user.clock.now

            // If cmd-read stayed at readSpot (or another button slid under readSpot), clicking at 0.59s must do nothing!
            advanceToJustBeforeGuardEnd(from: tBeforeDel, in: user)
            try await pressAndReleaseAtRestingSpot(readSpot, in: user)
            #expect(user.store.listedNotificationEntries.first(where: { $0.id == n2.id })?.item.isUnread == wasN2Unread,
                    "Button under resting pointer after Delete key must be guarded at 0.59s")
            #expect(user.draft == nil)

            advancePastGuardEnd(from: tAfterDel, in: user)
            let n2ReadSpot = try commandButtonTopLeft(id: "cmd-read", in: user)
            try await pressAndReleaseAtRestingSpot(n2ReadSpot, in: user)
            #expect(await user.waits {
                user.store.listedNotificationEntries.first(where: { $0.id == n2.id })?.item.isUnread == !wasN2Unread
            }, "Mark as Read must act after 0.61s following notification deletion")
        }

        // 3. Option contract in Option Chain (Buy…, Sell…) under arrow-key walk
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("2", .command)
            try await user.click(.row("TSLA", in: ListPaneView.self))
            await user.press("o", .command)
            #expect(await user.nowSees(.kind(OptionChainTableView.self)))
            let chain = user.controller.tradePageViewController.optionChainViewController
            try #require(await user.waits { chain.viewModel.chain != nil })
            await user.press(.down)
            await user.press(.space)
            try #require(await user.waits { self.peek(user).viewModel.kind == .optionContract })

            let firstTarget = peek(user).viewModel.target
            let buySpot = try commandButtonTopLeft(id: "cmd-buy", in: user)
            try await sendMouseMoved(to: buySpot, in: user)
            let tBefore = user.clock.now
            await user.press(.down)
            try #require(await user.waits { self.peek(user).viewModel.target != firstTarget && !self.bar(user).needsLayout })
            let tAfter = user.clock.now

            advanceToJustBeforeGuardEnd(from: tBefore, in: user)
            try await pressAndReleaseAtRestingSpot(buySpot, in: user)
            #expect(user.draft == nil, "Option contract Buy… must be guarded at 0.59s after Down arrow")

            advancePastGuardEnd(from: tAfter, in: user)
            try await pressAndReleaseAtRestingSpot(buySpot, in: user)
            #expect(await user.waits { user.draft != nil }, "Option contract Buy… must act after 0.61s")
            await user.press(.escape)
        }

        // 4. Alert preview: same-button title change (Pause <-> Resume) NEVER arms; external deletion DOES arm!
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let rules = user.store.alertEngineState.rules
            try #require(rules.count >= 2)
            let rule1 = rules[0]
            let rule2 = rules[1]
            user.store.setSelection(.alert(id: rule1.id))
            user.store.openPeek()
            try #require(await user.waits {
                self.peek(user).viewModel.target == .alert(id: rule1.id, symbol: rule1.subject.underlyingSymbol)
                    && !self.bar(user).needsLayout
            })

            // Same alert changes button title (Pause -> Resume) without target changing -> must NOT arm!
            let toggleSpot = try commandButtonTopLeft(id: "cmd-alert-toggle", in: user)
            try await sendMouseMoved(to: toggleSpot, in: user)
            let wasEnabled = rule1.isEnabled
            await user.store.performAlertRowCommand(.setOn(!wasEnabled), onAlert: rule1.id)
            try #require(await user.waits {
                user.store.alertEngineState.rules.first(where: { $0.id == rule1.id })?.isEnabled == !wasEnabled
                    && !self.bar(user).needsLayout
            })
            // Click immediately (0.0s!) -> must act and toggle it right back!
            let toggleSpotAfterTitle = try commandButtonTopLeft(id: "cmd-alert-toggle", in: user)
            try await pressAndReleaseAtRestingSpot(toggleSpotAfterTitle, in: user)
            #expect(await user.waits {
                user.store.alertEngineState.rules.first(where: { $0.id == rule1.id })?.isEnabled == wasEnabled
            }, "Title change of the same button for the same alert must never arm the guard")

            // External deletion of Alert 1 moves Alert 2 under resting pointer on Delete -> guarded at 0.59s!
            let deleteSpot = try commandButtonTopLeft(id: "cmd-alert-delete", in: user)
            try await sendMouseMoved(to: deleteSpot, in: user)
            let tBeforeDel = user.clock.now
            await user.store.performAlertRowCommand(.delete, onAlert: rule1.id)
            user.store.setSelection(.alert(id: rule2.id))
            try #require(await user.waits {
                self.peek(user).viewModel.target == .alert(id: rule2.id, symbol: rule2.subject.underlyingSymbol)
                    && !self.bar(user).needsLayout
            })
            let tAfterDel = user.clock.now

            advanceToJustBeforeGuardEnd(from: tBeforeDel, in: user)
            try await pressAndReleaseAtRestingSpot(deleteSpot, in: user)
            #expect(user.store.alertEngineState.rules.contains { $0.id == rule2.id }, "Alert Delete must be guarded at 0.59s after deletion changed target")

            advancePastGuardEnd(from: tAfterDel, in: user)
            try await pressAndReleaseAtRestingSpot(deleteSpot, in: user)
            #expect(await user.waits { !user.store.alertEngineState.rules.contains { $0.id == rule2.id } }, "Alert Delete must act after 0.61s")
        }
    }

    // MARK: - Point 2: Self change by click on bar or moving pointer onto bar afterwards (no waiting) + pull off and back

    @Test("Point 2: click on button bar or moving pointer onto bar afterwards needs no waiting; pull off cancels and pull back restores")
    func selfChangeNoWaitingAndPullOffAndBack() async throws {
        // 1. Moving pointer onto bar afterwards (after clicking another row / arrow / fill while pointer was elsewhere): NO waiting!
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.click("Orders 4")
            let tv = user.controller.portfolioPageViewController.tableView
            let working = tv.portfolioViewModel.ordersTab.workingRows
            #expect(working.count >= 2)
            let ord0 = working[0]
            let ord1 = working[1]

            try await user.click(.row(ord0.underlyingSymbol, in: PortfolioTableView.self))
            await user.press(.space)
            try #require(await user.waits {
                self.peek(user).viewModel.target == .workingOrder(id: ord0.orderId, symbol: ord0.underlyingSymbol)
            })

            // Pointer is on the Portfolio table (NOT on PeekCommandBarView). Choose ord1 by clicking its row, left of the preview
            // that lies over the right part of the page (A225).
            try await user.click(.row(ord1.underlyingSymbol, in: PortfolioTableView.self).part(0.15, 0.5))
            try #require(await user.waits {
                self.peek(user).viewModel.target == .workingOrder(id: ord1.orderId, symbol: ord1.underlyingSymbol)
                    && !self.bar(user).needsLayout
            })
            // Move pointer ONTO Cancel Order… immediately (0.0s wait!) and click -> must act immediately!
            let cancelSpot = try commandButtonTopLeft(id: "cmd-cancel", in: user)
            try await user.click(.at(cancelSpot.x, cancelSpot.y))
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)), "Moving pointer onto bar after choosing another row must need no waiting")
            #expect(user.store.overlays.confirmationAlert?.kind == .cancelSingleOrder(orderId: ord1.orderId))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelConfirmationAlertView.self)))

            // Also: Down arrow while pointer is outside the command bar, then moving pointer onto the bar -> NO waiting!
            try await user.hover(over: .at(200, 300))
            await user.press(.up)
            try #require(await user.waits {
                self.peek(user).viewModel.target == .workingOrder(id: ord0.orderId, symbol: ord0.underlyingSymbol)
                    && !self.bar(user).needsLayout
            })
            let cancelSpot0 = try commandButtonTopLeft(id: "cmd-cancel", in: user)
            try await user.click(.at(cancelSpot0.x, cancelSpot0.y))
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)), "Moving pointer onto bar after arrow key elsewhere must need no waiting")
            #expect(user.store.overlays.confirmationAlert?.kind == .cancelSingleOrder(orderId: ord0.orderId))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelConfirmationAlertView.self)))

            // Pull off and back on a command button (Cancel Order…): pull away cancels, pull back acts!
            try await user.holdMouse(on: .at(cancelSpot0.x, cancelSpot0.y))
            await user.settle()
            #expect(user.store.overlays.confirmationAlert == nil, "Command button must not act on mouseDown")
            await user.dragPointer(by: CGVector(dx: 0, dy: -80), steps: 3)
            await user.letGo()
            #expect(user.store.overlays.confirmationAlert == nil, "Pulling off button and letting go must do nothing")

            try await user.holdMouse(on: .at(cancelSpot0.x, cancelSpot0.y))
            await user.dragPointer(by: CGVector(dx: 0, dy: -80), steps: 3)
            await user.dragPointer(by: CGVector(dx: 0, dy: 80), steps: 3)
            await user.letGo()
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)), "Pulling off and back onto button must act on release")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelConfirmationAlertView.self)))
        }

        // 2. Click ON the button bar changes what is shown (Alert: Pause -> Resume, Show Symbol -> Symbol bar): NO waiting!
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let rule = try #require(user.store.alertEngineState.rules.first { $0.subject.underlyingSymbol != nil })
            let sym = try #require(rule.subject.underlyingSymbol)
            user.store.setSelection(.alert(id: rule.id))
            user.store.openPeek()
            try #require(await user.waits {
                self.peek(user).viewModel.target == .alert(id: rule.id, symbol: sym) && !self.bar(user).needsLayout
            })

            // Click Pause -> becomes Resume -> click immediately with 0s wait -> toggles back!
            let wasOn = rule.isEnabled
            let toggleSpot = try commandButtonTopLeft(id: "cmd-alert-toggle", in: user)
            try await user.click(.at(toggleSpot.x, toggleSpot.y))
            try #require(await user.waits {
                user.store.alertEngineState.rules.first(where: { $0.id == rule.id })?.isEnabled == !wasOn
            })
            let toggleSpot2 = try commandButtonTopLeft(id: "cmd-alert-toggle", in: user)
            try await pressAndReleaseAtRestingSpot(toggleSpot2, in: user)
            #expect(await user.waits {
                user.store.alertEngineState.rules.first(where: { $0.id == rule.id })?.isEnabled == wasOn
            }, "Clicking Pause/Resume on bar must allow immediate next click with no waiting")

            // Click Show Symbol on bar -> preview switches to Symbol (Buy…/Sell…/Alert…/Options) -> click immediately with 0s wait!
            let showSymSpot = try commandButtonTopLeft(id: "cmd-alert-symbol", in: user)
            try await user.click(.at(showSymSpot.x, showSymSpot.y))
            try #require(await user.waits {
                self.peek(user).viewModel.target == .symbol(sym) && !self.bar(user).needsLayout
            })
            let buySpot = try commandButtonTopLeft(id: "cmd-buy", in: user)
            try await pressAndReleaseAtRestingSpot(buySpot, in: user)
            #expect(await user.waits { user.draft?.contract.symbol == sym && user.draft?.side == .buy }, "Switching preview via Show Symbol on bar must allow immediate click with no waiting")
            await user.press(.escape)
        }
    }

    // MARK: - Point 3: Bar gets another layout for the SAME thing (button comes/goes so another slides under pointer)

    @Test("Point 3: button comes/goes or becomes enabled for the same thing — button sliding under pointer is guarded 0.59s, acts 0.61s, mid-press ignored")
    func barLayoutChangeForSameThingGuardsSlidingButton() async throws {
        // 1. Button removed so the next button slides under the resting pointer (same stock position NVDA)
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            try #require(await user.waits {
                self.peek(user).viewModel.target == .stockPosition(id: "NVDA", symbol: "NVDA") && !self.bar(user).needsLayout
            })
            let cmdBar = bar(user)
            let originalBar = cmdBar.commandBar
            try #require(originalBar.buttons.map(\.id) == ["cmd-add", "cmd-reduce", "cmd-close", "cmd-options"])

            // Rest pointer on the first button ("Add…")
            let addSpot = try commandButtonTopLeft(id: "cmd-add", in: user)
            let addLocal = cmdBar.convert(CGPoint(x: addSpot.x, y: user.window.frame.height - addSpot.y), from: nil)
            try await sendMouseMoved(to: addSpot, in: user)

            // Same target (NVDA), first button goes away so "Reduce…" slides left right under the resting pointer!
            let shortenedBar = PeekCommandBarViewModel(
                buttons: Array(originalBar.buttons.dropFirst()),
                hasMoreButton: originalBar.hasMoreButton,
                isMoreMenuOpen: false,
                moreTooltip: originalBar.moreTooltip,
                moreItems: originalBar.moreItems
            )
            let tBefore = user.clock.now
            cmdBar.commandBar = shortenedBar
            cmdBar.layoutSubtreeIfNeeded()
            let tAfter = user.clock.now

            let reduceRectAfter = try #require(cmdBar.buttonHitRects.first(where: { $0.button.id == "cmd-reduce" })?.rect)
            #expect(reduceRectAfter.contains(addLocal), "Reduce… must now sit under the former Add… resting spot")

            // Click at 0.59s -> must do nothing!
            advanceToJustBeforeGuardEnd(from: tBefore, in: user)
            try await pressAndReleaseAtRestingSpot(addSpot, in: user)
            #expect(user.draft == nil, "Reduce… that slid under resting pointer must do nothing at 0.59s")

            // Click past 0.61s -> acts and opens Reduce… ticket!
            advancePastGuardEnd(from: tAfter, in: user)
            try await pressAndReleaseAtRestingSpot(addSpot, in: user)
            #expect(await user.waits { user.draft?.contract.symbol == "NVDA" && user.draft?.side == .sell },
                    "Reduce… must act after 0.61s")
            await user.press(.escape)
            #expect(await user.waits { user.draft == nil })

            // Now a button COMES back (shortenedBar -> originalBar with cmd-add re-inserted at index 0) while pointer rests on cmd-reduce!
            try await sendMouseMoved(to: addSpot, in: user)
            cmdBar.commandBar = shortenedBar
            cmdBar.layoutSubtreeIfNeeded()
            user.clock.advance(by: .milliseconds(650))
            try #require(cmdBar.buttonHitRects.map(\.button.id) == ["cmd-reduce", "cmd-close", "cmd-options"])
            let tBeforeAddBack = user.clock.now
            cmdBar.commandBar = originalBar
            cmdBar.layoutSubtreeIfNeeded()
            let tAfterAddBack = user.clock.now
            advanceToJustBeforeGuardEnd(from: tBeforeAddBack, in: user)
            try await pressAndReleaseAtRestingSpot(addSpot, in: user)
            #expect(user.draft == nil, "Add… sliding back under resting pointer must do nothing at 0.59s")
            advancePastGuardEnd(from: tAfterAddBack, in: user)

            // Mid-press layout change for the same thing: pressing Add… while it goes away must not fire Reduce…!
            try await sendMouseMoved(to: addSpot, in: user)
            try await pressAndReleaseAtRestingSpot(addSpot, in: user) {
                cmdBar.commandBar = shortenedBar
                cmdBar.layoutSubtreeIfNeeded()
            }
            #expect(user.draft == nil, "Letting go after Add… disappeared must not fire Reduce… that slid under it")
        }

        // 2. Real-store state change for the same order: Read-Only turns off so disabled Cancel Order… becomes enabled under resting pointer!
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.click("Orders 4")
            let working = user.controller.portfolioPageViewController.tableView.portfolioViewModel.ordersTab.workingRows
            let ord0 = try #require(working.first)
            user.store.setSelection(.order(id: ord0.orderId))
            await user.broker.setReadOnly(true)
            await user.press(.space)
            try #require(await user.waits {
                self.peek(user).viewModel.target == .workingOrder(id: ord0.orderId, symbol: ord0.underlyingSymbol)
                    && self.bar(user).buttonHitRects.first(where: { $0.button.id == "cmd-cancel" })?.button.isEnabled == false
                    && !self.bar(user).needsLayout
            })

            let cancelSpot = try commandButtonTopLeft(id: "cmd-cancel", in: user)
            try await sendMouseMoved(to: cancelSpot, in: user)

            // Read-Only turns off: Cancel Order… becomes enabled right under the resting pointer!
            let tBeforeEnable = user.clock.now
            await user.broker.setReadOnly(false)
            try #require(await user.waits {
                self.bar(user).buttonHitRects.first(where: { $0.button.id == "cmd-cancel" })?.button.isEnabled == true
                    && !self.bar(user).needsLayout
            })
            let tAfterEnable = user.clock.now

            advanceToJustBeforeGuardEnd(from: tBeforeEnable, in: user)
            try await pressAndReleaseAtRestingSpot(cancelSpot, in: user)
            #expect(user.store.overlays.confirmationAlert == nil, "Button becoming enabled under resting pointer must be guarded at 0.59s")

            advancePastGuardEnd(from: tAfterEnable, in: user)
            try await pressAndReleaseAtRestingSpot(cancelSpot, in: user)
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)), "Newly enabled Cancel Order… must act after 0.61s")
            await user.press(.escape)
        }
    }

    // MARK: - Point 4: Floating preview activating click while another app is in front vs one click when main window has keyboard

    @Test("Point 4: floating Peek refuses activating click while another app is in front, and stays one click while main window has keyboard")
    func floatingPreviewFirstClickAppInactiveVsMainWindowKey() async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        store.selectPortfolioTab(.orders)
        let orderId = try #require(store.liveOpenOrders.first?.id)
        store.setSelection(.order(id: orderId))
        store.openPeek()
        await store.settlePeek()

        GlassStage.prepare()
        let prevStageActive = GlassStage.isActive
        defer { GlassStage.isActive = prevStageActive }

        let peekCtrl = PeekContainerController(store: store, theme: .default)
        let cardSize = CGSize(width: PeekContainerController.dockedWidth, height: peekCtrl.preferredPanelHeight)
        peekCtrl.view.frame = CGRect(origin: .zero, size: cardSize)
        peekCtrl.view.layoutSubtreeIfNeeded()
        let host = FloatingPeekHostWindow(size: cardSize)
        defer { host.finish() }

        let panel = peekCtrl.ensureFloatingPanel(inHostWindow: nil)
        panel.setContentSize(cardSize)
        #expect(!panel.canBecomeKey && !panel.canBecomeMain)
        let panelRoot = try #require(panel.contentView)
        peekCtrl.cardView.removeFromSuperview()
        panelRoot.addSubview(peekCtrl.cardView)
        peekCtrl.cardView.frame = CGRect(origin: .zero, size: cardSize)
        host.attachChildOffscreen(panel)
        defer {
            host.detachChildOffscreen(panel)
            peekCtrl.cardView.removeFromSuperview()
            peekCtrl.view.addSubview(peekCtrl.cardView)
        }
        panelRoot.layoutSubtreeIfNeeded()
        peekCtrl.commandBarView.layoutSubtreeIfNeeded()

        let cmdBar = peekCtrl.commandBarView
        let cancelEntry = try #require(cmdBar.buttonHitRects.first { $0.button.id == "cmd-cancel" })
        let cancelInPanel = cmdBar.convert(CGPoint(x: cancelEntry.rect.midX, y: cancelEntry.rect.midY), to: nil)
        let hit = try #require(panelRoot.hitTest(cancelInPanel))

        let down = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: cancelInPanel, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        ))
        let up = try #require(NSEvent.mouseEvent(
            with: .leftMouseUp, location: cancelInPanel, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
            context: nil, eventNumber: 2, clickCount: 1, pressure: 0
        ))

        // Part A: Another application is in front (`NSApp.isActive == false`, host not key).
        GlassStage.isActive = false
        host.pretendsKey = false
        peekCtrl.theme = KeelTheme(isWindowInactive: true)
        #expect(!NSApp.isActive)
        #expect(!cmdBar.acceptsFirstMouse(for: down), "Floating PeekCommandBarView must return acceptsFirstMouse == false while another app is in front")
        for body in cmdBar.commandBodies.values {
            #expect(!body.contentView.acceptsFirstMouse(for: down), "Floating glass command button must not accept first mouse while another app is in front")
        }
        #expect(!hit.acceptsFirstMouse(for: down), "Hit target over Cancel Order… must not accept first mouse while another app is in front")

        panel.sendEvent(down)
        panel.sendEvent(up)
        for _ in 0..<5 { await Task.yield() }
        #expect(store.overlays.confirmationAlert == nil, "Activating click on floating preview while another app is in front must set off no button")

        // Part B: Even when app is active, if another window (e.g. Settings) has the keyboard (host is NOT key), still refuses first click.
        GlassStage.isActive = true
        host.pretendsKey = false
        peekCtrl.theme = KeelTheme(isWindowInactive: true)
        #expect(!cmdBar.acceptsFirstMouse(for: down), "Floating PeekCommandBarView must refuse first click while another Keel window has keyboard")
        panel.sendEvent(down)
        panel.sendEvent(up)
        for _ in 0..<5 { await Task.yield() }
        #expect(store.overlays.confirmationAlert == nil)

        // Part C: Keel is active AND main window has the keyboard -> stays ONE CLICK!
        GlassStage.isActive = true
        host.pretendsKey = true
        peekCtrl.theme = KeelTheme(isWindowInactive: false)
        #expect(NSApp.isActive && panel.parent?.isKeyWindow == true)
        #expect(cmdBar.acceptsFirstMouse(for: down), "Floating PeekCommandBarView must accept first mouse while main window has keyboard")
        #expect(hit.acceptsFirstMouse(for: down), "Hit target over Cancel Order… must accept first mouse while main window has keyboard")

        panel.sendEvent(down)
        panel.sendEvent(up)
        var opened = false
        for _ in 0..<30 {
            if store.overlays.confirmationAlert?.kind == .cancelSingleOrder(orderId: orderId) {
                opened = true
                break
            }
            await Task.yield()
        }
        #expect(opened, "Working in floating preview while main window has keyboard must act in ONE click")

        await store.shutdown()
    }

    // MARK: - Point 5: More menu opened for one thing while the thing changes

    @Test("Point 5: More menu closes when previewed position or notification changes, and never runs commands on the new thing; quotes keep it open")
    func moreMenuWhenTargetChangesAndOnQuotes() async throws {
        // 1. Stock position: open More on MSFT (has Add Stop…), then change preview to AAPL -> More closes and never opens Add Stop… for AAPL!
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.click(.row("MSFT", in: PortfolioTableView.self))
            await user.press(.space)
            try #require(await user.waits {
                self.peek(user).viewModel.target == .stockPosition(id: "MSFT", symbol: "MSFT") && !self.bar(user).needsLayout
            })

            let moreSpot = try moreButtonTopLeft(in: user)
            try await user.click(.at(moreSpot.x, moreSpot.y))
            try #require(await user.waits { self.peek(user).moreMenuView != nil && user.store.overlays.isPeekMoreMenuOpen })
            #expect(peek(user).viewModel.commandBar.moreItems.contains { $0.id == "more-stop" })

            // Quote for MSFT keeps More open!
            let msftContract = try #require(user.store.knownContract(forSymbol: "MSFT"))
            let basePx = user.store.quote(for: msftContract)?.last ?? 420.0
            user.broker.publishForTests([
                .quoteUpdated(contractId: msftContract.id, quote: Quote(
                    symbol: "MSFT", last: basePx + 1.0, bid: basePx + 0.99, ask: basePx + 1.01,
                    previousClose: basePx, lastTradeTimestamp: user.clock.now
                ))
            ])
            await user.store.flushBrokerEvents(cycles: 3)
            await user.settle()
            #expect(peek(user).moreMenuView != nil && user.store.overlays.isPeekMoreMenuOpen, "Quote for the same position must keep More menu open")

            // Now the previewed position changes (MSFT closes / disappears -> selection moves to another position)!
            let menuBeforeSwap = try #require(peek(user).moreMenuView)
            user.store.setSelection(.position(id: "AAPL"))
            try #require(await user.waits {
                self.peek(user).viewModel.target == .stockPosition(id: "AAPL", symbol: "AAPL")
            })
            #expect(peek(user).moreMenuView == nil && !user.store.overlays.isPeekMoreMenuOpen,
                    "More menu opened for MSFT must close when preview changes to AAPL")
            // Even a stale callback on the old menu instance must NEVER open Add Stop… for AAPL!
            menuBeforeSwap.onSelectItem?("more-stop")
            await user.settle()
            #expect(user.draft == nil, "Stale More menu item from MSFT must never act on AAPL")

            // Reopen More on AAPL, verify Add Stop… works for AAPL normally!
            user.clock.advance(by: .milliseconds(650))
            let aaplMoreSpot = try moreButtonTopLeft(in: user)
            try await user.click(.at(aaplMoreSpot.x, aaplMoreSpot.y))
            try #require(await user.waits { self.peek(user).moreMenuView != nil })
            let addStopItem = try #require(peek(user).viewModel.commandBar.moreItems.first { $0.id == "more-stop" })
            try await user.click(.named(addStopItem.title, in: KeelMenuView.self))
            #expect(await user.waits { user.draft?.contract.symbol == "AAPL" || user.store.overlays.popover != nil },
                    "More menu item for current position must act normally")
            await user.press(.escape)
        }

        // 2. Notification: open More on notification 1, walk Down to notification 2 -> More closes and never deletes notification 2!
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            await user.press("n", [.command, .shift])
            try #require(await user.waits { user.store.listedNotificationEntries.count >= 2 })
            let n1 = user.store.listedNotificationEntries[0]
            let n2 = user.store.listedNotificationEntries[1]
            user.store.setSelection(.notification(id: n1.id))
            await user.press(.space)
            try #require(await user.waits { self.peek(user).viewModel.kind == .notification && self.bar(user).commandBar.hasMoreButton })

            let moreSpot = try moreButtonTopLeft(in: user)
            try await user.click(.at(moreSpot.x, moreSpot.y))
            try #require(await user.waits { self.peek(user).moreMenuView != nil && user.store.overlays.isPeekMoreMenuOpen })

            let oldMenu = try #require(peek(user).moreMenuView)
            await user.press(.down)
            try #require(await user.waits {
                if case .notification(let id, _) = self.peek(user).viewModel.target { return id == n2.id }
                return false
            })
            #expect(peek(user).moreMenuView == nil && !user.store.overlays.isPeekMoreMenuOpen,
                    "More menu opened for notification 1 must close when preview moves to notification 2")
            oldMenu.onSelectItem?("more-delete")
            await user.settle()
            #expect(user.store.listedNotificationEntries.contains { $0.id == n2.id },
                    "More menu from notification 1 must never delete notification 2")
        }
    }

    // MARK: - Matrix: Gallery, Floating (dragged off), English & Chinese, Keyboard & VoiceOver unchanged

    @Test("Matrix: docked/floating/gallery, English and Simplified Chinese, and keyboard/VoiceOver stay unguarded",
          arguments: [AppLanguageChoice.english, AppLanguageChoice.simplifiedChinese])
    func matrixGalleryFloatingLanguagesKeyboardAndVoiceOver(language: AppLanguageChoice) async throws {
        var settings = KeelSettings()
        settings.language = language
        try await AppUser.opensKeel(settings: settings) { user in
            user.marketMoves = false
            // 1. Portfolio Gallery beside Peek
            user.store.setDisplayMode(.gallery, for: .portfolio)
            await user.settle()
            user.store.setSelection(.position(id: "NVDA"))
            await user.press(.space)
            try #require(await user.waits {
                self.peek(user).viewModel.target == .stockPosition(id: "NVDA", symbol: "NVDA") && !self.bar(user).needsLayout
            })
            let expectedCloseTitle = language == .english
                ? "Close Position\u{2026}"
                : "\u{5E73}\u{4ED3}\u{2026}" // Close Position…
            #expect(bar(user).buttonHitRects.contains { $0.button.id == "cmd-close" && $0.button.title == expectedCloseTitle })

            let galleryCloseSpot = try commandButtonTopLeft(id: "cmd-close", in: user)
            try await sendMouseMoved(to: galleryCloseSpot, in: user)
            let tBeforeGal = user.clock.now
            await user.press(.right)
            try #require(await user.waits {
                self.peek(user).viewModel.target != .stockPosition(id: "NVDA", symbol: "NVDA") && !self.bar(user).needsLayout
            })
            let tAfterGal = user.clock.now

            advanceToJustBeforeGuardEnd(from: tBeforeGal, in: user)
            try await pressAndReleaseAtRestingSpot(galleryCloseSpot, in: user)
            #expect(!user.store.isOrderReviewOpen && user.draft == nil, "Beside gallery (\(language)): Close… must be guarded at 0.59s")

            // VoiceOver press acts immediately EVEN while pointer guard is active (VoiceOver stays as it is)!
            let voClose = try #require(
                (bar(user).accessibilityChildren() ?? [])
                    .compactMap { $0 as? NSAccessibilityElement }
                    .first { $0.accessibilityRole() == .button && $0.accessibilityLabel() == expectedCloseTitle }
            )
            #expect(voClose.accessibilityPerformPress())
            #expect(await user.waits { user.store.isOrderReviewOpen }, "VoiceOver press must stay unguarded (\(language))")
            await user.press(.escape)
            #expect(await user.waits { !user.store.isOrderReviewOpen })

            advancePastGuardEnd(from: tAfterGal, in: user)
            try await pressAndReleaseAtRestingSpot(galleryCloseSpot, in: user)
            #expect(await user.waits { user.store.isOrderReviewOpen }, "Beside gallery (\(language)): Close… must act after 0.61s")
            await user.press(.escape)
            #expect(await user.waits { !user.store.isOrderReviewOpen })

            // 2. Dragged-off floating preview in AppUser + keyboard shortcut stays unguarded!
            let titleSpot = Spot.at(peek(user).view.frame.minX + 180, peek(user).view.frame.minY + 20)
            try await user.drag(titleSpot, by: CGVector(dx: -240, dy: 80))
            try #require(await user.waits { user.store.overlays.isPeekFloating })

            let floatAddSpot = try commandButtonTopLeft(id: "cmd-add", in: user)
            try await sendMouseMoved(to: floatAddSpot, in: user)
            let targetBeforeFloatWalk = peek(user).viewModel.target
            let tBeforeFloat = user.clock.now
            await user.press(.left)
            try #require(await user.waits { self.peek(user).viewModel.target != targetBeforeFloatWalk && !self.bar(user).needsLayout })
            let tAfterFloat = user.clock.now

            advanceToJustBeforeGuardEnd(from: tBeforeFloat, in: user)
            try await pressAndReleaseAtRestingSpot(floatAddSpot, in: user)
            #expect(user.draft == nil, "Floating preview (\(language)): Add… must be guarded at 0.59s")

            // Keyboard 'b' acts immediately even while pointer guard is active!
            await user.press("b")
            #expect(await user.waits { user.draft != nil }, "Keyboard 'b' in preview must stay unguarded (\(language))")
            await user.press(.escape)
            #expect(await user.waits { user.draft == nil })

            advancePastGuardEnd(from: tAfterFloat, in: user)
            try await pressAndReleaseAtRestingSpot(floatAddSpot, in: user)
            #expect(await user.waits { user.draft != nil }, "Floating preview (\(language)): Add… must act after 0.61s")
            await user.press(.escape)
        }
    }

    // MARK: - Quote Instruction Cost Benchmark (Resting Pointer on Preview)

    @Test("Performance: instructions per quote for preview with resting pointer")
    func instructionsPerQuoteWithRestingPointer() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            await user.press(.space)
            try #require(await user.waits {
                self.peek(user).viewModel.target == .stockPosition(id: "NVDA", symbol: "NVDA") && !self.bar(user).needsLayout
            })
            let closeSpot = try commandButtonTopLeft(id: "cmd-close", in: user)
            try await sendMouseMoved(to: closeSpot, in: user)
            user.window.contentView?.layoutSubtreeIfNeeded()
            user.window.contentView?.displayIfNeeded()

            let nvda = try #require(user.store.knownContract(forSymbol: "NVDA"))
            let basePx = user.store.quote(for: nvda)?.last ?? 185.0

            // Warmup 10 quotes
            for i in 1...10 {
                let px = basePx + Double(i) * 0.01
                user.broker.publishForTests([
                    .quoteUpdated(contractId: nvda.id, quote: Quote(
                        symbol: "NVDA", last: px, bid: px - 0.01, ask: px + 0.01,
                        previousClose: 180.0, lastTradeTimestamp: user.clock.now
                    ))
                ])
                await user.store.flushBrokerEvents(cycles: 2)
                peek(user).syncFromStore()
                user.window.contentView?.layoutSubtreeIfNeeded()
                user.window.contentView?.displayIfNeeded()
            }

            let quoteCount = 120
            var perQuoteRuns: [Double] = []
            for round in 0..<5 {
                let i0 = Self.currentProcessInstructions()
                for i in 1...quoteCount {
                    let px = basePx + Double(round * quoteCount + i) * 0.01
                    user.broker.publishForTests([
                        .quoteUpdated(contractId: nvda.id, quote: Quote(
                            symbol: "NVDA", last: px, bid: px - 0.01, ask: px + 0.01,
                            previousClose: 180.0, lastTradeTimestamp: user.clock.now
                        ))
                    ])
                    await user.store.flushBrokerEvents(cycles: 2)
                    peek(user).syncFromStore()
                    user.window.contentView?.layoutSubtreeIfNeeded()
                    user.window.contentView?.displayIfNeeded()
                }
                let i1 = Self.currentProcessInstructions()
                perQuoteRuns.append(Double(i1 - i0) / Double(quoteCount))
            }
            let sorted = perQuoteRuns.sorted()
            let median = sorted[sorted.count / 2]
            print(String(format: "A172_QUOTE_INSTR median_per_quote=%.0f runs=%@", median, sorted.map { String(format: "%.0f", $0) }.joined(separator: ",")))
            #expect(median > 0)
        }
    }
}

/// Off-screen host window for testing real `PeekFloatingPanel` child attachment without ordering any window onto screen (Rule 15).
@MainActor
private final class FloatingPeekHostWindow: NSWindow {
    var pretendsKey = true

    init(size: NSSize) {
        GlassStage.prepare()
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        alphaValue = 0
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
        setOffscreenVisible(true)
    }

    func finish() {
        setOffscreenVisible(false)
        contentView = nil
    }

    func attachChildOffscreen(_ panel: PeekFloatingPanel) {
        panel.alphaValue = 0
        panel.ignoresMouseEvents = true
        setOffscreenVisible(false)
        addChildWindow(panel, ordered: .above)
        Self.setWindowVisible(panel, true)
        setOffscreenVisible(true)
    }

    func detachChildOffscreen(_ panel: PeekFloatingPanel) {
        panel.parent?.removeChildWindow(panel)
        Self.setWindowVisible(panel, false)
    }

    private func setOffscreenVisible(_ visible: Bool) {
        Self.setWindowVisible(self, visible)
    }

    private static func setWindowVisible(_ window: NSWindow, _ visible: Bool) {
        let sel = NSSelectorFromString("_setVisible:")
        guard let method = class_getInstanceMethod(NSWindow.self, sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(method_getImplementation(method), to: Fn.self)(window, sel, visible)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override var isKeyWindow: Bool { pretendsKey && GlassStage.isActive }
    override var isMainWindow: Bool { pretendsKey && GlassStage.isActive }
    override var isVisible: Bool { true }

    override func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {}
    override func makeKeyAndOrderFront(_ sender: Any?) {}
    override func orderFront(_ sender: Any?) {}
    override func orderFrontRegardless() {}
}
