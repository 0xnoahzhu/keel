import Foundation
import KeelDomain
import KeelMock
import KeelWire
import Testing
@testable import KeelIB

/// A94, points 3, 4 and 7 at the broker.
@Suite("A94: what the login may see, and the connection", .timeLimit(.minutes(1)))
struct WhatTheLoginSeesTests {
    @Test("Unknown until something was answered; one live line is enough, delayed goes before a refusal, stocks and options apart")
    func answers() {
        var seen = IBDataSeen()
        #expect(seen.permission(of: .stocks) == .unknown && seen.permission(of: .options) == .unknown)
        let isNew = seen.note(.refused, of: .stocks, about: "KO")
        #expect(isNew)
        #expect(seen.permission(of: .stocks) == .unsubscribed && seen.permission(of: .options) == .unknown)
        _ = seen.note(.delayed, of: .stocks, about: "AAPL")
        #expect(seen.permission(of: .stocks) == .delayed)
        _ = seen.note(.live, of: .stocks, about: "NVDA")
        #expect(seen.permission(of: .stocks) == .streaming)
        let isNewAgain = seen.note(.live, of: .stocks, about: "AMD")
        #expect(!isNewAgain, "Nothing that is said has changed.")
        #expect(seen.permission(of: .options) == .unknown)
    }

    @Test("Connected and nothing asked: not known. A live price: streaming. Another login takes them: paused. A new connection starts anew")
    func fromTheLines() async throws {
        let rig = try await BrokerRig.connected()
        #expect(await rig.broker.gatewayInfo().usOptionsPermission == .unknown)
        await rig.broker.subscribeQuotes([try .stock("AAPL")])
        try await rig.until("prices stream") { await rig.broker.gatewayInfo().usEquitiesPermission == .streaming }
        #expect(await rig.broker.gatewayInfo().usOptionsPermission == .unknown, "Of options nothing was answered yet.")
        await rig.gateway.compete(true)
        try await rig.until("paused") { await rig.broker.gatewayInfo().usEquitiesPermission == .competingSessionPaused }
        await rig.broker.disconnect()
        #expect(await rig.broker.gatewayInfo().usEquitiesPermission == .unknown)
        await rig.end()
    }

    @Test("Refused for want of a subscription, and nothing delayed behind it: not subscribed", arguments: [354, 10_089, 10_168])
    func refused(_ code: Int) async throws {
        let rig = try await BrokerRig.connected()
        for _ in 0..<2 { await rig.gateway.refuseNext("MarketDataRequest", code: code, text: "Requested market data is not subscribed.") }
        await rig.broker.subscribeQuotes([try .stock("KO")])
        try await rig.until("not subscribed") { await rig.broker.gatewayInfo().usEquitiesPermission == .unsubscribed }
        await rig.end()
    }

    @Test("REH-P15: after a cancel the finished orders are asked for once, not twice")
    func finishedOrdersOnce() async throws {
        let rig = try await BrokerRig.connected(configureClient: { $0.isReadOnly = false })
        let order = try await rig.broker.placeOrder(
            BrokerOrderRequest(contract: try .stock("AAPL"), side: .buy, orderType: "LMT", quantity: 1, limitPrice: 10)
        )
        rig.clock.advance(seconds: 60)
        try? await Task.sleep(for: .milliseconds(50))
        let before = await rig.gateway.requests(named: "CompletedOrdersRequest").count
        try await rig.broker.cancelOrder(id: order.id)
        try await rig.until("asked") { await rig.gateway.requests(named: "CompletedOrdersRequest").count > before }
        rig.clock.advance(seconds: 120)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await rig.gateway.requests(named: "CompletedOrdersRequest").count == before + 1)
        await rig.end()
    }

    @Test("FRAME-X2: off, a lost connection is left as it is; switched on again, Keel looks for it at once")
    func reconnects() async throws {
        let rig = try await BrokerRig.connected()
        await rig.broker.setAutoReconnect(false)
        #expect(await !rig.broker.gatewayInfo().autoReconnect)
        try await rig.after { await rig.gateway.dropConnections() } until: { if case .connectionChanged(let state) = $0, !state.isConnected { true } else { nil } }
        let heard = await rig.gateway.requests.count
        rig.clock.advance(seconds: 3_600)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await rig.gateway.requests.count == heard)
        try await rig.after { await rig.broker.setAutoReconnect(true) } until: { if case .connectionChanged(let state) = $0, state.isConnected { true } else { nil } }
        await rig.end()
    }
}
