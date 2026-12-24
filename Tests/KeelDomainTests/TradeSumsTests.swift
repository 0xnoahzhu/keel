import Foundation
import KeelDomain
import Testing

@Suite("KeelDomain A59: what the trades of a stock come to")
struct TradeSumsTests {
    private static func exact(_ text: String) -> Decimal { Decimal(string: text) ?? .nan }

    private static func day(_ text: String) -> TradeDate {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        return TradeDate(year: parts[0], month: parts[1], day: parts[2])
    }

    /// `"2026-07-07 10:15"` in New York.
    private static func trade(
        _ when: String, _ symbol: String, _ quantity: String, at price: String, fee: String, profit: String? = nil,
        option: RecordedContract.Option? = nil, names: [String] = [], codes: [String] = []
    ) -> RecordedTrade {
        let parts = when.split(separator: " "), clock = parts[1].split(separator: ":").compactMap { Int($0) }, date = day(String(parts[0]))
        let quantity = exact(quantity), price = exact(price)
        return RecordedTrade(
            account: "DU0000000", contract: RecordedContract(symbol: symbol, names: names, option: option),
            time: date.easternDate(hour: clock[0], minute: clock[1]), tradeDate: date, signedQuantity: quantity, price: price,
            amount: -quantity * price * Decimal(option?.multiplier ?? 1), commission: -exact(fee), realizedProfit: profit.map(exact), codes: codes
        )
    }

    private static let call = RecordedContract.Option(expiry: TradeDate(year: 2026, month: 11, day: 20), strike: 200, right: .call)

    /// A long, a short, an option that expired, fractions of a share, and the last minutes of a year in New York.
    private static let some = [
        trade("2025-12-30 10:00", "AAPL", "2.3075", at: "200", fee: "0.0125"),
        // Already January in Greenwich, still 2025 in New York.
        trade("2025-12-31 23:30", "AAPL", "-2.3075", at: "210.5", fee: "0.01", profit: "24.206"),
        trade("2026-01-02 09:31", "NVDA", "10", at: "100.5", fee: "0.35"),
        trade("2026-02-03 11:00", "NVDA", "-10", at: "110", fee: "0.36", profit: "94.29"),
        // Sold first, bought back later, with a loss.
        trade("2026-03-04 10:00", "TSLA", "-5", at: "300", fee: "1"),
        trade("2026-03-05 10:00", "TSLA", "5", at: "310", fee: "1", profit: "-52"),
        trade("2026-10-21 11:19", "NVDA", "2", at: "5.15", fee: "1.3", option: call),
        trade("2026-11-20 16:20", "NVDA", "-2", at: "0", fee: "0", profit: "-1031.3", option: call, codes: ["C", "Ep"])
    ]

    private static let whole = day("2025-12-01")...day("2026-12-04")

    @Test("The sums of a list that was added up by hand: commissions, both sides of every trade, and IBKR's result")
    func byHand() {
        let sums = TradeSums(Self.some), all = sums.places(on: Self.whole), sum = sums.sum(of: all)
        #expect(sum.count == 8)
        // 0.0125 + 0.01 + 0.35 + 0.36 + 1 + 1 + 1.3 + 0
        #expect(sum.commission == Self.exact("4.0325"))
        // 24.206 + 94.29 - 52 - 1031.3
        #expect(sum.realized == Self.exact("-964.804"))
        // 461.5 + 485.72875 + 1005 + 1100 + 1500 + 1550 + 1030 + 0
        #expect(sum.amount == Self.exact("7132.22875"))
        #expect(sums.trades.map(\.time) == Self.some.map(\.time).reversed(), "Newest first, whatever the order they came in.")
    }

    @Test("An option counts for its stock; a stock with entries only has no result yet")
    func byStock() {
        let sums = TradeSums(Self.some + [Self.trade("2026-12-01 10:00", "SPY", "1", at: "600", fee: "1")])
        let stocks = sums.stockSums(of: sums.places(on: Self.whole))
        #expect(stocks.map(\.symbol) == ["AAPL", "NVDA", "SPY", "TSLA"])
        #expect(stocks.map(\.sum.count) == [2, 4, 1, 2])
        // 94.29 - 1031.3
        #expect(stocks.map(\.sum.realized) == [Self.exact("24.206"), Self.exact("-937.01"), nil, -52])
        #expect(stocks[1].sum.commission == Self.exact("2.01") && stocks[1].sum.amount == 3_135)
        #expect(sums.places(on: Self.whole, stock: "NVDA").count == 4)
        #expect(sums.places(on: Self.whole, search: "NV").count == 4 && sums.places(on: Self.whole, search: "VD").isEmpty)
    }

    @Test("The year is the one in New York; only years with trades are there, the last one first")
    func years() {
        let sums = TradeSums(Self.some + [Self.trade("2022-05-05 10:00", "GE", "-1", at: "80", fee: "0", profit: "5")])
        #expect(sums.years.map(\.year) == [2026, 2025, 2022])
        #expect(sums.years.map(\.sum.count) == [6, 2, 1])
        #expect(sums.years.map(\.sum.realized) == [Self.exact("-989.01"), Self.exact("24.206"), 5])
        #expect(TradeSums().years.isEmpty)
    }

    @Test("The curve goes a step for each trade that closed something, and ends at the sum")
    func steps() {
        let sums = TradeSums(Self.some), steps = sums.steps(of: sums.places(on: Self.whole))
        #expect(steps.map(\.profit) == ["24.206", "94.29", "-52", "-1031.3"].map(Self.exact))
        #expect(steps.map(\.total) == ["24.206", "118.496", "66.496", "-964.804"].map(Self.exact))
        #expect(steps.map { sums.days[$0.place] } == ["2025-12-31", "2026-02-03", "2026-03-05", "2026-11-20"].map(Self.day))
    }

    @Test("The days of a period", arguments: [
        (TradePeriod.allTime, "2024-06-03", "2026-05-31"), (.today, "2026-05-31", "2026-05-31"), (.thisMonth, "2026-05-01", "2026-05-31"),
        // No February 31.
        (.lastThreeMonths, "2026-02-28", "2026-05-31"), (.year(2025), "2025-01-01", "2025-12-31"),
        // It begins with the first day there is anything about, and ends today.
        (.year(2024), "2024-06-03", "2024-12-31"), (.year(2026), "2026-01-01", "2026-05-31"),
        (.dates(day("2025-03-03")...day("2025-04-04")), "2025-03-03", "2025-04-04"),
        (.dates(day("2020-01-01")...day("2020-02-01")), "2024-06-03", "2024-06-03")
    ])
    func periods(_ period: TradePeriod, _ first: String, _ last: String) {
        let days = period.days(today: Self.day("2026-05-31"), first: Self.day("2024-06-03"), last: Self.day("2026-05-29"))
        #expect(days == Self.day(first)...Self.day(last))
    }

    @Test("In January the last three months began in the year before")
    func overTheYear() {
        let days = TradePeriod.lastThreeMonths.days(today: Self.day("2026-01-15"), first: Self.day("2020-01-01"), last: Self.day("2026-01-15"))
        #expect(days.lowerBound == Self.day("2025-10-15"))
    }

    @Test("A share that was renamed is one stock, with its newest name")
    func renamed() {
        let sums = TradeSums([
            Self.trade("2026-01-05 10:00", "OLD", "1", at: "10", fee: "1"),
            Self.trade("2026-06-05 10:00", "NEW", "-1", at: "12", fee: "1", profit: "0.5", names: ["OLD", "NEW"])
        ])
        #expect(sums.stocks == ["NEW", "NEW"])
        #expect(sums.places(on: Self.whole, search: "OLD").count == 2)
    }

    // MARK: - Today's Fills

    private static func fill(
        _ id: String, order: Int, _ side: OrderSide, _ quantity: Decimal, at price: Double, second: Int, profit: Double? = nil,
        contract: Contract? = nil
    ) throws -> OrderExecution {
        try OrderExecution(
            execId: id, orderId: order, accountId: "DU0000000", contract: contract ?? Contract(symbol: "NVDA", kind: .stock), side: side,
            quantity: quantity, price: price, venue: "NASDAQ",
            timestamp: day("2026-12-04").easternDate(hour: 9, minute: 41, second: second).addingTimeInterval(0.4), commission: 0.5, realizedPnL: profit
        )
    }

    private static func line(_ quantity: String, at price: String, second: Int, profit: String? = nil) -> RecordedTrade {
        let date = day("2026-12-04"), quantity = exact(quantity)
        return RecordedTrade(
            account: "DU0000000", contract: RecordedContract(symbol: "NVDA", conId: 4815747), time: date.easternDate(hour: 9, minute: 41, second: second),
            tradeDate: date, signedQuantity: quantity, price: exact(price), amount: -quantity * exact(price), commission: Self.exact("-0.98"),
            realizedProfit: profit.map(exact)
        )
    }

    @Test("A fill of today is a trade: an entry has no result, an option counts a hundred times")
    func fills() throws {
        let contract = try Contract.option(underlying: "NVDA", expiry: "20261120", strike: 200, right: .call)
        let joined = TradeSums.joined(statements: Self.some, fills: [
            try Self.fill("a", order: 1, .buy, 100, at: 181.2, second: 1, profit: 0),
            try Self.fill("b", order: 2, .sell, 2, at: 5.5, second: 2, profit: 70.1, contract: contract)
        ])
        #expect(joined.trades.count == 10 && Set(joined.fills.values) == ["a", "b"])
        let sums = TradeSums(joined.trades), today = sums.places(on: Self.day("2026-12-04")...Self.day("2026-12-04"))
        #expect(today.map { sums.trades[$0].realizedProfit } == [Self.exact("70.1"), nil])
        #expect(sums.sum(of: today).amount == 18_120 + 1_100 && sums.sum(of: today).commission == 1)
        #expect(sums.trades[today[0]].contract.option == Self.call)
    }

    @Test("What a statement has and what IB Gateway gives for today counts once: a fill alone, and an order of several fills")
    func once() throws {
        let fills = [
            try Self.fill("a", order: 7, .buy, 60, at: 181.20, second: 1), try Self.fill("b", order: 7, .buy, 40, at: 181.25, second: 9),
            try Self.fill("c", order: 8, .sell, 100, at: 182, second: 30, profit: 77),
            // Not in the statement: it was made before this one.
            try Self.fill("d", order: 9, .buy, 100, at: 181.22, second: 50)
        ]
        let joined = TradeSums.joined(
            statements: [Self.line("100", at: "181.22", second: 9), Self.line("-100", at: "182", second: 30, profit: "76.8")], fills: fills
        )
        #expect(joined.trades.count == 3 && Array(joined.fills.values) == ["d"])
        #expect(TradeSum(joined.trades).realized == Self.exact("76.8"), "The statement has the last word.")
    }

    @Test("An order that went on after the statement was written: its first fills count as the statement says, the others as IB Gateway does")
    func partly() throws {
        let joined = TradeSums.joined(statements: [Self.line("100", at: "181.22", second: 9)], fills: [
            try Self.fill("c", order: 7, .buy, 50, at: 181.40, second: 40), try Self.fill("a", order: 7, .buy, 60, at: 181.20, second: 1),
            try Self.fill("b", order: 7, .buy, 40, at: 181.25, second: 9)
        ])
        #expect(Array(joined.fills.values) == ["c"])
        #expect(joined.trades.reduce(0) { $0 + $1.signedQuantity } == 150)
    }

    @Test("Two fills that are alike to the second stay two, each with a name of its own")
    func alike() throws {
        let joined = TradeSums.joined(statements: [], fills: [
            try Self.fill("a", order: 0, .buy, 1, at: 181, second: 1), try Self.fill("b", order: 0, .buy, 1, at: 181, second: 1)
        ])
        #expect(Set(joined.trades.map(\.id)).count == 2 && joined.fills.count == 2)
        // One of them stands in the statement: the other one is still counted.
        let one = TradeSums.joined(statements: [Self.line("1", at: "181", second: 1)], fills: [
            try Self.fill("a", order: 0, .buy, 1, at: 181, second: 1), try Self.fill("b", order: 0, .buy, 1, at: 181, second: 1)
        ])
        #expect(one.trades.count == 2 && Set(one.trades.map(\.id)).count == 2)
    }
}
