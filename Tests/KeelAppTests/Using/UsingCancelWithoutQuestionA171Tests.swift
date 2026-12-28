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

/// A171: while Keel does not ask before a cancel (`Do not ask again today`), one press cancels one order, and never another one than
/// the one that was pointed at. Every test counts what reached the broker, not only what the window shows.
@Suite("Using the app: A171 cancelling without a question", .serialized)
@MainActor
struct UsingCancelWithoutQuestionA171Tests {
    // MARK: - Helpers

    private func table(_ user: AppUser) -> PortfolioTableView { user.controller.portfolioPageViewController.tableView }
    private func bar(_ user: AppUser) -> PeekCommandBarView { user.controller.peekContainerController.commandBarView }
    private func target(_ user: AppUser) -> PeekResolvedTarget { user.controller.peekContainerController.viewModel.target }
    private func drawnOrders(_ user: AppUser) -> [String] { table(user).portfolioViewModel.ordersTab.workingRows.map(\.orderId) }

    /// Whether the question has nothing more to say of it: only such an order goes without one.
    private func isPlain(_ id: String, _ user: AppUser) -> Bool {
        user.store.liveOpenOrders.first { $0.id == id }.map { user.store.warningBeforeCancel(of: $0) == .none } ?? false
    }

    /// The orders that nobody has asked the broker to cancel.
    private func uncancelled(_ user: AppUser) async -> Set<String> {
        guard let account = user.store.shownAccount else { return [] }
        return Set(await user.broker.openOrders(of: account).filter { $0.status.isWorking && $0.status != .pendingCancel }.map(\.id))
    }

    /// The broker carries out the cancels that have reached it, and the window shows it.
    private func brokerAnswers(_ user: AppUser, gone id: String) async throws {
        await user.broker.stepTick()
        try #require(await user.waits {
            !user.store.liveOpenOrders.contains { $0.id == id && $0.status.isWorking }
                && !self.drawnOrders(user).contains(id)
                && !self.table(user).portfolioViewModel.positionsTab.rows.contains { $0.orderId == id }
                && !self.table(user).needsLayout
        }, "The cancelled order \(id) must leave the window")
    }

    @discardableResult
    private func placeOrder(_ symbol: String, _ quantity: Int, limit: Double = 20, in user: AppUser) async throws -> String {
        let held = user.store.effectivePositions.first { $0.contract.symbol == symbol && $0.contract.kind != .option }?.contract
        let contract = try held ?? Contract.stock(symbol)
        return try await user.store.placeOrder(
            BrokerOrderRequest(contract: contract, side: .buy, orderType: "LMT", quantity: quantity, limitPrice: limit, tif: .gtc)
        ).id
    }

    /// The person has confirmed one cancel with the tick: from now on Keel does not ask.
    private func noQuestionToday(_ user: AppUser) async throws {
        let id = try await placeOrder("NVDA", 1, in: user)
        try #require(await user.waits { user.store.liveOpenOrders.contains { $0.id == id && $0.status.isWorking } })
        #expect(user.store.askCancelOrder(id: id))
        user.store.setConfirmationAlertSuppression(true)
        let alert = try #require(user.store.overlays.confirmationAlert)
        await user.store.answerConfirmationAlert(id: alert.id, buttonIndex: try #require(alert.buttons.firstIndex { $0.role == .destructive }))
        try await brokerAnswers(user, gone: id)
        try #require(user.store.isCancelAlertResting)
        user.clock.advance(by: .milliseconds(650))
        await user.settle()
    }

    /// Orders with enough rows of Keel's own, and no question today.
    private func opensOrders(
        width: CGFloat = 1440, height: CGFloat = 900, _ work: @MainActor (AppUser) async throws -> Void
    ) async throws {
        try await AppUser.opensKeel(width: width, height: height) { user in
            user.marketMoves = false
            for (index, symbol) in ["NVDA", "NVDA", "AAPL", "MSFT", "NVDA", "AAPL"].enumerated() {
                try await placeOrder(symbol, 10 + index, limit: 20 + Double(index), in: user)
            }
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            try await noQuestionToday(user)
            try await work(user)
        }
    }

    /// On Positions an order without a position has a row, with `Cancel…`, while the table is edited.
    private func opensLoneOrders(_ user: AppUser) async throws -> [String] {
        for (index, symbol) in ["QQQ", "SPY", "AMZN", "GOOGL", "TSLA", "NFLX"].enumerated()
        where !user.store.effectivePositions.contains(where: { $0.contract.symbol == symbol }) { try await placeOrder(symbol, 5 + index, in: user) }
        user.store.selectPortfolioTab(.positions)
        user.store.setPortfolioInlineEditMode(true)
        await user.settle()
        let ids = loneOrders(user)
        try #require(ids.count >= 3, "\(table(user).portfolioViewModel.positionsTab.rows.map(\.kind))")
        table(user).positionsTableView.scrollRowToVisible(table(user).positionsTableView.numberOfRows - 1)
        await user.settle()
        user.clock.advance(by: .milliseconds(650))
        return ids
    }

    private func loneOrders(_ user: AppUser) -> [String] {
        table(user).portfolioViewModel.positionsTab.rows
            .filter { $0.kind == .loneWorkingOrder && $0.hoverActions.last?.isEnabled == true }.compactMap(\.orderId)
    }

    private func loneCancelButton(ofOrder id: String, _ user: AppUser) async throws -> Spot {
        // Its buttons stand in a line of their own, and only in the chosen row.
        user.store.setSelection(.order(id: id))
        await user.settle()
        user.clock.advance(by: .milliseconds(650))
        let list = table(user).positionsTableView
        let row = try #require(table(user).portfolioViewModel.positionsTab.rows.firstIndex { $0.kind == .loneWorkingOrder && $0.orderId == id })
        let middle = place(inRow: row, of: list, user)
        try await user.hover(over: .at(middle.x, middle.y))
        return spot(try #require(cancelBody(inRow: row, of: list), "Cancel… of the lone order \(id) must be drawn"), user)
    }

    private func spot(_ view: NSView, _ user: AppUser) -> Spot { .at(user.place(of: view).midX, user.place(of: view).midY) }

    private func rowIndex(ofOrder id: String, _ user: AppUser) throws -> Int {
        let model = table(user).portfolioViewModel
        return try #require(model.ordersTab.workingRows.firstIndex { $0.orderId == id }) + (model.ordersTab.caption != nil ? 1 : 0)
    }

    private func place(inRow row: Int, x: CGFloat? = nil, of table: PortfolioCanvasNSTableView, _ user: AppUser) -> CGPoint {
        let whole = table.rect(ofRow: row), seen = whole.intersection(table.visibleRect), rect = seen.isEmpty ? whole : seen
        let point = table.convert(CGPoint(x: x ?? rect.midX, y: rect.midY), to: nil)
        return CGPoint(x: point.x, y: user.window.frame.height - point.y)
    }

    private func cancelBody(inRow row: Int, of table: PortfolioCanvasNSTableView) -> KeelGlassBody? {
        table.rowActionsOverlay.bodiesById.first { key, body in
            (key.contains("can:") || key.contains("pf-wc-")) && table.rect(ofRow: row).intersects(table.convert(body.bounds, from: body))
        }?.value
    }

    /// Points at a row of Orders and finds its `Cancel…`.
    private func cancelButton(ofOrder id: String, _ user: AppUser) async throws -> Spot {
        let orders = table(user).ordersTableView, row = try rowIndex(ofOrder: id, user)
        let middle = place(inRow: row, of: orders, user)
        try await user.hover(over: .at(middle.x, middle.y))
        return spot(try #require(cancelBody(inRow: row, of: orders), "Cancel… of order \(id) must be drawn"), user)
    }

    private func previewButton(_ id: String, _ user: AppUser) throws -> CGPoint {
        bar(user).layoutSubtreeIfNeeded()
        let rect = try #require(bar(user).buttonHitRects.first { $0.button.id == id }?.rect, "The preview must have the button \(id)")
        let point = bar(user).convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
        return CGPoint(x: point.x, y: user.window.frame.height - point.y)
    }

    private func opensPreview(ofOrder id: String, _ user: AppUser) async throws {
        user.store.setSelection(.order(id: id))
        await user.settle()
        if !user.store.overlays.isPeekOpen { await user.press(.space) }
        try #require(await user.waits { if case .workingOrder(id, _) = self.target(user) { true } else { false } })
        user.clock.advance(by: .milliseconds(650))
        await user.settle()
    }

    enum Answer: CaseIterable { case betweenTheClicks, whileTheSecondIsDown, afterBoth }

    /// A double click, with the answer of the broker at one of three moments.
    private func doubleClicks(
        _ spot: Spot, cancelling id: String, _ answer: Answer, isSlow: Bool = false, _ user: AppUser
    ) async throws {
        if isSlow {
            // Too slow for a double click of macOS: two single ones, a fifth of a second apart, and the pointer rests.
            guard case .point(let point) = spot.way else { return }
            try await user.click(spot)
            if answer == .betweenTheClicks { try await brokerAnswers(user, gone: id) }
            user.clock.advance(by: .milliseconds(200))
            try restingPress(at: point, user)
            await user.settle()
            if answer != .betweenTheClicks { try await brokerAnswers(user, gone: id) }
            await user.broker.stepTick()
            await user.settle()
            return
        }
        let answers: @MainActor () async throws -> Void = { try await self.brokerAnswers(user, gone: id) }
        try await user.doubleClick(
            spot, between: answer == .betweenTheClicks ? answers : nil, whileDown: answer == .whileTheSecondIsDown ? answers : nil
        )
        if answer == .afterBoth { try await brokerAnswers(user, gone: id) }
        await user.broker.stepTick()
        await user.settle()
    }

    private func expectsOnly(
        _ ids: Set<String>, goneFrom before: Set<String>, _ words: String, _ user: AppUser, sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        await user.settle()
        let gone = before.subtracting(await uncancelled(user))
        #expect(gone == ids, "\(words): cancelled at the broker", sourceLocation: sourceLocation)
        #expect(user.store.overlays.confirmationAlert == nil, "\(words): no question", sourceLocation: sourceLocation)
    }

    // MARK: - 1. One press, one order

    @Test("A double click on Cancel… of a row of Orders cancels that order alone", arguments: Answer.allCases)
    func doubleClickOnOrders(_ answer: Answer) async throws {
        try await opensOrders { user in
            for _ in 0..<2 {
                let id = drawnOrders(user)[1], before = await uncancelled(user)
                let button = try await cancelButton(ofOrder: id, user)
                try await doubleClicks(button, cancelling: id, answer, user)
                await expectsOnly([id], goneFrom: before, "Orders, \(answer)", user)
                user.clock.advance(by: .milliseconds(650))
            }
        }
    }

    @Test("A double click on Cancel… of an order without a position on Positions cancels that order alone", arguments: Answer.allCases)
    func doubleClickOnPositions(_ answer: Answer) async throws {
        try await opensOrders { user in
            let id = try await opensLoneOrders(user)[0], before = await uncancelled(user)
            let button = try await loneCancelButton(ofOrder: id, user)
            try await doubleClicks(button, cancelling: id, answer, user)
            await expectsOnly([id], goneFrom: before, "Positions, \(answer)", user)
        }
    }

    @Test("A double click on Cancel Order… of the preview cancels the order shown alone", arguments: Answer.allCases)
    func doubleClickOnPreview(_ answer: Answer) async throws {
        try await opensOrders { user in
            let id = drawnOrders(user)[1], before = await uncancelled(user)
            try await opensPreview(ofOrder: id, user)
            let point = try previewButton("cmd-cancel", user)
            try await doubleClicks(.at(point.x, point.y), cancelling: id, answer, user)
            await expectsOnly([id], goneFrom: before, "Preview, \(answer)", user)
        }
    }

    @Test("A double click on Cancel Order… of a menu does not reach the button of the row behind the menu", arguments: Answer.allCases, [false, true])
    func doubleClickOnMenu(_ answer: Answer, isSlow: Bool) async throws {
        try await opensOrders { user in
            let orders = table(user).ordersTableView
            let id = try #require(drawnOrders(user).first { isPlain($0, user) }), before = await uncancelled(user)
            // Where the buttons of the rows stand.
            guard case .point(let column) = try await cancelButton(ofOrder: id, user).way else { return }
            let row = try rowIndex(ofOrder: id, user)
            var hits = 0
            // The menu opens at the pointer: moved a little, its line lies on the button of a row further down.
            for shift in stride(from: CGFloat(-40), through: 0, by: 10) where hits == 0 {
                let start = place(inRow: row, of: orders, user)
                try await user.rightClick(.at(column.x + shift, start.y))
                let line = try await user.frame(of: .row("Cancel Order\u{2026}", in: KeelMenuView.self))
                let inTable = orders.convert(CGPoint(x: line.midX, y: user.window.frame.height - line.midY), from: nil)
                let behind = orders.row(at: inTable)
                let drawn = drawnOrders(user), index = try #require(drawn.firstIndex(of: id)) + behind - row
                guard behind > row, let other = drawn.indices.contains(index) ? drawn[index] : nil else {
                    await user.press(.escape)
                    continue
                }
                // The row behind is the chosen one, so that its buttons stand there without the pointer.
                user.store.setSelection(.order(id: other))
                await user.settle()
                guard let body = cancelBody(inRow: behind, of: orders) else {
                    await user.press(.escape)
                    continue
                }
                let place = user.place(of: body).intersection(line)
                guard !place.isEmpty else {
                    await user.press(.escape)
                    continue
                }
                hits += 1
                user.clock.advance(by: .milliseconds(650))
                try await doubleClicks(.at(place.midX, place.midY), cancelling: id, answer, isSlow: isSlow, user)
                await expectsOnly([id], goneFrom: before, "Menu, \(answer), slow \(isSlow)", user)
            }
            #expect(hits == 1, "The line of the menu must lie on the button of a row")
        }
    }

    /// Finds a window in which `Cancel Order` of the question lies on `Cancel…` of the chosen row, and gives the place they share.
    /// Beside the docked preview the buttons of the rows stand nearly in the middle of the window.
    private func questionOverButton(asking id: String, _ user: AppUser) async throws -> (other: String, place: CGPoint)? {
        let orders = table(user).ordersTableView
        if !user.store.overlays.isPeekOpen { await user.press(.space) }
        var seen: [String] = []
        for width in stride(from: CGFloat(960), through: 1400, by: 20) {
            user.window.setFrame(CGRect(x: 40, y: 40, width: width, height: 640), display: false)
            await user.settle()
            for other in drawnOrders(user) where other != id {
                user.store.setSelection(.order(id: other))
                await user.settle()
                guard let button = cancelBody(inRow: try rowIndex(ofOrder: other, user), of: orders) else { continue }
                let place = user.place(of: button)
                guard place.midX > width / 2 - 140, place.midX < width / 2 + 140 else {
                    seen.append("\(Int(width)): \(Int(place.midX - width / 2))")
                    break
                }
                #expect(user.store.askCancelOrder(id: id))
                await user.settle()
                let answer = try #require(user.controller.questionForKeys?.buttonView(forId: "cancel"))
                let shared = user.place(of: answer).intersection(place)
                if shared.width > 6, shared.height > 6 { return (other, CGPoint(x: shared.midX, y: shared.midY)) }
                seen.append("\(Int(width)): \(user.place(of: answer)) \(place)")
                await user.press(.escape)
            }
        }
        Issue.record("Never one above the other: \(seen)")
        return nil
    }

    @Test("A double click on Cancel Order of the question does not reach the button of the row behind it", arguments: [2, 1])
    func doubleClickOnQuestion(_ clicks: Int) async throws {
        try await AppUser.opensKeel(width: 1000, height: 640) { user in
            user.marketMoves = false
            for index in 0..<8 { try await placeOrder(["NVDA", "AAPL", "MSFT"][index % 3], 10 + index, in: user) }
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            let id = try #require(drawnOrders(user).last), before = await uncancelled(user)
            let found = try #require(
                try await questionOverButton(asking: id, user), "In one of the windows the question must lie on the button of a row"
            )
            user.store.setConfirmationAlertSuppression(true)
            user.clock.advance(by: .milliseconds(650))
            await user.settle()
            if clicks == 2 {
                try await user.doubleClick(.at(found.place.x, found.place.y))
            } else {
                // Slower than a double click, and the pointer rests.
                try await user.click(.at(found.place.x, found.place.y))
                user.clock.advance(by: .milliseconds(200))
                try await user.click(.at(found.place.x, found.place.y))
            }
            #expect(user.store.isCancelAlertResting)
            await expectsOnly([id], goneFrom: before, "Question, clicks \(clicks)", user)
        }
    }

    @Test("What closes over the row gives its place to no cancel: another window, and the preview that floats", arguments: [false, true])
    func somethingCloses(isPreview: Bool) async throws {
        try await opensOrders { user in
            let id = drawnOrders(user)[1], before = await uncancelled(user)
            user.store.setSelection(.order(id: id))
            if isPreview {
                try await opensPreview(ofOrder: id, user)
                user.store.floatPeek(to: PeekPanelPoint(x: 80, y: 80))
            } else {
                await user.press(",", [.command])
                _ = try #require(await user.opensWindow("settings"))
            }
            await user.settle()
            user.clock.advance(by: .milliseconds(650))
            if isPreview { user.store.closeQuickLook() } else { user.store.closeAuxiliaryWindow("settings") }
            await user.settle()
            guard case .point(let after) = try await cancelButton(ofOrder: id, user).way else { return }
            try restingPress(at: after, user)
            await user.broker.stepTick()
            await expectsOnly([], goneFrom: before, "Right after it has closed", user)
            user.clock.advance(by: .milliseconds(650))
            try restingPress(at: after, user)
            await user.broker.stepTick()
            await expectsOnly([id], goneFrom: before, "Later", user)
        }
    }

    // MARK: - 2. A held key

    /// The key is held down: repetitions, and the broker answers in between.
    private func keepsHolding(_ key: Key, _ user: AppUser) async {
        for _ in 0..<5 {
            await user.holds(key, repetitions: 2)
            await user.broker.stepTick()
            await user.settle()
            user.clock.advance(by: .milliseconds(200))
        }
    }

    @Test("Delete held down cancels one order, and two quick presses mean the same order", arguments: [true, false])
    func deleteHeld(isPreviewOpen: Bool) async throws {
        try await opensOrders { user in
            var before = await uncancelled(user)
            let id = drawnOrders(user)[1]
            if isPreviewOpen { try await opensPreview(ofOrder: id, user) }
            user.store.setSelection(.order(id: id))
            await user.settle()
            await user.press(.delete)
            await keepsHolding(.delete, user)
            await expectsOnly([id], goneFrom: before, "Delete held", user)

            before = await uncancelled(user)
            let next = drawnOrders(user)[1]
            user.store.setSelection(.order(id: next))
            await user.settle()
            await user.pressQuickly([(.delete, []), (.delete, [])])
            try await brokerAnswers(user, gone: next)
            // The order is gone and its row with it: Delete finds nothing to cancel in its place.
            await user.press(.delete)
            await user.press(.delete)
            await user.broker.stepTick()
            await expectsOnly([next], goneFrom: before, "Delete pressed again and again", user)
        }
    }

    @Test("Delete on Positions, held down, cancels the order of the chosen row alone")
    func deleteHeldOnPositions() async throws {
        try await opensOrders { user in
            let id = try await opensLoneOrders(user)[0], before = await uncancelled(user)
            user.store.setSelection(.order(id: id))
            await user.settle()
            await user.press(.delete)
            await keepsHolding(.delete, user)
            await user.press(.delete)
            await user.broker.stepTick()
            await expectsOnly([id], goneFrom: before, "Delete on Positions", user)
        }
    }

    @Test("Return and Space held down on a line of the menu and on the button of the preview cancel one order", arguments: [Key.return, .space])
    func menuAndPreviewHeld(_ key: Key) async throws {
        try await opensOrders { user in
            var before = await uncancelled(user)
            let orders = table(user).ordersTableView
            let id = drawnOrders(user)[1]
            let point = place(inRow: try rowIndex(ofOrder: id, user), x: 60, of: orders, user)
            try await user.rightClick(.at(point.x, point.y))
            let menu = try #require(user.controller.openMenuForKeys)
            for _ in 0..<12 {
                if let row = menu.highlightedRowIndex, menu.rows.indices.contains(row), case .item(let item) = menu.rows[row],
                   item.title == "Cancel Order\u{2026}" { break }
                await user.press(.down)
            }
            await user.press(key)
            await keepsHolding(key, user)
            await expectsOnly([id], goneFrom: before, "Menu, key held", user)
            #expect(user.store.overlays.popover == nil, "A held key opens nothing for another order")
            // Return, still held, may have gone on to the row, and opened its symbol.
            while user.store.overlays.popover != nil || user.store.overlays.sheet != nil { await user.press(.escape) }
            await user.store.navigate(to: .portfolio)
            user.store.selectPortfolioTab(.orders)
            await user.settle()

            before = await uncancelled(user)
            let next = drawnOrders(user)[1]
            try await opensPreview(ofOrder: next, user)
            for _ in 0..<40 {
                if let stop = user.window.firstResponder as? PeekCommandKeyStop, stop.accessibilityLabel() == "Cancel Order\u{2026}" { break }
                await user.press(.tab)
            }
            #expect((user.window.firstResponder as? PeekCommandKeyStop)?.accessibilityLabel() == "Cancel Order\u{2026}")
            await user.press(key)
            await keepsHolding(key, user)
            await expectsOnly([next], goneFrom: before, "Preview, key held", user)
        }
    }

    @Test("Return held down on the question cancels nothing; Space on its button cancels one order", arguments: [Key.return, .space])
    func questionHeld(_ key: Key) async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            for index in 0..<4 { try await placeOrder("NVDA", 10 + index, in: user) }
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            let id = drawnOrders(user)[1], before = await uncancelled(user)
            user.store.setSelection(.order(id: id))
            await user.settle()
            await user.press(.delete)
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)))
            user.store.setConfirmationAlertSuppression(true)
            await user.settle()
            let button = try #require(user.controller.questionForKeys?.buttonView(forId: "cancel"))
            for _ in 0..<6 where user.window.firstResponder !== button { await user.press(.tab) }
            #expect(user.window.firstResponder === button)
            await user.press(key)
            await keepsHolding(key, user)
            if key.code == Key.return.code {
                #expect(before == (await uncancelled(user)))
                #expect(user.store.overlays.confirmationAlert != nil && !user.store.isCancelAlertResting)
            } else {
                #expect(user.store.isCancelAlertResting)
                await expectsOnly([id], goneFrom: before, "Question, key held", user)
            }
        }
    }

    // MARK: - 3. The pointer rests, the rows move

    enum Move: CaseIterable { case gone, newOrder, goneOnPositions, sortingOnPositions }

    private func moves(_ move: Move, pointingAt id: String, _ user: AppUser) async throws {
        var open = user.store.liveOpenOrders
        let account = try #require(user.store.shownAccount)
        switch move {
        case .gone, .goneOnPositions:
            // It has filled, or another program has cancelled it.
            open.removeAll { $0.id == id }
        case .newOrder:
            open.insert(try Order(
                id: "a171-new", orderId: 91_001, permId: 910_001, clientId: user.store.gatewayInfo?.clientId ?? 0, accountId: account,
                contract: open[0].contract, side: .buy, orderType: "LMT", totalQuantity: 10, limitPrice: 20, tif: .day, status: .submitted
            ), at: 0)
        case .sortingOnPositions:
            user.store.setPortfolioPositionsHovered(false)
            user.store.togglePortfolioSort(column: .symbol)
            user.store.togglePortfolioSort(column: .symbol)
            return
        }
        await user.broker.say([.ordersSnapshot(accountId: account, open: open, completed: user.store.liveCompletedOrders)])
    }

    @Test("Rows that move under a resting pointer: nothing for 0.6 s, not even a menu that cancels without a question", arguments: Move.allCases)
    func rowsMove(_ move: Move) async throws {
        try await opensOrders { user in
            let isOnPositions = move == .goneOnPositions || move == .sortingOnPositions
            let id = isOnPositions ? try await opensLoneOrders(user)[0] : drawnOrders(user)[1]
            let button = isOnPositions ? try await loneCancelButton(ofOrder: id, user) : try await cancelButton(ofOrder: id, user)
            guard case .point(let point) = button.way else { return }
            try await user.hover(over: button)
            let drawn = drawnRows(user), start = user.clock.now
            try await moves(move, pointingAt: id, user)
            try #require(await user.waits { self.drawnRows(user) != drawn && !self.table(user).needsLayout }, "\(move): the rows must move")
            let before = await uncancelled(user)
            let left = 0.59 - user.clock.now.timeIntervalSince(start)
            if left > 0 { user.clock.advance(by: .milliseconds(Int(left * 1000))) }
            // Sorted otherwise, the orders without a position stay below the positions: the same one is under the pointer.
            let isSameOrder = move == .sortingOnPositions && !table(user).isControlPressGuarded
            #expect(isSameOrder || table(user).isControlPressGuarded, "\(move): the guard must stand 0.59 s after the move")
            for clicks in [1, 2] { try restingPress(at: point, clicks: clicks, user) }
            await user.broker.stepTick()
            await expectsOnly(isSameOrder ? [id] : [], goneFrom: before, "\(move), 0.59 s", user)

            // The menu says no name of an order: opened in that time, it may stand on another one than the person had in mind.
            // Another row comes under the pointer, and the menu is opened at once.
            let shown = drawnOrders(user)
            if move == .gone {
                user.clock.advance(by: .milliseconds(700))
                try await user.hover(over: button)
                try await moves(.gone, pointingAt: shown[1], user)
                try #require(await user.waits { self.drawnOrders(user) != shown && !self.table(user).needsLayout })
                try #require(table(user).isControlPressGuarded)
                let next = drawnOrders(user)[1], stand = await uncancelled(user)
                try await user.rightClick(button)
                try await user.click(.row("Cancel Order\u{2026}", in: KeelMenuView.self))
                await user.broker.stepTick()
                await user.settle()
                #expect(stand == (await uncancelled(user)), "The menu opened right after the rows have moved cancels nothing by itself")
                #expect(user.store.overlays.confirmationAlert?.kind == .cancelSingleOrder(orderId: next), "It asks, and the question names the order")
                await user.press(.escape)

                // Opened later, it means what it stands on.
                user.clock.advance(by: .milliseconds(700))
                try await user.rightClick(button)
                try await user.click(.row("Cancel Order\u{2026}", in: KeelMenuView.self))
                await user.broker.stepTick()
                await expectsOnly([next], goneFrom: stand, "The menu, later", user)
            }
        }
    }

    private func drawnRows(_ user: AppUser) -> [String] {
        let model = table(user).portfolioViewModel
        return model.activeTab == .orders ? model.ordersTab.workingRows.map(\.orderId) : model.positionsTab.rows.map(\.id)
    }

    @Test("VoiceOver cancels the order it has named, and nothing when that one is gone")
    func voiceOver() async throws {
        try await opensOrders { user in
            for list in [table(user).ordersTableView, table(user).positionsTableView] {
                if list === table(user).positionsTableView { _ = try await opensLoneOrders(user) }
                @MainActor func ids() -> [String] {
                    list.tabKind == .orders ? drawnOrders(user) : loneOrders(user)
                }
                @MainActor func cancels() throws -> NSAccessibilityCustomAction {
                    try #require(list.accessibilityCustomActions()?.first { $0.name.hasPrefix("Cancel") }, "\(list.tabKind)")
                }
                // Gone between the name and the press.
                let first = ids()[0]
                user.store.setSelection(.order(id: first))
                await user.settle()
                let old = try cancels()
                try await moves(.gone, pointingAt: first, user)
                try #require(await user.waits { !ids().contains(first) })
                let before = await uncancelled(user)
                _ = old.handler?()
                await user.broker.stepTick()
                await expectsOnly([], goneFrom: before, "VoiceOver, gone", user)

                let next = ids()[0]
                user.store.setSelection(.order(id: next))
                await user.settle()
                let action = try cancels()
                #expect(action.handler?() == true)
                _ = action.handler?()
                await user.broker.stepTick()
                await user.settle()
                _ = action.handler?()
                await user.broker.stepTick()
                await expectsOnly([next], goneFrom: before, "VoiceOver, pressed again and again", user)
            }
        }
    }

    // MARK: - 5. The preview

    @Test("The preview changes under a resting pointer: nothing for 0.6 s, and a press means the order shown when the button went down")
    func previewChanges() async throws {
        try await opensOrders { user in
            let drawn = drawnOrders(user)
            // Three plain orders one below the other.
            var ids = drawn
            while ids.count > 3, !ids.prefix(3).allSatisfy({ isPlain($0, user) }) { ids.removeFirst() }
            try #require(ids.prefix(3).allSatisfy { isPlain($0, user) })
            try await opensPreview(ofOrder: ids[0], user)
            let point = try previewButton("cmd-cancel", user), before = await uncancelled(user)
            @MainActor func shows(_ id: String) async throws {
                try #require(await user.waits {
                    guard case .workingOrder(id, _) = self.target(user) else { return false }
                    return !self.bar(user).needsLayout
                })
            }

            // The button goes down on one order and up on the next.
            try await user.holdMouse(on: .at(point.x, point.y))
            await user.press(.down)
            try await shows(ids[1])
            await user.letGo()
            await user.broker.stepTick()
            await expectsOnly([], goneFrom: before, "Another order between press and release", user)

            // Another order, and a press and a double click 0.59 s later.
            user.clock.advance(by: .milliseconds(700))
            try await user.hover(over: .at(point.x, point.y))
            let start = user.clock.now
            await user.press(.down)
            try await shows(ids[2])
            let left = 0.59 - user.clock.now.timeIntervalSince(start)
            if left > 0 { user.clock.advance(by: .milliseconds(Int(left * 1000))) }
            for clicks in [1, 2] { try restingPress(at: point, clicks: clicks, user) }
            await user.broker.stepTick()
            await expectsOnly([], goneFrom: before, "0.59 s after the preview has changed", user)

            // Later it means the order shown.
            user.clock.advance(by: .milliseconds(700))
            try restingPress(at: point, user)
            try await brokerAnswers(user, gone: ids[2])
            await expectsOnly([ids[2]], goneFrom: before, "Later", user)

            // VoiceOver holds the button of an order while the preview goes on.
            try await opensPreview(ofOrder: ids[0], user)
            let spoken = try #require(bar(user).accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }
                .first { $0.accessibilityLabel() == "Cancel Order\u{2026}" })
            await user.press(.down)
            try await shows(ids[1])
            _ = spoken.accessibilityPerformPress()
            _ = spoken.accessibilityPerformPress()
            await user.broker.stepTick()
            await expectsOnly([ids[0], ids[2]], goneFrom: before, "VoiceOver in the preview", user)

            // A menu that lay over the page has just closed.
            try await opensPreview(ofOrder: ids[1], user)
            let button = try previewButton("cmd-cancel", user)
            let row = place(inRow: try rowIndex(ofOrder: ids[1], user), x: 60, of: table(user).ordersTableView, user)
            try await user.rightClick(.at(row.x, row.y))
            #expect(await user.nowSees(.kind(KeelMenuView.self)))
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(KeelMenuView.self)))
            try restingPress(at: button, user)
            await user.broker.stepTick()
            await expectsOnly([ids[0], ids[2]], goneFrom: before, "Right after a menu has closed", user)
            user.clock.advance(by: .milliseconds(650))
            try restingPress(at: button, user)
            try await brokerAnswers(user, gone: ids[1])
            await expectsOnly([ids[0], ids[2], ids[1]], goneFrom: before, "Later", user)
        }
    }

    // MARK: - The ways that go on asking

    @Test("Activity on Trade and the tiles of the gallery have no guard yet: they go on asking")
    func goOnAsking() async throws {
        try await opensOrders { user in
            let before = await uncancelled(user)
            let id = try #require(table(user).portfolioViewModel.ordersTab.workingRows.first { $0.underlyingSymbol == "NVDA" }?.orderId)

            user.store.setDisplayMode(.gallery, for: .portfolio)
            await user.settle()
            let gallery = user.controller.portfolioPageViewController.galleryView
            let tile = try #require(gallery.portfolioViewModel.gallery.tiles.first { $0.contextMenuItems.contains { $0.id.contains("cancel-") } })
            let place = try #require(gallery.visibleTileRect(for: tile.selectionTarget, in: user.window.contentView!))
            let middle = user.window.contentView!.convert(CGPoint(x: place.midX, y: place.midY), to: nil)
            try await user.rightClick(.at(middle.x, user.window.frame.height - middle.y))
            try await user.click(.row("Cancel Order\u{2026}", in: KeelMenuView.self))
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)), "The gallery asks")
            await user.press(.escape)
            user.store.setDisplayMode(.list, for: .portfolio)

            await user.store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
            user.store.selectTradeDetailTab(.activity)
            await user.settle()
            let activity = user.controller.tradePageViewController.detailViewController.activityView
            let row = try #require(activity.viewModel?.dayGroups.flatMap(\.rows).first { $0.referenceId == id })
            activity.onRowMenu?(row, CGRect(x: 40, y: 20, width: 10, height: 10))
            await user.settle()
            try await user.click(.row("Cancel Order\u{2026}", in: KeelMenuView.self))
            #expect(await user.nowSees(.kind(KeelConfirmationAlertView.self)), "Activity asks")
            #expect(user.store.overlays.confirmationAlert?.kind == .cancelSingleOrder(orderId: id))
            await user.press(.escape)
            await user.broker.stepTick()
            await expectsOnly([], goneFrom: before, "The ways that ask", user)
        }
    }

    /// Presses and releases where the pointer rests, without the last small movement of a hand.
    private func restingPress(at point: CGPoint, clicks: Int = 1, _ user: AppUser) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            user.window.sendEvent(try #require(NSEvent.mouseEvent(
                with: type, location: CGPoint(x: point.x, y: user.window.frame.height - point.y), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: user.window.windowNumber, context: nil, eventNumber: 7,
                clickCount: clicks, pressure: type == .leftMouseDown ? 1 : 0
            )))
        }
    }
}
