import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
import KeelTestSupport

/// A21: the note about an order that was sent says what became of it, and one figure has one source in the review.
@Suite("KeelCore A21 — the note of a sent order, the source of the margin")
@MainActor
struct SentOrderNoteTests {
    typealias Fixture = TradingStoreFixture
    private static let sentence = "Buy 100 NVDA, limit 184.00, day order"

    private func order(_ status: IBOrderStatus, id: String = "o1", price: Double? = nil, reason: String? = nil) throws -> Order {
        let nvda = try #require(CanonicalMarket.contract(for: "NVDA"))
        return try Order(
            id: id, orderId: 1, accountId: "DU0000001", contract: nvda, side: .buy, orderType: "LMT", totalQuantity: 100,
            limitPrice: 184, averageFillPrice: price, status: status, rejectReason: reason
        )
    }

    @Test("Each end of an order has its own words, in both languages, and an order at work keeps the first ones")
    func words() throws {
        let english = Localizer(language: .english)
        func text(open: [Order] = [], completed: [CompletedOrder] = [], _ language: Localizer? = nil) -> String {
            var note = SentOrderNote(orderId: "o1", sentence: Self.sentence)
            note.follow(open: open, completed: completed)
            return note.text(language ?? english)
        }
        #expect(text(open: [try order(.submitted)]) == "Sent to IBKR: \(Self.sentence).")
        #expect(text(open: [try order(.filled, id: "another")]) == "Sent to IBKR: \(Self.sentence).")
        #expect(text(completed: [CompletedOrder(order: try order(.filled, price: 183.98), outcome: .filled)])
            == "Filled at 183.98: \(Self.sentence).")
        #expect(text(completed: [CompletedOrder(order: try order(.cancelled), outcome: .cancelled)]) == "Cancelled: \(Self.sentence).")
        #expect(text(completed: [CompletedOrder(order: try order(.cancelled), outcome: .expired)]) == "Expired: \(Self.sentence).")
        #expect(text(completed: [CompletedOrder(order: try order(.cancelled), outcome: .cancelled, statusText: CompletedOrder.endedUnseenText)])
            == "\(Self.sentence) no longer works.")
        #expect(text(open: [try order(.inactive, reason: "No margin.")])
            == "Rejected by IBKR: \(Self.sentence). IBKR says: No margin.")

        let chinese = Localizer(language: .simplifiedChinese)
        let cancelled = text(completed: [CompletedOrder(order: try order(.cancelled), outcome: .cancelled)], chinese)
        #expect(cancelled.hasPrefix("\u{5DF2}\u{64A4}\u{5355}"))
        // Simplified Chinese for "No longer works:"
        let unseenZh = text(completed: [CompletedOrder(order: try order(.cancelled), outcome: .cancelled, statusText: CompletedOrder.endedUnseenText)], chinese)
        #expect(unseenZh.hasPrefix("\u{4E0D}\u{518D}\u{6709}\u{6548}\u{FF1A}"))

        // Once ended unseen, a late finished-orders update does not change the fate or trigger a second note (`A240`).
        var late = SentOrderNote(orderId: "o1", sentence: Self.sentence)
        late.follow(open: [], completed: [CompletedOrder(order: try order(.cancelled), outcome: .cancelled, statusText: CompletedOrder.endedUnseenText)])
        #expect(late.fate == .endedUnseen)
        late.follow(open: [], completed: [CompletedOrder(order: try order(.cancelled), outcome: .cancelled, statusText: "Cancelled by Trader")])
        #expect(late.fate == .endedUnseen)

        var refused = SentOrderNote(orderId: "o1", sentence: Self.sentence)
        #expect(refused.kind == .info)
        refused.reject(reason: "No margin")
        refused.follow(open: [try order(.inactive)], completed: [])
        #expect(refused.fate == .rejected(reason: "No margin"))
        #expect(refused.kind == .warning)
    }

    /// Sends `Buy 100 NVDA` with a limit far below the market, so that it stays at work, and gives its id.
    private func send(_ store: KeelStore, _ clock: TestClock) async throws -> String {
        let before = Set(store.liveOpenOrders.map(\.id))
        #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
        var ticket = try #require(store.orderTicket())
        ticket.type("170", in: .limitPrice)
        #expect(ticket.commit(.limitPrice) == true)
        store.updateOrderDraft(ticket.draft)
        #expect(store.openOrderReview())
        let session = try #require(store.openedReview())
        await Fixture.arm(session, clock)
        await store.confirmReview(shown: store.openedReview()?.shownIdentity)
        await store.flushBrokerEvents()
        return try #require(store.liveOpenOrders.first { !before.contains($0.id) }).id
    }

    private func confirmCancel(_ store: KeelStore, _ clock: TestClock, id: String) async {
        for _ in 0..<20 where store.liveOpenOrders.contains(where: { $0.id == id }) {
            clock.advance(seconds: 1)
            await store.flushBrokerEvents()
        }
        #expect(!store.liveOpenOrders.contains { $0.id == id })
    }

    private func note(_ store: KeelStore) -> InlineNote? { store.undoSnapshot.note(for: KeelStore.orderNotes) }

    @Test("Cancelling the order at the broker changes the note that said it was sent")
    func cancelled() async throws {
        try await Fixture.run { store, clock in
            let id = try await send(store, clock)
            #expect(note(store)?.text.hasPrefix("Sent to IBKR: Buy 100 NVDA") == true)
            try await store.broker.cancelOrder(id: id)
            await store.flushBrokerEvents()
            #expect(note(store)?.text.hasPrefix("Sent to IBKR") == true)
            // IBKR confirms a moment later.
            await confirmCancel(store, clock, id: id)
            #expect(note(store)?.text.hasPrefix("Cancelled: Buy 100 NVDA") == true)
        }
    }

    @Test("A rejection stands in the note as a warning with IBKR's words; another order changes nothing")
    func rejected() async throws {
        try await Fixture.run { store, clock in
            let id = try await send(store, clock)
            await store.followSentOrder(rejection: ("another", "No margin"))
            #expect(note(store)?.text.hasPrefix("Sent to IBKR") == true)
            await store.followSentOrder(rejection: (id, "No margin."))
            #expect(note(store)?.text.hasSuffix("IBKR says: No margin.") == true)
            #expect(note(store)?.kind == .warning)
        }
    }

    @Test("A note that was dismissed does not come back when its order ends")
    func dismissed() async throws {
        try await Fixture.run { store, clock in
            let id = try await send(store, clock)
            await store.dismissInlineNote(in: KeelStore.orderNotes)
            try await store.broker.cancelOrder(id: id)
            await confirmCancel(store, clock, id: id)
            #expect(note(store) == nil)
        }
    }

    @Test("Once IB has answered, the margin below the review is IB's too, with the same figure and the same name")
    func oneSource() async throws {
        try await Fixture.run(likeGateway: true) { store, clock in
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            #expect(store.openOrderReview())
            // The form says it once, under the margin; the review under each figure that IBKR's answer will replace (`A209`).
            let form = try #require(store.orderTicket()).footer.cells
            #expect(form.filter { $0.detail == "Keel estimate" }.map(\.id) == ["margin"])
            let session = try #require(store.openedReview())
            #expect(session.review.impactCells.filter { $0.detail == "Keel estimate" }.map(\.id) == ["buyingPower", "commission", "margin"])
            await Fixture.arm(session, clock)
            guard case .ready(let preview) = session.review.answer else {
                Issue.record("The simulated broker answers a preview")
                return
            }
            let cell = try #require(session.review.impactCells.first { $0.id == "margin" })
            #expect(cell.detail == "IB preview")
            let change: Double = try #require(preview.initMarginChange)
            #expect(cell.value == KeelFormat.signed(change))
            #expect(session.review.preview.marginRows.contains { $0.change == cell.value })
        }
    }
}
