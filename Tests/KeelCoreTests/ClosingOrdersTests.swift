import Foundation
import KeelDomain
import KeelTestSupport
import Testing
@testable import KeelCore

/// A close never turns a position round (`PLAN.md` A35).
@Suite("KeelCore A35: a close stays a close")
struct ClosingOrdersTests {
    typealias Fixture = TradingFixture

    /// What `close nvda …` in the palette puts into the order window.
    private func typed(_ line: String, held: Int) throws -> OrderTicketViewModel {
        let environment = try Fixture.environment(held: held)
        let command = OrderCommandParser.parse(
            line,
            universe: [try Fixture.nvda()],
            quotes: ["NVDA": Fixture.quote()],
            account: environment.account,
            positions: [environment.position].compactMap(\.self),
            now: Fixture.now
        )
        return OrderTicketViewModel(draft: try #require(command.draft), environment: environment)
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
        #expect(try typed("close nvda 1000", held: 600).reviewDisabledReason == reason)
        var ticket = try typed("close nvda", held: 600)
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
        #expect(try typed("close nvda 101", held: -100).reviewDisabledReason == "You are short 100 NVDA: a closing order cannot be larger.")
    }

    @Test("orders-5: a position that became smaller, went or turned while the window was open is not closed twice")
    func changedPosition() throws {
        for (held, reason) in [
            (200, "You hold 200 NVDA: a closing order cannot be larger."),
            (0, "The NVDA position has changed: this order would not close it."),
            (-600, "The NVDA position has changed: this order would not close it.")
        ] {
            var ticket = try typed("close nvda", held: 600)
            ticket.receive(try Fixture.environment(held: held))
            #expect(ticket.reviewDisabledReason == reason)
        }
    }

    @Test("orders-5: on its other side, or with a stop, the order is no close and is not treated as one")
    func notAClose() throws {
        var ticket = try typed("close nvda", held: 600)
        ticket.chooseSide(.buy)
        #expect(!ticket.draft.isClosingPosition)
        #expect(OrderReviewViewModel.order(in: ticket).kind == .place)
        ticket.chooseSide(.sell)
        enterSize("1000", in: &ticket)
        let short = OrderReviewViewModel.order(in: ticket)
        #expect(short.kind == .place && short.warnings.contains { $0.id == "short" && $0.mustTick })

        var bracket = try typed("close nvda", held: 600)
        bracket.setBracket(true)
        #expect(bracket.reviewDisabledReason == "A closing order takes no stop and target.")
    }

    @Test("orders-5: a second closing order is refused while the first one works, typed or clicked")
    func secondClose() throws {
        let first = try Fixture.workingOrder(type: "LMT", quantity: 400, aux: nil, limit: 184, reference: OrderReviewViewModel.closingReference)
        let review = OrderReviewViewModel.order(in: try typed("close nvda 400", held: 600), workingOrders: [first])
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
            OrderReviewViewModel.order(in: try typed("close nvda", held: 600), workingOrders: [foreign, own])
        ] {
            let warning = try #require(review.warnings.first { $0.id == "elsewhere" })
            #expect(warning.mustTick && !warning.isBlocking)
            #expect(warning.text == "Closing leaves Sell stop 172.00 \u{00D7} 600 working. It was placed in another app and could open a new "
                + "position when it fills. Cancel it there, for example in TWS or IBKR Mobile.")
            // It is not among those that go.
            #expect(review.previewRequest?.cancelsWorkingOrderIds == [own.id])
            #expect(!review.warnings.contains { $0.id == "cancel-\(foreign.id)" || $0.id == "working" })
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

    @Test("orders-4: the palette asks for the price of a typed order that has none, and only then")
    func missingPrice() throws {
        let environment = PaletteEnvironment(
            contracts: [try Fixture.nvda(), try Contract.stock("AMD")],
            quotes: [try Fixture.nvda().id: Fixture.quote()],
            account: try Fixture.account(),
            now: Fixture.now
        )
        func palette(_ text: String) -> CommandPaletteViewModel { CommandPaletteViewModel(environment: environment, query: text) }
        #expect(palette("sell 100 amd stp 150 @ 149").contractWithoutPrice?.symbol == "AMD")
        #expect(palette("sell 100 nvda stp 150 @ 149").contractWithoutPrice == nil)
        #expect(palette("amd").contractWithoutPrice == nil)
        let row = try #require(palette("sell 100 amd stp 150 @ 149").highlightedRow)
        #expect(!row.isEnabled && row.order?.buttons.isEmpty == true)
        #expect(row.order?.lines.first?.text == "No price for AMD yet: without it Keel cannot tell what \u{201C}stp 150\u{201D} is for.")
    }

    @Test("orders-2: what the user typed is quoted as it was typed, also in Chinese", arguments: [
        ("sell 100 nvda moc stop 170", ["stop 170"]), ("close nvda @ 190 stop 195", ["stop 195"]), ("sell 100 nvda stop 170 stop 171", ["stop 170", "stop 171"]),
        ("buy 100 nvda moo day", ["day"]), ("buy 100 nvda gtc day", ["gtc", "day"]), ("buy 100 nvda market stop 190", ["stop 190", "market"])
    ])
    func quotedWords(line: String, words: [String]) throws {
        for language in [SupportedLanguage.english, .simplifiedChinese] {
            let environment = PaletteEnvironment(
                contracts: [try Fixture.nvda()],
                quotes: [try Fixture.nvda().id: Fixture.quote()],
                positions: [try Position(contract: Fixture.nvda(), quantity: 600, averagePrice: 100)],
                account: try Fixture.account(),
                now: Fixture.now,
                localizer: Localizer(language: language)
            )
            let card = try #require(CommandPaletteViewModel(environment: environment, query: line).highlightedRow?.order)
            let blocks = card.lines.filter { $0.level == .block }.map(\.text)
            for word in words {
                #expect(blocks.contains { $0.contains("\u{201C}\(word)\u{201D}") }, "\(line): \(word) in \(blocks)")
            }
        }
    }
}
