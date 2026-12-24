import Foundation
import KeelDomain
import KeelStorage
import KeelWire
import Testing
@testable import KeelCore
@testable import KeelIB
@testable import KeelMock

/// The store over the broker over the mock: a question that is on its way is joined, and one that was answered is used.
@Suite("A82: an answer that came is used", .timeLimit(.minutes(1)))
@MainActor
struct PaidForAndUsedTests {
    private static let apple = try! Contract.stock("AAPL")

    private static func key(_ interval: BarInterval, isLive: Bool) -> MarketBarSeriesKey {
        MarketBarSeriesKey(contract: apple, interval: interval, extendedHours: false, isLive: isLive)
    }

    private struct Rig {
        let broker: BrokerRig
        let hub: MarketHub
        let candles: CandleStore
        let folder: URL

        /// The questions for the candles of one size that reached the Gateway.
        func questions(_ size: String) async -> Int {
            await broker.gateway.requests(named: "HistoricalDataRequest").filter {
                $0.text("whatToShow") == "TRADES" && $0.text("barSizeSetting") == size
            }.count
        }

        func end() async {
            await broker.end()
            await candles.close()
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private nonisolated static func connected(atOnce: Int, inTenMinutes: Int = 100_000) async throws -> BrokerRig {
        try await BrokerRig.connected(configureClient: {
            $0.pacing.maxLargerHistoryAtOnce = atOnce
            $0.pacing.maxLargerHistoryPer10Min = inTenMinutes
            // The clock runs far ahead of the test: an open question keeps its place.
            $0.pacing.openHistorySeconds = 1_000_000
        })
    }

    private func rig(atOnce: Int = 8) async throws -> Rig {
        let broker = try await Self.connected(atOnce: atOnce)
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-paid")
        let disk = try DiskStore(rootDirectory: folder)
        let candles = CandleStore(diskStore: disk, source: .ibkr, clock: broker.clock)
        let hub = MarketHub(broker: broker.broker, clock: broker.clock, diskStore: disk, candles: candles)
        await hub.start()
        // The hours are known, so nothing but the candles is asked for from here on.
        _ = await broker.broker.schedule(for: Self.apple)
        return Rig(broker: broker, hub: hub, candles: candles, folder: folder)
    }

    @Test("The same candles wanted again while the question is on its way: one question, and it is not taken back")
    func joins() async throws {
        let rig = try await rig()
        let key = Self.key(.minute5, isLive: true)
        await rig.broker.gateway.hang()
        rig.hub.setNeeds([.bars(key, count: 20)], for: .tradeChart)
        try await rig.broker.until("the question has left") { await rig.questions("5 mins") == 1 }
        rig.hub.setNeeds([.bars(key, count: 30)], for: .tradeChart)
        rig.hub.setNeeds([.bars(key, count: 20)], for: .replay)
        await rig.broker.gateway.resume()
        try await rig.broker.until("the candles are there") { (rig.hub.bars(key).value?.count ?? 0) >= 30 }
        #expect(await rig.questions("5 mins") == 1)
        #expect(await rig.broker.gateway.requests(named: "CancelHistoricalData").isEmpty)
        await rig.end()
    }

    @Test("An answer that comes after everybody has left is kept with the finished candles")
    func kept() async throws {
        let rig = try await rig()
        let key = Self.key(.day1, isLive: false)
        await rig.broker.gateway.hang()
        rig.hub.setNeeds([.bars(key, count: 60)], for: .tradeChart)
        try await rig.broker.until("the question has left") { await rig.questions("1 day") == 1 }
        rig.hub.setNeeds([], for: .tradeChart)
        // Longer than a series is held for somebody who may come back.
        let left = rig.broker.clock.now
        try await rig.broker.until("time has passed") { rig.broker.clock.now.timeIntervalSince(left) > 60 }
        await rig.broker.gateway.resume()
        let series = CandleSeriesID(contract: Self.apple, interval: .day1, extendedHours: false)
        try await rig.broker.until("they are kept") { try await rig.candles.days(series, count: 100).count >= 50 }
        await rig.end()
    }

    @Test("Another symbol: what has not left is taken back, and the new one does not wait behind it")
    func anotherSymbol() async throws {
        let rig = try await rig(atOnce: 1)
        func key(_ symbol: String, _ interval: BarInterval) throws -> MarketBarSeriesKey {
            MarketBarSeriesKey(contract: try .stock(symbol), interval: interval, extendedHours: false, isLive: false)
        }
        _ = await rig.broker.broker.schedule(for: try .stock("NVDA"))
        _ = await rig.broker.broker.schedule(for: try .stock("MSFT"))
        await rig.broker.gateway.hang()
        rig.hub.setNeeds([.bars(try key("AAPL", .day1), count: 60)], for: .chartsSet)
        try await rig.broker.until("the place is taken") { await rig.questions("1 day") == 1 }
        rig.hub.setNeeds([.bars(try key("AAPL", .hour1), count: 20)], for: .past)
        try await rig.broker.until("one waits") { await rig.broker.client.pacing.queuedHistoricalRequestCount == 1 }
        rig.hub.setNeeds([.bars(try key("NVDA", .minute5), count: 20)], for: .tradeChart)
        try await rig.broker.until("two wait") { await rig.broker.client.pacing.queuedHistoricalRequestCount == 2 }
        rig.hub.setNeeds([.bars(try key("MSFT", .minute15), count: 20)], for: .tradeChart)
        try await rig.broker.until("NVDA is taken back") {
            let isWanted = rig.hub.isFetchingBars(try key("NVDA", .minute5))
            return await rig.broker.client.pacing.queuedHistoricalRequestCount == 2 && !isWanted
        }
        await rig.broker.gateway.resume()
        try await rig.broker.until("both are there") {
            let isShown = rig.hub.bars(try key("MSFT", .minute15)).isReady
            return await rig.questions("1 hour") == 1 && isShown
        }
        let order = await rig.broker.gateway.requests(named: "HistoricalDataRequest").filter { $0.text("whatToShow") == "TRADES" }
            .compactMap { $0.text("barSizeSetting") }
        #expect(order == ["1 day", "15 mins", "1 hour"], "What is in front goes first, and NVDA never left.")
        await rig.end()
    }

    @Test("The option chain waits for no history: expirations, strikes and quotes are there while a place in the queue is minutes away")
    func chainWithoutHistory() async throws {
        let rig = try await Self.connected(atOnce: 8, inTenMinutes: 240)
        // The hours of today are known; from here on the history answers nobody.
        _ = await rig.broker.schedule(for: Self.apple)
        for n in 0..<240 {
            try await rig.client.pacing.acquireHistoricalSlot(IBHistoricalPacingDescriptor(sameTargetKey: "x\(n)", identicalKey: "x\(n)", isSmall: false))
        }
        let expirations = try await rig.broker.optionExpirations(underlying: "AAPL")
        let month = try #require(expirations.first { $0.dte >= 7 })
        let chain = try await rig.broker.optionChain(underlying: "AAPL", expiryId: month.id).chain
        let atTheMoney = try Contract.option(underlying: "AAPL", expiry: month.id, strike: chain.rows[chain.atmIndex].strike, right: .call)
        let quote = try #require(await rig.broker.quoteOnce(of: atTheMoney))
        #expect(quote.bid != nil && (quote.greeks?.impliedVolatility ?? 0) > 0)
        #expect(await rig.client.pacing.queuedHistoricalRequestCount == 0)
        #expect(await rig.gateway.requests(named: "HistoricalDataRequest").allSatisfy { $0.text("whatToShow") == "SCHEDULE" })
        await rig.end()
    }

    @Test("Hours that read alike are asked for once")
    func hoursOnce() async throws {
        let broker = try await BrokerRig.connected()
        for symbol in ["AAPL", "NVDA", "MSFT", "TSLA"] { _ = await broker.broker.schedule(for: try .stock(symbol)) }
        func asked() async -> Int { await broker.gateway.requests(named: "HistoricalDataRequest").count { $0.text("whatToShow") == "SCHEDULE" } }
        #expect(await asked() == 1)
        // The past days of each of them, all hours and the regular ones: only all hours are still to be asked for, once.
        var days: [[HistoricalDaySchedule]] = []
        for symbol in ["AAPL", "NVDA", "MSFT"] { days.append(try await broker.broker.tradingSchedule(for: try .stock(symbol), lastDays: 35)) }
        #expect(days.allSatisfy { $0 == days[0] && $0.count >= 20 && $0.contains { $0.tradingIntervals != $0.liquidIntervals } })
        #expect(await asked() == 2)
        await broker.end()
    }
}
