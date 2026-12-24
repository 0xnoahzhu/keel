import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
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
            #expect(user.store.notificationEntries.contains { $0.item.title.hasSuffix("did not reach IBKR") })
        }
    }

    @Test("A95: no word from IBKR: the note says so, quitting asks first, and the word ends both")
    func onItsWay() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("QQQ", in: PortfolioTableView.self))
            await user.press("b")
            try await user.click(.named("Quantity", in: OrderFormView.self))
            await user.type("7")
            await user.press(.return)
            await user.press(.return, .command)
            if !user.sees(.kind(OrderReviewView.self)) { try await user.click(user.button("Review…")) }
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            await user.broker.meetNextOrder(with: .noWord)
            try await user.confirms()
            #expect(await user.waits { user.store.liveOpenOrders.contains(where: \.isUnconfirmed) })
            var hasQuit = false
            user.store.quitsAnyway = { hasQuit = true }
            #expect(user.store.asksBeforeQuitting())
            #expect(await user.nowSees("Quit Anyway"))
            try await user.click("Keep Keel Open")
            #expect(await user.nowMisses("Quit Anyway"))
            #expect(!hasQuit)
            #expect(user.store.asksBeforeQuitting())
            #expect(await user.nowSees("Quit Anyway"))
            try await user.click("Quit Anyway")
            #expect(await user.waits { hasQuit })
            try await user.broker.endSilence(arrives: true)
            #expect(await user.waits { !user.store.asksBeforeQuitting() })
        }
    }

    @Test("A95: the word comes while a second order of the same contract is under review: its line changes and has to be ticked anew")
    func wordBesideAReview() async throws {
        try await AppUser.opensKeel { user in
            @MainActor func reviews() async throws {
                await user.press("b")
                try await user.click(user.button("Review…"))
                #expect(await user.nowSees(.kind(OrderReviewView.self)))
            }
            @MainActor func line() -> OrderReviewWarningRow? { user.store.openedReview()?.review.warnings.first { $0.text.contains("second order") } }
            try await user.click(.row("QQQ", in: PortfolioTableView.self))
            try await reviews()
            await user.broker.meetNextOrder(with: .noWord)
            try await user.confirms()
            #expect(await user.waits { user.store.liveOpenOrders.contains(where: \.isUnconfirmed) })
            try await reviews()
            let before = try #require(line())
            #expect(before.text.hasPrefix("IBKR has not confirmed this order yet:"))
            try await user.click(.named(before.text, in: OrderReviewView.self))
            #expect(await user.waits { line()?.isTicked == true })
            try await user.broker.endSilence(arrives: true)
            #expect(await user.waits { line()?.text.hasPrefix("This order has reached IBKR meanwhile:") == true })
            let after = try #require(line())
            #expect(!after.isTicked && user.store.openedReview()?.review.footer.isConfirmEnabled == false)
            #expect(await user.nowSees(.named(after.text, in: OrderReviewView.self)))
        }
    }

    @Test("A95: Keel was ended before the answer: the banner names the order, and one click takes it away")
    func banner() async throws {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a95-window")
        defer { try? FileManager.default.removeItem(at: folder) }
        let contract = try Contract.stock("QQQ")
        let account = CanonicalMarket.accountId
        let clock = TestClock()
        try await DiskStore(rootDirectory: folder).keepOrderQuestion(OrderQuestion(
            id: "k90001", account: account, sentAt: clock.now,
            message: .order(BrokerOrderRequest(accountId: account, contract: contract, side: .buy, orderType: "LMT", quantity: 7, limitPrice: 400)),
            draft: nil, told: OrderDraft(contract: contract, side: .buy, orderType: "LMT", quantity: 7, limitPrice: 400)
        ))
        try await AppUser.opensKeel(folder: folder) { user in
            #expect(await user.waits { !user.store.trading.found.isEmpty })
            guard case .anotherMac(let title, _, _, _, _)? = user.store.connectionBanner else { Issue.record("no banner"); return }
            #expect(title.hasPrefix("Did not reach IBKR:") && title.contains("QQQ"), "\(title)")
            // The line at the bell says the same, and a click on it shows the chart where the order can be written again.
            let row = "Buy limit 400.00 \u{00D7} 7 QQQ did not reach IBKR"
            let bell = user.controller.toolbarController.bellButtonAnchor(in: user.controller.workspaceRootView)
            try await user.click(.at(bell.midX, bell.midY))
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
            try await user.click(.named(row, in: BellPopoverBodyView.self))
            #expect(await user.waits { user.store.navigation.page == .trade && user.store.navigation.activeSymbol == "QQQ" })
            #expect(await user.nowSees("Dismiss"))
            try await user.click("Dismiss")
            #expect(await user.waits { user.store.connectionBanner == nil })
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
