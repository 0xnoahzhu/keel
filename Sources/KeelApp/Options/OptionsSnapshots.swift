import AppKit
import KeelCore
import KeelDomain
import KeelSimulate

/// `A07` Option Chain, Multi-Leg Strategy Builder & Exercise snapshot registry
/// (`PLAN.md` A07 & "Working at the same time" item 4, `reference/ui-shots/README.md`).
public enum OptionsSnapshots {
    public static let cases: [SnapshotCase] = [
        SnapshotCase(name: "options-chain") { ctx in
            await openOptionsChain(for: "NVDA", in: ctx)
        },
        SnapshotCase(name: "options-strategy-iron-condor") { ctx in
            let oc = await openOptionsChain(for: "NVDA", in: ctx)
            _ = await oc.applyStrategyTemplate(.ironCondor)
        },
        SnapshotCase(name: "options-strategy-covered-call") { ctx in
            let oc = await openOptionsChain(for: "NVDA", in: ctx)
            _ = await oc.applyStrategyTemplate(.coveredCall)
        },
        SnapshotCase(name: "options-ticket-review") { ctx in
            let oc = await openOptionsChain(for: "NVDA", in: ctx)
            _ = await oc.applyStrategyTemplate(.coveredCall)
            // Review waits until the legs have prices of now (`A98`).
            await ctx.settle()
            _ = await oc.openComboReviewFromBuilder()
            await Task.yield()
            ctx.clock.advance(by: .milliseconds(700))
            await Task.yield()
        },
        SnapshotCase(name: "options-contract-menu") { ctx in
            let oc = await openOptionsChain(for: "NVDA", in: ctx)
            oc.chainTableView.focusChain()
            ctx.windowController.syncFromStore()
            ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            let anchorPt = contractMenuRootPoint(strike: 172.5, right: .put, in: ctx)
            _ = oc.presentContextMenuForContract(strike: 172.5, right: .put, atRootPoint: anchorPt)
        },
        SnapshotCase(name: "options-held-contract-menu") { ctx in
            _ = try await seedLongNVDAPut170(in: ctx)
            let oc = await openOptionsChain(for: "NVDA", in: ctx)
            oc.chainTableView.focusChain()
            ctx.windowController.syncFromStore()
            ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            let anchorPt = contractMenuRootPoint(strike: 170.0, right: .put, in: ctx)
            _ = oc.presentContextMenuForContract(strike: 170.0, right: .put, atRootPoint: anchorPt)
        },
        SnapshotCase(name: "options-exercise") { ctx in
            let nvdaPut = try await seedLongNVDAPut170(in: ctx)
            _ = await openOptionsChain(for: "NVDA", in: ctx)
            _ = await ctx.store.openExerciseReview(nvdaPut)
            // The arming delay starts in a task of its own: the clock moves only once that task waits for it.
            for _ in 0..<8 { await Task.yield() }
            ctx.clock.advance(by: .milliseconds(700))
            for _ in 0..<8 { await Task.yield() }
        },
        SnapshotCase(name: "options-columns") { ctx in
            let oc = await openOptionsChain(for: "NVDA", in: ctx)
            ctx.windowController.syncFromStore()
            ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            oc.toggleColumnChooserPopover()
        },
        SnapshotCase(name: "options-index") { ctx in
            await openOptionsChain(for: "SPX", in: ctx)
        },
        // An expiry of 165 strikes, opened at the held contract 46 strikes above the price.
        SnapshotCase(name: "options-chain-far-strike", longExpiry: .nvidia) { ctx in
            let held = ctx.store.effectivePositions.first { $0.contract.option?.strike == LongExpiry.nvidia.heldStrike }?.contract
            await ctx.store.openOptionChain(of: "NVDA", at: held)
            await openOptionsChain(for: "NVDA", in: ctx)
        }
    ]

    @MainActor
    @discardableResult
    private static func openOptionsChain(
        for symbol: String,
        in ctx: SnapshotContext
    ) async -> OptionChainViewController {
        await ctx.store.selectSymbol(symbol, page: .trade, tradeSubView: .optionChain)
        ctx.windowController.syncFromStore()
        ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
        let oc = ctx.windowController.tradePageViewController.optionChainViewController
        await oc.ensureChainLoaded()
        ctx.windowController.syncFromStore()
        ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
        return oc
    }

    @MainActor
    private static func contractMenuRootPoint(
        strike: Double,
        right: OptionRight,
        in ctx: SnapshotContext
    ) -> CGPoint {
        let oc = ctx.windowController.tradePageViewController.optionChainViewController
        let root = ctx.windowController.workspaceRootView
        if let askRect = oc.chainTableView.cellFrame(strike: strike, right: right, column: .ask) {
            return root.convert(CGPoint(x: askRect.minX + 6, y: askRect.maxY - 3), from: oc.chainTableView)
        }
        return CGPoint(x: 820, y: 340)
    }

    @MainActor
    private static func seedLongNVDAPut170(in ctx: SnapshotContext) async throws -> Contract {
        let nvdaPut = try CanonicalMarket.optionContract(
            underlying: "NVDA",
            expiry: "20261211",
            strike: 170.0,
            right: .put
        )
        _ = try await ctx.store.placeOrder(
            BrokerOrderRequest(
                accountId: CanonicalMarket.accountId,
                contract: nvdaPut,
                side: .buy,
                orderType: "MKT",
                quantity: 1
            )
        )
        await ctx.store.stepSimulatedTick(count: 1)
        await ctx.store.flushBrokerEvents()
        await ctx.store.dismissInlineNote(in: .orders)
        return nvdaPut
    }
}
