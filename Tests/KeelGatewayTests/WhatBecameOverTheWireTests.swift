import AppKit
import Foundation
import KeelDomain
import KeelGateway
import KeelRehearsalKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelMock
@testable import KeelStorage

/// A106 over a socket of this Mac: IBKR names the entry of a finished stop by its permanent number only, and gives the orders other ids
/// after a start of Keel.
@Suite("A106: what became of an order, over a socket", .serialized)
@MainActor
struct WhatBecameOverTheWireTests {
    private func comes(_ what: String, _ isTrue: () async -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let end = ContinuousClock.now + .seconds(60)
        while await !isTrue() {
            try #require(ContinuousClock.now < end, "It never came to this: \(what)", sourceLocation: sourceLocation)
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func app(root: URL, words: [String: String]) -> AppDelegate {
        AppDelegate(
            isHeadless: true, customRootDirectory: root,
            gatewayBroker: { place, isReadOnly, isForced, autoReconnect, clock, log in
                GatewayMarket.broker(
                    place: place, isReadOnly: isReadOnly, isForced: isForced, autoReconnect: autoReconnect, clock: clock, log: log,
                    rehearsal: Rehearsal(environment: words)
                )
            },
            environment: words
        )
    }

    /// Buys 10 with a stop and a target; 4 of them fill.
    private func entry(_ contract: Contract, _ store: KeelStore, _ gateway: MockGateway) async throws -> (order: Order, parts: [Order]) {
        let order = try await store.placeOrder(BrokerOrderRequest(
            accountId: try #require(store.shownAccount), contract: contract, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 20,
            bracket: BrokerBracketAttachment(stopPrice: 10, stopOrderType: "STP", targetPrice: 9_000)
        ))
        try await comes("both parts work") { store.parts(of: order).count(where: { $0.permId != nil }) == 2 }
        let parts = store.parts(of: order)
        await gateway.fill(permId: Int64(try #require(order.permId)), shares: 4, price: 20)
        try await comes("4 are filled") { store.liveOpenOrders.contains { $0.id == order.id && $0.filledQuantity == 4 } }
        return (order, parts)
    }

    private func notices(_ prefix: String, _ store: KeelStore) -> [StoredNotificationEntry] {
        store.notificationEntries.filter { $0.id.hasPrefix(prefix) }
    }

    @Test("Entries that end in part have their notice, whatever becomes of the stop; a closing order ends in the next run and the stop that went for it is named")
    func acrossTheWire() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a106-app")
        defer { try? FileManager.default.removeItem(at: root) }
        let start = try #require(Rehearsal.start(from: "2026-12-22T10:30"))
        let gateway = MockGateway(WireScenarioBuilder.rehearsalDay(at: start.shown, clientId: 41), clock: Rehearsal.clock(from: start), timing: .recorded)
        await gateway.startLiving()
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        let life = Task { while (try? await Task.sleep(for: .milliseconds(100))) != nil { await gateway.live() } }
        let disk = try DiskStore(rootDirectory: root)
        try await disk.saveGatewayChoice(GatewayChoice(host: SocketListener.host, port: listener.port, isReadOnly: false))
        let words = ["KEEL_HAND": "/hand", "KEEL_TEST_REHEARSAL": "\(listener.port) orders", "KEEL_TEST_CLOCK": Rehearsal.word(for: start)]
        var failure: (any Error)?
        do { try await days(root, words, gateway, disk) } catch { failure = error }
        life.cancel()
        await listener.end()
        await gateway.shutDown()
        if let failure { throw failure }
    }

    private func days(_ root: URL, _ words: [String: String], _ gateway: MockGateway, _ disk: DiskStore) async throws {
        let first = app(root: root, words: words)
        await first.bootstrapWorkspace()
        let store = try #require(first.store)
        try await comes("may send") { store.tradeGate.isAllowed }
        try await comes("positions") { store.effectivePositions.count == 12 }
        let held = try #require(store.livePositions.first { held in
            held.contract.option == nil && held.quantity > 0 && !store.liveOpenOrders.contains { $0.contract.id == held.contract.id }
        })

        // Stop and target stay for the whole size.
        let (staying, ofStaying) = try await entry(held.contract, store, gateway)
        try await store.cancelOrder(id: staying.id, in: staying.accountId)
        try await comes("a notice about their size") { notices("parts-filled-", store).contains { $0.activeNeedsAction } }
        #expect(notices("parts-filled-", store).first?.item.body.contains("filled with 4") == true)
        #expect(notices("stop-gone-", store).isEmpty)
        for part in ofStaying { await gateway.cancelFromOutside(permId: Int64(try #require(part.permId))) }
        try await comes("nothing differs any more") { notices("parts-filled-", store).allSatisfy(\.isOver) }

        // Both go with the entry.
        let (going, ofGoing) = try await entry(held.contract, store, gateway)
        try await store.cancelOrder(id: going.id, in: going.accountId)
        for part in ofGoing { await gateway.cancelFromOutside(permId: Int64(try #require(part.permId))) }
        try await comes("a notice about the stop") { notices("stop-gone-", store).contains { $0.activeNeedsAction } }
        #expect(notices("stop-gone-", store).first?.item.body.contains("4 of 10 had filled.") == true)

        // A closing order takes the place of a stop, and Keel is closed while it works.
        let size = Int(truncating: held.quantity as NSDecimalNumber)
        let stop = try await store.placeOrder(BrokerOrderRequest(
            accountId: held.accountId, contract: held.contract, side: .sell, orderType: "STP", quantity: size, auxPrice: 11
        ))
        try await comes("the stop is there again") { notices("stop-gone-", store).allSatisfy(\.isOver) }
        let closing = try await store.placeOrder(BrokerOrderRequest(
            accountId: held.accountId, contract: held.contract, side: .sell, orderType: "LMT", quantity: size, limitPrice: 9_100,
            orderRef: OrderReviewViewModel.closingReference, cancelsWorkingOrderIds: [stop.id]
        ))
        @MainActor func kept() async -> [SentClosing] { ((try? await disk.sentOrderTimes()) ?? []).compactMap(\.closing) }
        try await comes("it is written down with its stop") { await kept().first?.replaced.map(\.id) == [stop.id] }
        await first.performGracefulQuit()

        let second = app(root: root, words: words)
        await second.bootstrapWorkspace()
        let next = try #require(second.store)
        try await comes("the closing order is known again") { next.trading.replacedOrders.values.contains { $0.map(\.permId) == [stop.permId] } }
        try await comes("positions") { next.effectivePositions.count == 12 }
        let open = try #require(next.liveOpenOrders.first { $0.permId == closing.permId })
        #expect(open.id != closing.id, "IBKR's lists give it another id: that is what this test is about.")
        #expect(await kept().map(\.order.id) == [open.id])
        try await next.cancelOrder(id: open.id, in: open.accountId)
        try await comes("its end is told with the stop") { next.notificationEntries.contains { $0.activeNeedsAction && $0.item.order?.news == .cancelled && $0.item.order?.stopsGone != nil } }
        try await comes("nothing is kept") { await kept().isEmpty }
        // The entries of the first run stand in the list of finished orders: they were told, and are not told again.
        try await Task.sleep(for: .seconds(6))
        #expect(notices("parts-filled-", next).count == 1 && notices("stop-gone-", next).count == 1, "\(next.notificationEntries.map(\.id))")
        await second.performGracefulQuit()
    }

    @Test("A220: a protective stop is cancelled from outside while Keel is closed: Run 2 tells it once, Run 3 tells nothing even after dismissing")
    func stopCancelledWhileClosedOverTheWire() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a220-closed-wire")
        defer { try? FileManager.default.removeItem(at: root) }
        let start = try #require(Rehearsal.start(from: "2026-12-22T10:30"))
        let gateway = MockGateway(WireScenarioBuilder.rehearsalDay(at: start.shown, clientId: 41), clock: Rehearsal.clock(from: start), timing: .recorded)
        await gateway.startLiving()
        let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
        let life = Task { while (try? await Task.sleep(for: .milliseconds(100))) != nil { await gateway.live() } }
        let disk = try DiskStore(rootDirectory: root)
        try await disk.saveGatewayChoice(GatewayChoice(host: SocketListener.host, port: listener.port, isReadOnly: false))
        let words = ["KEEL_HAND": "/hand", "KEEL_TEST_REHEARSAL": "\(listener.port) orders", "KEEL_TEST_CLOCK": Rehearsal.word(for: start)]
        var failure: (any Error)?
        do {
            // Run 1: hold MSFT (120 shares) and protect it with a stop, then quit.
            let first = app(root: root, words: words)
            await first.bootstrapWorkspace()
            let store1 = try #require(first.store)
            try await comes("may send") { store1.tradeGate.isAllowed }
            try await comes("MSFT held") { store1.livePositions.contains { $0.contract.id == "stock:MSFT" } }
            let msft = try #require(store1.livePositions.first { $0.contract.id == "stock:MSFT" })
            let size = Int(truncating: msft.quantity as NSDecimalNumber)
            let stop = try await store1.placeOrder(BrokerOrderRequest(
                accountId: msft.accountId, contract: msft.contract, side: .sell, orderType: "STP", quantity: size, auxPrice: 11
            ))
            try await comes("stop works with permId") {
                store1.liveOpenOrders.first { $0.id == stop.id && $0.status.isWorking }?.permId != nil
            }
            let permId = try #require(store1.liveOpenOrders.first { $0.id == stop.id }?.permId)
            // Let the stop be written down before quitting.
            try await Task.sleep(for: .milliseconds(200))
            await first.performGracefulQuit()

            // Cancelled outside Keel while Keel is closed.
            await gateway.cancelFromOutside(permId: Int64(permId))

            // Run 2: tells once, red, unread, Needs Action, with "Cancelled outside Keel.".
            let second = app(root: root, words: words)
            await second.bootstrapWorkspace()
            let store2 = try #require(second.store)
            try await comes("told in run 2") {
                store2.notificationEntries.contains {
                    $0.item.title == "MSFT has no stop" && $0.item.isUnread && $0.activeNeedsAction && $0.item.sign == .reject
                }
            }
            try await Task.sleep(for: .seconds(3))
            let warned = store2.notificationEntries.filter { $0.item.title == "MSFT has no stop" }
            #expect(warned.count == 1, "\(warned.map(\.id))")
            #expect(warned.first?.item.body.contains("Cancelled outside Keel.") == true, "\(warned.first?.item.body ?? "")")
            // Dismiss the notice before quitting: Run 3 must still not tell again.
            if let id = warned.first?.id { await store2.deleteNotification(id: id) }
            await second.performGracefulQuit()

            // Run 3: tells nothing.
            let third = app(root: root, words: words)
            await third.bootstrapWorkspace()
            let store3 = try #require(third.store)
            try await comes("run 3 connected with positions and orders") { store3.arePositionsKnown && store3.areOrdersKnown }
            try await Task.sleep(for: .seconds(4))
            #expect(!store3.notificationEntries.contains { $0.item.title == "MSFT has no stop" })
            await third.performGracefulQuit()
        } catch { failure = error }
        life.cancel()
        await listener.end()
        await gateway.shutDown()
        if let failure { throw failure }
    }
}
