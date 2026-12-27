import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
import KeelTestSupport

/// Step A196 Core tests: Alert preview (`dayLabels` + tooltip), Lock screen (`LockChart` & `LockScreenViewModel`),
/// Peek (`1D` and `5D` + Chinese `PeekWording`), Trade replay on a weekend, and Charts tiles.
@Suite("KeelCore A196: Weekend dates across alert preview, lock, Peek, Trade replay, and Charts")
@MainActor
struct WeekendDatesA196CoreTests {
    private static let ibkr = SessionSchedule.usEquities
    private static let enDash = "\u{2013}"
    private static let zhMonth = "\u{6708}"
    private static let zhDay = "\u{65E5}"

    private static func day(_ year: Int, _ month: Int, _ day: Int) -> TradeDate {
        TradeDate(year: year, month: month, day: day)
    }

    private static func bar(at date: Date, interval: BarInterval, price: Double = 185.0, schedule: SessionSchedule = ibkr) -> Bar {
        Bar(
            timestamp: date,
            open: price,
            high: price + 0.5,
            low: price - 0.5,
            close: price + 0.1,
            volume: 200,
            interval: interval,
            session: schedule.session(at: date).rawValue
        )
    }

    // MARK: - 1. Lock Screen Chart (English and Chinese)

    @Test("LockChart labels Friday 8 PM as Dec 26-27 (not Dec 28) and Sunday 9 PM as Dec 28, in English and Chinese", arguments: [
        SupportedLanguage.english, .simplifiedChinese
    ])
    func lockChartWeekendDates(language: SupportedLanguage) {
        var bars: [Bar] = []
        var t = Self.day(2026, 12, 24).easternDate(hour: 15, minute: 0)
        while t < Self.day(2026, 12, 24).easternDate(hour: 17, minute: 0) {
            bars.append(Self.bar(at: t, interval: .minute15))
            t = t.addingTimeInterval(900)
        }
        t = Self.day(2026, 12, 25).easternDate(hour: 20, minute: 0)
        while t < Self.day(2026, 12, 26).easternDate(hour: 0, minute: 0) {
            bars.append(Self.bar(at: t, interval: .minute15))
            t = t.addingTimeInterval(900)
        }
        t = Self.day(2026, 12, 27).easternDate(hour: 18, minute: 0)
        while t <= Self.day(2026, 12, 27).easternDate(hour: 23, minute: 0) {
            bars.append(Self.bar(at: t, interval: .minute15))
            t = t.addingTimeInterval(900)
        }

        let now = Self.day(2026, 12, 27).easternDate(hour: 23, minute: 0)
        let days = WorkspaceDayNames(language: language)
        let chart = LockChart(
            bars: bars, lastPrice: 185.1, now: now, width: 1_200, height: 500,
            schedule: Self.ibkr,
            blockName: { block, short in days.chartBlock(block, short: short, referenceYear: 2026) }
        )
        let labels = chart.hours.map(\.text).filter { !$0.isEmpty }
        let expectedWk = language == .simplifiedChinese ? "12\(Self.zhMonth)26\(Self.enDash)27\(Self.zhDay)" : "Dec 26\(Self.enDash)27"
        let expectedMon = language == .simplifiedChinese ? "12\(Self.zhMonth)28\(Self.zhDay)" : "Dec 28"
        #expect(labels.contains(expectedWk), "[\(language)] LockChart must show \(expectedWk) at Fri 8 PM; got \(labels)")
        #expect(labels.contains(expectedMon), "[\(language)] LockChart must show \(expectedMon) at Sun 9 PM; got \(labels)")
    }

    // MARK: - 2. Alert Preview (dayLabels + Saturday dot tooltip)

    @Test("AlertWindowViewModel dayLabels names weekend Dec 26-27 (and zh-Hans 12M26-27D) and dot tooltip uses Sat Dec 26, not Mon Dec 28", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ])
    func alertPreviewWeekendDayLabelsAndTooltip(language: AppLanguageChoice) async throws {
        // Saturday Dec 26, 2026 12:00 PM ET; disconnect before seeding custom Dec 22-26 history so SimulatedBroker does not replace it with Dec 1-4.
        let satNoon = Self.day(2026, 12, 26).easternDate(hour: 12, minute: 0)
        let clock = TestClock(now: satNoon)
        let broker = SimulatedBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        try await store.setLanguage(language)

        let nvda = try #require(store.equityOrIndexContract(forSymbol: "NVDA") ?? CanonicalMarket.contract(for: "NVDA"))
        // Build 5m bars from Tue Dec 22 through Sat Dec 26 noon with a price spike above 200 on Sat Dec 26 10:00 AM.
        var fiveMin: [Bar] = []
        var cursor = Self.day(2026, 12, 22).easternDate(hour: 9, minute: 30)
        while cursor <= satNoon {
            if Self.ibkr.session(at: cursor) != .closed {
                let wall = EasternWallTime(date: cursor)
                let isSatSpike = wall.calendarDate == Self.day(2026, 12, 26) && wall.minuteOfDay >= 600
                let px = isSatSpike ? 205.0 : 184.0
                fiveMin.append(Self.bar(at: cursor, interval: .minute5, price: px))
            }
            cursor = cursor.addingTimeInterval(300)
        }
        let oneMin = [Self.bar(at: satNoon, interval: .minute1, price: 205.0)]
        let daily = [
            Self.bar(at: Self.day(2026, 12, 22).easternDate(hour: 9, minute: 30), interval: .day1, price: 184.0),
            Self.bar(at: Self.day(2026, 12, 23).easternDate(hour: 9, minute: 30), interval: .day1, price: 184.0),
            Self.bar(at: Self.day(2026, 12, 24).easternDate(hour: 9, minute: 30), interval: .day1, price: 184.0)
        ]

        let window = try #require(AlertWindowViewModel(request: .symbol("NVDA"), store: store))
        await window.loadHistory()
        window.close()
        // Pause broker fetches and replace hub bars with the Dec 22-26 Christmas-weekend series.
        await broker.setConnectionUp(false)
        store.market.seriesStore.storeInitialBars(daily, for: MarketBarSeriesKey(contract: nvda, interval: .day1), asOf: satNoon)
        store.market.seriesStore.storeInitialBars(fiveMin, for: MarketBarSeriesKey(contract: nvda, interval: .minute5, extendedHours: true), asOf: satNoon)
        store.market.seriesStore.storeInitialBars(oneMin, for: MarketBarSeriesKey(contract: nvda, interval: .minute1, extendedHours: true), asOf: satNoon)
        store.market.notifyChanged()

        let window2 = try #require(AlertWindowViewModel(request: .symbol("NVDA"), store: store))
        defer { window2.close() }
        await window2.loadHistory()
        window2.chooseHours(.allSessions)
        #expect(window2.chooseKind(.risesAbove))
        window2.typeText("200", in: .value)

        let series = try #require(window2.previewSeries)
        let expectedWeekend = language == .simplifiedChinese
            ? "12\(Self.zhMonth)26\(Self.enDash)27\(Self.zhDay)"
            : "Dec 26\(Self.enDash)27"
        let forbiddenMonday = language == .simplifiedChinese
            ? "12\(Self.zhMonth)28\(Self.zhDay)"
            : "Dec 28"
        let expectedSat = language == .simplifiedChinese
            ? "12\(Self.zhMonth)26\(Self.zhDay)"
            : "Dec 26"

        #expect(series.dayLabels.values.contains(expectedWeekend), "Expected '\(expectedWeekend)' in AlertPreviewSeries.dayLabels, got \(series.dayLabels.values.sorted())")
        #expect(!series.dayLabels.values.contains(forbiddenMonday), "Saturday preview dayLabels must not contain Monday '\(forbiddenMonday)', got \(series.dayLabels.values.sorted())")

        // Alert preview frame itself carries the localized weekend label via AlertPreviewSeries.dayLabels, never Monday.
        let previewFrame = try #require(window2.preview.frame)
        #expect(previewFrame.xTicks.map(\.label).contains(expectedWeekend) || previewFrame.separators.map(\.label).contains(expectedWeekend),
                "Preview frame must carry '\(expectedWeekend)', got xTicks=\(previewFrame.xTicks.map(\.label)) seps=\(previewFrame.separators.map(\.label))")
        #expect(!previewFrame.xTicks.map(\.label).contains(forbiddenMonday))

        // Dot tooltip for Saturday crossing must name Saturday Dec 26, NEVER Monday Dec 28!
        let satMark = try #require(series.marks.first, "Expected at least one crossing on Saturday")
        #expect(satMark.tooltip.contains(expectedSat), "Saturday alert dot tooltip must say '\(expectedSat)', got '\(satMark.tooltip)'")
        #expect(!satMark.tooltip.contains(forbiddenMonday), "Saturday alert dot tooltip must not say Monday '\(forbiddenMonday)', got '\(satMark.tooltip)'")

        await store.shutdown()
    }

    // MARK: - 3. Peek Stage (1D and 5D in English and Chinese)

    @Test("Peek 1D and 5D intraday stages label weekend Dec 26-27 / Dec 26 (and Chinese) instead of Monday", arguments: [
        AppLanguageChoice.english, .simplifiedChinese
    ])
    func peekIntradayStagesWeekendLabels(language: AppLanguageChoice) throws {
        var bars5d: [Bar] = []
        var cursor = Self.day(2026, 12, 22).easternDate(hour: 9, minute: 30)
        let end = Self.day(2026, 12, 26).easternDate(hour: 16, minute: 0)
        while cursor <= end {
            if Self.ibkr.session(at: cursor) != .closed {
                bars5d.append(Self.bar(at: cursor, interval: .hour1))
            }
            cursor = cursor.addingTimeInterval(3_600)
        }
        let raw5d = PeekStageBuilder.buildPriceStage(
            bars: bars5d,
            range: .fiveDays,
            mode: .line,
            interval: .hour1,
            levels: [],
            currentTradeDate: Self.day(2026, 12, 28),
            schedule: Self.ibkr
        )
        let wording = PeekWording(localizer: Localizer(language: language == .simplifiedChinese ? .simplifiedChinese : .english), now: end)
        let localized5d = wording.stage(raw5d)
        let xLabels5d = localized5d.xLabels.map(\.label)

        let expectedFull = language == .simplifiedChinese ? "12\(Self.zhMonth)26\(Self.enDash)27\(Self.zhDay)" : "Dec 26\(Self.enDash)27"
        let expectedShort = language == .simplifiedChinese ? "12\(Self.zhMonth)26\(Self.zhDay)" : "Dec 26"
        #expect(xLabels5d.contains(expectedFull) || xLabels5d.contains(expectedShort), "Peek 5D must label weekend (\(expectedFull) or \(expectedShort)), got \(xLabels5d)")
        #expect(!xLabels5d.contains("Today") && !xLabels5d.contains("\u{4ECA}\u{5929}") && !xLabels5d.contains("\u{4ECA}\u{65E5}") && !xLabels5d.contains("Mon"),
                "Peek 5D on Saturday must not label weekend as Today/Mon; got \(xLabels5d)")

        // 1D stage spanning Thu Dec 24 morning -> Fri 8 PM -> Sat -> Sun 9 PM -> Mon
        var bars1d: [Bar] = []
        var t1 = Self.day(2026, 12, 24).easternDate(hour: 7, minute: 0)
        while t1 <= Self.day(2026, 12, 28).easternDate(hour: 12, minute: 0) {
            if Self.ibkr.session(at: t1) != .closed {
                bars1d.append(Self.bar(at: t1, interval: .hour1))
            }
            t1 = t1.addingTimeInterval(3_600)
        }
        let raw1d = PeekStageBuilder.buildPriceStage(
            bars: bars1d,
            range: .oneDay,
            mode: .line,
            interval: .hour1,
            levels: [],
            currentTradeDate: Self.day(2026, 12, 28),
            schedule: Self.ibkr
        )
        let localized1d = wording.stage(raw1d)
        let xLabels1d = localized1d.xLabels.map(\.label)
        #expect(xLabels1d.contains(expectedFull) || xLabels1d.contains(expectedShort), "Peek 1D must label weekend (\(expectedFull) or \(expectedShort)), got \(xLabels1d)")
    }

    // MARK: - 4. Trade Replay on a weekend (Simulated market: Fri Dec 4 8 PM - Sun Dec 6 9 PM -> Dec 5-6)

    @Test("Replaying a weekend day on Trade shows weekend dates Dec 5-6 and Saturday readout Sat, Dec 5")
    func tradeReplayWeekendDates() async throws {
        // Advance SimulatedBroker from Fri Dec 4 7:50 PM into Saturday Dec 5 afternoon (as CandlesInTheHubTests does).
        let friday = TradeDate.canonicalMockToday
        let clock = TestClock(now: friday.easternDate(hour: 19, minute: 50))
        let broker = SimulatedBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        for _ in 0..<68 {
            clock.advance(by: .seconds(900))
            await broker.stepTick()
        }
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        await store.selectSymbol("NVDA")
        await store.loadFacts(for: nvda)

        // Replay Saturday Dec 5, 2026 11:00 AM ET (simulated weekend of Mon Dec 7 trade date).
        let sat11am = Self.day(2026, 12, 5).easternDate(hour: 11, minute: 0)
        #expect(store.enterReplay(at: sat11am))
        store.selectTradeChartRange(.fiveDays)
        store.selectTradeChartInterval("30m")
        store.setTradeChartExtendedHours(true)
        store.setTradeChartVisible(ChartBox(x: 0, y: 0, width: 1_100, height: 380))
        _ = await store.tradeChartViewModel(box: ChartBox(x: 0, y: 0, width: 1_100, height: 380))
        await store.market.settled()

        let vm = await store.tradeChartViewModel(box: ChartBox(x: 0, y: 0, width: 1_100, height: 380))
        #expect(!vm.bars.isEmpty, "Replayed weekend chart must have bars")
        let sepLabels = vm.frame.separators.map(\.label)
        let tickLabels = vm.frame.xTicks.map(\.label)
        #expect(sepLabels.contains("Dec 5\(Self.enDash)6") || tickLabels.contains("Dec 5\(Self.enDash)6"),
                "Weekend replay must label weekend Dec 5-6; seps=\(sepLabels) ticks=\(tickLabels)")
        #expect(!sepLabels.contains("Dec 7") && !tickLabels.contains("Dec 7"),
                "Saturday Dec 5 replay must not label weekend as Monday Dec 7; seps=\(sepLabels) ticks=\(tickLabels)")
        #expect(vm.readout.timeLabel.contains("Sat, Dec 5"), "Readout must show Saturday calendar date, got '\(vm.readout.timeLabel)'")

        await store.shutdown()
    }

    // MARK: - 5. Charts Grid Tiles on a simulated weekend (NVDA weekend vs no-weekend)

    @Test("ChartsGridViewModel tiles show weekend Dec 5-6 for NVDA on Saturday Dec 5")
    func chartsGridWeekendAndNonWeekendTiles() async throws {
        let friday = TradeDate.canonicalMockToday
        let clock = TestClock(now: friday.easternDate(hour: 19, minute: 50))
        let broker = SimulatedBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        for _ in 0..<68 {
            clock.advance(by: .seconds(900))
            await broker.stepTick()
        }
        await store.navigate(to: .charts)
        store.selectChartsGridSet(id: "semis")
        store.setTradeChartExtendedHours(true)
        store.setChartsToolbarInterval(.hour1)
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        await store.loadFacts(for: nvda)
        let initialGrid = await store.chartsGridViewModel(box: ChartBox(x: 0, y: 0, width: 1_100, height: 700))
        store.setChartsTilesVisible(initialGrid.tiles, setId: initialGrid.activeSetId)
        await store.market.settled()

        let grid = await store.chartsGridViewModel(box: ChartBox(x: 0, y: 0, width: 1_100, height: 700))
        let nvdaTile = try #require(grid.tiles.first { $0.symbol == "NVDA" })
        let allLabels = nvdaTile.frame.separators.map(\.label) + nvdaTile.frame.xTicks.map(\.label)
        #expect(allLabels.contains("Dec 5\(Self.enDash)6") || allLabels.contains("Dec 5"),
                "NVDA Charts tile on Saturday Dec 5 must show Dec 5-6 / Dec 5; got \(allLabels) bars=\(nvdaTile.bars.count)")
        #expect(!allLabels.contains("Dec 7"), "NVDA Charts tile on Saturday Dec 5 must not show Monday Dec 7; got \(allLabels)")

        await store.shutdown()
    }
}
