import Foundation
import KeelDomain
import KeelTestSupport
import Testing
@testable import KeelCore

/// A close never turns a position round (`PLAN.md` A35).
@Suite("KeelCore A35: a close stays a close")
struct ClosingOrdersTests {
    typealias Fixture = TradingFixture

    /// A closing order of `quantity` shares, all that is held without one, in the order window.
    private func closing(_ quantity: Int? = nil, held: Int) throws -> OrderTicketViewModel {
        let quote = Fixture.quote()
        let draft = OrderDraft(
            contract: try Fixture.nvda(), side: held > 0 ? .sell : .buy, orderType: "LMT", quantity: quantity ?? abs(held),
            limitPrice: held > 0 ? quote.bid : quote.ask, isClosingPosition: true, isTouched: true, proposedPrices: [.limit]
        )
        return OrderTicketViewModel(draft: draft, environment: try Fixture.environment(held: held))
    }

    private func enterSize(_ text: String, in ticket: inout OrderTicketViewModel) {
        ticket.focus(.size)
        ticket.type(text, in: .size)
        let isTaken = ticket.commit(.size)
        #expect(isTaken)
    }

    private func block(_ review: OrderReviewViewModel) -> [String] {
        review.warnings.filter(\.isBlocking).map(\.text)
    }

    @Test("orders-5: a close that is larger than the position is refused in the window and in the review, whoever made it larger")
    func largerThanHeld() throws {
        let reason = "You hold 600 NVDA: a closing order cannot be larger."
        #expect(try closing(1000, held: 600).reviewDisabledReason == reason)
        var ticket = try closing(held: 600)
        #expect(ticket.reviewDisabledReason == nil)
        enterSize("1000", in: &ticket)
        #expect(ticket.draft.quantity == 1_000)
        #expect(ticket.reviewDisabledReason == reason)
        let review = OrderReviewViewModel.order(in: ticket)
        #expect(block(review) == [reason])
        #expect(!Fixture.ready(review).footer.isConfirmEnabled)

        enterSize("600", in: &ticket)
        #expect(ticket.reviewDisabledReason == nil)
        #expect(block(OrderReviewViewModel.order(in: ticket)).isEmpty)
        // Only the size of the order is left to be ticked.
        var fitting = Fixture.ready(OrderReviewViewModel.order(in: ticket))
        for warning in fitting.warnings where warning.mustTick { fitting.toggleWarning(warning.id) }
        #expect(fitting.footer.isConfirmEnabled)
        #expect(try closing(101, held: -100).reviewDisabledReason == "You are short 100 NVDA: a closing order cannot be larger.")
    }

    @Test("orders-5: a position that became smaller, went or turned while the window was open is not closed twice")
    func changedPosition() throws {
        for (held, reason) in [
            (200, "You hold 200 NVDA: a closing order cannot be larger."),
            (0, "The NVDA position has changed: this order would not close it."),
            (-600, "The NVDA position has changed: this order would not close it.")
        ] {
            var ticket = try closing(held: 600)
            ticket.receive(try Fixture.environment(held: held))
            #expect(ticket.reviewDisabledReason == reason)
        }
    }

    @Test("orders-5: on its other side, or with a stop, the order is no close and is not treated as one")
    func notAClose() throws {
        var ticket = try closing(held: 600)
        ticket.chooseSide(.buy)
        #expect(!ticket.draft.isClosingPosition)
        #expect(OrderReviewViewModel.order(in: ticket).kind == .place)
        ticket.chooseSide(.sell)
        enterSize("1000", in: &ticket)
        let short = OrderReviewViewModel.order(in: ticket)
        #expect(short.kind == .place && short.warnings.contains { $0.id == "short" && $0.mustTick })

        var bracket = try closing(held: 600)
        bracket.setBracket(true)
        #expect(bracket.reviewDisabledReason == "A closing order takes no stop and target.")
    }

    @Test("orders-5: a second closing order is refused while the first one works, typed or clicked")
    func secondClose() throws {
        let first = try Fixture.workingOrder(type: "LMT", quantity: 400, aux: nil, limit: 184, reference: OrderReviewViewModel.closingReference)
        let review = OrderReviewViewModel.order(in: try closing(400, held: 600), workingOrders: [first])
        #expect(block(review) == ["A closing order for NVDA is already working."])
        #expect(!Fixture.ready(review).footer.isConfirmEnabled)
    }

    @Test("orders-8: the review of a close names the orders that Keel cannot cancel, and where that is possible", arguments: [
        (0, 7), (4_100, 7), (0, 0)
    ])
    func ordersOfOtherPrograms(orderId: Int, clientId: Int) throws {
        let foreign = try Fixture.workingOrder(id: orderId, clientId: clientId)
        let own = try Fixture.workingOrder(id: 4_022, type: "LMT", quantity: 100, aux: nil, limit: 200)
        let environment = try Fixture.environment(held: 600)
        for review in [
            try OrderReviewViewModel.close(environment: environment, workingOrders: [foreign, own]).get(),
            OrderReviewViewModel.order(in: try closing(held: 600), workingOrders: [foreign, own])
        ] {
            let warning = try #require(review.warnings.first { $0.id == "elsewhere" })
            #expect(warning.mustTick && !warning.isBlocking)
            #expect(warning.text == "Closing leaves Sell stop 172.00 \u{00D7} 600 working. It was placed in another app and could open a new "
                + "position when it fills. Cancel it there, for example in TWS or IBKR Mobile.")
            // It is not among those that go.
            #expect(review.previewRequest?.cancelsWorkingOrderIds == [own.id])
            #expect(!review.warnings.contains { $0.id == "working" })
            let goes = try #require(review.warnings.first { $0.id == OrderReviewViewModel.cancelledOrdersId })
            #expect(goes.text == "Closing cancels your Sell limit 200.00 \u{00D7} 100 on NVDA.")
        }
        let chinese = try OrderReviewViewModel.close(
            environment: Fixture.environment(held: 600, language: .simplifiedChinese), workingOrders: [foreign, own]
        ).get()
        #expect(chinese.warnings.allSatisfy { EnglishLeftovers.words(in: $0.text).subtracting(["TWS"]).isEmpty })
    }

    @Test("orders-8: a part that is closed counts Keel's own orders, which stay")
    func partWithOwnOrders() throws {
        let stop = try Fixture.workingOrder()
        let review = try OrderReviewViewModel.close(
            quantity: 200, environment: Fixture.environment(held: 600), workingOrders: [stop]
        ).get()
        let warning = try #require(review.warnings.first { $0.id == "working" })
        #expect(warning.mustTick && warning.text.contains("sells 200 more than you hold"))
        #expect(!review.warnings.contains { $0.id == "elsewhere" })
    }

}
