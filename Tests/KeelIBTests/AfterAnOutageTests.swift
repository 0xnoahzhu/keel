import Foundation
import KeelDomain
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelIB
@testable import KeelMock

/// `PLAN.md` `A96`: what comes from the Gateway after its servers were away, and who reads a running series of candles.
@Suite("A96: after an outage of IB's servers", .timeLimit(.minutes(1)))
struct AfterAnOutageTests {
    private static let apple = BrokerRig.apple

    private static func market(_ side: OrderSide, _ quantity: Int, _ contract: Contract = apple) -> BrokerOrderRequest {
        BrokerOrderRequest(contract: contract, side: side, orderType: "MKT", quantity: quantity)
    }

    private static func positions(_ event: BrokerEvent) -> [Position]? {
        if case .positionsUpdated(_, let all) = event { all } else { nil }
    }

    private static func isBack(_ event: BrokerEvent) -> Bool? { if case .outageRecovered = event { true } else { nil } }

    private static func outage(of rig: BrokerRig, keepingData: Bool = true) async throws {
        try await rig.after({
            await rig.gateway.loseServer()
            try await rig.until("it is away") { await rig.broker.connectionState().isReconnecting }
            await rig.gateway.restoreServer(keepingData: keepingData)
        }, until: isBack)
    }

    private static func empty() -> WireScenario {
        var scenario = WireScenarioBuilder.paperDay()
        scenario.positions = []
        return scenario
    }

    // MARK: - 1: a position that is held and not shown

    @Test("IN2-1: an account that holds nothing shows the first fill after 1100 and 1102", arguments: [1, 2])
    func firstPosition(_ outages: Int) async throws {
        let rig = try await BrokerRig.connected(Self.empty())
        #expect(await rig.broker.positions().isEmpty)
        for _ in 0..<outages { try await Self.outage(of: rig) }
        let filledAt = rig.clock.now
        let told = try await rig.after({ _ = try await rig.broker.placeOrder(Self.market(.buy, 5)) }) {
            Self.positions($0).flatMap { $0.isEmpty ? nil : $0 }
        }
        #expect(told.map(\.contract.symbol) == ["AAPL"])
        #expect(told.first?.quantity == 5)
        // The clock of the test runs far ahead of a busy machine: a second of it and what the machine takes.
        #expect(rig.clock.now.timeIntervalSince(filledAt) < 600)
        await rig.end()
    }

    @Test("IN2-1: the same after the last position was sold")
    func soldAndBought() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        let conId = try #require(scenario.instrument("AAPL")?.id)
        scenario.positions = [WirePosition(conId: conId, quantity: 7, averageCost: 200)]
        let rig = try await BrokerRig.connected(scenario)
        try await Self.outage(of: rig)
        try await rig.after({ _ = try await rig.broker.placeOrder(Self.market(.sell, 7)) }) {
            Self.positions($0).flatMap { $0.isEmpty ? true : nil }
        }
        let nvidia = try Contract.stock("NVDA")
        let told = try await rig.after({ _ = try await rig.broker.placeOrder(Self.market(.buy, 3, nvidia)) }) {
            Self.positions($0).flatMap { $0.isEmpty ? nil : $0 }
        }
        #expect(told.map(\.contract.symbol) == ["NVDA"])
        await rig.end()
    }

    @Test("IN2-1: an outage in the middle of the first list says nothing before its end; then the list is asked for again")
    func middleOfTheFirstList() async throws {
        let rig = await BrokerRig(configure: { $0.loadSeconds = 3 })
        await rig.gateway.interruptNext("PositionsRequest", .silence)
        try await rig.broker.connect()
        #expect(await rig.gateway.requests(named: "PositionsRequest").count == 1)
        // The question that follows the outage gets no answer at first either.
        await rig.gateway.interruptNext("PositionsRequest", .silence)
        let start = await rig.log.count
        try await Self.outage(of: rig)
        // One of eight comes by itself: no list yet.
        let one = try #require(await rig.gateway.book.positions.first { $0.quantity != 0 })
        await rig.gateway.say(await rig.gateway.position(one))
        let now = rig.clock.now
        try await rig.until("a while went by") { rig.clock.now.timeIntervalSince(now) > 5 }
        #expect(await rig.log.since(start).compactMap(Self.positions).isEmpty)
        #expect(await rig.gateway.requests(named: "PositionsRequest").count == 2)
        // The next outage asks again, and its end brings all of them.
        let told = try await rig.after({ try await Self.outage(of: rig) }) { Self.positions($0).flatMap { $0.count == 8 ? $0 : nil } }
        #expect(told.count == 8)
        await rig.end()
    }

    // MARK: - 3: the readers of a running series

    private static func open(_ rig: BrokerRig, _ days: Int = 1) async throws -> [Bar] {
        try await rig.broker.bars(
            contract: apple, interval: .minute5, query: BarQuery(durationTradingDays: days), extendedHours: false, keepUpToDate: true
        )
    }

    private static func close(_ rig: BrokerRig) async {
        await rig.broker.stopLiveBars(contract: apple, interval: .minute5, extendedHours: false)
    }

    private static func openSeries(_ rig: BrokerRig) async -> Int { await rig.gateway.openLines.filter { $0.contains("bars") }.count }

    private static func candle(_ event: BrokerEvent) -> Bar? {
        if case .liveBarUpdated(let contract, .minute5, _, let bar) = event, contract.id == apple.id { bar } else { nil }
    }

    @Test("IN2-3: the chart opened the series, an alert reads it too, and the chart leaves before the history is there")
    func chartLeavesFirst() async throws {
        let rig = try await BrokerRig.connected()
        _ = await rig.broker.schedule(for: Self.apple)
        await rig.gateway.hang()
        let chart = Task { try await Self.open(rig) }
        try await rig.until("the chart has asked") { await rig.broker.barLines.values.first?.readers == 1 }
        let alert = Task { try await Self.open(rig, 5) }
        try await rig.until("the alert reads it too") { await rig.broker.barLines.values.first?.readers == 2 }
        chart.cancel()
        _ = await chart.result
        await rig.gateway.resume()
        #expect(try await !alert.value.isEmpty)
        try await rig.until("one reader is left") { await rig.broker.barLines.values.first?.readers == 1 }
        #expect(await Self.openSeries(rig) == 1)
        try await rig.after({ await rig.gateway.trade("AAPL", price: 224) }, until: Self.candle)
        await Self.close(rig)
        try await rig.until("nothing stays open") { await Self.openSeries(rig) == 0 }
        #expect(await rig.broker.barLines.isEmpty)
        await rig.end()
    }

    @Test("IN2-3: an alert holds the series, and three questions of a chart for it fail: no reader too many")
    func chartFailsThreeTimes() async throws {
        let rig = try await BrokerRig.connected()
        _ = try await Self.open(rig)
        for _ in 0..<3 {
            await rig.gateway.refuseNext("HistoricalDataRequest", code: 162, text: "Historical Market Data Service error message:HMDS server disconnect")
            await #expect(throws: (any Error).self) { try await Self.open(rig, 5) }
        }
        #expect(await rig.broker.barLines.values.first?.readers == 1)
        await Self.close(rig)
        try await rig.until("nothing stays open") { await Self.openSeries(rig) == 0 }
        await rig.end()
    }

    @Test("IN2-3: the question that opened the series is refused while an alert reads it: the series is asked for again")
    func openerIsRefused() async throws {
        let rig = try await BrokerRig.connected()
        _ = await rig.broker.schedule(for: Self.apple)
        await rig.gateway.hang()
        let chart = Task { try await Self.open(rig) }
        try await rig.until("the chart has asked") { await rig.broker.barLines.values.first?.readers == 1 }
        let alert = Task { try await Self.open(rig, 5) }
        try await rig.until("the alert reads it too") { await rig.broker.barLines.values.first?.readers == 2 }
        await rig.gateway.refuseNext("HistoricalDataRequest", code: 162, text: "Historical Market Data Service error message:HMDS server disconnect")
        await rig.gateway.resume()
        await #expect(throws: (any Error).self) { try await chart.value }
        #expect(try await !alert.value.isEmpty)
        try await rig.until("it runs again") { await Self.openSeries(rig) == 1 }
        try await rig.after({ await rig.gateway.trade("AAPL", price: 224) }, until: Self.candle)
        #expect(await rig.broker.barLines.values.first?.readers == 1)
        await Self.close(rig)
        try await rig.until("nothing stays open") { await Self.openSeries(rig) == 0 }
        await rig.end()
    }

    // MARK: - 5: the standard option

    @Test("IN2-5: of two options with the same words the standard one is taken, also when IB names the adjusted one first")
    func standardOption() async throws {
        func option(_ conId: Int32, _ tradingClass: String, _ multiplier: Double = 100) -> IBContractDataEvent {
            var wire = IBWireContract(conId: conId, symbol: "AAPL", secType: "OPT", exchange: "SMART", currency: "USD")
            (wire.lastTradeDateOrContractMonth, wire.strike, wire.right) = ("20270115", 200, "C")
            (wire.tradingClass, wire.multiplier) = (tradingClass, multiplier)
            return IBContractDataEvent(reqId: 1, contract: wire, contractDetails: IBWireContractDetails())
        }
        let (adjusted, standard) = (option(1, "2AAPL"), option(2, "AAPL"))
        var wanted = standard.contract
        (wanted.conId, wanted.tradingClass, wanted.multiplier) = (nil, nil, nil)
        #expect(IBBroker.best(of: [adjusted, standard], for: wanted)?.contract.conId == 2)
        #expect(IBBroker.best(of: [option(3, "AAPL", 150), standard], for: wanted)?.contract.conId == 2)
        #expect(IBBroker.best(of: [adjusted], for: wanted)?.contract.conId == 1)
        wanted.tradingClass = "2AAPL"
        #expect(IBBroker.best(of: [standard, adjusted], for: wanted)?.contract.conId == 1)
    }

    // MARK: - 11: the daily restart

    @Test("IN2-X3: a loss at the minute of the settings counts as the restart in New York time and in the time of this Mac")
    func restartMinute() throws {
        let losAngeles = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let minute = 6 * 60
        func isRestart(_ hour: Int, _ minuteOfHour: Int = 0) -> Bool {
            let lostAt = TradeDate(year: 2026, month: 12, day: 22).easternDate(minuteOfDay: hour * 60 + minuteOfHour)
            return IBBroker.isRestart(at: lostAt, minute: minute, thisMac: losAngeles)
        }
        #expect(isRestart(6))
        #expect(isRestart(9, 4))
        #expect(!isRestart(9, 6))
        #expect(!isRestart(8))
        #expect(!isRestart(12))
    }
}
