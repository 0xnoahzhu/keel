import AppKit
import Foundation
import KeelCore
import KeelDomain
import KeelUI

/// `A09` Settings (6 panes, Market Strip reorder, Lock Screen Stocks `+` search, Change PIN),
/// Lock Screen (`Q-L6-Stock`, picker, 5-attempt lockout, `Reset Keel?`), Keyboard Shortcuts,
/// and About snapshot registry (`PLAN.md` A09, `reference/ui-shots/README.md`).
public enum WorkspaceSnapshots {
    public static let cases: [SnapshotCase] = [
        SnapshotCase(name: "settings-general-strip") { ctx in
            ctx.windowController.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
            ctx.store.openSettings(pane: .general)
            ctx.windowController.syncFromStore()
            ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            ctx.windowController.settingsWindowController.scrollToBottom()
        },
        SnapshotCase(name: "settings-trading") { ctx in
            ctx.store.openSettings(pane: .trading)
        },
        SnapshotCase(name: "settings-notifications") { ctx in
            ctx.store.openSettings(pane: .notifications)
        },
        SnapshotCase(name: "settings-privacy-lockstocks") { ctx in
            ctx.store.openSettings(pane: .privacyAndSecurity)
            await ctx.windowController.settingsWindowController.viewModel.lockStocks.refresh()
            ctx.windowController.settingsWindowController.reloadFromViewModel()
        },
        SnapshotCase(name: "settings-lockstocks-add") { ctx in
            ctx.windowController.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
            ctx.store.openSettings(pane: .privacyAndSecurity)
            let stocks = ctx.windowController.settingsWindowController.viewModel.lockStocks
            await stocks.refresh()
            ctx.windowController.syncFromStore()
            ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            stocks.openSearch()
            let sleepers = ctx.clock.pendingSleeperCount
            stocks.search.type("mi")
            await ctx.clock.waitForSleepers(atLeast: sleepers + 1)
            ctx.clock.advance(by: .milliseconds(400))
            for _ in 0..<500 {
                if case .results = stocks.search.state { break }
                try? await Task.sleep(for: .milliseconds(1))
            }
            ctx.windowController.settingsWindowController.reloadFromViewModel()
        },
        // A120: the same search at the market strip, before anything is typed.
        SnapshotCase(name: "settings-strip-add") { ctx in
            ctx.windowController.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
            ctx.store.openSettings(pane: .general)
            ctx.windowController.syncFromStore()
            ctx.windowController.workspaceRootView.layoutSubtreeIfNeeded()
            let settings = ctx.windowController.settingsWindowController
            settings.scrollToBottom()
            settings.viewModel.stripSearch.open()
            settings.viewModel.stripSearch.pointAt("SPY")
            settings.reloadFromViewModel()
        },
        SnapshotCase(name: "settings-change-pin") { ctx in
            ctx.store.openSettings(pane: .privacyAndSecurity)
            await ctx.windowController.settingsWindowController.viewModel.lockStocks.refresh()
            ctx.windowController.settingsWindowController.viewModel.beginPINChange()
            ctx.windowController.settingsWindowController.reloadFromViewModel()
        },
        SnapshotCase(name: "settings-connection") { ctx in
            ctx.store.openSettings(pane: .connection)
        },
        // A112: another address was typed while Keel is connected, and nobody has typed one yet.
        SnapshotCase(name: "settings-connection-gateway", isLikeGateway: true) { ctx in
            ctx.store.openSettings(pane: .connection)
            for change in [GatewayChange.host("gateway.example"), .port(4321)] { await ctx.store.changeGateway(change) }
        },
        SnapshotCase(name: "settings-connection-no-address", hasDemoContent: false, isLikeGateway: true, hasAddress: false) { ctx in
            ctx.store.openSettings(pane: .connection, focusTarget: SettingsViewModel.gatewayHostFocusTarget)
        },
        SnapshotCase(name: "start-no-address", hasDemoContent: false, isLikeGateway: true, hasAddress: false) { _ in },
        // macOS asks whether Keel may use the local network, and nobody has answered yet.
        SnapshotCase(name: "start-local-network", hasDemoContent: false, gateway: .refuses(.gatewayProblem(.localNetwork)), isLikeGateway: true) { ctx in
            ctx.store.openSettings(pane: .connection)
        },
        // A62: what IB Gateway is signed in to, and why there is no connection.
        SnapshotCase(name: "settings-connection-signed-in", isLikeGateway: true) { ctx in
            ctx.store.openSettings(pane: .connection)
        },
        SnapshotCase(name: "settings-connection-refused", gateway: .refuses(.gatewayProblem(.notPaper)), isLikeGateway: true) { ctx in
            ctx.store.openSettings(pane: .connection)
        },
        SnapshotCase(name: "settings-connection-budget") { ctx in
            if let nvda = ctx.store.equityOrIndexContract(forSymbol: "NVDA") {
                await ctx.store.broker.subscribeDepth(nvda, rows: 10)
                await ctx.store.broker.subscribeTimeAndSales(nvda)
                for _ in 0..<7 {
                    _ = try? await ctx.store.broker.bars(
                        contract: nvda,
                        interval: .day1,
                        query: .latest(count: 5),
                        extendedHours: false,
                        keepUpToDate: false
                    )
                }
            }
            let scanners = await ctx.store.broker.scannerDescriptors()
            for desc in scanners.prefix(3) {
                _ = try? await ctx.store.broker.runScanner(code: desc.code, limit: 10)
            }
            await ctx.store.flushBrokerEvents()
            ctx.store.openSettings(pane: .dataBudget)
        },
        SnapshotCase(name: "lock-screen-stock") { ctx in
            _ = await ctx.store.lockWorkspace()
            await ctx.windowController.lockScreenCoverView.refreshLockStateAndCandles()
        },
        // In the narrowest window: the button that unlocks stands exactly where Lock stands in the toolbar of that size.
        SnapshotCase(name: "lock-unlock-place", size: CGSize(width: 960, height: 600)) { ctx in
            _ = await ctx.store.lockWorkspace()
            await ctx.windowController.lockScreenCoverView.refreshLockStateAndCandles()
        },
        SnapshotCase(name: "lock-screen-picker") { ctx in
            _ = await ctx.store.lockWorkspace()
            await ctx.windowController.lockScreenCoverView.refreshLockStateAndCandles()
            await ctx.windowController.lockScreenCoverView.viewModel.togglePicker()
            ctx.windowController.lockScreenCoverView.reloadFromViewModel()
        },
        SnapshotCase(name: "lock-screen-picker-lockout") { ctx in
            _ = await ctx.store.lockWorkspace()
            let lockVM = ctx.windowController.lockScreenCoverView.viewModel
            for _ in 0..<5 {
                for _ in 0..<6 {
                    await lockVM.handleKey(KeyInputEvent(key: .character("0")))
                }
            }
            await lockVM.endShake()
            await ctx.windowController.lockScreenCoverView.refreshLockStateAndCandles()
        },
        SnapshotCase(name: "lock-screen-reset") { ctx in
            _ = await ctx.store.lockWorkspace()
            await ctx.windowController.lockScreenCoverView.refreshLockStateAndCandles()
            await ctx.windowController.lockScreenCoverView.viewModel.openReset()
            ctx.windowController.lockScreenCoverView.reloadFromViewModel()
        },
        SnapshotCase(name: "shortcuts-sheet") { ctx in
            _ = await ctx.store.dispatchCommand(.shortcuts)
        },
        SnapshotCase(name: "about") { ctx in
            _ = await ctx.store.dispatchCommand(.about)
        }
    ]
}
