import Foundation
import KeelDomain
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelIB
@testable import KeelMock

/// `PLAN.md` A107, points 2 and 3, over the mock Gateway: what IBKR has not sent is not said to be nothing, and an outage goes on until a
/// connection stands.
@Suite("A107: what is known, and how long an outage goes on", .timeLimit(.minutes(1)))
struct WhatKeelKnowsTests {
    private static let positionsQuestion = "PositionsRequest"
    private static let ordersQuestions = ["OpenOrdersRequest", "AllOpenOrdersRequest"]

    private static func recovery(_ event: BrokerEvent) -> BrokerOutageRecoverySummary? {
        if case .outageRecovered(let summary) = event { summary } else { nil }
    }

    // MARK: - 2: known is what came to its end

    @Test("Everything has come: the positions and the orders are known; after the connection is lost neither is")
    func known() async throws {
        let rig = try await BrokerRig.connected()
        var info = await rig.broker.gatewayInfo()
        #expect(info.knowsPositions && info.knowsOrders)
        await rig.gateway.failConnections(with: .connectionRefused("nobody listens"))
        await rig.gateway.dropConnections()
        try await rig.until("it is lost") { await rig.broker.connectionState().isReconnecting }
        info = await rig.broker.gatewayInfo()
        #expect(!info.knowsPositions && !info.knowsOrders)
        try await rig.after({ await rig.gateway.failConnections(with: nil) }, until: Self.recovery)
        info = await rig.broker.gatewayInfo()
        #expect(info.knowsPositions && info.knowsOrders)
        await rig.end()
    }

    @Test("The end of the positions comes long after the account: until then they are not known, and the broker says when they are (JN3-A-X1)")
    func latePositions() async throws {
        let rig = await BrokerRig(configure: { $0.loadSeconds = 3 })
        await rig.gateway.interruptNext(Self.positionsQuestion, .silence)
        try await rig.broker.connect()
        #expect(await !rig.broker.gatewayInfo().knowsPositions)
        #expect(await rig.broker.gatewayInfo().knowsOrders)
        let start = await rig.log.count
        await rig.gateway.say(WireMessage("PositionEnd"))
        _ = try await rig.log.first(from: start) { if case .positionsUpdated = $0 { true } else { nil } }
        // The word that the list is whole stands before the list.
        let told = await rig.log.since(start)
        let whole = told.firstIndex { if case .gatewayInfoUpdated(let info) = $0 { info.knowsPositions } else { false } }
        let list = told.firstIndex { if case .positionsUpdated = $0 { true } else { false } }
        #expect(try #require(whole) < #require(list))
        await rig.end()
    }

    @Test("IBKR's list of open orders does not come: the orders are not known (JN3-A2)")
    func ordersNotRead() async throws {
        let rig = await BrokerRig(configure: { $0.answerSeconds = 2 })
        for question in Self.ordersQuestions { await rig.gateway.interruptNext(question, .silence) }
        try await rig.broker.connect()
        #expect(await !rig.broker.gatewayInfo().knowsOrders)
        #expect(await rig.broker.gatewayInfo().knowsPositions)
        await rig.end()
    }

    // MARK: - 3: one outage

    /// What a second paper account of the same day looks like.
    private static func other() -> WireScenario {
        var scenario = WireScenarioBuilder.paperDay()
        scenario.accountId = "DU0000009"
        return scenario
    }

    @Test("Keel gave up in an outage, because of a login it does not go to: when the person connects again the same outage ends (JN3-A3)")
    func gaveUp() async throws {
        let rig = try await BrokerRig.connected()
        await rig.gateway.setAccountsList("U1234567")
        let lostAt = rig.clock.now
        await rig.gateway.dropConnections()
        try await rig.until("Keel has given up") { await rig.broker.connectionState() == .disconnected }
        await rig.gateway.setAccountsList(nil)
        rig.clock.advance(seconds: 1_200)
        let summary = try await rig.after({ try await rig.broker.connect() }, until: Self.recovery)
        #expect(summary.downDurationSeconds >= 1_200)
        #expect(summary.lostAt.timeIntervalSince(lostAt) < 600)
        #expect(summary.missedFillsCount == 0)
        await rig.end()
    }

    @Test("Whoever disconnects himself has no outage: the next connection says nothing about one")
    func ownDisconnect() async throws {
        let rig = try await BrokerRig.connected()
        await rig.broker.disconnect()
        let start = await rig.log.count
        try await rig.broker.connect()
        try await rig.after({ await rig.gateway.trade("AAPL", price: 231) }) { if case .accountPnLUpdated = $0 { true } else { nil } }
        #expect(await rig.log.since(start).compactMap(Self.recovery).isEmpty)
        await rig.end()
    }

    @Test("Another account is signed in after the outage: its fills of the day were not missed (JN3-A10)")
    func fillsOfAnotherAccount() async throws {
        var first = WireScenarioBuilder.paperDay()
        (first.positions, first.workingOrders, first.finishedOrders, first.fills) = ([], [], [], [])
        let rig = try await BrokerRig.connected(first)
        let summary = try await rig.after({ await rig.gateway.signIn(to: Self.other()) }, until: Self.recovery)
        #expect(await !rig.broker.executions(of: "DU0000009").isEmpty)
        #expect(summary.missedFillsCount == 0)
        await rig.end()
    }

    @Test("A fill while the connection was away was missed")
    func missedFill() async throws {
        let rig = try await BrokerRig.connected()
        let order = try #require(await rig.gateway.workingOrder(of: "AAPL"))
        await rig.gateway.failConnections(with: .connectionRefused("nobody listens"))
        await rig.gateway.dropConnections()
        try await rig.until("it is lost") { await rig.broker.connectionState().isReconnecting }
        rig.clock.advance(seconds: 5)
        await rig.gateway.fill(permId: order.permId, price: 200)
        let summary = try await rig.after({ await rig.gateway.failConnections(with: nil) }, until: Self.recovery)
        #expect(summary.missedFillsCount == 1)
        await rig.end()
    }
}
