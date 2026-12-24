import Foundation
import KeelDomain
import KeelSimulate
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore

/// What the window says while a question for history waits for its turn (`PLAN.md` `A82`).
@Suite("A82: the window says that it waits for history", .serialized)
@MainActor
struct WaitingOnTheScreenTests {
    private static let note = "Waiting for IB history\u{2026} Candles until Mon, May 17."

    /// The page asked, the disk had the days before, and the answer is on its way.
    private func keepYesterday(in store: KeelStore) -> Int {
        keepCandles(in: store, until: OtherMarketBroker.referenceNow.addingTimeInterval(-86_400))
    }

    private func keepCandles(in store: KeelStore, until end: Date) -> Int {
        let keys = store.market.barLeasesByKey.keys
        for key in keys {
            let length = Double(key.interval.durationSeconds ?? 300)
            let bars = (0..<300).map { n in
                Bar(
                    timestamp: end.addingTimeInterval(Double(n - 300) * length), open: 7, high: 7.5, low: 6.5, close: 7, volume: 10,
                    interval: key.interval, session: SessionKind.regular.rawValue
                )
            }
            #expect(store.market.seriesStore.storeKept(bars, for: key))
        }
        // As the hub does it when it has read the disk.
        store.market.notifyChanged()
        return keys.count
    }

    @Test("Charts: a small line tile says that it waits, and once it has the days before, that today is missing")
    func lineTiles() async throws {
        let workspace = try await WholeWorkspace(mode: .silent)
        await workspace.reset(to: .charts)
        let grid = workspace.window.chartsPageViewController.gridView
        let empty = try workspace.texts(in: grid)
        #expect(empty.contains(workspace.store.phraseBook.waitingHistory) && !empty.contains(Self.note))
        #expect(keepYesterday(in: workspace.store) >= 6, "more than four charts: lines instead of candles")
        await workspace.settle()
        // A tile has one narrow line (`A110`).
        #expect(try workspace.texts(in: grid).contains("Candles until Mon, May 17."))
        await workspace.close()
    }

    @Test("A history that is away is told in the language of the app, with the time, in one sentence for all its codes", arguments: [
        (AppLanguageChoice.english, "No IBKR history since %@.", "IBKR\u{2019}s history has not answered since %@. Keel asks again."),
        // The same, in Chinese.
        (.simplifiedChinese, "%@ \u{8D77}\u{6CA1}\u{6709} IBKR \u{5386}\u{53F2}\u{6570}\u{636E}\u{3002}", "IBKR \u{7684}\u{5386}\u{53F2}\u{6570}\u{636E}\u{81EA}%@ \u{8D77}\u{6CA1}\u{6709}\u{54CD}\u{5E94}\u{FF0C}Keel \u{4F1A}\u{518D}\u{6B21}\u{8BE2}\u{95EE}\u{3002}")
    ])
    func silenceInBothLanguages(language: AppLanguageChoice, short: String, sentence: String) async throws {
        let workspace = try await WholeWorkspace(mode: .silent)
        let store = workspace.store
        try await store.setLanguage(language)
        await workspace.reset(to: .charts)
        let away = "Historical Market Data Service error message:HMDS server disconnect occurred. Attempting reconnection..."
        for key in store.market.barLeasesByKey.keys { store.market.barsDidNotCome(.gatewayError(code: 162, message: away), key: key, count: 100) }
        store.market.notifyChanged()
        await workspace.settle()
        let since = store.localizer.format("ticket.when.time", EasternWallTime(date: store.clock.now).timeLabel)
        #expect(try workspace.texts(in: workspace.window.chartsPageViewController.gridView).contains(short.replacingOccurrences(of: "%@", with: since)))
        #expect(store.refusalText(for: MarketHub.silence) == sentence.replacingOccurrences(of: "%@", with: since))
        // Other words of IBKR stay as they came.
        #expect(store.refusalText(for: BrokerError.gatewayError(code: 162, message: "HMDS query returned no data")).contains("HMDS query returned no data"))
        await workspace.close()
    }

    @Test("Lock screen: the chart says that it waits, and once it has the days before, that today is missing")
    func lockScreen() async throws {
        let workspace = try await WholeWorkspace(mode: .silent)
        let stop = try #require(WholeWorkspace.stops.first { $0.name == "locked" })
        await workspace.reset(to: stop.page)
        await stop.open(workspace)
        await workspace.settle()
        #expect(try workspace.texts().contains(workspace.store.phraseBook.waitingHistory))
        #expect(keepYesterday(in: workspace.store) > 0)
        await workspace.settle()
        #expect(try workspace.texts().contains(Self.note))
        await workspace.close()
    }

    @Test("A91, A102, A110: a tile of the gallery without a curve of today says that it waits, also with the candles of the day before")
    func galleryTiles() async throws {
        let workspace = try await WholeWorkspace(mode: .silent)
        let store = workspace.store
        await workspace.reset(to: .trade)
        store.setDisplayMode(.gallery, for: .trade)
        await workspace.settle()
        #expect(try workspace.texts().contains(store.phraseBook.waitingHistory))
        let tiles = store.tradeGalleryViewModelImmediate().tiles
        #expect(!tiles.isEmpty && tiles.allSatisfy { $0.chartMessage == store.phraseBook.waitingHistory })
        #expect(keepYesterday(in: store) > 0)
        let ofYesterday = store.tradeGalleryViewModelImmediate().tiles
        #expect(ofYesterday.allSatisfy { $0.chartMessage != nil && $0.sparkline.points.isEmpty })
        #expect(ofYesterday.contains { $0.chartMessage?.contains("Candles until Mon, May 17.") == true })
        // The candles that came for a preview reach into today.
        #expect(keepCandles(in: store, until: OtherMarketBroker.referenceNow) > 0)
        #expect(store.tradeGalleryViewModelImmediate().tiles.contains { $0.chartMessage == nil && !$0.sparkline.points.isEmpty })
        await workspace.close()
    }
}
