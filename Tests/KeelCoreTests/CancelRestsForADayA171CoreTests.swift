import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate

/// A171: `Do not ask again today` ends with the trade date of New York, which begins at 8:00 PM ET (`design/docs/HOURS-SPEC.md`),
/// also on a day that closes early and over a weekend on which the clocks change.
@Suite("A171: Do not ask again today ends with the trade date")
@MainActor
struct CancelRestsForADayA171CoreTests {
    @Test("One second before the trade date ends there is no question, one second after it there is", arguments: [
        // Tuesday.
        ("2026-12-22T14:00:00-05:00", [], "2026-12-22T20:00:00-05:00"),
        // Thursday, closes at 1:00 PM; its trade date still ends at 8:00 PM.
        ("2026-12-24T12:30:00-05:00", ["2026-12-24T13:00:01-05:00", "2026-12-24T17:00:01-05:00"], "2026-12-24T20:00:00-05:00"),
        // The trade date of a Monday begins on Friday evening, and the clocks go back, or forward, on its Sunday.
        ("2026-10-31T12:00:00-04:00", ["2026-11-01T20:00:01-05:00"], "2026-11-02T20:00:00-05:00"),
        ("2027-03-13T12:00:00-05:00", ["2027-03-14T20:00:01-04:00"], "2027-03-15T20:00:00-04:00")
    ] as [(String, [String], String)])
    func day(_ start: String, _ still: [String], _ end: String) async throws {
        let begin = try Date(start, strategy: .iso8601), over = try Date(end, strategy: .iso8601)
        let clock = TestClock(now: begin)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let own = store.liveOpenOrders.filter { $0.isPlacedByKeel(clientId: store.gatewayInfo?.clientId ?? 0) && $0.status.isWorking }
        try #require(own.count >= 2)

        #expect(store.askCancelOrder(id: own[0].id, mayRest: true))
        store.setConfirmationAlertSuppression(true)
        let alert = try #require(store.overlays.confirmationAlert)
        await store.answerConfirmationAlert(id: alert.id, buttonIndex: try #require(alert.buttons.firstIndex { $0.role == .destructive }))
        #expect(store.isCancelAlertResting)

        for moment in try still.map({ try Date($0, strategy: .iso8601) }) + [over.addingTimeInterval(-1)] {
            clock.setWallClock(to: moment)
            #expect(store.isCancelAlertResting, "\(moment)")
        }
        // The last second: no question.
        #expect(store.askCancelOrder(id: own[1].id, mayRest: true))
        #expect(store.overlays.confirmationAlert == nil)

        clock.setWallClock(to: over.addingTimeInterval(1))
        #expect(!store.isCancelAlertResting)
        let left = try #require(store.liveOpenOrders.first {
            $0.isPlacedByKeel(clientId: store.gatewayInfo?.clientId ?? 0) && $0.status.isWorking && $0.id != own[0].id && $0.id != own[1].id
        } ?? store.liveOpenOrders.first { $0.id == own[1].id })
        #expect(store.askCancelOrder(id: left.id, mayRest: true))
        #expect(store.overlays.confirmationAlert?.kind == .cancelSingleOrder(orderId: left.id))
        #expect(store.overlays.confirmationAlert?.isSuppressionChecked == false)
        await store.shutdown()
    }

    @Test("A way that may not rest asks although today is quiet, and nothing of it is written to a file")
    func asksWithoutLeaveAndAfterRelaunch() async throws {
        let clock = TestClock()
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let own = store.liveOpenOrders.filter { $0.isPlacedByKeel(clientId: store.gatewayInfo?.clientId ?? 0) && $0.status.isWorking }
        try #require(own.count >= 2)
        #expect(store.askCancelOrder(id: own[0].id))
        store.setConfirmationAlertSuppression(true)
        let alert = try #require(store.overlays.confirmationAlert)
        await store.answerConfirmationAlert(id: alert.id, buttonIndex: try #require(alert.buttons.firstIndex { $0.role == .destructive }))
        #expect(store.isCancelAlertResting)
        #expect(store.askCancelOrder(id: own[1].id))
        #expect(store.overlays.confirmationAlert?.kind == .cancelSingleOrder(orderId: own[1].id))
        await store.shutdown()

        let (again, _) = try await KeelStore.makeInMemoryTestStore(clock: clock, rootDirectory: root)
        try await again.start()
        #expect(!again.isCancelAlertResting)
        await again.shutdown()
    }

    // MARK: - What the question warns of

    /// A store in which nobody is asked any more, and a stop that is the only one of its position.
    private func resting(_ body: @MainActor (KeelStore, SimulatedBroker, Order) async throws -> Void) async throws {
        let clock = TestClock()
        let broker = SimulatedBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let stop = try #require(store.liveOpenOrders.first {
            $0.isProtectiveStopOrder && $0.isPlacedByKeel(clientId: store.gatewayInfo?.clientId ?? 0) && store.onlyStopWords(of: $0) != nil
        })
        let plain = try await place(stop.contract, .buy, "LMT", limit: 20, store, broker)
        #expect(store.askCancelOrder(id: plain.id, mayRest: true))
        #expect(store.overlays.confirmationAlert?.suppressionLabel == "Do not ask again today")
        store.setConfirmationAlertSuppression(true)
        let alert = try #require(store.overlays.confirmationAlert)
        await store.answerConfirmationAlert(id: alert.id, buttonIndex: try #require(alert.buttons.firstIndex { $0.role == .destructive }))
        try #require(store.isCancelAlertResting)
        try await body(store, broker, stop)
        await store.shutdown()
    }

    private func place(
        _ contract: Contract, _ side: OrderSide, _ type: String, limit: Double? = nil, stop: Double? = nil, _ store: KeelStore, _ broker: SimulatedBroker
    ) async throws -> Order {
        let order = try await store.placeOrder(BrokerOrderRequest(
            contract: contract, side: side, orderType: type, quantity: 10, limitPrice: limit, auxPrice: stop, tif: .gtc
        ))
        await store.flushBrokerEvents()
        return try #require(store.liveOpenOrders.first { $0.id == order.id })
    }

    /// Keep Order, when a question stands there.
    private func keepsTheOrder(_ store: KeelStore) async {
        guard let alert = store.overlays.confirmationAlert, let keep = alert.buttons.firstIndex(where: { $0.role == .cancel }) else { return }
        await store.answerConfirmationAlert(id: alert.id, buttonIndex: keep)
    }

    /// What a press on Cancel… has done: the question, or a cancel on its way.
    private func presses(_ order: Order, _ store: KeelStore) async -> (question: ConfirmationAlertOverlay?, isOnItsWay: Bool) {
        await keepsTheOrder(store)
        #expect(store.askCancelOrder(id: order.id, mayRest: true))
        for _ in 0..<20 { await Task.yield() }
        await store.flushBrokerEvents()
        let isWorking = store.liveOpenOrders.contains { $0.id == order.id && $0.status.isWorking && $0.status != .pendingCancel }
        return (store.overlays.confirmationAlert, !isWorking || store.ordersWithOpenCancel.contains { $0.id == order.id })
    }

    @Test("The tick is for plain orders: the only stop of a position is asked about, without the box")
    func onlyStopAsks() async throws {
        try await resting { store, broker, stop in
            let plain = try await place(stop.contract, .buy, "LMT", limit: 21, store, broker)
            let quiet = await presses(plain, store)
            #expect(quiet.question == nil && quiet.isOnItsWay)

            let only = await presses(stop, store)
            #expect(only.question?.kind == .cancelSingleOrder(orderId: stop.id) && !only.isOnItsWay)
            #expect(only.question?.message.contains("It is the only stop of your") == true, "\(only.question?.message ?? "no question")")
            #expect(only.question?.suppressionLabel == nil)
        }
    }

    @Test("Of two stops the first goes without a question, the second not, also while the first cancel is on its way", arguments: [false, true])
    func secondStopAsks(isFirstAnswered: Bool) async throws {
        try await resting { store, broker, stop in
            let other = try await place(stop.contract, stop.side, "STP", stop: stop.side == .sell ? 15 : 9_000, store, broker)
            let first = await presses(other, store)
            #expect(first.question == nil && first.isOnItsWay)
            if isFirstAnswered {
                await broker.stepTick()
                await store.flushBrokerEvents()
                try #require(!store.liveOpenOrders.contains { $0.id == other.id && $0.status.isWorking })
            } else {
                try #require(store.ordersWithOpenCancel.contains { $0.id == other.id })
            }
            let second = await presses(stop, store)
            #expect(second.question?.message.contains("It is the only stop of your") == true && !second.isOnItsWay)
            #expect(second.question?.suppressionLabel == nil)
        }
    }

    @Test("Both stops pressed before anything has left: one goes, the other is asked about")
    func bothAtOnce() async throws {
        try await resting { store, broker, stop in
            let other = try await place(stop.contract, stop.side, "STP", stop: stop.side == .sell ? 15 : 9_000, store, broker)
            #expect(store.askCancelOrder(id: other.id, mayRest: true))
            #expect(store.askCancelOrder(id: stop.id, mayRest: true))
            for _ in 0..<20 { await Task.yield() }
            let going = store.ordersWithOpenCancel.map(\.id)
            #expect(going.contains(other.id) && !going.contains(stop.id))
            #expect(store.overlays.confirmationAlert?.kind == .cancelSingleOrder(orderId: stop.id))
        }
    }

    @Test("As long as the positions or the orders are not known, Keel asks", arguments: [false, true])
    func unknownAsks(arePositions: Bool) async throws {
        try await resting { store, broker, stop in
            let plain = try await place(stop.contract, .buy, "LMT", limit: 21, store, broker)
            for order in [plain, stop] {
                if arePositions { store.alertWatch.hasLivePositions = false } else { store.alertWatch.hasLiveOrders = false }
                #expect(store.askCancelOrder(id: order.id, mayRest: true))
                #expect(store.overlays.confirmationAlert?.kind == .cancelSingleOrder(orderId: order.id))
                #expect(store.overlays.confirmationAlert?.suppressionLabel == nil)
                #expect(!store.ordersWithOpenCancel.contains { $0.id == order.id })
                await keepsTheOrder(store)
            }
        }
    }
}
