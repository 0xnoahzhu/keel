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
}
