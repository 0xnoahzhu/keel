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

    @Test("A199 wide parity: mock-gateway orders, TRAIL LIMIT, long option, Outside Keel, halted, long cancel reason, and long fills at 1280/1440/1700 across all 4 tabs, none/chosen/hover, EN & ZH when KEEL_A195_PICTURES is set")
    func captureA199ExtendedWideParityPictures() async throws {
        guard let outPath = ProcessInfo.processInfo.environment["KEEL_A195_PICTURES"], !outPath.isEmpty else {
            return
        }
        let outDir = URL(fileURLWithPath: outPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let sizes: [(label: String, size: CGSize)] = [
            ("1280", CGSize(width: 1280, height: 900)),
            ("1440", CGSize(width: 1440, height: 900)),
            ("1700", CGSize(width: 1700, height: 1000)),
        ]

        @MainActor func hoverRow(in tv: PortfolioCanvasNSTableView, row: Int, user: AppUser) async throws {
            guard row >= 0, row < tv.numberOfRows else { return }
            let r = tv.rect(ofRow: row)
            let win = tv.convert(CGPoint(x: r.minX + 60, y: r.midY), to: nil)
            let pt = CGPoint(x: win.x, y: user.window.frame.height - win.y)
            try await user.hover(over: .at(pt.x, pt.y))
        }

        @MainActor func clearHover(user: AppUser) async throws {
            try await user.hover(over: .at(8, 8))
        }

        @MainActor func render(_ name: String, size: CGSize, user: AppUser) async throws {
            user.controller.syncFromStore()
            user.controller.workspaceRootView.layoutSubtreeIfNeeded()
            await user.settle()
            let data = try OffscreenRenderer.renderPNGData(
                view: user.controller.workspaceRootView,
                size: size,
                appearance: .darkAqua
            )
            try data.write(to: outDir.appendingPathComponent("\(name)-dark.png"))
        }

        for language in [AppLanguageChoice.english, .simplifiedChinese] {
            let langTag = language == .english ? "en" : "zh"

            // Scenario A: MockGateway-like orders (NVDA Jan 15 192.5 C option order + MSFT Outside Keel)
            // + cancelled order with a long reason + long list of 13 fills (incl. NVDA option fills).
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let accountId = try #require(user.store.shownAccount)
                let nvdaOpt = try Contract.option(underlying: "NVDA", expiry: "20270115", strike: 192.5, right: .call, conId: 991_192)
                let msft = try #require(user.store.equityOrIndexContract(forSymbol: "MSFT"))
                let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
                let aapl = try #require(user.store.equityOrIndexContract(forSymbol: "AAPL"))

                let optOrd = try Order(
                    id: "a199-opt", orderId: 4_195, clientId: user.store.gatewayInfo?.clientId ?? 0,
                    accountId: accountId, contract: nvdaOpt, side: .sell, orderType: "LMT",
                    totalQuantity: 3, limitPrice: 9.60, tif: .gtc, status: .submitted
                )
                let outsideOrd = try Order(
                    id: "a199-outside", orderId: 0, clientId: 0,
                    accountId: accountId, contract: msft, side: .sell, orderType: "LMT",
                    totalQuantity: 40, limitPrice: 474.15, tif: .gtc, status: .submitted
                )
                let longCancelOrd = try Order(
                    id: "a199-can-long", orderId: 4_199, clientId: user.store.gatewayInfo?.clientId ?? 0,
                    accountId: accountId, contract: nvdaOpt, side: .sell, orderType: "LMT",
                    totalQuantity: 3, limitPrice: 12.50, tif: .gtc, status: .cancelled
                )
                let longCancelled = CompletedOrder(
                    order: longCancelOrd,
                    completedAt: user.clock.now.addingTimeInterval(-1_800),
                    outcome: .cancelled,
                    statusText: "Cancelled by exchange: volatility circuit breaker triggered during regular trading hours before routing completed"
                )

                var events: [BrokerEvent] = [
                    .ordersSnapshot(
                        accountId: accountId,
                        open: user.store.effectiveOpenOrders + [optOrd, outsideOrd],
                        completed: user.store.liveCompletedOrders + [longCancelled]
                    ),
                ]
                // Long list of fills (10 extra fills including option contract fills)
                let fillContracts: [Contract] = [nvda, aapl, msft, nvdaOpt]
                for i in 0..<10 {
                    let c = fillContracts[i % fillContracts.count]
                    let exec = try OrderExecution(
                        id: "a199-fill-\(i)",
                        execId: "a199-exec-\(i)",
                        orderId: 5_000 + i,
                        accountId: accountId,
                        contract: c,
                        side: i % 2 == 0 ? .buy : .sell,
                        quantity: Decimal(10 + i * 5),
                        price: c.kind == .option ? 12.45 + Double(i) * 0.25 : 185.50 + Double(i) * 3.10,
                        venue: i % 2 == 0 ? "NASDAQ" : "ARCA",
                        timestamp: user.clock.now.addingTimeInterval(Double(-600 - i * 420)),
                        commission: 1.05,
                        realizedPnL: i % 2 == 1 ? 325.40 + Double(i) * 18.0 : nil
                    )
                    events.append(.executionRecorded(exec))
                }
                await user.broker.say(events)
                await user.store.flushBrokerEvents()
                // Let any transient fill/order notices expire deterministically on both pre-A165 and current builds.
                await user.waits(.seconds(10))
                await user.settle()

                let tv = user.controller.portfolioPageViewController.tableView
                let firstPosSel = WorkspaceSelection.position(id: "NVDA")
                let metaOrdSel = user.store.effectiveOpenOrders.first { $0.contract.symbol == "META" }.map { WorkspaceSelection.order(id: $0.id) }
                let firstFillSel = WorkspaceSelection.fill(id: "a199-fill-0")
                let longCanSel = WorkspaceSelection.cancelledOrder(id: longCancelOrd.id)

                for (sizeLabel, size) in sizes {
                    user.window.setContentSize(size)
                    user.controller.workspaceRootView.frame = CGRect(origin: .zero, size: size)
                    await user.settle()

                    let tabSpecs: [(PortfolioTabId, String, WorkspaceSelection?)] = [
                        (.positions, "pos", firstPosSel),
                        (.orders, "orders", metaOrdSel),
                        (.filled, "filled", firstFillSel),
                        (.cancelled, "cancelled", longCanSel),
                    ]
                    for (tab, tabTag, sel) in tabSpecs {
                        user.store.selectPortfolioTab(tab)
                        user.store.setSelection(nil)
                        try await clearHover(user: user)
                        try await render("a199-mock-\(tabTag)-\(sizeLabel)-\(langTag)-none", size: size, user: user)

                        let canvas: PortfolioCanvasNSTableView
                        let hoverIdx: Int
                        switch tab {
                        case .positions:
                            canvas = tv.positionsTableView
                            hoverIdx = 0
                        case .orders:
                            canvas = tv.ordersTableView
                            let cap = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
                            hoverIdx = (tv.portfolioViewModel.ordersTab.workingRows.firstIndex { $0.underlyingSymbol == "META" } ?? 0) + cap
                        case .filled:
                            canvas = tv.filledTableView
                            hoverIdx = 1
                        case .cancelled:
                            canvas = tv.cancelledTableView
                            hoverIdx = tv.portfolioViewModel.cancelledTab.rows.firstIndex { $0.orderId == longCancelOrd.id } ?? 0
                        }

                        // chosen
                        user.store.setSelection(sel)
                        try await clearHover(user: user)
                        try await render("a199-mock-\(tabTag)-\(sizeLabel)-\(langTag)-chosen", size: size, user: user)

                        // hover (resting pointer, nothing chosen)
                        user.store.setSelection(nil)
                        await user.settle()
                        try await hoverRow(in: canvas, row: hoverIdx, user: user)
                        try await render("a199-mock-\(tabTag)-\(sizeLabel)-\(langTag)-hover", size: size, user: user)
                    }
                }
            }

            // Scenario B: REH-O6 TRAIL LIMIT + long-name option (GOOGL Dec 18 1234.5 C) + Outside Keel + Halted.
            try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                let accountId = try #require(user.store.shownAccount)
                let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
                let aapl = try #require(user.store.equityOrIndexContract(forSymbol: "AAPL"))
                let msft = try #require(user.store.equityOrIndexContract(forSymbol: "MSFT"))
                let googlLong = try Contract.option(underlying: "GOOGL", expiry: "20261218", strike: 1234.5, right: .call, conId: 992_234)

                _ = try await user.store.placeOrder(BrokerOrderRequest(
                    contract: nvda, side: .sell, orderType: "TRAIL LIMIT", quantity: 100,
                    auxPrice: 2.35, trailStopPrice: 170.05, limitPriceOffset: 0.15, tif: .gtc
                ))
                await user.store.flushBrokerEvents()

                let googlPos = try Position(
                    id: googlLong.id, accountId: accountId, contract: googlLong, quantity: 5,
                    averagePrice: 18.00, marketPrice: 19.20, previousClose: 18.50, dayPnL: 350, unrealizedPnL: 600
                )
                let googlOrd = try Order(
                    id: "a199-googl-ord", orderId: 4_250, clientId: user.store.gatewayInfo?.clientId ?? 0,
                    accountId: accountId, contract: googlLong, side: .sell, orderType: "LMT",
                    totalQuantity: 5, limitPrice: 22.50, tif: .gtc, status: .submitted
                )
                let outsideOrd = try Order(
                    id: "a199-msft-outside", orderId: 0, clientId: 0,
                    accountId: accountId, contract: msft, side: .sell, orderType: "LMT",
                    totalQuantity: 40, limitPrice: 474.15, tif: .gtc, status: .submitted
                )
                let googlFill = try OrderExecution(
                    id: "a199-googl-fill",
                    execId: "a199-googl-exec",
                    orderId: 5_250,
                    accountId: accountId,
                    contract: googlLong,
                    side: .sell,
                    quantity: 5,
                    price: 21.80,
                    venue: "CBOE",
                    timestamp: user.clock.now.addingTimeInterval(-600),
                    commission: 3.25,
                    realizedPnL: 1_925.50
                )
                await user.broker.say([.executionRecorded(googlFill)])
                await user.store.flushBrokerEvents()
                // Let the fill notice expire before publishing the synthetic positions/orders/halted snapshot.
                await user.waits(.seconds(10))
                await user.broker.say([
                    .positionsUpdated(accountId: accountId, positions: user.store.effectivePositions + [googlPos]),
                    .ordersSnapshot(accountId: accountId, open: user.store.effectiveOpenOrders + [googlOrd, outsideOrd], completed: user.store.liveCompletedOrders),
                    .quoteUpdated(contractId: aapl.id, quote: Quote(
                        symbol: aapl.symbol, last: 221.26, bid: 221.25, ask: 221.27, previousClose: 223.40,
                        isHalted: true, feedKind: .live, lastTradeTimestamp: user.clock.now
                    )),
                ])
                await user.store.flushBrokerEvents()
                await user.settle()

                let tv = user.controller.portfolioPageViewController.tableView
                let trailOrderId = user.store.effectiveOpenOrders.first { $0.orderType == "TRAIL LIMIT" }?.id
                let trailSel = trailOrderId.map { WorkspaceSelection.order(id: $0) }
                let firstFillSel = WorkspaceSelection.fill(id: googlFill.id)
                let firstCanSel = user.store.liveCompletedOrders.first.map { WorkspaceSelection.cancelledOrder(id: $0.order.id) }

                for (sizeLabel, size) in sizes {
                    user.window.setContentSize(size)
                    user.controller.workspaceRootView.frame = CGRect(origin: .zero, size: size)
                    await user.settle()

                    let tabSpecs: [(PortfolioTabId, String, WorkspaceSelection?)] = [
                        (.positions, "pos", .position(id: googlLong.id)),
                        (.orders, "orders", trailSel),
                        (.filled, "filled", firstFillSel),
                        (.cancelled, "cancelled", firstCanSel),
                    ]
                    for (tab, tabTag, sel) in tabSpecs {
                        user.store.selectPortfolioTab(tab)
                        user.store.setSelection(nil)
                        try await clearHover(user: user)
                        try await render("a199-rich-\(tabTag)-\(sizeLabel)-\(langTag)-none", size: size, user: user)

                        let canvas: PortfolioCanvasNSTableView
                        let hoverIdx: Int
                        switch tab {
                        case .positions:
                            canvas = tv.positionsTableView
                            hoverIdx = 0
                        case .orders:
                            canvas = tv.ordersTableView
                            let cap = tv.portfolioViewModel.ordersTab.caption != nil ? 1 : 0
                            hoverIdx = (tv.portfolioViewModel.ordersTab.workingRows.firstIndex { $0.orderId == trailOrderId } ?? 0) + cap
                        case .filled:
                            canvas = tv.filledTableView
                            hoverIdx = 1
                        case .cancelled:
                            canvas = tv.cancelledTableView
                            hoverIdx = 0
                        }

                        user.store.setSelection(sel)
                        try await clearHover(user: user)
                        try await render("a199-rich-\(tabTag)-\(sizeLabel)-\(langTag)-chosen", size: size, user: user)

                        user.store.setSelection(nil)
                        await user.settle()
                        try await hoverRow(in: canvas, row: hoverIdx, user: user)
                        try await render("a199-rich-\(tabTag)-\(sizeLabel)-\(langTag)-hover", size: size, user: user)
                    }
                }
            }
        }
    }
}
