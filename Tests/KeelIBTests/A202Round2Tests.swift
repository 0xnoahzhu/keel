import Foundation
import Testing
import KeelDomain
import KeelStorage
import KeelTestSupport
import KeelWire
@testable import KeelCore
@testable import KeelIB
@testable import KeelMock

/// A202 Round 2 verification suite:
/// - Point 1: Day-by-day verification of pre-A202 regular-only index candles on disk (tests 1-6).
/// - Point 2: Replay timeline row keeps the whole equity trade date (8:00 PM to 8:00 PM) regardless of index on Trade.
@Suite("A202 Round 2: Day-by-day index disk verification and replay timeline whole-day span", .serialized, .timeLimit(.minutes(5)))
struct A202Round2Tests {
    private static let vix = try! Contract.index("VIX", conId: 13_455_763, name: "CBOE Volatility Index", exchange: "CBOE")
    private static let spx = try! Contract.index("SPX", conId: 416_904, name: "S&P 500 Index", exchange: "CBOE", proxyETFSymbol: "SPY")
    private static let apple = try! Contract.stock("AAPL")
    private static let dec22At1100 = TradeDate(year: 2026, month: 12, day: 22).easternDate(hour: 11, minute: 0)
    private static let dec22At1030 = TradeDate(year: 2026, month: 12, day: 22).easternDate(hour: 10, minute: 30)

    // MARK: - Ground-truth VIX minute coverage helpers

    /// Traded spans of VIX on `day` (3:15-9:15 AM & 9:30 AM-4:15 PM ET; 1:15 PM on half days).
    private static func vixTradedSpans(on day: TradeDate, calendar: WireCalendar, regularOnly: Bool = false) -> [DateInterval] {
        guard calendar.isTradingDay(day) else { return [] }
        let isHalf = calendar.halfDays.contains(day)
        if regularOnly {
            return [DateInterval(start: day.easternDate(minuteOfDay: 570), end: day.easternDate(minuteOfDay: isHalf ? 780 : 960))]
        }
        return [
            DateInterval(start: day.easternDate(minuteOfDay: 195), end: day.easternDate(minuteOfDay: 555)),
            DateInterval(start: day.easternDate(minuteOfDay: 570), end: day.easternDate(minuteOfDay: isHalf ? 795 : 975))
        ]
    }

    /// Expected epoch minutes (`floor(t / 60)`) traded on `days` for VIX.
    private static func expectedMinutes(
        days: [TradeDate],
        calendar: WireCalendar,
        regularOnlyDays: Set<TradeDate> = []
    ) -> Set<Int> {
        var result: Set<Int> = []
        for day in days {
            for span in vixTradedSpans(on: day, calendar: calendar, regularOnly: regularOnlyDays.contains(day)) {
                let startMin = Int(floor(span.start.timeIntervalSince1970 / 60.0))
                let endMin = Int(ceil(span.end.timeIntervalSince1970 / 60.0))
                for m in startMin..<endMin {
                    result.insert(m)
                }
            }
        }
        return result
    }

    /// Checks that every traded minute across `days` is covered by exactly one candle in `bars` (0 missing, 0 twice, 0 outside).
    private static func verifyMinuteCoverage(
        bars: [Bar],
        days: [TradeDate],
        interval: BarInterval,
        calendar: WireCalendar,
        regularOnlyDays: Set<TradeDate> = []
    ) -> (expected: Int, found: Int, missing: Int, twice: Int, invented: Int) {
        let daySet = Set(days)
        let stepSeconds = TimeInterval(interval.durationSeconds ?? 3_600)
        let expected = expectedMinutes(days: days, calendar: calendar, regularOnlyDays: regularOnlyDays)
        var counts: [Int: Int] = [:]
        var invented = 0
        for bar in bars {
            let barDay = TradeDate(easternCalendarDateOf: bar.timestamp)
            guard daySet.contains(barDay) else { continue }
            let spans = vixTradedSpans(on: barDay, calendar: calendar, regularOnly: regularOnlyDays.contains(barDay))
            guard let owningSpan = spans.first(where: { bar.timestamp >= $0.start && bar.timestamp < $0.end }) else {
                invented += 1
                continue
            }
            let stepInt = interval.durationSeconds ?? 3_600
            let alignedEnd: Date
            if stepInt >= 3_600 {
                let floored = floor(bar.timestamp.timeIntervalSince1970 / Double(stepInt)) * Double(stepInt)
                alignedEnd = Date(timeIntervalSince1970: floored + Double(stepInt))
            } else {
                alignedEnd = bar.timestamp.addingTimeInterval(stepSeconds)
            }
            let barEnd = min(alignedEnd, owningSpan.end)
            let startMin = Int(floor(bar.timestamp.timeIntervalSince1970 / 60.0))
            let endMin = Int(ceil(barEnd.timeIntervalSince1970 / 60.0))
            for m in startMin..<endMin {
                counts[m, default: 0] += 1
            }
        }
        var found = 0
        var missing = 0
        var twice = 0
        for m in expected {
            let c = counts[m] ?? 0
            if c == 0 { missing += 1 } else if c == 1 { found += 1 } else { found += 1; twice += 1 }
        }
        for m in counts.keys where !expected.contains(m) {
            invented += 1
        }
        return (expected.count, found, missing, twice, invented)
    }

    /// Generates `CandleDay` rows matching `MockGateway`'s exact deterministic `WireHistory` prices for `days`.
    private static func makeWireCandleDays(
        symbol: String,
        interval: BarInterval,
        days: [TradeDate],
        wholeWithNights: Set<TradeDate>,
        scenario: WireScenario
    ) throws -> [CandleDay] {
        let instrument = try #require(scenario.instrument(symbol))
        let history = WireHistory(market: scenario, now: scenario.moment)
        let path = history.path(of: instrument)
        let seconds = try #require(interval.durationSeconds)
        let today = scenario.calendar.tradeDate(at: scenario.moment)
        let oldest = try #require(days.first)
        let neededPathDays = today.mockDayOffset - oldest.mockDayOffset + 2
        let pathByDate = Dictionary(uniqueKeysWithValues: path.days(max(1, neededPathDays)).map { ($0.date, $0) })

        var result: [CandleDay] = []
        var previous: TradeDate?
        for day in days {
            let pathDay = try #require(pathByDate[day])
            let useRegularOnly = !wholeWithNights.contains(day)
            let spans = scenario.calendar.sessions(of: instrument.hours, on: day, venue: "SMART", regularOnly: useRegularOnly)
            let wireBars = path.bars(of: pathDay, spans: spans, seconds: seconds)
            let bars: [Bar] = wireBars.map { wb in
                let minute = EasternWallTime(date: wb.start).minuteOfDay
                let session: String = if useRegularOnly || (minute >= 570 && minute < 960) {
                    SessionKind.regular.rawValue
                } else if minute < 240 {
                    SessionKind.overnight.rawValue
                } else if minute < 570 {
                    SessionKind.pre.rawValue
                } else {
                    SessionKind.after.rawValue
                }
                return Bar(
                    timestamp: wb.start,
                    open: wb.open, high: wb.high, low: wb.low, close: wb.close,
                    volume: 0, vwap: nil, tradeCount: nil,
                    interval: interval, session: session,
                    tradeDayOffset: day.calendarDays(from: today)
                )
            }
            result.append(CandleDay(tradeDate: day, follows: previous, bars: bars))
            previous = day
        }
        return result
    }

    private static func vixScenario(at moment: Date = dec22At1100) -> WireScenario {
        var scenario = WireScenarioBuilder.upgradedEvening()
        scenario.moment = moment
        return scenario
    }

    /// Scrolls `key` left until `targetEarliestDay` is loaded (or reaches earliest history / safety cap).
    @MainActor
    private static func scrollBackTo(
        _ targetEarliestDay: TradeDate,
        key: MarketBarSeriesKey,
        hub: MarketHub,
        stepCount: Int
    ) async throws -> [Bar] {
        for _ in 0..<80 {
            let current = hub.bars(key).value ?? []
            if let first = current.first, TradeDate(easternCalendarDateOf: first.timestamp) <= targetEarliestDay {
                return current
            }
            if hub.hasOldestBar(key) || hub.olderBarRefusal(for: key) != nil {
                return current
            }
            let beforeCount = current.count
            hub.loadOlder(key, count: stepCount)
            await hub.settled()
            let after = hub.bars(key).value ?? []
            if after.count == beforeCount {
                break
            }
        }
        return hub.bars(key).value ?? []
    }

    // MARK: - Point 1, Test 1: 30 regular-only VIX days (1h & 5m) on disk -> scroll all 30 -> restart -> exact question counts

    @Test("Round 2.1 #1: Disk with 30 regular-only VIX days (1h & 5m) loads nights on scroll, then restart uses disk with exact question counts")
    @MainActor
    func vix30RegularOnlyDaysScrollAndRestart() async throws {
        let scenario = Self.vixScenario()
        let dec21 = TradeDate(year: 2026, month: 12, day: 21)
        let thirtyDays = scenario.calendar.tradingDays(30, upTo: dec21)
        #expect(thirtyDays.count == 30)
        let oldestDay = try #require(thirtyDays.first)

        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a202-r2-t1")
        defer { try? FileManager.default.removeItem(at: folder) }

        // Seed disk with 30 finished regular-only days for VIX 1h and 5m (as pre-A202 Keel wrote under extended=true).
        do {
            let disk = try DiskStore(rootDirectory: folder)
            let seedStore = CandleStore(diskStore: disk, source: .ibkr, clock: TestClock(now: scenario.moment))
            for interval in [BarInterval.hour1, .minute5] {
                let seedDays = try Self.makeWireCandleDays(
                    symbol: "VIX", interval: interval, days: thirtyDays, wholeWithNights: [], scenario: scenario
                )
                let seriesId = CandleSeriesID(contract: Self.vix, interval: interval, extendedHours: true)
                try await seedStore.keep(seedDays, of: seriesId)
            }
            await seedStore.close()
        }

        // Session 1: Open 1h and 5m and scroll left through all 30 days.
        do {
            let rig = try await BrokerRig.connected(scenario)
            let disk = try DiskStore(rootDirectory: folder, clock: rig.clock)
            let candles = CandleStore(diskStore: disk, source: .ibkr, clock: rig.clock)
            let hub = MarketHub(broker: rig.broker, clock: rig.clock, diskStore: disk, configuration: .ofTheApp, candles: candles)
            await hub.start()

            for (interval, openCount, scrollStep) in [(BarInterval.hour1, 120, 120), (.minute5, 600, 600)] {
                let key = MarketBarSeriesKey(contract: Self.vix, interval: interval, extendedHours: true, isLive: true)
                hub.setNeeds([.bars(key, count: openCount)], for: .tradeChart)
                await hub.settled()
                let scrolled = try await Self.scrollBackTo(oldestDay, key: key, hub: hub, stepCount: scrollStep)
                let cov = Self.verifyMinuteCoverage(bars: scrolled, days: thirtyDays, interval: interval, calendar: scenario.calendar)
                #expect(cov.missing == 0, "Session 1 VIX \(interval.rawValue): missing \(cov.missing) of \(cov.expected) minutes")
                #expect(cov.twice == 0, "Session 1 VIX \(interval.rawValue): \(cov.twice) duplicate minutes")
                #expect(cov.invented == 0, "Session 1 VIX \(interval.rawValue): \(cov.invented) invented minutes")
                #expect(cov.found == cov.expected, "Session 1 VIX \(interval.rawValue): found \(cov.found) vs expected \(cov.expected)")
            }

            await hub.stop()
            await candles.close()
            await rig.end()
        }

        // Session 2 (restart on the same folder): exact same coverage, and exact hand-counted broker question count.
        do {
            let rig = try await BrokerRig.connected(scenario)
            let disk = try DiskStore(rootDirectory: folder, clock: rig.clock)
            let candles = CandleStore(diskStore: disk, source: .ibkr, clock: rig.clock)
            let hub = MarketHub(broker: rig.broker, clock: rig.clock, diskStore: disk, configuration: .ofTheApp, candles: candles)
            await hub.start()

            // Count strictly HistoricalDataRequest for VIX bars (excluding SCHEDULE).
            func vixBarQuestions() async -> Int {
                await rig.gateway.requests(named: "HistoricalDataRequest").filter {
                    $0.group("contract")?.text("symbol") == "VIX" && $0.text("whatToShow") != "SCHEDULE"
                }.count
            }

            for (interval, openCount, scrollStep) in [(BarInterval.hour1, 120, 120), (.minute5, 600, 600)] {
                let key = MarketBarSeriesKey(contract: Self.vix, interval: interval, extendedHours: true, isLive: true)
                let beforeOpen = await vixBarQuestions()
                hub.setNeeds([.bars(key, count: openCount)], for: .tradeChart)
                await hub.settled()
                let afterOpen = await vixBarQuestions()
                // Exactly 1 question to open (reach = 2 D for today + overlap with Dec 21).
                #expect(afterOpen - beforeOpen == 1, "Restart VIX \(interval.rawValue) open must ask 1 question, asked \(afterOpen - beforeOpen)")

                let scrolled = try await Self.scrollBackTo(oldestDay, key: key, hub: hub, stepCount: scrollStep)
                let afterScroll = await vixBarQuestions()
                // Exactly 0 questions to scroll through all 30 kept whole days.
                #expect(afterScroll - afterOpen == 0, "Restart VIX \(interval.rawValue) scroll through 30 whole days must ask 0 questions, asked \(afterScroll - afterOpen)")

                let cov = Self.verifyMinuteCoverage(bars: scrolled, days: thirtyDays, interval: interval, calendar: scenario.calendar)
                #expect(cov.missing == 0, "Restart VIX \(interval.rawValue): missing \(cov.missing) minutes")
                #expect(cov.twice == 0, "Restart VIX \(interval.rawValue): \(cov.twice) duplicate minutes")
                #expect(cov.invented == 0, "Restart VIX \(interval.rawValue): \(cov.invented) invented minutes")
                #expect(cov.found == cov.expected)
            }

            await hub.stop()
            await candles.close()
            await rig.end()
        }
    }

    // MARK: - Point 1, Test 2: Newest 5 days whole (with nights), older 25 days regular-only

    @Test("Round 2.1 #2: Disk with newest 5 days whole and older 25 days regular-only fetches nights for older 25 days")
    @MainActor
    func vixNewest5WholeOlder25RegularOnly() async throws {
        let scenario = Self.vixScenario()
        let dec21 = TradeDate(year: 2026, month: 12, day: 21)
        let thirtyDays = scenario.calendar.tradingDays(30, upTo: dec21)
        let newestFive = Set(thirtyDays.suffix(5))
        let oldestDay = try #require(thirtyDays.first)

        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a202-r2-t2")
        defer { try? FileManager.default.removeItem(at: folder) }

        // Seed disk: newest 5 days whole (with nights), older 25 days regular-only.
        do {
            let disk = try DiskStore(rootDirectory: folder)
            let seedStore = CandleStore(diskStore: disk, source: .ibkr, clock: TestClock(now: scenario.moment))
            for interval in [BarInterval.hour1, .minute5] {
                let seedDays = try Self.makeWireCandleDays(
                    symbol: "VIX", interval: interval, days: thirtyDays, wholeWithNights: newestFive, scenario: scenario
                )
                let seriesId = CandleSeriesID(contract: Self.vix, interval: interval, extendedHours: true)
                try await seedStore.keep(seedDays, of: seriesId)
            }
            await seedStore.close()
        }

        // Session 1: Open and scroll left through all 30 days -> older 25 days MUST get their nights!
        do {
            let rig = try await BrokerRig.connected(scenario)
            let disk = try DiskStore(rootDirectory: folder, clock: rig.clock)
            let candles = CandleStore(diskStore: disk, source: .ibkr, clock: rig.clock)
            let hub = MarketHub(broker: rig.broker, clock: rig.clock, diskStore: disk, configuration: .ofTheApp, candles: candles)
            await hub.start()

            for (interval, openCount, scrollStep) in [(BarInterval.hour1, 120, 120), (.minute5, 600, 600)] {
                let key = MarketBarSeriesKey(contract: Self.vix, interval: interval, extendedHours: true, isLive: true)
                hub.setNeeds([.bars(key, count: openCount)], for: .tradeChart)
                await hub.settled()
                let scrolled = try await Self.scrollBackTo(oldestDay, key: key, hub: hub, stepCount: scrollStep)
                let cov = Self.verifyMinuteCoverage(bars: scrolled, days: thirtyDays, interval: interval, calendar: scenario.calendar)
                #expect(cov.missing == 0, "Mixed disk VIX \(interval.rawValue): missing \(cov.missing) of \(cov.expected) minutes (older 25 days kept gaps)")
                #expect(cov.twice == 0)
                #expect(cov.invented == 0)
                #expect(cov.found == cov.expected)
            }

            await hub.stop()
            await candles.close()
            await rig.end()
        }

        // Session 2 (restart): 1 question to open, 0 to scroll through all 30 now-whole days.
        do {
            let rig = try await BrokerRig.connected(scenario)
            let disk = try DiskStore(rootDirectory: folder, clock: rig.clock)
            let candles = CandleStore(diskStore: disk, source: .ibkr, clock: rig.clock)
            let hub = MarketHub(broker: rig.broker, clock: rig.clock, diskStore: disk, configuration: .ofTheApp, candles: candles)
            await hub.start()

            func vixBarQuestions() async -> Int {
                await rig.gateway.requests(named: "HistoricalDataRequest").filter {
                    $0.group("contract")?.text("symbol") == "VIX" && $0.text("whatToShow") != "SCHEDULE"
                }.count
            }

            for (interval, openCount, scrollStep) in [(BarInterval.hour1, 120, 120), (.minute5, 600, 600)] {
                let key = MarketBarSeriesKey(contract: Self.vix, interval: interval, extendedHours: true, isLive: true)
                let beforeOpen = await vixBarQuestions()
                hub.setNeeds([.bars(key, count: openCount)], for: .tradeChart)
                await hub.settled()
                let afterOpen = await vixBarQuestions()
                #expect(afterOpen - beforeOpen == 1)

                let scrolled = try await Self.scrollBackTo(oldestDay, key: key, hub: hub, stepCount: scrollStep)
                let afterScroll = await vixBarQuestions()
                #expect(afterScroll - afterOpen == 0)

                let cov = Self.verifyMinuteCoverage(bars: scrolled, days: thirtyDays, interval: interval, calendar: scenario.calendar)
                #expect(cov.missing == 0 && cov.twice == 0 && cov.invented == 0 && cov.found == cov.expected)
            }

            await hub.stop()
            await candles.close()
            await rig.end()
        }
    }

    // MARK: - Point 1, Test 3: Proven regular-hours-only index (SPX) uses kept days with zero extra questions

    @Test("Round 2.1 #3: Proven regular-hours-only index (SPX) reuses all 30 kept days with no extra broker questions")
    @MainActor
    func spxProvenRegularOnlyUsesKeptDaysWithNoExtraQuestions() async throws {
        let scenario = Self.vixScenario()
        let dec21 = TradeDate(year: 2026, month: 12, day: 21)
        let thirtyDays = scenario.calendar.tradingDays(30, upTo: dec21)
        let oldestDay = try #require(thirtyDays.first)

        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a202-r2-t3")
        defer { try? FileManager.default.removeItem(at: folder) }

        do {
            let disk = try DiskStore(rootDirectory: folder)
            let seedStore = CandleStore(diskStore: disk, source: .ibkr, clock: TestClock(now: scenario.moment))
            for interval in [BarInterval.hour1, .minute5] {
                let seedDays = try Self.makeWireCandleDays(
                    symbol: "SPX", interval: interval, days: thirtyDays, wholeWithNights: [], scenario: scenario
                )
                let seriesId = CandleSeriesID(contract: Self.spx, interval: interval, extendedHours: true)
                try await seedStore.keep(seedDays, of: seriesId)
            }
            await seedStore.close()
        }

        let rig = try await BrokerRig.connected(scenario)
        let disk = try DiskStore(rootDirectory: folder, clock: rig.clock)
        let candles = CandleStore(diskStore: disk, source: .ibkr, clock: rig.clock)
        let hub = MarketHub(broker: rig.broker, clock: rig.clock, diskStore: disk, configuration: .ofTheApp, candles: candles)
        await hub.start()
        defer {
            Task { @MainActor in
                await hub.stop()
                await candles.close()
                await rig.end()
            }
        }

        func spxBarQuestions() async -> Int {
            await rig.gateway.requests(named: "HistoricalDataRequest").filter {
                $0.group("contract")?.text("symbol") == "SPX" && $0.text("whatToShow") != "SCHEDULE"
            }.count
        }

        // Open SPX 1h -> 1 question proves SPX regular-hours-only today.
        let key1h = MarketBarSeriesKey(contract: Self.spx, interval: .hour1, extendedHours: true, isLive: true)
        let before1h = await spxBarQuestions()
        hub.setNeeds([.bars(key1h, count: 60)], for: .tradeChart)
        await hub.settled()
        let after1hOpen = await spxBarQuestions()
        #expect(after1hOpen - before1h == 1)
        #expect(hub.isProvenRegularHoursOnly(Self.spx))

        // Scrolling across the remaining kept 1h days (within the 30 days on disk) asks 0 broker questions.
        for _ in 0..<20 {
            let current = hub.bars(key1h).value ?? []
            guard let first = current.first else { break }
            let remainingKept = thirtyDays.filter { $0 < TradeDate(easternCalendarDateOf: first.timestamp) }.count
            guard remainingKept > 0 else { break }
            let step = max(1, min(42, remainingKept * 6))
            hub.loadOlder(key1h, count: step)
            await hub.settled()
        }
        let scrolled1h = hub.bars(key1h).value ?? []
        let after1hScroll = await spxBarQuestions()
        #expect(after1hScroll - after1hOpen == 0, "Proven regular-only SPX must use kept 1h days with 0 scroll questions")
        #expect(scrolled1h.first.map { TradeDate(easternCalendarDateOf: $0.timestamp) } == oldestDay)

        // Opening SPX 5m uses reach (1 question) and scrolling across the 30 kept days asks 0 questions.
        let key5m = MarketBarSeriesKey(contract: Self.spx, interval: .minute5, extendedHours: true, isLive: true)
        hub.setNeeds([.bars(key5m, count: 400)], for: .tradeChart)
        await hub.settled()
        let after5mOpen = await spxBarQuestions()
        #expect(after5mOpen - after1hScroll == 1)

        for _ in 0..<20 {
            let current = hub.bars(key5m).value ?? []
            guard let first = current.first else { break }
            let remainingKept = thirtyDays.filter { $0 < TradeDate(easternCalendarDateOf: first.timestamp) }.count
            guard remainingKept > 0 else { break }
            let step = max(1, min(450, remainingKept * 42))
            hub.loadOlder(key5m, count: step)
            await hub.settled()
        }
        let scrolled5m = hub.bars(key5m).value ?? []
        let after5mScroll = await spxBarQuestions()
        #expect(after5mScroll - after5mOpen == 0, "Proven regular-only SPX must use kept 5m days with 0 scroll questions")
        #expect(scrolled5m.first.map { TradeDate(easternCalendarDateOf: $0.timestamp) } == oldestDay)

        // Replay of a past SPX day 3 weeks back asks 0 broker questions.
        let pastDay = thirtyDays[14]
        let replayKey = MarketBarSeriesKey(contract: Self.spx, interval: .hour1, extendedHours: true, isLive: false, tradeDate: pastDay)
        hub.setNeeds([.bars(replayKey, count: 30)], for: .replay)
        await hub.settled()
        let afterReplay = await spxBarQuestions()
        #expect(afterReplay - after5mScroll == 0)
        #expect((hub.bars(replayKey).value?.count ?? 0) >= 20)
    }

    // MARK: - Point 1, Test 4: Half day (Nov 27, 2026) and a day where broker gives no night are asked once, not at every scroll

    @Test("Round 2.1 #4: Half day Nov 27 and a no-night day are asked once and not re-asked on subsequent scrolls")
    @MainActor
    func halfDayAndNoNightDayAskedOnceNotOnEveryScroll() async throws {
        let scenario = Self.vixScenario()
        let dec21 = TradeDate(year: 2026, month: 12, day: 21)
        let thirtyDays = scenario.calendar.tradingDays(30, upTo: dec21)
        let nov27 = TradeDate(year: 2026, month: 11, day: 27)
        let dec10 = TradeDate(year: 2026, month: 12, day: 10)
        let dec22 = TradeDate(year: 2026, month: 12, day: 22)
        #expect(thirtyDays.contains(nov27), "30 trading days up to Dec 21 must include Black Friday Nov 27, 2026")
        #expect(thirtyDays.contains(dec10))
        let noNightDays: Set<TradeDate> = [nov27, dec10]
        let oldestDay = try #require(thirtyDays.first)

        // Broker history: all days have VIX nights EXCEPT Nov 27 (half day) and Dec 10 (no-night day), which have regular-only bars.
        let allDaysWithToday = thirtyDays + [dec22]
        let wholeNightSet = Set(allDaysWithToday).subtracting(noNightDays)
        let brokerCandleDays = try Self.makeWireCandleDays(
            symbol: "VIX", interval: .hour1, days: allDaysWithToday, wholeWithNights: wholeNightSet, scenario: scenario
        )
        let brokerBars = brokerCandleDays.flatMap(\.bars).filter { $0.timestamp <= scenario.moment }

        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a202-r2-t4")
        defer { try? FileManager.default.removeItem(at: folder) }

        // Seed disk with all 30 days regular-only.
        let clock = TestClock(now: scenario.moment)
        let disk = try DiskStore(rootDirectory: folder, clock: clock)
        let candles = CandleStore(diskStore: disk, source: .ibkr, clock: clock)
        let seedDays = try Self.makeWireCandleDays(
            symbol: "VIX", interval: .hour1, days: thirtyDays, wholeWithNights: [], scenario: scenario
        )
        try await candles.keep(seedDays, of: CandleSeriesID(contract: Self.vix, interval: .hour1, extendedHours: true))

        let broker = OtherMarketBroker(clock: clock)
        await broker.setHistory(brokerBars, for: "VIX", interval: .hour1)
        try await broker.connect()
        let hub = MarketHub(broker: broker, clock: clock, diskStore: disk, candles: candles)
        await hub.start()
        defer {
            Task { @MainActor in
                await hub.stop()
                await candles.close()
                await broker.disconnect()
            }
        }

        // First pass: open live VIX 1h and scroll back past Dec 10 and Nov 27 to oldestDay.
        let liveKey = MarketBarSeriesKey(contract: Self.vix, interval: .hour1, extendedHours: true, isLive: true)
        hub.setNeeds([.bars(liveKey, count: 60)], for: .tradeChart)
        await hub.settled()
        let pass1 = try await Self.scrollBackTo(oldestDay, key: liveKey, hub: hub, stepCount: 60)
        let cov1 = Self.verifyMinuteCoverage(
            bars: pass1, days: thirtyDays, interval: .hour1, calendar: scenario.calendar, regularOnlyDays: noNightDays
        )
        #expect(cov1.missing == 0 && cov1.twice == 0 && cov1.invented == 0 && cov1.found == cov1.expected)
        let firstPassQuestions = await broker.takeBarQuestions()
        #expect(!firstPassQuestions.isEmpty)

        // Second pass (same running session): open non-live Charts grid series for VIX 1h and scroll back across Dec 10 and Nov 27.
        // Because Dec 10 and Nov 27 were already answered by the broker in this session, scrolling past them must ask 0 questions.
        hub.setNeeds([], for: .tradeChart)
        await hub.settled()
        let gridKey = MarketBarSeriesKey(contract: Self.vix, interval: .hour1, extendedHours: true, isLive: false)
        hub.setNeeds([.bars(gridKey, count: 60)], for: .chartsGrid)
        await hub.settled()
        _ = await broker.takeBarQuestions() // ignore initial open/reach if any

        let pass2 = try await Self.scrollBackTo(oldestDay, key: gridKey, hub: hub, stepCount: 60)
        let scrollQuestionsPass2 = await broker.takeBarQuestions()
        #expect(scrollQuestionsPass2.isEmpty, "Nov 27 and Dec 10 must not be re-asked on scroll, got \(scrollQuestionsPass2)")
        let cov2 = Self.verifyMinuteCoverage(
            bars: pass2, days: thirtyDays, interval: .hour1, calendar: scenario.calendar, regularOnlyDays: noNightDays
        )
        #expect(cov2.missing == 0 && cov2.twice == 0 && cov2.invented == 0 && cov2.found == cov2.expected)

        // Third pass: replay Nov 27 and Dec 10 directly -> 0 broker questions (remembered as asked in this session).
        for day in [dec10, nov27] {
            let replayKey = MarketBarSeriesKey(contract: Self.vix, interval: .hour1, extendedHours: true, isLive: false, tradeDate: day)
            hub.setNeeds([.bars(replayKey, count: 20)], for: .replay)
            await hub.settled()
            let replayQuestions = await broker.takeBarQuestions()
            #expect(replayQuestions.isEmpty, "Replay of already-verified \(day) must ask 0 questions, got \(replayQuestions)")
            #expect(!(hub.bars(replayKey).value ?? []).isEmpty)
        }
    }

    // MARK: - Point 1, Test 5: Replay of a day 3 weeks back, Charts grid page, and bars(ofDays:) on mixed disk

    @Test("Round 2.1 #5: Replay 3 weeks back, Charts grid page, and bars(ofDays:) fetch nights over mixed disk")
    @MainActor
    func replayThreeWeeksBackAndGridPageOnSameDisk() async throws {
        let scenario = Self.vixScenario()
        let dec21 = TradeDate(year: 2026, month: 12, day: 21)
        let thirtyDays = scenario.calendar.tradingDays(30, upTo: dec21)
        let newestFive = Set(thirtyDays.suffix(5))
        let threeWeeksBack = thirtyDays[14] // ~3 weeks back from Dec 22

        // 5a. Replay of a day 3 weeks back (multi-day intraday key.tradeDate) on mixed disk.
        do {
            let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a202-r2-t5a")
            defer { try? FileManager.default.removeItem(at: folder) }

            let rig = try await BrokerRig.connected(scenario)
            let disk = try DiskStore(rootDirectory: folder, clock: rig.clock)
            let candles = CandleStore(diskStore: disk, source: .ibkr, clock: rig.clock)
            let seedDays = try Self.makeWireCandleDays(
                symbol: "VIX", interval: .hour1, days: thirtyDays, wholeWithNights: newestFive, scenario: scenario
            )
            try await candles.keep(seedDays, of: CandleSeriesID(contract: Self.vix, interval: .hour1, extendedHours: true))

            let hub = MarketHub(broker: rig.broker, clock: rig.clock, diskStore: disk, configuration: .ofTheApp, candles: candles)
            await hub.start()

            let replayKey = MarketBarSeriesKey(contract: Self.vix, interval: .hour1, extendedHours: true, isLive: false, tradeDate: threeWeeksBack)
            hub.setNeeds([.bars(replayKey, count: 90)], for: .replay)
            await hub.settled()

            let replayBars = hub.bars(replayKey).value ?? []
            let replayDays = Array(thirtyDays[10...14]) // 5 days ending at threeWeeksBack (~75 hourly bars)
            let cov = Self.verifyMinuteCoverage(bars: replayBars, days: replayDays, interval: .hour1, calendar: scenario.calendar)
            #expect(cov.missing == 0, "Replay 3 weeks back missing \(cov.missing) of \(cov.expected) minutes")
            #expect(cov.twice == 0 && cov.invented == 0 && cov.found == cov.expected)

            await hub.stop()
            await candles.close()
            await rig.end()
        }

        // 5b. Charts grid page (isLive == false, tradeDate == nil) + bars(ofDays:) on mixed disk.
        do {
            let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a202-r2-t5b")
            defer { try? FileManager.default.removeItem(at: folder) }

            let rig = try await BrokerRig.connected(scenario)
            let disk = try DiskStore(rootDirectory: folder, clock: rig.clock)
            let candles = CandleStore(diskStore: disk, source: .ibkr, clock: rig.clock)
            let seedDays = try Self.makeWireCandleDays(
                symbol: "VIX", interval: .hour1, days: thirtyDays, wholeWithNights: newestFive, scenario: scenario
            )
            try await candles.keep(seedDays, of: CandleSeriesID(contract: Self.vix, interval: .hour1, extendedHours: true))

            let hub = MarketHub(broker: rig.broker, clock: rig.clock, diskStore: disk, configuration: .ofTheApp, candles: candles)
            await hub.start()

            // Charts grid wants 150 hourly bars (~10 days, spanning newest 5 whole + older 5 regular-only on disk).
            let gridKey = MarketBarSeriesKey(contract: Self.vix, interval: .hour1, extendedHours: true, isLive: false)
            hub.setNeeds([.bars(gridKey, count: 150)], for: .chartsGrid)
            await hub.settled()

            let gridBars = hub.bars(gridKey).value ?? []
            let lastNineFinished = Array(thirtyDays.suffix(9))
            let gridCov = Self.verifyMinuteCoverage(bars: gridBars, days: lastNineFinished, interval: .hour1, calendar: scenario.calendar)
            #expect(gridCov.missing == 0, "Charts grid on mixed disk missing \(gridCov.missing) of \(gridCov.expected) minutes")
            #expect(gridCov.twice == 0 && gridCov.invented == 0 && gridCov.found == gridCov.expected)

            // bars(ofDays: 14) reaches even further into the older regular-only days (days 6..13 back).
            let ofDaysKey = MarketBarSeriesKey(contract: Self.vix, interval: .hour1, extendedHours: true, isLive: false)
            let daysBars = try #require(try await hub.bars(ofDays: 14, ofDaysKey))
            let lastThirteenFinished = Array(thirtyDays.suffix(13))
            let daysCov = Self.verifyMinuteCoverage(bars: daysBars, days: lastThirteenFinished, interval: .hour1, calendar: scenario.calendar)
            #expect(daysCov.missing == 0, "bars(ofDays:) on mixed disk missing \(daysCov.missing) of \(daysCov.expected) minutes")
            #expect(daysCov.twice == 0 && daysCov.invented == 0 && daysCov.found == daysCov.expected)

            await hub.stop()
            await candles.close()
            await rig.end()
        }
    }

    // MARK: - Point 1, Test 6: No connection / refusal / empty answer keep kept candles on show and lose nothing on disk

    @Test("Round 2.1 #6: No connection, broker refusal, and empty answer keep kept candles on show and preserve disk")
    @MainActor
    func noConnectionAndRefusalKeepKeptCandlesOnShowAndNothingLostOnDisk() async throws {
        let scenario = Self.vixScenario()
        let dec21 = TradeDate(year: 2026, month: 12, day: 21)
        let thirtyDays = scenario.calendar.tradingDays(30, upTo: dec21)
        let seriesId = CandleSeriesID(contract: Self.vix, interval: .hour1, extendedHours: true)

        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a202-r2-t6")
        defer { try? FileManager.default.removeItem(at: folder) }

        let clock = TestClock(now: scenario.moment)
        let disk = try DiskStore(rootDirectory: folder, clock: clock)
        let candles = CandleStore(diskStore: disk, source: .ibkr, clock: clock)
        let seedDays = try Self.makeWireCandleDays(
            symbol: "VIX", interval: .hour1, days: thirtyDays, wholeWithNights: [], scenario: scenario
        )
        try await candles.keep(seedDays, of: seriesId)

        let broker = OtherMarketBroker(clock: clock) // intentionally disconnected
        let hub = MarketHub(broker: broker, clock: clock, diskStore: disk, candles: candles)
        await hub.start()

        let key = MarketBarSeriesKey(contract: Self.vix, interval: .hour1, extendedHours: true, isLive: true)
        hub.setNeeds([.bars(key, count: 120)], for: .tradeChart)
        await hub.settled()

        // 1. Offline: kept candles are on show, and all 30 days remain intact on disk.
        let shownOffline = hub.keptBars(key)
        #expect(shownOffline.count >= 120, "Offline kept candles must be on show, got \(shownOffline.count)")
        #expect(hub.bars(key) == .waiting)
        let diskAfterOffline = try await candles.days(seriesId, count: 10_000)
        #expect(diskAfterOffline.count == 30, "Nothing may be lost on disk offline, got \(diskAfterOffline.count) days")

        // 2. Connected, broker refuses with 162 -> kept candles stay on show, nothing deleted on disk.
        await broker.setRefusal(.gatewayError(code: 162, message: "Historical Market Data Service error message:No market data permissions for CBOE"), for: .bars)
        try await broker.connect()
        await hub.settled()
        #expect(hub.keptBars(key).count >= 120, "Refused extended-hours index request must keep kept candles on show")
        let diskAfterRefusal = try await candles.days(seriesId, count: 10_000)
        #expect(diskAfterRefusal.count == 30)

        // 3. Connected, broker returns empty [] -> kept candles stay on show, nothing deleted on disk.
        await broker.setRefusal(nil, for: .bars)
        await broker.setBars([], for: "VIX", interval: .hour1)
        hub.setNeeds([], for: .tradeChart)
        await hub.settled()
        hub.setNeeds([.bars(key, count: 120)], for: .tradeChart)
        await hub.settled()
        let shownEmpty = hub.bars(key).value ?? hub.keptBars(key)
        #expect(shownEmpty.count >= 120, "Empty broker answer must keep kept candles on show, got \(shownEmpty.count)")
        let diskAfterEmpty = try await candles.days(seriesId, count: 10_000)
        #expect(diskAfterEmpty.count == 30)

        await hub.stop()
        await candles.close()
        await broker.disconnect()
    }

    // MARK: - Point 2: Replay row keeps the whole day (8:00 PM to 8:00 PM) and moves to 5:00 AM with SPX on Trade

    @Test("Round 2.2: Replay row model is identical for SPX, VIX, AAPL with empty watchlist, before & after proof, live & replay, and SPX replay moves to 5:00 AM")
    @MainActor
    func replayRowKeepsWholeDayAcrossSPXVIXAAPLAndMovesTo5AM() async throws {
        // Rehearsal day Tue Dec 22, 2026 10:30 AM ET: has stock positions and intraday fills (AMD 7:40 AM, NVDA 9:42 AM, AAPL 10:18 AM).
        let scenario = WireScenarioBuilder.rehearsalDay(at: Self.dec22At1030, clientId: 42)
        let rig = await BrokerRig(scenario)
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a202-r2-replay")
        defer {
            Task { @MainActor in await rig.end() }
            try? FileManager.default.removeItem(at: folder)
        }

        let disk = try DiskStore(rootDirectory: folder, clock: rig.clock)
        let store = try KeelStore(broker: rig.broker, clock: rig.clock, diskStore: disk, effects: .silent())
        try await store.start()
        defer {
            Task { @MainActor in await store.shutdown() }
        }

        @MainActor func waitUntil(
            _ label: String,
            timeoutSeconds: Double = 8,
            _ predicate: @MainActor () async -> Bool
        ) async throws {
            let deadline = ContinuousClock.now + .seconds(timeoutSeconds)
            while await !predicate() {
                if ContinuousClock.now >= deadline {
                    Issue.record("Timed out waiting for: \(label)")
                    throw CancellationError()
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }

        // Empty watchlist (exact setup of a202-after-spx-1h-dark).
        for list in store.watchlists {
            for symbol in list.symbols {
                await store.removeSymbol(symbol, fromWatchlist: list.id)
            }
        }
        #expect(store.watchlists.allSatisfy { $0.symbols.isEmpty }, "Watchlist must be empty")
        store.setTradeChartExtendedHours(true)
        store.setTradeChartVisible(ChartBox(width: 900, height: 500))
        store.setReplayBarVisible(true, showsTrack: true)

        try await waitUntil("positions (\(store.livePositions.count)) and fills (\(store.liveExecutions.count))") {
            !store.livePositions.isEmpty && !store.liveExecutions.isEmpty
        }

        struct ReplayRowSignature: Equatable {
            let startMinute: Int
            let endMinute: Int
            let spanMinutes: Int
            let isTradingDay: Bool
            let sessions: [TradeDaySession]
            let bands: [ReplaySessionBand]
            let playheadX: Double
            let futureRegionStartX: Double?
            let fillPinMarks: [(id: String, minute: Int, x: Double)]
            let ticks: [Int]

            static func == (lhs: ReplayRowSignature, rhs: ReplayRowSignature) -> Bool {
                lhs.startMinute == rhs.startMinute
                    && lhs.endMinute == rhs.endMinute
                    && lhs.spanMinutes == rhs.spanMinutes
                    && lhs.isTradingDay == rhs.isTradingDay
                    && lhs.sessions == rhs.sessions
                    && lhs.bands == rhs.bands
                    && lhs.playheadX == rhs.playheadX
                    && lhs.futureRegionStartX == rhs.futureRegionStartX
                    && lhs.fillPinMarks.count == rhs.fillPinMarks.count
                    && zip(lhs.fillPinMarks, rhs.fillPinMarks).allSatisfy { $0.id == $1.id && $0.minute == $1.minute && $0.x == $1.x }
                    && lhs.ticks == rhs.ticks
            }

            init(_ vm: ReplayTimelineViewModel) {
                startMinute = vm.axis.startMinute
                endMinute = vm.axis.endMinute
                spanMinutes = vm.axis.spanMinutes
                isTradingDay = vm.axis.dayInfo.isTradingDay
                sessions = vm.axis.dayInfo.sessions
                bands = vm.sessionBands
                playheadX = vm.playheadX
                futureRegionStartX = vm.futureRegionStartX
                fillPinMarks = vm.eventPins
                    .filter { $0.event.kind == .fill }
                    .map { ($0.event.id, $0.relativeMinuteET, $0.trueX) }
                ticks = vm.axis.sampleMinutes(until: vm.axis.endMinute)
            }
        }

        // Capture live row BEFORE SPX regular-only proof: AAPL -> VIX -> SPX.
        @MainActor func liveSignature(_ targetStore: KeelStore) -> ReplayRowSignature {
            targetStore.replayEngine.updateLiveClock(date: Self.dec22At1030)
            return ReplayRowSignature(targetStore.replayTimelineViewModel(trackWidth: 876, trackHeight: 50))
        }

        await store.selectSymbol("AAPL", page: .trade, tradeSubView: .chart)
        store.selectTradeChartInterval("1h")
        store.setReplayBarVisible(true, showsTrack: true)
        try await waitUntil("AAPL pastSessions & bars settled") {
            guard let aapl = store.chartContract(forSymbol: "AAPL") else { return false }
            let key = MarketBarSeriesKey(contract: aapl, interval: .hour1, extendedHours: true, isLive: true)
            return store.market.pastSessions(aapl).isReady && store.market.bars(key).isReady
        }
        let liveAAPL = liveSignature(store)
        #expect(liveAAPL.startMinute == -240, "Replay row must start at 8:00 PM (-240), got \(liveAAPL.startMinute)")
        #expect(liveAAPL.endMinute == 1_200, "Replay row must end at 8:00 PM (1200)")
        #expect(liveAAPL.spanMinutes == 1_440)
        #expect(liveAAPL.bands.count == 5, "Full trade date has 5 sessions (Early, Overnight, Pre, Regular, After)")
        #expect(liveAAPL.fillPinMarks.count == 3, "Rehearsal day has 3 fills")

        await store.selectSymbol("VIX", page: .trade, tradeSubView: .chart)
        store.selectTradeChartInterval("1h")
        store.setReplayBarVisible(true, showsTrack: true)
        let liveVIXBefore = liveSignature(store)
        #expect(liveVIXBefore == liveAAPL, "Live replay row before VIX settles must match AAPL")
        try await waitUntil("VIX bars settled") {
            let vm = await store.tradeChartViewModel()
            return vm.symbol == "VIX" && vm.bars.count >= 10
        }
        let liveVIXAfter = liveSignature(store)
        #expect(liveVIXAfter == liveAAPL, "Live replay row with VIX on chart must equal AAPL")

        await store.selectSymbol("SPX", page: .trade, tradeSubView: .chart)
        store.selectTradeChartInterval("1h")
        store.setReplayBarVisible(true, showsTrack: true)
        let liveSPXBeforeProof = liveSignature(store)
        #expect(liveSPXBeforeProof == liveAAPL, "Live replay row with SPX before proof must equal AAPL")

        // Wait until SPX is proven regular-hours-only.
        let spxContract = try #require(store.chartContract(forSymbol: "SPX"))
        try await waitUntil("SPX proven regular-hours-only") {
            store.market.isProvenRegularHoursOnly(spxContract)
        }
        let liveSPXAfterProof = liveSignature(store)
        #expect(liveSPXAfterProof == liveAAPL, "Live replay row with SPX after regular-only proof must equal AAPL (8:00 PM - 8:00 PM)")

        // Now test IN REPLAY at 5:00 AM ET (relativeMinuteET == 300) across SPX, VIX, AAPL.
        store.replayEngine.updateLiveClock(date: Self.dec22At1030)
        let entered = store.enterReplay(dayOffset: 0, relativeMinuteET: 300) // 5:00 AM ET
        #expect(entered)
        #expect(store.replayEngine.isReplaying)
        try #require(store.replayEngine.moment.relativeMinuteET == 300, "SPX replay must reach 5:00 AM (300), got \(store.replayEngine.moment.relativeMinuteET)")
        let replaySPX = ReplayRowSignature(store.replayTimelineViewModel(trackWidth: 876, trackHeight: 50))

        // Wait for replayed positions at 5:00 AM ET with SPX on Trade!
        // At 5:00 AM (before 7:40 AM AMD BUY 50, 9:42 AM NVDA BUY 100, 10:18 AM AAPL SELL 50):
        // AMD == 350, NVDA == 500, AAPL == 350.
        try await waitUntil("replayed positions at 5:00 AM ET loaded with SPX on Trade") {
            let pos = store.effectivePositions
            let amd = pos.first { $0.contract.symbol == "AMD" && $0.contract.kind == .stock }?.quantity
            let nvda = pos.first { $0.contract.symbol == "NVDA" && $0.contract.kind == .stock }?.quantity
            let aapl = pos.first { $0.contract.symbol == "AAPL" && $0.contract.kind == .stock }?.quantity
            return amd == 350 && nvda == 500 && aapl == 350
        }

        await store.selectSymbol("VIX", page: .trade, tradeSubView: .chart)
        store.setReplayBarVisible(true, showsTrack: true)
        let replayVIX = ReplayRowSignature(store.replayTimelineViewModel(trackWidth: 876, trackHeight: 50))
        #expect(replayVIX == replaySPX, "Replay row at 5:00 AM with VIX must equal SPX")

        await store.selectSymbol("AAPL", page: .trade, tradeSubView: .chart)
        store.setReplayBarVisible(true, showsTrack: true)
        let replayAAPL = ReplayRowSignature(store.replayTimelineViewModel(trackWidth: 876, trackHeight: 50))
        #expect(replayAAPL == replaySPX, "Replay row at 5:00 AM with AAPL must equal SPX")

        // Also verify worst case: empty watchlist AND empty account (no stock/ETF anywhere in account or strip).
        var emptyScenario = WireScenarioBuilder.rehearsalDay(at: Self.dec22At1030, clientId: 43)
        emptyScenario.positions = []
        emptyScenario.fills = []
        emptyScenario.workingOrders = []
        emptyScenario.finishedOrders = []
        let emptyRig = await BrokerRig(emptyScenario)
        let emptyFolder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a202-r2-replay-empty")
        defer {
            Task { @MainActor in await emptyRig.end() }
            try? FileManager.default.removeItem(at: emptyFolder)
        }
        let emptyDisk = try DiskStore(rootDirectory: emptyFolder, clock: emptyRig.clock)
        let emptyStore = try KeelStore(broker: emptyRig.broker, clock: emptyRig.clock, diskStore: emptyDisk, effects: .silent())
        try await emptyStore.start()
        defer {
            Task { @MainActor in await emptyStore.shutdown() }
        }
        for list in emptyStore.watchlists {
            for symbol in list.symbols {
                await emptyStore.removeSymbol(symbol, fromWatchlist: list.id)
            }
        }
        emptyStore.setTradeChartExtendedHours(true)
        emptyStore.setTradeChartVisible(ChartBox(width: 900, height: 500))
        emptyStore.setReplayBarVisible(true, showsTrack: true)

        await emptyStore.selectSymbol("AAPL", page: .trade, tradeSubView: .chart)
        emptyStore.setReplayBarVisible(true, showsTrack: true)
        try await waitUntil("empty-account AAPL pastSessions settled") {
            guard let aapl = emptyStore.chartContract(forSymbol: "AAPL") else { return false }
            return emptyStore.market.pastSessions(aapl).isReady
        }
        let emptyAAPL = liveSignature(emptyStore)

        await emptyStore.selectSymbol("VIX", page: .trade, tradeSubView: .chart)
        emptyStore.selectTradeChartInterval("1h")
        emptyStore.setReplayBarVisible(true, showsTrack: true)
        try await waitUntil("empty-account VIX bars settled") {
            let vm = await emptyStore.tradeChartViewModel()
            return vm.symbol == "VIX" && vm.bars.count >= 10
        }
        let emptyVIX = liveSignature(emptyStore)

        await emptyStore.selectSymbol("SPX", page: .trade, tradeSubView: .chart)
        emptyStore.selectTradeChartInterval("1h")
        emptyStore.setReplayBarVisible(true, showsTrack: true)
        let emptySPXContract = try #require(emptyStore.chartContract(forSymbol: "SPX"))
        try await waitUntil("empty-account SPX proven regular-hours-only") {
            emptyStore.market.isProvenRegularHoursOnly(emptySPXContract)
        }
        let emptySPX = liveSignature(emptyStore)

        #expect(emptySPX == emptyAAPL, "With empty watchlist & empty account, SPX replay row must still equal AAPL")
        #expect(emptyVIX == emptyAAPL, "With empty watchlist & empty account, VIX replay row must still equal AAPL")
        #expect(emptySPX.startMinute == -240 && emptySPX.endMinute == 1_200)
    }
}
