import Foundation
import KeelDomain
import KeelStorage
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelCore
@testable import KeelIB
@testable import KeelMock

/// `PLAN.md` `A218`: IBKR refuses the candles because it counts another session of the login. The hub of the app over the broker over the mock.
@Suite("A218: the login is in use elsewhere, and the candles come again by themselves", .timeLimit(.minutes(2)))
@MainActor
struct CandlesTakenElsewhereA218Tests {
    private static let apple = MarketBarSeriesKey(contract: BrokerRig.apple, interval: .minute5, isLive: true)
    private static let minutes = MarketBarSeriesKey(contract: BrokerRig.apple, interval: .minute1, isLive: true)
    private static let halves = MarketBarSeriesKey(contract: BrokerRig.apple, interval: .minute30, isLive: true)
    private static let days = MarketBarSeriesKey(contract: BrokerRig.apple, interval: .day1)
    private static let all: [(key: MarketBarSeriesKey, surface: MarketSurface)] = [
        (apple, .tradeChart), (minutes, .chartsGrid), (halves, .portfolioGallery), (days, .condition),
    ]

    private struct Rig {
        let broker: BrokerRig
        let hub: MarketHub
        let folder: URL
        var gateway: MockGateway { broker.gateway }

        @MainActor
        func shows(_ key: MarketBarSeriesKey?, on surface: MarketSurface) {
            hub.setNeeds(key.map { [.bars($0, count: 40)] } ?? [], for: surface)
        }

        /// The questions for candles, without those for the trading days.
        func questions() async -> Int {
            await gateway.requests(named: "HistoricalDataRequest").count { $0.text("whatToShow") != "SCHEDULE" }
        }

        @MainActor
        func runs(_ key: MarketBarSeriesKey, at price: Double, _ way: String) async throws {
            try await broker.until("\(way): the candles go on") {
                await gateway.trade(key.contract.symbol, price: price)
                return hub.bars(key).value?.last?.close == price
            }
        }

        func passes(_ seconds: TimeInterval) async throws {
            let end = broker.clock.now.addingTimeInterval(seconds)
            try await broker.until("\(Int(seconds)) seconds later") { broker.clock.now >= end }
        }

        func end() async {
            await hub.stop()
            await broker.end()
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func rig(keepsCandles: Bool = false) async throws -> Rig {
        let broker = try await BrokerRig.connected(configure: { @Sendable in $0.answerSeconds = 1_000_000 })
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-elsewhere")
        let hub = try hub(broker, folder, keepsCandles: keepsCandles)
        await hub.start()
        return Rig(broker: broker, hub: hub, folder: folder)
    }

    private func hub(_ broker: BrokerRig, _ folder: URL, keepsCandles: Bool) throws -> MarketHub {
        let disk = try DiskStore(rootDirectory: folder)
        return MarketHub(
            broker: broker.broker, clock: broker.clock, diskStore: disk, configuration: .ofTheApp,
            candles: keepsCandles ? CandleStore(diskStore: disk, source: .ibkr, clock: broker.clock) : nil
        )
    }

    @Test("Four charts get nothing: one of them asks for all after growing pauses, and all have their candles once IBKR gives them again")
    func oneAsksForAll() async throws {
        let rig = try await rig()
        await rig.gateway.takeHistory(of: nil, all: true)
        for one in Self.all { rig.shows(one.key, on: one.surface) }
        try await rig.broker.until("all are refused") { Self.all.allSatisfy { rig.hub.isTakenElsewhere($0.key) } }
        for one in Self.all {
            let error = try #require(rig.hub.bars(one.key).error)
            #expect(MarketHub.isTakenElsewhere(error))
        }
        let first = await rig.questions()
        try await rig.passes(480)
        let more = await rig.questions() - first
        // 15, 30, 60, 120, 240 seconds: five trials in eight minutes, and a question can be asked in two parts.
        #expect((3...10).contains(more), "\(more) questions in eight minutes for four charts")
        await rig.gateway.takeHistory(of: nil)
        let began = rig.broker.clock.now
        try await rig.broker.until("all have their candles") { Self.all.allSatisfy { rig.hub.bars($0.key).isReady } }
        #expect(rig.broker.clock.now.timeIntervalSince(began) < 320, "One pause at most, for all of them together.")
        #expect(Self.all.allSatisfy { !rig.hub.isTakenElsewhere($0.key) } && rig.hub.takenHistory.timer == nil)
        try await rig.runs(Self.apple, at: 231, "afterwards")
        let settled = await rig.questions()
        try await rig.passes(400)
        #expect(await rig.questions() - settled <= 1, "Nobody goes on asking.")
        await rig.end()
    }

    @Test("The prices come back first: the charts are tried at once, and not at the end of a long pause")
    func pricesFirst() async throws {
        let rig = try await rig()
        rig.hub.setNeeds([.quote(BrokerRig.apple)], for: .tradeQuoteHeader)
        try await rig.broker.until("there is a price") { rig.hub.quote(BrokerRig.apple).value?.last != nil }
        await rig.gateway.compete(true)
        await rig.gateway.takeHistory(of: nil, all: true)
        rig.shows(Self.apple, on: .tradeChart)
        rig.shows(Self.minutes, on: .chartsGrid)
        try await rig.broker.until("the prices are paused, and the pauses are long") {
            rig.hub.standstills.isDataTaken && rig.hub.takenHistory.trials >= 5
        }
        await rig.gateway.takeHistory(of: nil)
        await rig.gateway.compete(false)
        let began = rig.broker.clock.now
        try await rig.broker.until("both have candles") { rig.hub.bars(Self.apple).isReady && rig.hub.bars(Self.minutes).isReady }
        #expect(!rig.hub.standstills.isDataTaken)
        #expect(rig.broker.clock.now.timeIntervalSince(began) < 60, "\(rig.broker.clock.now.timeIntervalSince(began)) seconds")
        await rig.end()
    }

    @Test("A running chart that IBKR ends keeps its candles and goes on when the prices are back")
    func runningOneGoesOn() async throws {
        let rig = try await rig()
        rig.hub.setNeeds([.quote(BrokerRig.apple)], for: .tradeQuoteHeader)
        rig.shows(Self.apple, on: .tradeChart)
        try await rig.runs(Self.apple, at: 231, "before")
        await rig.gateway.compete(true)
        await rig.gateway.takeHistory(of: nil, all: true)
        try await rig.broker.until("it was asked for again and again") { await rig.broker.broker.barLines.values.first?.endings ?? 0 >= 4 }
        #expect(rig.hub.bars(Self.apple).isReady)
        try await rig.broker.until("the prices are paused") { rig.hub.standstills.isDataTaken }
        await rig.gateway.takeHistory(of: nil)
        await rig.gateway.compete(false)
        let began = rig.broker.clock.now
        try await rig.broker.until("it is asked for") { await rig.broker.broker.barLines.values.first?.waitsToAsk == false }
        #expect(rig.broker.clock.now.timeIntervalSince(began) < 60)
        try await rig.runs(Self.apple, at: 231.5, "afterwards")
        await rig.end()
    }

    @Test("Candles that Keel has kept stay on the chart, and only their end is missing")
    func keptOnesStay() async throws {
        let rig = try await rig(keepsCandles: true)
        rig.shows(Self.halves, on: .tradeChart)
        try await rig.broker.until("the candles are there and kept") {
            guard rig.hub.bars(Self.halves).isReady else { return false }
            return try await rig.hub.candles?.size() ?? 0 > 0
        }
        await rig.hub.stop()
        await rig.gateway.takeHistory(of: nil, all: true)
        let next = try hub(rig.broker, rig.folder, keepsCandles: true)
        await next.start()
        next.setNeeds([.bars(Self.halves, count: 40)], for: .tradeChart)
        try await rig.broker.until("refused") { next.isTakenElsewhere(Self.halves) }
        #expect(next.bars(Self.halves).isWaiting && !next.keptBars(Self.halves).isEmpty)
        try await rig.passes(200)
        #expect(next.isTakenElsewhere(Self.halves) && !next.keptBars(Self.halves).isEmpty)
        await rig.gateway.takeHistory(of: nil)
        try await rig.broker.until("whole again") { next.bars(Self.halves).isReady }
        #expect(!next.isTakenElsewhere(Self.halves))
        await next.stop()
        await rig.end()
    }

    @Test("One symbol stays refused while others are answered: it is not asked for with every answer")
    func oneStaysRefused() async throws {
        let rig = try await rig()
        await rig.gateway.takeHistory(of: ["AAPL"])
        rig.shows(Self.apple, on: .tradeChart)
        try await rig.broker.until("refused") { rig.hub.isTakenElsewhere(Self.apple) }
        let nvidia = try await rig.broker.broker.contractMetadata(for: Contract.stock("NVDA")).contract
        func ofApple() async -> Int {
            await rig.gateway.requests(named: "HistoricalDataRequest").count { $0.group("contract")?.text("symbol") == "AAPL" }
        }
        let before = await ofApple()
        let began = rig.broker.clock.now
        for interval in [BarInterval.minute1, .minute5, .minute15, .minute30, .day1, .week1] {
            let key = MarketBarSeriesKey(contract: nvidia, interval: interval)
            rig.shows(key, on: .chartsGrid)
            try await rig.broker.until("NVDA \(interval)") { rig.hub.bars(key).isReady }
        }
        let asked = await ofApple() - before
        let trials = rig.hub.takenHistory.trials
        #expect(asked <= 2 * (trials + 2), "\(asked) questions, \(trials) trials in \(rig.broker.clock.now.timeIntervalSince(began)) seconds")
        #expect(rig.hub.isTakenElsewhere(Self.apple))
        await rig.end()
    }

    @Test("Whoever leaves the chart and opens it again does not wait for the end of the pause; a chart that nobody looks at is not asked for")
    func openedAgain() async throws {
        let rig = try await rig()
        await rig.gateway.takeHistory(of: nil, all: true)
        rig.shows(Self.apple, on: .tradeChart)
        try await rig.broker.until("the pauses are long") { rig.hub.takenHistory.trials >= 4 }
        rig.shows(nil, on: .tradeChart)
        try await rig.passes(300)
        let left = await rig.questions()
        try await rig.passes(400)
        #expect(await rig.questions() == left && rig.hub.takenHistory.timer == nil)
        await rig.gateway.takeHistory(of: nil)
        rig.shows(Self.apple, on: .tradeChart)
        try await rig.broker.until("there at once") { rig.hub.bars(Self.apple).isReady }
        await rig.end()
    }
}
