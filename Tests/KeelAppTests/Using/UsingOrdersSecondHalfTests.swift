import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
import KeelSimulate
import KeelTestSupport
@testable import KeelUI

/// A114 with the hand and the eye: what the person clicks and reads.
@Suite("Using the app: orders, the second half (A114)", .timeLimit(.minutes(2)))
@MainActor
struct UsingOrdersSecondHalfTests {
    @Test("Closing a share without any price: the review offers to enter one, and the order window opens with the whole position")
    func entersAPrice() async throws {
        try await AppUser.opensKeel { user in
            let broker = try #require(user.store.broker as? SimulatedBroker), account = try #require(user.store.shownAccount)
            let share = try Contract.stock("ZZZQ")
            await broker.say([.positionsUpdated(
                accountId: account, positions: user.store.livePositions + [try Position(contract: share, quantity: 5, averagePrice: 3)]
            )])
            await user.settle()
            let closing = Task { await user.store.openClosingReview(contractId: share.id) }
            for _ in 0..<40 where user.store.openedReview() == nil {
                user.clock.advance(seconds: 0.2)
                await user.settle()
            }
            _ = await closing.value
            await user.settle()
            #expect(user.sees("Enter a Price\u{2026}"))
            try await user.click("Enter a Price\u{2026}")
            await user.settle()
            #expect(user.store.openedReview() == nil && user.draft?.contract.symbol == "ZZZQ")
            #expect(user.draft?.quantity == 5 && user.draft?.side == .sell && user.draft?.limitPrice == nil)
        }
    }

    @Test("Esc at the question about the closing order that is on its way stays in Keel")
    func staysAtTheQuestion() async throws {
        try await AppUser.opensKeel { user in
            let stop = try #require(user.store.liveOpenOrders.first { $0.contract.symbol == "NVDA" && $0.isProtectiveStopOrder })
            let draft = OrderDraft(contract: stop.contract, side: .sell, orderType: "LMT", quantity: 100, limitPrice: 184.10)
            let request = BrokerOrderRequest(contract: stop.contract, side: .sell, orderType: "LMT", quantity: 100, limitPrice: 184.10, closesPosition: true)
            let question = OrderQuestion(
                id: OrderQuestion.newClosingId(), account: stop.accountId, sentAt: user.clock.now, message: .order(request), draft: nil, told: draft,
                cancelled: [stop], clientId: 0
            )
            user.store.trading.closingsUnderWay[question.id] = question
            #expect(user.store.asksBeforeQuitting())
            await user.settle()
            #expect(user.sees("A position is being closed"))
            await user.press(.escape)
            await user.settle()
            #expect(user.store.overlays.confirmationAlert == nil)
            user.store.trading.closingsUnderWay = [:]
        }
    }
}
