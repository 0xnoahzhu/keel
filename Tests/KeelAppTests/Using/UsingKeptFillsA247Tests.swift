import AppKit
import Foundation
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// Real-window verification of kept fills on the day after and on a second Mac after import, in English and Chinese (`A247`).
@Suite("Using the app A247: kept fills in Diluted cost and History across restart and another Mac")
@MainActor
struct UsingKeptFillsA247Tests {
    private typealias Row = StatementWriter.Row

    private static let account = OtherMarketBroker.accountId
    private static let zzta = OtherMarketBroker.contract(for: "ZZTA")
    private static func day(_ y: Int, _ m: Int, _ d: Int) -> TradeDate { TradeDate(year: y, month: m, day: d) }

    private static func openRealWindow(
        root: URL,
        now: Date,
        language: AppLanguageChoice,
        positions: [Position] = [],
        executions: [OrderExecution] = []
    ) async throws -> (store: KeelStore, broker: OtherMarketBroker, controller: MainWindowController) {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock(now: now)
        let broker = OtherMarketBroker(clock: clock, mode: .normal)
        await broker.setPositions(positions)
        await broker.setExecutions(executions)
        let (store, _) = try await KeelStore.makeIsolated(
            broker: broker,
            clock: clock,
            rootDirectory: root,
            initialSettings: KeelSettings(language: language)
        )
        try await store.start()
        let controller = MainWindowController(store: store, createLiveWindow: false)
        controller.workspaceRootView.frame = CGRect(x: 0, y: 0, width: 1_440, height: 900)
        controller.workspaceRootView.layoutSubtreeIfNeeded()
        await store.tradeHistory.load()
        controller.syncFromStore()
        controller.workspaceRootView.layoutSubtreeIfNeeded()
        return (store, broker, controller)
    }

    private static func drawnTexts(of view: NSView) throws -> Set<DrawnText> {
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        DrawnTextRecorder.start()
        view.cacheDisplay(in: view.bounds, to: picture)
        return DrawnTextRecorder.stop()
    }

    @Test("Day after restart and second Mac after import show Diluted cost and History in English and Chinese", arguments: [
        AppLanguageChoice.english,
        AppLanguageChoice.simplifiedChinese
    ])
    func dilutedCostAndHistoryAfterRestartAndImport(language: AppLanguageChoice) async throws {
        let mac1Root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a247-win1")
        let mac2Root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a247-win2")
        defer {
            try? FileManager.default.removeItem(at: mac1Root)
            try? FileManager.default.removeItem(at: mac2Root)
        }
        let dec30 = Self.day(2026, 12, 30)
        let dec31 = Self.day(2026, 12, 31)
        let held15 = try Position(id: Self.zzta.id, accountId: Self.account, contract: Self.zzta, quantity: 15, averagePrice: 105, marketPrice: 118, unrealizedPnL: 195)

        // Day 1 (Dec 30): statement to Dec 28 (10 @ 100) + real fill (5 @ 115).
        let (s1, b1, c1) = try await Self.openRealWindow(root: mac1Root, now: dec30.easternDate(hour: 11, minute: 0), language: language, positions: [held15])
        let stmt = StatementWriter(
            account: Self.account.text,
            period: "December 1, 2026 - December 28, 2026",
            generated: "2026-12-29, 06:00:00 EST",
            rows: [Row(symbol: "ZZTA", time: "2026-12-28, 10:15:00", quantity: "10", price: "100", commission: "0")],
            stocks: [("ZZTA", "910001")]
        ).data
        #expect(await s1.tradeHistory.importStatement(stmt))
        let dec30Fill = try OrderExecution(
            execId: "0000e1a7.67501234.01.01", orderId: 701, accountId: Self.account, contract: Self.zzta,
            side: .buy, quantity: 5, price: 115.0, venue: "NYSE", timestamp: dec30.easternDate(hour: 10, minute: 30), commission: 0
        )
        await b1.emit(.executionRecorded(dec30Fill))
        await s1.flushBrokerEvents()
        await c1.shutdown()

        // Day 2 (Dec 31) after restart in a real window: Diluted cost column shows 105.00 and History shows both trades.
        let (s2, _, c2) = try await Self.openRealWindow(root: mac1Root, now: dec31.easternDate(hour: 10, minute: 0), language: language, positions: [held15])
        await s2.navigate(to: .portfolio)
        c2.syncFromStore()
        c2.workspaceRootView.layoutSubtreeIfNeeded()
        let portfolioTexts = try Self.drawnTexts(of: c2.portfolioPageViewController.tableView).map(\.text)
        #expect(portfolioTexts.contains("105.00"), "Diluted cost 105.00 missing in Portfolio table: \(portfolioTexts)")

        // Portfolio › Filled stays today only (0 fills on Dec 31).
        #expect(c2.portfolioPageViewController.viewModel.filledTab.isEmpty)

        // History page shows the Dec 30 kept fill alongside Dec 28 statement trade!
        await s2.navigate(to: .history)
        c2.syncFromStore()
        c2.workspaceRootView.layoutSubtreeIfNeeded()
        let historyModel = try #require(c2.historyPageViewController.historyView.model)
        #expect(historyModel.rowCount == 2)
        let historyTexts = try Self.drawnTexts(of: c2.historyPageViewController.historyView).map(\.text)
        #expect(historyTexts.contains("115.00"), "Kept fill price 115.00 missing on History page: \(historyTexts)")
        if language == .english {
            #expect(historyModel.missingText == "Dec 29 \u{2013} Dec 30 are not imported yet.")
        } else {
            // Dec 29 - Dec 30 not imported yet (Simplified Chinese).
            #expect(historyModel.missingText == "12\u{6708}29\u{65E5}\u{81F3}12\u{6708}30\u{65E5}\u{5C1A}\u{672A}\u{5BFC}\u{5165}\u{3002}")
        }

        // Export from Mac 1 -> import into empty Mac 2 -> verify Diluted cost column and History page on Mac 2's real window!
        let exportURL = mac1Root.appendingPathComponent("mac1.keel")
        s2.anotherMac.openExport()
        await s2.anotherMac.settled()
        #expect(await s2.anotherMac.save(to: exportURL))
        await c2.shutdown()

        let (m2, _, mc2) = try await Self.openRealWindow(root: mac2Root, now: dec31.easternDate(hour: 10, minute: 5), language: language, positions: [held15])
        m2.anotherMac.open(exportURL)
        await m2.anotherMac.settled()
        #expect(await m2.anotherMac.confirmImport())
        await m2.navigate(to: .portfolio)
        mc2.syncFromStore()
        mc2.workspaceRootView.layoutSubtreeIfNeeded()
        let mac2PortfolioTexts = try Self.drawnTexts(of: mc2.portfolioPageViewController.tableView).map(\.text)
        #expect(mac2PortfolioTexts.contains("105.00"), "Imported Diluted cost 105.00 missing on Mac 2: \(mac2PortfolioTexts)")

        await m2.navigate(to: .history)
        mc2.syncFromStore()
        mc2.workspaceRootView.layoutSubtreeIfNeeded()
        let mac2History = try #require(mc2.historyPageViewController.historyView.model)
        #expect(mac2History.rowCount == 2)
        let mac2HistoryTexts = try Self.drawnTexts(of: mc2.historyPageViewController.historyView).map(\.text)
        #expect(mac2HistoryTexts.contains("115.00"), "Imported kept fill 115.00 missing on Mac 2 History: \(mac2HistoryTexts)")
        await mc2.shutdown()
    }
}
