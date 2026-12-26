import AppKit
import Foundation
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelUI

/// A195 wide-window pixel-parity picture generator.
/// Uses ONLY APIs that already existed before A165 (`642d6d00~1`) so the exact same file can run on pre-A165 and
/// post-A195 builds and compare every PNG byte for byte. Does nothing unless `KEEL_A195_PICTURES` is set.
@Suite("Using the app: A195 wide-window parity pictures", .serialized)
@MainActor
struct UsingPortfolioWideParityA195Tests {
    @Test("Draws wide Portfolio tabs (1440x900 and 1700x1000, sidebar shown/hidden, dark/light, none/option chosen, order/exercise) when KEEL_A195_PICTURES is set")
    func captureWideParityPictures() async throws {
        guard let outPath = ProcessInfo.processInfo.environment["KEEL_A195_PICTURES"], !outPath.isEmpty else {
            return
        }
        let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let sizes: [(label: String, size: CGSize)] = [
            ("1440", CGSize(width: 1440, height: 900)),
            ("1700", CGSize(width: 1700, height: 1000)),
        ]

        @MainActor func render(_ name: String, size: CGSize, theme: AppearanceThemeChoice, user: AppUser) async throws {
            try await user.store.setTheme(theme)
            user.window.setContentSize(size)
            user.controller.workspaceRootView.frame = CGRect(origin: .zero, size: size)
            user.controller.syncFromStore()
            user.controller.workspaceRootView.layoutSubtreeIfNeeded()
            await user.settle()
            let appearance: NSAppearance.Name = theme == .dark ? .darkAqua : .aqua
            let data = try OffscreenRenderer.renderPNGData(
                view: user.controller.workspaceRootView,
                size: size,
                appearance: appearance
            )
            try data.write(to: outDir.appendingPathComponent("\(name)-\(theme.rawValue).png"))
        }

        // 1. Canonical market + working limit order (`Sell limit 9.18`) on the TSLA option row:
        //    draws Positions, Orders, Filled, Cancelled across 1440/1700, sidebar shown/hidden, dark/light, none/chosen.
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: .english)) { user in
            user.marketMoves = false
            let tslaOption = try #require(user.store.effectivePositions.first { $0.contract.symbol == "TSLA" && $0.contract.kind == .option })
            let placed = try await user.broker.placeOrder(BrokerOrderRequest(
                contract: tslaOption.contract, side: .sell, orderType: "LMT", quantity: 1, limitPrice: 9.18, tif: .gtc
            ))
            await user.store.flushBrokerEvents()
            try #require(user.store.liveOpenOrders.contains { $0.id == placed.id })
            await user.settle()

            let firstFillId = user.controller.portfolioPageViewController.viewModel.filledTab.daySections.first?.rows.first?.executionId
            let firstCanId = user.controller.portfolioPageViewController.viewModel.cancelledTab.rows.first?.orderId

            for (sizeLabel, size) in sizes {
                for sidebarOn in [true, false] {
                    if user.store.isSidebarVisible != sidebarOn {
                        await user.store.setSidebarVisible(sidebarOn)
                    }
                    await user.settle()
                    let sideLabel = sidebarOn ? "side" : "noside"

                    // Positions: nothing chosen & option row chosen
                    user.store.selectPortfolioTab(.positions)
                    for (selLabel, sel) in [("none", WorkspaceSelection?.none), ("opt", Optional(WorkspaceSelection.position(id: tslaOption.id)))] {
                        user.store.setSelection(sel)
                        for theme in [AppearanceThemeChoice.dark, .light] {
                            try await render("wide-pos-\(sizeLabel)-\(sideLabel)-\(selLabel)-order", size: size, theme: theme, user: user)
                        }
                    }

                    // Orders: nothing chosen & option order chosen
                    user.store.selectPortfolioTab(.orders)
                    for (selLabel, sel) in [("none", WorkspaceSelection?.none), ("opt", Optional(WorkspaceSelection.order(id: placed.id)))] {
                        user.store.setSelection(sel)
                        for theme in [AppearanceThemeChoice.dark, .light] {
                            try await render("wide-orders-\(sizeLabel)-\(sideLabel)-\(selLabel)-order", size: size, theme: theme, user: user)
                        }
                    }

                    // Filled: nothing chosen & first fill chosen
                    user.store.selectPortfolioTab(.filled)
                    for (selLabel, sel) in [("none", WorkspaceSelection?.none), ("chosen", firstFillId.map { WorkspaceSelection.fill(id: $0) })] {
                        user.store.setSelection(sel)
                        for theme in [AppearanceThemeChoice.dark, .light] {
                            try await render("wide-filled-\(sizeLabel)-\(sideLabel)-\(selLabel)", size: size, theme: theme, user: user)
                        }
                    }

                    // Cancelled: nothing chosen & first cancelled chosen
                    user.store.selectPortfolioTab(.cancelled)
                    for (selLabel, sel) in [("none", WorkspaceSelection?.none), ("chosen", firstCanId.map { WorkspaceSelection.cancelledOrder(id: $0) })] {
                        user.store.setSelection(sel)
                        for theme in [AppearanceThemeChoice.dark, .light] {
                            try await render("wide-cancelled-\(sizeLabel)-\(sideLabel)-\(selLabel)", size: size, theme: theme, user: user)
                        }
                    }
                }
            }
        }

        // 2. Held long option with `Exercise sent`:
        //    draws Positions across 1440/1700, sidebar shown/hidden, dark/light, none/option chosen.
        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: .english)) { user in
            user.marketMoves = false
            let call = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 170, right: .call, conId: nil)
            _ = try await user.broker.placeOrder(BrokerOrderRequest(contract: call, side: .buy, orderType: "MKT", quantity: 3))
            await user.store.stepSimulatedTick(count: 1)
            await user.store.flushBrokerEvents()
            let held = try #require(user.store.effectivePositions.first { $0.contract.option?.strike == 170 })
            await user.store.noteSentExercise(
                OptionExerciseRequest(accountId: held.accountId, contract: held.contract, quantity: 3),
                held: 3
            )
            user.controller.syncFromStore()
            await user.settle()

            user.store.selectPortfolioTab(.positions)
            for (sizeLabel, size) in sizes {
                for sidebarOn in [true, false] {
                    if user.store.isSidebarVisible != sidebarOn {
                        await user.store.setSidebarVisible(sidebarOn)
                    }
                    await user.settle()
                    let sideLabel = sidebarOn ? "side" : "noside"
                    for (selLabel, sel) in [("none", WorkspaceSelection?.none), ("opt", Optional(WorkspaceSelection.position(id: held.id)))] {
                        user.store.setSelection(sel)
                        for theme in [AppearanceThemeChoice.dark, .light] {
                            try await render("wide-pos-\(sizeLabel)-\(sideLabel)-\(selLabel)-exercise", size: size, theme: theme, user: user)
                        }
                    }
                }
            }
        }
    }
}
