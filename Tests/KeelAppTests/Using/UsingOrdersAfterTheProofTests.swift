import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// A109: the finds of the proof by hand, in the real window.
@Suite("Using the app: orders, after the proof by hand")
@MainActor
struct UsingOrdersAfterTheProofTests {
    private func shows(_ part: String, _ user: AppUser) -> Bool {
        user.sight.things().contains { $0.name.contains(part) || $0.value.contains(part) } || user.drawnTexts().contains { $0.text.contains(part) }
    }

    // MARK: 3

    @Test("3: Change Price… of a closing order that waits: a price that is typed at once is the limit, and the size stays")
    func changePriceTakesThePrice() async throws {
        try await AppUser.opensKeel { user in
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let stop = try #require(user.store.liveOpenOrders.first { $0.id == "o1" })
            let order = try await user.broker.placeOrder(BrokerOrderRequest(
                contract: nvda, side: .sell, orderType: "LMT", quantity: 600, limitPrice: 230, closesPosition: true, cancelsWorkingOrderIds: ["o1"]
            ))
            #expect(await user.waits { user.store.liveOpenOrders.contains { $0.id == order.id } })
            user.store.trading.replacedOrders[order.id] = [stop]
            await user.store.undoStack.postNote(in: KeelStore.orderNotes, text: "Sent to IBKR: Sell 600 NVDA, limit 230.00.")
            await user.store.refreshTradingNotes()
            await user.store.startFollowingSentOrder(id: order.id, sentence: "Sell 600 NVDA, limit 230.00")
            await user.waits(.seconds(11))
            try await user.click("Change Price…")
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            await user.type("225.10")
            await user.press(.tab)
            #expect(await user.waits { user.store.orderTicket()?.draft.limitPrice == 225.10 }, "\(String(describing: user.store.orderTicket()?.draft))")
            #expect(user.store.orderTicket()?.draft.quantity == 600)
        }
    }

    @Test("3: the change of an order begins in its price wherever it is opened, and a price in Quantity is refused; a new order begins in its quantity")
    func everyChangeBeginsInThePrice() async throws {
        try await AppUser.opensKeel { user in
            #expect(await user.store.openOrderChange(id: "o1"))
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            await user.type("171.50")
            await user.press(.tab)
            #expect(await user.waits { user.store.orderTicket()?.draft.stopPrice == 171.50 }, "\(String(describing: user.store.orderTicket()?.draft))")
            let size = user.store.orderTicket()?.draft.quantity
            #expect(size == 600)
            await user.press(.escape)
            await user.settle()
            if user.store.overlays.sheet != nil { await user.store.closeOrderWindow() }
            await user.settle()
            // From the menu bar a new order: its first field is the quantity.
            await user.press("b")
            #expect(await user.waits { user.draft != nil })
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            await user.type("37")
            await user.press(.tab)
            #expect(await user.waits { user.draft?.quantity == 37 })
        }
    }

    // MARK: 2

    @Test("2: a held spread sold as one order: the review leaves gain and loss open, and the row says that it closes")
    func rowOfAClosingSpread() async throws {
        try await AppUser.opensKeel { user in
            let (low, high) = (
                try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 185, right: .call),
                try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 195, right: .call)
            )
            func spread(_ side: OrderSide, _ limit: Double, _ type: String) throws -> BrokerOrderRequest {
                BrokerOrderRequest(
                    contract: try Contract.stock("NVDA"), comboLegs: [
                        try ComboOrderLeg(conId: 0, ratio: 1, side: side, contract: low),
                        try ComboOrderLeg(conId: 0, ratio: 1, side: side == .buy ? .sell : .buy, contract: high)
                    ],
                    side: side, orderType: type, quantity: 2, limitPrice: limit
                )
            }
            _ = try await user.broker.placeOrder(try spread(.buy, 9.90, "LMT"))
            for _ in 0..<3 { await user.marketMovesOnce() }
            #expect(await user.waits { user.store.effectivePositions.contains { $0.contract.id == high.id && $0.quantity == -2 } })
            let closing = try await user.broker.placeOrder(try spread(.sell, 9.80, "LMT"))
            #expect(await user.waits { user.store.liveOpenOrders.contains { $0.id == closing.id } })
            await user.settle()
            try await user.click(.named("Orders \(user.store.liveOpenOrders.count { $0.status.isWorking })"))
            #expect(shows("Bull call spread to close", user), "\(user.describesWindow("spread"))")
        }
    }

    // MARK: 6

    @Test("6: the stop ends after the closing order was given up: the open sheet says so and Review Again asks anew; behind it stands a warning, and no old note comes back")
    func lateStop() async throws {
        try await AppUser.opensKeel { user in
            let store = user.store
            await store.undoStack.postNote(in: UndoArea("settings"), text: "Attach a stop and a target to new orders: on.")
            await store.refreshTradingNotes()
            #expect(await user.waits { user.capsule != nil })
            await user.settle()
            try await user.rightClick(.row("NVDA", in: PortfolioTableView.self))
            try await user.click(.named("Close Position…", in: KeelMenuView.self))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            let session = try #require(store.openedReview())
            try await user.ticksAllWarnings()
            let stop = try #require(store.liveOpenOrders.first { $0.id == "o1" })
            await user.broker.meetNextOrder(with: .cancelsUnconfirmed)
            try await user.click(user.button("Confirm"))
            #expect(await user.waits { shows("did not confirm in time", user) })
            await user.waits(.seconds(61))
            try await user.broker.cancelOrder(id: stop.id, in: stop.accountId)
            await user.marketMovesOnce()
            #expect(await user.waits { shows("NVDA has no stop.", user) })
            #expect(!shows("did not confirm in time", user))
            try await user.click("Review Again")
            #expect(await user.waits { session.review.arming.previewPhase == .ready && session.review.preview.refusalText == nil })
            #expect(!session.review.warnings.contains { $0.id == "cancels" })
            await user.press(.escape)
            #expect(await user.waits { store.overlays.sheet == nil })
            // It comes out of the bell, and is found there again after it has gone by itself (A124).
            #expect(await user.waits { store.toldNotices.contains { $0.isGrave && $0.spoken.contains("no stop") } }, "\(store.toldNotices.map(\.spoken))")
            #expect(store.notificationEntries.contains { $0.item.isUnread && ($0.item.title + $0.item.body).contains("no stop") })
            await user.waits(.seconds(40))
            #expect(user.capsule == nil)
        }
    }

    // MARK: 1

    @Test("1: Risk $ with Stop and target switched off again: Review is dimmed and Return does nothing")
    func riskWithoutItsStop() async throws {
        try await AppUser.opensKeel { user in
            await user.press("b")
            #expect(await user.waits { user.draft != nil })
            var ticket = try #require(user.store.orderTicket())
            ticket.chooseSizeMode(.riskDollars)
            ticket.setBracket(true)
            user.store.updateOrderDraft(ticket.draft)
            await user.settle()
            #expect(user.button("Review…")?.isEnabled == true, "\(ticket.reviewDisabledReason ?? "")")
            ticket.setBracket(false)
            user.store.updateOrderDraft(ticket.draft)
            await user.settle()
            #expect(user.draft?.bracketStopPrice != nil, "The old price is still there: that was the fault.")
            #expect(user.button("Review…")?.isEnabled == false && user.store.orderTicket()?.metrics.shares == 0)
            #expect(!shows("Loss at the stop", user))
            await user.press(.return)
            await user.settle()
            #expect(user.store.openedReview() == nil)
        }
    }
}
