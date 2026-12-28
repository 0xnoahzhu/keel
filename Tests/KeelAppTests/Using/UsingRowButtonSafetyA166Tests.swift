import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport
@testable import KeelUI

/// A166: "A Button of a Row Belongs to Its Row" — comprehensive real-window tests covering Parts 1 to 3
/// across Positions, Orders, Filled, and Cancelled tabs.
@Suite("Using the app: A166 row button safety", .serialized)
@MainActor
struct UsingRowButtonSafetyA166Tests {
    private func table(_ user: AppUser) -> PortfolioTableView {
        user.controller.portfolioPageViewController.tableView
    }

    private func pointInWindow(from table: PortfolioCanvasNSTableView, point: CGPoint, user: AppUser) -> CGPoint {
        let win = table.convert(point, to: nil)
        return CGPoint(x: win.x, y: user.window.frame.height - win.y)
    }

    private func rectInWindow(from table: PortfolioCanvasNSTableView, rect: CGRect, user: AppUser) -> CGRect {
        let win = table.convert(rect, to: nil)
        return CGRect(x: win.minX, y: user.window.frame.height - win.maxY, width: win.width, height: win.height)
    }

    private func findOverlayBody(
        in overlay: PortfolioRowActionsOverlayView,
        table: PortfolioCanvasNSTableView,
        row: Int,
        matching predicate: (String) -> Bool
    ) -> KeelGlassBody? {
        let rowRect = table.rect(ofRow: row)
        return overlay.bodiesById.first(where: { key, body in
            let frameInTable = table.convert(body.bounds, from: body)
            return predicate(key) && rowRect.intersects(frameInTable)
        })?.value
    }

    /// Sends a raw mouseDown and mouseUp directly at a top-left window point without moving the pointer first.
    private func pressAndReleaseAtCurrentSpot(
        _ topLeft: CGPoint,
        in user: AppUser,
        clicks: Int = 1,
        between: (@MainActor () async throws -> Void)? = nil
    ) async throws {
        let appKitPt = CGPoint(x: topLeft.x, y: user.window.frame.height - topLeft.y)
        let content = try #require(user.window.contentView)
        let hit = content.hitTest(appKitPt) ?? content
        let down = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: appKitPt,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: user.window.windowNumber,
            context: nil,
            eventNumber: 10,
            clickCount: clicks,
            pressure: 1
        ))
        hit.mouseDown(with: down)
        await user.settle()
        if let between { try await between() }
        let up = try #require(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: appKitPt,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: user.window.windowNumber,
            context: nil,
            eventNumber: 11,
            clickCount: clicks,
            pressure: 0
        ))
        hit.mouseUp(with: up)
        await user.settle()
    }

    private func drawnWorkingOrderIds(_ tv: PortfolioTableView) -> [String] {
        tv.portfolioViewModel.ordersTab.workingRows.map(\.orderId)
    }

    private func drawnPositionRowIds(_ tv: PortfolioTableView) -> [String] {
        tv.portfolioViewModel.positionsTab.rows.map(\.id)
    }

    private func drawnCancelledOrderIds(_ tv: PortfolioTableView) -> [String] {
        tv.portfolioViewModel.cancelledTab.rows.map(\.orderId)
    }

    private func waitForDrawnWorkingOrderIds(
        _ expected: [String],
        tv: PortfolioTableView,
        in user: AppUser,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let arrived = await user.waits {
            tv.portfolioViewModel.activeTab == .orders && !tv.needsLayout && self.drawnWorkingOrderIds(tv) == expected
        }
        try #require(arrived, "Drawn working order rows did not reach \(expected) (got \(drawnWorkingOrderIds(tv)))", sourceLocation: sourceLocation)
    }

    @discardableResult
    private func fillWorkingOrder(_ order: Order, in user: AppUser, sourceLocation: SourceLocation = #_sourceLocation) async throws -> Date {
        let tv = table(user)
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
        var filledAt = user.clock.now
        for _ in 0..<6 {
            filledAt = user.clock.now
            await user.broker.stepTick()
            await user.store.flushBrokerEvents(cycles: 3)
            if !user.store.liveOpenOrders.contains(where: { $0.id == order.id && $0.status.isWorking }) {
                break
            }
        }
        let filled = await user.waits {
            let goneFromStore = !user.store.liveOpenOrders.contains { $0.id == order.id && $0.status.isWorking }
            let goneFromDrawnOrders = tv.portfolioViewModel.activeTab != .orders
                || !tv.portfolioViewModel.ordersTab.workingRows.contains { $0.orderId == order.id }
            let goneFromDrawnPositions = tv.portfolioViewModel.activeTab != .positions
                || !tv.portfolioViewModel.positionsTab.rows.contains { $0.orderId == order.id }
            return goneFromStore && goneFromDrawnOrders && goneFromDrawnPositions && !tv.needsLayout
        }
        try #require(filled, "Filled order \(order.id) did not leave drawn rows", sourceLocation: sourceLocation)
        await user.broker.setPriceOverride(nil, for: order.contract)
        return filledAt
    }

    private func cancelWorkingOrderCompletely(_ orderId: String, in user: AppUser, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let tv = table(user)
        let account = try #require(user.store.shownAccount)
        try await user.broker.cancelOrder(id: orderId, in: account)
        await user.broker.stepTick()
        let gone = await user.waits {
            let goneFromStore = !user.store.liveOpenOrders.contains { $0.id == orderId && $0.status.isWorking }
            let goneFromDrawnOrders = tv.portfolioViewModel.activeTab != .orders
                || !tv.portfolioViewModel.ordersTab.workingRows.contains { $0.orderId == orderId }
            let goneFromDrawnPositions = tv.portfolioViewModel.activeTab != .positions
                || !tv.portfolioViewModel.positionsTab.rows.contains { $0.orderId == orderId }
            return goneFromStore && goneFromDrawnOrders && goneFromDrawnPositions && !tv.needsLayout
        }
        try #require(gone, "Cancelled order \(orderId) did not leave drawn rows", sourceLocation: sourceLocation)
    }

    // MARK: - Part 1: Acts on mouseUp, pull away and back

    @Test("Part 1: row controls act on mouseUp, not mouseDown; pulling away cancels and pulling back restores")
    func actsOnMouseUpPullAwayAndBackAcrossTabs() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let tv = table(user)
            user.store.setSelection(nil)
            await user.settle()

            // 1. Positions tab: Add… button
            let nvdaRow = Spot.row("NVDA", in: PortfolioTableView.self)
            try await user.hover(over: nvdaRow)
            let addBody = try #require(findOverlayBody(in: tv.positionsTableView.rowActionsOverlay, table: tv.positionsTableView, row: 0) { $0.contains("pf-add-") })
            let addSpot = Spot.at(user.place(of: addBody).midX, user.place(of: addBody).midY)

            // Hold mouseDown -> must NOT open Order Window yet.
            try await user.holdMouse(on: addSpot)
            await user.settle()
            #expect(user.draft == nil && !user.sees(.kind(OrderFormView.self)), "Add… must not act on mouseDown")

            // Pull away and release -> nothing happens (no draft, no selection change).
            await user.dragPointer(by: CGVector(dx: -120, dy: 0), steps: 4)
            await user.letGo()
            #expect(user.draft == nil && !user.sees(.kind(OrderFormView.self)))
            #expect(user.store.selection == nil, "Releasing away from a control must not select a row")

            // Hold again, pull away, then pull back onto Add… and release -> acts once!
            try await user.hover(over: nvdaRow)
            let addBody2 = try #require(findOverlayBody(in: tv.positionsTableView.rowActionsOverlay, table: tv.positionsTableView, row: 0) { $0.contains("pf-add-") })
            let addSpot2 = Spot.at(user.place(of: addBody2).midX, user.place(of: addBody2).midY)
            try await user.holdMouse(on: addSpot2)
            await user.settle()
            #expect(user.draft == nil)
            await user.dragPointer(by: CGVector(dx: -120, dy: 0), steps: 4)
            await user.dragPointer(by: CGVector(dx: 120, dy: 0), steps: 4)
            await user.letGo()
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderFormView.self)))

            // Second click of a double click on a control must NOT act on the row (no Trade navigation).
            try await user.hover(over: nvdaRow)
            let addBody3 = try #require(findOverlayBody(in: tv.positionsTableView.rowActionsOverlay, table: tv.positionsTableView, row: 0) { $0.contains("pf-add-") })
            let addPt3 = CGPoint(x: user.place(of: addBody3).midX, y: user.place(of: addBody3).midY)
            try await pressAndReleaseAtCurrentSpot(addPt3, in: user, clicks: 2)
            #expect(user.store.navigation.page == .portfolio, "Second click of double-click on a control must not navigate to Trade")
            if user.sees(.kind(OrderFormView.self)) {
                await user.press(.escape)
                #expect(await user.nowMisses(.kind(OrderFormView.self)))
            }

            // Positions working-order chip acts on mouseUp only
            let posTV = tv.positionsTableView
            if let chipRowIdx = tv.portfolioViewModel.positionsTab.rows.firstIndex(where: { $0.kind == .position && $0.workingOrderChipText != nil }) {
                let chipControls = posTV.rect(ofRow: chipRowIdx)
                // Click near the chip beside the symbol name by finding the chip through hovering column 0
                let rowSym = tv.portfolioViewModel.positionsTab.rows[chipRowIdx].underlyingSymbol
                var chipPt: CGPoint?
                let symW = posTV.tableColumns.first?.width ?? 160
                for dx in stride(from: CGFloat(44), to: symW - 6, by: 6) {
                    let probe = pointInWindow(from: posTV, point: CGPoint(x: chipControls.minX + dx, y: chipControls.midY), user: user)
                    try await user.hover(over: .at(probe.x, probe.y))
                    if let tip = posTV.toolTip, tip.localizedCaseInsensitiveContains("order") || tip.localizedCaseInsensitiveContains("working") {
                        chipPt = probe
                        break
                    }
                }
                if let chipPt {
                    try await user.holdMouse(on: .at(chipPt.x, chipPt.y))
                    await user.settle()
                    #expect(tv.portfolioViewModel.activeTab == .positions, "Working-order chip must not jump on mouseDown")
                    await user.dragPointer(by: CGVector(dx: 0, dy: 40), steps: 3)
                    await user.letGo()
                    #expect(tv.portfolioViewModel.activeTab == .positions, "Pulling away from order chip must do nothing")
                    try await user.click(.at(chipPt.x, chipPt.y))
                    #expect(tv.portfolioViewModel.activeTab == .orders)
                    #expect(tv.portfolioViewModel.ordersTab.symbolFilter == rowSym)
                    user.store.setPortfolioOrderSymbolFilter(nil)
                    user.store.selectPortfolioTab(.positions)
                    await user.settle()
                    // Switching tabs under the pointer legitimately starts the 0.6s post-move guard; let it expire before testing Orders buttons.
                    user.clock.advance(by: .milliseconds(650))
                }
            }

            // 2. Orders tab: Cancel button acts on mouseUp only; pull away cancels nothing
            try await user.click("Orders 4")
            let ordersTV = tv.ordersTableView
            try await user.hover(over: .row("AMD", in: PortfolioTableView.self))
            let amdIdx = try #require(tv.portfolioViewModel.ordersTab.workingRows.firstIndex { $0.underlyingSymbol == "AMD" })
            let captionOff = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
            let canBody = try #require(findOverlayBody(in: ordersTV.rowActionsOverlay, table: ordersTV, row: amdIdx + captionOff) { $0.contains("can") })
            let canSpot = Spot.at(user.place(of: canBody).midX, user.place(of: canBody).midY)

            try await user.holdMouse(on: canSpot)
            await user.settle()
            #expect(user.store.overlays.confirmationAlert == nil, "Cancel must not ask on mouseDown")
            await user.dragPointer(by: CGVector(dx: -150, dy: 0), steps: 4)
            await user.letGo()
            #expect(user.store.overlays.confirmationAlert == nil)

            try await user.hover(over: .row("AMD", in: PortfolioTableView.self))
            let canBody2 = try #require(findOverlayBody(in: ordersTV.rowActionsOverlay, table: ordersTV, row: amdIdx + captionOff) { $0.contains("can") })
            let canSpot2 = Spot.at(user.place(of: canBody2).midX, user.place(of: canBody2).midY)
            try await user.holdMouse(on: canSpot2)
            await user.dragPointer(by: CGVector(dx: -100, dy: 0), steps: 3)
            await user.dragPointer(by: CGVector(dx: 100, dy: 0), steps: 3)
            await user.letGo()
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelConfirmationAlertView.self)))

            // 3. Filled tab: Replay This Moment button and time link act on mouseUp only
            try await user.click("Filled 3")
            let filledTV = tv.filledTableView
            let fillRowRect = filledTV.rect(ofRow: 1)
            let fillRowCenter = pointInWindow(from: filledTV, point: CGPoint(x: fillRowRect.midX, y: fillRowRect.midY), user: user)
            try await user.hover(over: .at(fillRowCenter.x, fillRowCenter.y))
            let repBody = try #require(findOverlayBody(in: filledTV.rowActionsOverlay, table: filledTV, row: 1) { $0.contains("replay") })
            let repSpot = Spot.at(user.place(of: repBody).midX, user.place(of: repBody).midY)
            try await user.holdMouse(on: repSpot)
            await user.settle()
            #expect(!user.store.replayEngine.isReplaying, "Filled Replay button must not act on mouseDown")
            await user.dragPointer(by: CGVector(dx: -140, dy: 0), steps: 3)
            await user.letGo()
            #expect(!user.store.replayEngine.isReplaying)

            // Time link in Filled row also acts on mouseUp only
            let timeCol = filledTV.rect(ofColumn: 0).intersection(fillRowRect)
            let timeSpot = Spot.at(
                pointInWindow(from: filledTV, point: CGPoint(x: timeCol.midX, y: timeCol.midY), user: user).x,
                pointInWindow(from: filledTV, point: CGPoint(x: timeCol.midX, y: timeCol.midY), user: user).y
            )
            try await user.holdMouse(on: timeSpot)
            await user.settle()
            #expect(!user.store.replayEngine.isReplaying, "Filled time link must not act on mouseDown")
            await user.dragPointer(by: CGVector(dx: 180, dy: 0), steps: 3)
            await user.letGo()
            #expect(!user.store.replayEngine.isReplaying)

            // 4. Cancelled tab: Replay This Moment button and time link act on mouseUp only
            try await user.click("Cancelled 2")
            let canTV = tv.cancelledTableView
            let canRowRect = canTV.rect(ofRow: 0)
            let canCenter = pointInWindow(from: canTV, point: CGPoint(x: canRowRect.midX, y: canRowRect.midY), user: user)
            try await user.hover(over: .at(canCenter.x, canCenter.y))
            let canRepBody = try #require(findOverlayBody(in: canTV.rowActionsOverlay, table: canTV, row: 0) { $0.contains("replay") })
            let canRepSpot = Spot.at(user.place(of: canRepBody).midX, user.place(of: canRepBody).midY)
            try await user.holdMouse(on: canRepSpot)
            await user.settle()
            #expect(!user.store.replayEngine.isReplaying, "Cancelled Replay button must not act on mouseDown")
            await user.dragPointer(by: CGVector(dx: -140, dy: 0), steps: 3)
            await user.letGo()
            #expect(!user.store.replayEngine.isReplaying)

            let canTimeCol = canTV.rect(ofColumn: 0).intersection(canRowRect)
            let canTimeWin = pointInWindow(from: canTV, point: CGPoint(x: canTimeCol.midX, y: canTimeCol.midY), user: user)
            try await user.holdMouse(on: .at(canTimeWin.x, canTimeWin.y))
            await user.settle()
            #expect(!user.store.replayEngine.isReplaying, "Cancelled time link must not act on mouseDown")
            await user.dragPointer(by: CGVector(dx: 180, dy: 0), steps: 3)
            await user.letGo()
            #expect(!user.store.replayEngine.isReplaying)

            // 5. Disabled button press does nothing (pendingCancel disables Cancel/Modify on Orders)
            user.store.selectPortfolioTab(.orders)
            try #require(await user.waits { tv.portfolioViewModel.activeTab == .orders && !tv.portfolioViewModel.ordersTab.workingRows.isEmpty })
            let workingOrd = try #require(tv.portfolioViewModel.ordersTab.workingRows.first)
            let acct = try #require(user.store.shownAccount)
            try await user.broker.cancelOrder(id: workingOrd.orderId, in: acct) // now pendingCancel -> disabled buttons
            let disabledArrived = await user.waits {
                tv.portfolioViewModel.ordersTab.workingRows.first(where: { $0.orderId == workingOrd.orderId })
                    .map { $0.actions.count >= 2 && !$0.actions[1].isEnabled } ?? false
            }
            try #require(disabledArrived, "Pending-cancel order must draw disabled Cancel before pressing it")
            let capOff = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
            let row0R = ordersTV.rect(ofRow: capOff)
            let row0Win = pointInWindow(from: ordersTV, point: CGPoint(x: row0R.midX, y: row0R.midY), user: user)
            try await user.hover(over: .at(row0Win.x, row0Win.y))
            if let disabledCan = findOverlayBody(in: ordersTV.rowActionsOverlay, table: ordersTV, row: capOff, matching: { $0.contains("can") }) {
                let dPt = CGPoint(x: user.place(of: disabledCan).midX, y: user.place(of: disabledCan).midY)
                try await user.click(.at(dPt.x, dPt.y))
                #expect(user.store.overlays.confirmationAlert == nil, "Disabled Cancel button must do nothing")
            }
        }
    }

    // MARK: - Part 3: Fill between pressing and letting go

    @Test("Part 3: order fills between press and release — letting go cancels nothing")
    func fillBetweenPressAndReleaseCancelsNothing() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.click("Orders 4")
            let tv = table(user)
            let ordersTV = tv.ordersTableView
            let working = tv.portfolioViewModel.ordersTab.workingRows
            #expect(working.count >= 2)
            let firstOrderId = working[0].orderId
            let secondOrderId = working[1].orderId
            let firstOrder = try #require(user.store.liveOpenOrders.first { $0.id == firstOrderId })
            let captionOff = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0

            try await user.hover(over: .row(working[0].underlyingSymbol, in: PortfolioTableView.self))
            let canBody = try #require(findOverlayBody(in: ordersTV.rowActionsOverlay, table: ordersTV, row: captionOff) { $0.contains("can") })
            let canSpot = Spot.at(user.place(of: canBody).midX, user.place(of: canBody).midY)

            try await user.holdMouse(on: canSpot)
            await user.settle()
            #expect(user.store.overlays.confirmationAlert == nil)

            // First order fills while mouse button is held down; second order slides into row 0.
            let expectedAfterFill = Array(working.dropFirst().map(\.orderId))
            try await fillWorkingOrder(firstOrder, in: user)
            try await waitForDrawnWorkingOrderIds(expectedAfterFill, tv: tv, in: user)
            #expect(tv.portfolioViewModel.ordersTab.workingRows.first?.orderId == secondOrderId)

            await user.letGo()
            #expect(user.store.overlays.confirmationAlert == nil, "Letting go after fill must not open Cancel for the order that moved in")
            #expect(user.store.liveOpenOrders.contains { $0.id == secondOrderId && $0.status.isWorking })
        }
    }

    // MARK: - Part 3: Chosen row coming under pointer + 0.59s vs 0.61s guard

    @Test("Part 3: chosen row's buttons moving under pointer are guarded at 0.59s and accepted at 0.61s")
    func chosenRowComingUnderPointerAnd059vs061Guard() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await user.click("Orders 4")
            let tv = table(user)
            let ordersTV = tv.ordersTableView
            let working = tv.portfolioViewModel.ordersTab.workingRows
            #expect(working.count >= 3)
            let firstOrderId = working[0].orderId
            let secondOrderId = working[1].orderId
            let thirdOrderId = working[2].orderId
            let firstOrder = try #require(user.store.liveOpenOrders.first { $0.id == firstOrderId })
            let captionOff = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0

            // Select the SECOND row so its buttons are always drawn.
            user.store.setSelection(.order(id: secondOrderId))
            await user.settle()

            // Rest pointer on the FIRST row's Cancel button spot.
            let row0Rect = ordersTV.rect(ofRow: captionOff)
            let row0Center = pointInWindow(from: ordersTV, point: CGPoint(x: row0Rect.midX, y: row0Rect.midY), user: user)
            try await user.hover(over: .at(row0Center.x, row0Center.y))
            let canBody0 = try #require(findOverlayBody(in: ordersTV.rowActionsOverlay, table: ordersTV, row: captionOff) { $0.contains("can") })
            let restingPt = CGPoint(x: user.place(of: canBody0).midX, y: user.place(of: canBody0).midY)
            try await user.hover(over: .at(restingPt.x, restingPt.y))

            // First order fills: the chosen second row moves up into row 0 right under the resting pointer!
            let expectedAfterFirst = Array(working.dropFirst().map(\.orderId))
            let changeStart = try await fillWorkingOrder(firstOrder, in: user)
            try await waitForDrawnWorkingOrderIds(expectedAfterFirst, tv: tv, in: user)
            let changeDrawnAt = user.clock.now
            #expect(tv.portfolioViewModel.ordersTab.workingRows.first?.orderId == secondOrderId)
            #expect(tv.hoveredRowKey == nil, "Row that moved under resting pointer must not be hovered")

            // Advance to exact 0.59s after the move (accounting for any refreshInterval advance during settle/waits).
            let elapsedAtSettle = user.clock.now.timeIntervalSince(changeStart)
            #expect(elapsedAtSettle < 0.59)
            let to590ms = max(0, Int(((0.59 - elapsedAtSettle) * 1000).rounded(.down)))
            user.clock.advance(by: .milliseconds(to590ms))
            let movedSlightly = CGPoint(x: restingPt.x + 2, y: restingPt.y)
            try await user.hover(over: .at(movedSlightly.x, movedSlightly.y))
            try await user.holdMouse(on: .at(movedSlightly.x, movedSlightly.y))
            // Even if let go later after 0.61s, a press started inside the 0.6s window does nothing!
            let to620AfterDrawn = max(50, Int(((changeDrawnAt.addingTimeInterval(0.62).timeIntervalSince(user.clock.now)) * 1000).rounded(.up)))
            user.clock.advance(by: .milliseconds(to620AfterDrawn))
            await user.letGo()
            #expect(user.store.overlays.confirmationAlert == nil, "Press started at 0.59s must do nothing even if released after 0.61s")

            // Now past 0.61s, a fresh press and release on the chosen row's Cancel button works!
            let canBodyChosen = try #require(findOverlayBody(in: ordersTV.rowActionsOverlay, table: ordersTV, row: captionOff) { $0.contains("can") })
            let chosenPt = CGPoint(x: user.place(of: canBodyChosen).midX, y: user.place(of: canBodyChosen).midY)
            try await user.click(.at(chosenPt.x, chosenPt.y))
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)))
            #expect(user.store.overlays.confirmationAlert?.kind == .cancelSingleOrder(orderId: secondOrderId))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelConfirmationAlertView.self)))

            // New price tick and hand move to another row must NOT start the 0.6s guard!
            await user.marketMovesOnce()
            let canBodyAfterPrice = try #require(findOverlayBody(in: ordersTV.rowActionsOverlay, table: ordersTV, row: captionOff) { $0.contains("can") })
            try await user.click(.at(user.place(of: canBodyAfterPrice).midX, user.place(of: canBodyAfterPrice).midY))
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)), "New price must not guard row buttons")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelConfirmationAlertView.self)))

            // A change ELSEWHERE (row below) must NOT block the row staying under the pointer!
            let thirdOrder = try #require(user.store.liveOpenOrders.first { $0.id == thirdOrderId })
            let expectedAfterThird = drawnWorkingOrderIds(tv).filter { $0 != thirdOrderId }
            try await user.hover(over: .at(chosenPt.x, chosenPt.y))
            try await fillWorkingOrder(thirdOrder, in: user)
            try await waitForDrawnWorkingOrderIds(expectedAfterThird, tv: tv, in: user)
            // Immediately (0.0s after row below filled), clicking the staying row's Cancel must work!
            let canBodyStillThere = try #require(findOverlayBody(in: ordersTV.rowActionsOverlay, table: ordersTV, row: captionOff) { $0.contains("can") })
            try await user.click(.at(user.place(of: canBodyStillThere).midX, user.place(of: canBodyStillThere).midY))
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)), "Change elsewhere must not block a row that stayed where it is")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelConfirmationAlertView.self)))

            // Repeated self-change (via atomic snapshot without quote delay) resets exact 0.59s / 0.61s guard!
            let account = try #require(user.store.shownAccount)
            let shownWorking = tv.portfolioViewModel.ordersTab.workingRows
            if shownWorking.count >= 2 {
                let topRowId = shownWorking[0].orderId
                let nextRowId = shownWorking[1].orderId
                let withoutTop = user.store.liveOpenOrders.filter { $0.status.isWorking && $0.id != topRowId }
                user.store.setSelection(.order(id: nextRowId))
                await user.settle()
                let r0 = ordersTV.rect(ofRow: captionOff)
                try await user.hover(over: .at(
                    pointInWindow(from: ordersTV, point: CGPoint(x: r0.midX, y: r0.midY), user: user).x,
                    pointInWindow(from: ordersTV, point: CGPoint(x: r0.midX, y: r0.midY), user: user).y
                ))
                let c0 = try #require(findOverlayBody(in: ordersTV.rowActionsOverlay, table: ordersTV, row: captionOff) { $0.contains("can") })
                let p0 = CGPoint(x: user.place(of: c0).midX, y: user.place(of: c0).midY)
                try await user.hover(over: .at(p0.x, p0.y))
                // Remove displayed row 0 atomically -> nextRowId moves into row 0 at tSnap
                let expectedAfterSnap = Array(shownWorking.dropFirst().map(\.orderId))
                let tSnap = user.clock.now
                await user.broker.say([.ordersSnapshot(accountId: account, open: withoutTop, completed: user.store.liveCompletedOrders)])
                try await waitForDrawnWorkingOrderIds(expectedAfterSnap, tv: tv, in: user)
                let tSnapDrawn = user.clock.now
                #expect(tv.portfolioViewModel.ordersTab.workingRows.first?.orderId == nextRowId)
                let snapElapsed = user.clock.now.timeIntervalSince(tSnap)
                #expect(snapElapsed < 0.59)
                let to590 = max(0, Int(((0.59 - snapElapsed) * 1000).rounded(.down)))
                user.clock.advance(by: .milliseconds(to590))
                #expect(tv.isControlPressGuarded, "Guard must still be active at 0.59s after move")
                try await pressAndReleaseAtCurrentSpot(CGPoint(x: p0.x + 2, y: p0.y), in: user)
                #expect(user.store.overlays.confirmationAlert == nil, "Exact 0.59s after move must reject click")
                let to610AfterDrawn = max(25, Int(((tSnapDrawn.addingTimeInterval(0.615).timeIntervalSince(user.clock.now)) * 1000).rounded(.up)))
                user.clock.advance(by: .milliseconds(to610AfterDrawn)) // >= 0.61s total after drawn move
                #expect(!tv.isControlPressGuarded, "Guard must expire by 0.61s after move")
                let c1 = try #require(findOverlayBody(in: ordersTV.rowActionsOverlay, table: ordersTV, row: captionOff) { $0.contains("can") })
                try await user.click(.at(user.place(of: c1).midX, user.place(of: c1).midY))
                #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)), "Exact 0.61s after move must accept click")
                #expect(user.store.overlays.confirmationAlert?.kind == .cancelSingleOrder(orderId: nextRowId))
                await user.press(.escape)
            }
        }
    }

    // MARK: - Part 2: Not drawn cannot be pressed or tipped

    @Test("Part 2: undrawn buttons cannot be pressed or produce button tooltips (draft, lone order, Orders, done, rejected, Filled, Cancelled)")
    func undrawnButtonsCannotBePressedOrTipped() async throws {
        try await AppUser.opensKeel(width: 1800, height: 900) { user in
            user.marketMoves = false
            let tv = table(user)

            // 1. Draft row in Positions (parked draft in inline edit mode): do NOT hover or select it
            let msft = try #require(user.store.effectivePositions.first { $0.contract.symbol == "MSFT" })
            user.store.setPortfolioInlineEditMode(true)
            let draft = OrderDraft(
                contract: msft.contract,
                side: .buy,
                orderType: "LMT",
                quantity: 15,
                limitPrice: 410.0,
                tif: .day
            )
            user.store.parkOrderDraft(draft, key: msft.contract.id)
            // Also place a lone working order on AMZN (not held in positions)
            let amzn = try #require(user.store.equityOrIndexContract(forSymbol: "AMZN"))
            let loneOrder = try await user.store.placeOrder(BrokerOrderRequest(contract: amzn, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 180))
            try #require(await user.waits {
                let rows = tv.portfolioViewModel.positionsTab.rows
                return rows.contains { $0.kind == .draft } && rows.contains { $0.kind == .loneWorkingOrder && $0.orderId == loneOrder.id }
            }, "Draft and lone working order rows must be drawn in Positions")

            let draftRowIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.kind == .draft })
            user.store.setSelection(nil)
            await user.settle()
            #expect(tv.hoveredRowKey == nil)
            let posTV = tv.positionsTableView
            let draftRect = posTV.rect(ofRow: draftRowIdx)
            let draftRight = min(draftRect.maxX, posTV.visibleRect.maxX)
            // Click near visible right edge where Discard would be if drawn
            let draftBtnPt = pointInWindow(from: posTV, point: CGPoint(x: draftRight - 24, y: draftRect.midY), user: user)
            try await pressAndReleaseAtCurrentSpot(draftBtnPt, in: user)
            #expect(user.store.parkedOrderDraftsByKey.count == 1, "Undrawn Discard button on draft row must not act")
            #expect(user.draft == nil, "Undrawn Resume button on draft row must not act")

            // 2. Lone working order row in Positions (AMZN working order with no held position): not hovered, not selected
            let loneIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex(where: { $0.kind == .loneWorkingOrder }))
            user.store.setSelection(nil)
            await user.settle()
            let loneRect = posTV.rect(ofRow: loneIdx)
            let loneRight = min(loneRect.maxX, posTV.visibleRect.maxX)
            let loneCancelPt = pointInWindow(from: posTV, point: CGPoint(x: loneRight - 24, y: loneRect.midY), user: user)
            try await pressAndReleaseAtCurrentSpot(loneCancelPt, in: user)
            #expect(user.store.overlays.confirmationAlert == nil, "Undrawn Cancel on lone working order must not act")
            #expect(user.store.overlays.popover == nil, "Undrawn Modify on lone working order must not act")
            if user.store.overlays.confirmationAlert != nil { await user.press(.escape) }

            // 3. Orders tab: working row, done fill row, and done rejected row (not hovered, not selected)
            let account = try #require(user.store.shownAccount)
            let rejected = try Order(
                id: "ord-rej-a166",
                orderId: 99_501,
                permId: 909_501,
                clientId: 0,
                accountId: account,
                contract: try .stock("AAPL", conId: 265_598, name: "Apple Inc."),
                side: .buy,
                orderType: "LMT",
                totalQuantity: 100,
                limitPrice: 10,
                tif: .day,
                status: .inactive,
                rejectReason: "Insufficient buying power"
            )
            let completed = CompletedOrder(order: rejected, completedAt: user.clock.now, outcome: .rejected, statusText: "Insufficient buying power")
            await user.broker.say([.ordersSnapshot(accountId: account, open: user.store.liveOpenOrders, completed: user.store.liveCompletedOrders + [completed])])
            user.store.selectPortfolioTab(.orders)
            user.store.setSelection(nil)
            try #require(await user.waits {
                tv.portfolioViewModel.activeTab == .orders
                    && tv.portfolioViewModel.ordersTab.doneTodayRows.contains { $0.entityId == rejected.id && $0.isRejected }
            }, "Rejected order row must be drawn in Orders before checking undrawn Clear")
            let ordersTV = tv.ordersTableView
            #expect(tv.hoveredRowKey == nil)

            // Working row chart button (rightmost) while unhovered & unselected:
            // (a) hovering over an unhovered row when pointer is resting (not hovered) must not show "Show on chart" tooltip,
            // and pressing where chart button would be must NOT navigate to Trade!
            let captionOff = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
            let workRowRect = ordersTV.rect(ofRow: captionOff)
            let chartPt = pointInWindow(from: ordersTV, point: CGPoint(x: workRowRect.maxX - 18, y: workRowRect.midY), user: user)
            try await pressAndReleaseAtCurrentSpot(chartPt, in: user)
            #expect(user.store.navigation.page == .portfolio, "Undrawn chart button on Orders must not act")

            // Rejected row Clear button while unhovered & unselected
            let rejectedCountBefore = tv.portfolioViewModel.ordersTab.doneTodayRows.filter(\.isRejected).count
            #expect(rejectedCountBefore >= 1)
            let doneStartRow = captionOff + tv.portfolioViewModel.ordersTab.workingRows.count + 1
            if let rejOffset = tv.portfolioViewModel.ordersTab.doneTodayRows.firstIndex(where: \.isRejected) {
                let rejRect = ordersTV.rect(ofRow: doneStartRow + rejOffset)
                let clearPt = pointInWindow(from: ordersTV, point: CGPoint(x: rejRect.maxX - 20, y: rejRect.midY), user: user)
                try await pressAndReleaseAtCurrentSpot(clearPt, in: user)
                #expect(tv.portfolioViewModel.ordersTab.doneTodayRows.filter(\.isRejected).count == rejectedCountBefore, "Undrawn Clear must not act")
            }

            // Done fill row Replay icon while unhovered & unselected
            if let fillOffset = tv.portfolioViewModel.ordersTab.doneTodayRows.firstIndex(where: { !$0.isRejected && $0.happenedAt != nil }) {
                let fillRect = ordersTV.rect(ofRow: doneStartRow + fillOffset)
                let repPt = pointInWindow(from: ordersTV, point: CGPoint(x: fillRect.maxX - 18, y: fillRect.midY), user: user)
                try await pressAndReleaseAtCurrentSpot(repPt, in: user)
                #expect(!user.store.replayEngine.isReplaying, "Undrawn Replay on Orders done row must not act")
            }

            // 4. Filled tab: Replay This Moment button while unhovered & unselected
            try await user.click("Filled 3")
            user.store.setSelection(nil)
            await user.settle()
            let filledTV = tv.filledTableView
            let fRect = filledTV.rect(ofRow: 1)
            let fRepPt = pointInWindow(from: filledTV, point: CGPoint(x: fRect.maxX - 30, y: fRect.midY), user: user)
            try await pressAndReleaseAtCurrentSpot(fRepPt, in: user)
            #expect(!user.store.replayEngine.isReplaying, "Undrawn Replay This Moment on Filled must not act")

            // 5. Cancelled tab: Replay This Moment button while unhovered & unselected
            try await user.click("Cancelled 2")
            user.store.setSelection(nil)
            await user.settle()
            let canTV = tv.cancelledTableView
            let cRect = canTV.rect(ofRow: 0)
            let cRepPt = pointInWindow(from: canTV, point: CGPoint(x: cRect.maxX - 30, y: cRect.midY), user: user)
            try await pressAndReleaseAtCurrentSpot(cRepPt, in: user)
            #expect(!user.store.replayEngine.isReplaying, "Undrawn Replay This Moment on Cancelled must not act")

            // 6. VoiceOver custom actions remain available on selected rows and execute by entity ID
            user.store.selectPortfolioTab(.positions)
            user.store.setSelection(.position(id: msft.id))
            await user.settle()
            let voActions = posTV.accessibilityCustomActions() ?? []
            #expect(voActions.contains { $0.name.localizedCaseInsensitiveContains("Add") }, "VoiceOver must keep row actions")
        }
    }

    // MARK: - Part 3: Row identity, two orders of same symbol, sorting anew, row gone

    @Test("Part 3: hoveredRowKey uses entity identity; two orders of the same symbol and re-sorting drop hover and guard presses")
    func twoOrdersOfSameSymbolAndSortingAnew() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let tv = table(user)

            // 1. hoveredRowKey on Positions must not be index-based ("positions:0")
            try await user.hover(over: .row("NVDA", in: PortfolioTableView.self))
            let posHover = try #require(tv.hoveredRowKey)
            #expect(posHover.hasPrefix("positions:") && !posHover.hasSuffix(":0"), "hoveredRowKey must use identity, not row index: \(posHover)")

            // Sorting anew on Positions changes what stands under the pointer -> drops hover and guards 0.6s
            let row1Rect = tv.positionsTableView.rect(ofRow: 1)
            let row1Pt = pointInWindow(from: tv.positionsTableView, point: CGPoint(x: row1Rect.midX, y: row1Rect.midY), user: user)
            try await user.hover(over: .at(row1Pt.x, row1Pt.y))
            let beforeSortId = tv.portfolioViewModel.positionsTab.rows[1].positionId
            // Release pointer-hold and sort by a different column so another row moves into slot 1
            user.store.setPortfolioPositionsHovered(false)
            user.store.togglePortfolioSort(column: .symbol)
            await user.settle()
            if tv.portfolioViewModel.positionsTab.rows[1].positionId == beforeSortId {
                user.store.togglePortfolioSort(column: .symbol)
            }
            try #require(await user.waits {
                tv.portfolioViewModel.positionsTab.rows.indices.contains(1)
                    && tv.portfolioViewModel.positionsTab.rows[1].positionId != beforeSortId
            }, "Re-sorted Positions row must be drawn before checking hover cleared")
            #expect(tv.hoveredRowKey == nil, "Re-sorting under resting pointer must clear hover")

            // 2. Two working orders of the SAME symbol (NVDA) on Orders tab
            let nvda = try #require(user.store.effectivePositions.first { $0.contract.symbol == "NVDA" }?.contract)
            let extraNvda = try await user.store.placeOrder(
                BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 50, limitPrice: 165)
            )
            try #require(await user.waits {
                user.store.liveOpenOrders.contains { $0.id == extraNvda.id && $0.status.isWorking }
            }, "Extra NVDA order must be live before switching to Orders")

            try await user.click("Orders 5")
            try #require(await user.waits {
                tv.portfolioViewModel.activeTab == .orders && self.drawnWorkingOrderIds(tv).contains(extraNvda.id)
            }, "Extra NVDA order must be drawn in Orders")
            let ordersTV = tv.ordersTableView
            let nvdaOrders = tv.portfolioViewModel.ordersTab.workingRows.enumerated().filter { $0.element.underlyingSymbol == "NVDA" }
            #expect(nvdaOrders.count >= 2)
            let firstNvdaIdx = nvdaOrders[0].offset
            let firstNvdaId = nvdaOrders[0].element.orderId
            let secondNvdaId = nvdaOrders[1].element.orderId
            let captionOff = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0

            // Hover first NVDA order's Cancel button
            let firstRect = ordersTV.rect(ofRow: firstNvdaIdx + captionOff)
            let firstMid = pointInWindow(from: ordersTV, point: CGPoint(x: firstRect.midX, y: firstRect.midY), user: user)
            try await user.hover(over: .at(firstMid.x, firstMid.y))
            let ordHover = try #require(tv.hoveredRowKey)
            #expect(ordHover.contains(firstNvdaId), "Orders hoveredRowKey must contain orderId, got \(ordHover)")

            let canBody = try #require(findOverlayBody(in: ordersTV.rowActionsOverlay, table: ordersTV, row: firstNvdaIdx + captionOff) { $0.contains("can") })
            let canPt = CGPoint(x: user.place(of: canBody).midX, y: user.place(of: canBody).midY)
            try await user.hover(over: .at(canPt.x, canPt.y))

            // Cancel first NVDA order completely via broker so the other order (including second NVDA if adjacent) shifts up
            let expectedAfterFirstNvda = drawnWorkingOrderIds(tv).filter { $0 != firstNvdaId }
            try await cancelWorkingOrderCompletely(firstNvdaId, in: user)
            try await waitForDrawnWorkingOrderIds(expectedAfterFirstNvda, tv: tv, in: user)
            #expect(tv.hoveredRowKey == nil, "After first NVDA order disappears, new row under resting pointer must not inherit hover")

            // Press and release at the resting spot -> must NOT open cancel alert for whatever shifted in (including second NVDA)!
            try await pressAndReleaseAtCurrentSpot(canPt, in: user)
            #expect(user.store.overlays.confirmationAlert == nil)
            #expect(user.store.liveOpenOrders.contains { $0.id == secondNvdaId && $0.status.isWorking })

            // 3. Positions still holds its sort order while pointer rests on it (`isOrderHeldWhilePointing`) when sorted by a live column
            user.store.selectPortfolioTab(.positions)
            user.store.togglePortfolioSort(column: .marketValue)
            await user.settle()
            try await user.hover(over: .row("NVDA", in: PortfolioTableView.self))
            #expect(tv.portfolioViewModel.positionsTab.isOrderHeldWhilePointing)
            _ = extraNvda
        }
    }

    // MARK: - Part 3: Double click over two rows + context menu while rows move

    @Test("Part 3: double click over two different rows is a single click, and context menu keeps id or does nothing when gone")
    func doubleClickOverTwoRowsAndMenuWhileRowsMove() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let tv = table(user)

            // 1. Double click over two rows on Positions: click 1 on NVDA symbol, click 2 on AAPL symbol -> single click (stays on Portfolio, does NOT open Trade)
            let posTV = tv.positionsTableView
            let r0 = posTV.rect(ofRow: 0)
            let r1 = posTV.rect(ofRow: 1)
            let pt0 = pointInWindow(from: posTV, point: CGPoint(x: r0.minX + 20, y: r0.midY), user: user)
            let pt1 = pointInWindow(from: posTV, point: CGPoint(x: r1.minX + 20, y: r1.midY), user: user)
            try await pressAndReleaseAtCurrentSpot(pt0, in: user, clicks: 1)
            try await pressAndReleaseAtCurrentSpot(pt1, in: user, clicks: 2)
            #expect(user.store.navigation.page == .portfolio, "Double-click spanning two rows on Positions must be treated as a single click")
            if user.store.navigation.page != .portfolio {
                try await user.chooses("View", "Portfolio")
            }

            // 2. Double click over two rows on Orders: click 1 on row 0, row 0 disappears, click 2 on new row 0 -> single click (does NOT open Modify popover)
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            let ordersTV = tv.ordersTableView
            let working = tv.portfolioViewModel.ordersTab.workingRows
            #expect(working.count >= 2)
            guard working.count >= 2 else { return }
            let captionOff = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
            let ord0Rect = ordersTV.rect(ofRow: captionOff)
            let ord0Pt = pointInWindow(from: ordersTV, point: CGPoint(x: ord0Rect.minX + 60, y: ord0Rect.midY), user: user)
            let firstOrderId = working[0].orderId
            let secondOrderId = working[1].orderId
            let expectedAfterOrd0 = drawnWorkingOrderIds(tv).filter { $0 != firstOrderId }
            try await pressAndReleaseAtCurrentSpot(ord0Pt, in: user, clicks: 1)
            try await cancelWorkingOrderCompletely(firstOrderId, in: user)
            try await waitForDrawnWorkingOrderIds(expectedAfterOrd0, tv: tv, in: user)
            try await pressAndReleaseAtCurrentSpot(ord0Pt, in: user, clicks: 2)
            #expect(user.store.overlays.popover == nil, "Double-click whose second click hits a different order must not open Modify")
            #expect(user.store.selection == .order(id: secondOrderId))

            // 3. Context menu while rows move: open menu on row 1, cancel row 0 above so row 1 moves to row 0 -> menu still acts on captured id!
            let remaining = tv.portfolioViewModel.ordersTab.workingRows
            #expect(remaining.count >= 2)
            let topId = remaining[0].orderId
            let targetId = remaining[1].orderId
            let targetSym = remaining[1].underlyingSymbol
            try await user.rightClick(.row(targetSym, in: PortfolioTableView.self))
            #expect(await user.nowSees(.kind(KeelMenuView.self)))

            // Row above disappears while menu is open
            let expectedAfterTop = drawnWorkingOrderIds(tv).filter { $0 != topId }
            try await cancelWorkingOrderCompletely(topId, in: user)
            try await waitForDrawnWorkingOrderIds(expectedAfterTop, tv: tv, in: user)

            try await user.click(.row("Cancel Order\u{2026}", in: KeelMenuView.self))
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)))
            #expect(user.store.overlays.confirmationAlert?.kind == .cancelSingleOrder(orderId: targetId))

            // Cancel Order alert keeps its orderId even if another order arrives/moves while the alert is open!
            let nvdaContract = try #require(user.store.effectivePositions.first { $0.contract.symbol == "NVDA" }?.contract)
            let extraForAlert = try await user.store.placeOrder(
                BrokerOrderRequest(contract: nvdaContract, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 150)
            )
            try #require(await user.waits { self.drawnWorkingOrderIds(tv).contains(extraForAlert.id) }, "Extra order must arrive in drawn Orders")
            #expect(user.store.overlays.confirmationAlert?.kind == .cancelSingleOrder(orderId: targetId))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelConfirmationAlertView.self)))

            // Modify… popover also keeps its orderId when rows above move!
            user.clock.advance(by: .milliseconds(650))
            let modTarget = try #require(tv.portfolioViewModel.ordersTab.workingRows.first { $0.orderId == targetId })
            let modRowIdx = try #require(tv.portfolioViewModel.ordersTab.workingRows.firstIndex { $0.orderId == modTarget.orderId })
            let modRowRect = ordersTV.rect(ofRow: modRowIdx + captionOff)
            try await user.hover(over: .at(
                pointInWindow(from: ordersTV, point: CGPoint(x: modRowRect.midX, y: modRowRect.midY), user: user).x,
                pointInWindow(from: ordersTV, point: CGPoint(x: modRowRect.midX, y: modRowRect.midY), user: user).y
            ))
            let modBody = try #require(findOverlayBody(in: ordersTV.rowActionsOverlay, table: ordersTV, row: modRowIdx + captionOff) { $0.contains("mod") })
            try await user.click(.at(user.place(of: modBody).midX, user.place(of: modBody).midY))
            #expect(await user.nowSees(.kind(ModifyOrderPopover.self)))
            let expectedAfterExtra = drawnWorkingOrderIds(tv).filter { $0 != extraForAlert.id }
            try await cancelWorkingOrderCompletely(extraForAlert.id, in: user)
            try await waitForDrawnWorkingOrderIds(expectedAfterExtra, tv: tv, in: user)
            #expect(user.store.portfolioState.modifyPopoverOrderId == targetId, "Modify popover must keep its orderId when rows move")
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(ModifyOrderPopover.self)))

            // 4. Context menu when target row is GONE: right-click row, cancel it while menu is open -> choosing "Show on Chart" does NOTHING!
            let stillWorking = tv.portfolioViewModel.ordersTab.workingRows
            let victim = try #require(stillWorking.first)
            try await user.rightClick(.row(victim.underlyingSymbol, in: PortfolioTableView.self))
            #expect(await user.nowSees(.kind(KeelMenuView.self)))

            let expectedAfterVictim = drawnWorkingOrderIds(tv).filter { $0 != victim.orderId }
            try await cancelWorkingOrderCompletely(victim.orderId, in: user)
            try await waitForDrawnWorkingOrderIds(expectedAfterVictim, tv: tv, in: user)

            try await user.click(.row("Show on Chart", in: KeelMenuView.self))
            await user.settle()
            #expect(user.store.navigation.page == .portfolio, "Choosing Show on Chart from menu of a gone order must do nothing")

            // 5. Double-click across two rows on Filled and Cancelled stays on Portfolio (single click)
            user.store.selectPortfolioTab(.filled)
            await user.settle()
            let filledTV = tv.filledTableView
            if filledTV.numberOfRows >= 3 {
                let fr1 = filledTV.rect(ofRow: 1)
                let fr2 = filledTV.rect(ofRow: 2)
                let fp1 = pointInWindow(from: filledTV, point: CGPoint(x: fr1.midX, y: fr1.midY), user: user)
                let fp2 = pointInWindow(from: filledTV, point: CGPoint(x: fr2.midX, y: fr2.midY), user: user)
                try await pressAndReleaseAtCurrentSpot(fp1, in: user, clicks: 1)
                try await pressAndReleaseAtCurrentSpot(fp2, in: user, clicks: 2)
                #expect(user.store.navigation.page == .portfolio, "Double-click across two Filled rows must be a single click")
            }
            user.store.selectPortfolioTab(.cancelled)
            await user.settle()
            let canTV = tv.cancelledTableView
            if canTV.numberOfRows >= 2 {
                let cr0 = canTV.rect(ofRow: 0)
                let cr1 = canTV.rect(ofRow: 1)
                let cp0 = pointInWindow(from: canTV, point: CGPoint(x: cr0.midX, y: cr0.midY), user: user)
                let cp1 = pointInWindow(from: canTV, point: CGPoint(x: cr1.midX, y: cr1.midY), user: user)
                try await pressAndReleaseAtCurrentSpot(cp0, in: user, clicks: 1)
                try await pressAndReleaseAtCurrentSpot(cp1, in: user, clicks: 2)
                #expect(user.store.navigation.page == .portfolio, "Double-click across two Cancelled rows must be a single click")
            }
        }
    }

    @Test("Part 1-3: repeated self-change resets 0.6s guard; row gone, filter, app scroll guard; user scroll does not; undrawn button tooltip absent")
    func selfChangeTriggersUserScrollAndTooltips() async throws {
        // Under A165, unselected Orders hover buttons show only when wide enough for inline actions (1440 x 500 still scrolls Positions).
        try await AppUser.opensKeel(width: 1440, height: 500) { user in
            user.marketMoves = false
            let tv = table(user)

            // 1. User scrolling on Positions moves rows under pointer WITHOUT starting the 0.6s guard.
            let posTV = tv.positionsTableView
            let scroll = try #require(posTV.enclosingScrollView)
            let pRow1 = posTV.rect(ofRow: 1)
            let pPt = pointInWindow(from: posTV, point: CGPoint(x: pRow1.midX, y: pRow1.midY), user: user)
            try await user.hover(over: .at(pPt.x, pPt.y))
            let beforeScrollY = scroll.contentView.bounds.minY
            try await user.scroll(over: .at(pPt.x, pPt.y), down: 80)
            #expect(scroll.contentView.bounds.minY > beforeScrollY, "User scroll wheel must actually scroll Positions")
            #expect(!tv.isControlPressGuarded, "User's own scrolling must not start the 0.6s guard")

            // App-initiated scrolling (not wheel/trackpad/scroller) DOES start the 0.6s guard and drops hover.
            scroll.contentView.scroll(to: CGPoint(x: 0, y: 0))
            scroll.reflectScrolledClipView(scroll.contentView)
            await user.settle()
            #expect(tv.hoveredRowKey == nil, "App scroll under resting pointer must clear hover")
            #expect(tv.isControlPressGuarded, "App scroll under resting pointer must start 0.6s guard")
            user.clock.advance(by: .milliseconds(650))
            #expect(!tv.isControlPressGuarded)
            try await user.hover(over: .at(pPt.x + 10, pPt.y))

            // 2. Asset filter change under resting pointer starts 0.6s guard and drops hover.
            let allPosRowIds = drawnPositionRowIds(tv)
            user.store.setPortfolioAssetFilter(.options)
            try #require(await user.waits { !tv.needsLayout && self.drawnPositionRowIds(tv) != allPosRowIds }, "Filtered Positions rows must be drawn")
            #expect(tv.hoveredRowKey == nil, "Filter change under resting pointer must clear hover")
            #expect(tv.isControlPressGuarded, "Filter change under resting pointer must start 0.6s guard")
            user.store.setPortfolioAssetFilter(.all)
            try #require(await user.waits { !tv.needsLayout && self.drawnPositionRowIds(tv) == allPosRowIds }, "Restored Positions rows must be drawn")
            user.clock.advance(by: .milliseconds(650))
            #expect(!tv.isControlPressGuarded)

            // 3. Repeated self-change resets 0.6s timer, and row gone (empty space under pointer) drops hover & guards.
            user.store.selectPortfolioTab(.orders)
            try #require(await user.waits { tv.portfolioViewModel.activeTab == .orders && tv.portfolioViewModel.ordersTab.workingRows.count >= 3 })
            let ordersTV = tv.ordersTableView
            let account = try #require(user.store.shownAccount)
            let working = tv.portfolioViewModel.ordersTab.workingRows
            #expect(working.count >= 3)
            let captionOff = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
            let r0 = ordersTV.rect(ofRow: captionOff)
            let r0Mid = pointInWindow(from: ordersTV, point: CGPoint(x: r0.midX + 24, y: r0.midY), user: user)
            try await user.hover(over: .at(r0Mid.x, r0Mid.y))
            let c0 = try #require(findOverlayBody(in: ordersTV.rowActionsOverlay, table: ordersTV, row: captionOff) { $0.contains("can") })
            let chartSpotX = ordersTV.rect(ofRow: captionOff).maxX - 18
            let chartWin = pointInWindow(from: ordersTV, point: CGPoint(x: chartSpotX, y: r0.midY), user: user)
            try await user.hover(over: .at(user.place(of: c0).midX, user.place(of: c0).midY))

            // First self-change at t0: drop top working order
            let expected1 = Array(working.dropFirst(1).map(\.orderId))
            let open1 = user.store.liveOpenOrders.filter { $0.status.isWorking && $0.id != working[0].orderId }
            let tBefore1 = user.clock.now
            await user.broker.say([.ordersSnapshot(accountId: account, open: open1, completed: user.store.liveCompletedOrders)])
            try await waitForDrawnWorkingOrderIds(expected1, tv: tv, in: user)
            let guard1Until = try #require(tv.controlGuardUntil)
            #expect(tv.hoveredRowKey == nil)
            #expect(tv.isControlPressGuarded)
            // Tooltip for undrawn button must be nil while hover is suppressed on an unselected row!
            #expect(ordersTV.toolTip == nil, "No button tooltip while row buttons are not shown")
            _ = chartWin

            // Advance to 400ms past tBefore1 (still < 0.6s, accounting for any refreshInterval advance during waits/settle),
            // then trigger a SECOND self-change -> resets timer!
            let elapsed1 = user.clock.now.timeIntervalSince(tBefore1)
            let to400ms = max(0, Int(((0.40 - elapsed1) * 1000).rounded(.down)))
            user.clock.advance(by: .milliseconds(to400ms))
            #expect(tv.isControlPressGuarded)
            let expected2 = Array(working.dropFirst(2).map(\.orderId))
            let open2 = open1.filter { $0.id != working[1].orderId }
            let tBefore2 = user.clock.now
            await user.broker.say([.ordersSnapshot(accountId: account, open: open2, completed: user.store.liveCompletedOrders)])
            try await waitForDrawnWorkingOrderIds(expected2, tv: tv, in: user)
            let tAfter2 = user.clock.now
            let guard2Until = try #require(tv.controlGuardUntil)
            #expect(guard2Until > guard1Until, "Repeated self-change must push the 0.6s guard forward")
            // Advance to 450ms past tBefore2 (past guard1Until, still < 0.6s after the second change) -> MUST still be guarded!
            let elapsed2 = user.clock.now.timeIntervalSince(tBefore2)
            let to450ms = max(0, Int(((0.45 - elapsed2) * 1000).rounded(.down)))
            user.clock.advance(by: .milliseconds(to450ms))
            #expect(user.clock.now > guard1Until, "First guard must already have elapsed")
            #expect(tv.isControlPressGuarded, "Repeated self-change must reset the 0.6s guard timer")
            let toExpire2 = max(200, Int(((tAfter2.addingTimeInterval(0.62).timeIntervalSince(user.clock.now)) * 1000).rounded(.up)))
            user.clock.advance(by: .milliseconds(toExpire2))
            #expect(!tv.isControlPressGuarded)

            // Row gone: hover the last working row, then clear all working orders so empty space stands under pointer!
            let remaining = tv.portfolioViewModel.ordersTab.workingRows
            if let lastOrd = remaining.last {
                let lastIdx = remaining.count - 1
                let lastRect = ordersTV.rect(ofRow: lastIdx + captionOff)
                let lastMid = pointInWindow(from: ordersTV, point: CGPoint(x: lastRect.midX, y: lastRect.midY), user: user)
                try await user.hover(over: .at(lastMid.x, lastMid.y))
                #expect(tv.hoveredRowKey == "orders:working:\(lastOrd.orderId)")
                await user.broker.say([.ordersSnapshot(accountId: account, open: [], completed: user.store.liveCompletedOrders)])
                try await waitForDrawnWorkingOrderIds([], tv: tv, in: user)
                #expect(tv.hoveredRowKey == nil, "When hovered row disappears leaving empty space, hover must clear")
                #expect(tv.isControlPressGuarded, "When hovered row disappears, 0.6s guard must start")
            }
        }
    }

    // MARK: - Second Round Item 2: Double click below the chosen row (1000x700 docked preview & 960 wide)

    /// `Do not ask again today` was ticked when an order was cancelled (A171).
    private func restCancelQuestion(_ user: AppUser) async throws {
        let nvda = try #require(user.store.effectivePositions.first { $0.contract.symbol == "NVDA" }?.contract)
        let extra = try await user.store.placeOrder(
            BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 20)
        )
        try #require(await user.waits { user.store.liveOpenOrders.contains { $0.id == extra.id && $0.status.isWorking } })
        #expect(user.store.askCancelOrder(id: extra.id))
        user.store.setConfirmationAlertSuppression(true)
        let alert = try #require(user.store.overlays.confirmationAlert)
        await user.store.answerConfirmationAlert(id: alert.id, buttonIndex: try #require(alert.buttons.firstIndex { $0.role == .destructive }))
        await user.broker.stepTick()
        try #require(await user.waits { !user.store.liveOpenOrders.contains { $0.id == extra.id && $0.status.isWorking } })
        #expect(user.store.isCancelAlertResting)
    }

    /// Reusable per-tab verification for double-clicking below the chosen row across heights 6, 18, 30
    /// and right offsets 6...160 step 14 (designed so A165 takes over all four tabs in one list).
    @Test(
        "Second round 2: double click below the chosen row sets off no control at 1000x700 docked and 960 wide",
        arguments: [PortfolioTabId.positions, .orders, .filled, .cancelled], [false, true]
    )
    func doubleClickBelowChosenRowAcrossTabs(tab: PortfolioTabId, isQuestionResting: Bool) async throws {
        let layouts: [(name: String, width: CGFloat, height: CGFloat, dockPreview: Bool)] = [
            ("1000x700 docked", 1000, 700, true),
            ("960 wide", 960, 700, false)
        ]

        for layout in layouts {
            try await AppUser.opensKeel(width: layout.width, height: layout.height) { user in
                user.marketMoves = false
                let tv = table(user)
                if isQuestionResting { try await restCancelQuestion(user) }

                // Ensure Cancelled has at least 3 rows so we can test chosen + row below + one after that.
                var addedCancelledId: String?
                if tab == .cancelled {
                    let nvda = try #require(user.store.effectivePositions.first { $0.contract.symbol == "NVDA" }?.contract)
                    let extra = try await user.store.placeOrder(
                        BrokerOrderRequest(contract: nvda, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 120)
                    )
                    try #require(await user.waits { user.store.liveOpenOrders.contains { $0.id == extra.id && $0.status.isWorking } })
                    try await cancelWorkingOrderCompletely(extra.id, in: user)
                    addedCancelledId = extra.id
                }

                user.store.selectPortfolioTab(tab)
                try #require(await user.waits {
                    tv.portfolioViewModel.activeTab == tab
                        && (addedCancelledId == nil || self.drawnCancelledOrderIds(tv).contains(addedCancelledId!))
                })
                await user.settle()

                if layout.dockPreview {
                    if !user.store.overlays.isPeekOpen {
                        await user.press(.space)
                        #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
                    }
                } else if user.store.overlays.isPeekOpen {
                    await user.press(.space)
                    #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))
                }
                await user.settle()

                struct RowTarget {
                    let rowIndex: Int
                    let selection: WorkspaceSelection
                    let symbol: String
                    let orderId: String?
                }

                let activeTV: PortfolioCanvasNSTableView
                let targets: [RowTarget]
                switch tab {
                case .positions:
                    activeTV = tv.positionsTableView
                    if layout.dockPreview {
                        #expect(tv.positionsActionsHaveOwnLine, "\(layout.name): Positions must use second-line actions beside docked preview")
                    }
                    targets = tv.portfolioViewModel.positionsTab.rows.enumerated().compactMap { idx, r in
                        guard r.kind == .position, let pid = r.positionId else { return nil }
                        return RowTarget(rowIndex: idx, selection: .position(id: pid), symbol: r.underlyingSymbol, orderId: nil)
                    }
                case .orders:
                    activeTV = tv.ordersTableView
                    let capOff = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
                    targets = tv.portfolioViewModel.ordersTab.workingRows.enumerated().map { idx, r in
                        RowTarget(rowIndex: idx + capOff, selection: .order(id: r.orderId), symbol: r.underlyingSymbol, orderId: r.orderId)
                    }
                case .filled:
                    activeTV = tv.filledTableView
                    var list: [RowTarget] = []
                    var flat = 0
                    for sec in tv.portfolioViewModel.filledTab.daySections {
                        flat += 1 // dayHeader
                        for r in sec.rows {
                            list.append(RowTarget(rowIndex: flat, selection: .fill(id: r.executionId), symbol: r.underlyingSymbol, orderId: nil))
                            flat += 1
                        }
                    }
                    targets = list
                case .cancelled:
                    activeTV = tv.cancelledTableView
                    targets = tv.portfolioViewModel.cancelledTab.rows.enumerated().map { idx, r in
                        RowTarget(rowIndex: idx, selection: .cancelledOrder(id: r.orderId), symbol: r.underlyingSymbol, orderId: r.orderId)
                    }
                }

                #expect(targets.count >= 3, "\(tab) at \(layout.name) needs >= 3 rows")
                let account = try #require(user.store.shownAccount)
                let ordersBefore = await user.broker.openOrders(of: account).filter { $0.status.isWorking && $0.status != .pendingCancel }.map(\.id)
                let chosen = targets[0]
                let belowRows = [targets[1], targets[2]]
                let heights: [CGFloat] = [6, 18, 30]
                let rightOffsets: [CGFloat] = Array(stride(from: CGFloat(6), through: 160, by: 14))
                var guardedButtonSpots = 0

                for target in belowRows {
                    for h in heights {
                        for dx in rightOffsets {
                            // Restore chosen row and clean page state before each probe.
                            if user.store.navigation.page != .portfolio {
                                await user.store.navigate(to: .portfolio)
                                await user.settle()
                            }
                            if tv.portfolioViewModel.activeTab != tab {
                                user.store.selectPortfolioTab(tab)
                                await user.settle()
                            }
                            if user.store.overlays.popover != nil || user.store.overlays.confirmationAlert != nil {
                                await user.press(.escape)
                                await user.settle()
                            }
                            user.store.setSelection(chosen.selection)
                            await user.settle()
                            if let clip = activeTV.enclosingScrollView?.contentView, clip.bounds.origin.y > 0.5 {
                                clip.scroll(to: .zero)
                                activeTV.enclosingScrollView?.reflectScrolledClipView(clip)
                                await user.settle()
                            }
                            user.clock.advance(by: .milliseconds(650))

                            let rowRect = activeTV.rect(ofRow: target.rowIndex)
                            let visibleRight = min(rowRect.maxX, activeTV.visibleRect.maxX)
                            let localPt = CGPoint(x: max(rowRect.minX + 4, visibleRight - dx), y: rowRect.minY + h)
                            let topLeftPt = pointInWindow(from: activeTV, point: localPt, user: user)
                            let appKitPt = CGPoint(x: topLeftPt.x, y: user.window.frame.height - topLeftPt.y)

                            // Hover first to see whether a 1-line tab already draws a hover button here before click 1.
                            try await user.hover(over: .at(topLeftPt.x, topLeftPt.y))
                            let hadButtonBeforeClick1 = tv.hasShownControl(atWindowPoint: appKitPt)
                            let hasTwoLineButtons = (tab == .positions && tv.positionsActionsHaveOwnLine)
                            if hasTwoLineButtons {
                                #expect(!hadButtonBeforeClick1, "\(layout.name): unselected 2-line Positions row must draw no buttons before click 1")
                            }
                            if hadButtonBeforeClick1 {
                                // In 1-line mode (Orders/Filled/Cancelled before A165, or 1-line Positions), hovering an unselected row
                                // already draws its buttons at h=18, so click 1 itself clicks a visible button. Once A165 adds their
                                // second line, `hadButtonBeforeClick1` becomes false and all 72 places run below automatically.
                                continue
                            }

                            let tableExposedAtSpot = user.window.contentView?.hitTest(appKitPt).map {
                                $0 === activeTV || $0.isDescendant(of: activeTV)
                            } ?? false
                            tv.resetPerformedControlCount()
                            try await user.doubleClick(.at(topLeftPt.x, topLeftPt.y))

                            #expect(tv.performedControlCount == 0, "\(tab) \(layout.name) h=\(h) dx=\(dx): second click must set off no control")
                            #expect(user.store.overlays.confirmationAlert == nil, "\(tab) \(layout.name) h=\(h) dx=\(dx): no question")
                            #expect(!user.store.replayEngine.isReplaying, "\(tab) \(layout.name) h=\(h) dx=\(dx): no replay")
                            #expect(user.draft == nil && !user.sees(.kind(OrderFormView.self)), "\(tab) \(layout.name): no order ticket")
                            #expect(!user.sees(.kind(OrderReviewView.self)), "\(tab) \(layout.name): no closing review")

                            let landedOnButtonAfterMove = tv.hasShownControl(atWindowPoint: appKitPt)
                            var openedTradeViaRowBodyDoubleClick = false
                            if landedOnButtonAfterMove {
                                guardedButtonSpots += 1
                                #expect(user.store.navigation.page == .portfolio, "\(tab) \(layout.name) h=\(h) dx=\(dx): guarded button hit must not leave page")
                                #expect(user.store.overlays.popover == nil, "\(tab) \(layout.name) h=\(h) dx=\(dx): guarded button hit must not open popover")
                            } else if tab == .orders {
                                #expect(user.store.navigation.page == .portfolio, "Orders double-click must not hit chart button")
                                if user.store.overlays.popover != nil {
                                    // Row-body double-click on Orders legitimately opens Modify for the clicked row (not via button).
                                    #expect(user.store.portfolioState.modifyPopoverOrderId == target.orderId)
                                    await user.press(.escape)
                                    await user.settle()
                                }
                            } else {
                                if user.store.navigation.page == .trade {
                                    // Row-body double-click (outside any button) legitimately opens the clicked row's symbol on Trade Chart (never Options button).
                                    openedTradeViaRowBodyDoubleClick = true
                                    #expect(user.store.navigation.tradeSubView == .chart, "\(tab) \(layout.name): must not trigger Options button")
                                    #expect(user.store.navigation.activeSymbol == target.symbol)
                                    await user.store.navigate(to: .portfolio)
                                    await user.settle()
                                }
                            }

                            if tableExposedAtSpot && !openedTradeViaRowBodyDoubleClick {
                                #expect(user.store.selection == target.selection, "\(tab) \(layout.name) h=\(h) dx=\(dx): clicked row must be chosen at end")
                            }
                        }
                    }
                }

                // A171: with nobody asking, the broker is where a wrong cancel would show.
                let ordersAfter = await user.broker.openOrders(of: account).filter { $0.status.isWorking && $0.status != .pendingCancel }.map(\.id)
                #expect(Set(ordersAfter) == Set(ordersBefore), "\(tab) \(layout.name): no order may be cancelled at the broker")
                #expect(user.store.isCancelAlertResting == isQuestionResting)

                if tab == .positions && tv.positionsActionsHaveOwnLine {
                    #expect(guardedButtonSpots > 0, "\(layout.name): Positions sweep must actually cover moved-in second-line buttons")

                    // Verify: after a guarded double-click below chosen row, pressing a button after 0.61s ACTS!
                    user.store.setSelection(chosen.selection)
                    await user.settle()
                    if let clip = activeTV.enclosingScrollView?.contentView, clip.bounds.origin.y > 0.5 {
                        clip.scroll(to: .zero)
                        activeTV.enclosingScrollView?.reflectScrolledClipView(clip)
                        await user.settle()
                    }
                    user.clock.advance(by: .milliseconds(650))
                    let belowRow = belowRows[0]
                    let rRect = activeTV.rect(ofRow: belowRow.rowIndex)
                    let visRight = min(rRect.maxX, activeTV.visibleRect.maxX)
                    // Aim at a second-line button (e.g., Options or Close… near the right end, h = 18).
                    let probePt = pointInWindow(from: activeTV, point: CGPoint(x: visRight - 34, y: rRect.minY + 18), user: user)
                    tv.resetPerformedControlCount()
                    try await user.doubleClick(.at(probePt.x, probePt.y))
                    #expect(tv.performedControlCount == 0)
                    #expect(user.store.selection == belowRow.selection)
                    #expect(tv.isControlPressGuarded, "Moving clicked row up below chosen row must arm 0.6s guard")

                    user.clock.advance(by: .milliseconds(610))
                    #expect(!tv.isControlPressGuarded)
                    let addBody = try #require(
                        findOverlayBody(in: activeTV.rowActionsOverlay, table: activeTV, row: belowRow.rowIndex) { $0.contains("pf-add-") }
                    )
                    try await user.click(.at(user.place(of: addBody).midX, user.place(of: addBody).midY))
                    #expect(await user.nowSees(.kind(OrderFormView.self)), "After 0.61s, pressing a button on the chosen row must act")
                    await user.press(.escape)
                    #expect(await user.nowMisses(.kind(OrderFormView.self)))

                    // Verify: a row that grows WITHOUT moving (unselected -> clicked on line 1, top edge unchanged) is EXCEPTED from 0.6s guard!
                    user.store.setSelection(nil)
                    await user.settle()
                    user.clock.advance(by: .milliseconds(650))
                    let growTarget = targets.first { activeTV.rect(ofRow: $0.rowIndex).height <= 40 } ?? chosen
                    let topRectBefore = activeTV.rect(ofRow: growTarget.rowIndex)
                    let topPt = pointInWindow(from: activeTV, point: CGPoint(x: topRectBefore.minX + 30, y: topRectBefore.minY + 12), user: user)
                    try await user.click(.at(topPt.x, topPt.y))
                    let topRectAfter = activeTV.rect(ofRow: growTarget.rowIndex)
                    #expect(user.store.selection == growTarget.selection)
                    #expect(abs(topRectAfter.minY - topRectBefore.minY) <= 0.5 && topRectAfter.height > topRectBefore.height)
                    #expect(!tv.isControlPressGuarded, "A row that grew without moving must be excepted from the 0.6s guard")
                }
            }
        }
    }

    // MARK: - Second Round Item 3: Non-user scroll (wheel rest + fill, keepSelectionInSight, live scroll) vs plain user scrolls

    @Test("Second round 3: clip pull-back after wheel/scroller/live scroll arms 0.6s guard; plain wheel, trackpad, and scroller arm nothing")
    func nonUserScrollAfterWheelScrollerAndDuringLiveScroll() async throws {
        // Under A165, unselected Orders hover buttons show only when wide enough for inline actions (1440 x 560 still overflows 14 QQQ orders).
        try await AppUser.opensKeel(width: 1440, height: 560) { user in
            user.marketMoves = false
            let tv = table(user)
            let account = try #require(user.store.shownAccount)

            // Build 14 working orders for QQQ (no Done Today rows for QQQ) so Orders overflows vertically and
            // removing a filled order above shrinks the document height and forces AppKit to pull the clip view back!
            let qqq = try #require(user.store.effectivePositions.first { $0.contract.symbol == "QQQ" }?.contract)
            var syntheticWorking: [Order] = []
            for idx in 0..<14 {
                syntheticWorking.append(
                    try Order(
                        id: "a166-scroll-\(idx)",
                        orderId: 92_000 + idx,
                        permId: 920_000 + idx,
                        clientId: 0,
                        accountId: account,
                        contract: qqq,
                        side: .buy,
                        orderType: "LMT",
                        totalQuantity: Decimal(5 + idx),
                        limitPrice: 400.0 + Double(idx),
                        tif: .day,
                        status: .submitted
                    )
                )
            }
            await user.broker.say([
                .ordersSnapshot(
                    accountId: account,
                    open: user.store.liveOpenOrders + syntheticWorking,
                    completed: user.store.liveCompletedOrders
                )
            ])
            user.store.selectPortfolioTab(.orders)
            user.store.setPortfolioOrderSymbolFilter("QQQ")
            let expectedSyntheticIds = syntheticWorking.map(\.id)
            try #require(await user.waits {
                tv.portfolioViewModel.activeTab == .orders
                    && tv.portfolioViewModel.ordersTab.symbolFilter == "QQQ"
                    && Set(self.drawnWorkingOrderIds(tv)) == Set(expectedSyntheticIds)
            }, "All 14 synthetic QQQ working orders must be drawn in Orders")
            await user.settle()

            let ordersTV = tv.ordersTableView
            let ordersSV = try #require(ordersTV.enclosingScrollView)
            let captionOff = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
            #expect(tv.portfolioViewModel.ordersTab.doneTodayRows.isEmpty, "QQQ filter isolates working rows at the end of the list")

            // 1. Plain wheel scroll to the very end of Orders arms NOTHING!
            let row0 = ordersTV.rect(ofRow: captionOff)
            let midVis = pointInWindow(from: ordersTV, point: CGPoint(x: row0.midX, y: row0.midY), user: user)
            try await user.hover(over: .at(midVis.x, midVis.y))
            for _ in 0..<10 {
                try await user.scroll(over: .view(ordersTV), down: 80)
            }
            let scrolledToBottomY = ordersSV.contentView.bounds.minY
            #expect(scrolledToBottomY > 50, "Orders must overflow and wheel-scroll to the bottom (y=\(scrolledToBottomY))")
            #expect(!tv.isControlPressGuarded, "Plain wheel scroll must arm nothing")

            // AppKit reads the rows again whenever it likes: the end of the list stays where it is, and the buttons stay open.
            let heightAtEnd = ordersTV.frame.height
            ordersTV.noteNumberOfRowsChanged()
            ordersTV.tile()
            await user.settle()
            #expect(ordersTV.frame.height == heightAtEnd, "The room below the last row goes: \(heightAtEnd) to \(ordersTV.frame.height)")
            #expect(ordersSV.contentView.bounds.minY == scrolledToBottomY, "The list jumps from \(scrolledToBottomY) to \(ordersSV.contentView.bounds.minY)")
            #expect(!tv.isControlPressGuarded, "Rows that were read again without a change must arm nothing")

            // Rest pointer on the last visible working row's Cancel button spot.
            let workingBefore = tv.portfolioViewModel.ordersTab.workingRows
            let visRectNow = ordersTV.visibleRect
            let lastWorkingFlatIdx = try #require(
                (captionOff..<(captionOff + workingBefore.count)).last { idx in
                    let r = ordersTV.rect(ofRow: idx)
                    return visRectNow.contains(CGPoint(x: r.midX, y: r.midY))
                }
            )
            let lastWorkingRect = ordersTV.rect(ofRow: lastWorkingFlatIdx)
            let lastMid = pointInWindow(from: ordersTV, point: CGPoint(x: lastWorkingRect.midX, y: lastWorkingRect.midY), user: user)
            try await user.hover(over: .at(lastMid.x, lastMid.y))
            let canBody = try #require(findOverlayBody(in: ordersTV.rowActionsOverlay, table: ordersTV, row: lastWorkingFlatIdx) { $0.contains("can") })
            let restingCancelPt = CGPoint(x: user.place(of: canBody).midX, y: user.place(of: canBody).midY)
            try await user.hover(over: .at(restingCancelPt.x, restingCancelPt.y))
            // Send one more wheel event right before resting so NSApp.currentEvent would be .scrollWheel (regression against stale currentEvent!).
            try await user.scroll(over: .at(restingCancelPt.x, restingCancelPt.y), down: 20)
            #expect(!tv.isControlPressGuarded)
            let clipYBeforeShrink = ordersSV.contentView.bounds.minY

            // An order ABOVE fills and leaves the open-orders list -> list gets shorter, AppKit pulls clip view back!
            let dropId1 = workingBefore[0].orderId
            let expectedAfterDrop1 = Array(workingBefore.dropFirst().map(\.orderId))
            let openAfter1 = user.store.liveOpenOrders.filter { $0.id != dropId1 }
            await user.broker.say([
                .ordersSnapshot(accountId: account, open: openAfter1, completed: user.store.liveCompletedOrders)
            ])
            try await waitForDrawnWorkingOrderIds(expectedAfterDrop1, tv: tv, in: user)

            let clipYAfterShrink = ordersSV.contentView.bounds.minY
            #expect(clipYAfterShrink < clipYBeforeShrink - 10, "Shorter list at bottom must pull clip view back (before=\(clipYBeforeShrink), after=\(clipYAfterShrink))")
            #expect(tv.hoveredRowKey == nil, "Clip pull-back after fill above must clear hover")
            #expect(tv.isControlPressGuarded, "Clip pull-back after fill above must arm 0.6s guard even if last event was scrollWheel")
            try await pressAndReleaseAtCurrentSpot(restingCancelPt, in: user)
            #expect(user.store.overlays.confirmationAlert == nil, "Click before 0.6s after clip pull-back must not ask to cancel")

            // 2. During a live scroll (trackpad momentum running out), a shorter list / clip pull-back MUST still arm 0.6s guard and drop hover!
            user.clock.advance(by: .milliseconds(650))
            #expect(!tv.isControlPressGuarded)
            try await user.hover(over: .at(restingCancelPt.x + 2, restingCancelPt.y))
            let clipYBeforeLiveShrink = ordersSV.contentView.bounds.minY
            NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: ordersSV)
            // The order under the pointer itself fills, and the one above it comes to stand there. (One further up would change nothing at the
            // pointer: at the end of the list the rows below it stay in their place.)
            let dropId2 = try #require(tv.portfolioViewModel.ordersTab.workingRows.last).orderId
            let expectedAfterDrop2 = Array(tv.portfolioViewModel.ordersTab.workingRows.dropLast().map(\.orderId))
            let openAfter2 = user.store.liveOpenOrders.filter { $0.id != dropId2 }
            await user.broker.say([
                .ordersSnapshot(accountId: account, open: openAfter2, completed: user.store.liveCompletedOrders)
            ])
            try await waitForDrawnWorkingOrderIds(expectedAfterDrop2, tv: tv, in: user)
            #expect(ordersSV.contentView.bounds.minY < clipYBeforeLiveShrink - 10, "Shorter list during live scroll must pull clip view back")
            #expect(tv.hoveredRowKey == nil, "Clip pull-back during live scroll must clear hover")
            #expect(tv.isControlPressGuarded, "Clip pull-back during live scroll must arm 0.6s guard")
            NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: ordersSV)
            #expect(tv.hoveredRowKey == nil, "Ending live scroll after pull-back must not restore hover without pointer move")
            #expect(tv.isControlPressGuarded, "Ending live scroll must not clear armed guard")

            // 3. Plain trackpad live scroll (rows unchanged) moves clip view and arms NOTHING!
            user.clock.advance(by: .milliseconds(650))
            #expect(!tv.isControlPressGuarded)
            try await user.hover(over: .at(restingCancelPt.x, restingCancelPt.y))
            let yBeforeTrackpad = ordersSV.contentView.bounds.minY
            NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: ordersSV)
            try await user.scroll(over: .at(restingCancelPt.x, restingCancelPt.y), down: -40)
            NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: ordersSV)
            await user.settle()
            #expect(ordersSV.contentView.bounds.minY < yBeforeTrackpad - 1, "Plain trackpad live scroll must move the list")
            #expect(!tv.isControlPressGuarded, "Plain trackpad live scroll with unchanged rows must arm nothing")

            // 4. Plain scroller click (rows unchanged) arms NOTHING, while a fill right after a scroller click STILL arms!
            await user.showsScrollBarsAlways()
            await user.settle()
            let vScroller = try #require(ordersSV.verticalScroller)
            let scrollerRect = user.place(of: vScroller)
            #expect(scrollerRect.width > 0 && scrollerRect.height > 20, "Vertical scroller must be visible")
            try await user.click(.at(scrollerRect.midX, scrollerRect.minY + 12))
            #expect(!tv.isControlPressGuarded, "Plain scroller click with unchanged rows must arm nothing")

            // Scroll back to bottom, click scroller bottom track (so last event was scroller click), then shrink list above -> MUST arm!
            for _ in 0..<8 {
                try await user.scroll(over: .view(ordersTV), down: 80)
            }
            try await user.hover(over: .at(restingCancelPt.x + 2, restingCancelPt.y))
            try await user.click(.at(scrollerRect.midX, scrollerRect.maxY - 12))
            #expect(!tv.isControlPressGuarded, "Scroller click at bottom with unchanged rows must arm nothing")
            try await user.hover(over: .at(restingCancelPt.x, restingCancelPt.y))
            let dropId3 = try #require(tv.portfolioViewModel.ordersTab.workingRows.last).orderId
            let expectedAfterDrop3 = Array(tv.portfolioViewModel.ordersTab.workingRows.dropLast().map(\.orderId))
            await user.broker.say([
                .ordersSnapshot(accountId: account, open: user.store.liveOpenOrders.filter { $0.id != dropId3 }, completed: user.store.liveCompletedOrders)
            ])
            try await waitForDrawnWorkingOrderIds(expectedAfterDrop3, tv: tv, in: user)
            #expect(tv.hoveredRowKey == nil, "Shorter list after scroller click must clear hover")
            #expect(tv.isControlPressGuarded, "Shorter list after scroller click must arm 0.6s guard")

            // 5. Real broker fill in Positions (closing a position above) shortens the list and pulls clip view back!
            user.clock.advance(by: .milliseconds(650))
            user.store.setPortfolioOrderSymbolFilter(nil)
            user.store.selectPortfolioTab(.positions)
            await user.settle()
            let posTV = tv.positionsTableView
            let posSV = try #require(posTV.enclosingScrollView)
            // Also verify `keepSelectionInSight` moving the list arms 0.6s guard (even during a live scroll)!
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            await user.settle()
            user.store.setSelection(nil)
            await user.settle()
            user.clock.advance(by: .milliseconds(650))

            // Find a position row near the bottom edge of visibleRect whose 2nd-line expansion overflows visibleRect,
            // forcing `keepSelectionInSight` to scroll the list!
            let posRows = tv.portfolioViewModel.positionsTab.rows
            let posVis = posTV.visibleRect
            let bottomPartialIdx = try #require(
                posRows.indices.last { idx in
                    let r = posTV.rect(ofRow: idx)
                    return posRows[idx].kind == .position && posVis.intersects(r) && r.maxY > posVis.maxY - 24
                } ?? posRows.indices.last { posRows[$0].kind == .position && posVis.intersects(posTV.rect(ofRow: $0)) }
            )
            let bottomPid = try #require(posRows[bottomPartialIdx].positionId)
            let topVisiblePosRow = try #require(posRows.indices.first { posRows[$0].kind == .position && posVis.intersects(posTV.rect(ofRow: $0)) })
            let hoverRect = posTV.rect(ofRow: topVisiblePosRow)
            let hoverPt = pointInWindow(from: posTV, point: CGPoint(x: hoverRect.minX + 40, y: hoverRect.midY), user: user)
            try await user.hover(over: .at(hoverPt.x, hoverPt.y))
            let scrollBeforeKeep = posSV.contentView.bounds.minY
            NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: posSV)
            user.store.setSelection(.position(id: bottomPid))
            try #require(await user.waits {
                tv.portfolioViewModel.positionsTab.rows.indices.contains(bottomPartialIdx)
                    && tv.portfolioViewModel.positionsTab.rows[bottomPartialIdx].isSelected
                    && abs(posSV.contentView.bounds.minY - scrollBeforeKeep) > 0.5
            }, "keepSelectionInSight must draw the selected row and scroll the list")
            NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: posSV)
            #expect(abs(posSV.contentView.bounds.minY - scrollBeforeKeep) > 0.5)
            #expect(tv.hoveredRowKey == nil, "keepSelectionInSight scroll must clear hover")
            #expect(tv.isControlPressGuarded, "keepSelectionInSight scroll must arm 0.6s guard even during live scroll")
        }
    }

    // MARK: - Second Round Item 4: First click without movement + nil-spot keyboard tab/page switches

    @Test("Second round 4: first click after focus loss without pointer move is guarded; keyboard tab and page switches arm under resting pointer")
    func firstClickWithoutMovementAndNilSpotKeyboardSwitches() async throws {
        try await AppUser.opensKeel(width: 1000, height: 700) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView

            // Open docked preview so Positions uses 2nd-line buttons.
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            await user.settle()
            #expect(tv.positionsActionsHaveOwnLine)

            // 1. Row 0 chosen; hover Row 1 at a spot (h=18, right-34) where Row 1's second-line button will slide in!
            let row0Id = try #require(tv.portfolioViewModel.positionsTab.rows[0].positionId)
            let row1Id = try #require(tv.portfolioViewModel.positionsTab.rows[1].positionId)
            user.store.setSelection(.position(id: row0Id))
            await user.settle()
            user.clock.advance(by: .milliseconds(650))

            let row1Rect = posTV.rect(ofRow: 1)
            let visRight = min(row1Rect.maxX, posTV.visibleRect.maxX)
            let spotPt = pointInWindow(from: posTV, point: CGPoint(x: visRight - 34, y: row1Rect.minY + 18), user: user)
            try await user.hover(over: .at(spotPt.x, spotPt.y))
            #expect(tv.hoveredRowKey != nil)

            // Window loses keyboard -> hover and pointer spot are cleared!
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: user.window)
            await user.settle()
            #expect(tv.hoveredRowKey == nil, "Losing key window must clear hover")

            // Window comes back WITHOUT any pointer movement!
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: user.window)
            await user.settle()

            // Double-click at the resting spot WITHOUT any mouseMoved beforehand!
            tv.resetPerformedControlCount()
            try await pressAndReleaseAtCurrentSpot(spotPt, in: user, clicks: 1)
            try await pressAndReleaseAtCurrentSpot(spotPt, in: user, clicks: 2)
            #expect(tv.performedControlCount == 0, "Double click after focus loss without movement must set off no control")
            #expect(tv.isControlPressGuarded, "First click must take pointer spot before selecting so row movement arms 0.6s guard")
            #expect(user.store.selection == .position(id: row1Id))
            #expect(user.store.navigation.page == .portfolio)
            #expect(user.draft == nil && !user.sees(.kind(OrderFormView.self)) && !user.sees(.kind(OrderReviewView.self)))

            // 2. Tab chosen by keyboard when spot is nil and pointer lies over Orders' chosen row Cancel button!
            user.clock.advance(by: .milliseconds(650))
            await user.press(.space) // close preview for wide Orders layout
            #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))
            // Under A165, 1000 wide keeps Orders in 2-line mode; widen to 1440 for the wide 1-line Orders hover checks below.
            user.window.setFrame(CGRect(origin: user.window.frame.origin, size: CGSize(width: 1440, height: 700)), display: false)
            await user.settle()
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            let ordersTV = tv.ordersTableView
            let ord0Id = try #require(tv.portfolioViewModel.ordersTab.workingRows.first?.orderId)
            user.store.setSelection(.order(id: ord0Id))
            await user.settle()
            let capOff = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
            let ord0Cancel = try #require(findOverlayBody(in: ordersTV.rowActionsOverlay, table: ordersTV, row: capOff) { $0.contains("can") })
            let ord0CancelPt = CGPoint(x: user.place(of: ord0Cancel).midX, y: user.place(of: ord0Cancel).midY)

            // Go back to Positions, hover at ord0CancelPt, clear spot via resignKey/becomeKey, then switch tab to Orders by keyboard!
            user.store.selectPortfolioTab(.positions)
            await user.settle()
            try await user.hover(over: .at(ord0CancelPt.x, ord0CancelPt.y))
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: user.window)
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: user.window)
            await user.settle()
            user.clock.advance(by: .milliseconds(650))
            #expect(!tv.isControlPressGuarded)

            // Choose Orders tab while spot is nil and pointer rests over ord0CancelPt:
            user.store.selectPortfolioTab(.orders)
            try #require(await user.waits {
                tv.portfolioViewModel.activeTab == .orders && !tv.needsLayout && self.drawnWorkingOrderIds(tv).first == ord0Id
            }, "Orders tab rows must be drawn after keyboard tab switch")
            #expect(tv.isControlPressGuarded, "Tab chosen while spot is nil under resting pointer must arm 0.6s guard")
            #expect(tv.hoveredRowKey == nil)
            try await pressAndReleaseAtCurrentSpot(ord0CancelPt, in: user)
            #expect(user.store.overlays.confirmationAlert == nil, "Immediate click after keyboard tab switch must do nothing")

            // 3. Page opened by keyboard (Cmd+1) under a resting pointer arms 0.6s guard!
            user.clock.advance(by: .milliseconds(650))
            await user.press("2", .command) // switch to Trade
            try #require(await user.waits { user.store.navigation.page == .trade })
            try await user.hover(over: .at(ord0CancelPt.x, ord0CancelPt.y))
            user.clock.advance(by: .milliseconds(650))
            #expect(!tv.isControlPressGuarded)

            await user.press("1", .command) // open Portfolio by keyboard while pointer rests at ord0CancelPt!
            try #require(await user.waits {
                user.store.navigation.page == .portfolio
                    && !tv.isHiddenOrHasHiddenAncestor
                    && !tv.needsLayout
                    && tv.portfolioViewModel.activeTab == .orders
                    && self.drawnWorkingOrderIds(tv).first == ord0Id
            }, "Portfolio Orders rows must be visible after Cmd+1")
            #expect(tv.isControlPressGuarded, "Opening Portfolio by keyboard under resting pointer must arm 0.6s guard")
            #expect(tv.hoveredRowKey == nil)
            try await pressAndReleaseAtCurrentSpot(ord0CancelPt, in: user)
            #expect(user.store.overlays.confirmationAlert == nil, "Immediate click after Cmd+1 under resting pointer must do nothing")

            // After 0.61s, clicking the button works normally!
            user.clock.advance(by: .milliseconds(610))
            #expect(!tv.isControlPressGuarded)
            try await user.click(.at(ord0CancelPt.x, ord0CancelPt.y))
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)))
            await user.press(.escape)
        }
    }

    // MARK: - Second Round Item 5: Context menu works for every working order state in the list

    @Test("Second round 5: every enabled context menu item acts for orders on their way, held, cancelling, uncertain, and cancel-refused")
    func menuWorksForEveryWorkingOrderState() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let tv = table(user)
            let account = try #require(user.store.shownAccount)

            let nvda = try #require(user.store.effectivePositions.first { $0.contract.symbol == "NVDA" }?.contract)
            let aapl = try #require(user.store.effectivePositions.first { $0.contract.symbol == "AAPL" }?.contract)
            let msft = try #require(user.store.effectivePositions.first { $0.contract.symbol == "MSFT" }?.contract)

            // 4. Uncertain (`noWord` -> `isUnconfirmed == true`)
            try await user.click(.row("QQQ", in: PortfolioTableView.self))
            await user.press("b")
            try await user.click(user.button("Review\u{2026}"))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            await user.broker.meetNextOrder(with: .noWord)
            user.clock.advance(by: .seconds(1))
            await user.settle()
            #expect(await user.waits { user.button("Confirm")?.isEnabled == true })
            try await user.click(user.button("Confirm"))
            #expect(await user.waits { user.store.liveOpenOrders.contains(where: \.isUnconfirmed) })
            let uncertainId = try #require(user.store.liveOpenOrders.first(where: \.isUnconfirmed)?.id)

            // 5. Refused cancel (order stays working in the list after refusal)
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            let refusedOrderId = try #require(
                tv.portfolioViewModel.ordersTab.workingRows.first { $0.underlyingSymbol == "META" }?.orderId
            )
            await user.broker.meetCancel(ofOrder: refusedOrderId, with: .refused(code: 161, reason: "Order cannot be cancelled right now."))
            #expect(user.store.askCancelOrder(id: refusedOrderId))
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)))
            try await user.click(.named("Cancel Order", in: KeelConfirmationAlertView.self))
            await user.broker.stepTick()
            try #require(
                await user.waits {
                    user.store.notificationEntries.contains {
                        ($0.item.title + $0.item.body).contains("Order cannot be cancelled right now.")
                    } && self.drawnWorkingOrderIds(tv).contains(refusedOrderId)
                },
                "Refused cancel notification must arrive while order remains drawn in workingRows"
            )

            // 1. On its way (`pendingSubmit`), 2. Held (`preSubmitted`), 3. Cancel asked for (`pendingCancel`)
            let onItsWay = try Order(
                id: "a166-sending", orderId: 91_001, permId: 910_001, clientId: 0, accountId: account,
                contract: nvda, side: .buy, orderType: "LMT", totalQuantity: 10, limitPrice: 140, tif: .day, status: .pendingSubmit
            )
            let held = try Order(
                id: "a166-held", orderId: 91_002, permId: 910_002, clientId: 0, accountId: account,
                contract: aapl, side: .buy, orderType: "LMT", totalQuantity: 10, limitPrice: 180, tif: .day, status: .preSubmitted
            )
            let cancelling = try Order(
                id: "a166-cancelling", orderId: 91_003, permId: 910_003, clientId: 0, accountId: account,
                contract: msft, side: .buy, orderType: "LMT", totalQuantity: 10, limitPrice: 350, tif: .day, status: .pendingCancel
            )
            await user.broker.say([
                .ordersSnapshot(
                    accountId: account,
                    open: user.store.liveOpenOrders + [onItsWay, held, cancelling],
                    completed: user.store.liveCompletedOrders
                )
            ])
            try #require(await user.waits {
                let ids = Set(self.drawnWorkingOrderIds(tv))
                return ids.contains(onItsWay.id) && ids.contains(held.id) && ids.contains(cancelling.id)
            }, "Synthetic onItsWay, held, and cancelling orders must be drawn in Orders")

            let cases: [(label: String, orderId: String)] = [
                ("onItsWay", onItsWay.id),
                ("held", held.id),
                ("cancelling", cancelling.id),
                ("uncertain", uncertainId),
                ("refusedCancel", refusedOrderId)
            ]

            for entry in cases {
                await user.store.navigate(to: .portfolio)
                user.store.selectPortfolioTab(.orders)
                user.store.setPortfolioOrderSymbolFilter(nil)
                await user.settle()

                let row = try #require(
                    tv.portfolioViewModel.ordersTab.workingRows.first { $0.orderId == entry.orderId },
                    "\(entry.label) must stand in workingRows"
                )
                let enabledSpecs = row.contextMenuItems.filter { $0.title != "-" && !$0.title.isEmpty && $0.isEnabled }
                #expect(!enabledSpecs.isEmpty, "\(entry.label) must have enabled context menu items")

                for spec in enabledSpecs {
                    await user.store.navigate(to: .portfolio)
                    user.store.selectPortfolioTab(.orders)
                    user.store.setPortfolioOrderSymbolFilter(nil)
                    if user.store.overlays.isPeekOpen {
                        await user.press(.space)
                        #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))
                    }
                    await user.settle()

                    let captionOff = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
                    let rowIdx = try #require(tv.portfolioViewModel.ordersTab.workingRows.firstIndex { $0.orderId == entry.orderId })
                    let ordersTV = tv.ordersTableView
                    ordersTV.scrollRowToVisible(rowIdx + captionOff)
                    await user.settle()
                    let rect = ordersTV.rect(ofRow: rowIdx + captionOff)
                    let pt = pointInWindow(from: ordersTV, point: CGPoint(x: rect.minX + 60, y: rect.midY), user: user)
                    try await user.rightClick(.at(pt.x, pt.y))
                    #expect(await user.nowSees(.kind(KeelMenuView.self)), "\(entry.label) menu must open for \(spec.title)")

                    try await user.click(.row(spec.title, in: KeelMenuView.self))
                    await user.settle()

                    let actionPrefix = TradeMenuSpecCodec.actionIdentifier(from: spec.id).split(separator: "-", maxSplits: 1).first.map(String.init) ?? ""
                    switch actionPrefix {
                    case "ql":
                        #expect(user.store.overlays.isPeekOpen, "\(entry.label): Quick Look must open Peek")
                        await user.press(.space)
                        #expect(await user.nowMisses(.kind(PeekCommandBarView.self)))
                    case "mod":
                        #expect(await user.nowSees(.kind(ModifyOrderPopover.self)), "\(entry.label): Modify must open popover")
                        #expect(user.store.portfolioState.modifyPopoverOrderId == entry.orderId)
                        await user.press(.escape)
                        #expect(await user.nowMisses(.kind(ModifyOrderPopover.self)))
                    case "cancel":
                        #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)), "\(entry.label): Cancel must open alert")
                        #expect(user.store.overlays.confirmationAlert?.kind == .cancelSingleOrder(orderId: entry.orderId))
                        await user.press(.escape)
                        #expect(await user.nowMisses(.kind(KeelConfirmationAlertView.self)))
                    case "alert":
                        #expect(user.store.overlays.sheet?.id == "alertwin", "\(entry.label): Add Alert must open alert sheet")
                        user.store.closeSheet("alertwin")
                        await user.settle()
                    case "chart":
                        #expect(user.store.navigation.page == .trade, "\(entry.label): Show on Chart must open Trade")
                        #expect(user.store.navigation.activeSymbol == row.underlyingSymbol)
                        await user.store.navigate(to: .portfolio)
                        await user.settle()
                    case "filter":
                        #expect(tv.portfolioViewModel.ordersTab.symbolFilter == row.underlyingSymbol, "\(entry.label): Show Only must filter symbol")
                        user.store.setPortfolioOrderSymbolFilter(nil)
                        await user.settle()
                    default:
                        Issue.record("Unexpected enabled menu action \(spec.id) on \(entry.label)")
                    }
                }
            }
            // Clear unconfirmed state cleanly before closing.
            try await user.broker.endSilence(arrives: true)
            await user.settle()
        }
    }

    // MARK: - Second Round Item 6: Activating click presses nothing & second click of activating double click counts as single

    @Test("Second round 6: click bringing Keel to front presses nothing, acceptsFirstMouse is false across table/overlay/glass, and activating double click counts as single")
    func activatingClickPressesNothingAndSecondClickCountsAsSingle() async throws {
        // Part A: Another application is in front (standalone MainWindowController outside AppUser where NSApp is inactive).
        do {
            OffscreenRenderer.prepareHeadlessApplication()
            let clock = TestClock()
            let broker = SimulatedBroker(clock: clock)
            let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker)
            defer { try? FileManager.default.removeItem(at: root) }
            try await store.start()
            let controller = MainWindowController(store: store, createLiveWindow: true)
            let window = try #require(controller.window)
            window.setFrame(CGRect(x: 40, y: 40, width: 1440, height: 900), display: false)
            store.selectPortfolioTab(.orders)
            controller.syncFromStore()
            let tv = controller.portfolioPageViewController.tableView
            let ordersTV = tv.ordersTableView
            let firstOrderId = try #require(tv.portfolioViewModel.ordersTab.workingRows.first?.orderId)
            store.setSelection(.order(id: firstOrderId))
            controller.syncFromStore()
            window.contentView?.layoutSubtreeIfNeeded()

            let capOff = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
            let canBody = try #require(findOverlayBody(in: ordersTV.rowActionsOverlay, table: ordersTV, row: capOff) { $0.contains("can") })
            let canInTable = ordersTV.convert(canBody.bounds, from: canBody)
            let canInWindow = ordersTV.convert(CGPoint(x: canInTable.midX, y: canInTable.midY), to: nil)
            let content = try #require(window.contentView)
            let hit = try #require(content.hitTest(canInWindow))

            let down = try #require(NSEvent.mouseEvent(
                with: .leftMouseDown, location: canInWindow, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1
            ))
            let up = try #require(NSEvent.mouseEvent(
                with: .leftMouseUp, location: canInWindow, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 2, clickCount: 1, pressure: 0
            ))

            // Prove acceptsFirstMouse is false across table, overlay, every glass body, content view, and hit target.
            #expect(!ordersTV.acceptsFirstMouse(for: down), "PortfolioCanvasNSTableView.acceptsFirstMouse must be false")
            #expect(!ordersTV.rowActionsOverlay.acceptsFirstMouse(for: down), "PortfolioRowActionsOverlayView.acceptsFirstMouse must be false")
            for body in ordersTV.rowActionsOverlay.bodiesById.values {
                #expect(!body.acceptsFirstMouse(for: down), "KeelGlassBody.acceptsFirstMouse must be false")
                #expect(!body.contentView.acceptsFirstMouse(for: down), "KeelGlassContentView.acceptsFirstMouse must be false")
            }
            #expect(!hit.acceptsFirstMouse(for: down), "Hit view over row button must not accept first mouse")

            // Send activating click through NSWindow.sendEvent while app/window is inactive.
            tv.resetPerformedControlCount()
            window.sendEvent(down)
            window.sendEvent(up)
            controller.syncFromStore()
            #expect(store.overlays.confirmationAlert == nil, "Activating click over Cancel must not open confirmation alert")
            #expect(tv.performedControlCount == 0, "Activating click must set off no control")
            #expect(!ordersTV.hasActivePress, "Activating click must leave no active press behind")
            // A stray mouseUp delivered directly to the hit view must also do nothing.
            hit.mouseUp(with: up)
            controller.syncFromStore()
            #expect(store.overlays.confirmationAlert == nil)
            #expect(tv.performedControlCount == 0)

            await controller.shutdown()
            window.contentView = nil
            window.close()
            await store.shutdown()
        }

        // Part B: Another window of Keel (Settings) has the keyboard, then main window comes to front.
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let mainWindow = user.window
            let tv = table(user)
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            let ordersTV = tv.ordersTableView
            let capOff = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
            let working = tv.portfolioViewModel.ordersTab.workingRows
            #expect(working.count >= 2)
            let ord0Id = working[0].orderId
            let ord1Id = working[1].orderId
            user.store.setSelection(.order(id: ord0Id))
            await user.settle()

            let canBody = try #require(findOverlayBody(in: ordersTV.rowActionsOverlay, table: ordersTV, row: capOff) { $0.contains("can") })
            let canInTable = ordersTV.convert(canBody.bounds, from: canBody)
            let canInMainWindow = ordersTV.convert(CGPoint(x: canInTable.midX, y: canInTable.midY), to: nil)

            // Open Settings window and give it the keyboard so mainWindow is NOT key.
            await user.press(",", .command)
            let settingsWindow = try #require(await user.opensWindow("settings"))
            await user.turns(to: settingsWindow)
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: mainWindow)
            await user.settle()

            #expect(!mainWindow.isKeyWindow, "Main window must not be key while Settings has focus")
            let down = try #require(NSEvent.mouseEvent(
                with: .leftMouseDown, location: canInMainWindow, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: mainWindow.windowNumber,
                context: nil, eventNumber: 20, clickCount: 1, pressure: 1
            ))
            let up = try #require(NSEvent.mouseEvent(
                with: .leftMouseUp, location: canInMainWindow, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: mainWindow.windowNumber,
                context: nil, eventNumber: 21, clickCount: 1, pressure: 0
            ))

            #expect(!ordersTV.acceptsFirstMouse(for: down))
            #expect(!ordersTV.rowActionsOverlay.acceptsFirstMouse(for: down))
            for body in ordersTV.rowActionsOverlay.bodiesById.values {
                #expect(!body.acceptsFirstMouse(for: down))
                #expect(!body.contentView.acceptsFirstMouse(for: down))
            }
            let mainContent = try #require(mainWindow.contentView)
            let mainHit = try #require(mainContent.hitTest(canInMainWindow))
            #expect(!mainHit.acceptsFirstMouse(for: down))

            // One click on main window's Cancel button while Settings has focus: presses nothing, leaves no press behind.
            tv.resetPerformedControlCount()
            mainWindow.sendEvent(down)
            mainWindow.sendEvent(up)
            await user.settle()
            #expect(user.store.overlays.confirmationAlert == nil)
            #expect(tv.performedControlCount == 0)
            #expect(!ordersTV.hasActivePress)
            mainHit.mouseUp(with: up)
            await user.settle()
            #expect(user.store.overlays.confirmationAlert == nil)

            // Second click of a double click that brings Keel's main window to the front counts as an ordinary first click!
            // (1) On Orders row 1: click 1 activates main window (absorbed), click 2 (clickCount == 2) selects row 1 without opening Modify!
            let row1Rect = ordersTV.rect(ofRow: capOff + 1)
            let row1InMain = ordersTV.convert(CGPoint(x: row1Rect.minX + 60, y: row1Rect.midY), to: nil)
            let actDown1 = try #require(NSEvent.mouseEvent(
                with: .leftMouseDown, location: row1InMain, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: mainWindow.windowNumber,
                context: nil, eventNumber: 30, clickCount: 1, pressure: 1
            ))
            let actUp1 = try #require(NSEvent.mouseEvent(
                with: .leftMouseUp, location: row1InMain, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: mainWindow.windowNumber,
                context: nil, eventNumber: 31, clickCount: 1, pressure: 0
            ))
            mainWindow.sendEvent(actDown1)
            mainWindow.sendEvent(actUp1)
            // Main window comes to the front after click 1.
            await user.turns(to: mainWindow)
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: mainWindow)
            await user.settle()

            let secondClickTopLeft = CGPoint(x: row1InMain.x, y: mainWindow.frame.height - row1InMain.y)
            try await pressAndReleaseAtCurrentSpot(secondClickTopLeft, in: user, clicks: 2)
            #expect(user.store.selection == .order(id: ord1Id), "Second click of activating double click must select the row")
            #expect(user.store.overlays.popover == nil, "Second click of activating double click on Orders must count as a single click, not open Modify")

            // (2) On Positions row 1: same — second click (clickCount == 2) after focus loss counts as single click, not Trade!
            user.store.selectPortfolioTab(.positions)
            await user.settle()
            let posTV = tv.positionsTableView
            let pos1Id = try #require(tv.portfolioViewModel.positionsTab.rows[1].positionId)
            let pos1Rect = posTV.rect(ofRow: 1)
            let pos1InMain = posTV.convert(CGPoint(x: pos1Rect.minX + 30, y: pos1Rect.midY), to: nil)
            await user.turns(to: settingsWindow)
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: mainWindow)
            await user.settle()
            let posActDown = try #require(NSEvent.mouseEvent(
                with: .leftMouseDown, location: pos1InMain, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: mainWindow.windowNumber,
                context: nil, eventNumber: 40, clickCount: 1, pressure: 1
            ))
            #expect(!posTV.orderChipsOverlay.acceptsFirstMouse(for: posActDown))
            for body in posTV.orderChipsOverlay.bodiesById.values {
                #expect(!body.acceptsFirstMouse(for: posActDown))
                #expect(!body.contentView.acceptsFirstMouse(for: posActDown))
            }
            mainWindow.sendEvent(posActDown)
            await user.turns(to: mainWindow)
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: mainWindow)
            await user.settle()
            let posSecondTopLeft = CGPoint(x: pos1InMain.x, y: mainWindow.frame.height - pos1InMain.y)
            try await pressAndReleaseAtCurrentSpot(posSecondTopLeft, in: user, clicks: 2)
            #expect(user.store.selection == .position(id: pos1Id), "Second click of activating double click on Positions must select the row")
            #expect(user.store.navigation.page == .portfolio, "Second click of activating double click on Positions must not open Trade")
        }
    }

    // MARK: - Round 4: Order Chip Overlay (A145 + A166 Unification)

    private func findChipBody(
        in posTV: PortfolioCanvasNSTableView,
        row: Int
    ) -> KeelGlassBody? {
        let rowRect = posTV.rect(ofRow: row)
        return posTV.orderChipsOverlay.bodiesById.values.first { body in
            let frameInTable = posTV.convert(body.bounds, from: body)
            return rowRect.intersects(frameInTable)
        }
    }

    @Test("Round 4: order chip overlay follows A166 safety (move mid-press, slide under resting pointer 0.6s, replaced first order via pointer and VoiceOver)")
    func orderChipOverlaySafetyAndReplacedOrder() async throws {
        // 1. Chip whose row moves between mouseDown and mouseUp does nothing; overlay keys carry row identity, not row index; acceptsFirstMouse is false.
        try await AppUser.opensKeel(width: 1200, height: 800) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView
            let account = try #require(user.store.shownAccount)
            try #require(await user.waits { !tv.needsLayout && !posTV.orderChipsOverlay.bodiesById.isEmpty })

            // Verify overlay keys use entity identity (no row-index prefix).
            for (key, _) in posTV.orderChipsOverlay.bodiesById {
                #expect(!key.hasPrefix("chip:"), "Order chip overlay key must use row identity, not row index: \(key)")
                #expect(key.hasPrefix("positions:position:") && key.hasSuffix("::order-chip"), "Unexpected chip key: \(key)")
            }

            let aaplIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.kind == .position && $0.underlyingSymbol == "AAPL" })
            #expect(aaplIdx >= 1)
            let aaplBody = try #require(findChipBody(in: posTV, row: aaplIdx))
            let aaplLocal = posTV.convert(CGPoint(x: aaplBody.bounds.midX, y: aaplBody.bounds.midY), from: aaplBody)
            #expect(posTV.orderChipsOverlay.containsChip(at: aaplLocal))
            let chipWinTopLeft = CGPoint(x: user.place(of: aaplBody).midX, y: user.place(of: aaplBody).midY)
            try await user.hover(over: .at(chipWinTopLeft.x, chipWinTopLeft.y))

            tv.resetPerformedControlCount()
            let withoutNvda = user.store.effectivePositions.filter { $0.contract.symbol != "NVDA" }
            let expectedAfterDrop = tv.portfolioViewModel.positionsTab.rows
                .filter { $0.kind == .position && $0.underlyingSymbol != "NVDA" }
                .map(\.id)
            try await pressAndReleaseAtCurrentSpot(chipWinTopLeft, in: user) {
                #expect(tv.portfolioViewModel.activeTab == .positions, "Pressing order chip must not act on mouseDown")
                #expect(tv.performedControlCount == 0)
                await user.broker.say([.positionsUpdated(accountId: account, positions: withoutNvda)])
                try #require(await user.waits {
                    !tv.needsLayout
                        && tv.portfolioViewModel.positionsTab.rows.filter { $0.kind == .position }.map(\.id) == expectedAfterDrop
                })
            }
            #expect(tv.portfolioViewModel.activeTab == .positions, "Chip whose row moved between press and release must do nothing")
            #expect(tv.performedControlCount == 0)
        }

        // 2. Chip's row slides under a resting pointer: hover clears, nothing happens for 0.6s, acts after 0.61s.
        try await AppUser.opensKeel(width: 1200, height: 800) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView
            let account = try #require(user.store.shownAccount)
            try #require(await user.waits { !tv.needsLayout && !posTV.orderChipsOverlay.bodiesById.isEmpty })

            let aaplIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.kind == .position && $0.underlyingSymbol == "AAPL" })
            #expect(aaplIdx == 1)
            let aaplBody = try #require(findChipBody(in: posTV, row: aaplIdx))
            let aaplChipInTable = posTV.convert(aaplBody.bounds, from: aaplBody)
            let row0Rect = posTV.rect(ofRow: 0)
            let restLocal = CGPoint(x: aaplChipInTable.midX, y: row0Rect.midY)
            let restTopLeft = pointInWindow(from: posTV, point: restLocal, user: user)

            try await user.hover(over: .at(restTopLeft.x, restTopLeft.y))
            let withoutNvda = user.store.effectivePositions.filter { $0.contract.symbol != "NVDA" }
            let expectedAfterDrop = tv.portfolioViewModel.positionsTab.rows
                .filter { $0.kind == .position && $0.underlyingSymbol != "NVDA" }
                .map(\.id)
            let tBefore = user.clock.now
            await user.broker.say([.positionsUpdated(accountId: account, positions: withoutNvda)])
            try #require(await user.waits {
                !tv.needsLayout
                    && tv.portfolioViewModel.positionsTab.rows.filter { $0.kind == .position }.map(\.id) == expectedAfterDrop
                    && posTV.orderChipsOverlay.containsChip(at: restLocal)
            })
            let tAfter = user.clock.now
            #expect(tv.hoveredRowKey == nil, "Chip sliding under resting pointer must clear hover")
            #expect(tv.isControlPressGuarded, "Chip sliding under resting pointer must arm 0.6s guard")

            let elapsed = user.clock.now.timeIntervalSince(tBefore)
            let to590 = max(0, Int(((0.59 - elapsed) * 1000).rounded(.down)))
            user.clock.advance(by: .milliseconds(to590))
            tv.resetPerformedControlCount()
            try await pressAndReleaseAtCurrentSpot(restTopLeft, in: user)
            #expect(tv.portfolioViewModel.activeTab == .positions, "Chip under resting pointer must do nothing at 0.59s")
            #expect(tv.performedControlCount == 0)

            let toExpire = max(20, Int(((tAfter.addingTimeInterval(0.62).timeIntervalSince(user.clock.now)) * 1000).rounded(.up)))
            user.clock.advance(by: .milliseconds(toExpire))
            #expect(!tv.isControlPressGuarded)
            try await pressAndReleaseAtCurrentSpot(restTopLeft, in: user)
            try #require(await user.waits { tv.portfolioViewModel.activeTab == .orders && !tv.needsLayout })
            #expect(tv.portfolioViewModel.ordersTab.symbolFilter == "AAPL")
            #expect(tv.performedControlCount == 1)
        }

        // 3. First working order of the position replaced behind the same chip text and frame:
        // both VoiceOver (fresh and earlier-fetched button) and pointer lead to the NEW order.
        try await AppUser.opensKeel(width: 1200, height: 800) { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView
            let account = try #require(user.store.shownAccount)
            try #require(await user.waits { !tv.needsLayout && !posTV.orderChipsOverlay.bodiesById.isEmpty })

            let nvdaIdx = try #require(tv.portfolioViewModel.positionsTab.rows.firstIndex { $0.kind == .position && $0.underlyingSymbol == "NVDA" })
            let nvdaRowBefore = tv.portfolioViewModel.positionsTab.rows[nvdaIdx]
            let oldOrderId = try #require(nvdaRowBefore.primaryWorkingOrderId)
            let oldChipText = try #require(nvdaRowBefore.workingOrderChipText)
            let oldOrder = try #require(user.store.liveOpenOrders.first { $0.id == oldOrderId })
            let oldBody = try #require(findChipBody(in: posTV, row: nvdaIdx))
            let oldFrame = posTV.convert(oldBody.bounds, from: oldBody)

            let earlierVOChip = try #require(
                (posTV.accessibilityChildren() ?? [])
                    .compactMap { $0 as? NSAccessibilityElement }
                    .first { $0.accessibilityRole() == .button && $0.accessibilityLabel() == oldChipText }
            )

            let replacement = try Order(
                id: "a166-nvda-replacement",
                orderId: 99166,
                accountId: oldOrder.accountId,
                contract: oldOrder.contract,
                side: oldOrder.side,
                orderType: oldOrder.orderType,
                totalQuantity: oldOrder.totalQuantity,
                filledQuantity: oldOrder.filledQuantity,
                limitPrice: oldOrder.limitPrice,
                auxPrice: oldOrder.auxPrice,
                tif: oldOrder.tif,
                status: oldOrder.status
            )
            let nextOpen = user.store.liveOpenOrders.map { $0.id == oldOrderId ? replacement : $0 }
            await user.broker.say([.ordersSnapshot(accountId: account, open: nextOpen, completed: user.store.liveCompletedOrders)])
            try #require(await user.waits {
                !tv.needsLayout
                    && tv.portfolioViewModel.positionsTab.rows.first(where: { $0.kind == .position && $0.underlyingSymbol == "NVDA" })?.primaryWorkingOrderId == replacement.id
            })

            let nvdaRowAfter = try #require(tv.portfolioViewModel.positionsTab.rows.first { $0.kind == .position && $0.underlyingSymbol == "NVDA" })
            #expect(nvdaRowAfter.workingOrderChipText == oldChipText)
            let newBody = try #require(findChipBody(in: posTV, row: nvdaIdx))
            #expect(posTV.convert(newBody.bounds, from: newBody) == oldFrame, "Chip frame stayed the same while first order changed")

            // (a) VoiceOver freshly queried button leads to the NEW order.
            let freshVOChip = try #require(
                (posTV.accessibilityChildren() ?? [])
                    .compactMap { $0 as? NSAccessibilityElement }
                    .first { $0.accessibilityRole() == .button && $0.accessibilityLabel() == oldChipText }
            )
            #expect(freshVOChip.accessibilityPerformPress())
            try #require(await user.waits { tv.portfolioViewModel.activeTab == .orders && !tv.needsLayout })
            #expect(tv.portfolioViewModel.ordersTab.symbolFilter == "NVDA")
            #expect(user.store.selection == .order(id: replacement.id), "VoiceOver must select replacement order \(replacement.id)")

            // (b) Return to Positions; even an earlier-fetched VoiceOver chip element leads to the NEW order.
            user.store.setPortfolioOrderSymbolFilter(nil)
            user.store.setSelection(.position(id: "AAPL"))
            user.store.selectPortfolioTab(.positions)
            try #require(await user.waits {
                tv.portfolioViewModel.activeTab == .positions && !tv.needsLayout && !posTV.orderChipsOverlay.bodiesById.isEmpty
            })
            #expect(earlierVOChip.accessibilityPerformPress())
            try #require(await user.waits { tv.portfolioViewModel.activeTab == .orders && !tv.needsLayout })
            #expect(tv.portfolioViewModel.ordersTab.symbolFilter == "NVDA")
            #expect(user.store.selection == .order(id: replacement.id), "Earlier VoiceOver chip element must also resolve to replacement order \(replacement.id)")

            // (c) Return to Positions; pointer click leads to the NEW order.
            user.store.setPortfolioOrderSymbolFilter(nil)
            user.store.setSelection(.position(id: "AAPL"))
            user.store.selectPortfolioTab(.positions)
            try #require(await user.waits {
                tv.portfolioViewModel.activeTab == .positions && !tv.needsLayout && !posTV.orderChipsOverlay.bodiesById.isEmpty
            })
            user.clock.advance(by: .milliseconds(650))
            let pointerBody = try #require(findChipBody(in: posTV, row: nvdaIdx))
            let pointerTopLeft = CGPoint(x: user.place(of: pointerBody).midX, y: user.place(of: pointerBody).midY)
            try await user.click(.at(pointerTopLeft.x, pointerTopLeft.y))
            try #require(await user.waits { tv.portfolioViewModel.activeTab == .orders && !tv.needsLayout })
            #expect(tv.portfolioViewModel.ordersTab.symbolFilter == "NVDA")
            #expect(user.store.selection == .order(id: replacement.id), "Pointer click must select replacement order \(replacement.id)")
        }
    }

    @Test("Performance: moving pointer over Portfolio table and receiving new prices stay lean")
    func pointerMoveAndPriceTickCost() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let tv = table(user)
            let posTV = tv.positionsTableView
            let overlay = posTV.rowActionsOverlay
            let content = try #require(user.window.contentView)
            content.layoutSubtreeIfNeeded()
            content.displayIfNeeded()

            // Select row 0 and hover row 1 so overlay is active before ticking prices
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            try await user.hover(over: .row("AAPL", in: PortfolioTableView.self))
            content.displayIfNeeded()

            // 1. Measure 50 price ticks on Positions
            overlay.resetCounters()
            let tickStart = ContinuousClock.now
            for _ in 0..<50 {
                await user.store.stepSimulatedTick(count: 1)
                await user.settle()
            }
            let tickElapsed = tickStart.duration(to: .now)
            #expect(overlay.layoutOrMoveCount == 0, "Price ticks must not move/layout overlay bodies")
            #expect(overlay.drawScheduleCount == 0, "Price ticks must not redraw overlay bodies")

            // 2. Measure 200 pointer moves sweeping across Positions rows
            let rowsCount = max(1, posTV.numberOfRows)
            let moveStart = ContinuousClock.now
            for i in 0..<200 {
                let r = i % rowsCount
                let rect = posTV.rect(ofRow: r)
                let xFrac = CGFloat((i * 17) % 100) / 100.0
                let localPt = CGPoint(x: rect.minX + 10 + (rect.width - 20) * xFrac, y: rect.midY)
                let winPt = posTV.convert(localPt, to: nil)
                if let ev = NSEvent.mouseEvent(
                    with: .mouseMoved,
                    location: winPt,
                    modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: user.window.windowNumber,
                    context: nil,
                    eventNumber: i,
                    clickCount: 0,
                    pressure: 0
                ) {
                    posTV.mouseMoved(with: ev)
                }
            }
            let moveElapsed = moveStart.duration(to: .now)
            let moveUs = Double(moveElapsed.components.seconds) * 1e6 + Double(moveElapsed.components.attoseconds) / 1e12
            let tickUs = Double(tickElapsed.components.seconds) * 1e6 + Double(tickElapsed.components.attoseconds) / 1e12
            print(String(format: "A166_PERF move_per_event_us=%.1f tick_per_step_us=%.1f", moveUs / 200.0, tickUs / 50.0))
        }
    }
}
