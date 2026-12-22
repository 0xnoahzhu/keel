import KeelCore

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
        SnapshotCase(name: "shell-offline-banner") { ctx in
            await ctx.store.setSimulatedConnection(up: false)
        },
        SnapshotCase(name: "trade-offline") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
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
        SnapshotCase(name: "menu-trade") { ctx in
            _ = await ctx.store.dispatchCommand(.trade)
            ctx.store.setOpenMenu(.trade)
        },
        SnapshotCase(name: "menu-window") { ctx in
            ctx.store.setOpenMenu(.window)
        }
    ]
}
