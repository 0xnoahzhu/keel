import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// 24/7 and weekends in the store and in words (A57).
@Suite("KeelCore A57: 24/7 and weekends")
@MainActor
struct AroundTheClockStoreTests {
    private nonisolated static let clocks: [Date] = [(4, 832), (4, 1_230), (5, 720), (6, 1_259), (6, 1_260), (7, 600), (8, 1_220)].map {
        TradeDate(year: 2026, month: 12, day: $0.0).easternDate(minuteOfDay: $0.1)
    }
    private nonisolated static let mock = SessionSchedule.usEquities.applying(
        weekendTrading: WeekendTrading(firstFriday: .canonicalMockToday, sundayEarlyStartMinute: 1_080)
    )

    private func hoursRow(_ store: KeelStore, _ choice: TradingHoursChoice) -> TicketHoursRow? {
        store.orderTicket()?.hours.rows.first { $0.id == choice }
    }

    @Test("IBKR is asked once a trade date when the order window opens; 24/7 is dimmed after a no only, and a failed question is asked again")
    func askedOnceATradeDate() async throws {
        let clock = TestClock(now: OtherMarketBroker.referenceNow)
        let broker = OtherMarketBroker(clock: clock)
        await broker.setAroundTheClock(.notTraded, for: "ZZTA")
        await broker.setRefusal(.gatewayError(code: 162, message: "No answer"), for: .aroundTheClockHours)
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a57")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try KeelStore(
            broker: broker, clock: clock, diskStore: DiskStore(rootDirectory: root), effects: .silent(),
            firstStart: FirstStartContent(lists: [Watchlist(id: "mine", name: "Mine", symbols: ["ZZTA", "QRNX"])])
        )
        try await store.start()
        await store.market.settled()
        func questions() async -> Int { await broker.counts().aroundTheClockHours }
        func opens(_ symbol: String, asks: Bool = true) async {
            let before = await questions()
            #expect(store.openOrderTicket(symbol: symbol, side: .buy))
            for _ in 0..<(asks ? 4_000 : 200) where await questions() == before { await Task.yield() }
            await TradingStoreFixture.settle { store.trading.aroundTheClockQuestions.isEmpty }
        }

        await opens("ZZTA")
        let first = await questions()
        #expect(first >= 1)
        #expect(hoursRow(store, .always)?.disabledReason == nil, "Without an answer nothing is dimmed.")
        await store.closeOrderWindow()

        await broker.setRefusal(nil, for: .aroundTheClockHours)
        await opens("ZZTA")
        #expect(await questions() == first + 1, "A question that failed is asked again.")
        #expect(hoursRow(store, .always)?.disabledReason == "IBKR does not trade this stock 24/7.")
        #expect(hoursRow(store, .extended)?.disabledReason == nil)
        await store.closeOrderWindow()
        await opens("ZZTA", asks: false)
        await store.closeOrderWindow()
        #expect(await questions() == first + 1, "Asked once a trade date.")

        await opens("QRNX")
        #expect(hoursRow(store, .always)?.disabledReason == nil)
        await store.closeOrderWindow()
        let before = await questions()
        clock.advance(by: .seconds(24 * 3_600))
        await opens("ZZTA")
        #expect(await questions() == before + 1, "Another trade date, another question.")
        await store.shutdown()
    }

    @Test("The three choices stand in one order with short names in both languages, and the line under them says the hours")
    func threeChoices() async throws {
        try await TradingStoreFixture.run { store, _ in
            #expect(store.openOrderTicket(symbol: "NVDA", side: .buy))
            await TradingStoreFixture.settle { store.trading.aroundTheClockQuestions.isEmpty }
            var ticket = try #require(store.orderTicket())
            #expect(ticket.hours.rows.map(\.id) == [.regular, .extended, .always])
            #expect(ticket.hours.rows.map(\.title) == ["Regular hours", "Extended hours", "24/7"])
            ticket.chooseHours(.always)
            #expect(ticket.hours.status == "Working now. Ends at 8:00 PM ET. GTC goes on through the weekend.")
            ticket.chooseTimeInForce(.gtc)
            #expect(ticket.hours.status == "Working now, day and night, weekends too, until it fills or you cancel it.")
            #expect(ticket.hours.bar?.segments.last?.kind == .weekend && ticket.hours.bar?.segments.last?.isCovered == true)
            store.updateOrderDraft(ticket.draft)

            // A stock that is not traded around the clock.
            let warehouse = try #require(CanonicalMarket.contract(for: "PLD"))
            #expect(await store.openOrderTicket(for: warehouse, side: .buy))
            await TradingStoreFixture.settle { store.trading.aroundTheClockQuestions.isEmpty }
            #expect(hoursRow(store, .always)?.disabledReason == "IBKR does not trade this stock 24/7.")
            #expect(hoursRow(store, .extended)?.disabledReason == nil)
        }
    }

    /// The English words of a Chinese sentence, without the ones that stay: names, order types, times of day.
    private nonisolated static func english(in sentence: String) -> [String] {
        let kept: Set<String> = ["IBKR", "IB", "Gateway", "DAY", "GTC", "IOC", "GTD", "FOK", "OPG", "ET", "AM", "PM", "NVDA", "SMART", "MOC", "LOC", "App"]
        return sentence.matches(of: #/[A-Za-z]{2,}/#).map { String($0.output) }.filter { !kept.contains($0) }
    }

    @Test("In Chinese no sentence of 24/7, of a weekend or of a rule keeps an English word", arguments: clocks)
    func chinese(_ now: Date) throws {
        let phrases = TradingPhrases(localizer: Localizer(language: .simplifiedChinese), now: now)
        let nvda = try Contract.stock("NVDA")
        var english: Set<String> = []
        for choice in TradingHoursChoice.allCases + [.earlyVenueOnly] {
            english.insert(Self.mock.hint(for: choice))
            for tif in [TimeInForce.day, .gtc] {
                english.insert(Self.mock.statusSentence(choice: choice, tif: tif, now: now))
                let draft = OrderDraft(
                    contract: nvda, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 184, tif: tif, tradingHours: choice
                )
                let sentence = phrases.sentence(for: draft, quantity: 10, schedule: Self.mock, now: now)
                #expect(Self.english(in: sentence).isEmpty, "\(sentence)")
            }
            for type in ["LMT", "STP", "MKT"] {
                for tif in TimeInForce.allCases {
                    let draft = OrderDraft(
                        contract: nvda, side: .buy, orderType: type, quantity: 10, limitPrice: 184, stopPrice: 190, tif: tif, tradingHours: choice
                    )
                    for context in [OrderValidationContext(), OrderValidationContext(serverVersion: 227), OrderValidationContext(symbolSupportsEarly: false)] {
                        let check = OrderValidator.check(draft, context: context)
                        english.formUnion(check.problems.map(\.text))
                        english.formUnion(Array(check.inert.hours.values) + Array(check.inert.tifs.values) + Array(check.inert.types.values))
                        if let bracket = check.inert.bracket { english.insert(bracket) }
                    }
                }
            }
        }
        for sentence in english {
            #expect(phrases.untranslated(in: sentence).isEmpty, "\(sentence)")
            #expect(Self.english(in: phrases.text(sentence)).isEmpty, "\(sentence): \(phrases.text(sentence))")
        }
        let names = PhraseBook(localizer: Localizer(language: .simplifiedChinese))
        #expect(!names.sessionName(.weekend).contains { $0.isASCII })
        let bar = phrases.coverageBar(Self.mock.coverage(for: .always, tradeDate: TradeDate(year: 2026, month: 12, day: 7), now: now))
        #expect(!(bar.ticks.first?.label.contains("Fri") ?? true) && !(bar.segments.first?.help.contains("Sun") ?? true))
    }

    @Test("A fill of the weekend stands under Monday, which says why")
    func fillOfAWeekend() throws {
        let fill = try OrderExecution(
            execId: "w1", orderId: 1, contract: Contract.stock("NVDA"), side: .buy, quantity: 10, price: 184, venue: "IBEOS",
            timestamp: TradeDate(year: 2026, month: 12, day: 5).easternDate(minuteOfDay: 720), session: SessionKind.weekend.rawValue
        )
        let groups = TradeDayFillGroup.groups(of: [fill], marketSchedule: Self.mock)
        #expect(groups.map(\.tradeDate) == [TradeDate(year: 2026, month: 12, day: 7)])
    }
}
