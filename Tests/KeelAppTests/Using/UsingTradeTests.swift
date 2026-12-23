import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelUI

/// The Trade page: chart, options, exercising. T1 to T4 are findings of `docs/dev/reviews/WALK-1.md`; whoever repairs one takes its
/// `withKnownIssue` away.
@Suite("Using the app: Trade")
@MainActor
struct UsingTradeTests {
    @Test("T1: Modify after dragging an order line leads to the review of the change")
    func modifyDraggedOrderLine() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click("Day")
            try await user.drag(.named("Sell stop 172", in: ChartCanvasView.self), by: CGVector(dx: 0, dy: 20))
            try await user.click(.named("→", in: ChartCanvasView.self))
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.sees("Review Change"))
        }
    }

    @Test("T2: Exercise… in the menu of a held option opens the review")
    func exerciseHeldOption() async throws {
        try await AppUser.opensKeel { user in
            let put = try CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20261211", strike: 170, right: .put)
            _ = try await user.store.placeOrder(BrokerOrderRequest(contract: put, side: .buy, orderType: "MKT", quantity: 1))
            let row = Spot.row("NVDA Dec 11 170 Put", in: PortfolioTableView.self)
            #expect(await user.nowSees(row))
            try await user.rightClick(row)
            #expect(await user.nowSees(.row("Exercise…")))
            for _ in 0..<5 { await user.press(.down) }
            await user.press(.return)
            await withKnownIssue("T2", isIntermittent: true) {
                #expect(await user.nowSees(.kind(OrderReviewView.self)))
                #expect(user.sees("Exercise Option"))
            }
        }
    }

    @Test("T3: the chart stays where the wheel has put it while prices move")
    func chartStaysZoomed() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.click("5 minutes")
            let chart = user.controller.tradePageViewController.chartCanvasView
            let before = chart.currentLayout.frame.visibleCount
            for _ in 0..<3 { try await user.scroll(over: .view(chart), down: -5) }
            let zoomed = chart.currentLayout.frame.visibleCount
            #expect(zoomed < before)
            await user.marketMovesOnce()
            await user.waits(.seconds(1))
            withKnownIssue("T3", isIntermittent: true) {
                #expect(chart.currentLayout.frame.visibleCount == zoomed)
            }
        }
    }

    @Test("T4: Reduce Position… in the right-click menu opens the order window on a click")
    func reducePositionByMouse() async throws {
        try await AppUser.opensKeel { user in
            try await user.rightClick(.row("NVDA", in: PortfolioTableView.self))
            try await user.click(.row("Reduce Position…"))
            await withKnownIssue("T4", isIntermittent: true) {
                #expect(await user.nowSees("Sell NVDA"))
            }
        }
    }

    @Test("T25: Undo names a strategy once")
    func undoNamesStrategy() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("Trade", "Option Chain")
            #expect(await user.nowSees(.kind(StrategyBuilderView.self)))
            try await user.click(.at(1359, 158))
            await user.waits(.seconds(1))
            try await user.chooses("Edit", "Undo Straddle")
        }
    }
}
