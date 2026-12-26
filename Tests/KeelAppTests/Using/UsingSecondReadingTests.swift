import AppKit
import KeelDomain
import KeelSimulate
import KeelTestSupport
import KeelUI
import Testing
@testable import KeelApp
@testable import KeelCore

/// A83: what a person can press while an order is on its way, and what is asked and shown once (`READ-2.md`).
@Suite("Using Keel after the second reading (A83)", .serialized)
@MainActor
struct UsingSecondReadingTests {
    /// Confirm is pressed and IBKR says nothing yet; then everything that leaves a window is pressed.
    private func leavesWhileSending(_ user: AppUser) async throws -> OrderReviewSession {
        try await user.ticksAllWarnings()
        let session = try #require(user.store.openedReview())
        await user.broker.meetNextOrder(with: .late)
        try await user.click(user.button("Confirm"))
        #expect(await user.waits { session.review.arming.isSending })
        await user.press(.escape)
        await user.press("w", .command)
        await user.press(.escape)
        await user.press(.return)
        #expect(user.sees(.kind(OrderReviewView.self)), "The review stands.")
        #expect(user.store.openedReview() === session && session.review.arming.isSending)
        return session
    }

    private func answers(_ user: AppUser, _ session: OrderReviewSession) async {
        for _ in 0..<200 where session.review.arming.isSending {
            await user.broker.answerLateOrder()
            await user.waits(.milliseconds(50))
        }
        #expect(await user.waits { user.store.openedReview() == nil })
    }

    @Test("Esc, Command-W and Return after Confirm: the review of an order stands, and exactly one order arrives (OUT2-1)")
    func leavesAnOrder() async throws {
        try await AppUser.opensKeel { user in
            let before = await user.broker.openOrders().count
            try await user.opensOrder(.init(.buy, 100, "AMD", limit: 140))
            #expect(await user.nowSees("Buy AMD"))
            try await user.click(user.button("Review…"))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            let session = try await leavesWhileSending(user)
            await answers(user, session)
            #expect(await user.waits { !user.sees(.kind(OrderReviewView.self)) })
            #expect(await user.broker.openOrders().count == before + 1)
            #expect(user.store.activeOrderDraft == nil)
        }
    }

    @Test("The same for a closing order, which cancels a stop first (OUT2-1)")
    func leavesAClosingOrder() async throws {
        try await AppUser.opensKeel { user in
            try await user.click(.row("TSLA Dec 18 340 Put", in: PortfolioTableView.self))
            try await user.chooses("Trade", "Close Position…")
            #expect(await user.nowSees("Close Position"))
            let position = try #require(user.store.effectivePositions.first { $0.contract.symbol == "TSLA" && $0.contract.option?.strike == 340 })
            let session = try await leavesWhileSending(user)
            await answers(user, session)
            await user.marketMovesOnce()
            let orders = await user.broker.openOrders() + (await user.broker.completedOrders(of: position.accountId).map(\.order))
            let closing = orders.filter { $0.contract.id == position.contract.id && $0.side == .buy }
            #expect(closing.count == 1, "\(closing.map(\.id))")
        }
    }

    @Test("The same for an exercise, which cannot be cancelled (OUT2-1)")
    func leavesAnExercise() async throws {
        try await AppUser.opensKeel { user in
            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call, conId: nil)
            _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: call, side: .buy, orderType: "MKT", quantity: 3))
            #expect(await user.waits { user.store.effectivePositions.contains { $0.contract.option?.strike == 170 } })
            let held = try #require(user.store.effectivePositions.first { $0.contract.option?.strike == 170 })
            #expect(await user.store.openExerciseReview(held.contract) == nil)
            #expect(await user.nowSees("Exercise Option"))
            let session = try await leavesWhileSending(user)
            await answers(user, session)
            #expect(user.store.trading.sentExercises.count == 1)
        }
    }

    @Test("The size that IBKR suggests cannot be taken while the order is on its way (OUT2-X2)")
    func suggestedSizeWhileSending() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(.buy, 1_000, "AMD", limit: 140))
            #expect(await user.nowSees("Buy AMD"))
            try await user.click(user.button("Review…"))
            #expect(await user.waits { user.store.openedReview()?.review.preview.useSuggestionTitle != nil })
            let title = try #require(user.store.openedReview()?.review.preview.useSuggestionTitle)
            #expect(await user.waits { user.button(title)?.isEnabled == true })
            let session = try await leavesWhileSending(user)
            #expect(user.button(title)?.isEnabled == false)
            try await user.click(user.button(title))
            #expect(session.review.reviewedDraft?.quantity == 1_000 && session.review.arming.isSending)
            await answers(user, session)
        }
    }

    @Test("The options page asks for a refused preview once, however often prices move, and says IBKR's words (OUT2-2)")
    func refusedPreview() async throws {
        try await AppUser.opensKeel { user in
            await user.broker.refusePreviews(with: .orderRejected(code: 201, reason: "No permission for this strategy"))
            try await user.chooses("Trade", "Option Chain")
            try await user.click(.named("Bull call spread", in: StrategyBuilderView.self))
            #expect(await user.waits { user.showsText("No permission for this strategy") })
            let asked = await user.broker.previewsAsked
            #expect(asked > 0)
            for _ in 0..<20 { await user.marketMovesOnce() }
            #expect(await user.broker.previewsAsked == asked)
            #expect(user.showsText("No permission for this strategy"))
        }
    }

    @Test("A side of a cheap combination that has no price: its button takes nothing, and the word says so in the field (NUM2-3)")
    func sideWithoutPrice() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("Trade", "Option Chain")
            // Worth a few cents, with quotes that are wider together.
            try await user.click(.named("Add to the strategy: buy one NVDA Dec 11 185 Call"))
            try await user.click(.named("Add to the strategy: sell one NVDA Dec 11 190 Call"))
            try await user.click(.named("Add to the strategy: sell one NVDA Dec 11 192.5 Call"))
            #expect(await user.waits { user.strategy?.legRows.count == 3 })
            let net = try #require(user.strategy).net
            #expect(net.buttons.map { $0.disabledReason == nil } == [false, true, true], "\(net.buttons.map(\.priceText))")
            try await user.click(.named("Bid", in: StrategyBuilderView.self))
            #expect(user.strategy?.draft.netText == "" && user.strategy?.net.fieldText == net.fieldText)
            try await user.click(.named("Net limit price"))
            await user.press("a", .command)
            await user.type("bid")
            #expect(await user.waits { user.showsText("No price at Bid right now.") })
            await user.press(.return)
            #expect(!user.sees(.kind(OrderReviewView.self)) && user.strategy?.draft.netText == "bid")
            try await user.click(.named("Ask", in: StrategyBuilderView.self))
            #expect(await user.waits { user.strategy?.netPrice ?? 0 > 0 && user.strategy?.net.problem == nil })
        }
    }

    @Test("An account number in the lines of an alert window is drawn as dots where those are asked for (DISK2-4)")
    func hiddenInAlerts() {
        let before = KeelTypography.hiddenTexts
        defer { KeelTypography.hiddenTexts = before }
        KeelTypography.hiddenTexts = ["DU0000000"]
        let view = AlertsTextView(size: 13, lineHeight: 16, theme: KeelTheme())
        view.text = "Watched for DU0000000"
        #expect(view.attributedText.string.contains("Watched for") && !view.attributedText.string.contains("0000000"))
    }
}

extension AppUser {
    fileprivate var strategy: StrategyBuilderViewModel? {
        controller.tradePageViewController.optionChainViewController.strategyBuilderView.builder
    }

    fileprivate func showsText(_ part: String) -> Bool {
        sight.things().contains { $0.name.contains(part) || $0.value.contains(part) } || drawnTexts().contains { $0.text.contains(part) }
    }
}
