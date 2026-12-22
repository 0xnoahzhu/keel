import KeelCore
import KeelDomain

/// `A10` languages, accessibility modes and consistency (`PLAN.md` "Working at the same time" item 4).
public enum SupportSnapshots {
    public static let cases: [SnapshotCase] = [
        SnapshotCase(name: "i18n-zh-hans-trade") { ctx in
            try await ctx.store.setLanguage(.simplifiedChinese)
            _ = await ctx.store.dispatchCommand(.trade)
            ctx.store.setSelection(.symbol("NVDA"))
            ctx.store.openPeek()
        },
        SnapshotCase(name: "i18n-zh-hans-portfolio") { ctx in
            try await ctx.store.setLanguage(.simplifiedChinese)
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.selectPortfolioTab(.orders)
            ctx.store.setSelection(nil)
        },
        // Solid instead of glass, darker lines, a border around every control, no flash of a changed price.
        SnapshotCase(name: "a11y-high-contrast-reduced") { ctx in
            ctx.store.setDisplayOptions(reduceTransparency: true, increaseContrast: true, showBorders: true, reduceMotion: true)
            AlertsSnapshots.openBell(ctx, tab: .alerts)
        },
        // Most kinds of surface at once: table, chart, panel, popover, chips and buttons.
        SnapshotCase(name: "consistency-light-dark-audit") { ctx in
            ctx.windowController.portfolioPageViewController.isQuickLookHintVisible = false
            ctx.store.selectPortfolioTab(.positions)
            ctx.store.setSelection(.position(id: "NVDA"))
            ctx.store.openPeek()
        }
    ]
}
