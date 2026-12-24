import Foundation
import KeelDomain
import KeelStorage
import KeelTestSupport
import Testing
@testable import KeelCore

/// What the window and the review say is what IBKR gets (`PLAN.md` G06).
@Suite("KeelCore G06: the order window says the whole order")
struct WholeOrderTests {
    typealias Fixture = TradingFixture

    // MARK: - A price cap that is taken away

    private func capped(_ type: String, language: SupportedLanguage = .english) throws -> OrderTicketViewModel {
        let order = try Order(
            orderId: 4_021, contract: Fixture.nvda(), side: .buy, orderType: type, totalQuantity: 100,
            limitPrice: 185, auxPrice: type == "REL" ? 0.01 : nil, tif: .day
        )
        return try OrderTicketViewModel(modifying: order, environment: Fixture.environment(language: language))
    }

    private func enter(_ text: String, _ field: OrderTicketField, in ticket: inout OrderTicketViewModel) {
        ticket.focus(field)
        ticket.type(text, in: field)
        let isTaken = ticket.commit(field)
        #expect(isTaken)
    }

    @Test("An emptied cap is a change of its own, alone and together with a quantity", arguments: ["MIDPRICE", "REL"])
    func emptiedCap(type: String) throws {
        var ticket = try capped(type)
        #expect(ticket.patch.isEmpty && ticket.reviewDisabledReason != nil)
        enter("", .priceCap, in: &ticket)
        #expect(ticket.patch == BrokerOrderPatch(removesPriceCap: true))
        #expect(ticket.reviewDisabledReason == nil)
        #expect(ticket.changes.map { [$0.id, $0.label, $0.before, $0.after] } == [["priceCap", "Price cap", "185.00", "None"]])
        let review = OrderReviewViewModel.order(in: ticket)
        #expect(!review.sentence.contains("185"))
        #expect(review.speech.changes == ["Price cap, Before 185.00, After None"])

        enter("150", .size, in: &ticket)
        #expect(ticket.patch == BrokerOrderPatch(quantity: 150, removesPriceCap: true))
        #expect(ticket.changes.map(\.id).sorted() == ["priceCap", "quantity"])

        // The change that was written elsewhere, such as in the popover of the table, is the same one here.
        var other = try capped(type)
        other.take(ticket.patch)
        #expect(other.draft.priceCap == nil && other.patch == ticket.patch)

        // A cap that is typed again is a change of the price.
        enter("186", .priceCap, in: &ticket)
        #expect(ticket.patch == BrokerOrderPatch(quantity: 150, priceCap: 186))
    }

    @Test("The row of an emptied cap stands in Chinese too")
    func emptiedCapInChinese() throws {
        var ticket = try capped("MIDPRICE", language: .simplifiedChinese)
        enter("", .priceCap, in: &ticket)
        // "None".
        #expect(ticket.changes.map(\.after) == ["\u{65E0}"])
    }

    // MARK: - The attached stop

    private func bracketed(
        _ stop: BracketStopTypeChoice, side: OrderSide = .buy, language: SupportedLanguage = .english
    ) throws -> OrderTicketViewModel {
        var settings = KeelSettings()
        settings.defaultBracketStopType = stop
        var ticket = try Fixture.ticket(side: side, environment: Fixture.environment(settings: settings, language: language))
        ticket.setBracket(true)
        enter(side == .buy ? "180.67" : "188.20", .bracketStop, in: &ticket)
        return ticket
    }

    @Test("A stop limit names both prices and what may happen, in the form, in the strip and in the review")
    func attachedStopLimit() throws {
        let ticket = try bracketed(.stopLimit)
        #expect(ticket.footer.cells.first { $0.id == "loss" }?.detail == "Stop 180.67, limit 180.67. May not fill.")
        #expect(ticket.bracket.linkText.hasSuffix("the stop sells at 180.67 or higher only. If the price falls through it, the order may stay unfilled."))
        let review = OrderReviewViewModel.order(in: ticket)
        let note = try #require(review.notes.first)
        #expect(note.contains("Sell stop 180.67, then limit 180.67"))
        #expect(note.contains("may stay unfilled"))
        // What is said is what is sent.
        #expect(review.previewRequest?.bracket?.stopPrice == 180.67 && review.previewRequest?.bracket?.stopLimitPrice == 180.67)

        let short = try bracketed(.stopLimit, side: .sell)
        #expect(short.footer.cells.first { $0.id == "loss" }?.detail == "Stop 188.20, limit 188.20. May not fill.")
        #expect(OrderReviewViewModel.order(in: short).notes.first?.contains("the stop buys at 188.20 or lower only") == true)
    }

    @Test("A plain stop has one price and no such sentence")
    func attachedStop() throws {
        let ticket = try bracketed(.stop)
        #expect(ticket.footer.cells.first { $0.id == "loss" }?.detail.hasSuffix("away") == true)
        let review = OrderReviewViewModel.order(in: ticket)
        #expect(!ticket.bracket.linkText.contains("unfilled"))
        #expect(review.notes.first?.contains("Sell stop 180.67") == true)
        #expect(review.notes.allSatisfy { !$0.contains("limit 180.67") && !$0.contains("unfilled") })
        #expect(review.previewRequest?.bracket?.stopLimitPrice == nil)
    }

    @Test("Both kinds of attached stop in Chinese", arguments: BracketStopTypeChoice.allCases, OrderSide.allCases)
    func attachedStopInChinese(stop: BracketStopTypeChoice, side: OrderSide) throws {
        let ticket = try bracketed(stop, side: side, language: .simplifiedChinese)
        let review = OrderReviewViewModel.order(in: ticket)
        for text in review.notes + ticket.footer.cells.map(\.detail) + [ticket.bracket.linkText] {
            #expect(EnglishLeftovers.words(in: text).isEmpty, "\(text)")
        }
        // "then limit"
        #expect(review.notes.first?.contains("\u{968F}\u{540E}\u{9650}\u{4EF7}") == (stop == .stopLimit))
    }

    // MARK: - The offset of a relative order

    @Test("An offset of 0.01 goes to percent and back, and is never 0", arguments: [5.0, 221.26, 900.0], OrderSide.allCases)
    func offsetUnits(price: Double, side: OrderSide) throws {
        let quote = Fixture.quote(last: price, bid: price, ask: price)
        var ticket = try Fixture.ticket(.relative, side: side, environment: Fixture.environment(quote: quote))
        enter("0.01", .offset, in: &ticket)
        ticket.chooseOffsetUnit(.percent)
        let percent = try #require(ticket.draft.offsetValue)
        #expect(percent == (price == 5 ? 0.2 : 0.01))
        #expect(ticket.error(for: .offset) == nil && ticket.reviewDisabledReason == nil)
        ticket.chooseOffsetUnit(.amount)
        let dollars = try #require(ticket.draft.offsetValue)
        // 0.01 % of 221.26 is two cents, of 900 nine.
        #expect(abs(dollars - (price == 5 ? 0.01 : price == 900 ? 0.09 : 0.02)) < 1e-9)
        #expect(ticket.reviewDisabledReason == nil)
    }

    @Test("An offset of nothing, or without a quote, becomes the smallest one")
    func smallestOffset() throws {
        var ticket = try Fixture.ticket(.relative, environment: Fixture.environment())
        enter("0", .offset, in: &ticket)
        ticket.chooseOffsetUnit(.percent)
        #expect(ticket.draft.offsetValue == 0.01)
        enter("0.01", .offset, in: &ticket)
        let last = Fixture.quote(last: 5, bid: 5, ask: 5)
        var cheap = try Fixture.ticket(.relative, environment: Fixture.environment(quote: last))
        cheap.chooseOffsetUnit(.percent)
        enter("0.01", .offset, in: &cheap)
        cheap.chooseOffsetUnit(.amount)
        #expect(cheap.draft.offsetValue == 0.01)
    }

    // MARK: - Orders that come and go during a review

    @Test("An order of another program that appears during the review of a close is named, and Confirm waits for its box")
    func orderAppears() throws {
        let environment = try Fixture.environment(held: 600)
        let own = try Fixture.workingOrder(id: 4_022, type: "LMT", quantity: 100, aux: nil, limit: 200)
        let foreign = try Fixture.workingOrder(id: 0, clientId: 7)
        var review = Fixture.ready(try OrderReviewViewModel.close(environment: environment, workingOrders: [own]).get())
        for warning in review.warnings where warning.mustTick { review.toggleWarning(warning.id) }
        #expect(review.arming.isArmed)
        let before = review.speech

        review.receive(environment, workingOrders: [own, foreign])
        #expect(!review.arming.isArmed)
        let line = try #require(review.warnings.first { $0.id == "elsewhere" })
        #expect(line.mustTick && !line.isTicked && line.text.contains("Sell stop 172.00 \u{00D7} 600"))
        #expect(review.speech.news(since: before) == [line.text])
        // The boxes that were ticked stay ticked.
        let open = review.warnings.filter { $0.mustTick && !$0.isTicked }.map(\.id)
        #expect(open == ["elsewhere"])
        #expect(review.previewRequest?.cancelsWorkingOrderIds == [own.id])

        review.toggleWarning("elsewhere")
        #expect(review.arming.isArmed)
        // The same orders again change nothing.
        review.receive(environment, workingOrders: [own, foreign])
        #expect(review.arming.isArmed)
        // The other program moves its stop: the line says the new price and wants its tick again.
        review.receive(environment, workingOrders: [own, try Fixture.workingOrder(id: 0, aux: 173, clientId: 7)])
        #expect(review.warnings.first { $0.id == "elsewhere" }?.text.contains("173.00") == true)
        #expect(!review.arming.isArmed)

        // A second one is a new line to tick.
        let second = try Fixture.workingOrder(id: 77, type: "LMT", quantity: 50, aux: nil, limit: 190, clientId: 9)
        review.receive(environment, workingOrders: [own, foreign, second])
        let both = try #require(review.warnings.first { $0.id == "elsewhere" })
        #expect(!both.isTicked && both.text.contains("190.00 \u{00D7} 50") && !review.arming.isArmed)

        review.receive(environment, workingOrders: [own])
        #expect(!review.warnings.contains { $0.id == "elsewhere" })
        #expect(review.arming.isArmed)
    }

    @Test("A trailing stop that follows the market keeps its line and its tick")
    func trailingStopMoves() throws {
        let environment = try Fixture.environment(held: 600)
        func trailing(_ start: Double) throws -> Order {
            try Order(
                orderId: 0, clientId: 7, contract: Fixture.nvda(), side: .sell, orderType: "TRAIL", totalQuantity: 600, auxPrice: 3,
                trailStopPrice: start, tif: .gtc, status: .submitted
            )
        }
        var review = Fixture.ready(try OrderReviewViewModel.close(environment: environment, workingOrders: [trailing(180)]).get())
        for warning in review.warnings where warning.mustTick { review.toggleWarning(warning.id) }
        #expect(review.arming.isArmed)
        let words = review.warnings.map(\.text)
        review.receive(environment, workingOrders: [try trailing(181)])
        #expect(review.arming.isArmed && review.warnings.map(\.text) == words)
    }

    @Test("An order that would have been cancelled with the close and is gone takes its line along")
    func orderGoes() throws {
        let environment = try Fixture.environment(held: 600)
        let stop = try Fixture.workingOrder()
        var review = try OrderReviewViewModel.close(environment: environment, workingOrders: [stop]).get()
        #expect(review.warnings.contains { $0.text.contains("Sell stop 172.00") })
        review.receive(environment, workingOrders: [])
        #expect(!review.warnings.contains { $0.text.contains("Sell stop 172.00") })
        #expect(!review.warnings.contains { $0.id == OrderReviewViewModel.cancelledOrdersId })
        // The broker still hears of it: it holds the closing order back when the stop has filled (A105).
        #expect(review.previewRequest?.cancelsWorkingOrderIds == [stop.id])
    }

    @Test("A new sell order that would sell more than is held is named in the review of a sale")
    func orderAppearsBesideSale() throws {
        let environment = try Fixture.environment(held: 600)
        var ticket = try Fixture.ticket(side: .sell, environment: environment)
        enter("400", .size, in: &ticket)
        var review = OrderReviewViewModel.order(in: ticket)
        #expect(!review.warnings.contains { $0.id == "working" })
        review.receive(environment, workingOrders: [try Fixture.workingOrder(id: 0, clientId: 7)])
        #expect(review.warnings.first { $0.id == "working" }?.mustTick == true)
        review.receive(environment, workingOrders: [])
        #expect(!review.warnings.contains { $0.id == "working" })
    }

    // MARK: - The review is read out

    @Test("The figures of the preview are said when they arrive, line by line as they stand there", arguments: SupportedLanguage.allCases)
    func speech(language: SupportedLanguage) throws {
        var ticket = try Fixture.ticket(environment: Fixture.environment(language: language))
        enter("50", .size, in: &ticket)
        var review = OrderReviewViewModel.order(in: ticket)
        let before = review.speech
        #expect(before.lines.first == review.sentence)
        #expect(review.sentence.contains("50") && review.sentence.contains("NVDA"))
        #expect(before.lines.contains(try #require(review.hours?.status)))
        #expect(before.lines.contains(try #require(review.preview.askingText)))

        review.receive(preview: Fixture.preview(warning: nil))
        let news = review.speech.news(since: before)
        #expect(news.count == 4)
        for figure in ["90,000.00", "+4,603.00", "94,603.00", "80,000.00", "249,999.00", "$1.30"] {
            #expect(news.contains { $0.contains(figure) }, "\(figure) in \(news)")
        }
        #expect(!review.speech.lines.contains { $0 == before.asking })
        if language == .english {
            #expect(news.first == "Initial margin, Before 90,000.00, Change +4,603.00, After 94,603.00")
        } else {
            for line in review.speech.lines { #expect(EnglishLeftovers.words(in: line).subtracting(["IBKR", "IB"]).isEmpty, "\(line)") }
        }
        #expect(review.speech.news(since: review.speech).isEmpty)
    }

    @Test("A close says what it cancels, and an exercise what it does", arguments: SupportedLanguage.allCases)
    func speechOfCloseAndExercise(language: SupportedLanguage) throws {
        let close = try OrderReviewViewModel.close(
            environment: Fixture.environment(held: 600, language: language), workingOrders: [Fixture.workingOrder()]
        ).get()
        #expect(close.speech.lines.contains { $0.contains("172.00") && $0.contains("600") })
        #expect(close.speech.warnings == close.warnings.map(\.text))

        let call = try Fixture.call()
        let exercise = try OrderReviewViewModel.exercise(
            .exercise, environment: Fixture.environment(call, quote: Fixture.optionQuote(), held: 2, language: language)
        ).get()
        #expect(exercise.speech.lines.first == exercise.sentence)
        #expect(exercise.speech.exercise.count == 1 && exercise.speech.exercise[0].contains("200"))
        #expect(exercise.speech.asking.isEmpty)
    }
}

/// An option is quoted in cents, also below a dollar (left by G05).
@Suite("KeelCore G06: the price of an option below a dollar")
struct CheapOptionTests {
    @Test("The order window, the review and the sentence write 0.45", arguments: SupportedLanguage.allCases)
    func orderWindow(language: SupportedLanguage) throws {
        let call = try TradingFixture.call()
        let quote = TradingFixture.quote(last: 0.45, bid: 0.4, ask: 0.5)
        var ticket = try TradingFixture.ticket(environment: TradingFixture.environment(call, quote: quote, language: language))
        ticket.focus(.limitPrice)
        ticket.type("0.45", in: .limitPrice)
        let isTaken = ticket.commit(.limitPrice)
        #expect(isTaken)
        let review = OrderReviewViewModel.order(in: ticket)
        #expect(review.sentence.contains("0.45"))
        for text in review.speech.lines + ticket.footer.cells.map(\.detail) { #expect(!text.contains("0.4500"), "\(text)") }
        let order = try TradingFixture.workingOrder(type: "LMT", quantity: 2, aux: nil, limit: 0.45, contract: call)
        #expect(PeekPositionKinds.orderTitle(order) == "Sell limit 0.45")
        let phrases = TradingPhrases(localizer: Localizer(language: language), now: Date(timeIntervalSince1970: 0))
        #expect(phrases.title(of: OrderTicketViewModel.draft(for: order)).hasSuffix("0.45"))
    }
}

/// Leftovers of A48: one name for one order.
@Suite("KeelCore G06: a stop limit has one name")
struct StopLimitNameTests {
    @Test("The preview calls a stop limit by the price the table of orders and the order window name")
    func oneName() throws {
        let order = try TradingFixture.workingOrder(type: "STP LMT", quantity: 100, aux: 172, limit: 171)
        #expect(PeekPositionKinds.orderTitle(order) == "Sell stop limit 171.00")
        #expect(OrderDescriber.describe(order, context: OrderDescriptionContext(quote: TradingFixture.quote(), now: Date(timeIntervalSince1970: 0))).title == "Sell stop limit 171.00")
        // The line of the order still lies at the price it waits for.
        #expect(PeekPositionKinds.primaryOrderPrice(order) == 172)
        let stop = try TradingFixture.workingOrder()
        #expect(PeekPositionKinds.orderTitle(stop) == "Sell stop 172.00")
    }
}
