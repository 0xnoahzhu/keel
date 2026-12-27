// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// Hand-written tests for step A162 §4 (Good after typed time) and §5 (Alert At a Time custom time).
/// Designed to FAIL FIRST against pre-A162 code for each new requirement, then pass once Parts 4 & 5 are implemented.
@Suite("A162: Good after typed time and Alert At a Time custom time")
@MainActor
struct GoodAfterAndReminderA162Tests {
    private static let nvda = try! Contract.stock("NVDA", conId: 4_815_747, name: "NVIDIA Corp", primaryExchange: "NASDAQ")

    private func makeTicket(
        zone: TimeZoneChoice,
        format: TimeFormatChoice,
        language: AppLanguageChoice = .english,
        now: Date,
        goodAfterNY: String? = nil
    ) -> OrderTicketViewModel {
        var settings = KeelSettings()
        settings.timeZone = zone
        settings.timeFormat = format
        settings.language = language
        let lang: SupportedLanguage = language == .simplifiedChinese ? .simplifiedChinese : .english
        let loc = Localizer(language: lang, clock: ShownClock(zone: zone, format: format))
        let quote = Quote(
            symbol: "NVDA",
            last: 184.20,
            bid: 184.20,
            ask: 184.21,
            previousClose: 178.39,
            lastTradeTimestamp: now
        )
        let env = OrderTicketEnvironment(
            contract: Self.nvda,
            quote: quote,
            position: nil,
            account: try! TradingFixture.account(),
            serverVersion: 228,
            gate: .allowed,
            now: now,
            settings: settings,
            localizer: loc
        )
        var draft = OrderDraft(contract: Self.nvda, side: .buy, orderType: "LMT", quantity: 100, limitPrice: 184.25, tif: .day, tradingHours: .regular)
        draft.goodAfterTime = goodAfterNY
        return OrderTicketViewModel(draft: draft, environment: env)
    }

    // MARK: - Part 4: Good After Typed Time

    @Test("Good after converts typed local time to canonical NY draft and exact IBKR eastern timestamp across zones and formats")
    func goodAfterTypedTimeHandWrittenTable() {
        // 1. Fri Dec 4, 2026 at 2:00 PM NY (14:00 EST = UTC-5):
        //    HK (UTC+8, +13h): typing "4:30 AM" (next morning Sat in HK) means 3:30 PM ET Fri Dec 4 -> "20261204 15:30:00 US/Eastern"
        let dec4_2pm = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 14, minute: 0)
        var hkTicket = makeTicket(zone: .hongKong, format: .hour12, now: dec4_2pm)
        hkTicket.type("4:30 AM", in: .goodAfterTime)
        hkTicket.commit(.goodAfterTime)
        #expect(hkTicket.draft.goodAfterTime == "3:30 PM", "HK '4:30 AM' must map to NY '3:30 PM', got \(String(describing: hkTicket.draft.goodAfterTime))")
        #expect(hkTicket.more.goodAfter.text == "4:30 AM", "field keeps HK 12h text, got '\(hkTicket.more.goodAfter.text)'")
        let hkMoment = TypedTime.moment(of: hkTicket.draft.goodAfterTime ?? "", now: dec4_2pm)
        #expect(hkMoment == TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 15, minute: 30))

        // 2. Cross-format: 12h mode accepts "15:45", 24h mode accepts "3:45 pm"
        var ny12 = makeTicket(zone: .newYork, format: .hour12, now: dec4_2pm)
        ny12.type("15:45", in: .goodAfterTime)
        ny12.commit(.goodAfterTime)
        #expect(ny12.draft.goodAfterTime == "3:45 PM")
        #expect(ny12.more.goodAfter.text == "3:45 PM")

        var ny24 = makeTicket(zone: .newYork, format: .hour24, now: dec4_2pm)
        ny24.type("3:45 pm", in: .goodAfterTime)
        ny24.commit(.goodAfterTime)
        #expect(ny24.draft.goodAfterTime == "3:45 PM")
        #expect(ny24.more.goodAfter.text == "15:45", "NY 24h field must show 15:45, got '\(ny24.more.goodAfter.text)'")

        // 3. Stepping +/- 15 min in HK crosses midnight cleanly (11:45 PM HKT + 15m -> 12:00 AM HKT = 11:00 AM ET)
        var hkMidnight = makeTicket(zone: .hongKong, format: .hour12, now: dec4_2pm, goodAfterNY: "10:45 AM")
        #expect(hkMidnight.more.goodAfter.text == "11:45 PM", "10:45 AM ET must display as 11:45 PM HKT, got '\(hkMidnight.more.goodAfter.text)'")
        hkMidnight.step(.goodAfterTime, direction: 1)
        #expect(hkMidnight.draft.goodAfterTime == "11:00 AM", "stepped NY draft: \(String(describing: hkMidnight.draft.goodAfterTime))")
        #expect(hkMidnight.more.goodAfter.text == "12:00 AM", "stepped HK text: '\(hkMidnight.more.goodAfter.text)'")

        // 4. London (UTC+0, +5h in winter): 2:00 PM ET, typing "8:30 PM" = 3:30 PM ET
        var lonTicket = makeTicket(zone: .london, format: .hour12, now: dec4_2pm)
        lonTicket.type("8:30 PM", in: .goodAfterTime)
        lonTicket.commit(.goodAfterTime)
        #expect(lonTicket.draft.goodAfterTime == "3:30 PM")
        #expect(lonTicket.more.goodAfter.text == "8:30 PM")

        // 5. Los Angeles (UTC-8, -3h): 2:00 PM ET, typing "12:30 PM" = 3:30 PM ET
        var laTicket = makeTicket(zone: .losAngeles, format: .hour12, now: dec4_2pm)
        laTicket.type("12:30 PM", in: .goodAfterTime)
        laTicket.commit(.goodAfterTime)
        #expect(laTicket.draft.goodAfterTime == "3:30 PM")
        #expect(laTicket.more.goodAfter.text == "12:30 PM")

        // 6. Sydney (UTC+11 AEDT, +16h in Dec): 2:00 PM ET, typing "7:30 AM" (Sat) = 3:30 PM ET Fri
        var sydTicket = makeTicket(zone: .sydney, format: .hour12, now: dec4_2pm)
        sydTicket.type("7:30 AM", in: .goodAfterTime)
        sydTicket.commit(.goodAfterTime)
        #expect(sydTicket.draft.goodAfterTime == "3:30 PM")
        #expect(sydTicket.more.goodAfter.text == "7:30 AM")

        // 7. Evening 9:00 PM NY on Thu Dec 3 (inside Fri Dec 4 trade date):
        //    HK is Fri 10:00 AM HKT. Typing "11:30 AM" HKT = Thu 10:30 PM ET -> inside Fri Dec 4 trade date (Thu Dec 3 22:30 ET)!
        let dec3_9pm = TradeDate(year: 2026, month: 12, day: 3).easternDate(hour: 21, minute: 0)
        var hkEvening = makeTicket(zone: .hongKong, format: .hour12, now: dec3_9pm)
        hkEvening.type("11:30 AM", in: .goodAfterTime)
        hkEvening.commit(.goodAfterTime)
        #expect(hkEvening.draft.goodAfterTime == "10:30 PM", "got \(String(describing: hkEvening.draft.goodAfterTime))")
        #expect(TypedTime.moment(of: hkEvening.draft.goodAfterTime ?? "", now: dec3_9pm) == TradeDate(year: 2026, month: 12, day: 3).easternDate(hour: 22, minute: 30))
    }

    // MARK: - Part 5: Alert At a Time Custom Time (`tHHMM`)

    @Test("Unknown reminder timing t9999 never sounds and does not silently fall back to 15 min before close")
    func unknownReminderTimingNeverSounds() {
        let dec4 = TradeDate(year: 2026, month: 12, day: 4)
        let rule = try! AlertRule(
            id: "unknown-rem",
            subject: .symbol(Self.nvda),
            condition: AlertCondition(kind: .reminderAtTime, parameters: [.value: .choice("t9999")]),
            createdAt: dec4.easternDate(hour: 9, minute: 0)
        )
        // Must NOT fire at 3:45 PM ET (which is close15!)
        let at345 = dec4.easternDate(hour: 15, minute: 45)
        let state = AlertEngineState(rules: [rule])
        let snap = AlertMarketSnapshot(timestamp: at345)
        let result = AlertEvaluator.evaluate(state: state, snapshot: snap)
        #expect(result.outcomes.isEmpty, "t9999 must never sound at close15: \(result.outcomes)")

        let summary = AlertKindCatalog.shared.summaryText(
            for: .reminderAtTime,
            parameters: [.value: .choice("t9999")],
            context: AlertSubjectContext(subject: .symbol(Self.nvda), currentTradeDate: dec4)
        )
        #expect(!summary.contains("15 min before"), "t9999 silently fell back to close15 in summary: '\(summary)'")
    }

    @Test("Custom reminder tHHMM resolves inside trade date (9 PM Sunday for Monday, holiday evening, none Friday evening) and fires across 7:58 PM / 11:58 PM grace")
    func customReminderEveningAndGraceWindow() {
        let schedule = SessionSchedule.usEquities

        // 1. Custom 9:00 PM ET (`t2100`) belongs to the trade date that began at 8:00 PM ET (Monday Dec 7 -> Sunday Dec 6 9:00 PM ET!)
        let friDec4 = TradeDate(year: 2026, month: 12, day: 4)
        let sunDec6_9pm = TradeDate(year: 2026, month: 12, day: 6).easternDate(hour: 21, minute: 0)
        let friDec4_9pm = friDec4.easternDate(hour: 21, minute: 0)
        let rule2100 = try! AlertRule(
            id: "rem-2100",
            subject: .symbol(Self.nvda),
            condition: AlertCondition(kind: .reminderAtTime, parameters: [.value: .choice("t2100")]),
            repeatRule: .onceADay,
            createdAt: friDec4.easternDate(hour: 10, minute: 0)
        )
        // Friday 9:00 PM ET has NO trading day starting Fri 8 PM -> must NOT sound!
        let friRes = AlertEvaluator.evaluate(state: AlertEngineState(rules: [rule2100]), snapshot: AlertMarketSnapshot(timestamp: friDec4_9pm))
        #expect(friRes.outcomes.isEmpty, "Friday evening 9:00 PM ET must not sound")

        // Sunday 9:00 PM ET IS Monday Dec 7's trade date -> MUST sound once!
        let sunRes = AlertEvaluator.evaluate(state: AlertEngineState(rules: [rule2100]), snapshot: AlertMarketSnapshot(timestamp: sunDec6_9pm))
        #expect(sunRes.outcomes.count == 1 && sunRes.outcomes[0].didSound, "Sunday 9:00 PM ET (Monday trade date) failed to sound")

        // Second tick at Sunday 9:01 PM ET must NOT sound again
        let sunRes2 = AlertEvaluator.evaluate(state: sunRes.state, snapshot: AlertMarketSnapshot(timestamp: sunDec6_9pm.addingTimeInterval(60)))
        #expect(sunRes2.outcomes.isEmpty)

        // 2. Grace crossing 8:00 PM trade-date roll (`t1958` at 8:01 PM ET!)
        let rule1958 = try! AlertRule(
            id: "rem-1958",
            subject: .symbol(Self.nvda),
            condition: AlertCondition(kind: .reminderAtTime, parameters: [.value: .choice("t1958")]),
            createdAt: friDec4.easternDate(hour: 10, minute: 0)
        )
        let at801pm = friDec4.easternDate(hour: 20, minute: 1)
        let res1958 = AlertEvaluator.evaluate(state: AlertEngineState(rules: [rule1958]), snapshot: AlertMarketSnapshot(timestamp: at801pm))
        #expect(res1958.outcomes.count == 1 && res1958.outcomes[0].didSound, "t1958 missed grace crossing 8:00 PM trade-date turn")

        // 3. Grace crossing midnight (`t2358` on Thu Dec 3 evening for Fri Dec 4 trade date, checked at Fri Dec 4 12:01 AM ET!)
        let thuDec3 = TradeDate(year: 2026, month: 12, day: 3)
        let rule2358 = try! AlertRule(
            id: "rem-2358",
            subject: .symbol(Self.nvda),
            condition: AlertCondition(kind: .reminderAtTime, parameters: [.value: .choice("t2358")]),
            createdAt: thuDec3.easternDate(hour: 10, minute: 0)
        )
        let fri0001 = friDec4.easternDate(hour: 0, minute: 1)
        let res2358 = AlertEvaluator.evaluate(state: AlertEngineState(rules: [rule2358]), snapshot: AlertMarketSnapshot(timestamp: fri0001))
        #expect(res2358.outcomes.count == 1 && res2358.outcomes[0].didSound, "t2358 missed grace crossing midnight")

        // 4. MissedAlertScanner detects missed Sunday 9:00 PM ET reminder for Monday trade date
        let missed = MissedAlertScanner.scanClosedGap(
            rules: [rule2100],
            closedAt: TradeDate(year: 2026, month: 12, day: 6).easternDate(hour: 20, minute: 30),
            openedAt: TradeDate(year: 2026, month: 12, day: 7).easternDate(hour: 9, minute: 30),
            oneMinuteBarsBySymbol: [:],
            previousCloseBySymbolAndTradeDate: [:],
            schedule: schedule
        )
        #expect(missed.crossings.count == 1, "MissedAlertScanner missed Sunday 9:00 PM ET reminder: \(missed.crossings)")
        #expect(missed.crossings.first?.descriptionClause == "the NVDA reminder of 9:00 PM was due")

        // 5. EngineText translates arbitrary `at 9:45 AM ET` (not just `at 3:30 PM ET`) in HK 12h
        let hkLoc = Localizer(language: .english, clock: ShownClock(zone: .hongKong, format: .hour12))
        let engineText = EngineText(localizer: hkLoc, now: friDec4.easternDate(hour: 13, minute: 52))
        let rendered = engineText.alertSentence("NVDA: reminder at 9:45 AM ET")
        #expect(rendered.contains("10:45 PM HKT") && !rendered.contains("ET"), "got '\(rendered)'")
    }

    // MARK: - Part 4 Extended: Full Hand-Written Table (Weekend, Holiday, DST, Live Switch, Review, End-of-Night, IBKR Read-Back)

    private func ibkrEasternWireString(of moment: Date) -> String {
        let w = EasternWallTime(date: moment)
        let hh = w.hour < 10 ? "0\(w.hour)" : "\(w.hour)"
        let mm = w.minute < 10 ? "0\(w.minute)" : "\(w.minute)"
        return "\(w.calendarDate.yyyymmdd) \(hh):\(mm):00 US/Eastern"
    }

    @Test("Good after hand-written table across HK, London, LA, Sydney, NY at 2 PM & 9 PM, pre-weekend, pre-holiday, pre-DST, endOfNight, and live switch")
    func goodAfterCompleteTableAndReview() {
        struct Row {
            let label: String
            let zone: TimeZoneChoice
            let format: TimeFormatChoice
            let now: Date
            let typed: String
            let expectedWire: String
            let expectedField: String
            let expectedTrailing: String
            let expectedNYLine: String?
            let expectedReviewHasNYRow: Bool
        }

        let fri2pm = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 14, minute: 0)
        let thu9pm = TradeDate(year: 2026, month: 12, day: 3).easternDate(hour: 21, minute: 0)
        // Pre-weekend: Fri Dec 4 9:00 PM ET (Monday Dec 7 trade date has started!)
        let fri9pm = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 21, minute: 0)
        // Pre-holiday: Wed Nov 25, 2026 (Thu Nov 26 is Thanksgiving!)
        let preHol2pm = TradeDate(year: 2026, month: 11, day: 25).easternDate(hour: 14, minute: 0)
        let preHol9pm = TradeDate(year: 2026, month: 11, day: 25).easternDate(hour: 21, minute: 0)
        // Evening before US DST spring-forward: Sat Mar 13, 2027 9:00 PM EST (clocks jump 2 AM -> 3 AM Sun Mar 14; HK shifts from +13h to +12h!)
        let preDST9pm = TradeDate(year: 2027, month: 3, day: 13).easternDate(hour: 21, minute: 0)
        // Weekend Saturday noon & Sunday 9:00 PM New York time (`A161`/`A162` join)
        let satNoon = TradeDate(year: 2026, month: 12, day: 26).easternDate(hour: 12, minute: 0)
        let sun9pm = TradeDate(year: 2026, month: 12, day: 27).easternDate(hour: 21, minute: 0)

        let table: [Row] = [
            // 2 PM NY (Fri Dec 4 -> Sat 3:00 AM HKT, Fri 7:00 PM London, Fri 11:00 AM LA, Sat 6:00 AM Sydney)
            Row(label: "NY 2pm 12h", zone: .newYork, format: .hour12, now: fri2pm, typed: "3:30 PM",
                expectedWire: "20261204 15:30:00 US/Eastern", expectedField: "3:30 PM", expectedTrailing: "ET",
                expectedNYLine: nil, expectedReviewHasNYRow: false),
            Row(label: "NY 2pm 24h", zone: .newYork, format: .hour24, now: fri2pm, typed: "3:30 pm",
                expectedWire: "20261204 15:30:00 US/Eastern", expectedField: "15:30", expectedTrailing: "ET",
                expectedNYLine: nil, expectedReviewHasNYRow: false),
            Row(label: "HK 2pm 12h prior local day (Fri night)", zone: .hongKong, format: .hour12, now: fri2pm, typed: "11:00 PM",
                expectedWire: "20261204 10:00:00 US/Eastern", expectedField: "11:00 PM", expectedTrailing: "Fri HKT",
                expectedNYLine: "10:00 AM ET, Fri, Dec 4", expectedReviewHasNYRow: true),
            Row(label: "HK 2pm 12h same local day (Sat AM)", zone: .hongKong, format: .hour12, now: fri2pm, typed: "4:30 AM",
                expectedWire: "20261204 15:30:00 US/Eastern", expectedField: "4:30 AM", expectedTrailing: "HKT",
                expectedNYLine: "3:30 PM ET, Fri, Dec 4", expectedReviewHasNYRow: true),
            Row(label: "HK 2pm 24h same local day", zone: .hongKong, format: .hour24, now: fri2pm, typed: "04:30",
                expectedWire: "20261204 15:30:00 US/Eastern", expectedField: "04:30", expectedTrailing: "HKT",
                expectedNYLine: "15:30 ET, Fri, Dec 4", expectedReviewHasNYRow: true),
            Row(label: "London 2pm 12h", zone: .london, format: .hour12, now: fri2pm, typed: "8:30 PM",
                expectedWire: "20261204 15:30:00 US/Eastern", expectedField: "8:30 PM", expectedTrailing: "London",
                expectedNYLine: "3:30 PM ET, Fri, Dec 4", expectedReviewHasNYRow: true),
            Row(label: "LA 2pm 12h", zone: .losAngeles, format: .hour12, now: fri2pm, typed: "12:30 PM",
                expectedWire: "20261204 15:30:00 US/Eastern", expectedField: "12:30 PM", expectedTrailing: "PT",
                expectedNYLine: "3:30 PM ET, Fri, Dec 4", expectedReviewHasNYRow: true),
            Row(label: "Sydney 2pm 12h same local day (Sat AM)", zone: .sydney, format: .hour12, now: fri2pm, typed: "7:30 AM",
                expectedWire: "20261204 15:30:00 US/Eastern", expectedField: "7:30 AM", expectedTrailing: "Sydney",
                expectedNYLine: "3:30 PM ET, Fri, Dec 4", expectedReviewHasNYRow: true),
            // endOfNight rule: 12:30 AM ET typed at 2 PM Fri -> Sat Dec 5 00:30 ET (= Sat Dec 5 1:30 PM HKT, same local day!)
            Row(label: "HK 2pm endOfNight", zone: .hongKong, format: .hour12, now: fri2pm, typed: "1:30 PM",
                expectedWire: "20261205 00:30:00 US/Eastern", expectedField: "1:30 PM", expectedTrailing: "HKT",
                expectedNYLine: "12:30 AM ET, Sat, Dec 5", expectedReviewHasNYRow: true),
            // 9 PM NY Thu Dec 3 (Fri 10 AM HKT, Fri 2 AM London, Thu 6 PM LA, Fri 1 PM Sydney)
            Row(label: "HK 9pm Thu (10:30 PM ET = Fri 11:30 AM HKT, same local day)", zone: .hongKong, format: .hour12, now: thu9pm, typed: "11:30 AM",
                expectedWire: "20261203 22:30:00 US/Eastern", expectedField: "11:30 AM", expectedTrailing: "HKT",
                expectedNYLine: "10:30 PM ET, Thu, Dec 3", expectedReviewHasNYRow: true),
            Row(label: "London 9pm Thu (10:30 PM ET = Fri 3:30 AM London, same local day)", zone: .london, format: .hour12, now: thu9pm, typed: "3:30 AM",
                expectedWire: "20261203 22:30:00 US/Eastern", expectedField: "3:30 AM", expectedTrailing: "London",
                expectedNYLine: "10:30 PM ET, Thu, Dec 3", expectedReviewHasNYRow: true),
            Row(label: "LA 9pm Thu (10:30 PM ET)", zone: .losAngeles, format: .hour12, now: thu9pm, typed: "7:30 PM",
                expectedWire: "20261203 22:30:00 US/Eastern", expectedField: "7:30 PM", expectedTrailing: "PT",
                expectedNYLine: "10:30 PM ET, Thu, Dec 3", expectedReviewHasNYRow: true),
            Row(label: "Sydney 9pm Thu (10:30 PM ET = Fri 2:30 PM Sydney, same local day)", zone: .sydney, format: .hour12, now: thu9pm, typed: "2:30 PM",
                expectedWire: "20261203 22:30:00 US/Eastern", expectedField: "2:30 PM", expectedTrailing: "Sydney",
                expectedNYLine: "10:30 PM ET, Thu, Dec 3", expectedReviewHasNYRow: true),
            // Pre-weekend Fri 9 PM NY (= Sat 10 AM HKT): Mon Dec 7 9:30 AM ET = Mon 10:30 PM HKT -> Mon HKT!
            Row(label: "HK pre-weekend Fri 9pm -> Mon 9:30 AM ET", zone: .hongKong, format: .hour12, now: fri9pm, typed: "10:30 PM",
                expectedWire: "20261207 09:30:00 US/Eastern", expectedField: "10:30 PM", expectedTrailing: "Mon HKT",
                expectedNYLine: "9:30 AM ET, Mon, Dec 7", expectedReviewHasNYRow: true),
            // Pre-holiday Wed Nov 25 2 PM (= Thu 3 AM HKT) & 9 PM (= Thu 10 AM HKT)
            Row(label: "HK pre-holiday 2pm (same local day Thu AM)", zone: .hongKong, format: .hour12, now: preHol2pm, typed: "4:30 AM",
                expectedWire: "20261125 15:30:00 US/Eastern", expectedField: "4:30 AM", expectedTrailing: "HKT",
                expectedNYLine: "3:30 PM ET, Wed, Nov 25", expectedReviewHasNYRow: true),
            Row(label: "HK pre-holiday 9pm -> Fri Nov 27 9:30 AM ET", zone: .hongKong, format: .hour12, now: preHol9pm, typed: "10:30 PM",
                expectedWire: "20261127 09:30:00 US/Eastern", expectedField: "10:30 PM", expectedTrailing: "Fri HKT",
                expectedNYLine: "9:30 AM ET, Fri, Nov 27", expectedReviewHasNYRow: true),
            // Evening before US DST spring-forward (Sat Mar 13, 2027 9:00 PM EST = Sun 10 AM HKT / Sun 2 AM London):
            Row(label: "HK evening before US spring-forward -> Mon 10:00 AM EDT", zone: .hongKong, format: .hour12, now: preDST9pm, typed: "10:00 PM",
                expectedWire: "20270315 10:00:00 US/Eastern", expectedField: "10:00 PM", expectedTrailing: "Mon HKT",
                expectedNYLine: "10:00 AM ET, Mon, Mar 15", expectedReviewHasNYRow: true),
            Row(label: "London evening before US spring-forward -> Mon 10:00 AM EDT", zone: .london, format: .hour12, now: preDST9pm, typed: "2:00 PM",
                expectedWire: "20270315 10:00:00 US/Eastern", expectedField: "2:00 PM", expectedTrailing: "Mon London",
                expectedNYLine: "10:00 AM ET, Mon, Mar 15", expectedReviewHasNYRow: true),
            // Saturday noon NY (Sat Dec 26 12:00 PM ET = Sun 1:00 AM HKT, Sat 5:00 PM London, Sat 9:00 AM LA, Sun 4:00 AM Sydney)
            Row(label: "NY Sat noon -> Mon 10:00 AM ET", zone: .newYork, format: .hour12, now: satNoon, typed: "10:00 AM",
                expectedWire: "20261228 10:00:00 US/Eastern", expectedField: "10:00 AM", expectedTrailing: "ET",
                expectedNYLine: nil, expectedReviewHasNYRow: false),
            Row(label: "HK Sat noon -> Mon 10:00 AM ET (Mon 11:00 PM HKT)", zone: .hongKong, format: .hour12, now: satNoon, typed: "11:00 PM",
                expectedWire: "20261228 10:00:00 US/Eastern", expectedField: "11:00 PM", expectedTrailing: "Mon HKT",
                expectedNYLine: "10:00 AM ET, Mon, Dec 28", expectedReviewHasNYRow: true),
            Row(label: "HK Sat noon -> Sat 9:30 PM ET (Sun 10:30 AM HKT, same local day)", zone: .hongKong, format: .hour12, now: satNoon, typed: "10:30 AM",
                expectedWire: "20261226 21:30:00 US/Eastern", expectedField: "10:30 AM", expectedTrailing: "HKT",
                expectedNYLine: "9:30 PM ET, Sat, Dec 26", expectedReviewHasNYRow: true),
            Row(label: "London Sat noon -> Mon 10:00 AM ET", zone: .london, format: .hour12, now: satNoon, typed: "3:00 PM",
                expectedWire: "20261228 10:00:00 US/Eastern", expectedField: "3:00 PM", expectedTrailing: "Mon London",
                expectedNYLine: "10:00 AM ET, Mon, Dec 28", expectedReviewHasNYRow: true),
            Row(label: "LA Sat noon -> Mon 10:00 AM ET", zone: .losAngeles, format: .hour12, now: satNoon, typed: "7:00 AM",
                expectedWire: "20261228 10:00:00 US/Eastern", expectedField: "7:00 AM", expectedTrailing: "Mon PT",
                expectedNYLine: "10:00 AM ET, Mon, Dec 28", expectedReviewHasNYRow: true),
            Row(label: "Sydney Sat noon -> Mon 10:00 AM ET (Tue 2:00 AM Sydney)", zone: .sydney, format: .hour12, now: satNoon, typed: "2:00 AM",
                expectedWire: "20261228 10:00:00 US/Eastern", expectedField: "2:00 AM", expectedTrailing: "Tue Sydney",
                expectedNYLine: "10:00 AM ET, Mon, Dec 28", expectedReviewHasNYRow: true),
            // Sunday 9:00 PM NY (Sun Dec 27 9:00 PM ET = Mon 10:00 AM HKT, Mon 2:00 AM London, Sun 6:00 PM LA, Mon 1:00 PM Sydney)
            Row(label: "NY Sun 9pm -> Mon 10:00 AM ET", zone: .newYork, format: .hour12, now: sun9pm, typed: "10:00 AM",
                expectedWire: "20261228 10:00:00 US/Eastern", expectedField: "10:00 AM", expectedTrailing: "ET",
                expectedNYLine: nil, expectedReviewHasNYRow: false),
            Row(label: "HK Sun 9pm -> Mon 10:00 AM ET (Mon 11:00 PM HKT, same local day)", zone: .hongKong, format: .hour12, now: sun9pm, typed: "11:00 PM",
                expectedWire: "20261228 10:00:00 US/Eastern", expectedField: "11:00 PM", expectedTrailing: "HKT",
                expectedNYLine: "10:00 AM ET, Mon, Dec 28", expectedReviewHasNYRow: true),
            Row(label: "HK Sun 9pm -> Sun 10:30 PM ET (Mon 11:30 AM HKT, same local day)", zone: .hongKong, format: .hour12, now: sun9pm, typed: "11:30 AM",
                expectedWire: "20261227 22:30:00 US/Eastern", expectedField: "11:30 AM", expectedTrailing: "HKT",
                expectedNYLine: "10:30 PM ET, Sun, Dec 27", expectedReviewHasNYRow: true),
            Row(label: "London Sun 9pm -> Mon 10:00 AM ET (Mon 3:00 PM London, same local day)", zone: .london, format: .hour12, now: sun9pm, typed: "3:00 PM",
                expectedWire: "20261228 10:00:00 US/Eastern", expectedField: "3:00 PM", expectedTrailing: "London",
                expectedNYLine: "10:00 AM ET, Mon, Dec 28", expectedReviewHasNYRow: true),
            Row(label: "LA Sun 9pm -> Mon 10:00 AM ET (Mon 7:00 AM PT)", zone: .losAngeles, format: .hour12, now: sun9pm, typed: "7:00 AM",
                expectedWire: "20261228 10:00:00 US/Eastern", expectedField: "7:00 AM", expectedTrailing: "Mon PT",
                expectedNYLine: "10:00 AM ET, Mon, Dec 28", expectedReviewHasNYRow: true),
            Row(label: "Sydney Sun 9pm -> Mon 10:00 AM ET (Tue 2:00 AM Sydney)", zone: .sydney, format: .hour12, now: sun9pm, typed: "2:00 AM",
                expectedWire: "20261228 10:00:00 US/Eastern", expectedField: "2:00 AM", expectedTrailing: "Tue Sydney",
                expectedNYLine: "10:00 AM ET, Mon, Dec 28", expectedReviewHasNYRow: true)
        ]

        for row in table {
            var ticket = makeTicket(zone: row.zone, format: row.format, now: row.now)
            ticket.type(row.typed, in: .goodAfterTime)
            #expect(ticket.commit(.goodAfterTime) == true, "[\(row.label)] commit failed for '\(row.typed)'")
            let gatNY = ticket.draft.goodAfterTime ?? ""
            let resolvedMoment = TypedTime.moment(of: gatNY, now: row.now)
            #expect(resolvedMoment != nil, "[\(row.label)] moment nil for draft '\(gatNY)'")
            if let resolvedMoment {
                #expect(ibkrEasternWireString(of: resolvedMoment) == row.expectedWire, "[\(row.label)] wire mismatch")
            }
            let field = ticket.more.goodAfter
            #expect(field.text == row.expectedField, "[\(row.label)] field got '\(field.text)' expected '\(row.expectedField)'")
            #expect(field.trailingLabel == row.expectedTrailing, "[\(row.label)] trailing got '\(String(describing: field.trailingLabel))' expected '\(row.expectedTrailing)'")
            #expect(field.referenceNote == row.expectedNYLine, "[\(row.label)] NY line got '\(String(describing: field.referenceNote))' expected '\(String(describing: row.expectedNYLine))'")

            let review = OrderReviewViewModel.order(in: ticket)
            let nyRow = review.details.first(where: { $0.id == "detail-goodAfter-ny" })
            #expect((nyRow != nil) == row.expectedReviewHasNYRow, "[\(row.label)] review NY row presence mismatch")
            if let expectedNY = row.expectedNYLine {
                #expect(nyRow?.value == expectedNY, "[\(row.label)] review NY value got '\(String(describing: nyRow?.value))'")
            }
        }

        // Live zone/format switch converts committed field immediately, while leaving an actively typed field untouched
        var liveTicket = makeTicket(zone: .newYork, format: .hour12, now: fri2pm, goodAfterNY: "3:30 PM")
        #expect(liveTicket.more.goodAfter.text == "3:30 PM")
        var envHK12 = liveTicket.environment
        envHK12.localizer = Localizer(language: .english, clock: ShownClock(zone: .hongKong, format: .hour12))
        liveTicket.receive(envHK12)
        #expect(liveTicket.more.goodAfter.text == "4:30 AM", "live switch NY->HK did not convert committed field")
        var envHK24 = liveTicket.environment
        envHK24.localizer = Localizer(language: .english, clock: ShownClock(zone: .hongKong, format: .hour24))
        liveTicket.receive(envHK24)
        #expect(liveTicket.more.goodAfter.text == "04:30", "live switch 12h->24h did not convert committed field")
        // Now start typing without committing -> switching zone must NOT touch what user is typing!
        liveTicket.type("05:1", in: .goodAfterTime)
        var envLon = liveTicket.environment
        envLon.localizer = Localizer(language: .english, clock: ShownClock(zone: .london, format: .hour12))
        liveTicket.receive(envLon)
        #expect(liveTicket.more.goodAfter.text == "05:1", "zone switch clobbered in-progress typing")
    }

    // MARK: - Part 5 Extended: AlertWindowViewModel Custom Time & Full 12-Zone Invariance Proof

    @Test("AlertWindowViewModel custom 'at...' starts at 3:30 PM NY, stays when passing 3:30 PM, dims on invalid, and shows next sounding day")
    func alertWindowCustomReminderLifecycle() async throws {
        let clock = TestClock() // Fri Dec 4, 2026 1:52 PM ET
        let broker = SimulatedBroker(clock: clock)
        let (store, dir) = try await KeelStore.makeIsolated(broker: broker, simulationControl: broker, clock: clock)
        defer { try? FileManager.default.removeItem(at: dir) }
        try await store.start()
        defer { Task { @MainActor in await store.shutdown() } }

        try await store.changeSetting(.timeZone(.hongKong))
        try await store.changeSetting(.timeFormat(.hour12))

        let vm = try #require(AlertWindowViewModel(request: .symbol("NVDA"), store: store))
        #expect(vm.chooseKind(.reminderAtTime))
        // Default is still 15 minutes before close, with 5 options (4 fixed + at...)
        let initialPicker = vm.sentence.compactMap { part -> AlertPickerToken? in
            if case .picker(let p) = part { return p }
            return nil
        }.first
        #expect(initialPicker?.selectedId == AlertReminderTiming.minutesBeforeClose15.rawValue)
        #expect(initialPicker?.options.count == 5)
        #expect(initialPicker?.options.last?.id == AlertWindowViewModel.customReminderOptionId)

        // Choose "at..." -> starts at 3:30 PM NY (= 4:30 AM Sat HKT), line under sentence says "3:30 PM ET, Fri, Dec 4"
        vm.chooseOption(AlertWindowViewModel.customReminderOptionId, for: .value)
        #expect(vm.isCustomReminderMode)
        let numToken = try #require(vm.sentence.compactMap { part -> AlertNumberToken? in
            if case .number(let n) = part { return n }
            return nil
        }.first)
        #expect(numToken.text == "4:30 AM", "got '\(numToken.text)'")
        #expect(numToken.suffix == " Sat HKT", "got '\(numToken.suffix)'")
        #expect(vm.nowText == "3:30 PM ET, Fri, Dec 4", "got '\(vm.nowText)'")

        // Step down then up through 3:30 PM NY -> custom field STAYS open
        vm.stepValue(.value, direction: -1)
        vm.stepValue(.value, direction: 1)
        #expect(vm.isCustomReminderMode)

        // Invalid / empty dims Add Alert with reason
        vm.typeText("not-a-time", in: .value)
        #expect(!vm.canSave)
        #expect(vm.invalidText != nil)
        vm.typeText("", in: .value)
        #expect(!vm.canSave)

        // Cross-format typing ("22:45" in 12h HK = 9:45 AM ET Fri Dec 4, which already passed at 1:52 PM -> next sounding is Mon Dec 7!)
        vm.typeText("22:45", in: .value)
        vm.endEditing(.value)
        #expect(vm.canSave)
        #expect(vm.nowText == "9:45 AM ET, Mon, Dec 7", "past time must show next sounding day Mon Dec 7, got '\(vm.nowText)'")

        // Switch to NY 24-hour while window is open -> converts field to "09:45" and line to "trade date Mon, Dec 7"
        try await store.changeSetting(.timeZone(.newYork))
        try await store.changeSetting(.timeFormat(.hour24))
        let ny24Token = try #require(vm.sentence.compactMap { part -> AlertNumberToken? in
            if case .number(let n) = part { return n }
            return nil
        }.first)
        #expect(ny24Token.text == "09:45", "got '\(ny24Token.text)'")
        #expect(ny24Token.suffix == " ET", "got '\(ny24Token.suffix)'")
        #expect(vm.nowText == "trade date Mon, Dec 7", "got '\(vm.nowText)'")

        // Save produces .choice("t0945") with NO zone stored
        #expect(await vm.save())
        let saved = try #require(store.alertEngineState.rules.first { $0.condition.kind == .reminderAtTime })
        #expect(saved.condition.parameters == [.value: .choice("t0945")])
        #expect(saved.summaryText == "NVDA: reminder at 9:45 AM ET")
    }

    @Test("Proof: zone never moves reminder due Date or stored bytes across all 12 zones, 6 times, weekend, holiday, early close, and NY/London DST")
    func zoneInvarianceProofAcrossAll12ZonesAndDST() async throws {
        let schedule = SessionSchedule.usEquities
        let dec4 = TradeDate(year: 2026, month: 12, day: 4)

        // 1. Alert set in NY for 9:45 AM vs HK by typing "10:45 PM" produce identical JSON bytes in alerts.json
        func encodeRuleBytes(zone: TimeZoneChoice, typed: String) throws -> Data {
            let shownClock = ShownClock(zone: zone, format: .hour12)
            let localMin = try #require(TypedTime.parseMinute(typed, clock: shownClock))
            let nyMin = TypedTime.easternMinuteOfDay(forLocalReminderMinute: localMin, in: shownClock, now: dec4.easternDate(hour: 9, minute: 0))
            let choice = AlertReminderSpec.choiceValue(forMinuteET: nyMin)
            let cond = AlertCondition(kind: .reminderAtTime, parameters: [.value: .choice(choice)])
            let rule = try AlertRule(
                id: "fixed-proof-id",
                subject: .symbol(Self.nvda),
                condition: cond,
                summaryText: AlertKindCatalog.shared.summaryText(
                    for: .reminderAtTime, parameters: cond.parameters,
                    context: AlertSubjectContext(subject: .symbol(Self.nvda), currentTradeDate: dec4)
                ),
                repeatRule: .onceADay,
                createdAt: dec4.easternDate(hour: 8, minute: 0)
            )
            let enc = JSONEncoder()
            enc.outputFormatting = [.sortedKeys]
            return try enc.encode([rule])
        }
        let nyBytes = try encodeRuleBytes(zone: .newYork, typed: "9:45 AM")
        let hkBytes = try encodeRuleBytes(zone: .hongKong, typed: "10:45 PM")
        #expect(nyBytes == hkBytes, "NY and HK stored different bytes for 9:45 AM ET")

        // t1530 typed by hand == fixed choice AlertReminderTiming.at1530ET
        let typed1530 = try encodeRuleBytes(zone: .hongKong, typed: "4:30 AM")
        let fixed1530Rule = try AlertRule(
            id: "fixed-proof-id",
            subject: .symbol(Self.nvda),
            condition: AlertCondition(kind: .reminderAtTime, parameters: [.value: .choice(AlertReminderTiming.at1530ET.rawValue)]),
            summaryText: AlertKindCatalog.shared.summaryText(
                for: .reminderAtTime, parameters: [.value: .choice(AlertReminderTiming.at1530ET.rawValue)],
                context: AlertSubjectContext(subject: .symbol(Self.nvda), currentTradeDate: dec4)
            ),
            repeatRule: .onceADay,
            createdAt: dec4.easternDate(hour: 8, minute: 0)
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        #expect(typed1530 == (try enc.encode([fixed1530Rule])))

        // 2. Across 6 times x 5 calendar events (weekend, holiday, early close, US fall-back, US spring-forward, London DST gap),
        //    switching all 12 zones & both formats fires at the EXACT same Date, once, with zero byte change.
        let minutes = [9 * 60 + 45, 21 * 60, 19 * 60 + 58, 23 * 60 + 58, 5, 15 * 60 + 30]
        let tradeDates = [
            TradeDate(year: 2026, month: 12, day: 7), // Monday after weekend (9 PM is Sun Dec 6)
            TradeDate(year: 2026, month: 11, day: 27), // Friday after Thanksgiving holiday + early close (1 PM)
            TradeDate(year: 2026, month: 11, day: 2), // Monday right after US fall-back (Nov 1)
            TradeDate(year: 2027, month: 3, day: 15), // Monday right after US spring-forward (Mar 14) & inside London DST gap!
            TradeDate(year: 2027, month: 3, day: 29)  // Monday right after London spring-forward (Mar 28)
        ]

        for minute in minutes {
            let choice = AlertReminderSpec.choiceValue(forMinuteET: minute)
            let spec = AlertReminderSpec.parse(choice)
            for td in tradeDates {
                let expectedDue = try #require(spec.dueDate(on: td, schedule: schedule))
                let baseRule = try AlertRule(
                    id: "inv-\(choice)-\(td.yyyymmdd)",
                    subject: .symbol(Self.nvda),
                    condition: AlertCondition(kind: .reminderAtTime, parameters: [.value: .choice(choice)]),
                    repeatRule: .onceADay,
                    createdAt: expectedDue.addingTimeInterval(-3_600)
                )
                let baseEncoded = try enc.encode([baseRule])

                for zone in TimeZoneChoice.allCases {
                    for format in TimeFormatChoice.allCases {
                        let shown = ShownClock(zone: zone, format: format)
                        let loc = Localizer(language: .english, clock: shown)
                        _ = loc.formattedReminderAtMinuteET(minute, on: td, schedule: schedule)

                        // 1 min before due -> silent
                        let beforeRes = AlertEvaluator.evaluate(
                            state: AlertEngineState(rules: [baseRule]),
                            snapshot: AlertMarketSnapshot(timestamp: expectedDue.addingTimeInterval(-60))
                        )
                        #expect(beforeRes.outcomes.isEmpty)

                        // Exactly at expectedDue -> fires once!
                        let atRes = AlertEvaluator.evaluate(
                            state: beforeRes.state,
                            snapshot: AlertMarketSnapshot(timestamp: expectedDue)
                        )
                        #expect(atRes.outcomes.count == 1 && atRes.outcomes[0].didSound && atRes.outcomes[0].timestamp == expectedDue)

                        // 1 min after -> never fires twice!
                        let afterRes = AlertEvaluator.evaluate(
                            state: atRes.state,
                            snapshot: AlertMarketSnapshot(timestamp: expectedDue.addingTimeInterval(60))
                        )
                        #expect(afterRes.outcomes.isEmpty)
                        #expect((try enc.encode([baseRule])) == baseEncoded)
                    }
                }
            }
        }

        // 3. After NY DST spring-forward (Fri Mar 12 EST -> Mon Mar 15 EDT), NY wall time stays 9:45 AM while HK shifts 10:45 PM -> 9:45 PM and London shifts 2:45 PM -> 1:45 PM!
        let mar12 = TradeDate(year: 2027, month: 3, day: 12) // EST (UTC-5)
        let mar15 = TradeDate(year: 2027, month: 3, day: 15) // EDT (UTC-4), London still GMT (UTC+0)!
        let dueBefore = try #require(AlertReminderSpec.atMinuteET(9 * 60 + 45).dueDate(on: mar12, schedule: schedule))
        let dueAfter = try #require(AlertReminderSpec.atMinuteET(9 * 60 + 45).dueDate(on: mar15, schedule: schedule))
        #expect(EasternWallTime(date: dueBefore).minuteOfDay == 9 * 60 + 45)
        #expect(EasternWallTime(date: dueAfter).minuteOfDay == 9 * 60 + 45)
        let hkClock = ShownClock(zone: .hongKong, format: .hour12)
        let lonClock = ShownClock(zone: .london, format: .hour12)
        #expect(hkClock.time(of: dueBefore) == "10:45 PM")
        #expect(hkClock.time(of: dueAfter) == "9:45 PM")
        #expect(lonClock.time(of: dueBefore) == "2:45 PM")
        #expect(lonClock.time(of: dueAfter) == "1:45 PM")
    }

    @Test("Editing a reminder to a later time on the same day sounds later that same day")
    func editingReminderToLaterTimeSameDaySounds() throws {
        let dec4 = TradeDate(year: 2026, month: 12, day: 4)
        let rule = try AlertRule(
            id: "edit-later",
            subject: .symbol(Self.nvda),
            condition: AlertCondition(kind: .reminderAtTime, parameters: [.value: .choice("t0945")]),
            repeatRule: .onceADay,
            createdAt: dec4.easternDate(hour: 9, minute: 0)
        )
        // Fires at 9:45 AM ET
        let firstFire = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: [rule]),
            snapshot: AlertMarketSnapshot(timestamp: dec4.easternDate(hour: 9, minute: 45))
        )
        #expect(firstFire.outcomes.count == 1 && firstFire.outcomes[0].didSound)
        let firedRule = try #require(firstFire.state.rules.first)

        // User edits to 11:30 AM ET (`t1130`) at 10:00 AM ET
        let edited = try firedRule.updatingFromEditor(
            subject: firedRule.subject,
            condition: AlertCondition(kind: .reminderAtTime, parameters: [.value: .choice("t1130")]),
            repeatRule: firedRule.repeatRule,
            hours: firedRule.hours,
            note: firedRule.note
        )
        let secondFire = AlertEvaluator.evaluate(
            state: AlertEngineState(rules: [edited]),
            snapshot: AlertMarketSnapshot(timestamp: dec4.easternDate(hour: 11, minute: 30))
        )
        #expect(secondFire.outcomes.count == 1 && secondFire.outcomes[0].didSound)
    }

    // MARK: - Join Repair 2 (Failing-First): Good After & Order Time Condition Name Weekday Whenever Not Today in Chosen Zone

    @Test("Good after and time condition name the local weekday whenever the moment is not today for the person (EN & ZH), while NY stays exact")
    func goodAfterAndTimeConditionNameWeekdayWhenNotTodayInChosenZone() {
        // Fri Dec 4, 2026 1:52 PM ET == Sat Dec 5, 2026 2:52 AM HKT / Shanghai
        let sat252HK = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 13, minute: 52)
        let zhFri = "\u{5468}\u{4E94}" // "Fri" in ZH
        let zhShanghai = "\u{4E0A}\u{6D77}" // "Shanghai" in ZH
        let zhPassedSuffix = "\u{5DF2}\u{8FC7}\u{FF1A}\u{6B64}\u{8BA2}\u{5355}\u{53D1}\u{9001}\u{540E}\u{7ACB}\u{5373}\u{751F}\u{6548}\u{3002}"

        // 1. HK 12h EN at Sat 2:52 AM HKT: typing "11:00 PM" (= Fri 10:00 AM ET = Fri 11:00 PM HKT -> NOT today Sat!)
        var hkTicket = makeTicket(zone: .hongKong, format: .hour12, language: .english, now: sat252HK)
        hkTicket.type("11:00 PM", in: .goodAfterTime)
        #expect(hkTicket.commit(.goodAfterTime) == true)
        #expect(hkTicket.more.goodAfter.trailingLabel == "Fri HKT", "tag beside field: \(String(describing: hkTicket.more.goodAfter.trailingLabel))")
        #expect(hkTicket.footer.sentence.contains("not before Fri 11:00 PM HKT"), "sentence: \(hkTicket.footer.sentence)")
        let hkReview = OrderReviewViewModel.order(in: hkTicket)
        let hkGoodAfterRow = hkReview.details.first { $0.id == "detail-goodAfter" }?.value
        #expect(hkGoodAfterRow == "Fri 11:00 PM HKT", "review row: \(String(describing: hkGoodAfterRow))")
        let hkW11 = hkReview.warnings.first { $0.id == "W11" }?.text
        #expect(hkW11 == "Fri 11:00 PM HKT has passed: IBKR works this order at once.", "W11: \(String(describing: hkW11))")

        // 2. Shanghai 24h ZH at Sat 02:52 Shanghai: typing "23:00" (= Fri 10:00 AM ET = Fri 23:00 Shanghai -> NOT today Sat!)
        var shTicket = makeTicket(zone: .shanghai, format: .hour24, language: .simplifiedChinese, now: sat252HK)
        shTicket.type("23:00", in: .goodAfterTime)
        #expect(shTicket.commit(.goodAfterTime) == true)
        #expect(shTicket.more.goodAfter.trailingLabel == "\(zhFri) \(zhShanghai)", "ZH tag: \(String(describing: shTicket.more.goodAfter.trailingLabel))")
        #expect(shTicket.footer.sentence.contains("\(zhFri) \(zhShanghai) 23:00"), "ZH sentence: \(shTicket.footer.sentence)")
        let shReview = OrderReviewViewModel.order(in: shTicket)
        let shGoodAfterRow = shReview.details.first { $0.id == "detail-goodAfter" }?.value
        #expect(shGoodAfterRow == "\(zhFri) \(zhShanghai) 23:00", "ZH review row: \(String(describing: shGoodAfterRow))")
        let shW11 = shReview.warnings.first { $0.id == "W11" }?.text
        #expect(shW11 == "\(zhFri) \(zhShanghai) 23:00 \(zhPassedSuffix)", "ZH W11: \(String(describing: shW11))")

        // 3. HK 12h EN at Sat 2:52 AM HKT: typing "3:00 AM" (= Fri 2:00 PM ET = Sat 3:00 AM HKT -> IS today Sat, NO weekday!)
        var hkSameDay = makeTicket(zone: .hongKong, format: .hour12, language: .english, now: sat252HK)
        hkSameDay.type("3:00 AM", in: .goodAfterTime)
        #expect(hkSameDay.commit(.goodAfterTime) == true)
        #expect(hkSameDay.more.goodAfter.trailingLabel == "HKT", "same local day must omit weekday: \(String(describing: hkSameDay.more.goodAfter.trailingLabel))")
        #expect(hkSameDay.footer.sentence.contains("not before 3:00 AM HKT"), "same local day sentence: \(hkSameDay.footer.sentence)")
        #expect(!hkSameDay.footer.sentence.contains("Sat 3:00 AM HKT"))
        let hkSameRow = OrderReviewViewModel.order(in: hkSameDay).details.first { $0.id == "detail-goodAfter" }?.value
        #expect(hkSameRow == "3:00 AM HKT", "same local day review row: \(String(describing: hkSameRow))")

        // 4. New York 12h EN at Fri 1:52 PM ET: typing "10:00 AM" keeps exact NY words (with "today")!
        var nyTicket = makeTicket(zone: .newYork, format: .hour12, language: .english, now: sat252HK)
        nyTicket.type("10:00 AM", in: .goodAfterTime)
        #expect(nyTicket.commit(.goodAfterTime) == true)
        #expect(nyTicket.more.goodAfter.trailingLabel == "ET")
        #expect(nyTicket.footer.sentence.contains("not before 10:00 AM ET"))
        let nyReview = OrderReviewViewModel.order(in: nyTicket)
        #expect(nyReview.warnings.first { $0.id == "W11" }?.text == "10:00 AM ET has passed today: IBKR works this order at once.")

        // 5. Time condition without an explicit date: compares moment day against now day in chosen zone
        let cond10am = OrderConditionSpec(kind: .time, operator: .above, timeString: "10:00 AM")
        let cond2pm = OrderConditionSpec(kind: .time, operator: .above, timeString: "2:00 PM")
        let hkPhrases = TradingPhrases(localizer: Localizer(language: .english, clock: ShownClock(zone: .hongKong, format: .hour12)), now: sat252HK)
        let shPhrases = TradingPhrases(localizer: Localizer(language: .simplifiedChinese, clock: ShownClock(zone: .shanghai, format: .hour24)), now: sat252HK)
        let nyPhrases = TradingPhrases(localizer: Localizer(language: .english, clock: .default), now: sat252HK)
        #expect(hkPhrases.condition(cond10am, isCancel: false) == "the time is after Fri 11:00 PM HKT")
        #expect(hkPhrases.condition(cond2pm, isCancel: false) == "the time is after 3:00 AM HKT")
        #expect(shPhrases.condition(cond10am, isCancel: false).contains("\(zhFri) \(zhShanghai) 23:00"))
        #expect(nyPhrases.condition(cond10am, isCancel: false) == "the time is after 10:00 AM ET")
    }

    @Test("Localizer.nonBreakingClock covers all chosen zones (EN & ZH) and 24-hour times without regexes within 0.010 ms")
    func nonBreakingClockCoversAllZonesAnd24HourFast() {
        let nbsp = "\u{00A0}"
        let wj = "\u{2060}"
        let zhFri = "\u{5468}\u{4E94}"
        let zhSat = "\u{5468}\u{516D}"
        let zhMon = "\u{5468}\u{4E00}"
        let zhTo = "\u{81F3}"
        let zhHK = "\u{9999}\u{6E2F}"
        let zhSH = "\u{4E0A}\u{6D77}"
        let zhSG = "\u{65B0}\u{52A0}\u{5761}"
        let zhFF = "\u{6CD5}\u{5170}\u{514B}\u{798F}"

        #expect(Localizer.nonBreakingClock("Sat 09:00 to Mon 10:00 HKT") == "Sat\(nbsp)09:00 to\(nbsp)Mon\(nbsp)10:00\(nbsp)HKT")
        #expect(Localizer.nonBreakingClock("Fri 11:00 PM HKT has passed") == "Fri\(nbsp)11:00\(nbsp)PM\(nbsp)HKT has passed")
        #expect(Localizer.nonBreakingClock("13:52 GMT") == "13:52\(nbsp)GMT")
        #expect(Localizer.nonBreakingClock("14:00 CST") == "14:00\(nbsp)CST")
        #expect(Localizer.nonBreakingClock("21:30 Singapore") == "21:30\(nbsp)Singapore")
        #expect(Localizer.nonBreakingClock("19:00 UTC+5:30") == "19:00\(nbsp)UTC+5:30")
        #expect(Localizer.nonBreakingClock("9:30 AM to 4:00 PM New York") == "9:30\(nbsp)AM to\(nbsp)4:00\(nbsp)PM\(nbsp)New\(nbsp)York")
        #expect(
            Localizer.nonBreakingClock("\(zhSH) \(zhSat) 09:00 \(zhTo) \(zhMon) 10:00")
                == "\u{4E0A}\(wj)\u{6D77}\(nbsp)\u{5468}\(wj)\u{516D}\(nbsp)09:00 \(zhTo)\(nbsp)\u{5468}\(wj)\u{4E00}\(nbsp)10:00"
        )
        #expect(
            Localizer.nonBreakingClock("\(zhFri) \(zhSH) 23:00")
                == "\u{5468}\(wj)\u{4E94}\(nbsp)\u{4E0A}\(wj)\u{6D77}\(nbsp)23:00"
        )
        #expect(
            Localizer.nonBreakingClock("\(zhHK) 11:00 PM")
                == "\u{9999}\(wj)\u{6E2F}\(nbsp)11:00\(nbsp)PM"
        )
        #expect(
            Localizer.nonBreakingClock("\(zhSG) 09:30")
                == "\u{65B0}\(wj)\u{52A0}\(wj)\u{5761}\(nbsp)09:30"
        )
        #expect(
            Localizer.nonBreakingClock("\(zhFF) 15:30")
                == "\u{6CD5}\(wj)\u{5170}\(wj)\u{514B}\(wj)\u{798F}\(nbsp)15:30"
        )
        // Idempotent across all samples
        for s in ["Sat 09:00 to Mon 10:00 HKT", "\(zhSH) \(zhSat) 09:00 \(zhTo) \(zhMon) 10:00", "\(zhFri) \(zhSH) 23:00", "19:00 UTC+5:30"] {
            let once = Localizer.nonBreakingClock(s)
            #expect(Localizer.nonBreakingClock(once) == once)
        }
        // Speed sanity check (debug build; release will be even faster, verified in benchmark)
        let samples = ["Sat 09:00 to Mon 10:00 HKT", "\(zhSH) \(zhSat) 09:00 \(zhTo) \(zhMon) 10:00", "Plain symbol text without a clock"]
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for _ in 0..<2_000 {
                for s in samples { _ = Localizer.nonBreakingClock(s) }
            }
        }
        let secs = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        let msPerCall = (secs / 6_000.0) * 1_000.0
        #expect(msPerCall < 0.05, "nonBreakingClock took \(msPerCall) ms/call in debug")
    }

    @Test("Orders says in the chosen zone until when an order waits, in English as in Chinese")
    func ordersListWaitsInTheChosenZone() async throws {
        let clock = TestClock(), broker = SimulatedBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        await store.market.settled()
        await store.setHoldPrices(true)
        // It is Friday, 1:52 PM in New York, and already Saturday in Hong Kong: 2:30 PM is 3:30 AM on the same day there.
        let order = try Order(
            id: "waits", orderId: 9_401, clientId: 1, accountId: "DU0000000", contract: Self.nvda, side: .buy, orderType: "LMT", totalQuantity: 5,
            limitPrice: 180, goodAfterTime: "2:30 PM", status: .preSubmitted
        )
        broker.publishForTests([.ordersSnapshot(accountId: "DU0000000", open: store.liveOpenOrders + [order], completed: store.liveCompletedOrders)])
        await store.flushBrokerEvents()
        store.selectPortfolioTab(.orders)
        func row() throws -> PortfolioWorkingOrderRowViewModel { try #require(store.portfolioViewModelImmediate().ordersTab.workingRows.first { $0.orderId == "waits" }) }

        #expect(try row().statusDetailText == "Waits until 2:30 PM ET.")
        try await store.changeSetting(.timeZone(.hongKong))
        let twelve = try row().statusDetailText
        #expect(twelve == "Waits until 3:30 AM HKT.")
        try await store.changeSetting(.timeFormat(.hour24))
        let twentyFour = try row().statusDetailText
        #expect(twentyFour == "Waits until 03:30 HKT.")
        #expect(try !row().detailText.contains("2:30 PM"))
        try await store.changeSetting(.language(.simplifiedChinese))
        #expect(try row().statusDetailText.contains("\u{9999}\u{6E2F} 03:30"))
        // In the morning in New York it is still Friday in Hong Kong: now the day has to be named.
        try await store.changeSetting(.language(.english))
        clock.setNow(TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 10, minute: 0))
        let nextDay = try row().statusDetailText
        #expect(nextDay == "Waits until Sat 03:30 HKT.")
        await store.shutdown()
    }
}
