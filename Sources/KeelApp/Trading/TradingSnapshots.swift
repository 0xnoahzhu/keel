import Foundation
import KeelCore
import KeelDomain
import KeelSimulate

/// `A06` Order Window (`1060 × 706`), In-Window Review, and search of the toolbar (`⌘K`) snapshot registry
/// (`PLAN.md` A06 & "Working at the same time" item 4, `reference/ui-shots/README.md`).
public enum TradingSnapshots {
    public static let cases: [SnapshotCase] = [
        SnapshotCase(name: "ticket-stock") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            _ = await ctx.store.dispatchCommand(.buy)
            ctx.windowController.syncFromStore()
            ctx.windowController.orderWindowSheetController.applyTicketMutation { vm in
                vm.setBracket(false)
            }
        },
        SnapshotCase(name: "ticket-stock-limit-bracket") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            _ = await ctx.store.dispatchCommand(.buy)
            ctx.windowController.syncFromStore()
            ctx.windowController.orderWindowSheetController.applyTicketMutation { vm in
                vm.setBracket(true)
            }
        },
        SnapshotCase(name: "ticket-order-type-menu") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            _ = await ctx.store.dispatchCommand(.buy)
            ctx.windowController.syncFromStore()
            ctx.windowController.orderWindowSheetController.applyTicketMutation { vm in
                vm.setBracket(true)
            }
            ctx.windowController.workspaceRootView.frame = CGRect(origin: .zero, size: ctx.windowController.workspaceRootView.frame.size)
            ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            ctx.windowController.orderWindowSheetController.openOrderTypeMenu(highlightedType: .marketToLimit)
        },
        SnapshotCase(name: "ticket-trailing-and-more") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            _ = await ctx.store.dispatchCommand(.buy)
            ctx.windowController.syncFromStore()
            ctx.windowController.orderWindowSheetController.applyTicketMutation { vm in
                vm.setBracket(false)
                vm.chooseType(.trailingStop)
                vm.isMoreFromIBOpen = true
            }
        },
        SnapshotCase(name: "ticket-conditions-popover") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            _ = await ctx.store.dispatchCommand(.buy)
            ctx.windowController.syncFromStore()
            ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            ctx.windowController.orderWindowSheetController.openConditionsEditorPopover()
        },
        // A120: the matches below the symbol of the condition.
        SnapshotCase(name: "ticket-condition-matches") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            _ = await ctx.store.dispatchCommand(.buy)
            ctx.windowController.syncFromStore()
            ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            let order = ctx.windowController.orderWindowSheetController
            order.openConditionsEditorPopover()
            guard let search = order.conditionsPopover.symbolSearch else { return }
            search.open()
            search.type("mi")
            // The page behind it goes to sleep and wakes by itself, so counting the sleepers would not say that the search is one of them.
            try? await Task.sleep(for: .milliseconds(100))
            ctx.clock.advance(by: .milliseconds(400))
            for _ in 0..<500 {
                if case .results = search.state { break }
                try? await Task.sleep(for: .milliseconds(1))
            }
        },
        SnapshotCase(name: "ticket-gtd-popover") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            _ = await ctx.store.dispatchCommand(.buy)
            ctx.windowController.syncFromStore()
            ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            ctx.windowController.orderWindowSheetController.openGoodTillDatePickerPopover()
        },
        SnapshotCase(name: "ticket-modify-order") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            let clientId = ctx.store.gatewayInfo?.clientId ?? 0
            if let working = ctx.store.liveOpenOrders.first(where: { $0.status.isWorking && !$0.isCombo && $0.isPlacedByKeel(clientId: clientId) }) {
                _ = await ctx.store.openOrderChange(id: working.id)
                ctx.windowController.syncFromStore()
                ctx.windowController.orderWindowSheetController.applyTicketMutation { vm in
                    vm.step(.size, direction: 1)
                }
            }
        },
        SnapshotCase(name: "ticket-modify-cap-removed") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            guard let nvda = CanonicalMarket.contract(for: "NVDA"), let account = ctx.store.shownAccount else { return }
            let placed = try await ctx.store.placeOrder(
                BrokerOrderRequest(accountId: account, contract: nvda, side: .buy, orderType: "MIDPRICE", quantity: 100, limitPrice: 150)
            )
            for _ in 0..<4_000 where !ctx.store.liveOpenOrders.contains(where: { $0.id == placed.id }) { await Task.yield() }
            _ = await ctx.store.openOrderChange(id: placed.id)
            ctx.windowController.syncFromStore()
            ctx.windowController.orderWindowSheetController.editField(.priceCap, text: "")
        },
        SnapshotCase(name: "ticket-review-armed") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            _ = await ctx.store.dispatchCommand(.buy)
            ctx.windowController.syncFromStore()
            ctx.windowController.orderWindowSheetController.applyTicketMutation { vm in
                vm.setBracket(true)
            }
            _ = ctx.windowController.orderWindowSheetController.triggerReviewButton()
            await settleReviewPreviewAndArming(clock: ctx.clock, controller: ctx.windowController.orderWindowSheetController)
        },
        SnapshotCase(name: "ticket-review-must-tick") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            _ = await ctx.store.dispatchCommand(.buy)
            ctx.windowController.syncFromStore()
            ctx.windowController.orderWindowSheetController.applyTicketMutation { vm in
                vm.setBracket(false)
                vm.chooseType(.market)
            }
            _ = ctx.windowController.orderWindowSheetController.triggerReviewButton()
            await settleReviewPreviewAndArming(clock: ctx.clock, controller: ctx.windowController.orderWindowSheetController)
        },
        SnapshotCase(name: "ticket-review-10378") { ctx in
            // The one stock of the simulated market that a preview refuses although its hours say 24/7.
            await ctx.store.selectSymbol("BRK B", page: .trade)
            _ = await ctx.store.dispatchCommand(.buy)
            // Nothing can be reviewed before the first quote has brought a price.
            for _ in 0..<4_000 where ctx.store.orderTicket()?.draft.limitPrice == nil { await Task.yield() }
            ctx.windowController.syncFromStore()
            ctx.windowController.orderWindowSheetController.applyTicketMutation { vm in
                vm.setBracket(false)
                vm.chooseHours(.always)
            }
            _ = ctx.windowController.orderWindowSheetController.triggerReviewButton()
            await settleReviewPreviewAndArming(clock: ctx.clock, controller: ctx.windowController.orderWindowSheetController)
        },
        SnapshotCase(name: "ticket-option") { ctx in
            try await openCanonicalOptionTicket(ctx: ctx)
        },
        SnapshotCase(name: "ticket-option-review") { ctx in
            try await openCanonicalOptionTicket(ctx: ctx)
            _ = ctx.windowController.orderWindowSheetController.triggerReviewButton()
            await settleReviewPreviewAndArming(clock: ctx.clock, controller: ctx.windowController.orderWindowSheetController)
        },
        SnapshotCase(name: "toolbar-search-empty") { ctx in
            for symbol in ["SPY", "AAPL", "TSLA", "NVDA"] { await ctx.store.selectSymbol(symbol, page: .trade) }
            _ = await ctx.store.dispatchCommand(.portfolio)
            _ = await ctx.store.dispatchCommand(.search)
            ctx.windowController.syncFromStore()
        },
        SnapshotCase(name: "toolbar-search") { ctx in
            _ = await ctx.store.dispatchCommand(.search)
            ctx.windowController.syncFromStore()
            ctx.windowController.commandPalettePopover.setQuery("a")
        }
    ]

    @MainActor
    private static func openCanonicalOptionTicket(ctx: SnapshotContext) async throws {
        _ = await ctx.store.dispatchCommand(.trade)
        _ = await ctx.store.dispatchCommand(.chain)
        if let nvda = CanonicalMarket.contract(for: "NVDA") {
            _ = await ctx.store.loadOptionExpirations(for: nvda)
            _ = await ctx.store.loadOptionChain(for: nvda, expiryId: "20261211")
        }
        let optionContract = try CanonicalMarket.optionContract(
            underlying: "NVDA",
            expiry: "20261211",
            strike: 172.50,
            right: .put
        )
        _ = await ctx.store.openOrderTicket(for: optionContract, side: .buy)
        ctx.windowController.syncFromStore()
        ctx.windowController.orderWindowSheetController.applyTicketMutation { vm in
            vm.chooseHours(.extended)
        }
    }

    @MainActor
    static func settleReviewPreviewAndArming(
        clock: TestClock,
        controller: OrderWindowSheetController
    ) async {
        if let session = controller.currentReviewSession {
            session.noteDrawn(version: session.contentVersion, isVisible: true)
        }
        for _ in 0..<4 {
            await Task.yield()
        }
        clock.advance(by: .milliseconds(700))
        for _ in 0..<4 {
            await Task.yield()
        }
        // The preview is worked out away from the main thread: the picture waits until it is there.
        for _ in 0..<500 where controller.currentReviewSession?.review.preview.askingText != nil {
            try? await Task.sleep(for: .milliseconds(1))
        }
        controller.reloadFromStore()
    }
}
