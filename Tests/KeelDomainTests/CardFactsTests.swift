import Foundation
import Testing
@testable import KeelDomain

/// Every line of `design/r13/cards/CASES.md`, as numbers (`PLAN.md` `A61`). All trades are invented.
@Suite("Facts of the result cards")
struct CardFactsTests {
    static let account: AccountNumber = "DU0000000"
    static let today = TradeDate(year: 2026, month: 12, day: 4)

    static func day(_ month: Int, _ day: Int, _ year: Int = 2026) -> TradeDate { TradeDate(year: year, month: month, day: day) }

    static func trade(
        _ symbol: String, _ date: TradeDate, _ quantity: String, _ price: String, commission: String = "-1", realized: String? = nil,
        option: RecordedContract.Option? = nil, codes: [String]? = nil, minute: Int = 600
    ) -> RecordedTrade {
        let quantity = Decimal(string: quantity)!, price = Decimal(string: price)!
        return RecordedTrade(
            account: account, contract: RecordedContract(symbol: symbol, option: option), time: date.easternDate(minuteOfDay: minute),
            tradeDate: date, signedQuantity: quantity, price: price, amount: -quantity * price * Decimal(option?.multiplier ?? 1),
            commission: Decimal(string: commission)!, realizedProfit: realized.flatMap { Decimal(string: $0) },
            codes: codes ?? [realized == nil ? "O" : "C"]
        )
    }

    static func option(_ strike: Int, _ right: OptionRight, _ expiry: TradeDate) -> RecordedContract.Option {
        RecordedContract.Option(expiry: expiry, strike: Decimal(strike), right: right)
    }

    static func book(_ trades: [RecordedTrade], returns: [CardReturn] = [], today: TradeDate = today) -> CardBook {
        CardBook(trades: trades, returns: returns, today: today)
    }

    static func rounded(_ value: Decimal?, _ digits: Int = 2) -> String? {
        value.map { value in
            var from = value, to = Decimal()
            NSDecimalRound(&to, &from, digits, .plain)
            return "\(to)"
        }
    }

    // MARK: - One Trade

    @Test("Bought and sold: the cost comes out of the realized result")
    func boughtAndSold() throws {
        // 100 at 100.00 and 1.00 commission cost 10 001; sold at 120.00 less 1.00.
        let sale = Self.trade("NVDA", Self.day(9, 20), "-100", "120", realized: "1998")
        let facts = try Self.book([Self.trade("NVDA", Self.day(9, 1), "100", "100"), sale]).facts(.trade(sale.id)).get()
        #expect(facts.title == .symbol("NVDA"))
        #expect(facts.subtitle == .company("NVDA"))
        #expect(facts.tag == nil && !facts.isShort && facts.mood == nil && !facts.isLive)
        #expect(facts.lines == [.boughtAt(Decimal(string: "100.01")!), .soldAt(120), .held(days: 19)])
        #expect(facts.amount == 1998)
        #expect(Self.rounded(facts.percent) == "19.98")
        #expect(facts.quantity == 100 && facts.unit == .shares)
        #expect(facts.firstDay == Self.day(9, 1) && facts.lastDay == Self.day(9, 20))
        #expect(facts.path == .prices(from: Decimal(string: "100.01")!, to: 120))
    }

    @Test("Sold short and bought back: by what the short sale brought in, and it sails the other way")
    func shortSale() throws {
        let cover = Self.trade("TSLA", Self.day(9, 11), "50", "180", realized: "998")
        let facts = try Self.book([Self.trade("TSLA", Self.day(9, 8), "-50", "200"), cover]).facts(.trade(cover.id)).get()
        #expect(facts.tag == .short && facts.isShort && facts.mood == .shortGain)
        #expect(facts.lines == [.shortedAt(Decimal(string: "199.98")!), .coveredAt(180), .held(days: 3)])
        #expect(Self.rounded(facts.percent) == "9.98")
        let loss = Self.trade("TSLA", Self.day(9, 11), "50", "210", realized: "-502")
        #expect(try Self.book([Self.trade("TSLA", Self.day(9, 8), "-50", "200"), loss]).facts(.trade(loss.id)).get().mood == .shortLoss)
    }

    @Test("A part of it sold says how much is still held, and the round goes on from its first day")
    func partOfIt() throws {
        let first = Self.trade("AAPL", Self.day(9, 10), "-40", "110", realized: "390")
        let second = Self.trade("AAPL", Self.day(10, 1), "-160", "110", realized: "1500")
        let trades = [Self.trade("AAPL", Self.day(9, 1), "100", "100"), Self.trade("AAPL", Self.day(9, 5), "100", "101"), first, second]
        let part = try Self.book(trades).facts(.trade(first.id)).get(), rest = try Self.book(trades).facts(.trade(second.id)).get()
        #expect(part.lines[2] == .stillHeld(160) && part.firstDay == Self.day(9, 1))
        #expect(rest.lines[2] == .held(days: 30) && rest.firstDay == Self.day(9, 1))
        // After nothing was left a new round begins.
        let again = Self.trade("AAPL", Self.day(11, 5), "-10", "130", realized: "98")
        let next = try Self.book(trades + [Self.trade("AAPL", Self.day(11, 2), "10", "120"), again]).facts(.trade(again.id)).get()
        #expect(next.firstDay == Self.day(11, 2))
    }

    @Test("Without the purchase in a statement the third field is the commission")
    func purchaseUnknown() throws {
        let sale = Self.trade("AMD", Self.day(9, 10), "-40", "110", commission: "-1.25", realized: "390")
        let facts = try Self.book([sale]).facts(.trade(sale.id)).get()
        #expect(facts.lines[2] == .commission(Decimal(string: "1.25")!) && facts.firstDay == nil)
        // More sold than anybody saw bought: the first purchase is not known either.
        let known = try Self.book([Self.trade("AMD", Self.day(9, 1), "10", "100"), sale]).facts(.trade(sale.id)).get()
        #expect(known.firstDay == nil && known.lines[2] == .commission(Decimal(string: "1.25")!))
    }

    @Test("Bought and sold on one day, whatever stands first in the file")
    func sameDay() throws {
        let sale = Self.trade("AMD", Self.day(9, 10), "-40", "110", realized: "390", minute: 700)
        let facts = try Self.book([sale, Self.trade("AMD", Self.day(9, 10), "40", "100")]).facts(.trade(sale.id)).get()
        #expect(facts.lines[2] == .held(days: 0))
    }

    @Test("Bought option: the premium counts a hundred times")
    func boughtOption() throws {
        let call = Self.option(200, .call, Self.day(11, 20))
        let sale = Self.trade("NVDA", Self.day(10, 2), "-2", "7.5", realized: "496", option: call)
        let facts = try Self.book([Self.trade("NVDA", Self.day(9, 28), "2", "5", option: call), sale]).facts(.trade(sale.id)).get()
        #expect(facts.tag == .call && facts.unit == .contracts && facts.quantity == 2)
        #expect(facts.subtitle == .option(strike: 200, expiry: Self.day(11, 20)))
        #expect(facts.lines[0] == .boughtAt(Decimal(string: "5.015")!) && facts.lines[1] == .soldAt(Decimal(string: "7.5")!))
        #expect(Self.rounded(facts.percent) == "49.45")
    }

    @Test("An option that expired worthless loses everything; a sold one keeps the premium")
    func expired() throws {
        let put = Self.option(150, .put, Self.day(10, 16))
        let end = Self.trade("NVDA", Self.day(10, 16), "-1", "0", commission: "0", realized: "-301", option: put, codes: ["C", "Ep"])
        let gone = try Self.book([Self.trade("NVDA", Self.day(10, 1), "1", "3", option: put), end]).facts(.trade(end.id)).get()
        #expect(gone.percent == -100 && gone.mood == .expiredWorthless && gone.lines[1] == .atExpiry(nil) && gone.tag == .put)
        let kept = Self.trade("NVDA", Self.day(10, 16), "1", "0", commission: "0", realized: "299", option: put, codes: ["C", "Ep"])
        let premium = try Self.book([Self.trade("NVDA", Self.day(10, 1), "-1", "3", option: put), kept]).facts(.trade(kept.id)).get()
        #expect(premium.percent == 100 && premium.mood == .premiumKept && premium.tag == .shortPut && premium.isShort)
    }

    @Test("A sold option bought back can lose more than it brought in")
    func soldOption() throws {
        let call = Self.option(200, .call, Self.day(11, 20))
        let back = Self.trade("NVDA", Self.day(10, 2), "1", "9", realized: "-602", option: call)
        let facts = try Self.book([Self.trade("NVDA", Self.day(9, 28), "-1", "3", option: call), back]).facts(.trade(back.id)).get()
        #expect(facts.tag == .shortCall && facts.lines[0] == .premiumReceived(Decimal(string: "2.99")!) && facts.lines[1] == .boughtBackAt(9))
        #expect(Self.rounded(facts.percent) == "-201.34")
    }

    @Test("Exercised and assigned options have no card, and neither has a purchase", arguments: ["A", "Ex"])
    func delivered(code: String) {
        let call = Self.option(200, .call, Self.day(11, 20))
        let opening = Self.trade("NVDA", Self.day(9, 28), "1", "3", option: call)
        let end = Self.trade("NVDA", Self.day(11, 20), "-1", "0", realized: "0", option: call, codes: ["C", code])
        let book = Self.book([opening, end])
        #expect(book.facts(.trade(end.id)) == .failure(.exercisedOrAssigned))
        #expect(book.facts(.trade(opening.id)) == .failure(.opensOnly))
        #expect(book.facts(.stock("NVDA")) == .failure(.noTrades))
    }

    @Test("Zero has words of its own")
    func zero() throws {
        let sale = Self.trade("AMD", Self.day(9, 10), "-40", "100.05", realized: "0")
        let facts = try Self.book([Self.trade("AMD", Self.day(9, 1), "40", "100"), sale]).facts(.trade(sale.id)).get()
        #expect(facts.mood == .flat && facts.percent == 0 && facts.isGain)
    }

    @Test("A sale that turns the holding closes only what was there")
    func turned() throws {
        // 40 held at 100.025; 100 sold at 110 with 1.00 commission: 0.40 of it belongs to the closing part.
        let sale = Self.trade("AMD", Self.day(9, 10), "-100", "110", realized: "398.6", codes: ["C", "O"])
        let cover = Self.trade("AMD", Self.day(9, 12), "60", "100", realized: "598.4")
        let book = Self.book([Self.trade("AMD", Self.day(9, 1), "40", "100"), sale, cover])
        let facts = try book.facts(.trade(sale.id)).get()
        #expect(facts.quantity == 40 && facts.lines == [.boughtAt(Decimal(string: "100.025")!), .soldAt(110), .held(days: 9)])
        let short = try book.facts(.trade(cover.id)).get()
        #expect(short.isShort && short.firstDay == Self.day(9, 10) && short.lines[2] == .held(days: 2))
    }

    @Test("Four digits of percent, eight of an amount, BRK B, a fraction of a share")
    func extremes() throws {
        let big = Self.trade("BRK B", Self.day(9, 10), "-1000", "13000", realized: "12899999")
        let facts = try Self.book([Self.trade("BRK B", Self.day(9, 1), "1000", "100"), big]).facts(.trade(big.id)).get()
        #expect(Self.rounded(facts.percent, 0) == "12900" && facts.amount == 12_899_999)
        let part = Self.trade("BRK B", Self.day(9, 10), "-0.0371", "500", commission: "0", realized: "1.855")
        let fraction = try Self.book([Self.trade("BRK B", Self.day(9, 1), "0.0371", "450", commission: "0"), part]).facts(.trade(part.id)).get()
        #expect(fraction.quantity == Decimal(string: "0.0371") && fraction.lines[0] == .boughtAt(450))
    }

    @Test("A renamed share keeps its round")
    func renamed() throws {
        let old = Self.trade("OLD", Self.day(9, 1), "10", "10")
        let sale = RecordedTrade(
            account: Self.account, contract: RecordedContract(symbol: "NEW", names: ["OLD", "NEW"]), time: Self.day(9, 9).easternDate(minuteOfDay: 600),
            tradeDate: Self.day(9, 9), signedQuantity: -10, price: 12, amount: 120, commission: -1, realizedProfit: 18, codes: ["C"]
        )
        #expect(try Self.book([old, sale]).facts(.trade(sale.id)).get().firstDay == Self.day(9, 1))
    }

    @Test("A fill of today that is in no statement yet")
    func fillOfToday() throws {
        let contract = try Contract.stock("NVDA")
        let fill = try OrderExecution(
            id: "1", execId: "1", orderId: 1, clientId: 0, accountId: Self.account, contract: contract, side: .sell, quantity: 10, price: 120,
            venue: "SMART", timestamp: Self.today.easternDate(minuteOfDay: 700), commission: 1, realizedPnL: 198
        )
        let trade = try #require(RecordedTrade(fill, tradeDate: Self.today))
        let facts = try Self.book([Self.trade("NVDA", Self.day(9, 1), "10", "100"), trade]).facts(.trade(trade.id)).get()
        #expect(facts.lines == [.boughtAt(Decimal(string: "100.1")!), .soldAt(120), .held(days: 94)] && facts.amount == 198)
        let opening = try OrderExecution(
            id: "2", execId: "2", orderId: 2, clientId: 0, accountId: Self.account, contract: contract, side: .buy, quantity: 10, price: 120,
            venue: "SMART", timestamp: Self.today.easternDate(minuteOfDay: 700), commission: 1, realizedPnL: 0
        )
        #expect(RecordedTrade(opening, tradeDate: Self.today)?.realizedProfit == nil)
    }

    // MARK: - What Is Held, and the Day

    static func position(_ contract: Contract, _ quantity: Decimal, _ average: Double, last: Double?, close: Double? = nil, open: Double?, day: Double? = nil) throws -> Position {
        try Position(id: "p", accountId: account, contract: contract, quantity: quantity, averagePrice: average, marketPrice: last, previousClose: close, dayPnL: day, unrealizedPnL: open)
    }

    @Test("Still held: live, by its cost, from the day it was bought")
    func held() throws {
        let position = try Self.position(.stock("NVDA"), 100, 100, last: 110, close: 100, open: 1000)
        let book = Self.book([Self.trade("NVDA", Self.day(9, 1), "100", "100")])
        let facts = try book.facts(.position("p"), account: CardAccount(positions: [position])).get()
        #expect(facts.isLive && facts.amountKind == .unrealized && facts.percent == 10 && facts.firstDay == Self.day(9, 1))
        #expect(facts.subtitle == .notSold(symbol: "NVDA", strike: nil))
        #expect(facts.lines == [.averageCost(100), .lastPrice(110), .changeToday(10)])
        let diluted = try book.facts(.position("p"), account: CardAccount(positions: [position], dilutedCosts: ["p": 88])).get()
        #expect(diluted.lines[2] == .dilutedCost(88))
        #expect(book.facts(.position("other"), account: CardAccount(positions: [position])) == .failure(.gone))
        let unpriced = try Self.position(.stock("NVDA"), 100, 100, last: nil, open: nil)
        #expect(book.facts(.position("p"), account: CardAccount(positions: [unpriced])) == .failure(.noPrice))
        // The statement does not know all of it.
        #expect(try Self.book([Self.trade("NVDA", Self.day(9, 1), "40", "100")]).facts(.position("p"), account: CardAccount(positions: [position])).get().firstDay == nil)
    }

    @Test("Today: the result by what the account was worth before")
    func theDay() throws {
        let position = try Self.position(.stock("NVDA"), 100, 100, last: 110, close: 100, open: 1000, day: 1000)
        let account = CardAccount(positions: [position], dayResult: 1000, netLiquidation: 101_000)
        let book = Self.book([Self.trade("AMD", Self.today, "1", "1"), Self.trade("AMD", Self.day(9, 1), "1", "1")])
        let facts = try book.facts(.today, account: account).get()
        #expect(facts.percent == 1 && facts.isLive && facts.amountKind == .day)
        #expect(facts.lines == [.trades(1), .positions(1), .bestToday(symbol: "NVDA", percent: 10)])
        #expect(book.facts(.today) == .failure(.noDayResult))
    }

    // MARK: - Several Trades

    static let year: [RecordedTrade] = [
        trade("NVDA", day(3, 3, 2025), "10", "100"), trade("NVDA", day(4, 3, 2025), "-10", "120", realized: "198"),
        trade("AMD", day(5, 5, 2025), "10", "100"), trade("AMD", day(6, 5, 2025), "-10", "90", realized: "-102"),
        trade("TSM", day(12, 1), "10", "100")
    ]

    @Test("One stock in all")
    func stock() throws {
        let facts = try Self.book(Self.year).facts(.stock("NVDA")).get()
        #expect(facts.amount == 198 && facts.lines == [.trades(2), .commission(2), .over(days: 31)] && facts.quantity == nil)
        #expect(Self.rounded(facts.percent) == "19.78" && facts.path == .results([0, 198]))
        #expect(Self.book(Self.year).facts(.stock("TSM")) == .failure(.noTrades))
    }

    @Test("A year has IBKR's own rate of return or none")
    func rate() throws {
        let subject = CardSubject.year(2025)
        let plain = try Self.book(Self.year).facts(subject).get()
        #expect(plain.percent == nil && plain.amount == 96 && plain.subtitle == .span)
        #expect(plain.lines[0] == .trades(4) && plain.lines[1] == .stocks(2))
        guard case .bestTrade("NVDA", let best) = plain.lines[2] else { Issue.record("no best trade"); return }
        #expect(Self.rounded(best) == "19.78")
        #expect(plain.path == .results([0, 198, 96]))
        #expect(plain.firstDay == Self.day(1, 1, 2025) && plain.lastDay == Self.day(12, 31, 2025))

        func rate(_ from: TradeDate, _ to: TradeDate) throws -> Decimal? {
            try Self.book(Self.year, returns: [CardReturn(period: from...to, percent: 6)]).facts(subject).get().percent
        }
        #expect(try rate(Self.day(1, 1, 2025), Self.day(12, 31, 2025)) == 6)
        // January 1 is a holiday: from the 2nd on it is the same year.
        #expect(try rate(Self.day(1, 2, 2025), Self.day(12, 31, 2025)) == 6)
        #expect(try rate(Self.day(1, 3, 2025), Self.day(12, 31, 2025)) == nil)
        #expect(try rate(Self.day(12, 30, 2024), Self.day(12, 31, 2025)) == nil)
        #expect(try rate(Self.day(1, 1, 2025), Self.day(12, 30, 2025)) == nil)
    }

    @Test("The year that is not over, the month and marked days have no rate; without a sale nothing is the best")
    func openPeriods() throws {
        let given = [CardReturn(period: Self.day(1, 1)...Self.today, percent: 6)]
        let book = Self.book(Self.year, returns: given)
        let year = try book.facts(.year(2026)).get()
        #expect(year.percent == nil && year.subtitle == .soFar && year.lastDay == Self.today && year.mood == .flat)
        #expect(year.lines[2] == .noBestTrade(anythingClosed: false))
        let month = try book.facts(.month).get()
        #expect(month.title == .month(Self.today) && month.firstDay == Self.day(12, 1) && month.lines[0] == .trades(1))
        let days = try book.facts(.days(Self.day(6, 1, 2025)...Self.day(6, 30, 2025))).get()
        #expect(days.amount == -102 && days.lines[2] == .noBestTrade(anythingClosed: true) && !days.isGain)
        #expect(book.facts(.days(Self.day(1, 1, 2024)...Self.day(1, 2, 2024))) == .failure(.noTrades))
    }

    @Test("All time has a rate only when one statement holds every trade")
    func allTime() throws {
        let first = Self.day(3, 3, 2025), last = Self.day(12, 1)
        let book = { (days: ClosedRange<TradeDate>) in Self.book(Self.year, returns: [CardReturn(period: days, percent: 24)]) }
        #expect(try book(first...last).facts(.allTime).get().percent == 24)
        #expect(try book(first...Self.day(12, 31, 2025)).facts(.allTime).get().percent == nil)
        #expect(try book(first...last).facts(.allTime).get().subtitle == .accountReturn)
        #expect(Self.book([]).facts(.allTime) == .failure(.noTrades))
    }
}
