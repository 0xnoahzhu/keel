import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage

/// Step A157 — Range and Interval Are Two Things (model & layout migration tests).
@Suite("KeelCore A157 — range and interval apart, old layouts and pins")
@MainActor
struct RangeAndIntervalA157CoreTests {
    @Test("Catalog holds 22 intervals (no ranges), default pins are 1m/5m/15m/1h, and D W M Q Y carry single-letter names")
    func catalogHasNoRangesAndDefaultPinsAreFour() {
        #expect(ChartIntervalCatalog.all.count == 22)
        #expect(!ChartIntervalCatalog.all.contains { $0.id.hasPrefix("r") })
        #expect(ChartIntervalCatalog.defaultPinnedIds == ["1m", "5m", "15m", "1h"])
        for id in ["D", "W", "M", "Q", "Y"] {
            let spec = ChartIntervalCatalog.spec(for: id)
            #expect(spec.shortLabel == id, "Expected \(id), got \(spec.shortLabel)")
            #expect(spec.localizedShortLabel(using: .english) == id)
        }
        #expect(ChartIntervalGroupId.allCases.count == 4)
    }

    @Test("Earlier layout file with ranges, D W M Q Y, duplicates, unknowns and 30s/2h/4h migrates cleanly and survives restart")
    func oldLayoutWithRangesAndCalendarPinsMigratesCleanly() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a157-old-layout")
        defer { try? FileManager.default.removeItem(at: root) }
        let layoutURL = root.appendingPathComponent("config/layout.json")
        try FileManager.default.createDirectory(at: layoutURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let oldJSON = #"""
        {
          "chartMode": "candles",
          "chartsArrangeMode": "list",
          "chartsIsCrosshairSynced": true,
          "chartsIsIntervalSynced": true,
          "chartsToolbarInterval": "5m",
          "enabledMovingAverages": [20, 50],
          "pinnedIntervals": ["4h", "r1M", "D", "2h", "30s", "rMax", "unknown99", "4h", "W"],
          "portfolioDisplayMode": "list",
          "schemaVersion": 1,
          "showExtendedHours": true,
          "showVolume": true,
          "sidebarWidth": 296,
          "tradeDisplayMode": "list",
          "tradeInterval": "r1Y"
        }
        """#
        try Data(oldJSON.utf8).write(to: layoutURL)

        let (store1, _) = try await KeelStore.makeInMemoryTestStore(rootDirectory: root)
        try await store1.start()
        #expect(store1.tradeChartState.pinnedIntervals == ["30s", "2h", "4h"])
        #expect(store1.tradeChartState.instance().intervalId == "D")
        #expect(store1.tradeChartState.instance().rangeId == .oneYear)
        let bar1 = await store1.tradeChartViewModel().toolbar
        #expect(bar1.pinnedChips.map(\.id) == ["30s", "2h", "4h"])
        #expect(bar1.calendarChips.map(\.id) == ["D", "W", "M", "Q", "Y"])
        #expect(bar1.activeRangeId == .oneYear)
        await store1.saveWorkspaceLayout()
        await store1.shutdown()

        // Verify older Keel reading the new layout file still finds `schemaVersion == 1` and `tradeInterval == "D"`.
        struct OlderLayoutCheck: Decodable {
            let schemaVersion: Int
            let tradeInterval: String?
            let pinnedIntervals: [String]
        }
        let savedData = try Data(contentsOf: layoutURL)
        let decodedByOld = try JSONDecoder().decode(OlderLayoutCheck.self, from: savedData)
        #expect(decodedByOld.schemaVersion == 1)
        #expect(decodedByOld.tradeInterval == "D")
        #expect(decodedByOld.pinnedIntervals == ["30s", "2h", "4h"])

        // Restart once more: identical bar, nothing doubled, nothing lost.
        let (store2, _) = try await KeelStore.makeInMemoryTestStore(rootDirectory: root)
        try await store2.start()
        #expect(store2.tradeChartState.pinnedIntervals == ["30s", "2h", "4h"])
        #expect(store2.tradeChartState.instance().intervalId == "D")
        #expect(store2.tradeChartState.instance().rangeId == .oneYear)
        let bar2 = await store2.tradeChartViewModel().toolbar
        #expect(bar2.pinnedChips.map(\.id) == ["30s", "2h", "4h"])
        #expect(bar2.activeRangeId == .oneYear)
        await store2.shutdown()
    }

    @Test("Old layout with only ranges in pins or empty pins from another Mac stays empty and never falls back to default four")
    func oldLayoutWithOnlyRangesOrEmptyPinsDoesNotFallBack() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a157-empty-pins")
        defer { try? FileManager.default.removeItem(at: root) }
        let layoutURL = root.appendingPathComponent("config/layout.json")
        try FileManager.default.createDirectory(at: layoutURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let rangesOnlyJSON = #"""
        {
          "chartMode": "candles",
          "chartsArrangeMode": "list",
          "chartsIsCrosshairSynced": true,
          "chartsIsIntervalSynced": true,
          "chartsToolbarInterval": "5m",
          "enabledMovingAverages": [20, 50],
          "pinnedIntervals": ["r1M", "r1Y", "D", "W"],
          "portfolioDisplayMode": "list",
          "schemaVersion": 1,
          "showExtendedHours": true,
          "showVolume": true,
          "sidebarWidth": 296,
          "tradeDisplayMode": "list",
          "tradeInterval": "rMax"
        }
        """#
        try Data(rangesOnlyJSON.utf8).write(to: layoutURL)

        let (store, _) = try await KeelStore.makeInMemoryTestStore(rootDirectory: root)
        try await store.start()
        #expect(store.tradeChartState.pinnedIntervals.isEmpty)
        #expect(store.tradeChartState.instance().intervalId == "M")
        #expect(store.tradeChartState.instance().rangeId == .max)
        await store.saveWorkspaceLayout()
        await store.shutdown()

        let (restarted, _) = try await KeelStore.makeInMemoryTestStore(rootDirectory: root)
        try await restarted.start()
        #expect(restarted.tradeChartState.pinnedIntervals.isEmpty)
        #expect(restarted.tradeChartState.instance().intervalId == "M")
        #expect(restarted.tradeChartState.instance().rangeId == .max)
        await restarted.shutdown()

        // Another Mac sending an empty pin list must clear pins instead of being ignored.
        let (macB, dirB) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: dirB) }
        try await macB.start()
        #expect(!macB.tradeChartState.pinnedIntervals.isEmpty)
        _ = try await macB.takeLayout([.pinnedIntervals: .texts([])])
        #expect(macB.tradeChartState.pinnedIntervals.isEmpty)
        await macB.shutdown()
    }

    @Test("Range and Interval labels are disjoint in English and Chinese and match the exact Chinese table")
    func rangeAndIntervalLabelsNeverOverlapInEitherLanguage() {
        for loc in [Localizer.english, Localizer(language: .simplifiedChinese)] {
            let rangeNames = ChartRangeCatalog.all.map { $0.localizedShortLabel(using: loc) }
            let intervalBarNames = ChartIntervalCatalog.all.map { $0.localizedShortLabel(using: loc) }
            let overlap = Set(rangeNames).intersection(intervalBarNames)
            #expect(overlap.isEmpty, "Overlap between Range and Interval labels in \(loc.language): \(overlap)")
            for spec in ChartRangeCatalog.all {
                #expect(!spec.localizedLongLabel(using: loc).isEmpty)
            }
        }

        let zh = Localizer(language: .simplifiedChinese)
        // Exact Chinese names from notes/A157-zh-names.txt
        let expectedRanges = [
            "5\u{65E5}",           // 5 days
            "1\u{4E2A}\u{6708}",    // 1 month
            "3\u{4E2A}\u{6708}",    // 3 months
            "\u{4ECA}\u{5E74}",     // YTD
            "1\u{5E74}",            // 1 year
            "5\u{5E74}",            // 5 years
            "\u{5168}\u{90E8}"      // Max
        ]
        #expect(ChartRangeCatalog.all.map { $0.localizedShortLabel(using: zh) } == expectedRanges)
        let calSpecs = ChartIntervalCatalog.fixedBarIds.map(ChartIntervalCatalog.spec(for:))
        let expectedCalBar = ["\u{65E5}", "\u{5468}", "\u{6708}", "\u{5B63}", "\u{5E74}"] // D W M Q Y
        #expect(calSpecs.map { $0.localizedShortLabel(using: zh) } == expectedCalBar)
        let expectedCalMenu = [
            "\u{65E5}\u{7EBF}", "\u{5468}\u{7EBF}", "\u{6708}\u{7EBF}", "\u{5B63}\u{7EBF}", "\u{5E74}\u{7EBF}" // day/week/month/quarter/year line
        ]
        #expect(calSpecs.map { $0.localizedMenuPillLabel(using: zh) } == expectedCalMenu)
        let expectedDefaultPins = ["1\u{5206}", "5\u{5206}", "15\u{5206}", "1\u{65F6}"] // 1m 5m 15m 1h
        #expect(ChartIntervalCatalog.defaultPinnedIds.map { ChartIntervalCatalog.spec(for: $0).localizedShortLabel(using: zh) } == expectedDefaultPins)
        #expect(zh.string("trade.more") == "\u{66F4}\u{591A}") // More
        #expect(zh.string("trade.indicators") == "\u{6307}\u{6807}") // Indicators
        #expect(zh.string("trade.measure") == "\u{6D4B}\u{91CF}") // Measure
        #expect(zh.string("trade.patterns") == "\u{5F62}\u{6001}") // Patterns
        #expect(zh.string("trade.bar.extendedHours") == "\u{76D8}\u{524D}\u{76D8}\u{540E}") // Extended Hours (Trade bar)
        #expect(zh.string("trade.extendedHours") == "\u{5EF6}\u{957F}\u{65F6}\u{6BB5}") // Extended Hours (untouched surfaces)
    }

    @Test("5D follows the trading-day schedule over weekends, holidays and half days; short history shows all without empty stretch; 5D->30m asks nothing extra")
    func fiveDayScheduleHolidaysShortHistoryAndZeroExtraRequests() async throws {
        // Mon Dec 1, 2025: Fri Nov 28 was a half day (early close), Thu Nov 27 was Thanksgiving (holiday).
        // 5 trading days ending Mon Dec 1 must be: Mon Nov 24, Tue Nov 25, Wed Nov 26, Fri Nov 28, Mon Dec 1.
        let fiveD = ChartRangeCatalog.spec(for: .fiveDays)
        let start = fiveD.startTradeDate(endingAt: TradeDate(year: 2025, month: 12, day: 1), schedule: .usEquities)
        #expect(start == TradeDate(year: 2025, month: 11, day: 24))

        // Short history (3 trading days only): firstBarIndex returns 0 with no empty stretch.
        let shortDays = [
            TradeDate(year: 2025, month: 11, day: 26),
            TradeDate(year: 2025, month: 11, day: 28),
            TradeDate(year: 2025, month: 12, day: 1)
        ]
        let shortBars: [Bar] = shortDays.map { d in
            let ts = EasternWallTime(calendarDate: d, minuteOfDay: 600).toDate()
            return Bar(timestamp: ts, open: 100, high: 101, low: 99, close: 100.5, volume: 1_000, session: SessionKind.regular.rawValue)
        }
        #expect(fiveD.firstBarIndex(in: shortBars, schedule: .usEquities) == 0)

        // Real store: 5D -> 30m sends ZERO additional broker bar requests, and Extended Hours on/off keeps 5 trading days.
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let box = ChartBox(x: 0, y: 0, width: 1_000, height: 420)
        await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
        store.setTradeChartVisible(box)
        await store.market.settled()

        store.selectTradeChartRange(.fiveDays)
        await store.market.settled()
        let vmExtOn = await store.tradeChartViewModel(box: box)
        #expect(vmExtOn.toolbar.activeRangeId == .fiveDays)
        #expect(vmExtOn.toolbar.activeIntervalId == "30m")
        #expect(vmExtOn.toolbar.isMoreIntervalActive && vmExtOn.toolbar.moreButtonLabel == "30m")
        let daysExtOn = Set(vmExtOn.bars[vmExtOn.frame.fromIndex...vmExtOn.frame.toIndex].map { BarStatistics.barTradeDate(of: $0, schedule: .usEquities) })
        #expect(daysExtOn.count == 5, "5D with extended hours on should span 5 trading days, got \(daysExtOn.count)")

        // Extended Hours OFF keeps 5D lit and 5 trading days while dropping outside-regular candles.
        store.setTradeChartExtendedHours(false)
        await store.market.settled()
        let vmExtOff = await store.tradeChartViewModel(box: box)
        #expect(vmExtOff.toolbar.activeRangeId == .fiveDays)
        let shownOff = vmExtOff.bars[vmExtOff.frame.fromIndex...vmExtOff.frame.toIndex]
        let daysExtOff = Set(shownOff.map { BarStatistics.barTradeDate(of: $0, schedule: .usEquities) })
        #expect(daysExtOff.count == 5 && shownOff.allSatisfy { $0.session == SessionKind.regular.rawValue })
        store.setTradeChartExtendedHours(true)
        await store.market.settled()

        // Going from 5D to 30m uses the exact same series key and asks the broker for nothing new.
        let fiveDayKeys = Set(store.market.needs(for: .tradeChart).compactMap { need -> MarketBarSeriesKey? in
            if case .bars(let key, _) = need, key.interval == .minute30 { return key }
            return nil
        })
        await store.flushBrokerEvents(cycles: 2)
        let historyCallsBefore = store.dataBudget.historyRequestsLast10Min
        store.selectTradeChartInterval("30m")
        await store.market.settled()
        await store.flushBrokerEvents(cycles: 2)
        let thirtyMinKeys = Set(store.market.needs(for: .tradeChart).compactMap { need -> MarketBarSeriesKey? in
            if case .bars(let key, _) = need, key.interval == .minute30 { return key }
            return nil
        })
        #expect(!fiveDayKeys.isEmpty && fiveDayKeys == thirtyMinKeys, "5D and 30m must share the exact same MarketBarSeriesKey")
        #expect(store.dataBudget.historyRequestsLast10Min == historyCallsBefore, "5D -> 30m must send 0 extra broker requests")
        #expect(store.tradeChartState.instance().rangeId == nil && store.tradeChartState.instance().intervalId == "30m")

        // D W M Q Y cannot be pinned; s/m/h can be pinned in time order.
        let pinsBefore = store.tradeChartState.pinnedIntervals
        for cal in ["D", "W", "M", "Q", "Y"] {
            store.togglePinnedChartInterval(cal)
        }
        #expect(store.tradeChartState.pinnedIntervals == pinsBefore)

        // Option contract dims daily/weekly/monthly ranges (1M..Max) for the reason of their interval while keeping 5D (30m) available.
        let option = try Contract.option(underlying: "NVDA", expiry: "20270618", strike: 185, right: .call, conId: 880_001)
        #expect(store.chartRangeRefusal(ChartRangeCatalog.spec(for: .fiveDays), for: option) == nil)
        for id in [ChartRangeId.oneMonth, .threeMonths, .yearToDate, .oneYear, .fiveYears, .max] {
            let spec = ChartRangeCatalog.spec(for: id)
            #expect(store.chartRangeRefusal(spec, for: option) == store.chartIntervalRefusal(spec.barInterval, for: option))
            #expect(store.chartRangeRefusal(spec, for: option) != nil)
        }

        await store.shutdown()
    }

    @Test("Two Macs bidirectional layout sync preserves range, normalized pins, empty pins, and old-version r1Y twice")
    func twoMacsBidirectionalLayoutSyncTwice() async throws {
        let clockA = TestClock(now: Date(timeIntervalSince1970: 1_796_390_000))
        let clockB = TestClock(now: Date(timeIntervalSince1970: 1_796_390_000))
        let (macA, dirA) = try await KeelStore.makeInMemoryTestStore(clock: clockA)
        let (macB, dirB) = try await KeelStore.makeInMemoryTestStore(clock: clockB)
        let xferDir = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a157-twomacs")
        defer { for d in [dirA, dirB, xferDir] { try? FileManager.default.removeItem(at: d) } }

        macA.anotherMac.macName = { "MacA" }
        macB.anotherMac.macName = { "MacB" }
        try await macA.start()
        try await macB.start()
        _ = try await macA.settingsStore.setAutoLockTimeout(.never)
        _ = try await macB.settingsStore.setAutoLockTimeout(.never)
        await macA.reloadStoresAfterUndoRedo()
        await macB.reloadStoresAfterUndoRedo()

        @MainActor func exportFile(from store: KeelStore, name: String) async throws -> URL {
            let url = xferDir.appendingPathComponent(name)
            store.anotherMac.openExport()
            await store.anotherMac.settled()
            #expect(await store.anotherMac.save(to: url))
            return url
        }

        @MainActor func importFile(_ url: URL, into store: KeelStore) async throws {
            store.anotherMac.open(url)
            await store.anotherMac.settled()
            let vm = store.anotherMac.importViewModel(in: store)
            #expect(vm.problem == nil)
            if vm.canImport {
                #expect(await store.anotherMac.confirmImport())
            } else {
                store.anotherMac.cancelImport()
            }
        }

        // Step 1: Mac A picks 1Y range and pins 30s, 2h, 4h (unpins defaults).
        clockA.advance(by: .seconds(60))
        for id in ["1m", "5m", "15m", "1h"] { macA.togglePinnedChartInterval(id) }
        for id in ["4h", "30s", "2h"] { macA.togglePinnedChartInterval(id) }
        macA.selectTradeChartRange(.oneYear)
        await macA.saveWorkspaceLayout()

        // Export A -> B twice.
        let fileAB1 = try await exportFile(from: macA, name: "a-to-b-1.keel")
        try await importFile(fileAB1, into: macB)
        #expect(macB.tradeChartState.pinnedIntervals == ["30s", "2h", "4h"])
        #expect(macB.tradeChartState.instance().intervalId == "D")
        #expect(macB.tradeChartState.instance().rangeId == .oneYear)

        try await importFile(fileAB1, into: macB)
        #expect(macB.tradeChartState.pinnedIntervals == ["30s", "2h", "4h"])
        #expect(macB.tradeChartState.instance().intervalId == "D")
        #expect(macB.tradeChartState.instance().rangeId == .oneYear)

        // Step 2: Mac B clears ALL pins and switches to 5D range, then exports B -> A twice.
        clockB.advance(by: .seconds(120))
        for id in ["30s", "2h", "4h"] { macB.togglePinnedChartInterval(id) }
        macB.selectTradeChartRange(.fiveDays)
        await macB.saveWorkspaceLayout()

        let fileBA1 = try await exportFile(from: macB, name: "b-to-a-1.keel")
        try await importFile(fileBA1, into: macA)
        #expect(macA.tradeChartState.pinnedIntervals.isEmpty)
        #expect(macA.tradeChartState.instance().intervalId == "30m")
        #expect(macA.tradeChartState.instance().rangeId == .fiveDays)

        try await importFile(fileBA1, into: macA)
        #expect(macA.tradeChartState.pinnedIntervals.isEmpty)
        #expect(macA.tradeChartState.instance().intervalId == "30m")
        #expect(macA.tradeChartState.instance().rangeId == .fiveDays)

        // Step 3: Legacy Mac sending old layout values (no `chartRange`, ranges & D in `pinnedIntervals`, `chartInterval = "r1Y"`).
        _ = try await macA.takeLayout([
            .pinnedIntervals: .texts(["r1M", "D", "2h", "rMax", "30s", "2h", "bogus"]),
            .chartInterval: .text("r1Y")
        ])
        #expect(macA.tradeChartState.pinnedIntervals == ["30s", "2h"])
        #expect(macA.tradeChartState.instance().intervalId == "D")
        #expect(macA.tradeChartState.instance().rangeId == .oneYear)

        await macA.shutdown()
        await macB.shutdown()
    }

    @Test("Non-Trade charts, tiles, and legacy intervals stay untouched and never receive Trade's active range")
    func nonTradeSurfacesNeverReceiveTradeRange() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        store.selectTradeChartRange(.fiveDays)
        #expect(store.tradeChartState.instance().rangeId == .fiveDays)
        #expect(store.tradeChartState.instance().intervalId == "30m")

        // Charts bar toolbar intervals use `D 1m 5m 15m 1h` (single catalog, `A186`), while legacy short label stays available.
        #expect(ChartsGridInterval.toolbarIntervals.map { $0.localizedLabel(using: .english) } == ["D", "1m", "5m", "15m", "1h"])
        #expect(ChartsGridInterval.day1.localizedLabel(using: Localizer(language: .simplifiedChinese)) == "\u{65E5}")
        #expect(ChartIntervalCatalog.spec(for: "D").legacyShortLabel(using: .english) == "1D")
        #expect(ChartIntervalCatalog.spec(for: "D").legacyShortLabel(using: Localizer(language: .simplifiedChinese)) == "\u{65E5}")

        // Paired fallback rule maps any retired or active range to its paired interval in one place.
        #expect(ChartIntervalCatalog.spec(for: "r1Y").id == "D")
        #expect(ChartIntervalCatalog.spec(for: "r5Y").id == "W")
        #expect(ChartIntervalCatalog.spec(for: "rMax").id == "M")

        // Charts page & tiles do not inherit Trade's `5D` range.
        let gridVM = await store.chartsGridViewModel()
        #expect(gridVM.activeToolbarRange == nil)
        #expect(gridVM.activeToolbarInterval == .minute5)
        for tile in gridVM.tiles {
            #expect(tile.interval == .minute5)
            #expect(tile.rangeId == nil)
        }
        await store.shutdown()
    }
}
