import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain

/// What a card says, in both languages (`PLAN.md` `A61`, `design/r13/cards/CASES.md`). All trades are invented.
@Suite("Words of the result cards")
struct CardWordsTests {
    private static let today = TradeDate(year: 2026, month: 12, day: 4)
    private static func day(_ month: Int, _ day: Int) -> TradeDate { TradeDate(year: 2026, month: month, day: day) }

    private static func trade(
        _ symbol: String, _ date: TradeDate, _ quantity: String, _ price: String, realized: String? = nil,
        option: RecordedContract.Option? = nil, commission: Decimal = -1, codes: [String]? = nil
    ) -> RecordedTrade {
        let quantity = Decimal(string: quantity)!, price = Decimal(string: price)!
        return RecordedTrade(
            account: "DU0000000", contract: RecordedContract(symbol: symbol, option: option), time: date.easternDate(minuteOfDay: 600), tradeDate: date,
            signedQuantity: quantity, price: price, amount: -quantity * price * Decimal(option?.multiplier ?? 1), commission: commission,
            realizedProfit: realized.flatMap { Decimal(string: $0) }, codes: codes ?? [realized == nil ? "O" : "C"]
        )
    }

    private static func page(
        _ trades: [RecordedTrade], _ subject: CardSubject? = nil, _ language: SupportedLanguage = .english, choices: CardChoices = CardChoices(),
        account: CardAccount = CardAccount(), isPaper: Bool = false
    ) throws -> CardPage {
        let facts = try CardBook(trades: trades, today: today).facts(subject ?? .trade(#require(trades.last).id), account: account).get()
        return CardWords(localizer: Localizer(language: language), today: today) { "\($0) Inc." }.page(
            facts, style: choices.style, choices: choices, isPaper: isPaper, now: today.easternDate(minuteOfDay: 700), candles: nil, isWaiting: false
        )
    }

    private static let gain = [trade("NVDA", day(9, 1), "100", "100"), trade("NVDA", day(9, 20), "-100", "120", realized: "1998")]

    @Test("Bought and sold")
    func boughtAndSold() throws {
        let page = try Self.page(Self.gain)
        #expect(page.card.title == "NVDA" && page.card.sub == "NVDA Inc." && page.card.tag.isEmpty)
        #expect([page.card.l1, page.card.v1, page.card.l2, page.card.v2] == ["Bought at", "100.01", "Sold at", "120.00"])
        #expect(page.card.l3 == "Held" && page.card.v3.contains("19") && page.card.v3.contains("days"))
        #expect(page.card.num.joined() == "+20.0%" && page.card.amtText == "+1,998.00" && page.card.qty == "100 shares")
        #expect(page.card.date == "Sep 20, 2026")
        let chinese = try Self.page(Self.gain, nil, .simplifiedChinese)
        #expect(chinese.options.zh && chinese.card.l1 != page.card.l1 && chinese.card.num == page.card.num)
        #expect(chinese.card.v3.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) })
    }

    @Test("What is still held after a part was sold has its unit, in both languages")
    func stillHeld() throws {
        let part = [Self.trade("NVDA", Self.day(9, 1), "250", "100"), Self.trade("NVDA", Self.day(9, 20), "-100", "120", realized: "1998")]
        let page = try Self.page(part)
        #expect(page.card.l3 == "Still held" && page.card.v3 == "150 shares" && page.card.h3 == "Still held 150 shares")
        #expect(try Self.page(part, nil, .simplifiedChinese).card.v3 == "150 \u{80A1}")
        let call = RecordedContract.Option(expiry: Self.day(9, 18), strike: 180, right: .call)
        let options = [Self.trade("NVDA", Self.day(9, 8), "4", "3", option: call), Self.trade("NVDA", Self.day(9, 9), "-3", "5", realized: "598", option: call)]
        #expect(try Self.page(options).card.h3 == "Still held 1 contract")
    }

    @Test("What is switched off is in nothing that the page or VoiceOver gets")
    func switchedOff() throws {
        let page = try Self.page(Self.gain, choices: CardChoices(showsAmount: false, showsQuantity: false))
        let sent = String(decoding: try JSONEncoder().encode(page), as: UTF8.self)
        for hidden in ["1,998", "1998", "100 shares", "\"100\""] { #expect(!sent.contains(hidden), "\(hidden)") }
        #expect(page.card.num.joined() == "+20.0%" && page.options.alt.contains("20.0"))
        let period = try Self.page(Self.gain, .stock("NVDA"), choices: CardChoices(showsAmount: false))
        #expect(!String(decoding: try JSONEncoder().encode(period), as: UTF8.self).contains("1998"))
    }

    @Test("A card without a percentage keeps its amount, whatever the switch says")
    func amountStays() throws {
        let page = try Self.page(Self.gain, .allTime, choices: CardChoices(showsAmount: false))
        #expect(page.card.pct == nil && page.card.num.joined().contains("1,998"))
    }

    @Test("Short, options, expiry, zero and the same day have words of their own")
    func otherCases() throws {
        let short = try Self.page([Self.trade("TSLA", Self.day(9, 8), "-50", "200"), Self.trade("TSLA", Self.day(9, 8), "50", "210", realized: "-502")])
        #expect(short.card.tag == "SHORT" && short.card.l1 == "Shorted at" && short.card.l2 == "Covered at" && short.card.short)
        #expect(short.card.h3 == "Same day" && short.card.num.joined().hasPrefix("\u{2212}"))
        let call = RecordedContract.Option(expiry: Self.day(9, 18), strike: Decimal(string: "182.5")!, right: .call)
        let worthless = try Self.page([
            Self.trade("NVDA", Self.day(9, 8), "2", "3", option: call),
            Self.trade("NVDA", Self.day(9, 18), "-2", "0", realized: "-601", option: call, commission: 0, codes: ["C", "Ep"])
        ])
        #expect(worthless.card.tag == "CALL" && worthless.card.sub.contains("182.5") && worthless.card.v2 == "Worthless" && worthless.card.qty == "2 contracts")
        #expect(worthless.card.num.joined() == "\u{2212}100.0%")
        let flat = try Self.page([Self.trade("KO", Self.day(9, 8), "10", "60"), Self.trade("KO", Self.day(9, 9), "-10", "60.2", realized: "0")])
        #expect(!flat.card.num.joined().contains("+") && !flat.card.num.joined().contains("\u{2212}"))
    }

    @Test("Long numbers are written in full, and shares can be broken")
    func longNumbers() throws {
        let broken = try Self.page([Self.trade("BRK B", Self.day(9, 8), "0.3456", "490"), Self.trade("BRK B", Self.day(9, 9), "-0.3456", "520", realized: "8.37")])
        #expect(broken.card.title == "BRK B" && broken.card.qty == "0.3456 shares")
        let large = try Self.page([Self.trade("NVDA", Self.day(9, 8), "100000", "10"), Self.trade("NVDA", Self.day(9, 9), "-100000", "140", realized: "12999998")])
        #expect(large.card.amtText == "+12,999,998.00" && large.card.num.joined() == "+1,300.0%" && large.card.qty == "100,000 shares")
    }

    @Test("A share under a dollar is not rounded to a cent")
    func smallPrices() throws {
        let trades = [Self.trade("ZZTA", Self.day(9, 8), "10000", "0.1234", commission: 0), Self.trade("ZZTA", Self.day(9, 9), "-10000", "0.13", realized: "66")]
        let page = try Self.page(trades)
        #expect(page.card.v1 == "0.1233" && page.card.v2 == "0.13", "\(page.card.v1) \(page.card.v2)")
    }

    @Test("A paper account says so in the picture, and no card has an account number")
    func paper() throws {
        for language in [SupportedLanguage.english, .simplifiedChinese] {
            let page = try Self.page(Self.gain, nil, language, isPaper: true)
            #expect(!page.options.paper.isEmpty && page.options.alt.contains(page.options.paper))
            #expect(!String(decoding: try JSONEncoder().encode(page), as: UTF8.self).contains("DU0000000"))
        }
        #expect(try Self.page(Self.gain).options.paper.isEmpty)
    }

    @Test("Today says live and its time")
    func todayLive() throws {
        let page = try Self.page([], .today, account: CardAccount(positions: [], dayResult: -120, netLiquidation: 10_120))
        #expect(page.card.live && page.card.title == "Today" && page.card.num.joined().hasPrefix("\u{2212}"))
    }

    @Test("The moment on Today is always the New York calendar day at that clock, and names the trade date when it differs (A189)")
    func momentIsRealClock() throws {
        let cases: [(
            label: String, now: Date,
            enSub: String, enSpan: String, enDate: String,
            zhSub: String, zhSpan: String, zhDate: String
        )] = [
            (
                "Saturday 11:20 ET",
                TradeDate(year: 2026, month: 12, day: 26).easternDate(hour: 11, minute: 20),
                "Trade date Dec 28", "Dec 26, 2026, 11:20 AM ET", "Dec 26, 2026",
                // "Trade date Dec 28" / "2026/12/26 ET 11:20"
                "\u{4EA4}\u{6613}\u{65E5} 12\u{6708}28\u{65E5}", "2026/12/26 \u{7F8E}\u{4E1C} 11:20", "2026/12/26"
            ),
            (
                "Weekday 21:00 ET",
                TradeDate(year: 2026, month: 12, day: 7).easternDate(hour: 21, minute: 0),
                "Trade date Dec 8", "Dec 7, 2026, 9:00 PM ET", "Dec 7, 2026",
                "\u{4EA4}\u{6613}\u{65E5} 12\u{6708}8\u{65E5}", "2026/12/07 \u{7F8E}\u{4E1C} 21:00", "2026/12/07"
            ),
            (
                "Weekday 11:00 ET",
                TradeDate(year: 2026, month: 12, day: 28).easternDate(hour: 11, minute: 0),
                "Monday, December 28", "Dec 28, 2026, 11:00 AM ET", "Dec 28, 2026",
                // "Dec 28 Monday" / "2026/12/28 ET 11:00"
                "12 \u{6708} 28 \u{65E5} \u{661F}\u{671F}\u{4E00}", "2026/12/28 \u{7F8E}\u{4E1C} 11:00", "2026/12/28"
            ),
            (
                "Last evening of a year 21:00 ET",
                TradeDate(year: 2026, month: 12, day: 31).easternDate(hour: 21, minute: 0),
                "Trade date Jan 4, 2027", "Dec 31, 2026, 9:00 PM ET", "Dec 31, 2026",
                // "Trade date Jan 4, 2027"
                "\u{4EA4}\u{6613}\u{65E5} 2027\u{5E74}1\u{6708}4\u{65E5}", "2026/12/31 \u{7F8E}\u{4E1C} 21:00", "2026/12/31"
            ),
            (
                "Holiday 11:00 ET (Christmas)",
                TradeDate(year: 2026, month: 12, day: 25).easternDate(hour: 11, minute: 0),
                "Trade date Dec 28", "Dec 25, 2026, 11:00 AM ET", "Dec 25, 2026",
                "\u{4EA4}\u{6613}\u{65E5} 12\u{6708}28\u{65E5}", "2026/12/25 \u{7F8E}\u{4E1C} 11:00", "2026/12/25"
            ),
        ]
        let account = CardAccount(positions: [], dayResult: Decimal(string: "-300"), netLiquidation: 999_700)
        for item in cases {
            let tradeDate = SessionSchedule.usEquities.tradeDate(at: item.now)
            let facts = try CardBook(trades: [], today: tradeDate).facts(.today, account: account).get()
            let en = CardWords(localizer: Localizer(language: .english), today: tradeDate) { "\($0) Inc." }
                .page(facts, style: .chart, choices: CardChoices(), isPaper: false, now: item.now)
            #expect(en.card.sub == item.enSub, "\(item.label) EN sub: \(en.card.sub)")
            #expect(en.card.span == item.enSpan, "\(item.label) EN span: \(en.card.span)")
            #expect(en.card.date == item.enDate, "\(item.label) EN foot: \(en.card.date)")
            #expect(en.card.from == item.enDate, "\(item.label) EN from: \(en.card.from)")
            #expect(en.options.alt.contains(item.enSub) && en.options.alt.contains(item.enSpan), "\(item.label) EN alt: \(en.options.alt)")

            // A161 (`TIME.md` §2): result cards stay in New York time regardless of Time zone, and follow Time format in Chinese as in English.
            let zh24 = CardWords(localizer: Localizer(language: .simplifiedChinese, clock: .newYork24Hour), today: tradeDate) { "\($0) Inc." }
                .page(facts, style: .chart, choices: CardChoices(), isPaper: false, now: item.now)
            #expect(zh24.card.sub == item.zhSub, "\(item.label) ZH 24h sub: \(zh24.card.sub)")
            #expect(zh24.card.span == item.zhSpan, "\(item.label) ZH 24h span: \(zh24.card.span)")
            #expect(zh24.card.date == item.zhDate, "\(item.label) ZH 24h foot: \(zh24.card.date)")
            #expect(zh24.card.from == item.zhDate, "\(item.label) ZH 24h from: \(zh24.card.from)")
            #expect(zh24.options.alt.contains(item.zhSub) && zh24.options.alt.contains(item.zhSpan), "\(item.label) ZH 24h alt: \(zh24.options.alt)")

            let zh12 = CardWords(localizer: Localizer(language: .simplifiedChinese, clock: .newYork12Hour), today: tradeDate) { "\($0) Inc." }
                .page(facts, style: .chart, choices: CardChoices(), isPaper: false, now: item.now)
            #expect(zh12.card.sub == item.zhSub && zh12.card.date == item.zhDate)
            #expect(zh12.card.to.hasSuffix(" AM") || zh12.card.to.hasSuffix(" PM"), "\(item.label) ZH 12h to: \(zh12.card.to)")
            let zhHK = CardWords(localizer: Localizer(language: .simplifiedChinese, clock: ShownClock(zone: .hongKong, format: .hour24)), today: tradeDate) { "\($0) Inc." }
                .page(facts, style: .chart, choices: CardChoices(), isPaper: false, now: item.now)
            #expect(zhHK == zh24, "Hong Kong result card must stay identical to New York")
        }

        // A live position card made on Saturday also carries the Saturday calendar day in its foot and span.
        let saturday = TradeDate(year: 2026, month: 12, day: 26).easternDate(hour: 11, minute: 20)
        let satTradeDate = SessionSchedule.usEquities.tradeDate(at: saturday)
        let contract = try Contract.stock("NVDA")
        let position = try Position(id: "pos-nvda", accountId: "DU0000000", contract: contract, quantity: 100, averagePrice: 100, marketPrice: 120, previousClose: 119, dayPnL: 100, unrealizedPnL: 2_000)
        let posFacts = try CardBook(trades: [Self.trade("NVDA", Self.day(9, 1), "100", "100")], today: satTradeDate)
            .facts(.position("pos-nvda"), account: CardAccount(positions: [position])).get()
        let posPage = CardWords(localizer: Localizer(language: .english), today: satTradeDate) { "\($0) Inc." }
            .page(posFacts, style: .chart, choices: CardChoices(), isPaper: false, now: saturday)
        #expect(posPage.card.date == "Dec 26, 2026", "live position foot: \(posPage.card.date)")
        #expect(posPage.card.to == "Dec 26, 2026", "live position to: \(posPage.card.to)")
    }

    @Test("Small percentages show two digits with sign, under 0.005% is unsigned 0.00% with flat words, and small figures and VoiceOver follow the rule (A189)")
    func smallPercentAndFlatWords() throws {
        let minus = KeelFormat.minusSign
        let expected: [(String, [String])] = [
            ("0", ["", "0.00%"]),
            ("0.004", ["", "0.00%"]),
            ("-0.004", ["", "0.00%"]),
            ("0.005", ["+", "0.01%"]),
            ("-0.005", [minus, "0.01%"]),
            ("0.03", ["+", "0.03%"]),
            ("-0.03", [minus, "0.03%"]),
            ("0.05", ["+", "0.05%"]),
            ("-0.05", [minus, "0.05%"]),
            ("0.0999", ["+", "0.1%"]),
            ("-0.0999", [minus, "0.1%"]),
            ("0.1", ["+", "0.1%"]),
            ("-0.1", [minus, "0.1%"]),
            ("1.25", ["+", "1.3%"]),
            ("-1.25", [minus, "1.3%"]),
        ]
        for (raw, want) in expected {
            let value = try #require(Decimal(string: raw))
            #expect(CardWords.percent(value) == want, "percent(\(raw)) = \(CardWords.percent(value))")
        }

        let night = try #require(CardStyle(1))
        let choices = CardChoices(style: night)

        // -0.03%: signed two-digit loss with loss words.
        let smallLoss = try Self.page([], .today, .english, choices: choices, account: CardAccount(positions: [], dayResult: Decimal(string: "-300"), netLiquidation: 999_700))
        #expect(smallLoss.card.num == [minus, "0.03%"])
        #expect(smallLoss.card.amtText == "\(minus)300.00")
        #expect(smallLoss.options.alt.contains("\(minus)0.03%"))
        #expect(smallLoss.options.words != "Flat calm.")

        // -0.004% with non-zero amount (-40 USD): unsigned 0.00%, amount keeps sign, words are flat calm (not loss words).
        let tinyLossEN = try Self.page([], .today, .english, choices: choices, account: CardAccount(positions: [], dayResult: Decimal(string: "-40"), netLiquidation: 999_960))
        #expect(tinyLossEN.card.num == ["", "0.00%"])
        #expect(tinyLossEN.card.amtText == "\(minus)40.00")
        #expect(tinyLossEN.options.words == "Flat calm.")
        #expect(tinyLossEN.options.alt.contains("0.00%") && !tinyLossEN.options.alt.contains("\(minus)0.00%"))

        let tinyLossZH = try Self.page([], .today, .simplifiedChinese, choices: choices, account: CardAccount(positions: [], dayResult: Decimal(string: "-40"), netLiquidation: 999_960))
        #expect(tinyLossZH.card.num == ["", "0.00%"])
        // "Flat calm." in Chinese
        #expect(tinyLossZH.options.words == "\u{98CE}\u{5E73}\u{6D6A}\u{9759}\u{3002}")

        // +0.004% with non-zero amount (+40 USD): unsigned 0.00%, amount keeps sign, words are flat calm (not gain words).
        let tinyGain = try Self.page([], .today, .english, choices: choices, account: CardAccount(positions: [], dayResult: Decimal(string: "40"), netLiquidation: 1_000_040))
        #expect(tinyGain.card.num == ["", "0.00%"])
        #expect(tinyGain.card.amtText == "+40.00")
        #expect(tinyGain.options.words == "Flat calm.")

        // Small figures: bestToday (+0.03%), bestTrade (+0.03%), changeToday (-0.03% and -0.004%).
        let nvda = try Contract.stock("NVDA")
        let bestPos = try Position(id: "pos-1", accountId: "DU0000000", contract: nvda, quantity: 100, averagePrice: 100, marketPrice: 100.03, previousClose: 100, dayPnL: 3, unrealizedPnL: 3)
        let todayBest = try Self.page([], .today, .english, account: CardAccount(positions: [bestPos], dayResult: 3, netLiquidation: 10_003))
        #expect(todayBest.card.v3 == "NVDA +0.03%" && todayBest.options.alt.contains("+0.03%"), "bestToday: \(todayBest.card.v3)")

        let tinyTrade = [Self.trade("NVDA", Self.day(9, 1), "1000", "100", commission: 0), Self.trade("NVDA", Self.day(9, 2), "-1000", "100.03", realized: "30", commission: 0)]
        let monthBest = try Self.page(tinyTrade, .allTime, .english)
        #expect(monthBest.card.v3 == "NVDA +0.03%" && monthBest.options.alt.contains("+0.03%"), "bestTrade: \(monthBest.card.v3)")

        let changePos = try Position(id: "pos-2", accountId: "DU0000000", contract: nvda, quantity: 100, averagePrice: 90, marketPrice: 99.97, previousClose: 100, dayPnL: -3, unrealizedPnL: 997)
        let posCard = try Self.page([], .position("pos-2"), .english, account: CardAccount(positions: [changePos]))
        #expect(posCard.card.v3 == "\(minus)0.03%" && posCard.options.alt.contains("\(minus)0.03%"), "changeToday: \(posCard.card.v3)")

        let flatChangePos = try Position(id: "pos-3", accountId: "DU0000000", contract: nvda, quantity: 100, averagePrice: 90, marketPrice: 99.996, previousClose: 100, dayPnL: -0.4, unrealizedPnL: 999.6)
        let flatPosCard = try Self.page([], .position("pos-3"), .english, account: CardAccount(positions: [flatChangePos]))
        #expect(flatPosCard.card.v3 == "0.00%", "flat changeToday: \(flatPosCard.card.v3)")
    }

    @Test("A200: flat cards supply calm drawn words for styles 5, 6, 8 and 12 from Localizable.strings while keeping style 14 and non-flat cards unchanged")
    func flatDrawnWords() throws {
        let zeroTrades = [Self.trade("NVDA", Self.day(9, 1), "100", "100", commission: 0), Self.trade("NVDA", Self.day(9, 20), "-100", "100", realized: "0", commission: 0)]
        let flatKeys: [(Int, [String])] = [
            (5, ["k0"]),
            (6, ["k0"]),
            (8, ["k0", "k2", "k6"]),
            (12, ["k0"]),
        ]
        for language in [SupportedLanguage.english, .simplifiedChinese] {
            let loc = Localizer(language: language)
            for (number, keys) in flatKeys {
                let style = try #require(CardStyle(number))
                let flatPage = try Self.page(zeroTrades, nil, language, choices: CardChoices(style: style))
                let gainPage = try Self.page(Self.gain, nil, language, choices: CardChoices(style: style))
                for key in keys {
                    #expect(flatPage.options.x[key] == loc.string("cards.drawn.flat.\(number).\(key)"))
                    #expect(gainPage.options.x[key] == loc.string("cards.drawn.\(number).\(key)"))
                    #expect(flatPage.options.x[key] != gainPage.options.x[key])
                }
            }
            let s14 = try #require(CardStyle(14))
            let flat14 = try Self.page(zeroTrades, nil, language, choices: CardChoices(style: s14))
            #expect(flat14.options.x["k0"] == loc.string("cards.drawn.14.k0"))
        }
    }
}
