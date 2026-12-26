import Foundation
@testable import KeelCore
import KeelDomain
@testable import KeelIB
@testable import KeelMock
@testable import KeelStorage
import Testing

/// A114, the whole way: Keel itself over the broker of IB Gateway and the mock gateway, while a closing order waits for the stop in front of it.
@Suite("A114: closing while IBKR takes its time, in Keel", .timeLimit(.minutes(2)))
@MainActor
struct ClosingAllTheWayTests {
    @MainActor struct Desk {
        let rig: BrokerRig
        let store: KeelStore
        let root: URL
        let stop: Order

        /// 300 AAPL with a stop for all of them.
        init() async throws {
            rig = await BrokerRig()
            (store, root) = try await KeelStore.makeIsolated(broker: rig.broker, clock: rig.clock)
            try await store.start()
            stop = try await store.placeOrder(BrokerOrderRequest(
                accountId: try #require(store.shownAccount), contract: BrokerRig.apple, side: .sell, orderType: "STP", quantity: 300, auxPrice: 190
            ))
            let id = stop.id
            try await rig.until("the stop works") { [store] in store.liveOpenOrders.contains { $0.id == id && $0.permId != nil } }
        }

        /// Opens `Close…`, ticks what has to be ticked and waits until Confirm can be pressed.
        func review() async throws -> OrderReviewSession {
            #expect(await store.openClosingReview(contractId: BrokerRig.apple.id))
            let session = try #require(store.trading.review)
            try await rig.until("Confirm can be pressed") {
                session.noteDrawn(version: session.contentVersion, isVisible: true)
                for warning in session.review.arming.warnings where warning.mustTick && !session.review.arming.tickedWarningIds.contains(warning.id) {
                    session.toggleWarning(warning.id)
                }
                return session.review.arming.isArmed
            }
            return session
        }

        /// The entry on the disk of a closing order that has not left.
        func closingsKept() async throws -> [OrderQuestion] {
            let account = try #require(store.shownAccount)
            return try await DiskStore(rootDirectory: root).orderQuestions(of: account).filter(\.isClosingUnderWay)
        }

        func sent(_ name: String) async -> Int { await rig.gateway.requests(named: name).count }
        var note: String? { store.undoSnapshot.note(for: KeelStore.orderNotes)?.text }

        func end() async {
            await store.shutdown()
            await rig.end()
            try? FileManager.default.removeItem(at: root)
        }
    }

    @Test("The entry is on the disk before the cancel of the stop leaves; quitting says that nothing of the sale has; the sheet can be left, and the closing goes on")
    func leftWhileCancelling() async throws {
        let desk = try await Desk(), store = desk.store
        let session = try await desk.review()
        #expect(!session.review.canBeLeft)
        let placed = await desk.sent("PlaceOrderRequest")
        await desk.rig.gateway.hang()
        let confirming = Task { await store.confirmReview(shown: session.shownIdentity) }
        _ = await desk.rig.gateway.waitForRequest("CancelOrderRequest")
        #expect(try await desk.closingsKept().map { $0.cancelled?.contains { $0.id == desk.stop.id } } == [true])
        #expect(await desk.sent("PlaceOrderRequest") == placed)

        try await desk.rig.until("the sheet can be left") { session.review.footer.isCancelEnabled && session.review.footer.cancelTitle == "Leave" }
        #expect(store.asksBeforeQuitting())
        let question = try #require(store.overlays.confirmationAlert)
        #expect(question.title == "A position is being closed" && question.message.contains("Keel is cancelling first: ")
            && question.message.contains("Sell stop 190.00") && question.message.contains("may stand without a stop"), "\(question.message)")
        await store.answerConfirmationAlert(id: question.id, buttonIndex: 0)

        store.cancelReview()
        #expect(store.overlays.sheet == nil && !store.isOrderReviewOpen)
        try await desk.rig.until("a note says that it goes on") { desk.note?.hasPrefix("Closing goes on") == true }
        #expect(await desk.sent("PlaceOrderRequest") == placed)

        await desk.rig.gateway.resume()
        await confirming.value
        #expect(await desk.sent("PlaceOrderRequest") == placed + 1)
        #expect(desk.note?.hasPrefix("Closing goes on") == false && store.trading.review == nil, "\(desk.note ?? "no note")")
        #expect(try await desk.closingsKept().isEmpty && store.trading.closingsUnderWay.isEmpty)
        #expect(!store.hasOrderOnItsWay || !store.trading.withoutWord.isEmpty)
        await desk.end()
    }

    @Test("IBKR is away for a moment while the stop is being cancelled: Keel is back at once, the sale does not leave, and the sheet says so")
    func awayWhileCancelling() async throws {
        let desk = try await Desk(), store = desk.store
        let session = try await desk.review()
        let placed = await desk.sent("PlaceOrderRequest")
        await desk.rig.gateway.hang()
        let confirming = Task { await store.confirmReview(shown: session.shownIdentity) }
        _ = await desk.rig.gateway.waitForRequest("CancelOrderRequest")
        await desk.rig.gateway.loseServer()
        await desk.rig.gateway.resume()
        try await desk.rig.until("Keel knows of the loss") { !store.connectionState.isConnected }
        // The sheet need not be left with Leave: the closing order ends here.
        await confirming.value
        #expect(session.outcome == nil && !session.review.arming.isSending && session.review.footer.isCancelEnabled)
        // No question may wait for an answer that never comes: in this rig that would be a million seconds.
        await desk.rig.gateway.restoreServer(keepingData: true)
        try await desk.rig.until("Keel is connected again") { store.connectionState.isConnected && store.areOrdersKnown && store.arePositionsKnown }
        #expect(await desk.sent("PlaceOrderRequest") == placed, "The sale does not leave by itself.")
        #expect(store.livePositions.contains { $0.contract.id == BrokerRig.apple.id && $0.quantity == 300 })
        await desk.end()
    }

    @Test("JN4-O1: something filled while IBKR was away and the lines were kept: the positions are asked for anew")
    func filledWhileAway() async throws {
        let desk = try await Desk(), store = desk.store
        let asked = await desk.sent("PositionsRequest")
        await desk.rig.gateway.loseServer()
        try await desk.rig.until("Keel knows of the loss") { !store.connectionState.isConnected }
        await desk.rig.gateway.fill(permId: Int64(try #require(store.liveOpenOrders.first { $0.id == desk.stop.id }?.permId)), shares: 100, price: 190)
        await desk.rig.gateway.restoreServer(keepingData: true)
        try await desk.rig.until("Keel is connected again") { store.connectionState.isConnected && store.arePositionsKnown }
        #expect(await desk.sent("PositionsRequest") == asked + 1)
        try await desk.rig.until("200 are left") { store.livePositions.contains { $0.contract.id == BrokerRig.apple.id && $0.quantity == 200 } }
        await desk.end()
    }

    @Test("JN4-O-X1: an order that waits for its number when IBKR goes away does not leave")
    func lostBeforeTheFirstByte() async throws {
        let desk = try await Desk(), store = desk.store
        let placed = await desk.sent("PlaceOrderRequest")
        await desk.rig.client.takeNumberTurn()
        let account = try #require(store.shownAccount)
        let placing = Task {
            try await store.placeOrder(BrokerOrderRequest(
                accountId: account, contract: BrokerRig.apple, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 100
            ))
        }
        try? await Task.sleep(for: .milliseconds(100))
        await desk.rig.gateway.loseServer()
        try await desk.rig.until("the broker knows of the loss") { await !desk.rig.broker.connectionState().isConnected }
        await desk.rig.client.endNumberTurn()
        await #expect(throws: BrokerError.notConnected) { _ = try await placing.value }
        #expect(await desk.sent("PlaceOrderRequest") == placed)
        await desk.end()
    }

    @Test("JN4-O1: the positions are being asked for anew when the stop is gone: the sale does not leave on the old ones, and Keel says what went")
    func positionsForgottenMeanwhile() async throws {
        let desk = try await Desk(), store = desk.store
        let session = try await desk.review()
        let placed = await desk.sent("PlaceOrderRequest")
        await desk.rig.gateway.hang()
        let confirming = Task { await store.confirmReview(shown: session.shownIdentity) }
        _ = await desk.rig.gateway.waitForRequest("CancelOrderRequest")
        await desk.rig.broker.forget(.positions)
        await desk.rig.gateway.resume()
        await confirming.value
        #expect(await desk.sent("PlaceOrderRequest") == placed)
        #expect(session.review.preview.refusalText?.contains("190.00") == true, "\(session.review.preview.refusalText ?? "nothing")")
        await desk.end()
    }
}
