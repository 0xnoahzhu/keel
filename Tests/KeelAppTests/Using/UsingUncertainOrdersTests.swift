import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// A33: what a person reads when IBKR refuses a change, and when the connection breaks under an order.
@Suite("Using the app: orders that IBKR refuses or does not answer")
@MainActor
struct UsingUncertainOrdersTests {
    @Test("orders-1: a refused change says so in its review, and the order stays in the list as it was")
    func refusedChange() async throws {
        try await AppUser.opensKeel { user in
            let order = try #require(user.store.liveOpenOrders.first { $0.contract.symbol == "AMD" })
            try await user.click("Orders 4")
            let row = Spot.row("AMD", in: PortfolioTableView.self)
            try await user.click(row)
            try await user.click(row.part(0.886, 0.5))
            try await user.click(.kind(NSTextField.self, in: ModifyOrderPopover.self))
            await user.press("a", .command)
            await user.type("135")
            await user.press(.return)
            #expect(await user.nowSees("Review Change"))
            await user.broker.meetNextOrder(with: .refused(code: 201, reason: "Margin exceeded"))
            try await user.confirms()
            #expect(await user.nowSees(.named("IBKR refused the change: Margin exceeded.", in: OrderReviewView.self)))
            #expect(user.store.liveOpenOrders.first { $0.id == order.id }?.limitPrice == order.limitPrice)
            #expect(!user.button("Confirm").isEnabled)
        }
    }

    @Test("orders-6: the connection breaks while the order leaves: the review says that nobody knows, and the order cannot go twice")
    func answerLost() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("QQQ", in: PortfolioTableView.self))
            await user.press("b")
            try await user.click(.named("Quantity", in: OrderFormView.self))
            await user.type("7")
            await user.press(.return)
            await user.press(.return, .command)
            if !user.sees(.kind(OrderReviewView.self)) { try await user.click(user.button("Review…")) }
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            await user.broker.meetNextOrder(with: .answerLost(arrives: false))
            try await user.confirms()
            #expect(await user.nowSees(.named("It is not known whether the order arrived.", in: OrderReviewView.self)))
            #expect(!user.sees(.named("This order cannot be sent.", in: OrderReviewView.self)))
            #expect(!user.button("Confirm").isEnabled)
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderReviewView.self)))
            #expect(user.draft == nil && user.store.parkedOrderDraftsByKey.isEmpty)
            await user.broker.setConnectionUp(true)
            #expect(await user.waits { user.store.parkedOrderDraftsByKey.values.first?.quantity == 7 }, "It never arrived: offered again.")
            #expect(user.store.notificationEntries.contains { $0.item.title == "An order did not reach IBKR" })
        }
    }
}

extension AppUser {
    /// Ticks what must be ticked and confirms the review.
    fileprivate func confirms() async throws {
        await waits(.seconds(2))
        for box in sight.things().filter({ $0.role == "CheckBox" }) { try await click(.named(box.name, in: OrderReviewView.self)) }
        #expect(await waits { self.button("Confirm").isEnabled })
        try await click(button("Confirm"))
    }
}
