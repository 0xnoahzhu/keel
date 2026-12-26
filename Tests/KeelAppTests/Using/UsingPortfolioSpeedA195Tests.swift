import AppKit
import Foundation
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelUI

/// A195 speed comparison test (`KEEL_A195_SPEED`).
/// Uses ONLY APIs that exist in `f4d8ee1e` so the exact same file can run on `f4d8ee1e` and on the updated build
/// in alternating turns. Does nothing unless `KEEL_A195_SPEED` is set.
@Suite("Using the app: A195 40-position price-tick speed", .serialized)
@MainActor
struct UsingPortfolioSpeedA195Tests {
    @Test("Measures 400 incoming prices across 40 positions (12 options, 2 halted) at 1440 and 960 docked, printing the median of 40 batches when KEEL_A195_SPEED is set")
    func measureFortyPositionsFourHundredPrices() async throws {
        guard let flag = ProcessInfo.processInfo.environment["KEEL_A195_SPEED"], !flag.isEmpty else {
            return
        }

        try await AppUser.opensKeel(width: 1440, height: 900, settings: KeelSettings(language: .english)) { user in
            user.marketMoves = false
            let tv = user.controller.portfolioPageViewController.tableView
            let posTV = tv.positionsTableView
            let accountId = try #require(user.store.shownAccount)

            // 28 stocks/ETFs + 12 options = 40 positions
            var positions: [Position] = []
            var stockContracts: [Contract] = []
            let stockSyms = [
                "NVDA", "AAPL", "MSFT", "META", "AMZN", "GOOGL", "TSLA", "AMD", "SPY", "QQQ",
                "AVGO", "ORCL", "NFLX", "CRM", "ADBE", "INTC", "QCOM", "TXN", "AMAT", "MU",
                "JPM", "BAC", "GS", "V", "MA", "UNH", "JNJ", "XOM",
            ]
            for (i, sym) in stockSyms.enumerated() {
                let c = try Contract.stock(sym, conId: 950_000 + i)
                stockContracts.append(c)
                let px = 50.0 + Double(i) * 17.25
                positions.append(try Position(
                    id: sym, accountId: accountId, contract: c, quantity: Decimal(50 + i * 10),
                    averagePrice: px - 2.0, marketPrice: px, previousClose: px - 0.5,
                    dayPnL: Double(50 + i * 10) * 0.5, unrealizedPnL: Double(50 + i * 10) * 2.0
                ))
            }
            let optionSpecs: [(String, String, Double, OptionRight, String?)] = [
                ("NVDA", "20261211", 170, .call, nil),
                ("NVDA", "20261218", 170, .call, nil),
                ("NVDA", "20271211", 170, .call, nil),
                ("AAPL", "20261218", 220, .call, nil),
                ("AAPL", "20261218", 215, .put, nil),
                ("MSFT", "20261218", 450, .call, nil),
                ("META", "20261218", 600, .put, nil),
                ("TSLA", "20261218", 340, .put, nil),
                ("GOOGL", "20261218", 1234.5, .call, "GOOGL1"),
                ("AMD", "20261211", 140, .call, nil),
                ("SPY", "20261218", 610, .put, nil),
                ("QQQ", "20261218", 535, .call, nil),
            ]
            for (i, spec) in optionSpecs.enumerated() {
                let c = try Contract.option(
                    underlying: spec.0, expiry: spec.1, strike: spec.2, right: spec.3,
                    conId: 951_000 + i, tradingClass: spec.4
                )
                positions.append(try Position(
                    id: c.id, accountId: accountId, contract: c, quantity: 10,
                    averagePrice: 12.0, marketPrice: 12.8, previousClose: 12.2,
                    dayPnL: 600, unrealizedPnL: 800
                ))
            }

            user.broker.publishForTests([.positionsUpdated(accountId: accountId, positions: positions)])
            await user.store.flushBrokerEvents()
            await user.settle()

            // Halt two stocks (`NVDA`, `AAPL`)
            for idx in [0, 1] {
                let c = stockContracts[idx]
                let last = user.store.quote(for: c)?.last ?? 180.0
                _ = await user.waits {
                    if user.store.isTradingHalted(c) { return true }
                    user.broker.publishForTests([.quoteUpdated(contractId: c.id, quote: Quote(
                        symbol: c.symbol, last: last, bid: last - 0.01, ask: last + 0.01, previousClose: last - 1,
                        isHalted: true, feedKind: .live, lastTradeTimestamp: user.clock.now
                    ))])
                    return false
                }
            }
            await user.store.flushBrokerEvents()
            await user.settle()

            let target = stockContracts[2] // MSFT (not halted)
            let clock = ContinuousClock()
            var reportLines: [String] = []

            let cases: [(label: String, width: CGFloat, height: CGFloat, sidebar: Bool, docked: Bool)] = [
                ("1440", 1440, 900, true, false),
                ("960-dock", 960, 868, false, true),
            ]
            for c in cases {
                user.window.setContentSize(CGSize(width: c.width, height: c.height))
                user.controller.workspaceRootView.frame = CGRect(x: 0, y: 0, width: c.width, height: c.height)
                if !c.docked && user.store.overlays.isPeekOpen {
                    user.store.closePeek()
                    _ = await user.waits { !user.store.overlays.isPeekOpen }
                }
                if user.store.isSidebarVisible != c.sidebar {
                    await user.store.setSidebarVisible(c.sidebar)
                }
                if c.docked {
                    if !user.store.overlays.isPeekOpen {
                        user.store.openPeek()
                        _ = await user.waits { user.store.overlays.isPeekOpen }
                    }
                    if user.store.overlays.isPeekFloating {
                        user.store.dockPeekHome()
                    }
                }
                user.store.selectPortfolioTab(.positions)
                user.store.setSelection(.position(id: "NVDA"))
                user.controller.workspaceRootView.layoutSubtreeIfNeeded()
                await user.settle()
                posTV.displayIfNeeded()

                // Warm up 5 ticks before measuring
                for w in 0..<5 {
                    let px = 450.10 + Double(w) * 0.05
                    user.broker.publishForTests([
                        .quoteUpdated(contractId: target.id, quote: Quote(
                            symbol: target.symbol, last: px, bid: px - 0.01, ask: px + 0.01, previousClose: 450.0,
                            isHalted: false, feedKind: .live, lastTradeTimestamp: user.clock.now
                        )),
                        .positionPnLUpdated(
                            accountId: accountId, positionId: target.symbol, marketPrice: px,
                            dayPnL: 70.0 * (px - 450.0), unrealizedPnL: 70.0 * (px - 448.0), realizedPnL: nil
                        ),
                    ])
                    await user.store.flushBrokerEvents(cycles: 2)
                    user.controller.syncFromStore()
                    posTV.displayIfNeeded()
                }

                // 400 incoming prices measured as 40 rounds of 10 prices -> print middle (median) of 40
                var roundMs: [Double] = []
                roundMs.reserveCapacity(40)
                for round in 0..<40 {
                    let t0 = clock.now
                    for step in 0..<10 {
                        let px = 451.00 + Double((round * 10 + step) % 40) * 0.07
                        user.broker.publishForTests([
                            .quoteUpdated(contractId: target.id, quote: Quote(
                                symbol: target.symbol, last: px, bid: px - 0.01, ask: px + 0.01, previousClose: 450.0,
                                isHalted: false, feedKind: .live, lastTradeTimestamp: user.clock.now
                            )),
                            .positionPnLUpdated(
                                accountId: accountId, positionId: target.symbol, marketPrice: px,
                                dayPnL: 70.0 * (px - 450.0), unrealizedPnL: 70.0 * (px - 448.0), realizedPnL: nil
                            ),
                        ])
                        await user.store.flushBrokerEvents(cycles: 2)
                        user.controller.syncFromStore()
                        posTV.displayIfNeeded()
                    }
                    let dt = t0.duration(to: clock.now)
                    let ms = Double(dt.components.seconds) * 1000.0 + Double(dt.components.attoseconds) / 1e15
                    roundMs.append(ms)
                }

                let sorted = roundMs.sorted()
                let median = (sorted[19] + sorted[20]) * 0.5
                let line = "A195_SPEED \(c.label) prices=400 rounds=40 median_of_40_ms=\(String(format: "%.3f", median)) per_price_ms=\(String(format: "%.3f", median / 10.0)) p90_ms=\(String(format: "%.3f", sorted[35]))"
                print(line)
                reportLines.append(line)
            }

            if flag != "1" && flag != "true" {
                try (reportLines.joined(separator: "\n") + "\n").write(toFile: flag, atomically: true, encoding: .utf8)
            }
        }
    }
}
