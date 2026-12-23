import Foundation
import Testing
@testable import KeelDomain

/// 24/7 and weekends below the window (A57): `HOURS-SPEC.md` and the strings of `docs/dev/GATEWAY-FACTS.md`.
@Suite("KeelDomain A57 — 24/7 and weekends")
struct AroundTheClockTests {
    private static let nvda = Result { try Contract.stock("NVDA") }

    private static func eastern(_ month: Int, _ day: Int, _ minute: Int, year: Int = 2026) -> Date {
        TradeDate(year: year, month: month, day: day).easternDate(minuteOfDay: minute)
    }

    private static func day(_ month: Int, _ day: Int, year: Int = 2026) -> TradeDate { TradeDate(year: year, month: month, day: day) }

    /// The market of the prototype: its first weekend begins on the evening of its today, Friday December 4.
    private static let mock = SessionSchedule.usEquities.applying(
        weekendTrading: WeekendTrading(firstFriday: .canonicalMockToday, sundayEarlyStartMinute: 1_080)
    )

    /// What the real Gateway answered for AAPL on EARLY before and after its upgrade (`GATEWAY-FACTS.md`).
    private static let before = "20261221:2000-20261221:2100;20261222:2000-20261222:2100;20261223:2000-20261223:2100;20261225:CLOSED;20261226:CLOSED;20261225:2000-20261227:2100"
    private static let after = "20261222:2000-20261222:2100;20261223:2000-20261223:2100;20261225:2000-20261227:2100;20261228:2000-20261228:2100"
    private static let smart = "20261221:2100-20261222:2000;20261222:2100-20261223:2000;20261223:2100-20261224:1700;20261225:CLOSED;20261226:CLOSED;20261227:2100-20261228:2000"
    private static let smartLiquid = "20261222:0930-20261222:1600;20261223:0930-20261223:1600;20261224:0930-20261224:1300;20261225:CLOSED;20261226:CLOSED;20261227:2100-20261228:2000"

    // MARK: - Hours

    @Test("Both strings of the real Gateway: evenings are Early, the range over Christmas is one weekend of Monday's trade date", arguments: [before, after])
    func goldenHours(_ text: String) throws {
        let hours = try AroundTheClockHours(tradingHours: text, timeZoneId: "US/Eastern")
        #expect(hours.isTraded)
        #expect(hours.intervals.filter(\.isWeekend).count == 1)
        let schedule = try Contract(
            conId: 265_598, symbol: "AAPL", kind: .stock, exchange: "SMART", tradingHours: Self.smart, liquidHours: Self.smartLiquid
        ).sessionSchedule(timeZoneId: "US/Eastern").applying(aroundTheClock: hours)
        func expect(_ day: Int, _ minute: Int, _ kind: SessionKind, _ tradeDay: Int, _ line: SourceLocation = #_sourceLocation) {
            let moment = Self.eastern(12, day, minute)
            #expect(schedule.session(at: moment) == kind, "Dec \(day) \(minute)", sourceLocation: line)
            #expect(schedule.tradeDate(at: moment) == Self.day(12, tradeDay), "Dec \(day) \(minute)", sourceLocation: line)
        }
        expect(22, 1_199, .after, 22)
        expect(22, 1_200, .early, 23)
        expect(22, 1_260, .overnight, 23)
        expect(23, 1_230, .early, 24)
        // Christmas Eve closes at 1:00 PM and at 5:00 PM; nothing opens on its evening, and the weekend begins although Friday is a holiday.
        expect(24, 779, .regular, 24)
        expect(24, 1_100, .closed, 24)
        #expect(schedule.session(at: Self.eastern(12, 24, 1_230)) == .closed)
        #expect(schedule.session(at: Self.eastern(12, 25, 720)) == .closed)
        expect(25, 1_200, .weekend, 28)
        expect(26, 720, .weekend, 28)
        expect(27, 1_259, .weekend, 28)
        expect(27, 1_260, .overnight, 28)
    }

    @Test("A stock without a contract on EARLY has neither the Early hour nor the weekend; one whose hours are not named keeps those of the calendar")
    func notTraded() {
        let none = SessionSchedule.usEquities.applying(aroundTheClock: .notTraded)
        let unnamed = SessionSchedule.usEquities.applying(aroundTheClock: .unnamed)
        let evening = Self.eastern(12, 22, 1_220), saturday = Self.eastern(12, 19, 720)
        #expect(none.session(at: evening) == .closed && none.session(at: saturday) == .closed)
        #expect(unnamed.session(at: evening) == .early && unnamed.session(at: saturday) == .weekend)
        // The trade date is the market's, whether the stock is traded or not.
        #expect(none.tradeDate(at: saturday) == Self.day(12, 21) && unnamed.tradeDate(at: saturday) == Self.day(12, 21))
    }

    @Test("The first weekend began on Friday, December 18: before it Sunday evenings were Early from 6:00 PM")
    func firstWeekend() {
        let schedule = SessionSchedule.usEquities
        #expect(schedule.session(at: Self.eastern(12, 11, 1_230)) == .closed)
        #expect(schedule.session(at: Self.eastern(12, 13, 1_110)) == .early)
        #expect(schedule.session(at: Self.eastern(12, 18, 1_200)) == .weekend)
        #expect(schedule.session(at: Self.eastern(12, 20, 1_110)) == .weekend)
        #expect(schedule.weekend(before: Self.day(12, 21))?.durationMinutes == 49 * 60)
    }

    @Test("Before a Monday without trading the weekend lasts as long as IBKR says and belongs to Tuesday")
    func holidayOnMonday() throws {
        let hours = try AroundTheClockHours(
            tradingHours: "20270114:2000-20270114:2100;20270115:2000-20270118:2100;20270119:2000-20270119:2100", timeZoneId: "US/Eastern"
        )
        let schedule = SessionSchedule.usEquities.applying(aroundTheClock: hours)
        let tuesday = Self.day(1, 19, year: 2027)
        for (day, minute) in [(15, 1_200), (16, 600), (17, 1_300), (18, 600), (18, 1_259)] {
            let moment = Self.eastern(1, day, minute, year: 2027)
            #expect(schedule.session(at: moment) == .weekend && schedule.tradeDate(at: moment) == tuesday, "Jan \(day) \(minute)")
        }
        #expect(schedule.session(at: Self.eastern(1, 18, 1_260, year: 2027)) == .overnight)
        #expect(schedule.coverage(for: .always, tradeDate: tuesday, now: Self.eastern(1, 16, 600, year: 2027)).segments.first?.hoursLong == 73)
        #expect(schedule.statusSentence(choice: .always, now: Self.eastern(1, 16, 600, year: 2027)) == "Working now, through the weekend. Ends Tuesday 8:00 PM ET.")
    }

    @Test("After a half day the evening is closed from 5:00 to 8:00 PM, then the weekend begins")
    func halfDayBeforeAWeekend() {
        let schedule = SessionSchedule.usEquities.applying(weekendTrading: WeekendTrading(firstFriday: Self.day(11, 27), sundayEarlyStartMinute: nil))
        #expect(schedule.session(at: Self.eastern(11, 27, 1_019)) == .after)
        #expect(schedule.session(at: Self.eastern(11, 27, 1_020)) == .closed)
        #expect(schedule.session(at: Self.eastern(11, 27, 1_200)) == .weekend)
        #expect(schedule.coverage(for: .always, tif: .gtc, tradeDate: Self.day(11, 27), now: Self.eastern(11, 27, 600)).segments.map(\.kind)
            == [.early, .overnight, .pre, .regular, .after, .closed, .weekend])
        #expect(schedule.statusSentence(choice: .always, now: Self.eastern(11, 27, 600)) == "Working now. Ends at 5:00 PM ET. GTC goes on through the weekend.")
    }

    @Test("Over both changes of the clocks a weekend ends on Sunday at 9:00 PM New York time", arguments: [(3, 12, 48), (11, 5, 50)])
    func changesOfTheClocks(month: Int, friday: Int, hours: Int) {
        let schedule = SessionSchedule.usEquities
        let start = Self.eastern(month, friday, 1_200, year: 2027), end = Self.eastern(month, friday + 2, 1_260, year: 2027)
        #expect(end.timeIntervalSince(start) == Double(hours) * 3_600)
        #expect(schedule.session(at: start) == .weekend && schedule.session(at: start.addingTimeInterval(-1)) == .after)
        #expect(schedule.session(at: end) == .overnight && schedule.session(at: end.addingTimeInterval(-1)) == .weekend)
        // Every half hour between them.
        #expect(stride(from: 0, to: Double(hours) * 3_600, by: 1_800).allSatisfy { schedule.session(at: start.addingTimeInterval($0)) == .weekend })
    }

    // MARK: - Sentences

    struct Said: Sendable, CustomTestStringConvertible {
        let date: Int, minute: Int, choice: TradingHoursChoice, day: String, gtc: String
        init(_ date: Int, _ minute: Int, _ choice: TradingHoursChoice, day: String, gtc: String) {
            (self.date, self.minute, self.choice, self.day, self.gtc) = (date, minute, choice, day, gtc)
        }
        var testDescription: String { "Dec \(date), minute \(minute), \(choice.rawValue)" }
    }

    static let said: [Said] = [
        Said(4, 832, .regular,
             day: "Working now. Ends at 4:00 PM ET.",
             gtc: "Working now, and every trading day from 9:30 AM to 4:00 PM ET."),
        Said(4, 832, .extended,
             day: "Working now. Ends at 8:00 PM ET.",
             gtc: "Working now, and every trading day from 9:00 PM the evening before to 8:00 PM ET."),
        Said(4, 832, .always,
             day: "Working now. Ends at 8:00 PM ET. GTC goes on through the weekend.",
             gtc: "Working now, day and night, weekends too, until it fills or you cancel it."),
        Said(4, 1230, .regular,
             day: "Starts Monday 9:30 AM ET.",
             gtc: "Starts Monday 9:30 AM ET, then every trading day from 9:30 AM to 4:00 PM ET."),
        Said(4, 1230, .extended,
             day: "Starts Sunday 9:00 PM ET.",
             gtc: "Starts Sunday 9:00 PM ET, then every trading day from 9:00 PM the evening before to 8:00 PM ET."),
        Said(4, 1230, .always,
             day: "Working now, through the weekend. Ends Monday 8:00 PM ET.",
             gtc: "Working now, day and night, weekends too, until it fills or you cancel it."),
        Said(5, 720, .regular,
             day: "Starts Monday 9:30 AM ET.",
             gtc: "Starts Monday 9:30 AM ET, then every trading day from 9:30 AM to 4:00 PM ET."),
        Said(5, 720, .extended,
             day: "Starts Sunday 9:00 PM ET.",
             gtc: "Starts Sunday 9:00 PM ET, then every trading day from 9:00 PM the evening before to 8:00 PM ET."),
        Said(5, 720, .always,
             day: "Working now, through the weekend. Ends Monday 8:00 PM ET.",
             gtc: "Working now, day and night, weekends too, until it fills or you cancel it."),
        Said(6, 1259, .regular,
             day: "Starts at 9:30 AM ET tomorrow.",
             gtc: "Starts at 9:30 AM ET tomorrow, then every trading day from 9:30 AM to 4:00 PM ET."),
        Said(6, 1259, .extended,
             day: "Starts at 9:00 PM ET.",
             gtc: "Starts at 9:00 PM ET, then every trading day from 9:00 PM the evening before to 8:00 PM ET."),
        Said(6, 1259, .always,
             day: "Working now, through the weekend. Ends at 8:00 PM ET tomorrow.",
             gtc: "Working now, day and night, weekends too, until it fills or you cancel it."),
        Said(6, 1260, .regular,
             day: "Starts at 9:30 AM ET tomorrow.",
             gtc: "Starts at 9:30 AM ET tomorrow, then every trading day from 9:30 AM to 4:00 PM ET."),
        Said(6, 1260, .extended,
             day: "Working now. Ends at 8:00 PM ET tomorrow.",
             gtc: "Working now, and every trading day from 9:00 PM the evening before to 8:00 PM ET."),
        Said(6, 1260, .always,
             day: "Working now. Ends at 8:00 PM ET tomorrow.",
             gtc: "Working now, day and night, weekends too, until it fills or you cancel it."),
        Said(7, 600, .regular,
             day: "Working now. Ends at 4:00 PM ET.",
             gtc: "Working now, and every trading day from 9:30 AM to 4:00 PM ET."),
        Said(7, 600, .extended,
             day: "Working now. Ends at 8:00 PM ET.",
             gtc: "Working now, and every trading day from 9:00 PM the evening before to 8:00 PM ET."),
        Said(7, 600, .always,
             day: "Working now. Ends at 8:00 PM ET.",
             gtc: "Working now, day and night, weekends too, until it fills or you cancel it."),
        Said(8, 1220, .regular,
             day: "Starts at 9:30 AM ET tomorrow.",
             gtc: "Starts at 9:30 AM ET tomorrow, then every trading day from 9:30 AM to 4:00 PM ET."),
        Said(8, 1220, .extended,
             day: "Starts at 9:00 PM ET.",
             gtc: "Starts at 9:00 PM ET, then every trading day from 9:00 PM the evening before to 8:00 PM ET."),
        Said(8, 1220, .always,
             day: "Working now. Ends at 8:00 PM ET tomorrow.",
             gtc: "Working now, day and night, weekends too, until it fills or you cancel it.")
    ]

    @Test("The status sentences of HOURS-SPEC §2 at seven moments", arguments: said)
    func statusSentences(_ said: Said) {
        let now = Self.eastern(12, said.date, said.minute)
        #expect(Self.mock.statusSentence(choice: said.choice, tif: .day, now: now) == said.day)
        #expect(Self.mock.statusSentence(choice: said.choice, tif: .gtc, now: now) == said.gtc)
    }

    @Test("The toolbar names the weekend and its end")
    func toolbar() {
        #expect(Self.mock.sessionInfo(at: Self.eastern(12, 5, 720)).toolbarText == "Weekend, until Sunday 9:00 PM")
        #expect(Self.mock.sessionInfo(at: Self.eastern(12, 6, 1_259)).toolbarText == "Weekend, until 9:00 PM")
    }

    @Test("The clause of the review: until when a day order works, from when to when a longer one, and nothing for 24/7 that stays")
    func reviewClauses() {
        let friday = Self.day(12, 4)
        func clause(_ choice: TradingHoursChoice, _ tif: TimeInForce) -> String {
            HoursSentences.reviewHoursClause(choice: choice, tif: tif, tradeDate: friday, schedule: Self.mock)
        }
        #expect(clause(.extended, .day) == "extended hours (until 8:00 PM ET)")
        #expect(clause(.extended, .gtc) == "extended hours (9:00 PM to 8:00 PM ET)")
        #expect(clause(.regular, .gtd) == "regular hours (9:30 AM to 4:00 PM ET)")
        #expect(clause(.always, .day) == "24/7 (until 8:00 PM ET)")
        #expect(clause(.always, .gtc) == "24/7")
    }

    // MARK: - Coverage

    @Test("Monday's bar begins with the weekend, as wide as seven hours; Friday's goes on with it, reached by 24/7 with GTC only")
    func coverageOfAWeekend() throws {
        let monday = Self.mock.coverage(for: .always, tradeDate: Self.day(12, 7), now: Self.eastern(12, 5, 720))
        #expect(monday.segments.map(\.kind) == [.weekend, .overnight, .pre, .regular, .after])
        #expect(abs((monday.segments.first?.to ?? 0) - 7.0 / 30.0) < 1e-9)
        #expect(monday.segments.first?.hoursLong == 49 && monday.segments.first?.startLabel == "Fri 8:00 PM")
        #expect(monday.ticks.first?.label == "Fri 8 PM" && monday.totalHours == 72)
        let now = try #require(monday.nowPosition)
        #expect(abs(now - 16.0 / 49.0 * 7.0 / 30.0) < 1e-9, "Saturday noon is 16 of 49 hours into the weekend.")

        let friday = Self.day(12, 4), moment = Self.eastern(12, 4, 832)
        for (choice, tif, reaches) in [
            (TradingHoursChoice.always, TimeInForce.gtc, true), (.always, .day, false), (.extended, .gtc, false), (.regular, .gtc, false)
        ] {
            let bar = Self.mock.coverage(for: choice, tif: tif, tradeDate: friday, now: moment)
            #expect(bar.segments.last?.kind == .weekend && bar.segments.last?.isCovered == reaches, "\(choice) \(tif)")
            #expect(bar.ticks.last?.label == "Sun 9 PM")
        }
        // A Tuesday has none, and neither has a stock that is not traded around the clock.
        #expect(!Self.mock.coverage(for: .always, tradeDate: Self.day(12, 8), now: moment).segments.contains { $0.kind == .weekend })
        let none = Self.mock.applying(aroundTheClock: .notTraded).coverage(for: .extended, tif: .gtc, tradeDate: friday, now: moment)
        #expect(!none.segments.contains { $0.kind == .weekend || $0.kind == .early })
    }

    // MARK: - Rules in Both Directions

    @Test("What 24/7 does not take dims it, and with 24/7 chosen it dims what it does not take")
    func rules() throws {
        let nvda = try Self.nvda.get()
        func check(_ draft: OrderDraft, _ context: OrderValidationContext = OrderValidationContext()) -> OrderCheckResult { OrderValidator.check(draft, context: context) }
        func draft(_ type: String = "LMT", tif: TimeInForce = .day, hours: TradingHoursChoice = .regular, bracket: Bool = false) -> OrderDraft {
            OrderDraft(
                contract: nvda, side: .buy, orderType: type, quantity: 10, limitPrice: 184, stopPrice: type == "STP" ? 190 : nil,
                hasBracket: bracket, bracketStopPrice: bracket ? 180 : nil, tif: tif, tradingHours: hours
            )
        }
        #expect(check(draft()).inert.hours[.always] == nil)
        #expect(check(draft("STP")).inert.hours[.always] == "24/7 takes limit orders only.")
        #expect(check(draft(bracket: true)).inert.hours[.always] == "A stop and target cannot be attached to a 24/7 order (the stop is a stop order).")
        for tif in [TimeInForce.ioc, .gtd] {
            #expect(check(draft(tif: tif)).inert.hours[.always] == "24/7 takes DAY and GTC orders only.", "\(tif)")
        }
        #expect(check(draft(tif: .gtc)).inert.hours[.always] == nil)
        #expect(check(draft(tif: .ioc)).inert.hours[.extended] == nil, "IOC works in Extended hours.")

        let always = check(draft(hours: .always))
        #expect(always.isValid && always.inert.tifs[.day] == nil && always.inert.tifs[.gtc] == nil)
        #expect(always.inert.tifs[.ioc] == "24/7 takes DAY and GTC orders only. Choose Regular or Extended hours for an IOC order.")
        #expect(always.inert.tifs[.gtd] == "24/7 takes DAY and GTC orders only. Choose Regular or Extended hours for a GTD order.")
        #expect(always.inert.types[.stop] == "24/7 takes limit orders only. Choose Regular or Extended hours for a stop.")
        #expect(always.inert.bracket == "A stop and target cannot be attached to a 24/7 order (the stop is a stop order). Choose Regular or Extended hours for a bracket.")
        #expect(check(draft(tif: .gtc, hours: .always)).isValid)

        let none = check(draft(hours: .always), OrderValidationContext(symbolSupportsEarly: false))
        #expect(!none.isValid && none.problems.contains(OrderFieldProblem(field: "hours", text: "IBKR does not trade this stock 24/7.")))
        // With an old Gateway nobody can know which stocks are traded: the reason is the Gateway.
        let old = check(draft(), OrderValidationContext(serverVersion: 227, symbolSupportsEarly: false))
        #expect(old.inert.hours[.always] == "24/7 needs a newer IB Gateway. Update it, or choose Extended hours.")
        let working = check(draft(hours: .always), OrderValidationContext(isWorkingOrder: true))
        #expect(working.lockedHoursReason == HoursSentences.workingOrderKeepsHours && working.inert.tifs[.gtc] == nil)
    }

    @Test("The review warns of any hour for 24/7 that stays or while it is the weekend, else of the hours outside the regular ones")
    func warnings() throws {
        let nvda = try Self.nvda.get()
        let quote = Quote(symbol: "NVDA", last: 184.12, bid: 184.10, ask: 184.14)
        func warned(_ hours: TradingHoursChoice, _ tif: TimeInForce, _ now: Date) -> [String] {
            let draft = OrderDraft(contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 184, tif: tif, tradingHours: hours)
            return OrderDescriber.warnings(
                draft, quoteAtReview: quote, position: nil, context: ReviewWarningContext(accountNetLiquidation: 250_000, now: now, schedule: Self.mock)
            ).map(\.text)
        }
        let anyHour = "Can fill at any hour, weekends too, when few trade and spreads are wide."
        let outside = "Can fill outside regular hours, when prices jump and spreads are wide."
        let friday = Self.eastern(12, 4, 832), saturday = Self.eastern(12, 5, 720)
        #expect(warned(.always, .gtc, friday).contains(anyHour))
        #expect(warned(.always, .day, saturday).contains(anyHour))
        #expect(warned(.always, .day, friday).contains(outside) && !warned(.always, .day, friday).contains(anyHour))
        #expect(warned(.extended, .gtc, saturday).contains(outside))
        #expect(!warned(.regular, .day, friday).contains(outside))
    }

    // MARK: - Words

    @Test("Typed: 24/7 is taken, with GTC too; the two words of before stop the line and name what to type")
    func typed() throws {
        func parse(_ line: String) throws -> ParsedCommand {
            let quote = Quote(symbol: "NVDA", last: 184.12, bid: 184.10, ask: 184.14)
            let account = try AccountFigures(
                accountId: "DU0000000", netLiquidation: 5_000_000, dayPnL: 0, unrealizedPnL: 0, realizedPnL: 0,
                excessLiquidity: 4_000_000, buyingPower: 9_000_000, initialMargin: 0, maintenanceMargin: 0, cash: 4_000_000,
                stockMarketValue: 0, optionMarketValue: 0, equityWithLoan: 5_000_000, availableFunds: 4_000_000, leverage: 1,
                dayTradesRemaining: 3
            )
            return OrderCommandParser.parse(line, universe: [try Self.nvda.get()], quotes: ["NVDA": quote], account: account, now: Self.eastern(12, 4, 832))
        }
        let always = try parse("buy 100 nvda 184 24/7 gtc")
        #expect(always.isValid && always.tradingHours == .always && always.draft?.tif == .gtc && always.quantity == 100)
        #expect(try parse("buy 100 nvda 24/7").draft?.limitPrice == 184.14, "24/7 is no price and no quantity.")
        for word in ["early", "overnight", "early + day", "early+day", "overnight + day"] {
            let refused = try parse("buy 100 nvda 184 \(word)")
            #expect(!refused.isValid, "\(word)")
            #expect(refused.diagnostics.contains { $0.level == .block && $0.text.contains("is no order choice at IBKR any more. Type 24/7 for day and night") }, "\(word): \(refused.diagnostics)")
        }
    }

    @Test("A stored draft with a word of before opens in Regular hours and says so")
    func storedWords() throws {
        let draft = OrderDraft(contract: try Self.nvda.get(), side: .buy, orderType: "LMT", quantity: 10, limitPrice: 184, tradingHours: .extended)
        let stored = try #require(String(data: JSONEncoder().encode(draft), encoding: .utf8))
        for word in ["early", "earlyDay"] {
            let old = try JSONDecoder().decode(OrderDraft.self, from: Data(stored.replacing("\"extended\"", with: "\"\(word)\"").utf8))
            #expect(old.tradingHours == .regular && old.quantity == 10)
            let check = OrderValidator.check(old)
            #expect(!check.isValid)
            #expect(check.problems.map(\.text).contains("Unknown trading hours \u{201C}\(word)\u{201D}. Use regular, extended or always; this order would be Regular hours."))
        }
        #expect(TradingHoursChoice(rawValue: "early") == nil && TradingHoursChoice(rawValue: "earlyDay") == nil)
        #expect(try JSONDecoder().decode(OrderDraft.self, from: Data(stored.replacing("\"extended\"", with: "\"always\"").utf8)).tradingHours == .always)
    }

    @Test("An order that another program sent to EARLY keeps the hours it has, and its flags tell 24/7 from Extended hours")
    func ordersOfOthers() throws {
        let nvda = try Self.nvda.get()
        let venue = try Contract(conId: 4_815_747, symbol: "NVDA", kind: .stock, exchange: "EARLY")
        let elsewhere = try Order(orderId: 7, clientId: 0, contract: venue, side: .buy, orderType: "LMT", totalQuantity: 10, limitPrice: 184)
        #expect(elsewhere.effectiveTradingHoursChoice == .earlyVenueOnly)
        let always = try Order(orderId: 8, contract: nvda, side: .buy, orderType: "LMT", totalQuantity: 10, limitPrice: 184, includeEarly: true)
        #expect(always.effectiveTradingHoursChoice == .always)
        #expect(Self.mock.statusSentence(choice: .earlyVenueOnly, tif: .gtc, now: Self.eastern(12, 5, 720))
            == "Working now, in the Early hour and at weekends, until it fills or you cancel it.")
        #expect(HoursSentences.reviewHoursClause(choice: .earlyVenueOnly, tif: .day, tradeDate: Self.day(12, 7)) == "Early hour and weekend only")
    }

    @Test("Alerts for every session watch at weekends too")
    func alerts() {
        #expect(SessionKind.orderedTradingSessions == [.weekend, .early, .overnight, .pre, .regular, .after])
        #expect(TradingHoursChoice.always.coveredSessions == SessionKind.orderedTradingSessions)
        #expect(!TradingHoursChoice.extended.covers(.weekend) && !TradingHoursChoice.extended.covers(.early))
    }
}
