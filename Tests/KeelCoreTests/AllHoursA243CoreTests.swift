import Foundation
@testable import KeelDomain
@testable import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelCore

/// Step A243: every intraday candle chart always asks for and shows all hours, ignoring a stored "off" from 0.0.4.
@Suite("KeelCore A243 — charts always show all hours, stored off ignored")
@MainActor
struct AllHoursA243CoreTests {
    private static let box = ChartBox(x: 0, y: 0, width: 1_100, height: 440)

    /// Exact 0.0.4 `config/layout.json` with `showExtendedHours` turned off.
    private static let layout004WithSwitchOff = #"""
        {"chartMode":"candles","chartsArrangeMode":"list","chartsIsCrosshairSynced":true,"chartsIsIntervalSynced":true,"chartsToolbarInterval":"5m","enabledMovingAverages":[20,50],"pinnedIntervals":["1m","5m","15m","1h","D"],"portfolioDisplayMode":"list","schemaVersion":1,"showExtendedHours":false,"showVolume":true,"sidebarWidth":296,"tradeDisplayMode":"list"}
        """#

    private static func writeLayout(_ json: String, in root: URL) throws {
        let url = root.appendingPathComponent("config/layout.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: url)
    }

    @Test("0.0.4 workspace file with showExtendedHours=false asks broker for all hours across 1m, 15m, 1h, 4h on Trade and Charts")
    func workspaceWithOffAsksAllHoursOnTradeAndCharts() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a243-off-layout")
        defer { try? FileManager.default.removeItem(at: root) }
        try Self.writeLayout(Self.layout004WithSwitchOff, in: root)

        let clock = TestClock(now: OtherMarketBroker.referenceNow)
        let broker = OtherMarketBroker(clock: clock)
        let store = try KeelStore(
            broker: broker,
            clock: clock,
            diskStore: DiskStore(rootDirectory: root),
            effects: .silent()
        )
        try await store.start()
        await store.market.settled()

        // No damaged-file notice when reading 0.0.4's layout.json with showExtendedHours=false.
        #expect(await store.diskStore.takeKeptFileNotices().isEmpty)

        let list = try await store.watchlistStore.createList(name: "A243", symbols: ["ZZTA", "QRNX"])
        await store.selectWatchlist(id: list.id)
        await store.selectSymbol("ZZTA", page: .trade, tradeSubView: .chart)
        await store.market.settled()
        _ = await broker.takeBarCalls()

        // 1. Trade chart: 1m, 15m, 1h, 4h all ask broker with extendedHours=true, never extendedHours=false.
        store.setTradeChartVisible(Self.box)
        for (intervalId, expectedAskedInterval) in [
            ("1m", BarInterval.minute1),
            ("15m", BarInterval.minute15),
            ("1h", BarInterval.minute30),
            ("4h", BarInterval.minute30),
        ] {
            store.selectTradeChartInterval(intervalId)
            await store.market.settled()
            let calls = await broker.takeBarCalls().filter { $0.symbol == "ZZTA" && $0.interval.isIntraday }
            let needs = store.market.needs(for: .tradeChart).compactMap { need -> MarketBarSeriesKey? in
                if case .bars(let key, _) = need, key.contract.symbol == "ZZTA", key.interval.isIntraday { return key }
                return nil
            }
            #expect(!needs.isEmpty, "Trade \(intervalId) must request intraday bars")
            #expect(needs.allSatisfy { $0.extendedHours }, "Trade \(intervalId) needs must all use extendedHours=true: \(needs)")
            #expect(needs.contains { $0.interval == expectedAskedInterval && $0.extendedHours }, "Trade \(intervalId) must ask \(expectedAskedInterval) with extendedHours=true")
            #expect(calls.allSatisfy { $0.extendedHours }, "Trade \(intervalId) must never ask broker with extendedHours=false: \(calls)")
            if intervalId != "4h" {
                #expect(calls.contains { $0.interval == expectedAskedInterval && $0.extendedHours }, "Trade \(intervalId) should ask broker for \(expectedAskedInterval) with extendedHours=true")
            }
        }

        // Daily interval stays extendedHours=false.
        store.selectTradeChartInterval("D")
        await store.market.settled()
        let dailyCalls = await broker.takeBarCalls().filter { $0.symbol == "ZZTA" && $0.interval == .day1 }
        #expect(dailyCalls.allSatisfy { !$0.extendedHours })

        store.setTradeChartVisible(nil)
        await store.market.settled()

        // 2. Charts page: 1m, 15m, 1h, 4h all ask broker with extendedHours=true, never extendedHours=false.
        await store.navigate(to: .charts)
        store.selectChartsGridSet(id: list.id)
        store.setChartsIntervalSync(true)
        _ = await broker.takeBarCalls()

        let gridBox = ChartBox(x: 0, y: 0, width: 1_100, height: 700)
        for (gridInterval, expectedAskedInterval) in [
            (ChartsGridInterval.minute1, BarInterval.minute1),
            (.minute15, .minute15),
            (.hour1, .minute30),
            (.hour4, .minute30),
        ] {
            store.setChartsToolbarInterval(gridInterval)
            let grid = await store.chartsGridViewModel(box: gridBox)
            store.setChartsTilesVisible(grid.tiles, setId: grid.activeSetId)
            await store.market.settled()
            let calls = await broker.takeBarCalls().filter { $0.interval.isIntraday }
            let needs = store.market.needs(for: .chartsGrid).compactMap { need -> MarketBarSeriesKey? in
                if case .bars(let key, _) = need, key.interval.isIntraday { return key }
                return nil
            }
            #expect(!needs.isEmpty, "Charts \(gridInterval.rawValue) must request intraday bars")
            #expect(needs.allSatisfy { $0.extendedHours }, "Charts \(gridInterval.rawValue) needs must all use extendedHours=true: \(needs)")
            #expect(needs.contains { $0.interval == expectedAskedInterval && $0.extendedHours })
            #expect(calls.allSatisfy { $0.extendedHours }, "Charts \(gridInterval.rawValue) must never ask broker with extendedHours=false: \(calls)")
        }

        // 3. Portfolio gallery and Market Strip mini-charts also ask extendedHours=true (never dual hours).
        try await store.setShowMarketStripMiniChart(true)
        store.setDisplayMode(.gallery, for: .portfolio)
        await store.navigate(to: .portfolio)
        await store.market.settled()
        let galleryAndStripCalls = await broker.takeBarCalls().filter { $0.interval.isIntraday }
        #expect(galleryAndStripCalls.allSatisfy { $0.extendedHours }, "Gallery and strip intraday requests must all use extendedHours=true: \(galleryAndStripCalls)")

        // 4. After-hours Trade chart never requests both extendedHours=true and extendedHours=false for the same symbol.
        clock.setNow(OtherMarketBroker.referenceTradeDate.easternDate(hour: 17, minute: 5))
        await store.selectSymbol("ZZTA", page: .trade, tradeSubView: .chart)
        store.selectTradeChartInterval("5m")
        store.setTradeChartVisible(Self.box)
        await store.market.settled()
        let afterHoursCalls = await broker.takeBarCalls().filter { $0.symbol == "ZZTA" && $0.interval.isIntraday }
        #expect(afterHoursCalls.allSatisfy { $0.extendedHours }, "After-hours Trade must never ask broker for extendedHours=false: \(afterHoursCalls)")

        await store.shutdown()
    }

    @Test("Trade chart context menu, empty state, and layout/export files reflect removal of the Extended Hours switch")
    func menuEmptyStateAndPersistenceCompatibility() async throws {
        // 1. Export file from 0.0.4 containing `showsExtendedHours: false` reads with empty leftOut and writes without it.
        let baseState = PersonState(untouched: PersonData(settings: [.theme: .text("dark")]))
        let baseFile = MacFile(
            keelVersion: "0.0.4",
            macName: "Older Mac",
            mac: MacNumber(9),
            savedAt: Date(timeIntervalSince1970: 1_700_000_000),
            state: baseState
        )
        let rawEncoded = String(decoding: try baseFile.encoded(), as: UTF8.self)
        let injected = rawEncoded.replacingOccurrences(
            of: #""theme":{"value":"dark"}"#,
            with: #""showsExtendedHours":{"value":false},"theme":{"value":"dark"}"#
        )
        #expect(injected.contains("showsExtendedHours"))
        let parsed = try MacFile.read(MacFile.sealed(Data(injected.utf8)))
        #expect(parsed.leftOut.isEmpty, "Export with retired showsExtendedHours must read with empty leftOut: \(parsed.leftOut)")
        let rewritten = String(decoding: try parsed.encoded(), as: UTF8.self)
        #expect(!rewritten.contains("showsExtendedHours"), "Rewritten export omits retired showsExtendedHours")

        // 2. Reading a layout.json that omits `showExtendedHours`, or has it false, succeeds and writes `showExtendedHours: true` so 0.0.4 can open it.
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a243-layout-compat")
        defer { try? FileManager.default.removeItem(at: root) }
        let withoutField = #"{"chartMode":"candles","chartsArrangeMode":"list","chartsIsCrosshairSynced":true,"chartsIsIntervalSynced":true,"chartsToolbarInterval":"5m","enabledMovingAverages":[20,50],"pinnedIntervals":["1m","5m","15m","1h","D"],"portfolioDisplayMode":"list","schemaVersion":1,"showVolume":true,"sidebarWidth":296,"tradeDisplayMode":"list"}"#
        try Self.writeLayout(withoutField, in: root)
        let (store, _) = try await KeelStore.makeInMemoryTestStore(rootDirectory: root)
        try await store.start()
        #expect(await store.diskStore.takeKeptFileNotices().isEmpty)

        // Context menu on Trade chart has no `extendedHours` item.
        await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
        let items = store.tradeChartContextMenu(atX: 200, y: 120, in: Self.box, present: false)
        #expect(!items.contains { $0.id == "extendedHours" || $0.title == "Extended Hours" })

        // Saving layout writes `"showExtendedHours":true` so older 0.0.4 versions never fail decoding.
        store.setTradeChartShowVolume(false)
        await store.shutdown()
        let savedData = try Data(contentsOf: root.appendingPathComponent("config/layout.json"))
        let savedObj = try #require(try JSONSerialization.jsonObject(with: savedData) as? [String: Any])
        #expect((savedObj["showExtendedHours"] as? Bool) == true, "Saved layout.json should keep showExtendedHours=true for 0.0.4 compatibility")
    }
}
