import Foundation
import KeelDomain
import KeelStorage
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelCore
@testable import KeelIB
@testable import KeelMock

/// `PLAN.md` `A96`: the hub of the app over the broker over the mock. What was refused, what stays empty, what failed for the moment and
/// what has grown old.
@Suite("A96: the pages ask again", .timeLimit(.minutes(1)))
@MainActor
struct PagesAskAgainTests {
    private static let apple = BrokerRig.apple
    private static let silent = "Historical Market Data Service error message:HMDS server disconnect occurred.  Attempting reconnection..."

    private struct Rig {
        let broker: BrokerRig
        let hub: MarketHub
        let folder: URL

        func asked(_ name: String) async -> Int { await broker.gateway.requests(named: name).count }

        func asked(show: String) async -> Int {
            await broker.gateway.requests(named: "HistoricalDataRequest").filter { $0.text("whatToShow") == show }.count
        }

        func waits(_ seconds: TimeInterval) async throws {
            let start = broker.clock.now
            try await broker.until("\(seconds) seconds went by") { broker.clock.now.timeIntervalSince(start) >= seconds }
        }

        /// The same for long times: the clock runs in steps of five seconds.
        @MainActor
        func waitsLong(_ seconds: TimeInterval, orUntil isDone: @MainActor () async -> Bool = { false }) async throws {
            let end = broker.clock.now.addingTimeInterval(seconds)
            while broker.clock.now < end, await !isDone() {
                broker.clock.advance(by: .seconds(5))
                try await Task.sleep(for: .milliseconds(2))
            }
        }

        func end() async {
            await hub.stop()
            await broker.end()
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func rig(
        _ scenario: WireScenario = WireScenarioBuilder.paperDay(), limits: MockGateway.Limits = .none, emptyBookSeconds: Double = 10,
        answerSeconds: Double = 1_000_000
    ) async throws -> Rig {
        let broker = try await BrokerRig.connected(scenario, limits: limits, configure: { @Sendable in $0.answerSeconds = answerSeconds })
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-again")
        var configuration = MarketHubConfiguration()
        configuration.emptyBookSeconds = emptyBookSeconds
        let hub = MarketHub(broker: broker.broker, clock: broker.clock, diskStore: try DiskStore(rootDirectory: folder), configuration: configuration)
        await hub.start()
        return Rig(broker: broker, hub: hub, folder: folder)
    }

    // MARK: - 2: order books

    @Test("IN2-2: three books without a row are opened and left, and a fourth one opens")
    func emptyBooks() async throws {
        var limits = MockGateway.Limits.none
        limits.depthLines = 3
        let rig = try await rig(limits: limits)
        let symbols = ["AAPL", "NVDA", "MSFT"]
        for symbol in symbols { await rig.broker.gateway.setBook(symbol, bids: [], asks: []) }
        rig.broker.holdsClock(true)
        for (place, symbol) in symbols.enumerated() {
            rig.hub.setNeeds([.book(try .stock(symbol))], for: .tradeBook)
            try await rig.broker.until("\(symbol) is asked for") { await rig.asked("MarketDepthRequest") == place + 1 }
        }
        let fourth = try Contract.stock("TSLA")
        rig.hub.setNeeds([.book(fourth)], for: .tradeBook)
        rig.broker.holdsClock(false)
        try await rig.broker.until("the fourth book is there") { rig.hub.book(fourth).value?.bids.isEmpty == false }
        try await rig.broker.until("only the fourth book stays open") {
            await rig.broker.gateway.openLines.filter { $0.hasPrefix("depth") }.count == 1
        }
        await rig.end()
    }

    @Test("IN2-2: a refused book has nothing to end, and is asked for anew when it is opened again")
    func refusedBook() async throws {
        let rig = try await rig()
        let nvidia = try Contract.stock("NVDA")
        await rig.broker.gateway.refuseNext("MarketDepthRequest", code: 354, text: "Requested market data is not subscribed.")
        rig.hub.setNeeds([.book(Self.apple)], for: .tradeBook)
        try await rig.broker.until("it is refused") { rig.hub.book(Self.apple).value?.note != nil }
        rig.hub.setNeeds([.book(nvidia)], for: .tradeBook)
        try await rig.broker.until("the other one is there") { rig.hub.book(nvidia).value?.bids.isEmpty == false }
        rig.hub.setNeeds([.book(Self.apple)], for: .tradeBook)
        try await rig.broker.until("the book is there now") { rig.hub.book(Self.apple).value?.bids.isEmpty == false }
        #expect(await rig.asked("MarketDepthRequest") == 3)
        await rig.end()
    }

    @Test("IN2-2: a lost socket drops the books that wait only for their end")
    func booksAfterTheSocket() async throws {
        var limits = MockGateway.Limits.none
        limits.depthLines = 3
        let rig = try await rig(limits: limits, emptyBookSeconds: 1_000_000)
        let symbols = ["AAPL", "NVDA", "MSFT"]
        for symbol in symbols { await rig.broker.gateway.setBook(symbol, bids: [], asks: []) }
        for (place, symbol) in symbols.enumerated() {
            rig.hub.setNeeds([.book(try .stock(symbol))], for: .tradeBook)
            try await rig.broker.until("\(symbol) is asked for") { await rig.asked("MarketDepthRequest") == place + 1 }
        }
        rig.hub.setNeeds([], for: .tradeBook)
        let wantedIds = Set(try symbols.map { try Contract.stock($0).id })
        try await rig.broker.until("all three books wait for their first rows to end") {
            wantedIds.isSubset(of: rig.hub.pendingUnsubscribeBookContractIds)
        }
        // The second before the next attempt is a fiftieth of one here: the Gateway takes nobody until the hub has struck out its books.
        await rig.broker.gateway.failConnections(with: .connectionRefused("away"))
        await rig.broker.gateway.dropConnections()
        try await rig.broker.until("it is away") { !rig.hub.connectionState.isConnected }
        try await rig.broker.until("the books are struck out") { await rig.broker.broker.depthLines.isEmpty }
        await rig.broker.gateway.failConnections(with: nil)
        try await rig.broker.until("it is back") { rig.hub.connectionState.isConnected }
        #expect(await rig.asked("MarketDepthRequest") == 3, "nobody wants them any more")
        await rig.end()
    }

    @Test("A131: an empty book still in its grace period is dropped when the socket breaks")
    func emptyBookInGraceDroppedOnLostSocket() async throws {
        var limits = MockGateway.Limits.none
        limits.depthLines = 3
        let rig = try await rig(limits: limits, emptyBookSeconds: 1_000_000)
        await rig.broker.gateway.setBook("AAPL", bids: [], asks: [])
        rig.hub.setNeeds([.book(Self.apple)], for: .tradeBook)
        try await rig.broker.until("AAPL is asked for") { await rig.asked("MarketDepthRequest") == 1 }
        rig.hub.setNeeds([], for: .tradeBook)
        await rig.broker.gateway.failConnections(with: .connectionRefused("away"))
        await rig.broker.gateway.dropConnections()
        try await rig.broker.until("it is away") { !rig.hub.connectionState.isConnected }
        try await rig.waits(1)
        await rig.broker.gateway.failConnections(with: nil)
        try await rig.broker.until("it is back") { rig.hub.connectionState.isConnected }
        try await rig.waits(1)
        #expect(await rig.asked("MarketDepthRequest") == 1, "nobody wants it any more")
        await rig.end()
    }

    // MARK: - 3: the readers of a running series, through the hub

    @Test("IN2-3: a live chart that was refused and then left does not end the series of an alert")
    func chartLeavesTheAlert() async throws {
        let rig = try await rig()
        _ = await rig.broker.broker.schedule(for: Self.apple)
        let key = MarketBarSeriesKey(contract: Self.apple, interval: .minute5, extendedHours: true, isLive: true)
        await rig.broker.gateway.refuseNext("HistoricalDataRequest", code: 162, text: "Historical Market Data Service error message:No market data permissions for NASDAQ STK")
        rig.hub.setNeeds([.bars(key, count: 20)], for: .tradeChart)
        try await rig.broker.until("the chart is refused") { rig.hub.bars(key).error != nil }
        // The alert opens a series of its own.
        _ = try await rig.broker.broker.bars(
            contract: Self.apple, interval: .minute5, query: BarQuery(durationTradingDays: 10), extendedHours: true, keepUpToDate: true
        )
        rig.hub.setNeeds([], for: .tradeChart)
        try await rig.waits(30)
        #expect(await rig.broker.broker.barLines.values.map(\.readers) == [1])
        let gateway = rig.broker.gateway
        try await rig.broker.after({ @Sendable in await gateway.trade("AAPL", price: 224) }) {
            if case .liveBarUpdated(_, .minute5, true, _) = $0 { true } else { nil }
        }
        await rig.end()
    }

    // MARK: - 4: a refusal is an answer

    @Test("IN2-4: the history is silent and the last chart is refused for good: the others are asked at once")
    func refusalEndsTheSilence() async throws {
        let rig = try await rig()
        let symbols = ["AAPL", "NVDA"]
        let keys = try symbols.map { MarketBarSeriesKey(contract: try .stock($0), interval: .day1, extendedHours: false, isLive: false) }
        for symbol in symbols { _ = await rig.broker.broker.schedule(for: try .stock(symbol)) }
        await rig.broker.gateway.refuseNext("HistoricalDataRequest", code: 162, text: Self.silent)
        rig.hub.setNeeds([.bars(keys[0], count: 20)], for: .tradeChart)
        try await rig.broker.until("the first one waits") { rig.hub.waitsForHistory(keys[0]) }
        // The one asked for last tries for all, and is refused for good.
        await rig.broker.gateway.refuseNext("HistoricalDataRequest", code: 162, text: "Historical Market Data Service error message:No market data permissions for NYSE STK")
        rig.hub.setNeeds([.bars(keys[1], count: 20)], for: .peek)
        try await rig.broker.until("the second one is refused") { rig.hub.bars(keys[1]).error.map { !MarketHub.isSilence($0) } == true }
        let refusedAt = rig.broker.clock.now
        try await rig.broker.until("the other one is there") { rig.hub.bars(keys[0]).isReady }
        // The rule of fifteen seconds for the same question is off here.
        #expect(rig.broker.clock.now.timeIntervalSince(refusedAt) < 30)
        #expect(rig.hub.historySilence == nil)
        #expect(await rig.asked(show: "TRADES") == 3)
        await rig.end()
    }

    // MARK: - 6: the mark of an option

    private static func quote(_ option: Contract, mark: Double?) -> BrokerEvent {
        .quoteUpdated(contractId: option.id, quote: Quote(symbol: option.symbol, last: 2.9, bid: 2.8, ask: 3.2, markPrice: mark))
    }

    @Test("IN2-6: an option that is opened again has the mark of its new line, not the model price of the last visit", arguments: [false, true])
    func markOfTheLastVisit(_ isLost: Bool) async throws {
        let (scenario, expiry) = try ShownAsItIsTests.optionScenario()
        let rig = try await rig(scenario)
        let option = try Contract.option(underlying: "MSFT", expiry: expiry, strike: 400, right: .call)
        let greeks = OptionGreeks(impliedVolatility: 0.4, delta: 0.5, gamma: 0.01, theta: -0.1, vega: 0.2, optionPrice: 5)
        rig.hub.handle(.optionGreeksUpdated(contract: option, greeks: greeks))
        // The model tick is older than a quote that brings its own mark.
        rig.hub.handle(Self.quote(option, mark: 3))
        #expect(rig.hub.quote(option).value?.markPrice == 3)
        #expect(rig.hub.quote(option).value?.greeks?.delta == 0.5)
        if isLost {
            await rig.broker.gateway.dropConnections()
            try await rig.broker.until("it is away") { !rig.hub.connectionState.isConnected }
            try await rig.broker.until("it is back") { rig.hub.connectionState.isConnected }
        } else {
            rig.hub.setNeeds([.quote(option)], for: .orderWindow)
            rig.hub.setNeeds([], for: .orderWindow)
            try await rig.waits(5)
        }
        rig.hub.handle(Self.quote(option, mark: nil))
        #expect(rig.hub.quote(option).value?.markPrice == nil)
        #expect(rig.hub.quote(option).value?.greeks == nil)
        rig.hub.handle(.optionGreeksUpdated(contract: option, greeks: greeks))
        #expect(rig.hub.quote(option).value?.markPrice == 5)
        await rig.end()
    }

    // MARK: - 9: what failed for the moment

    @Test("IN2-X1: volatility that failed for the moment is asked again; the reason is named meanwhile")
    func volatilityAgain() async throws {
        let rig = try await rig()
        _ = try await rig.broker.broker.contractMetadata(for: Self.apple)
        await rig.broker.gateway.refuseNext("HistoricalDataRequest", code: 162, text: Self.silent)
        let start = rig.broker.clock.now
        rig.hub.setNeeds([.volatility(Self.apple, kind: .implied, lastDays: 252)], for: .optionChain)
        try await rig.broker.until("the reason is there") { rig.hub.volatilityRefusal(Self.apple, kind: .implied) != nil }
        try await rig.broker.until("the history is there") { (rig.hub.volatility(Self.apple, kind: .implied).value?.count ?? 0) > 100 }
        #expect(rig.hub.volatilityRefusal(Self.apple, kind: .implied) == nil)
        #expect(rig.broker.clock.now.timeIntervalSince(start) >= 15)
        #expect(await rig.asked(show: "OPTION_IMPLIED_VOLATILITY") == 2)
        #expect(rig.hub.questions.waiting.isEmpty)
        await rig.end()
    }

    @Test("IN2-X1: expiries that failed for the moment come by themselves, and a refusal for good is not asked again", arguments: [true, false])
    func expiriesAgain(_ isForNow: Bool) async throws {
        let rig = try await rig(answerSeconds: 100)
        _ = try await rig.broker.broker.contractMetadata(for: Self.apple)
        if isForNow {
            await rig.broker.gateway.interruptNext("SecDefOptParamsRequest", .silence)
        } else {
            await rig.broker.gateway.refuseNext("SecDefOptParamsRequest", code: 321, text: "Error validating request")
        }
        rig.hub.setNeeds([.expirations("AAPL")], for: .optionChain)
        try await rig.broker.until("it is refused") { rig.hub.expirations("AAPL").error != nil }
        if isForNow {
            try await rig.broker.until("they are there") { rig.hub.expirations("AAPL").value?.isEmpty == false }
        } else {
            try await rig.waitsLong(700)
            #expect(rig.hub.expirations("AAPL").error != nil)
        }
        #expect(await rig.asked("SecDefOptParamsRequest") == (isForNow ? 2 : 1))
        await rig.end()
    }

    @Test("IN2-X1: the pauses grow, and nobody asks for a page that was left")
    func pauses() async throws {
        #expect([1, 2, 3, 9].map(QuestionsAgain.pause(afterTrials:)) == [15, 60, 300, 300])
        let rig = try await rig()
        await rig.broker.gateway.refuseNext("HistogramDataRequest", code: 162, text: Self.silent)
        rig.hub.setNeeds([.volumeByPrice(Self.apple, regularHoursOnly: true)], for: .tradeChart)
        try await rig.broker.until("it is refused") { rig.hub.volumeByPrice(Self.apple, regularHoursOnly: true).error != nil }
        rig.hub.setNeeds([], for: .tradeChart)
        try await rig.waits(120)
        #expect(await rig.asked("HistogramDataRequest") == 1)
        #expect(rig.hub.questions.waiting.isEmpty)
        await rig.end()
    }

    @Test("IN2-X1: a word that the history farm is back asks at once")
    func farmIsBack() async throws {
        let rig = try await rig()
        await rig.broker.gateway.notify(2_105, "HMDS data farm connection is broken:ushmds")
        try await rig.broker.until("the farm is away") { rig.hub.questions.farms["ushmds"] == .broken }
        // Three trials that ask for nothing while the farm is away (`A110`): the next one is five minutes away.
        rig.hub.setNeeds([.volumeByPrice(Self.apple, regularHoursOnly: true)], for: .tradeChart)
        try await rig.broker.until("it failed three times") { rig.hub.questions.waiting.values.first?.trials == 3 }
        let failedAt = rig.broker.clock.now
        await rig.broker.gateway.notify(2_106, "HMDS data farm connection is OK:ushmds")
        try await rig.broker.until("it is there") { rig.hub.volumeByPrice(Self.apple, regularHoursOnly: true).isReady }
        #expect(rig.broker.clock.now.timeIntervalSince(failedAt) < 300)
        #expect(await rig.asked("HistogramDataRequest") == 1)
        await rig.end()
    }

    // MARK: - 10: volume by price

    @Test("IN2-X2: volume by price in sight is renewed after a quarter of an hour, and keeps the last answer when that fails")
    func volumeByPriceIsRenewed() async throws {
        let rig = try await rig()
        rig.hub.setNeeds([.volumeByPrice(Self.apple, regularHoursOnly: true)], for: .tradeChart)
        try await rig.broker.until("it is there") { rig.hub.volumeByPrice(Self.apple, regularHoursOnly: true).isReady }
        let start = rig.broker.clock.now
        await rig.broker.gateway.refuseNext("HistogramDataRequest", code: 162, text: Self.silent)
        try await rig.waitsLong(1_200) { await rig.asked("HistogramDataRequest") == 2 }
        #expect(await rig.asked("HistogramDataRequest") == 2)
        #expect(rig.broker.clock.now.timeIntervalSince(start) >= 900)
        #expect(rig.hub.volumeByPrice(Self.apple, regularHoursOnly: true).isReady)
        try await rig.broker.until("and once more") { await rig.asked("HistogramDataRequest") == 3 }
        try await rig.broker.until("the new answer is there") { rig.hub.questions.waiting.isEmpty }
        // Out of sight nothing is asked.
        rig.hub.isScanInSight = { _ in false }
        try await rig.waitsLong(1_800)
        #expect(await rig.asked("HistogramDataRequest") == 3)
        rig.hub.isScanInSight = { _ in true }
        try await rig.broker.until("it is in sight again") { await rig.asked("HistogramDataRequest") == 4 }
        await rig.end()
    }

    @Test("IN2-X2: a new trade date renews volume by price at once")
    func volumeByPriceOfTheNewDay() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        scenario.moment = TradeDate(year: 2026, month: 12, day: 3).easternDate(minuteOfDay: 19 * 60 + 58)
        let rig = try await rig(scenario)
        rig.hub.setNeeds([.volumeByPrice(Self.apple, regularHoursOnly: true)], for: .tradeChart)
        try await rig.broker.until("it is there") { rig.hub.volumeByPrice(Self.apple, regularHoursOnly: true).isReady }
        let start = rig.broker.clock.now
        try await rig.broker.until("it was asked again") { await rig.asked("HistogramDataRequest") == 2 }
        #expect(rig.broker.clock.now.timeIntervalSince(start) < 600)
        await rig.end()
    }
}
