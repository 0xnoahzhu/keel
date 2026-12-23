import KeelCore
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
        // A49: the accounts.
        SnapshotCase(name: "account-popover") { ctx in
            ctx.store.togglePopover(KeelStore.accountPopoverId)
        },
        SnapshotCase(name: "account-ask-live") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            ctx.store.chooseAccount(CanonicalMarket.liveAccountId)
        },
        SnapshotCase(name: "account-live") { ctx in
            await ctx.store.changeAccount(to: CanonicalMarket.liveAccountId)
        },
        SnapshotCase(name: "account-live-history") { ctx in
            await ctx.store.changeAccount(to: CanonicalMarket.liveAccountId)
            await ctx.store.navigate(to: .history)
        },
        SnapshotCase(name: "account-gateway-changed") { ctx in
            await ctx.settle()
            await ctx.store.signSimulatedGatewayInToOtherAccount()
            await ctx.settle()
        },
        SnapshotCase(name: "menu-keel-account") { ctx in
            ctx.store.setOpenMenu(.keel)
            ctx.windowController.syncFromStore()
            guard let menu = ctx.windowController.openMenuOverlayView,
                  let row = menu.rows.firstIndex(where: { row in
                      if case .item(let item) = row { return item.submenuRows != nil }
                      return false
                  }) else { return }
            menu.openSubmenu(atRow: row, focusFirstItem: true)
        }
    ]
}
