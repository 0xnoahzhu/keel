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
            #expect(await user.nowSees(.kind(OrderReviewView.self)))
            #expect(user.sees("Exercise Option"))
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
            #expect(await user.nowSees("Sell NVDA"))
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

    @Test("T5: the menus of the chart and of its toolbar open at the pointer", arguments: [CGSize(width: 1440, height: 900), CGSize(width: 960, height: 600)])
    func menusOfChartOpenAtPointer(size: CGSize) async throws {
        try await AppUser.opensKeel(width: size.width, height: size.height) { user in
            try await user.chooses("View", "Trade")
            let chart = Spot.view(user.controller.tradePageViewController.chartCanvasView)
            for share in [0.2, 0.7] {
                try await user.rightClick(chart.part(0.4, share))
                try await user.expectsMenuAtPointer("the chart at \(share)")
                await user.press(.escape)
            }
            for name in ["Indicators", "Measure", "Patterns"] where user.sees(.named(name)) {
                let button = try await user.frame(of: .named(name))
                try await user.click(.named(name))
                #expect(try await user.distance(from: .kind(KeelMenuView.self), to: button) <= 8, "\(name)")
                await user.press(.escape)
            }
        }
    }

    @Test("T5: the menu of a contract in the chain opens at the pointer")
    func menuOfContractOpensAtPointer() async throws {
        try await AppUser.opensKeel(width: 1100, height: 700) { user in
            try await user.chooses("View", "Trade")
            try await user.click("Options")
            let chain = Spot.view(user.controller.tradePageViewController.optionChainViewController.view)
            for share in [0.5, 0.8] {
                try await user.rightClick(chain.part(0.2, share))
                try await user.expectsMenuAtPointer("the chain at \(share)")
                await user.press(.escape)
            }
        }
    }

    @Test("T15: the number beside Alert… opens the alerts of this symbol, beside the number")
    func numberOpensAlertsOfSymbol() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            let number = Spot.named("1", in: TradeQuoteHeaderView.self)
            let place = try await user.frame(of: number)
            try await user.click(number)
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
            let bell = user.controller.alertsCoordinator.notifications
            #expect(bell.tab == .alerts)
            #expect(bell.alertSymbol == "NVDA")
            #expect(try await user.distance(from: .kind(BellPopoverBodyView.self), to: place) <= 24)
        }
    }

    @Test("T24: the note about an alert that was set on the chart stands on this chart and nowhere else")
    func chartNoteStandsOnce() async throws {
        try await AppUser.opensKeel { user in
            try await user.chooses("View", "Trade")
            try await user.rightClick(.view(user.controller.tradePageViewController.chartCanvasView).part(0.4, 0.3))
            let item = try #require(user.sight.things().first { $0.name.hasPrefix("Alert at") })
            try await user.click(.row(item.name))
            #expect(await user.waits { user.notes("NVDA").count == 1 })
            #expect(user.notes("NVDA").first?.superview === user.controller.tradePageViewController.chartCanvasView.superview)
            try await user.click(.row("AAPL", in: ListPaneView.self))
            #expect(await user.waits { user.notes("NVDA").isEmpty })
            try await user.click(.row("NVDA", in: ListPaneView.self))
            #expect(await user.waits { user.notes("NVDA").count == 1 })
            let alerts = user.store.alertEngineState.rules.count
            try await user.click("Undo")
            #expect(await user.waits { user.store.alertEngineState.rules.count == alerts - 1 })
        }
    }
}
