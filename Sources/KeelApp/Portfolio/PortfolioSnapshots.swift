import AppKit
import KeelCore
import KeelDomain
import KeelSimulate
import KeelStorage

/// `A02` Portfolio snapshot registry (`PLAN.md` A02 & "Working at the same time" item 4, `reference/ui-shots/README.md`).
public enum PortfolioSnapshots {
    public static let cases: [SnapshotCase] = [
        SnapshotCase(name: "portfolio-positions") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.setSelection(.position(id: "NVDA"))
        },
        // A14: Portfolio beside the docked panel, at the smallest window width.
        SnapshotCase(name: "portfolio-peek-narrow", size: CGSize(width: 960, height: 600)) { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.setSelection(.position(id: "NVDA"))
            ctx.store.openPeek()
        },
        SnapshotCase(name: "portfolio-orders") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.selectPortfolioTab(.orders)
            ctx.store.setSelection(nil)
        },
        SnapshotCase(name: "portfolio-filled") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.selectPortfolioTab(.filled)
            ctx.store.setPortfolioFillRange(.sevenDays)
            ctx.store.setSelection(nil)
            await ctx.windowController.portfolioPageViewController.refreshFromLedger()
        },
        SnapshotCase(name: "portfolio-cancelled") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.selectPortfolioTab(.cancelled)
            ctx.store.setSelection(nil)
        },
        SnapshotCase(name: "portfolio-gallery") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.setDisplayMode(.gallery, for: .portfolio)
            ctx.store.setSelection(.position(id: "NVDA"))
        },
        SnapshotCase(name: "portfolio-whatif") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.setSelection(.position(id: "NVDA"))
            ctx.store.setWhatIfOpen(true)
            ctx.store.setWhatIfMovePercent(-5.0)
        },
        SnapshotCase(name: "portfolio-margin-outlook") { ctx in
            let pvc = ctx.windowController.portfolioPageViewController
            pvc.isQuickLookHintVisible = false
            ctx.windowController.syncFromStore()
            ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            if let rect = pvc.accountSummaryView.tileFrame(for: .excessLiquidity) {
                let rootRect = ctx.windowController.workspaceRootView.convert(rect, from: pvc.accountSummaryView)
                ctx.store.toggleMarginOutlookPopover(
                    anchor: OverlayAnchorRect(
                        x: Double(rootRect.origin.x),
                        y: Double(rootRect.origin.y),
                        width: Double(rootRect.width),
                        height: Double(rootRect.height)
                    )
                )
            } else {
                ctx.store.toggleMarginOutlookPopover()
            }
        },
        SnapshotCase(name: "portfolio-columns") { ctx in
            let pvc = ctx.windowController.portfolioPageViewController
            pvc.isQuickLookHintVisible = false
            ctx.windowController.syncFromStore()
            ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            let rootRect = pvc.tableView.columnsButtonAnchorRect(in: ctx.windowController.workspaceRootView)
            ctx.store.togglePortfolioColumnChooser(
                anchor: OverlayAnchorRect(
                    x: Double(rootRect.origin.x),
                    y: Double(rootRect.origin.y),
                    width: Double(rootRect.width),
                    height: Double(rootRect.height)
                )
            )
        },
        SnapshotCase(name: "portfolio-modify-popover") { ctx in
            let pvc = ctx.windowController.portfolioPageViewController
            pvc.isQuickLookHintVisible = false
            ctx.store.selectPortfolioTab(.orders)
            ctx.store.setSelection(.order(id: "o2"))
            ctx.windowController.syncFromStore()
            ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            let anchor = pvc.tableView.modifyAnchorRect(forOrderId: "o2", in: ctx.windowController.workspaceRootView).map {
                OverlayAnchorRect(
                    x: Double($0.origin.x),
                    y: Double($0.origin.y),
                    width: Double($0.width),
                    height: Double($0.height)
                )
            }
            _ = ctx.store.openModifyOrderPopover(orderId: "o2", anchor: anchor)
        },
        SnapshotCase(name: "portfolio-order-menu") { ctx in
            let pvc = ctx.windowController.portfolioPageViewController
            pvc.isQuickLookHintVisible = false
            ctx.store.selectPortfolioTab(.orders)
            ctx.windowController.syncFromStore()
            ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            _ = pvc.presentContextMenuForOrder(id: "o2", atRootPoint: CGPoint(x: 856, y: 326))
        },
        SnapshotCase(name: "portfolio-cancel-order") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.selectPortfolioTab(.orders)
            ctx.store.setSelection(.order(id: "o1"))
            _ = CancelOrderAlert.presentSingleOrderCancel(orderId: "o1", in: ctx.store)
        },
        SnapshotCase(name: "portfolio-position-menu") { ctx in
            let pvc = ctx.windowController.portfolioPageViewController
            pvc.isQuickLookHintVisible = false
            ctx.windowController.syncFromStore()
            ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            _ = pvc.presentContextMenuForPosition(id: "NVDA", atRootPoint: CGPoint(x: 852, y: 301))
        },
        SnapshotCase(name: "portfolio-with-option") { ctx in
            _ = try await seedLongNVDAPutPosition(in: ctx, postFilledBannerNote: true)
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = true
            ctx.store.setSelection(.position(id: "NVDA"))
        },
        SnapshotCase(name: "portfolio-option-menu") { ctx in
            let optionPosId = try await seedLongNVDAPutPosition(in: ctx, postFilledBannerNote: true)
            let pvc = ctx.windowController.portfolioPageViewController
            pvc.isQuickLookHintVisible = true
            ctx.windowController.syncFromStore()
            ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            if let optionPosId {
                _ = pvc.presentContextMenuForPosition(id: optionPosId, atRootPoint: CGPoint(x: 852, y: 364))
            }
        },
        // A18: a first start without demo content. The list `Mine` is empty, and there is no alert.
        SnapshotCase(name: "first-start", hasDemoContent: false) { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
        }
    ]

    @MainActor
    private static func seedLongNVDAPutPosition(
        in ctx: SnapshotContext,
        postFilledBannerNote: Bool
    ) async throws -> String? {
        let nvdaPut = try CanonicalMarket.optionContract(
            underlying: "NVDA",
            expiry: "20261211",
            strike: 170.0,
            right: .put
        )
        _ = try await ctx.store.placeOrder(
            BrokerOrderRequest(
                contract: nvdaPut,
                side: .buy,
                orderType: "MKT",
                quantity: 1
            )
        )
        await ctx.store.stepSimulatedTick(count: 1)
        await ctx.store.flushBrokerEvents()

        let optPos = ctx.store.effectivePositions.first {
            $0.contract.kind == .option && $0.contract.symbol == "NVDA" && $0.quantity > 0
        }
        // Clear transient tick-flash highlights so seeded positions render in their steady resting state.
        ctx.store.portfolioState.flashDirectionByPositionId.removeAll()

        if postFilledBannerNote {
            let fillPx = ctx.store.liveExecutions.first(where: { $0.contract.id == nvdaPut.id })?.price
                ?? optPos?.averagePrice
                ?? 0.72
            let pxLabel = KeelFormat.decimal(fillPx, decimals: 2)
            ctx.windowController.portfolioPageViewController.tableView.localFeedbackNote = InlineNote(
                area: .orders,
                text: ctx.store.explained("Filled: Bought 1 NVDA Dec 11 170 Put @ \(pxLabel)."),
                kind: .info
            )
        }
        await ctx.windowController.portfolioPageViewController.refreshFromLedger()
        return optPos?.id
    }
}
