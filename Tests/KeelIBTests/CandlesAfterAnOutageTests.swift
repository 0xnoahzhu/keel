import Foundation
import KeelDomain
import KeelStorage
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelCore
@testable import KeelIB
@testable import KeelMock

/// `PLAN.md` `A96`, point 13: the ways on which the running line of the candles could be gone after `1100` and `1102`. Every step of them
/// is held back by hand, so none depends on how busy the computer is.
@Suite("A96: the running candles after an outage", .timeLimit(.minutes(1)))
struct CandlesAfterAnOutageTests {
    private static let apple = BrokerRig.apple
    private static let asked = "HistoricalDataRequest"

    private static func open(_ rig: BrokerRig, _ days: Int = 1) async throws -> [Bar] {
        try await rig.broker.bars(
            contract: apple, interval: .minute5, query: BarQuery(durationTradingDays: days), extendedHours: false, keepUpToDate: true
        )
    }

    private static func lines(_ rig: BrokerRig) async -> Int { await rig.gateway.openLines.count { $0.hasPrefix("bars") } }

    private static func readers(_ rig: BrokerRig) async -> [Int] { await rig.broker.barLines.values.map(\.readers) }

    private static func loseServer(_ rig: BrokerRig) async throws {
        await rig.gateway.loseServer()
        try await rig.until("it is away") { await rig.broker.connectionState().isReconnecting }
    }

    private static func restoreServer(_ rig: BrokerRig) async throws {
        try await rig.after({ await rig.gateway.restoreServer(keepingData: true) }) { if case .outageRecovered = $0 { true } else { nil } }
    }

    /// The line is open once and brings what is traded now.
    private static func runs(_ rig: BrokerRig, at price: Double = 224.5) async throws {
        try await rig.until("the line is open") { await lines(rig) == 1 }
        try await rig.after({ await rig.gateway.trade("AAPL", price: price) }) { event -> Bool? in
            if case .liveBarUpdated(let contract, .minute5, _, let bar) = event, contract.id == apple.id, bar.close == price { true } else { nil }
        }
        let now = rig.clock.now
        try await rig.until("a while later") { rig.clock.now.timeIntervalSince(now) > 30 }
        #expect(await lines(rig) == 1)
    }

    /// What `everythingOnce(.kept)` met: the chart asks in the last moment of the outage, the connection is told and it asks anew. The new
    /// question reads the line of the old one, and the old one is cancelled.
    @Test("The question before the good news is cancelled when the one after it reads its line already")
    func cancelledOpener() async throws {
        let rig = try await BrokerRig.connected()
        _ = await rig.broker.schedule(for: Self.apple)
        try await Self.loseServer(rig)
        try await Self.restoreServer(rig)
        await rig.gateway.hang()
        let before = Task { try await Self.open(rig) }
        try await rig.until("the first has asked") { await Self.readers(rig) == [1] }
        let after = Task { try await Self.open(rig, 5) }
        try await rig.until("the second reads its line") { await Self.readers(rig) == [2] }
        before.cancel()
        _ = await before.result
        await rig.gateway.resume()
        #expect(try await !after.value.isEmpty)
        #expect(await Self.readers(rig) == [1])
        try await Self.runs(rig)
        await rig.end()
    }

    @Test("The question of the line is lost in the outage: it is asked again, whoever still waits for it", arguments: [false, true])
    func questionLostInTheOutage(_ openerLeaves: Bool) async throws {
        let rig = try await BrokerRig.connected()
        _ = await rig.broker.schedule(for: Self.apple)
        await rig.gateway.interruptNext(Self.asked, .silence)
        let opener = Task { try await Self.open(rig) }
        try await rig.until("the question of the line has left") { await rig.gateway.requests(named: Self.asked).contains { $0.flag("keepUpToDate") } }
        #expect(try await !Self.open(rig, 5).isEmpty)
        #expect(await Self.readers(rig) == [2])
        #expect(await Self.lines(rig) == 0)
        try await Self.loseServer(rig)
        if openerLeaves {
            opener.cancel()
            _ = await opener.result
        }
        let start = await rig.log.count
        await rig.gateway.trade("AAPL", price: 223.75)
        try await Self.restoreServer(rig)
        if openerLeaves {
            // What was traded meanwhile is only in the history of the new question.
            _ = try await rig.log.first(from: start) { event -> Bool? in
                if case .liveBarUpdated(_, .minute5, _, let bar) = event, bar.high == 223.75 || bar.close == 223.75 { true } else { nil }
            }
        } else {
            #expect(try await !withTaskCancellationHandler { try await opener.value } onCancel: { opener.cancel() }.isEmpty)
        }
        #expect(await Self.readers(rig) == [openerLeaves ? 1 : 2])
        try await Self.runs(rig)
        await rig.end()
    }

    @Test("A series that had ended just before the outage does not stay ended: its pause ran out while nobody could ask")
    func endedBeforeTheOutage() async throws {
        let rig = try await BrokerRig.connected()
        _ = try await Self.open(rig)
        await rig.gateway.endLiveBars(code: 162, text: "Historical Market Data Service error message:HMDS server disconnect occurred")
        try await rig.until("it waits to be asked for again") { await rig.broker.barLines.values.first?.waitsToAsk == true }
        try await Self.loseServer(rig)
        let now = rig.clock.now
        try await rig.until("the pause is over") { rig.clock.now.timeIntervalSince(now) > 30 }
        try await Self.restoreServer(rig)
        try await Self.runs(rig)
        #expect(await rig.broker.barLines.values.first?.stoodStillAt == nil)
        await rig.end()
    }

    @Test("The connection is lost while a chart asks for the series of an alert: only the reader of the chart goes")
    @MainActor
    func chartAsksWhenItIsLost() async throws {
        let rig = try await BrokerRig.connected()
        _ = await rig.broker.schedule(for: Self.apple)
        let (hub, folder) = try await ShownAsItIsTests.hub(over: rig)
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = try await Self.open(rig, 5)
        #expect(await Self.readers(rig) == [1])
        await rig.gateway.hang()
        let chart = MarketBarSeriesKey(contract: Self.apple, interval: .minute5, extendedHours: false, isLive: true)
        hub.setNeeds([.bars(chart, count: 40)], for: .tradeChart)
        try await rig.until("the chart reads it too") { await Self.readers(rig) == [2] }
        // The hub hears of the loss first; the broker counts on.
        let state = hub.connectionState
        hub.handle(.connectionChanged(.reconnecting(lostAt: rig.clock.now, attempt: 1)))
        try await rig.until("the chart has gone") { await Self.readers(rig) == [1] }
        let now = rig.clock.now
        try await rig.until("nobody else goes") { rig.clock.now.timeIntervalSince(now) > 30 }
        #expect(await Self.readers(rig) == [1])
        hub.handle(.connectionChanged(state))
        await rig.gateway.resume()
        try await rig.until("the chart has its candles") { hub.bars(chart).isReady }
        #expect(await Self.readers(rig) == [2])
        try await Self.runs(rig)
        hub.setNeeds([], for: .tradeChart)
        try await rig.until("the chart is closed") { await Self.readers(rig) == [1] }
        try await Self.runs(rig, at: 225.5)
        await hub.stop()
        await rig.end()
    }

    @Test("The connection comes back while the question of the outage is on its way: one line, one reader")
    @MainActor
    func hubAsksTwice() async throws {
        let rig = try await BrokerRig.connected()
        _ = await rig.broker.schedule(for: Self.apple)
        let (hub, folder) = try await ShownAsItIsTests.hub(over: rig)
        defer { try? FileManager.default.removeItem(at: folder) }
        let chart = MarketBarSeriesKey(contract: Self.apple, interval: .minute5, extendedHours: false, isLive: true)
        let state = hub.connectionState
        // The broker is connected again, and the hub has not heard of it yet.
        hub.handle(.connectionChanged(.reconnecting(lostAt: rig.clock.now, attempt: 1)))
        await rig.gateway.hang()
        hub.setNeeds([.bars(chart, count: 40)], for: .tradeChart)
        try await rig.until("it has asked") { await Self.readers(rig) == [1] }
        hub.handle(.connectionChanged(state))
        await rig.gateway.resume()
        try await rig.until("the candles are there") { hub.bars(chart).isReady }
        try await Self.runs(rig)
        #expect(await Self.readers(rig) == [1])
        await hub.stop()
        await rig.end()
    }
}
