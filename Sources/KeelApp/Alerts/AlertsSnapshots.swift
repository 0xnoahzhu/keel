import AppKit
import KeelCore
import KeelDomain
import KeelSimulate
import KeelStorage

/// `A08`: pictures of the New Alert window, the bell's popover and the Notifications page.
public enum AlertsSnapshots {
    public static let cases: [SnapshotCase] = alertWindowCases + popoverCases + pageCases

    // MARK: New Alert Window

    /// Opens the window over the Trade page and waits for the bars of its preview.
    @MainActor
    private static func openWindow(
        _ ctx: SnapshotContext,
        _ request: AlertWindowRequest,
        _ change: (AlertWindowViewModel) -> Void = { _ in }
    ) async {
        await ctx.store.navigate(to: .trade)
        ctx.store.openAlertWindow(request)
        let window = ctx.windowController.alertWindowSheetController
        await window.waitForHistory()
        window.viewModel.map(change)
    }

    /// The seeded short put of TSLA.
    @MainActor
    private static func heldOption(_ ctx: SnapshotContext) -> AlertWindowRequest {
        let option = ctx.store.livePositions.first { $0.contract.kind == .option }
        return option.map { .option(contractId: $0.contract.id) } ?? .account
    }

    private static let alertWindowCases: [SnapshotCase] = [
        SnapshotCase(name: "alert-window-price") { ctx in
            await openWindow(ctx, .symbol("NVDA"))
        },
        SnapshotCase(name: "alert-window-rsi-pane") { ctx in
            await openWindow(ctx, .symbol("NVDA")) { model in
                model.chooseKind(.rsi)
                model.fieldKeys.first.map { model.typeText("62", in: $0) }
            }
        },
        SnapshotCase(name: "alert-window-position") { ctx in
            await openWindow(ctx, .position(id: "NVDA"))
        },
        SnapshotCase(name: "alert-window-option") { ctx in
            await openWindow(ctx, heldOption(ctx))
        },
        SnapshotCase(name: "alert-window-account") { ctx in
            await openWindow(ctx, .account)
        },
        SnapshotCase(name: "alert-window-range") { ctx in
            await openWindow(ctx, .symbol("NVDA")) { model in
                model.chooseKind(.entersRange)
                model.chooseRepeat(.onceADay)
            }
        },
        SnapshotCase(name: "alert-window-average") { ctx in
            await openWindow(ctx, .symbol("NVDA")) { model in
                model.chooseKind(.movingAverage)
                model.chooseRepeat(.everyTime)
            }
        },
        SnapshotCase(name: "alert-window-invalid") { ctx in
            await openWindow(ctx, .symbol("NVDA")) { model in
                model.fieldKeys.first.map { model.typeText("19o", in: $0) }
                model.setNote("Take-profit line")
            }
        },
        SnapshotCase(name: "alert-window-subject-menu") { ctx in
            await openWindow(ctx, .symbol("NVDA"))
            ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            let body = ctx.windowController.alertWindowSheetController.bodyView
            body.onOpenSubjectMenu?(body.subjectButton)
        },
        SnapshotCase(name: "alert-window-small", size: CGSize(width: 960, height: 600)) { ctx in
            await openWindow(ctx, .symbol("NVDA"))
        },
        SnapshotCase(name: "alert-window-chinese") { ctx in
            try await ctx.store.setLanguage(.simplifiedChinese)
            await openWindow(ctx, .symbol("NVDA"))
        }
    ]

    // MARK: Bell Popover

    /// Opens the popover under the bell, as a click on it does.
    @MainActor
    static func openBell(_ ctx: SnapshotContext, tab: NotificationPopoverTab = .notifications) {
        let window = ctx.windowController
        window.workspaceRootView.layoutSubtreeIfNeeded()
        let bell = window.toolbarController.bellButtonAnchor(in: window.workspaceRootView)
        let model = window.alertsCoordinator.notifications
        model.chooseTab(tab)
        model.togglePopover(anchor: OverlayAnchorRect(
            x: Double(bell.minX),
            y: Double(bell.minY),
            width: Double(bell.width),
            height: Double(bell.height)
        ))
    }

    /// Lets NVDA rise above the level of its alert.
    @MainActor
    private static func soundAlert(_ ctx: SnapshotContext) async {
        guard let contract = ctx.store.equityOrIndexContract(forSymbol: "NVDA"),
              let broker = ctx.store.broker as? SimulatedBroker else { return }
        await broker.setPriceOverride(191, for: contract)
        await ctx.store.stepSimulatedTick()
    }

    /// A short call of NVDA, and the stock comes within 3% of its strike.
    @MainActor
    private static func holdShortCall(_ ctx: SnapshotContext) async {
        guard let broker = ctx.store.simulationControl as? SimulatedBroker,
              let account = ctx.store.liveAccount?.accountId,
              let stock = ctx.store.equityOrIndexContract(forSymbol: "NVDA"),
              let contract = try? CanonicalMarket.optionContract(underlying: "NVDA", expiry: "20270115", strike: 190, right: .call),
              let call = try? Position(
                  id: "NVDA-C190", accountId: account, contract: contract, quantity: -2,
                  averagePrice: 6, marketPrice: 6, previousClose: 6, dayPnL: 0, unrealizedPnL: 0, realizedPnL: 0
              ) else { return }
        await broker.say([.positionsUpdated(accountId: account, positions: ctx.store.livePositions + [call])])
        await broker.setPriceOverride(186.4, for: stock)
        await ctx.store.stepSimulatedTick()
        // The risks are looked at once in a second.
        ctx.clock.advance(by: .seconds(1))
        await ctx.store.stepSimulatedTick()
    }

    private static let popoverCases: [SnapshotCase] = [
        SnapshotCase(name: "bell-popover") { ctx in
            openBell(ctx)
        },
        SnapshotCase(name: "bell-popover-alerts") { ctx in
            openBell(ctx, tab: .alerts)
        },
        SnapshotCase(name: "bell-popover-all-read") { ctx in
            openBell(ctx)
            let model = ctx.windowController.alertsCoordinator.notifications
            await model.markAllRead()
            model.chooseFilter(.unread)
        },
        SnapshotCase(name: "bell-popover-undo") { ctx in
            openBell(ctx, tab: .alerts)
            let model = ctx.windowController.alertsCoordinator.notifications
            if let last = model.alertRows.last {
                await model.perform(.setOn(false), onAlert: last.id)
            }
            if let first = model.alertRows.first {
                await model.perform(.delete, onAlert: first.id)
            }
        },
        SnapshotCase(name: "bell-popover-sounded") { ctx in
            await soundAlert(ctx)
            openBell(ctx, tab: .alerts)
        },
        SnapshotCase(name: "bell-popover-option-risk") { ctx in
            await holdShortCall(ctx)
            openBell(ctx)
        },
        SnapshotCase(name: "bell-popover-move-level") { ctx in
            openBell(ctx, tab: .alerts)
            let model = ctx.windowController.alertsCoordinator.notifications
            model.beQuietForOneHour()
            if let first = model.alertRows.first {
                model.beginMovingLevel(of: first.id)
            }
        },
        SnapshotCase(name: "bell-popover-chinese") { ctx in
            try await ctx.store.setLanguage(.simplifiedChinese)
            openBell(ctx, tab: .alerts)
        }
    ]

    // MARK: Notifications Page

    @MainActor
    private static func openPage(_ ctx: SnapshotContext, category: NotificationPageCategory = .needsAction) async -> NotificationsViewModel {
        await ctx.store.navigate(to: .notifications)
        let model = ctx.windowController.alertsCoordinator.notifications
        model.chooseCategory(category)
        return model
    }

    @MainActor
    private static func select(_ kind: NotificationKind, in model: NotificationsViewModel) async {
        if let row = model.pageGroups.flatMap(\.rows).first(where: { $0.kind == kind }) {
            await model.select(row.id)
        }
    }

    private static let pageCases: [SnapshotCase] = [
        SnapshotCase(name: "notifications-page") { ctx in
            _ = await openPage(ctx)
        },
        SnapshotCase(name: "notifications-page-reject") { ctx in
            await select(.reject, in: openPage(ctx))
        },
        SnapshotCase(name: "notifications-page-alert") { ctx in
            let model = await openPage(ctx, category: .all)
            await select(.priceAlert, in: model)
        },
        SnapshotCase(name: "notifications-page-sounded") { ctx in
            await soundAlert(ctx)
            let model = await openPage(ctx, category: .all)
            await select(.priceAlert, in: model)
        },
        SnapshotCase(name: "notifications-page-undo") { ctx in
            let model = await openPage(ctx, category: .all)
            await select(.fill, in: model)
            if let shown = model.shownId {
                await model.delete(shown)
            }
        },
        SnapshotCase(name: "notifications-page-empty") { ctx in
            let model = await openPage(ctx)
            for row in model.pageGroups.flatMap(\.rows) {
                await model.perform(.setHandled(true), on: row.id)
            }
        },
        SnapshotCase(name: "notifications-page-menu") { ctx in
            _ = await openPage(ctx)
            ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            let list = ctx.windowController.notificationsPageViewController.pageView.list
            if let id = list.groups.first?.rows.first?.id, let row = list.rowView(id) {
                row.onOpenMenu?(CGPoint(x: 120, y: 24))
            }
        },
        SnapshotCase(name: "notifications-page-narrow", size: CGSize(width: 1_080, height: 700)) { ctx in
            await select(.reject, in: openPage(ctx))
        },
        SnapshotCase(name: "notifications-page-chinese") { ctx in
            try await ctx.store.setLanguage(.simplifiedChinese)
            await select(.reject, in: openPage(ctx))
        }
    ]
}
