import Foundation
import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelStorage
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelCore

/// `PLAN.md` `A121`, points 3 to 5: what the mock says too much or not at all, and what the first hours at the paper Gateway showed.
@Suite("A121: the mock, and the first hours at the paper Gateway", .timeLimit(.minutes(2)))
struct FirstHoursOnPaperTests {
    private static let index = try! Contract.index("SPX")

    /// The last quote that the broker told.
    private func quote(_ rig: BrokerRig, _ contract: Contract) async -> Quote? {
        await rig.log.all.reversed().lazy.compactMap { if case .quoteUpdated(contract.id, let quote) = $0 { quote } else { nil } }.first
    }

    // MARK: - The Mock

    @Test("alerts-12: after an outage that kept the lines, each says once where it stands, a pause of the trading included")
    func keptLinesSpeak() async throws {
        let rig = try await BrokerRig.connected()
        await rig.broker.subscribeQuotes([BrokerRig.apple])
        try await rig.until("a price") { await quote(rig, BrokerRig.apple)?.last != nil }
        await rig.gateway.loseServer()
        try await rig.until("away") { await !rig.broker.connectionState().isConnected }
        await rig.gateway.halt("AAPL")
        await rig.gateway.restoreServer(keepingData: true)
        try await rig.until("it is known to be halted") { await quote(rig, BrokerRig.apple)?.isHaltedNow == true }
        await rig.end()
    }

    @Test("trade-18: every candle of an index is sent once, and a stock keeps its Early hour", arguments: [("SPX", true), ("AAPL", false)])
    func candlesOnce(_ symbol: String, _ isIndex: Bool) async throws {
        let rig = try await BrokerRig.connected()
        let bars = try await rig.broker.bars(
            contract: isIndex ? Self.index : BrokerRig.apple, interval: .minute5, query: BarQuery(durationTradingDays: 3), extendedHours: true, keepUpToDate: false
        )
        #expect(!bars.isEmpty)
        #expect(Set(bars.map(\.timestamp)).count == bars.count && bars.map(\.timestamp) == bars.map(\.timestamp).sorted())
        #expect(bars.contains { $0.session == SessionKind.early.rawValue } == !isIndex)
        await rig.end()
    }

    @Test("trade-19: before the bell a stock has no open, no high and no low of its day", arguments: [(9, 0, false), (10, 30, true)])
    func noRangeBeforeTheBell(_ hour: Int, _ minute: Int, _ hasRange: Bool) async throws {
        var scenario = WireScenarioBuilder.paperDay()
        scenario.moment = TradeDate(year: 2026, month: 12, day: 22).easternDate(hour: hour, minute: minute)
        let rig = await MockGatewayRig(scenario)
        try await rig.client.connect()
        let events = try await rig.heard {
            _ = try await rig.client.subscribeMarketData(target: IBSubscriptionTarget(wireContract: IBContractMapper.wire(BrokerRig.apple), contractId: BrokerRig.apple.id))
        }
        let ticks = Set(events.compactMap { if case .tickPrice(let tick) = $0 { Int(tick.tickType) } else { nil } })
        #expect(ticks.isSuperset(of: [1, 2, 4, 9]))
        #expect(ticks.intersection([6, 7, 14]) == (hasRange ? [6, 7, 14] : []))
        await rig.end()
    }

    // MARK: - The First Hours

    @Test("The exchanges behind a letter are asked for with a stock, and not with an option")
    func noMapOfAnOption() async throws {
        let rig = try await BrokerRig.connected()
        let expiries = try await rig.broker.optionExpirations(underlying: "AAPL")
        let expiry = try #require(expiries.first { $0.dte >= 7 })
        let chain = try await rig.broker.optionChain(underlying: "AAPL", expiryId: expiry.id).chain
        let option = try #require(chain.rows[chain.atmIndex].contract(.call))
        await rig.broker.subscribeQuotes([option])
        try await rig.until("a price of the option") { await quote(rig, option)?.bid != nil }
        await rig.broker.subscribeQuotes([BrokerRig.apple])
        try await rig.until("the names of the exchanges") { await rig.gateway.requests(named: "SmartComponentsRequest").count == 1 }
        #expect(await rig.gateway.requests(named: "SmartComponentsRequest").allSatisfy { $0.text("bboExchange") != MockGateway.exchangesOfOptions })
        await rig.end()
    }

    @Test("A connection that breaks is written with the number of the system's error, and one that just ends without")
    func codeOfTheError() async throws {
        let room = try LoggedGatewayTests.Room()
        let rig = try await BrokerRig.connected(configure: { $0.autoReconnect = false }, keelLog: room.writer.log)
        await rig.gateway.breakConnections(with: .ended(system: "posix 54"))
        try await rig.until("lost") { room.lines(.gateway, "lost").count == 1 }
        #expect(room.lines(.gateway, "lost").last?["systemError"]?.text == "posix 54")
        try await rig.broker.connect()
        await rig.gateway.dropConnections()
        try await rig.until("lost again") { room.lines(.gateway, "lost").count == 2 }
        #expect(room.lines(.gateway, "lost").last?["systemError"] == nil)
        await rig.end()
        room.end()
    }

    @Test("Candles of an index without a subscription come with 2188, and the answer says that they are late", arguments: [true, false])
    func lateCandles(_ keepsUpToDate: Bool) async throws {
        let rig = try await BrokerRig.connected()
        func answer(_ contract: Contract) async throws -> BarAnswer {
            try await rig.broker.barAnswer(contract: contract, interval: .minute5, query: BarQuery(durationTradingDays: 2), extendedHours: false, keepUpToDate: keepsUpToDate)
        }
        let late = try await answer(Self.index)
        #expect(late.isDelayed && !late.bars.isEmpty)
        #expect(try await answer(BrokerRig.apple).isDelayed == false)
        // Somebody has bought the subscription: the next answer comes without the note.
        await rig.gateway.setAccess("SPX", .live)
        // An answer about an earlier time, or of whole days, comes without the note and says nothing about the newest minutes.
        let past = BarQuery(endTimestamp: rig.clock.now.addingTimeInterval(-7 * 86_400), durationTradingDays: 2)
        #expect(try await rig.broker.barAnswer(contract: Self.index, interval: .minute5, query: past, extendedHours: false, keepUpToDate: false).isDelayed)
        #expect(try await rig.broker.barAnswer(
            contract: Self.index, interval: .day1, query: BarQuery(durationTradingDays: 5), extendedHours: false, keepUpToDate: false
        ).isDelayed)
        if keepsUpToDate { await rig.broker.stopLiveBars(contract: Self.index, interval: .minute5, extendedHours: false) }
        #expect(try await answer(Self.index).isDelayed == false)
        await rig.end()
    }

    @Test("The chart of an index whose candles come late says Delayed")
    @MainActor
    func theHubKnows() async throws {
        let rig = try await BrokerRig.connected()
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a121")
        let hub = MarketHub(broker: rig.broker, clock: rig.clock, diskStore: try DiskStore(rootDirectory: folder), configuration: .ofTheApp)
        await hub.start()
        let keys = [Self.index, BrokerRig.apple].map { MarketBarSeriesKey(contract: $0, interval: .minute5, isLive: true) }
        hub.setNeeds(keys.map { .bars($0, count: 40) }, for: .tradeChart)
        try await rig.until("both charts") { keys.allSatisfy { hub.bars($0).isReady } }
        #expect(hub.hasLateCandles(Self.index) && !hub.hasLateCandles(BrokerRig.apple) && !hub.hasLateCandles(nil))
        await hub.stop()
        await rig.end()
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - No Trades in the Early Hour

    @Test("No trade in the Early hour is an answer: nobody reads of an error, and the candles from SMART come as they are")
    func emptyEarlyHour() async throws {
        let room = try LoggedGatewayTests.Room()
        let rig = try await BrokerRig.connected(WireScenarioBuilder.upgradedEvening(), keelLog: room.writer.log)
        _ = try await rig.broker.bars(contract: BrokerRig.apple, interval: .minute1, query: BarQuery(durationTradingDays: 1), extendedHours: true, keepUpToDate: false)
        let words = "Historical Market Data Service error message:HMDS query returned no data: AAPL@EARLY Trades"
        let before = room.lines(.error).count, refused = room.lines(.question, "refused").count
        await rig.gateway.refuseNext("HistoricalDataRequest", code: 162, text: words)
        let since = rig.clock.now.addingTimeInterval(-300)
        _ = try await rig.broker.barAnswer(contract: BrokerRig.apple, interval: .minute1, query: .since(since), extendedHours: true, keepUpToDate: false)
        let written = room.lines(.error).dropFirst(before).filter { $0["code"]?.integer == 162 }
        #expect(written.allSatisfy { $0["exchange"]?.text != "EARLY" }, "\(written)")
        #expect(room.lines(.question, "refused").dropFirst(refused).allSatisfy { $0["exchange"]?.text != "EARLY" })
        await rig.end()
        room.end()
    }
}
