import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage

/// Step A186 — Range and Interval Are Two Things, Everywhere Else (Core model, catalog, isolation, persistence, crosshair, pacing).
@Suite("KeelCore A186 — Charts, pop-outs, and Order Window ranges and intervals")
@MainActor
struct RangeAndIntervalA186CoreTests {
    @Test("ChartsGridInterval is backed by ChartIntervalCatalog with no second catalog, reads legacy 1D, and exposes compact range·interval labels")
    func catalogSingleSourceAndLegacyMigration() throws {
        // Backed directly by ChartIntervalCatalog (22 intervals, no ranges).
        #expect(ChartsGridInterval.allCases.map(\.rawValue) == ChartIntervalCatalog.all.map(\.id))
        #expect(ChartsGridInterval.allCases.count == ChartIntervalCatalog.all.count)

        // Charts toolbar intervals: D 1m 5m 15m 1h (D first, never 1D).
        #expect(ChartsGridInterval.toolbarIntervals == [.day1, .minute1, .minute5, .minute15, .hour1])
        #expect(ChartsGridInterval.toolbarIntervals.map { $0.localizedLabel(using: .english) } == ["D", "1m", "5m", "15m", "1h"])

        // Tile & Order Window menu intervals: D W M Q Y 1m 5m 15m 30m 1h 4h.
        #expect(
            ChartsGridInterval.tileMenuIntervals == [
                .day1, .week1, .month1, .quarter1, .year1,
                .minute1, .minute5, .minute15, .minute30, .hour1, .hour4
            ]
        )
        #expect(
            ChartsGridInterval.tileMenuIntervals.map { $0.localizedLabel(using: .english) }
                == ["D", "W", "M", "Q", "Y", "1m", "5m", "15m", "30m", "1h", "4h"]
        )

        // Legacy raw values ("1D", "1W", "1M") decode to canonical catalog IDs.
        #expect(ChartsGridInterval(rawValue: "1D") == .day1)
        #expect(ChartsGridInterval(rawValue: "1W") == .week1)
        #expect(ChartsGridInterval(rawValue: "1M") == .month1)
        #expect(ChartsGridInterval(rawValue: "Q") == .quarter1)
        #expect(ChartsGridInterval(rawValue: "Y") == .year1)
        #expect(ChartsGridInterval(rawValue: "30m") == .minute30)
        #expect(ChartsGridInterval(rawValue: "4h") == .hour4)
        #expect(ChartsGridInterval(rawValue: "bogus") == nil)

        let decoded1D = try JSONDecoder().decode(ChartsGridInterval.self, from: Data(#""1D""#.utf8))
        #expect(decoded1D == .day1)
        let encodedDay = try String(data: JSONEncoder().encode(ChartsGridInterval.day1), encoding: .utf8)
        #expect(encodedDay == #""D""#)

        // Compact single-button label ("5m" alone, or "1M · D" when range is active).
        #expect(ChartIntervalCatalog.compactButtonLabel(intervalId: "5m", rangeId: nil, using: .english) == "5m")
        #expect(ChartIntervalCatalog.compactButtonLabel(intervalId: "D", rangeId: .oneMonth, using: .english) == "1M \u{00B7} D")
        let zh = Localizer(language: .simplifiedChinese)
        // Simplified Chinese: "1 month" short range label + middle dot + "Day" short interval label.
        #expect(ChartIntervalCatalog.compactButtonLabel(intervalId: "D", rangeId: .oneMonth, using: zh) == "1\u{4E2A}\u{6708} \u{00B7} \u{65E5}")
    }

    @Test("Ranges and intervals of Trade, Charts page, each popped-out window, and Order Window stay strictly isolated")
    func isolationAcrossAllSurfaces() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()

        // 1. Set Trade to 1Y (D).
        store.selectTradeChartRange(.oneYear)
        #expect(store.tradeChartState.instance().rangeId == .oneYear)
        #expect(store.tradeChartState.instance().intervalId == "D")

        // 2. Set Charts page to 5D (30m).
        store.selectChartsToolbarRange(.fiveDays)
        #expect(store.chartsGridState.toolbarRange == .fiveDays)
        #expect(store.chartsGridState.toolbarInterval == .minute30)
        #expect(store.tradeChartState.instance().rangeId == .oneYear)

        // 3. Pop out two sets: new pop-outs never inherit Charts' active range.
        #expect(await store.popOutChartsSet(id: "semis") == true)
        #expect(await store.popOutChartsSet(id: "etfs") == true)
        let popSemisBefore = try #require(store.chartsGridState.poppedOutWindows.first { $0.setId == "semis" })
        let popEtfsBefore = try #require(store.chartsGridState.poppedOutWindows.first { $0.setId == "etfs" })
        #expect(popSemisBefore.rangeId == nil)
        #expect(popEtfsBefore.rangeId == nil)

        // 4. Give each pop-out window its own range (Sync > Interval is ON -> scoped strictly to that host).
        store.selectChartsTileRange(symbol: "NVDA", rangeId: .oneMonth, hostId: "semis")
        store.selectChartsTileRange(symbol: "SPY", rangeId: .fiveYears, hostId: "etfs")

        // 5. Give Order Window its own range (3M -> D).
        store.setOrderChartRange(.threeMonths)

        // Verify all 5 surfaces hold their distinct states simultaneously.
        #expect(store.tradeChartState.instance().rangeId == .oneYear)
        #expect(store.tradeChartState.instance().intervalId == "D")
        #expect(store.chartsGridState.toolbarRange == .fiveDays)
        #expect(store.chartsGridState.toolbarInterval == .minute30)
        let vm = await store.chartsGridViewModel()
        #expect(vm.activeToolbarRange == .fiveDays)
        #expect(vm.tiles.allSatisfy { $0.rangeId == .fiveDays && $0.interval == .minute30 })
        let semisVM = try #require(vm.poppedOutWindows.first { $0.setId == "semis" })
        let etfsVM = try #require(vm.poppedOutWindows.first { $0.setId == "etfs" })
        #expect(semisVM.tiles.allSatisfy { $0.rangeId == .oneMonth && $0.interval == .day1 })
        #expect(etfsVM.tiles.allSatisfy { $0.rangeId == .fiveYears && $0.interval == .week1 })
        #expect(store.trading.orderChartRangeId == .threeMonths)
        #expect(store.trading.orderChartIntervalId == "D")

        // 6. Changing one surface never disturbs any other surface.
        store.setChartsToolbarInterval(.minute15)
        #expect(store.chartsGridState.toolbarRange == nil && store.chartsGridState.toolbarInterval == .minute15)
        #expect(store.tradeChartState.instance().rangeId == .oneYear)
        #expect(store.chartsGridState.poppedOutWindows.first { $0.setId == "semis" }?.rangeId == .oneMonth)
        #expect(store.chartsGridState.poppedOutWindows.first { $0.setId == "etfs" }?.rangeId == .fiveYears)
        #expect(store.trading.orderChartRangeId == .threeMonths)

        // 7. With Sync > Interval OFF, per-tile changes stay strictly within their host.
        store.setChartsIntervalSync(false)
        store.selectChartsTileRange(symbol: "AMD", rangeId: .yearToDate, hostId: "semis")
        let vmUnsynced = await store.chartsGridViewModel()
        let semisUnsynced = try #require(vmUnsynced.poppedOutWindows.first { $0.setId == "semis" })
        #expect(semisUnsynced.tiles.first { $0.symbol == "AMD" }?.rangeId == .yearToDate)
        #expect(semisUnsynced.tiles.first { $0.symbol == "NVDA" }?.rangeId == .oneMonth)
        #expect(vmUnsynced.tiles.first { $0.symbol == "AMD" }?.rangeId == nil)

        await store.shutdown()
    }

    @Test("Charts, pop-out, and Order Window ranges persist across restarts with schemaVersion 1, older-Keel readability, and legacy r1Y/rMax/1D migration")
    func persistenceMigrationAndAnotherMac() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a186-persist")
        defer { try? FileManager.default.removeItem(at: root) }
        let layoutURL = root.appendingPathComponent("config/layout.json")

        // 1. Persist active ranges across Charts, per-tile, pop-out window, and Order Window.
        let (store1, _) = try await KeelStore.makeInMemoryTestStore(rootDirectory: root)
        try await store1.start()
        store1.selectChartsToolbarRange(.threeMonths)
        store1.setChartsIntervalSync(false)
        store1.selectChartsTileRange(symbol: "NVDA", rangeId: .fiveYears, hostId: ChartsGridViewModel.mainHostId)
        store1.setChartsTileInterval(symbol: "AAPL", interval: .hour4, hostId: ChartsGridViewModel.mainHostId)
        #expect(await store1.popOutChartsSet(id: "semis") == true)
        store1.selectChartsTileRange(symbol: "AMD", rangeId: .oneMonth, hostId: "semis")
        store1.setOrderChartRange(.yearToDate)
        await store1.saveWorkspaceLayout()
        await store1.shutdown()

        // 2. Older Keel decoding only pre-A186 fields reads schemaVersion 1 and valid interval strings.
        struct PreA186Layout: Decodable {
            let schemaVersion: Int
            let chartsToolbarInterval: String
            let chartsIntervalsBySymbol: [String: String]?
        }
        let savedData = try Data(contentsOf: layoutURL)
        let oldView = try JSONDecoder().decode(PreA186Layout.self, from: savedData)
        #expect(oldView.schemaVersion == 1)
        #expect(oldView.chartsToolbarInterval == "D")
        #expect(oldView.chartsIntervalsBySymbol?["NVDA"] == "W")
        #expect(oldView.chartsIntervalsBySymbol?["AAPL"] == "4h")

        // 3. Restart on same root restores every range & interval cleanly.
        let (store2, _) = try await KeelStore.makeInMemoryTestStore(rootDirectory: root)
        try await store2.start()
        #expect(store2.chartsGridState.toolbarRange == .threeMonths)
        #expect(store2.chartsGridState.toolbarInterval == .day1)
        #expect(store2.chartsGridState.perSymbolRanges["NVDA"] == .fiveYears)
        #expect(store2.chartsGridState.perSymbolIntervals["NVDA"] == .week1)
        #expect(store2.chartsGridState.perSymbolIntervals["AAPL"] == .hour4)
        #expect(store2.chartsGridState.perSymbolRanges["AAPL"] == nil)
        let restoredPop = try #require(store2.chartsGridState.poppedOutWindows.first { $0.setId == "semis" })
        #expect(restoredPop.perSymbolRanges?["AMD"] == .oneMonth)
        #expect(restoredPop.perSymbolIntervals?["AMD"] == .day1)
        #expect(store2.trading.orderChartRangeId == .yearToDate)
        #expect(store2.trading.orderChartIntervalId == "D")
        await store2.shutdown()

        // 4. Legacy layout file containing "r1Y", "rMax", "1D" migrates cleanly via ChartIntervalCatalog.normalizedChartSelection.
        let legacyRoot = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a186-legacy")
        defer { try? FileManager.default.removeItem(at: legacyRoot) }
        let legacyURL = legacyRoot.appendingPathComponent("config/layout.json")
        try FileManager.default.createDirectory(at: legacyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let legacyJSON = #"""
        {
          "schemaVersion": 1,
          "sidebarWidth": 296,
          "portfolioDisplayMode": "list",
          "tradeDisplayMode": "list",
          "chartMode": "candles",
          "showVolume": true,
          "showExtendedHours": true,
          "enabledMovingAverages": [20, 50],
          "pinnedIntervals": ["1m", "5m", "15m", "1h"],
          "chartsToolbarInterval": "r1Y",
          "chartsIntervalsBySymbol": {"NVDA": "rMax", "AAPL": "1D"},
          "chartsIsIntervalSynced": false,
          "chartsIsCrosshairSynced": true,
          "chartsArrangeMode": "list",
          "orderChartInterval": "r5Y",
          "chartWindows": [
            {"setId": "semis", "x": 40, "y": 40, "width": 640, "height": 460, "keepOnTop": false, "interval": "r1M"}
          ]
        }
        """#
        try Data(legacyJSON.utf8).write(to: legacyURL)

        let (legacyStore, _) = try await KeelStore.makeInMemoryTestStore(rootDirectory: legacyRoot)
        try await legacyStore.start()
        #expect(legacyStore.chartsGridState.toolbarRange == .oneYear)
        #expect(legacyStore.chartsGridState.toolbarInterval == .day1)
        #expect(legacyStore.chartsGridState.perSymbolRanges["NVDA"] == .max)
        #expect(legacyStore.chartsGridState.perSymbolIntervals["NVDA"] == .month1)
        #expect(legacyStore.chartsGridState.perSymbolRanges["AAPL"] == nil)
        #expect(legacyStore.chartsGridState.perSymbolIntervals["AAPL"] == .day1)
        #expect(legacyStore.trading.orderChartRangeId == .fiveYears)
        #expect(legacyStore.trading.orderChartIntervalId == "W")
        let legacyPop = try #require(legacyStore.chartsGridState.poppedOutWindows.first { $0.setId == "semis" })
        #expect(legacyPop.rangeId == .oneMonth)
        #expect(legacyPop.interval == .day1)

        // 5. AnotherMac sync migrates legacy "r1Y"/"rMax"/"1D" and transfers new Charts/Order range keys.
        _ = try await legacyStore.takeLayout([
            .chartsInterval: .text("rMax"),
            .chartsIntervalBySymbol: .table(["NVDA": .text("r1Y"), "MSFT": .text("1D")]),
            .orderChartInterval: .text("r3M")
        ])
        #expect(legacyStore.chartsGridState.toolbarRange == .max)
        #expect(legacyStore.chartsGridState.toolbarInterval == .month1)
        #expect(legacyStore.chartsGridState.perSymbolRanges["NVDA"] == .oneYear)
        #expect(legacyStore.chartsGridState.perSymbolIntervals["NVDA"] == .day1)
        #expect(legacyStore.chartsGridState.perSymbolIntervals["MSFT"] == .day1)
        #expect(legacyStore.chartsGridState.perSymbolRanges["MSFT"] == nil)
        #expect(legacyStore.trading.orderChartRangeId == .threeMonths)
        #expect(legacyStore.trading.orderChartIntervalId == "D")

        _ = try await legacyStore.takeLayout([
            .chartsInterval: .text("D"),
            .chartsRange: .text(ChartRangeId.oneMonth.rawValue),
            .chartsRangeBySymbol: .table(["NVDA": .text("5Y")]),
            .orderChartInterval: .text("30m"),
            .orderChartRange: .text(ChartRangeId.fiveDays.rawValue)
        ])
        #expect(legacyStore.chartsGridState.toolbarRange == .oneMonth)
        #expect(legacyStore.chartsGridState.perSymbolRanges["NVDA"] == .fiveYears)
        #expect(legacyStore.trading.orderChartRangeId == .fiveDays)
        #expect(legacyStore.trading.orderChartIntervalId == "30m")

        await legacyStore.shutdown()
    }

    @Test("Crosshair sync and A156 time words stay right with W, M, Q, and Y including holiday-dated calendar candles")
    func crosshairSyncAndA156TimesOnLongIntervals() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()

        store.selectChartsGridSet(id: "semis")
        store.setChartsIntervalSync(false)
        store.setChartsCrosshairSync(true)
        let vmStart = await store.chartsGridViewModel()
        let symbols = vmStart.tiles.map(\.symbol)
        #expect(symbols.count == 4)

        // Put the four candle tiles on W, M, Q, and Y simultaneously.
        let targets: [ChartsGridInterval] = [.week1, .month1, .quarter1, .year1]
        for (sym, iv) in zip(symbols, targets) {
            store.setChartsTileInterval(symbol: sym, interval: iv)
        }
        let vmAsk = await store.chartsGridViewModel()
        store.setChartsTilesVisible(vmAsk.tiles, setId: vmAsk.activeSetId)
        await store.market.settled()

        let vmLoaded = await store.chartsGridViewModel()
        for (idx, iv) in targets.enumerated() {
            let tile = vmLoaded.tiles[idx]
            #expect(tile.interval == iv)
            #expect(!tile.bars.isEmpty, "Expected bars for \(tile.symbol) on \(iv.rawValue)")
            #expect(tile.bars.allSatisfy { $0.interval == iv.barInterval })
            let ro = try #require(tile.readout)
            #expect(!ro.time.isEmpty)
            if iv == .quarter1 {
                #expect(ro.time.hasPrefix("Q"), "Expected Q1..Q4 readout time, got \(ro.time)")
            } else if iv == .year1 {
                #expect(Int(ro.time) != nil, "Expected 4-digit year readout time, got \(ro.time)")
            }
        }

        // Hover a mid-series weekly candle and verify W, M, Q, and Y tiles all link cleanly.
        let wTile = vmLoaded.tiles[0]
        let midIdx = max(0, wTile.bars.count - 12)
        await store.hoverChartsTileBar(symbol: wTile.symbol, barIndex: midIdx)
        let vmHovered = await store.chartsGridViewModel()
        let moment = wTile.bars[midIdx].timestamp
        for tile in vmHovered.tiles {
            let linked = store.chartsLinkedBarIndex(in: tile)
            #expect(linked != nil, "Expected linked bar on \(tile.interval.rawValue) for \(moment)")
            if let linked, tile.bars.indices.contains(linked) {
                #expect(tile.bars[linked].timestamp <= moment)
            }
        }

        // Direct unit check on ChartFrame.indexAtTime with holiday-dated Jan 1 quarterly/yearly bars.
        let jan1 = TradeDate(year: 2026, month: 1, day: 1).easternDate(hour: 0, minute: 0)
        let apr1 = TradeDate(year: 2026, month: 4, day: 1).easternDate(hour: 0, minute: 0)
        let feb10 = TradeDate(year: 2026, month: 2, day: 10).easternDate(hour: 12, minute: 0)
        let qBars = [
            Bar(timestamp: jan1, open: 100, high: 110, low: 95, close: 105, volume: 1000, interval: .quarter1),
            Bar(timestamp: apr1, open: 105, high: 120, low: 100, close: 115, volume: 1200, interval: .quarter1)
        ]
        #expect(ChartGeometry.indexAtTime(bars: qBars, at: feb10) == 0, "Feb 10 must match Q1 bar dated Jan 1 holiday")

        await store.shutdown()
    }

    @Test("Order Window uses single ChartSeriesRequest pipeline with zero-jump range clear and Q/Y folding")
    func orderWindowSeriesPipelineAndZeroJump() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let nvda = try #require(store.market.knownContract("NVDA"))
        _ = store.openOrderTicket(symbol: "NVDA", side: .buy)
        await store.market.settled()

        // Ranges 5D..Max load cleanly with MA warm-up and proper visible ranges.
        for rangeId in [ChartRangeId.fiveDays, .oneMonth, .threeMonths, .yearToDate, .oneYear, .fiveYears, .max] {
            store.setOrderChartRange(rangeId)
            await store.market.settled()
            let snap = store.orderChartSnapshot(of: nvda, quote: store.quote(for: nvda), plotWidth: 370)
            #expect(!snap.bars.isEmpty, "Expected Order chart bars for \(rangeId.rawValue)")
            #expect(snap.visibleRange != nil)
        }

        // Same-interval clear (1M -> D) puts range out with exact same visibleRange (zero jump).
        store.setOrderChartRange(.oneMonth)
        await store.market.settled()
        let before = store.orderChartSnapshot(of: nvda, quote: store.quote(for: nvda), plotWidth: 370)
        let beforeRange = try #require(before.visibleRange)
        store.setOrderChartInterval("D", for: nvda, plotWidth: 370)
        await store.market.settled()
        #expect(store.trading.orderChartRangeId == nil)
        #expect(store.trading.orderChartIntervalId == "D")
        let after = store.orderChartSnapshot(of: nvda, quote: store.quote(for: nvda), plotWidth: 370)
        let afterRange = try #require(after.visibleRange)
        #expect(
            after.bars[afterRange].map(\.timestamp) == before.bars[beforeRange].map(\.timestamp),
            "Clearing 1M via D jumped visible candles from \(beforeRange) to \(afterRange)"
        )

        // Folded Q and Y intervals work in Order Window.
        for iv in ["Q", "Y"] {
            store.setOrderChartInterval(iv, for: nvda, plotWidth: 370)
            await store.market.settled()
            let snap = store.orderChartSnapshot(of: nvda, quote: store.quote(for: nvda), plotWidth: 370)
            #expect(!snap.bars.isEmpty, "Expected Order chart bars for \(iv)")
        }

        await store.shutdown()
    }

    @Test("Pacing: 9-tile range changes stay within MarketHub pacing and 16 tiles on Max load monthly candles cleanly")
    func pacingAndNineAndSixteenTileRequestCounts() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        store.selectChartsGridSet(id: "mine")
        let initialVM = await store.chartsGridViewModel()
        #expect(initialVM.tileCount == 9)
        store.setChartsTilesVisible(initialVM.tiles, setId: initialVM.activeSetId)
        await store.market.settled()
        await store.flushBrokerEvents(cycles: 2)

        func measureRangeChange(_ label: String, action: () -> Void) async -> (delta: Int, tileCount: Int) {
            let before = store.dataBudget.historyRequestsLast10Min
            action()
            let vmAsk = await store.chartsGridViewModel()
            store.setChartsTilesVisible(vmAsk.tiles, setId: vmAsk.activeSetId)
            await store.market.settled()
            await store.flushBrokerEvents(cycles: 2)
            let vmAfter = await store.chartsGridViewModel()
            let after = store.dataBudget.historyRequestsLast10Min
            #expect(vmAfter.tiles.allSatisfy { !$0.bars.isEmpty }, "[\(label)] all 9 tiles must have bars")
            return (after - before, vmAfter.tileCount)
        }

        let to1M = await measureRangeChange("5m->1M") { store.selectChartsToolbarRange(.oneMonth) }
        let to3M = await measureRangeChange("1M->3M") { store.selectChartsToolbarRange(.threeMonths) }
        let toYTD = await measureRangeChange("3M->YTD") { store.selectChartsToolbarRange(.yearToDate) }
        let to1Y = await measureRangeChange("YTD->1Y") { store.selectChartsToolbarRange(.oneYear) }
        let toD = await measureRangeChange("1Y->D") { store.setChartsToolbarInterval(.day1) }
        let to5Y = await measureRangeChange("D->5Y") { store.selectChartsToolbarRange(.fiveYears) }
        let toMax = await measureRangeChange("5Y->Max") { store.selectChartsToolbarRange(.max) }
        let to5D = await measureRangeChange("Max->5D") { store.selectChartsToolbarRange(.fiveDays) }
        let to30m = await measureRangeChange("5D->30m") { store.setChartsToolbarInterval(.minute30) }

        // Each fresh interval switch on 9 tiles asks at most 9 history requests through MarketHub;
        // switching between daily ranges (1M/3M/YTD/1Y/D) or 5D -> 30m reuses cached series for 0 extra requests.
        #expect(to1M.delta <= 9 && to1M.delta >= 0)
        #expect(to3M.delta == 0, "1M -> 3M shares daily series, got \(to3M.delta)")
        #expect(toYTD.delta == 0, "3M -> YTD shares daily series, got \(toYTD.delta)")
        #expect(to1Y.delta == 0, "YTD -> 1Y shares daily series, got \(to1Y.delta)")
        #expect(toD.delta == 0, "1Y -> D shares daily series, got \(toD.delta)")
        #expect(to5Y.delta <= 9)
        #expect(toMax.delta <= 9)
        #expect(to5D.delta <= 9)
        #expect(to30m.delta == 0, "5D -> 30m shares 30m series, got \(to30m.delta)")
        #expect(store.dataBudget.historyRequestsLast10Min <= store.dataBudget.historyRequestsPer10MinLimit)

        // Fill set to 16 tiles and switch to Max (month candles) through MarketHub pacing.
        for sym in ["AVGO", "TSM", "IWM", "GOOGL", "NFLX", "INTC", "MU"] {
            _ = await store.commitChartsAddSymbol(sym)
        }
        store.selectChartsToolbarRange(.max)
        let vm16Ask = await store.chartsGridViewModel()
        #expect(vm16Ask.tileCount == 16)
        store.setChartsTilesVisible(vm16Ask.tiles, setId: vm16Ask.activeSetId)
        await store.market.settled()
        let vm16Done = await store.chartsGridViewModel()
        #expect(vm16Done.tiles.count == 16)
        #expect(vm16Done.tiles.allSatisfy { $0.interval == .month1 && $0.rangeId == .max && !$0.bars.isEmpty })

        await store.shutdown()
    }
}
