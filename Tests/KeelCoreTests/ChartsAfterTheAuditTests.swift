import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage

/// `PLAN.md` A91: a price stands in the candle whose time holds it, the timeline explains itself, a set in its own window has candles.
@Suite("A91: charts after the audit")
@MainActor
struct ChartsAfterTheAuditTests {
    // MARK: - The Last Candle

    private static func at(_ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        TradeDate(year: 2026, month: 12, day: day).easternDate(minuteOfDay: hour * 60 + minute).addingTimeInterval(Double(second))
    }

    private func bar(_ start: Date, _ interval: BarInterval = .minute5) -> Bar {
        Bar(timestamp: start, open: 192.17, high: 192.5, low: 192, close: 192.3, volume: 10, interval: interval)
    }

    private func state(
        _ last: Date, _ interval: BarInterval = .minute5, extended: Bool = true, trade: Date?, now: Date
    ) -> LastCandle {
        LastCandle(last: bar(last, interval), interval: interval, extendedHours: extended, trade: trade, now: now, schedule: .usEquities)
    }

    @Test("A price goes into the candle whose time holds it, and into no other")
    func priceInItsCandle() {
        // Tuesday, December 22, 2026.
        let inside = state(Self.at(22, 10, 40), trade: Self.at(22, 10, 44), now: Self.at(22, 10, 44, 1))
        #expect(inside.holdsPrice && !inside.isBehind && !inside.isOfEarlierDay)

        // The next candle has begun and is a few seconds away: nothing is stretched, and nothing is said.
        let next = state(Self.at(22, 10, 40), trade: Self.at(22, 10, 45, 2), now: Self.at(22, 10, 45, 3))
        #expect(!next.holdsPrice && !next.isBehind)

        let missing = state(Self.at(22, 10, 40), trade: Self.at(22, 10, 52), now: Self.at(22, 10, 52))
        #expect(!missing.holdsPrice && missing.isBehind)

        // The candle of 7:55 PM of the evening before took the price of 10:30 AM (`REH-P18`).
        let yesterday = state(Self.at(21, 19, 55), trade: Self.at(22, 10, 30), now: Self.at(22, 10, 30))
        #expect(!yesterday.holdsPrice && yesterday.isBehind && yesterday.isOfEarlierDay)
    }

    @Test("Nothing is missing where nothing was traded: a weekend, an evening, a stock without a trade today")
    func nothingIsMissing() {
        let saturday = state(Self.at(18, 19, 55), trade: Self.at(18, 19, 59), now: Self.at(19, 12, 0))
        #expect(saturday.holdsPrice && !saturday.isBehind && !saturday.isOfEarlierDay)

        let quiet = state(Self.at(21, 15, 0), trade: Self.at(21, 15, 3), now: Self.at(22, 11, 0))
        #expect(quiet.holdsPrice && !quiet.isBehind, "its last trade is in its last candle")
        #expect(quiet.isOfEarlierDay, "but a candle of yesterday is not the latest")

        // Regular hours only: a price of the evening has no candle there.
        let evening = state(Self.at(22, 15, 55), extended: false, trade: Self.at(22, 17, 0), now: Self.at(22, 17, 0))
        #expect(!evening.holdsPrice && !evening.isBehind)
    }

    @Test("A price whose time is not known goes only into the candle of now, and nothing is said to be missing")
    func timeNotKnown() {
        let current = state(Self.at(22, 10, 40), trade: nil, now: Self.at(22, 10, 44))
        #expect(current.holdsPrice && !current.isBehind)
        // A stock that was not traded for half an hour looks the same as one whose candles have not come.
        let older = state(Self.at(22, 10, 10), trade: nil, now: Self.at(22, 10, 44))
        #expect(!older.holdsPrice && !older.isBehind)
        #expect(state(Self.at(21, 19, 55), trade: nil, now: Self.at(22, 10, 30)).isOfEarlierDay)
    }

    @Test("The small curves keep the close of the last bar, too: a price of a later time is a point of its own")
    func smallCurves() {
        let bars = [bar(Self.at(22, 10, 35)), bar(Self.at(22, 10, 40))]
        func curve(_ trade: Date) -> [Double] {
            BarStatistics.sparkline(bars: bars, count: 4, quote: Quote(symbol: "TSM", last: 194, lastTradeTimestamp: trade))
        }
        #expect(BarStatistics.sparkline(bars: bars, count: 3) == [192.17, 192.3, 192.3])
        #expect(curve(Self.at(22, 11, 10)) == [192.17, 192.3, 192.3, 194])
        #expect(curve(Self.at(22, 10, 44)).last == 194)
        #expect(curve(Self.at(22, 10, 44)).dropLast().max() ?? 0 < 193.5)
    }

    @Test("Candles of a day hold the prices of its regular session")
    func dailyCandles() {
        let open = Self.at(22, 9, 30)
        #expect(state(open, .day1, trade: Self.at(22, 11, 0), now: Self.at(22, 11, 0)).holdsPrice)
        let early = state(Self.at(21, 9, 30), .day1, trade: Self.at(22, 8, 0), now: Self.at(22, 8, 0))
        #expect(!early.holdsPrice && !early.isBehind, "before the open there is no candle of today")
        let late = state(Self.at(21, 9, 30), .day1, trade: Self.at(22, 11, 0), now: Self.at(22, 11, 0))
        #expect(!late.holdsPrice && late.isBehind)
        #expect(state(Self.at(21, 9, 30), .week1, trade: Self.at(22, 11, 0), now: Self.at(22, 11, 0)).holdsPrice, "the same week")
    }

    // MARK: - The Timeline

    private final class Day: ReplayDataSource {
        var events: [ReplayTimelineEvent] = []
        var pnl: (Int) -> Double? = { _ in nil }
        var replaySchedule: SessionSchedule { .usEquities }
        func replayAccount(at moment: ReplayMoment) -> ReplayAccountPoint? { nil }
        func replayPositions(at moment: ReplayMoment) -> [Position]? { nil }
        func replayQuote(symbol: String, at moment: ReplayMoment) -> Quote? { nil }
        func replayDayPnLCurve(on tradeDate: TradeDate, minutes: [Int]) -> [Double?] { minutes.map(pnl) }
        func replayEvents(on tradeDate: TradeDate) -> [ReplayTimelineEvent] { events }
        func replayTradeCount(on tradeDate: TradeDate) -> Int { 0 }

        func add(_ kind: ReplayTimelineEventKind, minute: Int, day: Int = 0) {
            events.append(ReplayTimelineEvent(
                dayOffset: day, minuteET: minute, timestamp: ChartsAfterTheAuditTests.at(22 + day, 0, minute), kind: kind,
                symbol: "NVDA", text: "\(kind.rawValue) \(minute)", referenceId: "\(kind.rawValue)-\(events.count)"
            ))
        }
    }

    private func timeline(_ day: Day, now: Date, width: Double = 480) -> (ReplayEngine, ReplayTimelineViewModel) {
        let engine = ReplayEngine(now: now)
        engine.source = day
        return (engine, engine.timelineViewModel(trackWidth: width, trackHeight: 28))
    }

    @Test("Marks of the same minutes are one, each stands at its time and none after now")
    func marksOfTheTimeline() {
        let day = Day()
        // Forty orders between 10:15 and 10:54 AM.
        for minute in 615..<655 { day.add(.order, minute: minute) }
        day.add(.fill, minute: 640)
        day.add(.news, minute: 120)
        let (_, model) = timeline(day, now: Self.at(22, 10, 54))
        let marks = model.marks(trackWidth: 480)
        #expect(marks.flatMap(\.pins).count == 42)
        #expect(marks.count <= 4)
        let now = model.futureRegionStartX ?? 0
        #expect(marks.allSatisfy { $0.x <= now })
        for (left, right) in zip(marks, marks.dropFirst()) { #expect(right.x - left.x >= 9) }
        for mark in marks {
            #expect(mark.pins.allSatisfy { abs($0.trueX - mark.x) <= 9 }, "a mark stands at the time of what it tells")
        }
        #expect(marks.first?.kind == .news)
        #expect(marks.contains { $0.kind == .fill }, "a trade comes before orders")
    }

    @Test("A click on a joined mark takes its events one after the other")
    func walkThroughAMark() throws {
        let day = Day()
        for minute in [600, 601, 602] { day.add(.order, minute: minute) }
        let mark = try #require(timeline(day, now: Self.at(22, 12, 0)).1.marks(trackWidth: 480).first)
        #expect(mark.pins.count == 3)
        #expect(mark.pin(after: nil) == mark.pins[0])
        #expect(mark.pin(after: mark.pins[0].event.id) == mark.pins[1])
        #expect(mark.pin(after: mark.pins[2].event.id) == mark.pins[0])
    }

    @Test("At the pointer the timeline says the time, the session, the day P&L of that minute, and the highest and the lowest of the day")
    func wordsAtThePointer() {
        let day = Day()
        day.pnl = { $0 < 0 ? nil : Double($0 == 727 ? 7_294.5 : ($0 == 2 ? -550.1 : Double($0))) }
        let (engine, model) = timeline(day, now: Self.at(22, 13, 0))
        #expect(engine.trackText(atMinute: 691, in: model, localizer: .english)
            == "11:31 AM ET, Regular, Day P&L +691.00. Highest of the day +7,294.50 at 12:07 PM, lowest \u{2212}550.10 at 12:02 AM.")
        #expect(engine.trackText(atMinute: 800, in: model, localizer: .english) == "1:20 PM ET, Regular", "nothing about the time after now")
        let chinese = engine.trackText(atMinute: 691, in: model, localizer: Localizer(language: .simplifiedChinese))
        #expect(chinese.hasPrefix("\u{7F8E}\u{4E1C} 11:31 AM\u{FF0C}"), "ET, as the marks beside it say it: \(chinese)")
        #expect(chinese.contains("+691.00") && chinese.contains("+7,294.50") && !chinese.contains("Highest"))

        day.pnl = { _ in nil }
        #expect(engine.trackText(atMinute: 691, in: model, localizer: .english) == "11:31 AM ET, Regular", "nothing invented")
    }

    // MARK: - A Set in a Window of Its Own

    @Test("A set in its own window has candles with up to four symbols and room for a cell, lines otherwise")
    func candlesInAWindow() async throws {
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: rootURL) }
        try await store.start()
        #expect(await store.popOutChartsSet(id: "semis"))
        #expect(await store.popOutChartsSet(id: "mine"))

        func tiles(_ setId: String) async throws -> [ChartsGridTileViewModel] {
            try #require(await store.chartsGridViewModel().poppedOutWindows.first { $0.setId == setId }).tiles
        }
        let four = try await tiles("semis")
        #expect(four.count == 4)
        #expect(four.allSatisfy { $0.renderMode == .detailedCandles && $0.cell.width >= 300 && $0.cell.height >= 190 })
        #expect(try await tiles("mine").allSatisfy { $0.renderMode == .miniSparkline })
        let nvda = try #require(four.first { $0.symbol == "NVDA" })
        #expect(!store.chartTileContext(for: nvda).lines.isEmpty, "the average, the orders and the alerts")

        store.moveChartsPopOutWindow(setId: "semis", x: 0, y: 0, width: 560, height: 420)
        #expect(try await tiles("semis").allSatisfy { $0.renderMode == .miniSparkline }, "no room for four")
        store.moveChartsPopOutWindow(setId: "semis", x: 0, y: 0, width: 900, height: 700)
        #expect(try await tiles("semis").allSatisfy { $0.renderMode == .detailedCandles })
        await store.shutdown()
    }

    @Test("Candles that came for a tile stand in the preview until its own answer is there")
    func sharedCandles() async throws {
        let hub = SeriesStore()
        let contract = OtherMarketBroker.contract(for: "ZZTA")
        let tile = MarketBarSeriesKey(contract: contract, interval: .minute5, extendedHours: true)
        let preview = MarketBarSeriesKey(contract: contract, interval: .minute5, extendedHours: true, isLive: true)
        #expect(tile != preview)
        hub.setNeededKeys([tile, preview])
        hub.storeInitialBars([bar(Self.at(22, 10, 40))], for: tile, asOf: Self.at(22, 10, 44))
        #expect(hub.barsBeforeTheAnswer(for: preview).count == 1)
        #expect(hub.answerOfTheOther(preview)?.count == 1)
        #expect(hub.barsBeforeTheAnswer(for: tile).isEmpty && hub.answerOfTheOther(tile) == nil, "it has its answer")

        // The small charts of Portfolio and of the strip too, once the preview was there first.
        try await OtherMarketChartsAndReplayTests.withStore { market in
            let store = market.store, contract = OtherMarketBroker.contract(for: "ZZTA")
            let key = MarketBarSeriesKey(contract: contract, interval: .minute5, extendedHours: true, isLive: true)
            let own = MarketBarSeriesKey(contract: contract, interval: .minute5, extendedHours: true)
            store.market.setNeeds([.bars(key, count: 320)], for: .peek)
            await store.market.settled()
            #expect(store.market.bars(key).isReady)
            #expect(store.market.bars(own).isWaiting)
            #expect(!store.smallChart(for: contract, count: 202, extendedHours: true).isEmpty)
        }
    }

    // MARK: - The Lock Screen

    @Test("The lock screen asks again for candles that were taken back without an answer, within seconds and not after a minute")
    func lockAsksAgain() async throws {
        let clock = TestClock()
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: rootURL) }
        try await store.start()
        let lock = LockScreenViewModel(store: store)
        #expect(await store.lockWorkspace())
        await lock.tick()
        await store.market.settled()
        await lock.tick()
        #expect(!lock.chart(width: 800, height: 400).candles.isEmpty)
        let key = try #require(store.market.barLeasesByKey.keys.first { $0.contract.symbol == lock.symbol })
        let other = MarketBarSeriesKey(contract: key.contract, interval: .day1, extendedHours: false)
        #expect(store.market.seriesStore.forgetBars(ofContract: key.contract.id, except: other).contains(key))
        #expect(store.market.isWaitingForNothing(key))
        await lock.tick()
        for _ in 0..<3 where store.market.bars(key).isWaiting {
            clock.advance(by: .seconds(3))
            await lock.tick()
            await store.market.settled()
        }
        #expect(store.market.bars(key).isReady && !lock.chart(width: 800, height: 400).candles.isEmpty)
        await store.shutdown()
    }

    @Test("On the lock screen a price of a later time closes no candle, but has its line")
    func lockPrice() throws {
        let bars = (0..<20).map { bar(Self.at(21, 15, $0)) }
        let own = LockChart(bars: bars, lastPrice: 194, now: Self.at(21, 15, 20), width: 800, height: 400)
        let later = LockChart(bars: bars, lastPrice: 194, closesLastCandle: false, now: Self.at(21, 15, 20), width: 800, height: 400)
        #expect(own.candles.last != later.candles.last)
        #expect(own.candles.dropLast() == later.candles.dropLast())
        #expect(later.lastPrice != nil)
    }

    // MARK: - Decimals

    @Test("A share under a dollar has four decimals on the chart and alerts in its own steps; NVDA stays as it was")
    func decimalsOfTheSymbol() async throws {
        let (store, rootURL) = try await KeelStore.makeInMemoryTestStore(clock: TestClock())
        defer { try? FileManager.default.removeItem(at: rootURL) }
        try await store.start()
        #expect(store.chartDecimals(forSymbol: "NVDA") == 2)
        #expect(store.instantAlertStep(forSymbol: "NVDA", at: 184.35) == 0.05)
        #expect(store.chartPriceStep(forSymbol: "NVDA") == 0.01)
        await store.shutdown()

        try await OtherMarketChartsAndReplayTests.withStore { market in
            let store = market.store
            store.setTradeChartVisible(OtherMarketChartsAndReplayTests.box)
            await store.market.settled()
            #expect(store.chartDecimals(forSymbol: "ZZTA") == 2)
            await market.broker.emitQuote(for: OtherMarketBroker.contract(for: "ZZTA"), lastPrice: 0.4567)
            await store.flushBrokerEvents()
            #expect(store.chartDecimals(forSymbol: "ZZTA") == 4)
            #expect(store.instantAlertStep(forSymbol: "ZZTA", at: 0.4571) == 0.0001)
            #expect(store.instantAlertStep(forSymbol: "ZZTA", at: 1.02) == 0.05, "also for a share whose step is a part of a cent")
            let chart = await store.tradeChartViewModel(box: OtherMarketChartsAndReplayTests.box)
            #expect(chart.frame.decimals == 4)
        }
    }
}
