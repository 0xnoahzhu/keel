import AppKit
import KeelCore
import KeelDomain
import KeelSimulate
import KeelStorage

/// The page History (`PLAN.md` `A59`).
enum HistorySnapshots {
    @MainActor
    static let cases: [SnapshotCase] = [
        SnapshotCase(name: "history-page") { ctx in
            await show(ctx)
            // With what an import brought in a line above the list.
            await importInvented(through: TradeDate(year: 2026, month: 11, day: 30), in: ctx)
            ctx.store.tradeHistory.closeNote()
        },
        SnapshotCase(name: "history-page-stock") { ctx in
            await show(ctx)
            ctx.store.tradeHistory.choose(stock: "NVDA")
        },
        SnapshotCase(name: "history-page-marked") { ctx in
            await show(ctx)
            ctx.store.tradeHistory.mark(TradeDate(year: 2026, month: 7, day: 1)...TradeDate(year: 2026, month: 8, day: 31))
        },
        SnapshotCase(name: "history-page-narrow") { ctx in
            await show(ctx)
            ctx.store.setSelection(ctx.store.tradeHistory.content.trades.first.map { .trade($0.id) })
            ctx.store.openPeek()
        },
        // The last statement has been taken out, in an account without fills today.
        SnapshotCase(name: "history-page-empty") { ctx in
            _ = ctx.store.enterReplay(dayOffset: -1, relativeMinuteET: 850)
            await show(ctx)
            await importInvented(through: TradeDate(year: 2026, month: 11, day: 30), in: ctx)
            for statement in ctx.store.tradeHistory.content.statements { await ctx.store.tradeHistory.remove(statement) }
            ctx.store.tradeHistory.closeNote()
        },
        SnapshotCase(name: "history-page-periods") { ctx in
            await show(ctx)
            await ctx.settle()
            _ = ctx.windowController.historyPageViewController.historyView.periodButton.accessibilityPerformPress()
        },
        SnapshotCase(name: "history-page-dates") { ctx in
            await show(ctx)
            ctx.store.tradeHistory.choose(.dates(TradeDate(year: 2026, month: 10, day: 1)...TradeDate(year: 2026, month: 10, day: 31)))
        },
        SnapshotCase(name: "history-page-result") { ctx in
            await show(ctx)
            await importInvented(through: TradeDate(year: 2026, month: 11, day: 30), in: ctx)
            await importInvented(through: TradeDate(year: 2026, month: 12, day: 3), in: ctx)
        },
        SnapshotCase(name: "history-page-statements") { ctx in
            await show(ctx)
            await ctx.settle()
            _ = ctx.windowController.historyPageViewController.historyView.statementsButton.accessibilityPerformPress()
        },
        // A62: a statement of an account that IB Gateway is not signed in to.
        SnapshotCase(name: "history-other-account-line", isLikeGateway: true) { ctx in
            await showOtherAccount(ctx)
        },
        SnapshotCase(name: "history-account-menu", isLikeGateway: true) { ctx in
            await showOtherAccount(ctx)
            await ctx.settle()
            _ = ctx.windowController.historyPageViewController.historyView.accountButton.accessibilityPerformPress()
        }
    ]

    @MainActor
    static func show(_ ctx: SnapshotContext) async {
        ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
        ctx.store.setSelection(nil)
        await ctx.store.navigate(to: .history)
        await ctx.store.market.settled()
    }

    @MainActor
    private static func showOtherAccount(_ ctx: SnapshotContext) async {
        await show(ctx)
        let invented = SampleTradeHistory.statement(through: TradeDate(year: 2026, month: 11, day: 30))
        guard let other = try? AccountNumber("U0000000") else { return }
        await ctx.store.tradeHistory.importStatement(ActivityStatement(
            account: other, period: invented.period, generatedAt: invented.generatedAt,
            trades: invented.trades.map {
                RecordedTrade(
                    account: other, contract: $0.contract, time: $0.time, tradeDate: $0.tradeDate, signedQuantity: $0.signedQuantity,
                    price: $0.price, amount: $0.amount, commission: $0.commission, realizedProfit: $0.realizedProfit, codes: $0.codes, number: $0.number
                )
            }
        ))
        ctx.store.tradeHistory.closeNote()
    }

    @MainActor
    private static func importInvented(through day: TradeDate, in ctx: SnapshotContext) async {
        let invented = SampleTradeHistory.statement(through: day)
        await ctx.store.tradeHistory.importStatement(ActivityStatement(
            account: invented.account, period: invented.period, generatedAt: invented.generatedAt, trades: invented.trades
        ))
    }
}
