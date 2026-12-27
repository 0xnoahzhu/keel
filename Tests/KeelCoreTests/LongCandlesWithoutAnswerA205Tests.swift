import Foundation
import Testing
@testable import KeelDomain
import KeelSimulate
import KeelTestSupport
@testable import KeelStorage
@testable import KeelCore

/// A205: while IBKR's history is silent, a chart of weeks or months ended with the last whole one, and the chart of days beside it went on
/// for weeks. The days that Keel has make the rest.
@Suite("A205: weeks and months while the history is silent")
@MainActor
struct LongCandlesWithoutAnswerA205Tests {
    private static let schedule = SessionSchedule.usEquities
    /// Monday, November 2 to Wednesday, December 23; Thanksgiving is not among them.
    private static let days = MadeHistory.tradingDays(from: MadeHistory.date(11, 2), count: 37)
    private let contract = OtherMarketBroker.contract(for: "ZZTA")

    private static func day(_ bar: Bar) -> TradeDate { TradeDate(easternCalendarDateOf: bar.timestamp) }

    /// What the broker would say: one candle of these days, dated on the last of them.
    private static func whole(_ parts: [Bar], _ interval: BarInterval) -> Bar {
        Bar(
            timestamp: parts.last!.timestamp, open: parts[0].open, high: parts.map(\.high).max()!, low: parts.map(\.low).min()!,
            close: parts.last!.close, volume: parts.reduce(0) { $0 + $1.volume }, interval: interval
        )
    }

    private static func months(_ daily: [Bar]) -> [Bar] {
        Dictionary(grouping: daily) { day($0).month }.sorted { $0.key < $1.key }.map { whole($0.value, .month1) }
    }

    private static func isSame(_ one: Bar?, _ other: Bar) -> Bool {
        guard let one else { return false }
        return one.timestamp == other.timestamp && one.open == other.open && one.high == other.high && one.low == other.low
            && one.close == other.close && one.volume == other.volume && one.interval == other.interval
    }

    // MARK: - Putting them together

    @Test("The month that runs, from its first trading day")
    func month() throws {
        let daily = MadeHistory.daily(Self.days)
        let all = Self.months(daily)
        let made = KeptCandles.periods(after: all[0], of: .month1, from: daily, schedule: Self.schedule)
        #expect(made.count == 1)
        #expect(Self.isSame(made.first, all[1]))
        #expect(made.first.map(Self.day) == MadeHistory.date(12, 23))
    }

    @Test("Weeks: a holiday on Thursday, and whichever day names the kept candle", arguments: [MadeHistory.date(11, 16), MadeHistory.date(11, 20)])
    func weeks(named: TradeDate) throws {
        let daily = MadeHistory.daily(Self.days)
        let kept = MadeHistory.bar(named.easternDate(hour: 0, minute: 0, second: 0), .week1, session: nil, factor: 1)
        let made = KeptCandles.periods(after: kept, of: .week1, from: daily, schedule: Self.schedule)
        #expect(made.map(Self.day) == [
            MadeHistory.date(11, 27), MadeHistory.date(12, 4), MadeHistory.date(12, 11), MadeHistory.date(12, 18), MadeHistory.date(12, 23)
        ])
        let thanksgiving = daily.filter { (MadeHistory.date(11, 23)...MadeHistory.date(11, 27)).contains(Self.day($0)) }
        #expect(thanksgiving.count == 4)
        #expect(Self.isSame(made.first, Self.whole(thanksgiving, .week1)))
    }

    @Test("Over the turn of a year, with a first day that is a holiday")
    func newYear() throws {
        let days = MadeHistory.tradingDays(from: MadeHistory.date(12, 28), count: 8)
        let kept = MadeHistory.bar(MadeHistory.date(12, 31).easternDate(hour: 0, minute: 0, second: 0), .month1, session: nil, factor: 1)
        let made = KeptCandles.periods(after: kept, of: .month1, from: MadeHistory.daily(days), schedule: Self.schedule)
        #expect(made.count == 1)
        #expect(made.first?.open == MadeHistory.daily([MadeHistory.date(1, 4, 2027)])[0].open)
    }

    @Test("Without its first day there is no candle: it would leave trades out")
    func lacksItsFirstDay() {
        let daily = MadeHistory.daily(Self.days)
        let november = Self.months(daily)[0]
        let late = daily.filter { Self.day($0) >= MadeHistory.date(12, 2) }
        #expect(KeptCandles.periods(after: november, of: .month1, from: late, schedule: Self.schedule).isEmpty)
        #expect(KeptCandles.periods(after: november, of: .month1, from: [], schedule: Self.schedule).isEmpty)
        #expect(KeptCandles.periods(after: november, of: .day1, from: daily, schedule: Self.schedule).isEmpty)
        let until = daily.filter { Self.day($0) <= MadeHistory.date(11, 30) }
        #expect(KeptCandles.periods(after: november, of: .month1, from: until, schedule: Self.schedule).isEmpty)
    }

    // MARK: - In the hub

    private func key(_ interval: BarInterval, live: Bool = true) -> MarketBarSeriesKey {
        MarketBarSeriesKey(contract: contract, interval: interval, isLive: live)
    }

    /// Wednesday, December 23, 11:02 AM. The day that runs is in the answers and is not kept.
    private func run(_ body: @MainActor (OtherMarketBroker, () async throws -> MarketHub, [Bar]) async throws -> Void) async throws {
        let clock = TestClock(now: MadeHistory.date(12, 23).easternDate(hour: 11, minute: 2, second: 0))
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a205-hub")
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = try DiskStore(rootDirectory: folder)
        let broker = OtherMarketBroker(clock: clock)
        let daily = MadeHistory.daily(Self.days)
        await broker.setHistory(daily, for: "ZZTA", interval: .day1)
        await broker.setHistory(Self.months(daily), for: "ZZTA", interval: .month1)
        var ends: [() async -> Void] = []
        var last: (MarketHub, CandleStore)?
        /// A Keel that is started again on the same folder.
        func start() async throws -> MarketHub {
            if let (hub, candles) = last {
                await hub.settled()
                await hub.stop()
                await candles.close()
                await broker.disconnect()
            }
            let candles = CandleStore(diskStore: disk, source: .ibkr, clock: clock)
            let hub = MarketHub(broker: broker, clock: clock, diskStore: disk, candles: candles)
            try await broker.connect()
            await hub.start()
            _ = await broker.takeBarQuestions()
            last = (hub, candles)
            return hub
        }
        ends.append {
            if let (hub, candles) = last {
                await hub.stop()
                await candles.close()
                await broker.disconnect()
            }
        }
        do { try await body(broker, start, daily) } catch {
            for end in ends { await end() }
            throw error
        }
        for end in ends { await end() }
    }

    private func ask(_ hub: MarketHub, _ interval: BarInterval, count: Int, for surface: MarketSurface = .tradeChart) async {
        hub.setNeeds([.bars(key(interval), count: count)], for: surface)
        await hub.settled()
    }

    private static let silence = BrokerError.gatewayError(code: 0, message: "IB Gateway did not answer in time.")

    @Test("The month that runs stands there from the kept days, asks nothing more, and gives way to the answer")
    func silentMonth() async throws {
        try await run { broker, start, daily in
            var hub = try await start()
            await ask(hub, .day1, count: 250)
            await ask(hub, .month1, count: 240)
            #expect(hub.bars(key(.month1)).value?.count == 2)

            hub = try await start()
            await broker.setRefusal(Self.silence, for: .bars)
            await ask(hub, .month1, count: 240)
            #expect(hub.isHistorySilent)
            #expect(hub.bars(key(.month1)) == .waiting)
            let shown = hub.keptBars(key(.month1))
            #expect(shown.count == 2)
            // The day that runs is not kept: the candle ends with the day before, and says so by its date.
            let until = daily.filter { Self.day($0) < MadeHistory.date(12, 23) }
            #expect(Self.isSame(shown.last, Self.months(until)[1]))
            #expect(hub.endsWithDays(key(.month1)))
            #expect(await broker.takeBarQuestions().count == 1, "The days come from the disk.")
            // Quarters and years are put together from the months.
            let quarter = try #require(BarFolding.fold(shown, into: .quarter1).last)
            #expect(quarter.high == until.map(\.high).max() && quarter.low == until.map(\.low).min() && quarter.close == until.last?.close)

            await broker.setRefusal(nil, for: .bars)
            for state in [BrokerFarmConnectivity.broken, .connected] {
                hub.handle(.gatewayInfoUpdated(GatewayInfoSnapshot(farms: [BrokerDataFarmStatus(name: "ushmds", connectivity: state)])))
            }
            await hub.settled()
            let bars = try #require(hub.bars(key(.month1)).value)
            #expect(bars.count == 2)
            #expect(Self.isSame(bars.last, Self.months(daily)[1]))
            #expect(!hub.endsWithDays(key(.month1)))
        }
    }

    @Test("A chart of days that has the day that runs gives it to the month as well")
    func withToday() async throws {
        try await run { broker, start, daily in
            var hub = try await start()
            await ask(hub, .month1, count: 240)
            hub = try await start()
            await ask(hub, .day1, count: 250, for: .peek)
            await broker.setRefusal(Self.silence, for: .bars)
            await ask(hub, .month1, count: 240)
            #expect(Self.isSame(hub.keptBars(key(.month1)).last, Self.months(daily)[1]))
        }
    }

    @Test("Without any day the months end where they did")
    func withoutDays() async throws {
        try await run { broker, start, daily in
            var hub = try await start()
            await ask(hub, .month1, count: 240)
            hub = try await start()
            await broker.setRefusal(Self.silence, for: .bars)
            await ask(hub, .month1, count: 240)
            #expect(hub.keptBars(key(.month1)).count == 1)
            #expect(Self.isSame(hub.keptBars(key(.month1)).last, Self.months(daily)[0]))
        }
    }

    // MARK: - The words

    @Test("The line under the chart says until when, and that the last candle is made of days; a quarter names the same day as its month",
          arguments: [BarInterval.month1, .quarter1, .year1])
    func words(interval: BarInterval) async throws {
        try await OtherMarketChartsAndReplayTests.withStore(mode: .silent) { market in
            let store = market.store
            let request = ChartSeriesRequest(contract: contract, interval: interval, extendedHours: false, visibleCount: 100)
            let key = store.chartSeriesKey(request)
            store.market.setNeeds([.bars(key, count: 100)], for: .peek)
            // This broker never answers, so the hub never comes to rest.
            for _ in 0..<20 { await Task.yield() }
            let months = Self.months(MadeHistory.daily(Self.days))
            @MainActor func note() throws -> String {
                let series = store.chartSeries(request, quote: nil)
                #expect(series.lacksEnd)
                return try #require(store.silentHistoryNote(lastBar: series.bars.last, of: series.key))
            }
            #expect(store.market.seriesStore.storeKept(months, madeOfDaysFrom: months[1].timestamp, for: key))
            let made = try note()
            #expect(made.contains("Candles until Wed, Dec 23 (from daily candles)."), "\(made)")
            // Without a candle made of days the line reads as before.
            store.market.seriesStore.storeSilence(Self.silence, for: key)
            #expect(store.market.seriesStore.storeKept([months[0]] + [MadeHistory.bar(
                MadeHistory.date(12, 24).easternDate(hour: 0, minute: 0, second: 0), .month1, session: nil, factor: 1
            )], for: key))
            let sent = try note()
            #expect(sent.contains("Candles until Thu, Dec 24."), "\(sent)")
        }
    }
}
