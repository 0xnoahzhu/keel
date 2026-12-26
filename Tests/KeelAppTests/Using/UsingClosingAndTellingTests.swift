import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// A87: closing, changing and telling, as the user meets them in the real window. The account holds the shares of NVDA and two of its
/// calls, sells QQQ short, and carries an order of another program.
@Suite("Using the app: closing, changing and telling")
@MainActor
struct UsingClosingAndTellingTests {
    private func holdsManyThings(_ work: @MainActor (AppUser) async throws -> Void) async throws {
        try await AppUser.opensKeel(held: ["QQQ": -100]) { user in
            for strike in [170.0, 180.0] {
                let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: strike, right: .call)
                _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: call, side: .buy, orderType: "MKT", quantity: 3))
            }
            for _ in 0..<3 { await user.broker.stepTick() }
            await user.broker.addOrder(ofOtherProgram: try Order(
                id: "tws-1", orderId: 0, permId: 900_001, clientId: 99, contract: try Contract.stock("SPY"), side: .buy, orderType: "LMT",
                totalQuantity: 10, limitPrice: 400
            ))
            #expect(await user.waits { user.store.effectivePositions.count { $0.contract.symbol == "NVDA" } == 3 })
            #expect(await user.waits { user.store.liveOpenOrders.contains { $0.id == "tws-1" } })
            await user.settle()
            try await work(user)
        }
    }

    private func menu(of row: String, _ title: String, _ user: AppUser) async throws {
        try await user.rightClick(.row(row, in: PortfolioTableView.self))
        try await user.click(.named(title, in: KeelMenuView.self))
    }

    @Test("1: Close… on the row of one option reviews that option, not the shares and not the other option", arguments: [170, 180])
    func closesItsOwnRow(_ strike: Int) async throws {
        try await holdsManyThings { user in
            try await menu(of: "NVDA Dec 11 \(strike) Call", "Close Position…", user)
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            let draft = try #require(user.store.openedReview()?.review.ticket?.draft)
            #expect(draft.contract.option?.strike == Double(strike) && draft.quantity == 3 && draft.side == .sell)
        }
    }

    @Test("2: B buys and S sells in the preview of a short position too: Add… is S, Reduce… is B")
    func oneLetterOneSide() async throws {
        try await holdsManyThings { user in
            try await user.click(.row("QQQ", in: PortfolioTableView.self))
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            let buttons = user.store.peekPanelViewModel().commandBar.buttons
            #expect(buttons.first { $0.id == "cmd-add" }?.keyCap == "S")
            #expect(buttons.first { $0.id == "cmd-reduce" }?.keyCap == "B")
            await user.press("s")
            #expect(await user.waits { user.draft != nil })
            #expect(user.draft?.side == .sell && user.draft?.contract.symbol == "QQQ")
        }
    }

    @Test("3: the limit of a closing order goes with the market while its review is open, and what is sent is what stands there")
    func followsTheMarket() async throws {
        try await holdsManyThings { user in
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            try await user.chooses("Trade", "Close Position…")
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            let session = try #require(user.store.openedReview())
            var limits: Set<Double> = []
            for _ in 0..<6 {
                await user.marketMovesOnce()
                let bid = try #require(user.store.quote(for: session.review.environment.contract)?.bid)
                #expect(session.review.ticket?.draft.limitPrice == bid)
                limits.insert(bid)
            }
            #expect(limits.count > 1, "The market has to move for this test.")
            try await user.ticksAllWarnings()
            try await user.click(user.button("Confirm"))
            #expect(await user.waits { session.outcome != nil })
            let sent = (user.store.liveOpenOrders + user.store.liveCompletedOrders.map(\.order)).first { $0.id == user.store.trading.sentNote?.orderId }
            // The market may have gone on between the last look and the click: what counts is what stood in the review when it went.
            let shown = try #require(session.review.ticket?.draft.limitPrice)
            #expect(sent?.limitPrice == shown, "\(String(describing: sent)) \(session.review.sentence)")
            #expect(user.store.trading.sentNote?.sentence == session.review.sentence)
            #expect(user.store.undoSnapshot.note(for: KeelStore.orderNotes)?.text.contains("Sell stop 172.00") == true)
        }
    }

    @Test("5: one question before a cancel, with Do not ask again today, from the row and from its menu")
    func oneQuestion() async throws {
        try await holdsManyThings { user in
            try await user.click("Orders 5")
            try await menu(of: "META", "Cancel Order…", user)
            #expect(await user.waits { user.store.overlays.confirmationAlert != nil })
            let fromMenu = try #require(user.store.overlays.confirmationAlert)
            #expect(fromMenu.suppressionLabel == "Do not ask again today")
            await user.press(.escape)
            #expect(user.store.askCancelOrder(id: "o4"))
            let fromRow = try #require(user.store.overlays.confirmationAlert)
            #expect(fromRow.hasSameContent(as: fromMenu) && fromRow.id != fromMenu.id)
        }
    }

    @Test("11: Cancel All… is lit while an order works that Keel can cancel, whatever the list is filtered by, and asks once for all of them")
    func cancelAllWhateverIsShown() async throws {
        try await holdsManyThings { user in
            try await user.click("Orders 5")
            user.store.setPortfolioOrderSymbolFilter("SPY")
            await user.settle()
            let tab = user.controller.portfolioPageViewController.viewModel.ordersTab
            #expect(tab.canCancelAll && tab.cancelAllDisabledReason == nil)
            try await user.chooses("Trade", "Cancel All Orders…")
            let question = try #require(user.store.overlays.confirmationAlert)
            #expect(question.kind == .cancelAllOrders && question.title.contains("\(user.store.ordersOfCancelAll.count)"), "\(question.title)")
        }
    }

    @Test("12: Do Not Exercise… stands beside Exercise… for an option that is held, and only there")
    func notToExercise() async throws {
        try await holdsManyThings { user in
            for (row, isThere) in [("TSLA Dec 18 340 Put", false), ("QQQ", false), ("NVDA Dec 11 170 Call", true)] {
                try await user.rightClick(.row(row, in: PortfolioTableView.self))
                #expect(user.store.overlays.contextMenu?.items.contains { $0.title == "Do Not Exercise…" } == isThere, "\(row)")
                if !isThere { await user.press(.escape) }
            }
            try await user.click(.named("Do Not Exercise…", in: KeelMenuView.self))
            #expect(await user.nowSees(.kind(OrderReviewView.self)) || user.store.overlays.sheet != nil)
        }
    }

    @Test("3: a closing order that has not filled after ten seconds offers Change Price…, on its page and on another one", arguments: [
        WorkspacePageId.portfolio, .charts
    ])
    func offersToChangeThePrice(_ page: WorkspacePageId) async throws {
        try await AppUser.opensKeel { user in
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let stop = try #require(user.store.liveOpenOrders.first { $0.id == "o1" })
            let order = try await user.broker.placeOrder(BrokerOrderRequest(
                contract: nvda, side: .sell, orderType: "LMT", quantity: 600, limitPrice: 230, closesPosition: true, cancelsWorkingOrderIds: [stop.id]
            ))
            #expect(await user.waits { !user.store.liveOpenOrders.contains { $0.id == stop.id } })
            user.store.trading.replacedOrders[order.id] = [stop]
            await user.store.undoStack.postNote(in: KeelStore.orderNotes, text: "Sent to IBKR: Sell 600 NVDA, limit 230.00.")
            await user.store.refreshTradingNotes()
            await user.store.startFollowingSentOrder(id: order.id, sentence: "Sell 600 NVDA, limit 230.00")
            await user.store.navigate(to: page)
            #expect(await user.nowMisses("Change Price…"))
            await user.waits(.seconds(11))
            #expect(await user.nowSees("Change Price…"))
            #expect(user.store.notificationEntries.contains { $0.item.isUnread && $0.item.body.contains("has no stop until this order fills") })
            try await user.click("Change Price…")
            #expect(await user.waits { user.store.orderInChange?.id == order.id || user.store.openedReview()?.review.ticket?.modifiedOrder?.id == order.id })
        }
    }

    @Test("13: Exercise… and Do Not Exercise… have a field for the number of contracts; Return in it is that of the review", arguments: [
        "Exercise…", "Do Not Exercise…"
    ])
    func numberOfContracts(_ command: String) async throws {
        try await holdsManyThings { user in
            try await menu(of: "NVDA Dec 11 170 Call", command, user)
            #expect(await user.nowSees(.kind(ExerciseContractsView.self)))
            let session = try #require(user.store.openedReview())
            // It has the keyboard at once, the first time as every other time.
            #expect(user.typesInto(ExerciseContractsView.self))
            #expect(session.review.contractsText == "3" && user.shows("of 3 held") && user.shows("Keel estimate"))
            try await user.click(.kind(KeelTextField.self, in: ExerciseContractsView.self))
            await user.press("a", .command)
            await user.type("9")
            #expect(await user.waits { user.shows("from 1 to 3") })
            #expect(user.button("Confirm")?.isEnabled == false && session.review.exercise?.quantity == 3)
            await user.press(.delete)
            await user.type("2")
            #expect(session.review.exercise?.quantity == 2 && session.review.sentence.contains(" 2 NVDA"), "\(session.review.sentence)")
            #expect(await user.waits { user.shows("of 3 held") })
            await user.press(.up)
            #expect(session.review.exercise?.quantity == 3)
            await user.press(.down)
            try await user.ticksAllWarnings()
            #expect(await user.waits { user.button("Confirm")?.isEnabled == true })
            try await user.click(.kind(KeelTextField.self, in: ExerciseContractsView.self))
            await user.press(.return)
            #expect(await user.waits { user.store.openedReview() == nil })
            #expect(user.store.trading.sentExercises.last?.request.quantity == 2)
        }
    }

    @Test("13: Esc in the field for the number of contracts leaves the review")
    func escapeInTheField() async throws {
        try await holdsManyThings { user in
            try await menu(of: "NVDA Dec 11 170 Call", "Exercise…", user)
            try await user.click(.kind(KeelTextField.self, in: ExerciseContractsView.self))
            await user.press(.escape)
            #expect(await user.waits { user.store.openedReview() == nil })
            try await menu(of: "NVDA Dec 11 170 Call", "Exercise…", user)
            #expect(await user.nowSees(.kind(ExerciseContractsView.self)) && user.typesInto(ExerciseContractsView.self))
            await user.press(.escape)
            #expect(await user.waits { user.store.openedReview() == nil })
            #expect(user.store.trading.sentExercises.isEmpty)
        }
    }

    @Test("15: the orders that go for a closing order stand in one line with one box, the stop first")
    func oneBox() async throws {
        try await AppUser.opensKeel { user in
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: nvda, side: .sell, orderType: "LMT", quantity: 200, limitPrice: 230))
            #expect(await user.waits { user.store.liveOpenOrders.contains { $0.contract.symbol == "NVDA" && $0.limitPrice == 230 } })
            try await user.click(.row("NVDA", in: PortfolioTableView.self))
            try await user.chooses("Trade", "Close Position…")
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            let boxes = user.sight.things().filter { $0.role == "CheckBox" && $0.name.contains("Closing cancels") }.map(\.name)
            #expect(boxes == ["Closing cancels your 2 orders on NVDA:\nSell stop 172.00 \u{00D7} 600\nSell limit 230.00 \u{00D7} 200"], "\(boxes)")
            #expect(!user.shows("This also cancels"))
        }
    }

    @Test("14: Cancel All… asks once, names the orders, and the bell says how many went")
    func cancelAllAsksOnce() async throws {
        try await holdsManyThings { user in
            try await user.click("Orders 5")
            let count = user.store.ordersOfCancelAll.count
            try await user.click("Cancel All…")
            #expect(await user.nowSees(.named("Cancel all \(count) working orders?")))
            let message = try #require(user.store.overlays.confirmationAlert?.message)
            #expect(message.contains("Buy limit 400.00 \u{00D7} 10 SPY") && message.contains("NVDA"), "\(message)")
            try await user.click(.named("Cancel All Orders", in: KeelConfirmationAlertView.self))
            #expect(await user.waits { !user.notes("\(count) orders cancelled").isEmpty }, "\(user.store.toldNotices.map(\.spoken))")
            #expect(user.store.overlays.confirmationAlert == nil && user.store.liveOpenOrders.allSatisfy { !$0.status.isWorking })
        }
    }

    @Test("16: a second Return right after the one that confirmed does nothing in the page behind; a later one does")
    func secondReturn() async throws {
        try await holdsManyThings { user in
            try await user.click(.row("QQQ", in: PortfolioTableView.self))
            try await user.chooses("Trade", "Close Position…")
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            try await user.ticksAllWarnings()
            #expect(await user.waits { user.button("Confirm")?.isEnabled == true })
            let session = try #require(user.store.openedReview())
            await user.pressQuickly([(.return, []), (.return, []), (.return, [])])
            #expect(await user.waits { session.outcome != nil && user.store.openedReview() == nil })
            await user.settle()
            #expect(user.store.navigation.page == .portfolio && user.store.overlays.sheet == nil && user.store.overlays.popover == nil)
            #expect(user.store.liveOpenOrders.count { $0.contract.symbol == "QQQ" } + user.store.liveExecutions.count { $0.contract.symbol == "QQQ" } == 1)
            // The same key a moment later belongs to the page again.
            try await Task.sleep(for: .seconds(1.1))
            try await user.click(.row("META", in: PortfolioTableView.self))
            await user.press(.return)
            #expect(await user.waits { user.store.navigation.page == .trade })
        }
    }
}

extension AppUser {
    /// The keyboard is in a field inside a view of this kind.
    fileprivate func typesInto(_ kind: NSView.Type) -> Bool {
        guard let owner = window.firstResponder as? NSView else { return false }
        return sequence(first: owner, next: \.superview).contains { $0.isKind(of: kind) }
    }

    fileprivate func shows(_ part: String) -> Bool {
        sight.things().contains { $0.name.contains(part) || $0.value.contains(part) } || drawnTexts().contains { $0.text.contains(part) }
    }
}
