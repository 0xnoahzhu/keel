import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
import KeelTestSupport
@testable import KeelUI

@Suite("Using the app: a strategy that is placed again")
@MainActor
struct UsingAStrategyAgainTests {
    @Test("Place Again of a cancelled iron condor: the builder has its legs, its price and its time in force, and the order window stays closed")
    func condorAgain() async throws {
        try await AppUser.opensKeel { user in
            let page = user.controller.tradePageViewController.optionChainViewController
            try await user.chooses("Trade", "Option Chain")
            try await user.click(.named("Iron condor"))
            #expect(await user.waits { page.viewModel.builder.reviewSubject != nil })
            // Two of them at a price nobody pays, good till cancelled, and cancelled again.
            var sent = try #require(page.viewModel.builder.reviewSubject).draft
            (sent.quantity, sent.limitPrice, sent.tif) = (2, 4.5, .gtc)
            let order = try await user.broker.placeOrder(BrokerOrderRequest(draft: sent))
            #expect(await user.waits { user.store.effectiveOpenOrders.contains { $0.id == order.id } })
            try await user.broker.cancelOrder(id: order.id)
            #expect(await user.waits { user.store.liveCompletedOrders.contains { $0.order.id == order.id } })
            // Other legs stand in the builder meanwhile.
            try await user.click(.named("Clear", in: StrategyBuilderView.self))
            try await user.click(.named("Long call"))
            #expect(await user.waits { page.viewModel.builder.legs.count == 1 })

            await user.press("1", .command)
            try await user.click("Cancelled 3")
            try await user.rightClick(.row("Sell NVDA Iron condor", in: PortfolioTableView.self))
            try await user.click(.row("Place Again…"))
            #expect(await user.waits { page.viewModel.builder.legs.count == 4 })
            #expect(user.draft == nil, "The order window knows one contract: it would sell the stock.")
            #expect(user.sees(.kind(StrategyBuilderView.self)))
            #expect(await user.waits { page.viewModel.builder.reviewSubject != nil })
            let again = try #require(page.viewModel.builder.reviewSubject).draft
            #expect(again.side == sent.side && again.quantity == 2 && again.limitPrice == 4.5 && again.tif == .gtc)
            func legs(_ draft: OrderDraft) -> [String] { draft.comboLegs.map { "\($0.side) \($0.ratio) \($0.contract?.displayLabel ?? "?")" }.sorted() }
            #expect(legs(again) == legs(sent))
            // Undo brings back what stood there.
            try await user.click(.named("Undo", in: StrategyBuilderView.self))
            #expect(await user.waits { page.viewModel.builder.legs.count == 1 })
        }
    }

    @Test("The preview of a cancelled strategy places it again in the builder too")
    func fromThePreview() async throws {
        try await AppUser.opensKeel { user in
            let page = user.controller.tradePageViewController.optionChainViewController
            try await user.chooses("Trade", "Option Chain")
            try await user.click(.named("Iron condor"))
            #expect(await user.waits { page.viewModel.builder.reviewSubject != nil })
            var sent = try #require(page.viewModel.builder.reviewSubject).draft
            sent.limitPrice = 4.5
            let order = try await user.broker.placeOrder(BrokerOrderRequest(draft: sent))
            try await user.broker.cancelOrder(id: order.id)
            #expect(await user.waits { user.store.liveCompletedOrders.contains { $0.order.id == order.id } })
            try await user.click(.named("Clear", in: StrategyBuilderView.self))
            await user.press("1", .command)
            try await user.click("Cancelled 3")
            try await user.click(.row("Sell NVDA Iron condor", in: PortfolioTableView.self))
            await user.press(" ")
            try await user.click(.named("Place Again…"))
            #expect(await user.waits { page.viewModel.builder.legs.count == 4 })
            #expect(user.draft == nil && page.viewModel.builder.reviewSubject?.draft.limitPrice == 4.5)
        }
    }
}
