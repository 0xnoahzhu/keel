import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
import KeelStorage
import KeelTestSupport

/// Step A88: conditions on any stock, and what an order is called wherever it is told.
@Suite("KeelCore A88 — the order window and what orders are called")
struct OrderWordsTests {
    typealias Fixture = TradingFixture

    // MARK: Conditions (`ORDERS-1`, `ORDERS-2`)

    /// The ticket with the condition editor on `text`, and IBKR's `answer` about `symbol`.
    private func editing(_ text: String, asked symbol: String, _ answer: TicketSymbolLookup.Answer) throws -> OrderTicketViewModel {
        var environment = try Fixture.environment()
        environment.conditionLookup = TicketSymbolLookup(symbol: symbol, answer: answer)
        var ticket = try Fixture.ticket(environment: environment)
        ticket.openConditionEditor()
        ticket.updateConditionEditor { ($0.symbolText, $0.priceText) = (text, "900") }
        return ticket
    }

    @Test("A symbol Keel has not met is asked for; only IBKR's own No makes it unknown, and an answer about an earlier text says nothing")
    func lookedUp() throws {
        let asking = try editing("cost", asked: "COST", .waiting)
        #expect(asking.more.editor?.note == TicketNotice("Asking IBKR about COST\u{2026}", isRefusal: false))
        #expect(asking.more.editor?.commitReason != nil)

        #expect(try editing("cost", asked: "COST", .unknown).more.editor?.note == TicketNotice("Unknown symbol.", isRefusal: true))
        #expect(try editing("cost", asked: "COS", .unknown).more.editor?.note.text == "Asking IBKR about COST\u{2026}")
        #expect(try editing("cost", asked: "COST", .refused("IBKR did not answer.")).more.editor?.note == TicketNotice("IBKR did not answer.", isRefusal: true))

        // The answer has come: the condition can be taken, and the order says it.
        var known = try editing("cost", asked: "COST", .waiting)
        var environment = known.environment
        let cost = try Contract.stock("COST")
        environment.conditionContracts.append(cost)
        known.receive(environment)
        #expect(known.more.editor?.commitReason == nil)
        let isTaken = known.commitConditionEditor()
        #expect(isTaken)
        #expect(known.footer.sentence.contains("COST is"))
        #expect(known.draft.conditions.first?.symbol == "COST")
    }

    private static let foreign = [
        OrderConditionSpec(kind: .price, operator: .above, symbol: "SPY", threshold: 615),
        OrderConditionSpec(kind: .percent, operator: .above, symbol: "SPY", threshold: 2),
        OrderConditionSpec(kind: .volume, operator: .above, symbol: "SPY", threshold: 1_000_000),
        OrderConditionSpec(kind: .margin, operator: .below, threshold: 30),
        OrderConditionSpec(kind: .time, operator: .above, timeString: "20261222 10:00:00 US/Eastern"),
        OrderConditionSpec(kind: .price, operator: .above, threshold: 615)
    ]

    @Test("A condition of another program is told by its kind, in both languages, and never with an empty name or a price of zero")
    func conditionsOfOthers() throws {
        let english = [
            "SPY is above 615.00", "the change of SPY is above +2.00%", "the volume of SPY is above 1,000,000",
            "the margin cushion is below 30%", "the time is after 10:00 AM ET on Dec 22", "another symbol is above 615.00"
        ]
        for (condition, words) in zip(Self.foreign, english) {
            #expect(condition.words(isCancel: false) == words)
            for language in [SupportedLanguage.english, .simplifiedChinese] {
                var environment = try Fixture.environment(language: language)
                environment.conditionLookup = nil
                var ticket = try Fixture.ticket(environment: environment)
                var draft = ticket.draft
                draft.conditions = [condition]
                ticket.receive(draft: draft)
                for told in [ticket.footer.sentence, ticket.more.conditionText] {
                    #expect(!told.contains("SYMBOL") && !told.contains(" 0.00") && !told.contains("  "), "\(told)")
                    if language == .english {
                        #expect(told.contains(words), "\(told)")
                    } else {
                        #expect(!told.contains(words) && EnglishLeftovers.words(in: told).isEmpty, "\(told)")
                    }
                }
            }
        }
        // A number that did not come is a dash.
        let empty = OrderConditionSpec(kind: .volume, operator: .above, symbol: "SPY")
        #expect(empty.words(isCancel: false) == "the volume of SPY is above \(KeelFormat.emDash)")
    }

    // MARK: Offsets (`ORDERS-3`)

    @Test("An emptied offset is asked for and never sent as zero; a typed zero counts", arguments: [
        (OrderMenuEntryId.trailingStopLimit, OrderTicketField.limitOffset), (.relative, .offset), (.snapToMidpoint, .offset), (.snapToMarket, .offset)
    ])
    func emptiedOffset(_ type: OrderMenuEntryId, _ field: OrderTicketField) throws {
        var ticket = try Fixture.ticket(type)
        ticket.type("", in: field)
        let isRead = ticket.commit(field)
        #expect(!isRead)
        #expect(ticket.footer.reviewDisabledReason != nil)
        #expect(ticket.prices.fields.first { $0.id == field }?.error?.isEmpty == false)
        ticket.type("0", in: field)
        #expect(ticket.prices.fields.first { $0.id == field }?.error == nil)
    }

    // MARK: Auctions and dates (`REH-O5`, `REH-O7`)

    @Test("An order for an auction waits for it, says when, and marks no session on the bar", arguments: [
        OrderMenuEntryId.marketOnClose, .limitOnClose, .marketOnOpen, .limitOnOpen
    ])
    func auctions(_ type: OrderMenuEntryId) throws {
        for language in [SupportedLanguage.english, .simplifiedChinese] {
            let ticket = try Fixture.ticket(type, environment: Fixture.environment(language: language))
            let bar = try #require(ticket.hours.bar)
            #expect(bar.segments.allSatisfy { !$0.isCovered })
            let place = try #require(bar.auctionPosition)
            #expect(place > 0 && place < 1)
        }
        let timing = OrderDescriber.timing(of: try Fixture.ticket(type).draft, schedule: .usEquities, now: Fixture.now)
        #expect(timing.sentence.hasPrefix("Waits for the \(type == .marketOnOpen || type == .limitOnOpen ? "opening" : "closing") auction"), "\(timing)")
        #expect(try Fixture.ticket(.limit).hours.bar?.auctionPosition == nil)
    }

    @Test("Good till date says its date and hour, in both languages")
    func goodTillDate() throws {
        let order = try Order(
            orderId: 7, contract: Fixture.nvda(), side: .buy, orderType: "LMT", totalQuantity: 10, limitPrice: 180, tif: .gtd, goodTillDate: "20261230"
        )
        #expect(TradingPhrases.timeInForceLabel(of: order, schedule: .usEquities, now: Fixture.now) == "Good till Dec 30, 4:00 PM ET")
        let chinese = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: Fixture.now)
        let text = chinese.timeInForceText(of: order, schedule: .usEquities)
        #expect(text.contains("\u{7F8E}\u{4E1C} 4:00 PM") && EnglishLeftovers.words(in: text).isEmpty, "\(text)")
        // What the preview panel writes in English comes out the same in Chinese.
        #expect(PeekWording(localizer: Localizer(language: .simplifiedChinese), now: Fixture.now).text("Good till Dec 30, 4:00 PM ET") == text)
    }

    // MARK: The review (`REH-O14`, `REH-O16`, `REH-O18`)

    private func review(_ type: OrderMenuEntryId = .limit, language: SupportedLanguage = .english) throws -> OrderReviewViewModel {
        OrderReviewViewModel.order(in: try Fixture.ticket(type, environment: Fixture.environment(language: language)), workingOrders: [])
    }

    private static let routine = "If your order is not immediately executable, our systems may, depending on market conditions, reject your order if its "
        + "limit price is more than the allowed amount away from the reference price at that time. If this happens, you will not receive a fill. "
        + "This is a control designed to ensure that we comply with our regulatory obligations to avoid submitting disruptive orders to the marketplace."

    @Test("IBKR's note that comes with every waiting order is shown without a box; a text Keel does not know keeps its box")
    func routineNote() throws {
        for (text, ticks) in [
            (Self.routine, false), (Self.routine + "\nYour order is 40% away from the market.", true), ("Your account has no trading permission.", true),
            ("If this happens, you will not receive a fill.", true)
        ] {
            var review = try review()
            review.receive(preview: Fixture.preview(warning: text))
            let warning = try #require(review.warnings.first { $0.text.contains(text.prefix(30)) }, "\(text)")
            #expect(warning.mustTick == ticks, "\(text)")
        }
    }

    @Test("What says Now follows the market in the review, and the mark on its chart too; the order stands as it was written")
    func nowFollows() throws {
        var review = try review(.relative)
        let before = review.details
        let chart = try #require(review.chart)
        review.receive(try Fixture.environment(quote: Fixture.quote(last: 190.02, bid: 190.00, ask: 190.04)))
        #expect(review.details.map(\.label) == before.map(\.label))
        for (old, new) in zip(before, review.details) where old.label != "Now" { #expect(old == new) }
        #expect(review.details.first { $0.label == "Now" }?.value != before.first { $0.label == "Now" }?.value)
        let after = try #require(review.chart)
        #expect(after.line(.marker)?.price != chart.line(.marker)?.price)
        #expect(after.lines.filter { $0.id != .marker } == chart.lines.filter { $0.id != .marker })
    }

    @Test("A line IBKR gives no figure for is left out of the review")
    func noFigureNoLine() throws {
        func cells(_ outside: Double?) throws -> [String] {
            var environment = try Fixture.environment()
            environment.settings.defaultTradingHours = .extended
            var review = OrderReviewViewModel.order(in: try Fixture.ticket(environment: environment), workingOrders: [])
            review.receive(preview: Fixture.preview(outsideInitial: outside))
            return review.impactCells.map(\.id)
        }
        #expect(try !cells(nil).contains("outsideMargin"))
        #expect(try cells(95_000).contains("outsideMargin"))
    }

    // MARK: The form (`REH-O15`, `REH-P24`)

    @Test("Risk $ without a stop says so once, at its field")
    func riskSaidOnce() throws {
        var ticket = try Fixture.ticket()
        ticket.chooseSizeMode(.riskDollars)
        #expect(ticket.size.line?.isRefusal == true && ticket.size.addStopTitle != nil)
        #expect(ticket.size.field.error == nil)
        #expect(ticket.footer.isReasonAtField && ticket.footer.reviewDisabledReason != nil)
        ticket.addStop()
        #expect(!ticket.footer.isReasonAtField)
    }

    @Test("The share of a net liquidation that is zero or less is a dash", arguments: [0.0, -5_000.0])
    func shareOfNothing(_ net: Double) throws {
        let ticket = try Fixture.ticket(environment: Fixture.environment(account: Fixture.account(netLiquidation: net)))
        let share = try #require(ticket.footer.cells.compactMap(\.detail).first { $0.localizedCaseInsensitiveContains("net liq") })
        #expect(share.contains(KeelFormat.emDash) && !share.contains("%"), "\(share)")
    }

    // MARK: Charts (`REH-O6`)

    @Test("An order that also works at the early venue says 24/7 behind its tag, one with extended hours EXT")
    func hoursOnTheTag() throws {
        let phrases = TradingPhrases(localizer: .english, now: Fixture.now)
        func suffix(outside: Bool, early: Bool) throws -> String {
            phrases.hoursSuffix(of: try Order(
                orderId: 7, contract: Fixture.nvda(), side: .buy, orderType: "LMT", totalQuantity: 10, limitPrice: 180, tif: .gtc,
                outsideRth: outside, includeEarly: early
            ))
        }
        #expect(try suffix(outside: false, early: false).isEmpty)
        #expect(try suffix(outside: true, early: false) == " \u{00B7} EXT")
        #expect(try suffix(outside: true, early: true) == " \u{00B7} 24/7")
    }
}

/// Points 12 to 18 of the step: what a rehearsal of the orders found last.
@Suite("KeelCore A88 — orders that reduce, wait or were typed wrongly")
struct OrderSafetyTests {
    typealias Fixture = TradingFixture

    // MARK: Stop and target behind an order that reduces (`REH-O21`)

    private static func attaching() -> KeelSettings {
        var settings = KeelSettings()
        settings.attachBracketByDefault = true
        return settings
    }

    @Test("Settings attach stop and target to an order that opens or adds, never to one that reduces, closes or turns a position", arguments: [
        (OrderSide.buy, 0, true), (.buy, 200, true), (.sell, 0, true), (.sell, -200, true), (.sell, 200, false), (.buy, -200, false)
    ])
    func attachedOnlyToEntries(side: OrderSide, held: Int, attached: Bool) throws {
        let environment = try Fixture.environment(held: held, settings: Self.attaching())
        var ticket = try Fixture.ticket(side: side, environment: environment)
        #expect(ticket.draft.hasBracket == attached)
        #expect((ticket.draft.bracketStopPrice != nil) == attached)
        for quantity in ["100", "200", "300"] {
            ticket.type(quantity, in: .size)
            ticket.commit(.size)
            #expect(ticket.draft.hasBracket == attached, "\(quantity)")
        }
    }

    @Test("The question is asked again when the side is switched in a draft that was edited, and when the position changes")
    func askedAgain() throws {
        var ticket = try Fixture.ticket(environment: Fixture.environment(held: 200, settings: Self.attaching()))
        ticket.type("180", in: .limitPrice)
        ticket.commit(.limitPrice)
        #expect(ticket.draft.isTouched && ticket.draft.hasBracket)
        ticket.chooseSide(.sell)
        #expect(!ticket.draft.hasBracket)
        #expect(ticket.draft.bracketStopPrice == nil && ticket.metrics.warnings.allSatisfy { !$0.text.contains("attached") })
        ticket.chooseSide(.buy)
        let stop = try #require(ticket.draft.bracketStopPrice)
        #expect(ticket.draft.hasBracket && abs(stop - 180 * 0.98) < 0.0051)

        // Another account, or a fill of another order: the shares are held now, or are not held any more.
        ticket.receive(try Fixture.environment(held: -200, settings: Self.attaching()))
        #expect(!ticket.draft.hasBracket)
        ticket.receive(try Fixture.environment(held: 0, settings: Self.attaching()))
        #expect(ticket.draft.hasBracket)
        // A draft that was written down and read again goes on asking.
        let read = try JSONDecoder().decode(OrderDraft.self, from: JSONEncoder().encode(ticket.draft))
        #expect(read == ticket.draft)
    }

    @Test("What the user switched by hand stays, whatever the position does")
    func byHandStays() throws {
        var off = try Fixture.ticket(environment: Fixture.environment(settings: Self.attaching()))
        off.setBracket(false)
        off.type("180", in: .limitPrice)
        off.chooseSide(.sell)
        off.receive(try Fixture.environment(held: -100, settings: Self.attaching()))
        #expect(!off.draft.hasBracket)

        var on = try Fixture.ticket(side: .sell, environment: Fixture.environment(held: 200, settings: Self.attaching()))
        on.setBracket(true)
        #expect(on.draft.hasBracket)
        on.receive(try Fixture.environment(quote: Fixture.quote(last: 185, bid: 184.98, ask: 185.02), held: 200, settings: Self.attaching()))
        #expect(on.draft.hasBracket)
    }

    @Test("Switched on for a reducing order, the window says that the shares are bought back, and the review asks for a tick", arguments: [
        (OrderSide.sell, 200, "buy 100 shares back"), (.buy, -200, "sell 100 shares again")
    ])
    func saidAndTicked(side: OrderSide, held: Int, words: String) throws {
        for language in [SupportedLanguage.english, .simplifiedChinese] {
            var ticket = try Fixture.ticket(side: side, environment: Fixture.environment(held: held, language: language))
            #expect(ticket.footer.notices.allSatisfy { !$0.text.contains(words) })
            ticket.setBracket(true)
            // No loss at the stop and no gain at the target: there is no position that they close.
            #expect(ticket.bracket.outcomeText.isEmpty)
            #expect(ticket.metrics.riskDollars == nil && ticket.chart.zones.isEmpty)
            let review = OrderReviewViewModel.order(in: ticket, workingOrders: [])
            let warning = try #require(review.warnings.first { $0.id == "reenter" })
            #expect(warning.mustTick && !warning.isTicked)
            #expect(ticket.footer.notices.contains { $0.text == warning.text })
            #expect(!review.arming.isArmed)
            if language == .english {
                #expect(warning.text.contains(words))
            } else {
                #expect(EnglishLeftovers.words(in: warning.text).isEmpty && warning.text.contains("100"), "\(warning.text)")
            }
        }
        let opening = try Fixture.ticket(side: side, environment: Fixture.environment(settings: Self.attaching()))
        #expect(opening.draft.hasBracket && !opening.bracket.outcomeText.isEmpty)
        #expect(!OrderReviewViewModel.order(in: opening, workingOrders: []).warnings.contains { $0.id == "reenter" })
    }

    // MARK: Orders that wait (`REH-O5`, `REH-O22`)

    private static let spy = OrderConditionSpec(kind: .price, operator: .above, symbol: "SPY", threshold: 620)

    @Test("A draft that waits for a condition or a time says for what, and never that it works now")
    func draftWaits() throws {
        func sentence(_ conditions: [OrderConditionSpec], after time: String? = nil, tif: TimeInForce = .day, at now: Date = Fixture.now) throws -> String {
            var draft = try Fixture.ticket().draft
            (draft.conditions, draft.goodAfterTime, draft.tif) = (conditions, time, tif)
            return OrderDescriber.timing(of: draft, schedule: .usEquities, now: now).sentence
        }
        #expect(try sentence([Self.spy]) == "Waits for SPY above 620.00. Ends at 4:00 PM ET.")
        #expect(try sentence([Self.spy], after: "2:30 PM") == "Waits for SPY above 620.00 and 2:30 PM ET. Ends at 4:00 PM ET.")
        // A time that is over holds nothing back.
        #expect(try sentence([Self.spy], after: "9:35 AM", at: Fixture.eastern(2026, 12, 3, 11)) == "Waits for SPY above 620.00. Ends at 4:00 PM ET.")
        #expect(try sentence([Self.spy], tif: .gtc).hasPrefix("Waits for SPY above 620.00, then every trading day"))
        #expect(try sentence([Self.spy], at: Fixture.eastern(2026, 12, 3, 7)).hasPrefix("Waits for SPY above 620.00. Starts"))
        let other = OrderConditionSpec(kind: .volume, operator: .below, symbol: "QQQ", threshold: 1_000)
        let first = OrderConditionSpec(kind: .price, operator: .above, symbol: "SPY", threshold: 620, conjunctionIsAnd: false)
        #expect(try sentence([first, other], after: "2:30 PM").hasPrefix("Waits for SPY above 620.00 or the volume of QQQ below 1,000, and 2:30 PM ET."))

        var cancels = try Fixture.ticket().draft
        cancels.cancelCondition = Self.spy
        #expect(OrderDescriber.timing(of: cancels, schedule: .usEquities, now: Fixture.now).sentence.hasPrefix("Working now."))
    }

    @Test("The same in Chinese, in the window and in the review")
    func waitsInChinese() throws {
        var ticket = try Fixture.ticket(environment: Fixture.environment(language: .simplifiedChinese))
        var draft = ticket.draft
        (draft.conditions, draft.goodAfterTime) = ([Self.spy], "2:30 PM")
        ticket.receive(draft: draft)
        for text in [ticket.hours.status, try #require(OrderReviewViewModel.order(in: ticket, workingOrders: []).hours).status] {
            #expect(text.contains("SPY") && text.contains("620.00") && text.contains("2:30 PM"), "\(text)")
            #expect(EnglishLeftovers.words(in: text).isEmpty, "\(text)")
        }
    }

    private static func order(
        _ status: IBOrderStatus, conditions: [OrderConditionSpec] = [], after time: String? = nil, whyHeld: String? = nil, tif: TimeInForce = .day
    ) throws -> Order {
        try Order(
            orderId: 7, contract: Fixture.nvda(), side: .buy, orderType: "LMT", totalQuantity: 5, limitPrice: 180, tif: tif, goodAfterTime: time,
            conditions: conditions, status: status, whyHeld: whyHeld
        )
    }

    @Test("An order at IBKR says what it waits for, in both languages, with and without IBKR's own reason")
    func orderWaits() throws {
        let words = "Waits for SPY above 620.00 and 2:30 PM ET."
        for reason in [nil, "condition", "goodAfterTime,condition"] {
            let order = try Self.order(.preSubmitted, conditions: [Self.spy], after: "2:30 PM", whyHeld: reason)
            #expect(order.waitingReason(now: Fixture.now)?.text == words, "\(reason ?? "none")")
            let chinese = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: Fixture.now).line(words)
            #expect(chinese.contains("620.00") && EnglishLeftovers.words(in: chinese).isEmpty, "\(chinese)")
        }
        #expect(try Self.order(.preSubmitted, after: "2:30 PM").waitingReason(now: Fixture.now)?.text == "Waits until 2:30 PM ET.")
        // Every reason has its Chinese words, those of IBKR and those of a stop behind an entry too.
        for text in [
            "Waits for the entry to fill.", "Waits for the entry to fill, then for its trigger price (172.00).", "Waits for its trigger price (172.00).",
            "Waits for its order condition.", "Waits for a condition Keel does not show.", "Shares to borrow are being located.",
            "Waits for its start time.", "Sending to IBKR.", "Held at IBKR.", "Waits for Monday 9:30 AM ET.",
            "Waits for the closing auction (4:00 PM ET)."
        ] {
            let chinese = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: Fixture.now).line(text)
            #expect(chinese != text && EnglishLeftovers.words(in: chinese).isEmpty, "\(chinese)")
        }
        // A Day order whose time is still to come does not work, though its status says so. Once IBKR has sent it, conditions hold nothing.
        let early = try Self.order(.submitted, after: "2:30 PM")
        #expect(early.waitingReason(now: Fixture.now)?.text == "Waits until 2:30 PM ET.")
        #expect(OrderDescriber.describe(early, context: OrderDescriptionContext(now: Fixture.now)).state == "Held at IB")
        #expect(try Self.order(.submitted, conditions: [Self.spy]).waitingReason(now: Fixture.now) == nil)
        #expect(try Self.order(.submitted, after: "2:30 PM", tif: .gtc).waitingReason(now: Fixture.now) == nil)
    }

    // MARK: Typed wrongly (`REH-O25`, `REH-O29`)

    @Test("A limit more than ten percent through the market needs a tick, on both sides", arguments: [
        (OrderSide.buy, "1840", true), (.buy, "203", true), (.buy, "200", false), (.sell, "18.41", true), (.sell, "165", true), (.sell, "170", false)
    ])
    func slippedPoint(side: OrderSide, limit: String, ticks: Bool) throws {
        var ticket = try Fixture.ticket(side: side, environment: Fixture.environment(held: side == .sell ? 500 : 0))
        ticket.type(limit, in: .limitPrice)
        ticket.commit(.limitPrice)
        let warning = try #require(OrderReviewViewModel.order(in: ticket, workingOrders: []).warnings.first { $0.id == "through" })
        #expect(warning.mustTick == ticks)
        #expect(ticket.footer.notices.contains { $0.text == warning.text })
    }

    @Test("A typed part of a share says what became of it; a whole number has nothing to say")
    func partOfAShare() throws {
        for language in [SupportedLanguage.english, .simplifiedChinese] {
            var ticket = try Fixture.ticket(environment: Fixture.environment(language: language))
            ticket.type("10.5", in: .size)
            ticket.commit(.size)
            #expect(ticket.draft.quantity == 10)
            let line = try #require(ticket.size.line).text
            if language == .english { #expect(line.hasPrefix("Whole shares only: 10 = $")) }
            #expect(EnglishLeftovers.words(in: line).isEmpty || language == .english, "\(line)")
            // One line, as before: nothing below it moves.
            #expect(ticket.size.field.help.isEmpty)
            ticket.type("10", in: .size)
            ticket.commit(.size)
            #expect(ticket.size.line?.text.hasPrefix("= $") == true)
        }
        var option = try Fixture.ticket(environment: Fixture.environment(Fixture.call(), quote: Fixture.optionQuote()))
        option.type("2.5", in: .size)
        option.commit(.size)
        // A part of a contract is refused in words, not rounded.
        #expect(option.size.field.error == "Whole contracts only, 1 or more")
    }

    // MARK: Options (`REH-O34`)

    @Test("Stops and trails proposed for an option stand ten percent away and at least three times the spread", arguments: [0.04, 0.30])
    func optionDistances(spread: Double) throws {
        let quote = Quote(symbol: "NVDA", last: 5.00, bid: 5.00 - spread / 2, ask: 5.00 + spread / 2)
        let least = max(0.5, 3 * spread) - 1e-9
        for side in [OrderSide.buy, .sell] {
            let environment = try Fixture.environment(Fixture.call(), quote: quote, held: side == .sell ? 5 : 0)
            for type in [OrderMenuEntryId.stop, .stopLimit, .marketIfTouched, .trailingStop] {
                for ticket in [try Fixture.ticket(type, side: side, environment: environment), try switched(to: type, side: side, environment)] {
                    guard ticket.draft.menuEntryId == type else { continue }
                    let price = ticket.draft.stopPrice ?? ticket.draft.triggerPrice
                    let distance = try #require(price.map { abs($0 - 5) } ?? ticket.draft.trailing?.value)
                    #expect(distance >= least && distance < least + 0.11, "\(type) \(side) \(distance)")
                }
            }
        }
        // Shares keep their one percent.
        #expect(try #require(Fixture.ticket(.trailingStop).draft.trailing?.value) == 1.84)
    }

    private func switched(to type: OrderMenuEntryId, side: OrderSide, _ environment: OrderTicketEnvironment) throws -> OrderTicketViewModel {
        var ticket = try Fixture.ticket(side: side, environment: environment)
        ticket.chooseType(type)
        return ticket
    }

    @Test("The trail of an option that costs a few cents never takes its stop to zero")
    func cheapOption() throws {
        let quote = Quote(symbol: "NVDA", last: 0.06, bid: 0.04, ask: 0.08)
        let ticket = try Fixture.ticket(.trailingStop, side: .sell, environment: Fixture.environment(Fixture.call(), quote: quote, held: 5))
        let trail = try #require(ticket.draft.trailing?.value)
        #expect(trail > 0 && trail < 0.06)
        #expect(try #require(ticket.metrics.levels.start) > 0)
    }
}

/// The condition editor with the store and the broker behind it.
@Suite("KeelCore A88 — a condition on a stock Keel has not met")
@MainActor
struct ConditionLookupTests {
    typealias Fixture = TradingStoreFixture

    @Test("A symbol in no list and no position is found at the broker, a made-up one is refused, and the answer for an earlier text is dropped")
    func throughTheStore() async throws {
        try await Fixture.run { store, clock in
            let contract = try #require(store.knownContract(forSymbol: "NVDA"))
            #expect(store.knownContract(forSymbol: "COST") == nil)
            @MainActor func ask(_ symbol: String) async -> OrderTicketEnvironment? {
                store.watchConditionSymbol(symbol)
                for _ in 0..<20 { await Task.yield() }
                clock.advance(seconds: 0.4)
                await Fixture.settle {
                    let environment = store.orderTicketEnvironment(for: contract)
                    return environment?.conditionLookup?.answer != .waiting || environment?.conditionContracts.contains { $0.symbol == symbol } == true
                }
                return store.orderTicketEnvironment(for: contract)
            }
            store.watchConditionSymbol("SPY")
            // Typed on before the pause is over: nobody asks about the first one.
            store.watchConditionSymbol("XQ")
            let unknown = try #require(await ask("XQZJ"))
            #expect(unknown.conditionLookup == TicketSymbolLookup(symbol: "XQZJ", answer: .unknown))
            let known = try #require(await ask("COST"))
            #expect(known.conditionLookup?.answer == .waiting)
            #expect(known.conditionContracts.contains { $0.symbol == "COST" })
            store.watchConditionSymbol(nil)
        }
    }
}
