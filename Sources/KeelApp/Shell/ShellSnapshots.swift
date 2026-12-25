import CoreGraphics
import KeelCore
import KeelDomain
import KeelSimulate

/// `A01` app-shell, chrome, offline-banner, and menu snapshot cases (`PLAN.md` A01, `reference/ui-shots/README.md`).
public enum ShellSnapshots {
    public static let cases: [SnapshotCase] = [
        SnapshotCase(name: "shell-portfolio") { _ in
            // Default launch page is Portfolio (`FEATURE-SPEC.md` §2, §8).
        },
        SnapshotCase(name: "shell-trade") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
        },
        SnapshotCase(name: "shell-charts") { ctx in
            _ = await ctx.store.dispatchCommand(.charts)
        },
        SnapshotCase(name: "shell-notifications") { ctx in
            _ = await ctx.store.dispatchCommand(.notifications)
        },
        // G04: the window stands before any connection does.
        SnapshotCase(name: "start-not-connected", gateway: .refuses(.notConnected)) { _ in },
        SnapshotCase(name: "start-not-connected-trade", gateway: .refuses(.notConnected)) { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
        },
        // H02: two reasons that no further attempt changes.
        SnapshotCase(name: "start-not-paper", gateway: .refuses(.gatewayProblem(.notPaper))) { _ in },
        SnapshotCase(name: "start-number-taken", gateway: .refuses(.gatewayProblem(.clientNumberInUse))) { _ in },
        SnapshotCase(name: "shell-offline-banner") { ctx in
            await ctx.settle()
            await ctx.store.setSimulatedConnection(up: false)
        },
        SnapshotCase(name: "trade-offline") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            // The page was in use before the connection went: its last numbers stand frozen.
            await ctx.settle()
            await ctx.store.setSimulatedConnection(up: false)
        },
        SnapshotCase(name: "menu-keel") { ctx in
            ctx.store.setOpenMenu(.keel)
        },
        SnapshotCase(name: "menu-file") { ctx in
            ctx.store.setOpenMenu(.file)
        },
        SnapshotCase(name: "menu-edit") { ctx in
            ctx.store.setOpenMenu(.edit)
        },
        SnapshotCase(name: "menu-view") { ctx in
            ctx.store.setOpenMenu(.view)
        },
        // A14: a submenu beside its menu.
        SnapshotCase(name: "menu-submenu-open") { ctx in
            ctx.store.setOpenMenu(.view)
            ctx.windowController.syncFromStore()
            guard let menu = ctx.windowController.openMenuOverlayView,
                  let row = menu.rows.firstIndex(where: { row in
                      if case .item(let item) = row { return item.submenuRows != nil }
                      return false
                  }) else { return }
            menu.openSubmenu(atRow: row, focusFirstItem: true)
        },
        SnapshotCase(name: "menu-trade") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            ctx.store.setOpenMenu(.trade)
        },
        SnapshotCase(name: "menu-window") { ctx in
            ctx.store.setOpenMenu(.window)
        },
        // A62: which account IB Gateway is signed in to.
        SnapshotCase(name: "account-title-paper", isLikeGateway: true),
        SnapshotCase(name: "account-title-live", isLikeGateway: true) { ctx in
            await ctx.broker?.signIn(to: [CanonicalMarket.liveAccountId])
            await ctx.store.flushBrokerEvents()
            ctx.store.dismissConnectionBanner()
        },
        SnapshotCase(name: "account-title-demo"),
        SnapshotCase(name: "account-menu-several", isLikeGateway: true) { ctx in
            await ctx.broker?.signIn(to: severalAccounts)
            await ctx.store.flushBrokerEvents()
            ctx.store.dismissConnectionBanner()
            await ctx.settle()
            ctx.store.togglePopover(KeelStore.accountMenuId)
        },
        SnapshotCase(name: "account-login-changed", isLikeGateway: true) { ctx in
            await ctx.broker?.signIn(to: severalAccounts)
            await ctx.store.flushBrokerEvents()
        },
        SnapshotCase(name: "account-login-changed-order-kept", isLikeGateway: true) { ctx in
            ctx.store.openOrderTicket(symbol: "NVDA", side: .buy)
            await ctx.settle()
            if var ticket = ctx.store.orderTicket() {
                ticket.type("170", in: .limitPrice)
                _ = ticket.commit(.limitPrice)
                ctx.store.updateOrderDraft(ticket.draft)
            }
            await ctx.broker?.signIn(to: [CanonicalMarket.liveAccountId])
            await ctx.store.flushBrokerEvents()
        },
        // A124: what comes out of the bell. The words are those of the prototype.
        SnapshotCase(name: "notice-sent") { ctx in
            let words = ctx.store.localizer
            ctx.store.tell(.info, "checkmark", words.format("notice.order.sent", "Buy 100 NVDA"), "Limit 184.36", goal: .orders)
        },
        SnapshotCase(name: "notice-rejected") { ctx in
            ctx.store.tell(.error, "xmark.octagon", ctx.store.localizer.string("notice.order.rejected"), "The stop price is above the last price", goal: .orders)
        },
        SnapshotCase(name: "notice-lost") { ctx in
            await ctx.broker?.setConnectionUp(false)
            await ctx.store.flushBrokerEvents()
            await ctx.settle()
        },
        SnapshotCase(name: "notice-lost-narrow", size: CGSize(width: 960, height: 640)) { ctx in
            await ctx.broker?.setConnectionUp(false)
            await ctx.store.flushBrokerEvents()
            await ctx.settle()
        }
    ]

    private static let severalAccounts = [CanonicalMarket.liveAccountId] + ["U0000042", "U0000077"].compactMap { try? AccountNumber($0) }
}
