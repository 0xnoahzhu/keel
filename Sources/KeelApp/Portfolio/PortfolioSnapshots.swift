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
        // A58: the column Diluted cost with every trade imported, and the window that has no room for it.
        SnapshotCase(name: "portfolio-true-cost") { ctx in await positionsWithBothStatements(ctx) },
        SnapshotCase(name: "portfolio-true-cost-narrow", size: CGSize(width: 960, height: 600)) { ctx in
            await positionsWithBothStatements(ctx)
        },
        SnapshotCase(name: "portfolio-true-cost-chinese") { ctx in
            try await ctx.store.setLanguage(.simplifiedChinese)
            await positionsWithBothStatements(ctx)
        },
        SnapshotCase(name: "portfolio-true-cost-narrow-chinese", size: CGSize(width: 960, height: 600)) { ctx in
            try await ctx.store.setLanguage(.simplifiedChinese)
            await positionsWithBothStatements(ctx)
        },
        SnapshotCase(name: "portfolio-orders") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.selectPortfolioTab(.orders)
            ctx.store.setSelection(nil)
        },
        SnapshotCase(name: "portfolio-filled") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.selectPortfolioTab(.filled)
            ctx.store.setSelection(nil)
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
        SnapshotCase(name: "portfolio-columns") { ctx in openColumns(ctx) },
        SnapshotCase(name: "portfolio-columns-search") { ctx in
            openColumns(ctx)
            ctx.windowController.syncFromStore()
            ctx.windowController.portfolioPageViewController.columnChooserPopover.searchText = "div"
        },
        SnapshotCase(name: "portfolio-table-quote", size: wide) { ctx in await showColumns(of: [.quote], ctx) },
        SnapshotCase(name: "portfolio-table-statistics", size: wide) { ctx in await showColumns(of: [.statistics], ctx) },
        SnapshotCase(name: "portfolio-table-options", size: wide) { ctx in await showColumns(of: [.options, .fund, .shortSelling], ctx) },
        SnapshotCase(name: "portfolio-table-contract", size: wide) { ctx in await showColumns(of: [.contract, .risk], ctx) },
        SnapshotCase(name: "portfolio-table-money", size: wide) { ctx in await showColumns(of: [.position, .dividends], ctx) },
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
            _ = ctx.store.askCancelOrder(id: "o1")
        },
        // G01: IBKR refuses to cancel an order that the person asked to cancel.
        SnapshotCase(name: "orders-cancel-refused") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.selectPortfolioTab(.orders)
            ctx.store.setSelection(.order(id: "o4"))
            await (ctx.store.broker as? SimulatedBroker)?.meetCancel(
                ofOrder: "o4", with: .refused(code: 161, reason: "Cancel attempted when order is not in a cancellable state.")
            )
            _ = ctx.store.askCancelOrder(id: "o4")
            if let yes = ctx.store.overlays.confirmationAlert?.buttons.firstIndex(where: { $0.role != .cancel }) {
                await ctx.store.answerConfirmationAlert(buttonIndex: yes)
            }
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
        // A42: the import of a statement, and an earlier day. The page History has its own pictures (`HistorySnapshots`).
        SnapshotCase(name: "portfolio-import") { ctx in
            await HistorySnapshots.show(ctx)
            ctx.store.openSheet(ImportStatementSheet.sheetId)
        },
        SnapshotCase(name: "portfolio-import-wrong-file") { ctx in
            await HistorySnapshots.show(ctx)
            ctx.store.openSheet(ImportStatementSheet.sheetId)
            await ctx.store.tradeHistory.importStatement(Data(transactionHistoryExport.utf8))
        },
        SnapshotCase(name: "portfolio-past-day") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            _ = ctx.store.enterReplay(dayOffset: -1, relativeMinuteET: 850)
        },
        // G05: after a reset nobody knows the account.
        SnapshotCase(name: "portfolio-not-connected") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            _ = await ctx.store.lockWorkspace()
            let lock = LockScreenViewModel(store: ctx.store)
            await lock.openReset()
            await lock.typeResetText("RESET")
            _ = await lock.confirmReset()
        },
        // A18: a first start without demo content. The list `Mine` is empty, and there is no alert.
        SnapshotCase(name: "first-start", hasDemoContent: false) { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
        }
    ]

    /// What Client Portal gives under Transaction History: the wrong file.
    private static let transactionHistoryExport = """
        Statement,Header,Field Name,Field Value
        Statement,Data,Title,Transaction History
        Transaction History,Header,Date,Account,Description,Transaction Type,Symbol,Quantity,Price,Price Currency,Gross Amount ,Commission,Net Amount
        """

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
                accountId: CanonicalMarket.accountId,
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
        ctx.windowController.syncFromStore()
        return optPos?.id
    }
}

extension PortfolioSnapshots {
    /// The statement of the sample account through December 3 instead of the one through November.
    @MainActor
    static func positionsWithBothStatements(_ ctx: SnapshotContext) async {
        ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
        let sample = SampleTradeHistory.statement(through: TradeDate(year: 2026, month: 12, day: 3))
        await ctx.store.tradeHistory.importStatement(ActivityStatement(
            account: sample.account, period: sample.period, generatedAt: sample.generatedAt, trades: sample.trades
        ))
        ctx.store.setSelection(.position(id: "NVDA"))
    }

    /// Wide enough for the columns of a whole group (`A123`).
    private static let wide = CGSize(width: 2_200, height: 760)

    @MainActor
    private static func openColumns(_ ctx: SnapshotContext) {
        let pvc = ctx.windowController.portfolioPageViewController
        pvc.isQuickLookHintVisible = false
        ctx.windowController.syncFromStore()
        ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
        let place = pvc.tableView.columnsButtonAnchorRect(in: ctx.windowController.workspaceRootView)
        ctx.store.togglePortfolioColumnChooser(
            anchor: OverlayAnchorRect(x: Double(place.minX), y: Double(place.minY), width: Double(place.width), height: Double(place.height))
        )
    }

    /// Symbol and every column of `groups`.
    @MainActor
    private static func showColumns(of groups: Set<PortfolioColumnGroup>, _ ctx: SnapshotContext) async {
        ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
        for column in PortfolioColumnId.allCases where column != .symbol {
            await ctx.store.setPortfolioColumnVisible(column, isVisible: groups.contains(column.group))
        }
        await ctx.store.market.settled()
        await ctx.store.dismissInlineNote(in: .columns)
    }
}
