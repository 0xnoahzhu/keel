import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// A105: closing a position beside other orders, in the real window.
@Suite("Using the app: closing, and what works beside it")
@MainActor
struct UsingClosingWithOthersTests {
    private static func call(_ strike: Double) throws -> Contract {
        try Contract.option(underlying: "NVDA", expiry: "20261211", strike: strike, right: .call)
    }

    private func close(_ row: String, _ user: AppUser) async throws -> OrderReviewSession {
        try await user.rightClick(.row(row, in: PortfolioTableView.self))
        try await user.click(.named("Close Position…", in: KeelMenuView.self))
        #expect(await user.nowSees(.kind(OrderReviewView.self)))
        return try #require(user.store.openedReview())
    }

    @Test("1: closing an option that a strategy of Keel sells: the strategy is named with its legs, ticked, and gone before the option is sold")
    func strategyOnTheSameOption() async throws {
        try await AppUser.opensKeel { user in
            let (low, high) = (try Self.call(170), try Self.call(180))
            _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: low, side: .buy, orderType: "MKT", quantity: 5))
            for _ in 0..<3 { await user.broker.stepTick() }
            let strategy = try await user.broker.placeOrder(BrokerOrderRequest(
                contract: try Contract.stock("NVDA"), comboLegs: [
                    try ComboOrderLeg(conId: 0, ratio: 1, side: .sell, contract: low), try ComboOrderLeg(conId: 0, ratio: 1, side: .buy, contract: high)
                ],
                side: .sell, orderType: "LMT", quantity: 5, limitPrice: 90
            ))
            #expect(await user.waits { user.store.effectivePositions.contains { $0.contract.id == low.id } })
            #expect(await user.waits { user.store.liveOpenOrders.contains { $0.id == strategy.id } })
            await user.settle()
            let session = try await close("NVDA Dec 11 170 Call", user)
            let line = try #require(session.review.warnings.first { $0.id == OrderReviewViewModel.cancelledOrdersId })
            #expect(line.text.contains("Sell 5 NVDA Dec 11 170 C, Buy 5 NVDA Dec 11 180 C"), "\(line.text)")
            try await user.ticksAllWarnings()
            try await user.click(user.button("Confirm"))
            #expect(await user.waits { session.outcome != nil })
            #expect(!user.store.liveOpenOrders.contains { $0.id == strategy.id })
            #expect(user.store.liveCompletedOrders.contains { $0.order.id == strategy.id && $0.outcome == .cancelled })
        }
    }

    @Test("3: the stop fills while the review of the closing is open: Confirm is dimmed and stays so")
    func stopFillsUnderTheReview() async throws {
        try await AppUser.opensKeel { user in
            let session = try await close("NVDA", user)
            try await user.ticksAllWarnings()
            #expect(await user.waits { session.review.footer.isConfirmEnabled })
            await user.broker.setPriceOverride(165, for: try Contract.stock("NVDA"))
            for _ in 0..<4 { await user.marketMovesOnce() }
            #expect(await user.waits { !user.store.effectivePositions.contains { $0.contract.id == "stock:NVDA" && $0.quantity != 0 } })
            #expect(!session.review.footer.isConfirmEnabled && !session.review.footer.statusText.isEmpty)
            let orders = user.store.liveOpenOrders.count
            await user.press(.return)
            await user.settle()
            #expect(session.outcome == nil && user.store.liveOpenOrders.count == orders)
        }
    }

    @Test("3: the shares behind a covered call are sold while its review is open: the call is naked, that has to be ticked, and Return sends nothing")
    func sharesOfACoveredCallGo() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("Trade", "Option Chain")
            try await user.click(.named("Covered call", in: StrategyBuilderView.self))
            try await user.click(.named("Review…", in: StrategyBuilderView.self))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            try await user.ticksAllWarnings()
            let session = try #require(user.store.openedReview())
            #expect(await user.waits { session.review.footer.isConfirmEnabled })
            #expect(session.review.legs.contains { $0.sideText == "Held" } && !session.review.warnings.contains { $0.text.contains("Naked short call") })
            _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: try Contract.stock("NVDA"), side: .sell, orderType: "MKT", quantity: 600))
            for _ in 0..<3 { await user.marketMovesOnce() }
            #expect(await user.waits { session.review.warnings.contains { $0.mustTick && !$0.isTicked && $0.text.contains("Naked short call") } })
            #expect(!session.review.legs.contains { $0.sideText == "Held" } && user.button("Confirm")?.isEnabled == false)
            let orders = user.store.liveOpenOrders.count
            await user.press(.return)
            await user.settle()
            #expect(session.outcome == nil && user.store.liveOpenOrders.count == orders)
        }
    }

    @Test("5: without a price the review opens after a second, says what it waits for, and Confirm is dimmed; the first bid brings the limit")
    func firstPriceComesLate() async throws {
        try await AppUser.opensKeel { user in
            // A share of which this market never says a price.
            let share = try Contract.stock("ZZZQ")
            await user.broker.say([.positionsUpdated(
                accountId: try #require(user.store.shownAccount),
                positions: user.store.livePositions + [try Position(contract: share, quantity: 5, averagePrice: 3)]
            )])
            #expect(await user.waits { user.store.effectivePositions.contains { $0.contract.id == share.id } })
            await user.settle()
            let session = try await close("ZZZQ", user)
            #expect(session.review.isWithoutLimit && !session.review.footer.isConfirmEnabled)
            #expect(session.review.footer.statusText == "No limit yet: waiting for the first bid.")
            #expect(session.review.preview.askingText == "The preview comes with the limit.")
            await user.broker.say([.quoteUpdated(contractId: share.id, quote: Quote(symbol: "ZZZQ", last: 4, bid: 3.99, ask: 4.01))])
            #expect(await user.waits { session.review.ticket?.draft.limitPrice == 3.99 })
            #expect(session.review.previewRequest?.limitPrice == 3.99 && session.review.sentence.contains("limit 3.99"))
            #expect(!session.review.footer.statusText.hasPrefix("No limit yet"))
        }
    }
}
