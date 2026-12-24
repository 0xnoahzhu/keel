import Foundation
import KeelDomain
import KeelStorage
import KeelWire
import Testing
@testable import KeelCore
@testable import KeelIB
@testable import KeelMock

/// The hub over the broker over the mock: which candles are asked for again, and which are not (`PLAN.md` `A100`).
@Suite("A100: one question for the same candles", .timeLimit(.minutes(2)))
@MainActor
struct AskedOnceGatewayTests {
    private static let apple = try! Contract.stock("AAPL")

    private static func key(
        _ interval: BarInterval = .minute5, extended: Bool = true, isLive: Bool = true, day: TradeDate? = nil
    ) -> MarketBarSeriesKey {
        MarketBarSeriesKey(contract: apple, interval: interval, extendedHours: extended, isLive: isLive, tradeDate: day)
    }

    private struct Asked: Equatable, CustomStringConvertible {
        let venue: String
        let size: String
        let duration: String
        let runs: Bool
        var description: String { "\(venue) \(size) \(duration)\(runs ? " runs" : "")" }
    }

    @MainActor private final class Rig {
        let broker: BrokerRig
        let hub: MarketHub
        private let folder: URL

        init(_ scenario: WireScenario = WireScenarioBuilder.paperDay(), running: Int = 36, symbolPause: Double? = nil, sameQuestion: Double = 15) async throws {
            broker = try await BrokerRig.connected(
                scenario, configureClient: { @Sendable client in client.pacing.identicalHistoryCooldownSeconds = sameQuestion }
            )
            folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-once")
            var configuration = MarketHubConfiguration()
            configuration.maxRunningSeries = running
            if let symbolPause { configuration.symbolPauseSeconds = symbolPause }
            hub = MarketHub(
                broker: broker.broker, clock: broker.clock, diskStore: try DiskStore(rootDirectory: folder), configuration: configuration
            )
            await hub.start()
            _ = await broker.broker.schedule(for: AskedOnceGatewayTests.apple)
        }

        var asked: [Asked] {
            get async {
                await broker.gateway.requests(named: "HistoricalDataRequest").filter { $0.text("whatToShow") == "TRADES" }.map {
                    Asked(
                        venue: $0.group("contract")?.text("exchange") ?? "?", size: $0.text("barSizeSetting"), duration: $0.text("duration"),
                        runs: $0.flag("keepUpToDate")
                    )
                }
            }
        }

        var ended: Int { get async { await broker.gateway.requests(named: "CancelHistoricalData").count } }

        func pass(_ seconds: Double) async throws {
            let start = broker.clock.now
            try await broker.until("time has passed") { broker.clock.now.timeIntervalSince(start) >= seconds }
        }

        func ready(_ key: MarketBarSeriesKey) async throws {
            try await broker.until("candles") { hub.bars(key).isReady && !hub.isFetchingBars(key) }
        }

        /// The app waits a second before it tries again, and has struck out its running series by then. This clock passes a second in a
        /// fiftieth of one, so the Gateway takes nobody until that is done.
        func drop() async throws {
            await broker.gateway.failConnections(with: .connectionRefused("away"))
            await broker.gateway.dropConnections()
            try await broker.until("the outage") { !hub.connectionState.isConnected }
            try await broker.until("the series of before are struck out") { await broker.broker.barLines.isEmpty }
            await broker.gateway.failConnections(with: nil)
            try await broker.until("the connection") { hub.connectionState.isConnected }
        }

        func end() async {
            await hub.stop()
            await broker.end()
            try? FileManager.default.removeItem(at: folder)
        }
    }

    @Test("REH-C1: a running series goes on for five minutes after it was left, and coming back asks for nothing")
    func staysOpen() async throws {
        let rig = try await Rig()
        let key = Self.key()
        rig.hub.setNeeds([.bars(key, count: 100)], for: .tradeChart)
        try await rig.ready(key)
        let first = await rig.asked.count
        for seconds in [10.0, 200] {
            rig.hub.release(.tradeChart)
            try await rig.pass(seconds)
            rig.hub.setNeeds([.bars(key, count: 100)], for: .tradeChart)
            try await rig.pass(2)
        }
        #expect(await rig.asked.count == first)
        #expect(await rig.ended == 0)
        rig.hub.release(.tradeChart)
        try await rig.pass(330)
        try await rig.broker.until("it has ended") { await rig.ended == 1 }
        await rig.end()
    }

    @Test("REH-C1: of the series that nobody sees the oldest ends when there are too many, and all of them when a quote has no line")
    func tooMany() async throws {
        let rig = try await Rig(running: 3)
        for interval in [BarInterval.minute1, .minute5, .minute15, .minute30] {
            rig.hub.setNeeds([.bars(Self.key(interval, extended: false), count: 20)], for: .tradeChart)
            try await rig.ready(Self.key(interval, extended: false))
        }
        try await rig.broker.until("one has ended") { await rig.ended == 1 }
        #expect(rig.hub.barLeasesByKey[Self.key(.minute1, extended: false)] == nil)
        #expect(rig.hub.barLeasesByKey.count == 3)
        rig.hub.handle(.marketLineChanged(contractId: "x", line: .quote, hasLine: false))
        #expect(Set(rig.hub.barLeasesByKey.keys) == [Self.key(.minute30, extended: false)])
        await rig.end()
    }

    @Test("A series without a line that comes back within its candle is shown as it is; after the end of the candle the rest is asked for")
    func withoutLine() async throws {
        let rig = try await Rig()
        let key = Self.key(.minute5, extended: false, isLive: false), daily = Self.key(.day1, extended: false, isLive: false)
        let needs: Set<MarketNeed> = [.bars(key, count: 78), .bars(daily, count: 60)]
        rig.hub.setNeeds(needs, for: .portfolio)
        try await rig.ready(key)
        try await rig.ready(daily)
        #expect(await rig.asked.count == 2)
        rig.hub.release(.portfolio)
        try await rig.pass(10)
        rig.hub.setNeeds(needs, for: .portfolio)
        try await rig.pass(2)
        #expect(await rig.asked.count == 2)
        rig.hub.release(.portfolio)
        try await rig.pass(310)
        rig.hub.setNeeds(needs, for: .portfolio)
        try await rig.broker.until("the rest") { await rig.asked.count == 3 }
        try await rig.ready(key)
        #expect(await rig.asked.last == Asked(venue: "SMART", size: "5 mins", duration: "1800 S", runs: false))
        await rig.end()
    }

    @Test("REH-X7: after an outage the gap is asked for, from the last finished candle on, and the candles have no hole")
    func onlyTheGap() async throws {
        let rig = try await Rig()
        let key = Self.key(), hidden = Self.key(.minute1), left = Self.key(.minute15)
        rig.hub.setNeeds([.bars(left, count: 50)], for: .peek)
        try await rig.ready(left)
        rig.hub.release(.peek)
        rig.hub.setNeeds([.bars(key, count: 200)], for: .tradeChart)
        rig.hub.setNeeds([.bars(hidden, count: 200)], for: .replayBar)
        try await rig.ready(key)
        try await rig.ready(hidden)
        try await rig.pass(20)
        let before = await rig.asked.count
        try await rig.drop()
        try await rig.broker.until("the gap") { await rig.asked.count > before }
        try await rig.ready(key)
        try await rig.pass(10)
        let asked = await Array(rig.asked.dropFirst(before))
        #expect(asked.first == Asked(venue: "SMART", size: "5 mins", duration: "1800 S", runs: true), "\(before) before, then \(asked)")
        #expect(asked.count { $0.size == "5 mins" } == 1, "\(before) before, then \(asked)")
        // Out of sight, and later than what is looked at.
        try await rig.broker.until("the other") { await rig.asked.last == Asked(venue: "SMART", size: "1 min", duration: "1800 S", runs: true) }
        try await rig.ready(hidden)
        #expect(rig.hub.barLeasesByKey[left] == nil, "Nobody has asked for it again.")
        let whole = try await rig.broker.broker.bars(
            contract: Self.apple, interval: .minute5, query: BarQuery(durationTradingDays: 1), extendedHours: true, keepUpToDate: false
        )
        let shown = try #require(rig.hub.bars(key).value).filter { $0.tradeDayOffset == 0 }
        let first = try #require(shown.first).timestamp
        #expect(shown.count > 50 && shown.map(\.timestamp) == whole.filter { $0.timestamp >= first }.map(\.timestamp))
        #expect(shown.map(\.close) == whole.filter { $0.timestamp >= first }.map(\.close))
        await rig.end()
    }

    @Test("A page that changes what it needs while nothing answers has a running series after the outage")
    func changedWhileAway() async throws {
        let rig = try await Rig()
        let key = Self.key()
        rig.hub.setNeeds([.bars(key, count: 200)], for: .tradeChart)
        try await rig.ready(key)
        try await rig.pass(20)
        await rig.broker.gateway.dropConnections()
        try await rig.broker.until("the outage") { !rig.hub.connectionState.isConnected }
        rig.hub.setNeeds([.bars(key, count: 200), .quote(Self.apple)], for: .tradeChart)
        try await rig.broker.until("the connection") { rig.hub.connectionState.isConnected }
        try await rig.broker.until("the gap") { await rig.asked.filter(\.runs).count >= 2 }
        let asked = await rig.asked
        #expect(asked.filter(\.runs).count == 2, "\(asked)")
        try await rig.ready(key)
        let last = try #require(rig.hub.bars(key).value?.last)
        await rig.broker.gateway.trade("AAPL", price: last.high + 1, size: 100)
        try await rig.broker.until("the candle goes on") { (rig.hub.bars(key).value?.last?.high ?? 0) >= last.high + 1 }
        await rig.end()
    }

    @Test("REH-T16: running through a list asks for the symbol where it stops, not for those between; what Keel holds is there meanwhile")
    func throughAList() async throws {
        // Twenty seconds in place of a third of one: the clock of the rig runs fifty times as fast as the machine, which may be busy.
        let rig = try await Rig(symbolPause: 20)
        let symbols = ["AAPL", "MSFT", "NVDA", "AMD", "META", "TSLA", "SPY", "QQQ"]
        func key(_ symbol: String) throws -> MarketBarSeriesKey {
            MarketBarSeriesKey(contract: try Contract.stock(symbol), interval: .minute5, extendedHours: false, isLive: true)
        }
        // The first one is looked at for a while.
        rig.hub.setNeeds([.bars(try key("AAPL"), count: 78)], for: .tradeChart)
        try await rig.ready(try key("AAPL"))
        var changes: [Date] = []
        for symbol in symbols {
            changes.append(rig.broker.clock.now)
            let contract = try Contract.stock(symbol)
            rig.hub.setNeeds(
                [.bars(try key(symbol), count: 78), .volumeByPrice(contract, regularHoursOnly: true), .pastSessions(contract), .facts(symbol)],
                for: .tradeChart
            )
            for _ in 0..<20 { await Task.yield() }
        }
        try await rig.ready(try key("QQQ"))
        try await rig.pass(2)
        let asked = await rig.broker.gateway.requests(named: "HistoricalDataRequest").filter { $0.text("whatToShow") == "TRADES" }
            .compactMap { $0.group("contract")?.text("symbol") }
        let stood = changes.indices.dropLast().filter { changes[$0 + 1].timeIntervalSince(changes[$0]) > 19 }
        let mayAsk = Set(stood.map { symbols[$0] } + ["AAPL", "QQQ"])
        #expect(asked.first == "AAPL" && asked.last == "QQQ" && mayAsk.isSuperset(of: asked), "\(asked), may ask: \(mayAsk)")
        #expect(stood.count < symbols.count - 1, "somebody passed by quickly")
        // What stands around the candles does not ask for those that only passed by either, and comes for the last one.
        let last = try Contract.stock("QQQ")
        try await rig.broker.until("the rest of the last one") {
            rig.hub.volumeByPrice(last, regularHoursOnly: true).isReady && rig.hub.pastSessions(last).isReady && rig.hub.facts("QQQ").isReady
        }
        for name in ["HistogramDataRequest", "HistoricalDataRequest"] {
            let symbols = await rig.broker.gateway.requests(named: name).compactMap { $0.group("contract")?.text("symbol") }
            #expect(mayAsk.isSuperset(of: symbols), "\(name): \(symbols), may ask: \(mayAsk)")
        }
        // Whoever goes back to one that passed by gets all of it.
        let passed = try Contract.stock("MSFT")
        rig.hub.setNeeds([.bars(try key("MSFT"), count: 78), .volumeByPrice(passed, regularHoursOnly: true), .pastSessions(passed)], for: .tradeChart)
        try await rig.broker.until("all of one that passed by") {
            rig.hub.bars(try key("MSFT")).isReady && rig.hub.volumeByPrice(passed, regularHoursOnly: true).isReady && rig.hub.pastSessions(passed).isReady
        }
        await rig.end()
    }

    @Test("REH-T19: paging back asks for the older candles only, and the running series stays open")
    func pagingBack() async throws {
        let rig = try await Rig()
        let key = Self.key(.minute5, extended: false)
        rig.hub.setNeeds([.bars(key, count: 78)], for: .tradeChart)
        try await rig.ready(key)
        let had = try #require(rig.hub.bars(key).value)
        // The page asks for more in both ways at the same time, as it does while somebody swipes.
        rig.hub.loadOlder(key, count: 400)
        rig.hub.setNeeds([.bars(key, count: had.count + 400)], for: .tradeChart)
        try await rig.broker.until("older candles") { (rig.hub.bars(key).value?.count ?? 0) >= had.count + 400 }
        try await rig.pass(5)
        let asked = await rig.asked
        #expect(asked.count == 2 && asked.filter(\.runs).count == 1, "\(asked)")
        #expect(await rig.ended == 0)
        let bars = try #require(rig.hub.bars(key).value)
        #expect(zip(bars, bars.dropFirst()).allSatisfy { $0.timestamp < $1.timestamp })
        await rig.end()
    }

    @Test("two pages that open together ask once what a stock costs to borrow")
    func borrowFeeOnce() async throws {
        let rig = try await Rig()
        let contract = try Contract.stock("AAPL")
        async let one = rig.broker.broker.contractMetadata(for: contract)
        async let two = rig.broker.broker.contractMetadata(for: contract)
        let (first, second) = try await (one, two)
        #expect(first.borrowFeeRate != nil && first.borrowFeeRate == second.borrowFeeRate)
        let asked = await rig.broker.gateway.requests(named: "HistoricalDataRequest").filter { $0.text("whatToShow") == "FEE_RATE" }
        #expect(asked.count == 1)
        await rig.end()
    }

    @Test("REH-R8: a window that wants the candles of the chart behind it has them at once and asks for nothing")
    func fromTheChartBehind() async throws {
        // Five minutes in place of fifteen seconds between two questions that are the same, as in the next test.
        let rig = try await Rig(sameQuestion: 300)
        let chart = Self.key(), window = Self.key(isLive: false)
        rig.hub.setNeeds([.bars(chart, count: 200)], for: .tradeChart)
        try await rig.ready(chart)
        let held = try #require(rig.hub.bars(chart).value?.count), before = await rig.asked.count
        rig.hub.setNeeds([.bars(window, count: held)], for: .alertWindow)
        let start = rig.broker.clock.now
        try await rig.ready(window)
        #expect(rig.broker.clock.now.timeIntervalSince(start) < 200, "It has not waited behind the question of the chart.")
        #expect(await rig.asked.count == before)
        #expect(rig.hub.bars(window).value?.count == held)
        await rig.end()
    }

    @Test("REH-R8: a window that wants more than the chart behind it holds asks for the older candles only, and never waits behind its twin")
    func moreThanTheChart() async throws {
        // Five minutes in place of fifteen seconds between two questions that are the same: the clock of the rig runs fifty times as fast
        // as the machine, which may be busy.
        let rig = try await Rig(sameQuestion: 300)
        let chart = Self.key(), window = Self.key(isLive: false)
        rig.hub.setNeeds([.bars(chart, count: 200)], for: .tradeChart)
        try await rig.ready(chart)
        let held = try #require(rig.hub.bars(chart).value), before = await rig.asked.count
        let start = rig.broker.clock.now
        rig.hub.setNeeds([.bars(window, count: 2_880)], for: .alertWindow)
        var said: [Int] = []
        rig.hub.onChange = {
            if rig.hub.bars(window).isReady, !rig.hub.isFetchingBars(window) { said.append(rig.hub.bars(window).value?.count ?? 0) }
        }
        try await rig.ready(window)
        #expect(rig.broker.clock.now.timeIntervalSince(start) < 300, "not behind the same question")
        // The older ones, and the Early hours of their days.
        let asked = await Array(rig.asked.dropFirst(before))
        #expect(asked.map(\.venue).sorted() == ["EARLY", "SMART"] && asked.allSatisfy { !$0.runs }, "\(asked)")
        let bars = try #require(rig.hub.bars(window).value)
        #expect(bars.count >= 2_880 && bars.count > held.count && bars.last == rig.hub.bars(chart).value?.last)
        #expect(zip(bars, bars.dropFirst()).allSatisfy { $0.timestamp < $1.timestamp })
        #expect(said.allSatisfy { $0 >= 2_880 }, "whoever counts is not told that all have come before they have: \(said)")
        #expect(await rig.ended == 0)
        await rig.end()
    }

    @Test("REH-R9: a question that has left when its page is left goes on, and whoever comes back finds the answer")
    func leftOnTheWay() async throws {
        let rig = try await Rig()
        let key = Self.key(.minute1)
        rig.hub.setNeeds([.bars(key, count: 1_560)], for: .replayBar)
        try await rig.broker.until("asked") { await rig.asked.count == 1 }
        rig.hub.release(.replayBar)
        try await rig.pass(30)
        let before = await rig.asked.count
        rig.hub.setNeeds([.bars(key, count: 1_560)], for: .replayBar)
        #expect(rig.hub.bars(key).isReady)
        try await rig.pass(5)
        #expect(await rig.asked.count == before)
        #expect(await rig.ended == 0)
        await rig.end()
    }

    @Test("REH-T6: a replay of today takes the candles of the running series, and one that has none asks once for as far as its moment")
    func replayOfToday() async throws {
        let rig = try await Rig()
        let today = SessionSchedule.usEquities.tradeDate(at: rig.broker.clock.now)
        let running = Self.key(.minute1), replayed = Self.key(.minute1, isLive: false, day: today)
        rig.hub.setNeeds([.bars(running, count: 1_440)], for: .tradeChart)
        try await rig.ready(running)
        let before = await rig.asked.count
        let moment = rig.broker.clock.now.addingTimeInterval(-3_600)
        rig.hub.replayStands(at: moment)
        rig.hub.release(.tradeChart)
        rig.hub.setNeeds([.bars(replayed, count: 1_440)], for: .past)
        try await rig.ready(replayed)
        let bars = try #require(rig.hub.bars(replayed).value)
        #expect(bars.count > 100 && bars.allSatisfy { SessionSchedule.usEquities.tradeDate(at: $0.timestamp) == today })
        try await rig.pass(400)
        await rig.broker.gateway.trade("AAPL", price: try #require(bars.last).close, size: 100)
        try await rig.pass(2)
        #expect(await rig.asked.count == before)
        #expect(await rig.ended == 0, "The live series stays while today is replayed.")
        // The moment has passed the last candle that was read.
        rig.hub.replayStands(at: rig.broker.clock.now)
        try await rig.broker.until("read again") {
            rig.hub.bars(replayed).value?.last?.timestamp ?? .distantPast > (bars.last?.timestamp ?? .distantFuture)
        }
        #expect(await rig.asked.count == before)
        await rig.end()
    }

    @Test("REH-C1: the Early hour is asked for once a trade date, whoever wants it, and again when it answered nothing")
    func earlyOnce() async throws {
        let rig = try await Rig(Self.weekday())
        let broker = rig.broker.broker
        func ask(_ query: BarQuery) async throws -> BarAnswer {
            try await broker.barAnswer(contract: Self.apple, interval: .minute5, query: query, extendedHours: true, keepUpToDate: false)
        }
        await rig.broker.gateway.setEarlyHistory(isAnswering: false)
        #expect(try await ask(BarQuery(durationTradingDays: 2)).misses)
        await rig.broker.gateway.setEarlyHistory(isAnswering: true)
        try await rig.pass(20)
        let first = try await ask(BarQuery(durationTradingDays: 2))
        let count = await rig.asked.filter { $0.venue == "EARLY" }.count
        #expect(count == 2 && !first.misses)
        try await rig.pass(20)
        let again = try await ask(BarQuery(durationTradingDays: 2))
        let day = try await ask(.tradeDay(SessionSchedule.usEquities.tradeDate(at: rig.broker.clock.now)))
        #expect(await rig.asked.filter { $0.venue == "EARLY" }.count == count)
        func early(_ answer: BarAnswer) -> [Bar] { answer.bars.filter { $0.session == SessionKind.early.rawValue } }
        #expect(!early(first).isEmpty && early(first) == early(again))
        #expect(early(day) == early(first).filter { $0.tradeDayOffset == 0 })
        await rig.end()
    }

    private static func weekday() -> WireScenario {
        var scenario = WireScenarioBuilder.upgradedEvening()
        scenario.moment = TradeDate(year: 2026, month: 12, day: 23).easternDate(minuteOfDay: 630)
        return scenario
    }

    private static func weekend(_ day: Int, _ minute: Int) -> WireScenario {
        var scenario = WireScenarioBuilder.upgradedEvening()
        scenario.moment = TradeDate(year: 2026, month: 12, day: day).easternDate(minuteOfDay: minute)
        return scenario
    }

    @Test("REH-C18: at weekends the candle that runs comes from EARLY, with its opening and its volume, and on Sunday at 9:00 PM the series goes on on SMART")
    func weekendCandleRuns() async throws {
        let rig = try await Rig(Self.weekend(26, 722))
        let key = Self.key()
        rig.hub.setNeeds([.bars(key, count: 100), .quote(Self.apple)], for: .tradeChart)
        try await rig.ready(key)
        #expect(await rig.asked.filter(\.runs).map(\.venue) == ["EARLY"])
        let start = try #require(rig.hub.bars(key).value?.last)
        #expect(start.session == SessionKind.weekend.rawValue && start.volume > 0)
        await rig.broker.gateway.trade("AAPL", price: start.high + 1, size: 100)
        try await rig.broker.until("the trade is in the candle") { rig.hub.bars(key).value?.last?.high == start.high + 1 }
        let now = try #require(rig.hub.bars(key).value?.last)
        #expect(now.timestamp == start.timestamp && now.open == start.open && now.low == start.low && now.volume == start.volume + 100)

        rig.broker.clock.setNow(TradeDate(year: 2026, month: 12, day: 27).easternDate(minuteOfDay: 1_260).addingTimeInterval(3))
        try await rig.broker.until("back on SMART") { await rig.asked.filter(\.runs).last?.venue == "SMART" }
        await rig.end()
    }
}
