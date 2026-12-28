import Foundation
import Testing
@testable import KeelDomain
import KeelSimulate
import KeelTestSupport
@testable import KeelStorage
@testable import KeelCore

@Suite("KeelCore A43 — kept candles, and questions for the rest")
@MainActor
struct CandlesInTheHubTests {
    private static let days = MadeHistory.tradingDays(from: MadeHistory.date(11, 2), count: 24)
    private let contract = OtherMarketBroker.contract(for: "ZZTA")

    /// One Mac, whose Keel is started and ended.
    @MainActor
    private final class Rig {
        let clock: TestClock
        let broker: OtherMarketBroker
        let folder: URL
        let disk: DiskStore
        var hub: MarketHub
        var candles: CandleStore

        init(at now: Date) async throws {
            clock = TestClock(now: now)
            broker = OtherMarketBroker(clock: clock)
            folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a43-hub")
            disk = try DiskStore(rootDirectory: folder)
            candles = CandleStore(diskStore: disk, source: .ibkr, clock: clock)
            hub = MarketHub(broker: broker, clock: clock, diskStore: disk, candles: candles)
            try await broker.connect()
            await hub.start()
        }

        func startAgain() async throws {
            // Whoever asks for days itself has its answer before the candles are on the disk.
            await hub.settled()
            await hub.stop()
            await candles.close()
            await broker.disconnect()
            candles = CandleStore(diskStore: disk, source: .ibkr, clock: clock)
            hub = MarketHub(broker: broker, clock: clock, diskStore: disk, candles: candles)
            try await broker.connect()
            await hub.start()
            _ = await broker.takeBarQuestions()
        }

        func end() async {
            await hub.stop()
            await candles.close()
            await broker.disconnect()
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// Thursday, December 3, 11:02 AM, with everything traded until then.
    private static let thursday = MadeHistory.date(12, 3).easternDate(hour: 11, minute: 2, second: 0)

    private func withRig(at now: Date = thursday, _ body: @MainActor (Rig) async throws -> Void) async throws {
        let rig = try await Rig(at: now)
        do { try await body(rig) } catch {
            await rig.end()
            throw error
        }
        await rig.end()
    }

    private func traded(_ rig: Rig, factor: Double = 1) -> [Bar] {
        let today = MadeHistory.schedule.tradeDate(at: rig.clock.now)
        return MadeHistory.minutes(5, of: Self.days.filter { $0 <= today }, until: rig.clock.now, factor: factor)
    }

    @discardableResult
    private func open(_ rig: Rig, _ surface: MarketSurface = .tradeChart, live: Bool = true, count: Int = 600) async -> [Bar] {
        rig.hub.setNeeds([.bars(contract, interval: .minute5, extendedHours: true, live: live, count: count)], for: surface)
        await rig.hub.settled()
        return rig.hub.bars(contract, interval: .minute5, extendedHours: true, live: live).value ?? []
    }

    private func isSame(_ one: [Bar], _ other: [Bar]) -> Bool {
        one.count == other.count && zip(one, other).allSatisfy {
            $0.timestamp == $1.timestamp && $0.open == $1.open && $0.high == $1.high && $0.low == $1.low && $0.close == $1.close
                && $0.volume == $1.volume && $0.session == $1.session
        }
    }

    @Test("A chart seen before stands there before the broker answers, and only its end is asked for")
    func keptFirst() async throws {
        try await withRig { rig in
            await rig.broker.setHistory(traded(rig), for: "ZZTA", interval: .minute5)
            let first = await open(rig)
            #expect(isSame(first, Array(traded(rig).suffix(600))))

            try await rig.startAgain()
            rig.clock.advance(by: .seconds(3_600))
            await rig.broker.setHistory(traded(rig), for: "ZZTA", interval: .minute5)
            async let held = rig.broker.interceptNextBarsCall()
            rig.hub.setNeeds([.bars(contract, interval: .minute5, extendedHours: true, live: true, count: 600)], for: .tradeChart)
            let answer = await held
            let key = MarketBarSeriesKey(contract: contract, interval: .minute5, extendedHours: true, isLive: true)
            let kept = rig.hub.keptBars(key)
            #expect(rig.hub.bars(contract, interval: .minute5, extendedHours: true, live: true) == .waiting)
            #expect(kept.count >= 500)
            #expect(kept.last.map { MadeHistory.schedule.tradeDate(at: $0.timestamp) } == MadeHistory.date(12, 2), "the running day is not kept")
            #expect(await rig.broker.takeBarQuestions() == [BarQuery(durationTradingDays: 2)])

            answer.deliver(traded(rig).filter { MadeHistory.schedule.tradeDate(at: $0.timestamp) >= MadeHistory.date(12, 2) })
            await rig.hub.settled()
            let bars = rig.hub.bars(contract, interval: .minute5, extendedHours: true, live: true).value ?? []
            #expect(isSame(bars, Array(traded(rig).suffix(600))))
            #expect(rig.hub.keptBars(key).isEmpty)
        }
    }

    @Test("G07: who holds a series itself gets the trade dates asked for, and after a restart only their end is a question")
    func daysForAReader() async throws {
        try await withRig { rig in
            await rig.broker.setHistory(traded(rig), for: "ZZTA", interval: .minute5)
            let key = MarketBarSeriesKey(contract: contract, interval: .minute5, extendedHours: true, isLive: true)
            // The half day after Thanksgiving is one of them.
            let days = Set(Self.days.filter { $0 <= MadeHistory.date(12, 3) }.suffix(10))
            let wanted = traded(rig).filter { days.contains(MadeHistory.schedule.tradeDate(at: $0.timestamp)) }
            #expect(isSame(try #require(try await rig.hub.bars(ofDays: 10, key)), wanted))

            try await rig.startAgain()
            #expect(isSame(try #require(try await rig.hub.bars(ofDays: 10, key)), wanted))
            #expect(await rig.broker.takeBarQuestions() == [BarQuery(durationTradingDays: 2)])
        }
    }

    @Test("A215: 30m, 1h and 4h read one series: a change of the interval is no question, and kept candles make the same ones as a fresh answer")
    func hoursOfHalfHours() async throws {
        try await withRig { rig in
            let days = Self.days.filter { $0 <= MadeHistory.date(12, 3) }
            let halves = MadeHistory.minutes(30, of: days, until: rig.clock.now)
            await rig.broker.setHistory(halves, for: "ZZTA", interval: .minute30)
            func request(_ interval: BarInterval) -> ChartSeriesRequest {
                ChartSeriesRequest(contract: contract, interval: interval, extendedHours: true, visibleCount: 40, schedule: MadeHistory.schedule)
            }
            func need(_ interval: BarInterval) -> MarketNeed {
                let asked = request(interval)
                return .bars(contract, interval: asked.askedInterval, extendedHours: true, live: true, count: asked.askedCount(40))
            }
            @MainActor func candles(_ interval: BarInterval) -> [Bar] {
                BarFolding.fold(rig.hub.bars(contract, interval: .minute30, extendedHours: true, live: true).value ?? [], into: interval).suffix(40)
            }

            rig.hub.setNeeds([need(.hour4)], for: .tradeChart)
            await rig.hub.settled()
            let whole = BarFolding.fold(halves, into: .hour4)
            #expect(isSame(candles(.hour4), Array(whole.suffix(40))))
            _ = await rig.broker.takeBarQuestions()
            for interval in [BarInterval.hour1, .hour2, .minute30, .hour3, .hour4] {
                rig.hub.setNeeds([need(interval)], for: .tradeChart)
                await rig.hub.settled()
                #expect(isSame(candles(interval), Array(BarFolding.fold(halves, into: interval).suffix(40))), "\(interval)")
            }
            #expect(await rig.broker.takeBarQuestions().isEmpty)

            try await rig.startAgain()
            rig.hub.setNeeds([need(.hour4)], for: .tradeChart)
            await rig.hub.settled()
            #expect(isSame(candles(.hour4), Array(whole.suffix(40))))
            #expect(await rig.broker.takeBarQuestions() == [BarQuery(durationTradingDays: 2)])
        }
    }

    @Test("After days away the gap is asked for, and the row on the disk is whole again")
    func gapIsAskedFor() async throws {
        try await withRig(at: MadeHistory.date(11, 24).easternDate(hour: 11, minute: 0, second: 0)) { rig in
            await rig.broker.setHistory(traded(rig), for: "ZZTA", interval: .minute5)
            await open(rig)
            try await rig.startAgain()
            rig.clock.advance(by: .seconds(9 * 86_400))
            await rig.broker.setHistory(traded(rig), for: "ZZTA", interval: .minute5)
            let bars = await open(rig, count: 1_200)
            #expect(isSame(bars, Array(traded(rig).suffix(1_200))))
            await rig.candles.close()
            let id = CandleSeriesID(contract: contract, interval: .minute5, extendedHours: true)
            let days = try await rig.candles.days(id, count: 100_000).map(\.tradeDate)
            #expect(days.last == MadeHistory.date(12, 2))
            #expect(days == Self.days.filter { $0 >= days[0] && $0 <= MadeHistory.date(12, 2) })
        }
    }

    @Test("A cent less in one candle replaces that trade date")
    func correction() async throws {
        try await withRig { rig in
            var history = traded(rig)
            await rig.broker.setHistory(history, for: "ZZTA", interval: .minute5)
            await open(rig)
            try await rig.startAgain()
            let index = try #require(history.lastIndex { MadeHistory.schedule.tradeDate(at: $0.timestamp) == MadeHistory.date(12, 2) }) - 20
            let old = history[index]
            history[index] = Bar(
                timestamp: old.timestamp, open: old.open, high: old.high + 0.01, low: old.low, close: old.close, volume: old.volume,
                interval: .minute5, session: old.session
            )
            await rig.broker.setHistory(history, for: "ZZTA", interval: .minute5)
            #expect(isSame(await open(rig), Array(history.suffix(600))))
            #expect(await rig.broker.takeBarQuestions().count == 1)
            let id = CandleSeriesID(contract: contract, interval: .minute5, extendedHours: true)
            let day = try await rig.candles.days(id, count: 1).last
            #expect(day?.bars.first { $0.timestamp == old.timestamp }?.high == history[index].high)
        }
    }

    @Test("After a split nothing of the old prices is left, and all of it is asked for again")
    func split() async throws {
        try await withRig { rig in
            await rig.broker.setHistory(traded(rig), for: "ZZTA", interval: .minute5)
            await rig.broker.setHistory(MadeHistory.daily(Self.days), for: "ZZTA", interval: .day1)
            rig.hub.setNeeds([.bars(contract, interval: .day1, extendedHours: false, live: false, count: 10)], for: .peek)
            await open(rig)
            let daily = CandleSeriesID(contract: contract, interval: .day1, extendedHours: false)
            let kept1 = try await rig.candles.days(daily, count: 1)
            #expect(kept1.isEmpty == false)
            try await rig.startAgain()
            await rig.broker.setHistory(traded(rig, factor: 0.1), for: "ZZTA", interval: .minute5)
            #expect(isSame(await open(rig), Array(traded(rig, factor: 0.1).suffix(600))))
            #expect(await rig.broker.takeBarQuestions().count == 2)
            let kept2 = try await rig.candles.days(daily, count: 1)
            #expect(kept2.isEmpty)
            let id = CandleSeriesID(contract: contract, interval: .minute5, extendedHours: true)
            let kept = try await rig.candles.days(id, count: 10_000).flatMap(\.bars)
            #expect(!kept.isEmpty && kept.allSatisfy { $0.close < 20 })
        }
    }

    @Test("Without the first night hour a trade date is not whole and is not kept")
    func missingEarlyHour() async throws {
        try await withRig { rig in
            await rig.broker.setHistory(traded(rig), for: "ZZTA", interval: .minute5)
            await rig.broker.setMissesEarlyHour(true)
            #expect(await open(rig).count == 600)
            let id = CandleSeriesID(contract: contract, interval: .minute5, extendedHours: true)
            let kept3 = try await rig.candles.days(id, count: 1)
            #expect(kept3.isEmpty)
        }
    }

    @Test("Candles built from single updates are never kept")
    func liveCandlesAreNotKept() async throws {
        try await withRig(at: MadeHistory.date(12, 2).easternDate(hour: 19, minute: 57, second: 0)) { rig in
            await rig.broker.setHistory(traded(rig), for: "ZZTA", interval: .minute5)
            await open(rig)
            rig.clock.advance(by: .seconds(7_200))
            await rig.broker.emitLiveBar(
                for: contract, interval: .minute5, extendedHours: true,
                bar: MadeHistory.bar(rig.clock.now, .minute5, session: "overnight", factor: 1)
            )
            await rig.hub.settled()
            rig.hub.loadOlder(contract, interval: .minute5, extendedHours: true, live: true, count: 300)
            await rig.hub.settled()
            let id = CandleSeriesID(contract: contract, interval: .minute5, extendedHours: true)
            let kept4 = try await rig.candles.days(id, count: 1)
            #expect(kept4.last?.tradeDate == MadeHistory.date(12, 1))
        }
    }

    @Test("Older candles come from the disk first, and the broker is asked for what is before them")
    func older() async throws {
        try await withRig { rig in
            let history = traded(rig)
            await rig.broker.setHistory(history, for: "ZZTA", interval: .minute5)
            await open(rig, count: 600)
            rig.hub.loadOlder(contract, interval: .minute5, extendedHours: true, live: true, count: 900)
            await rig.hub.settled()
            @MainActor func bars() -> [Bar] { rig.hub.bars(contract, interval: .minute5, extendedHours: true, live: true).value ?? [] }
            #expect(isSame(bars(), Array(history.suffix(1_500))))

            try await rig.startAgain()
            await open(rig, count: 600)
            _ = await rig.broker.takeBarQuestions()
            rig.hub.loadOlder(contract, interval: .minute5, extendedHours: true, live: true, count: 700)
            await rig.hub.settled()
            #expect(isSame(bars(), Array(history.suffix(1_300))))
            #expect(await rig.broker.takeBarQuestions().isEmpty, "all of it was kept")
            rig.hub.loadOlder(contract, interval: .minute5, extendedHours: true, live: true, count: 1_500)
            await rig.hub.settled()
            #expect(isSame(bars(), Array(history.suffix(2_800))))
            #expect(await rig.broker.takeBarQuestions().count == 1)
        }
    }

    // MARK: - Weekends (A57)

    /// From Monday, December 7, on; the first weekend begins on Friday the 18th.
    private static func untilNow(_ rig: Rig) -> [Bar] {
        let today = MadeHistory.schedule.tradeDate(at: rig.clock.now)
        let days = MadeHistory.tradingDays(from: MadeHistory.date(12, 7), count: 12)
        return MadeHistory.minutes(5, of: days.filter { $0 <= today }, until: rig.clock.now)
    }

    @Test("The candles of a weekend are kept with Monday, and only when Monday is over")
    func weekendBelongsToMonday() async throws {
        let id = CandleSeriesID(contract: contract, interval: .minute5, extendedHours: true)
        let (friday, monday) = (MadeHistory.date(12, 18), MadeHistory.date(12, 21))
        try await withRig(at: MadeHistory.date(12, 19).easternDate(hour: 12, minute: 0, second: 0)) { rig in
            // Saturday, Sunday evening, Monday at noon: asked for again each time, and never kept.
            for hours in [0, 34, 14] {
                if hours > 0 { try await rig.startAgain() }
                rig.clock.advance(by: .seconds(hours * 3_600))
                await rig.broker.setHistory(Self.untilNow(rig), for: "ZZTA", interval: .minute5)
                let bars = await open(rig)
                #expect(isSame(bars, Array(Self.untilNow(rig).suffix(600))))
                #expect(bars.contains { $0.session == SessionKind.weekend.rawValue })
                #expect(try await rig.candles.days(id, count: 1).last?.tradeDate == friday)
                let questions = await rig.broker.takeBarQuestions()
                #expect(hours == 0 || questions == [BarQuery(durationTradingDays: 2)], "\(questions)")
            }
            try await rig.startAgain()
            rig.clock.advance(by: .seconds(9 * 3_600))
            await rig.broker.setHistory(Self.untilNow(rig), for: "ZZTA", interval: .minute5)
            await open(rig)
            let kept = try #require(try await rig.candles.days(id, count: 1).last)
            #expect(kept.tradeDate == monday && kept.follows == friday)
            #expect(isSame(kept.bars, MadeHistory.minutes(5, of: [monday])))
            #expect(kept.bars.first?.timestamp == friday.easternDate(hour: 20, minute: 0, second: 0))
        }
    }

    @Test("Paging back through a weekend goes on into Friday and asks for nothing twice")
    func olderThanAWeekend() async throws {
        try await withRig(at: MadeHistory.date(12, 21).easternDate(hour: 3, minute: 0, second: 0)) { rig in
            let history = Self.untilNow(rig)
            await rig.broker.setHistory(history, for: "ZZTA", interval: .minute5)
            var count = await open(rig, count: 50).count
            #expect(count == 50)
            var questions = await rig.broker.takeBarQuestions()
            for _ in 0..<8 {
                rig.hub.loadOlder(contract, interval: .minute5, extendedHours: true, live: true, count: 200)
                await rig.hub.settled()
                count += 200
                let bars = rig.hub.bars(contract, interval: .minute5, extendedHours: true, live: true).value ?? []
                #expect(isSame(bars, Array(history.suffix(count))), "\(bars.count) of \(count)")
                let more = await rig.broker.takeBarQuestions()
                #expect(more.count <= 1 && !more.contains { questions.contains($0) })
                questions += more
            }
        }
    }

    @Test("On a Saturday of the simulated market the chart pages back from the weekend into Thursday, and only finished trade dates are kept")
    func simulatedWeekend() async throws {
        let friday = TradeDate.canonicalMockToday
        let clock = TestClock(now: friday.easternDate(hour: 19, minute: 50, second: 0))
        let broker = SimulatedBroker(clock: clock)
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a57-hub")
        defer { try? FileManager.default.removeItem(at: folder) }
        let candles = CandleStore(diskStore: try DiskStore(rootDirectory: folder), source: .simulated, clock: clock)
        let hub = MarketHub(broker: broker, clock: clock, diskStore: try DiskStore(rootDirectory: folder), candles: candles)
        try await broker.connect()
        await hub.start()
        // A few candles of the weekend: the market trades while the clock goes on.
        for _ in 0..<64 {
            clock.advance(by: .seconds(900))
            await broker.stepTick()
        }
        let nvidia = try #require(CanonicalMarket.contract(for: "NVDA"))
        hub.setNeeds([.bars(nvidia, interval: .minute15, extendedHours: true, live: true, count: 5)], for: .tradeChart)
        await hub.settled()
        func bars() -> [Bar] { hub.bars(nvidia, interval: .minute15, extendedHours: true, live: true).value ?? [] }
        #expect(bars().count == 5 && bars().allSatisfy { $0.session == SessionKind.weekend.rawValue })
        for _ in 0..<4 {
            let before = bars().count
            hub.loadOlder(nvidia, interval: .minute15, extendedHours: true, live: true, count: 60)
            await hub.settled()
            #expect(bars().count == before + 60)
            #expect(zip(bars(), bars().dropFirst()).allSatisfy { $0.timestamp < $1.timestamp })
        }
        #expect(bars().first.map { $0.timestamp < friday.addingCalendarDays(-1).easternDate(hour: 20, minute: 0, second: 0) } == true)
        #expect(!bars().contains { $0.session == SessionKind.closed.rawValue })
        let kept = try await candles.days(CandleSeriesID(contract: nvidia, interval: .minute15, extendedHours: true), count: 10_000)
        #expect(kept.last?.tradeDate == friday)
        await hub.stop()
        await candles.close()
        await broker.disconnect()
    }

    @Test("One question serves the chart and the small charts beside it")
    func oneQuestion() async throws {
        try await withRig { rig in
            await rig.broker.setHistory(traded(rig), for: "ZZTA", interval: .minute5)
            rig.hub.setNeeds([.bars(contract, interval: .minute5, extendedHours: true, live: false, count: 100)], for: .peek)
            await open(rig)
            #expect(await rig.broker.takeBarQuestions().count == 1)
            #expect(rig.hub.bars(contract, interval: .minute5, extendedHours: true, live: false).value?.last == traded(rig).last)
        }
    }

    @Test("A finished day that is kept is not asked for again")
    func pastDay() async throws {
        try await withRig { rig in
            await rig.broker.setHistory(traded(rig), for: "ZZTA", interval: .minute5)
            await open(rig)
            try await rig.startAgain()
            let day = MadeHistory.date(12, 1)
            let key = MarketBarSeriesKey(contract: contract, interval: .minute5, extendedHours: true, isLive: false, tradeDate: day)
            rig.hub.setNeeds([.bars(key, count: 100)], for: .tradeChart)
            await rig.hub.settled()
            #expect(rig.hub.bars(key).value?.count == 100)
            #expect(await rig.broker.takeBarQuestions().isEmpty)
        }
    }

    @Test("A silent history leaves the kept candles, is asked seldom, and by one series for all")
    func silence() async throws {
        try await withRig { rig in
            await rig.broker.setHistory(traded(rig), for: "ZZTA", interval: .minute5)
            await open(rig)
            try await rig.startAgain()
            await rig.broker.setRefusal(.gatewayError(code: 0, message: "No answer came in time."), for: .bars)
            let key = MarketBarSeriesKey(contract: contract, interval: .minute5, extendedHours: true, isLive: true)
            #expect(await open(rig).isEmpty)
            #expect(rig.hub.isHistorySilent)
            #expect(rig.hub.keptBars(key).count >= 500)
            #expect(rig.hub.bars(key) == .waiting)
            for (n, symbol) in ["QRNX", "ZZTB", "ZZTC"].enumerated() {
                rig.hub.setNeeds(
                    [.bars(OtherMarketBroker.contract(for: symbol), interval: .minute5, extendedHours: true, live: false, count: 100)],
                    for: n == 0 ? .peek : .lockScreen
                )
                await rig.hub.settled()
            }
            #expect(await rig.broker.takeBarQuestions().count == 1, "the others wait")

            var questions = 0
            for _ in 0..<60 {
                rig.clock.advance(by: .seconds(10))
                await rig.hub.settled()
                for _ in 0..<20 { await Task.yield() }
                await rig.hub.settled()
                questions += await rig.broker.takeBarQuestions().count
            }
            #expect((4...8).contains(questions), "\(questions) questions in ten minutes")

            await rig.broker.setHistory(traded(rig), for: "ZZTA", interval: .minute5)
            await rig.broker.setRefusal(nil, for: .bars)
            for state in [BrokerFarmConnectivity.broken, .connected] {
                rig.hub.handle(.gatewayInfoUpdated(GatewayInfoSnapshot(farms: [BrokerDataFarmStatus(name: "ushmds", connectivity: state)])))
            }
            await rig.hub.settled()
            #expect(!rig.hub.isHistorySilent)
            #expect(isSame(rig.hub.bars(key).value ?? [], Array(traded(rig).suffix(600))))
        }
    }

    @Test("A82: a history that falls silent takes no candle of today away, however often it is tried again")
    func silenceKeepsToday() async throws {
        try await withRig { rig in
            await rig.broker.setHistory(traded(rig), for: "ZZTA", interval: .minute5)
            let shown = await open(rig)
            let newest = try #require(shown.last?.timestamp)
            await rig.broker.setRefusal(.gatewayError(code: 0, message: "No answer came in time."), for: .bars)
            #expect(await open(rig, count: 2_000).isEmpty)
            let key = MarketBarSeriesKey(contract: contract, interval: .minute5, extendedHours: true, isLive: true)
            #expect(rig.hub.keptBars(key).last?.timestamp == newest)
            for _ in 0..<6 {
                rig.clock.advance(by: .seconds(10))
                await rig.hub.settled()
                for _ in 0..<20 { await Task.yield() }
                await rig.hub.settled()
            }
            #expect(rig.hub.keptBars(key).last?.timestamp == newest, "the trial has read the disk, which ends with yesterday")
            #expect(rig.hub.keptBars(key).count >= shown.count)
        }
    }

    @Test("A refusal that is an answer is shown and not repeated")
    func refusal() async throws {
        try await withRig { rig in
            await rig.broker.setRefusal(
                .gatewayError(code: 162, message: "Historical Market Data Service error message:No market data permissions for NYSE"), for: .bars
            )
            await open(rig)
            #expect(!rig.hub.isHistorySilent)
            guard case .refused = rig.hub.bars(contract, interval: .minute5, extendedHours: true, live: true) else {
                Issue.record("not refused")
                return
            }
        }
    }
}
