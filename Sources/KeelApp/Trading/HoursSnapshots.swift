import Foundation
import KeelCore
import KeelDomain
import KeelSimulate

/// 24/7 and the weekend (`HOURS-SPEC.md`, A51): the order window, its review, Orders, the toolbar and the replay bar.
public enum HoursSnapshots {
    public static let cases: [SnapshotCase] = [
        SnapshotCase(name: "ticket-stock-247") { ctx in
            await openTicket(ctx, tif: .day)
        },
        SnapshotCase(name: "ticket-stock-247-gtc") { ctx in
            await openTicket(ctx, tif: .gtc)
        },
        SnapshotCase(name: "ticket-247-types-menu") { ctx in
            await openTicket(ctx, tif: .gtc)
            let root = ctx.windowController.workspaceRootView
            root.frame = CGRect(origin: .zero, size: root.frame.size)
            root.layoutSubtreeIfNeeded()
            ctx.windowController.orderWindowSheetController.openOrderTypeMenu(highlightedType: .marketToLimit)
        },
        SnapshotCase(name: "ticket-review-247") { ctx in
            await openTicket(ctx, tif: .gtc)
            _ = ctx.windowController.orderWindowSheetController.triggerReviewButton()
            await TradingSnapshots.settleReviewPreviewAndArming(clock: ctx.clock, controller: ctx.windowController.orderWindowSheetController)
        },
        // A62: an order in Keel's own market.
        SnapshotCase(name: "order-demo") { ctx in
            ctx.store.openOrderTicket(symbol: "NVDA", side: .buy)
        },
        SnapshotCase(name: "orders-247") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            try await placeAlways(ctx)
            ctx.store.selectPortfolioTab(.orders)
        },
        // Saturday noon: the weekend in the toolbar, in the candles and in the order that works through it.
        SnapshotCase(name: "toolbar-weekend") { ctx in
            try await market(of: ctx, goesOnUntil: moment(day: 5, hour: 12), every: 900)
            _ = await ctx.store.dispatchCommand(.trade)
        },
        // Monday 10:00 AM: the weekend before it is one short block of the replay bar.
        SnapshotCase(name: "timeline-weekend") { ctx in
            try await market(of: ctx, goesOnUntil: moment(day: 7, hour: 10), every: 1_800)
            _ = await ctx.store.dispatchCommand(.trade)
            await ctx.settle()
            _ = ctx.store.enterReplay(at: moment(day: 5, hour: 20))
        },
        // A125: 12:42 PM of a day that closes early. The names in the bar, its ticks, the sentence and the order in words.
        SnapshotCase(name: "ticket-half-day") { ctx in
            try await market(of: ctx, goesOnUntil: moment(day: 24, hour: 12).addingTimeInterval(42 * 60), every: 7_200)
            await openTicket(ctx, tif: .day)
            ctx.windowController.orderWindowSheetController.applyTicketMutation { $0.chooseHours(.regular) }
        }
    ]

    private static func moment(day: Int, hour: Int) -> Date {
        TradeDate(year: 2026, month: 12, day: day).easternDate(hour: hour, minute: 0)
    }

    @MainActor
    private static func openTicket(_ ctx: SnapshotContext, tif: TimeInForce) async {
        _ = await ctx.store.dispatchCommand(.trade)
        _ = await ctx.store.dispatchCommand(.buy)
        ctx.windowController.syncFromStore()
        ctx.windowController.orderWindowSheetController.applyTicketMutation { vm in
            vm.setBracket(false)
            vm.chooseTimeInForce(tif)
            vm.chooseHours(.always)
        }
    }

    @MainActor
    private static func placeAlways(_ ctx: SnapshotContext) async throws {
        guard let contract = CanonicalMarket.contract(for: "NVDA") else { return }
        _ = try await ctx.store.broker.placeOrder(BrokerOrderRequest(
            accountId: CanonicalMarket.accountId, contract: contract, side: .buy, orderType: "LMT", quantity: 100, limitPrice: 180, tif: .gtc,
            tradingHours: .always
        ))
        await ctx.store.flushBrokerEvents()
    }

    /// Lets the simulated market trade until `end`, as if Keel had been open all the time.
    @MainActor
    private static func market(of ctx: SnapshotContext, goesOnUntil end: Date, every step: TimeInterval) async throws {
        guard let broker = ctx.store.broker as? SimulatedBroker else { return }
        // Nobody touches the Mac for days: it must not lock itself.
        try await ctx.store.changeSetting(.autoLock(.never))
        while ctx.clock.now < end {
            ctx.clock.setNow(min(end, ctx.clock.now.addingTimeInterval(step)))
            await broker.stepTick()
        }
        await ctx.store.flushBrokerEvents()
        await ctx.store.dismissInlineNote(in: .settings)
    }
}
