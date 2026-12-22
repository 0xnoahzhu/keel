import AppKit
import KeelCore
import KeelDomain
import KeelSimulate

/// `A05` Space Quick Look (`Peek`) snapshot registry (`PLAN.md` A05 & "Working at the same time" item 4, `reference/ui-shots/README.md`).
public enum PeekSnapshots {
    public static let cases: [SnapshotCase] = [
        // 1. Kind 1 (`QK1`): Stock position `NVDA` (`peek-stock-position-{light,dark}.png`)
        SnapshotCase(name: "peek-stock-position") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.setSelection(.position(id: "NVDA"))
            ctx.store.openPeek()
        },

        // 2. Kind 2 (`QK2`): Option position `TSLA Dec 18 340 Put` (`peek-option-position-{light,dark}.png`)
        SnapshotCase(name: "peek-option-position") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.setSelection(.position(id: "TSLA-P340"))
            ctx.store.openPeek()
        },

        // 3. Kind 3 (`QK3`): Symbol `AMZN` Overview (`peek-symbol-{light,dark}.png`)
        SnapshotCase(name: "peek-symbol") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.setSelection(.symbol("AMZN"))
            ctx.store.openPeek()
        },

        // 4. Kind 3 (`QK3`): Symbol `AMZN` Book tab (`peek-symbol-book-{light,dark}.png`)
        SnapshotCase(name: "peek-symbol-book") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.setSelection(.symbol("AMZN"))
            ctx.store.openPeek()
            ctx.store.selectPeekTab(.book)
        },

        // 5. Kind 4 (`QK4`): Working order `AMD Buy 200 limit 134.00` (`peek-working-order-{light,dark}.png`)
        SnapshotCase(name: "peek-working-order") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.selectPortfolioTab(.orders)
            ctx.store.setSelection(.order(id: "o2"))
            ctx.store.openPeek()
        },

        // 6. Kind 5 (`QK5`): Execution fill `AAPL Sold @ 222.80` (`peek-fill-{light,dark}.png`)
        SnapshotCase(name: "peek-fill") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.selectPortfolioTab(.filled)
            ctx.store.setPortfolioFillRange(.today)
            await ctx.windowController.portfolioPageViewController.refreshFromLedger()
            ctx.store.setSelection(.fill(id: "f1"))
            ctx.store.openPeek()
        },

        // 7. Kind 6 (`QK6`): Cancelled order `NVDA Sell 100 limit 195.00` (`peek-cancelled-{light,dark}.png`)
        SnapshotCase(name: "peek-cancelled") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.selectPortfolioTab(.cancelled)
            ctx.store.setSelection(.cancelledOrder(id: "c1"))
            ctx.store.openPeek()
        },

        // 8. Kind 8 (`QK8`): Rejected-stop notification `n1` (`peek-notification-reject-{light,dark}.png`)
        SnapshotCase(name: "peek-notification-reject") { ctx in
            await ctx.store.navigate(to: .notifications)
            ctx.store.setSelection(.notification(id: "n1"))
            ctx.store.openPeek()
        },

        // 9. Kind 10 (`QK10`): Read-only US index `SPX` on Trade (`peek-index-{light,dark}.png`)
        SnapshotCase(name: "peek-index") { ctx in
            await ctx.store.selectSymbol("SPX", page: .trade, tradeSubView: .chart)
            ctx.store.setSelection(.index("SPX"))
            ctx.store.openPeek()
        },

        // 10. Kind 11 (`QK11`): Multi-selected positions `NVDA + AAPL` (`peek-several-positions-{light,dark}.png`)
        SnapshotCase(name: "peek-several-positions") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.setSelection(.position(id: "NVDA"))
            _ = ctx.store.toggleMultiSelectedPosition(id: "AAPL")
            ctx.store.openPeek()
        },

        // 11. Kind 7 (`Q-P-Contract`): Single option contract `NVDA Dec 18 185 Call` (`Payoff | Price`)
        SnapshotCase(name: "peek-option-contract-payoff") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            let callContract = try CanonicalMarket.optionContract(
                underlying: "NVDA",
                expiry: "20261218",
                strike: 185.0,
                right: .call
            )
            ctx.store.previewOptionContract(callContract)
            ctx.store.openPeek()
        },

        // 12. Kind 9 (`Q-P-Day`): Past trading day `Thu, Dec 3` account P&L curve
        SnapshotCase(name: "peek-trading-day") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.selectPortfolioTab(.filled)
            ctx.store.setPortfolioFillRange(.sevenDays)
            ctx.store.setDisplayMode(.gallery, for: .portfolio)
            await ctx.windowController.portfolioPageViewController.refreshFromLedger()
            // IB has answered for this day and today: every fill of both is on record.
            let today = SessionSchedule.usEquities.tradeDate(at: ctx.clock.now)
            _ = try await ctx.store.orderLedger.recordGatewayExecutions(
                ctx.store.liveExecutions,
                coveredTradeDates: [SessionSchedule.usEquities.previousTradingDay(before: today), today],
                answeredAt: ctx.clock.now
            )
            ctx.store.setSelection(.tradeDay(id: "d-1"))
            ctx.store.openPeek()
        },

        // Kind 9 of a day whose fills are not all on record: no figure and no curve, and one sentence that says so
        SnapshotCase(name: "peek-trading-day-unknown") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.selectPortfolioTab(.filled)
            ctx.store.setPortfolioFillRange(.sevenDays)
            ctx.store.setDisplayMode(.gallery, for: .portfolio)
            await ctx.windowController.portfolioPageViewController.refreshFromLedger()
            ctx.store.setSelection(.tradeDay(id: "d-1"))
            ctx.store.openPeek()
        },

        // 13. Kind 4 `Details` tab showing the 5-session `QP.coverage` trading-hours bar
        SnapshotCase(name: "peek-order-details-coverage") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.selectPortfolioTab(.orders)
            ctx.store.setSelection(.order(id: "o2"))
            ctx.store.openPeek()
            ctx.store.selectPeekTab(.details)
        },

        // 14. Kind 1 `News` tab showing symbol & market headlines
        SnapshotCase(name: "peek-stock-news") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.setSelection(.position(id: "NVDA"))
            ctx.store.openPeek()
            ctx.store.selectPeekTab(.news)
        },

        // 15. Kind 1 `More ⌄` overflow menu open above the command bar
        SnapshotCase(name: "peek-stock-more-menu") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.setSelection(.position(id: "NVDA"))
            ctx.store.openPeek()
            ctx.store.togglePeekMoreMenu()
        },

        // 16. Detached floating Peek card (`R2`) over full-width un-reflowed Portfolio table
        SnapshotCase(name: "peek-floating-detached") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.setSelection(.position(id: "NVDA"))
            ctx.store.openPeek()
            ctx.store.floatPeek(to: PeekPanelPoint(x: 420.0, y: 112.0))
        }
    ]
}
