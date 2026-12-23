import Foundation
import KeelTestSupport
import KeelDomain
import Testing
@testable import KeelStorage

@Suite("KeelStorage A41 — reading an activity statement")
struct ActivityStatementReaderTests {
    private typealias Row = StatementWriter.Row

    private func decimal(_ text: String) -> Decimal { StatementWriter.number(text) }

    private func eastern(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int) -> Date {
        TradeDate(year: year, month: month, day: day).easternDate(hour: hour, minute: minute, second: second)
    }

    private func refusal(_ writer: StatementWriter) -> ActivityStatementError? { refusal(writer.data) }

    private func refusal(_ data: Data) -> ActivityStatementError? {
        do {
            _ = try ActivityStatementReader.read(data)
            return nil
        } catch {
            return error
        }
    }

    // MARK: - What a statement holds

    @Test("Account, period, time and every value of the trades")
    func values() throws {
        let statement = try ActivityStatementReader.read(StatementWriter(
            rows: [
                Row(symbol: "NVDA", time: "2026-07-07, 13:38:05", quantity: "1,200", price: "184.1234", commission: "-1.05", code: "O;P"),
                Row(symbol: "NVDA", time: "2026-07-08, 20:30:00", quantity: "-0.0371", price: "190", commission: "0.02",
                    profit: "0.21792186", code: "C;FP"),
                .option("NVDA 20NOV26 200 C", "2026-09-01, 09:30:01", "-2", "5.5")
            ],
            options: [["NVDA 20NOV26 200 C", "777", "NVDA", "100", "2026-11-20", "C", "200"]]
        ).data)
        #expect(statement.account == "DU0000000")
        #expect(statement.period == TradeDate(year: 2026, month: 1, day: 1)...TradeDate(year: 2026, month: 12, day: 22))
        #expect(statement.generatedAt == eastern(2026, 12, 23, 1, 25, 23))
        #expect(statement.leftOut.isEmpty)
        try #require(statement.trades.count == 3)

        let bought = statement.trades[0]
        #expect(bought.time == eastern(2026, 7, 7, 13, 38, 5))
        #expect(bought.tradeDate == TradeDate(year: 2026, month: 7, day: 7))
        #expect(bought.side == .buy)
        #expect(bought.quantity == 1_200)
        #expect(bought.price == decimal("184.1234"))
        #expect(bought.amount == decimal("-220948.08"))
        #expect(bought.commission == decimal("-1.05"))
        #expect(bought.realizedProfit == nil)
        #expect(bought.codes == ["O", "P"])
        #expect(bought.contract.conId == 4_815_747)

        let sold = statement.trades[1]
        #expect(sold.side == .sell)
        #expect(sold.quantity == decimal("0.0371"))
        #expect(sold.commission == decimal("0.02"))
        #expect(sold.realizedProfit == decimal("0.21792186"))
        #expect(sold.tradeDate == TradeDate(year: 2026, month: 7, day: 9), "the evening belongs to the next trade date")

        let option = statement.trades[2]
        #expect(option.contract.symbol == "NVDA")
        #expect(option.contract.conId == 777)
        #expect(option.contract.option == .init(
            expiry: TradeDate(year: 2026, month: 11, day: 20), strike: 200, right: .call, multiplier: 100
        ))
        #expect(option.contract.contract?.id == "NVDA-20261120-200-C")
        #expect(option.amount == 1_100)
    }

    @Test("The end of an option, and the shares that were delivered")
    func endOfOptions() throws {
        let trades = try ActivityStatementReader.read(StatementWriter(rows: [
            Row(symbol: "NVDA", time: "2026-11-20, 16:20:00", quantity: "-100", price: "200", commission: "0", profit: "1,500", code: "A;C"),
            .option("NVDA 20NOV26 200 C", "2026-11-20, 16:20:00", "1", "0", commission: "0", profit: "0", code: "A;C"),
            .option("NVDA 20NOV26 150 P", "2026-11-20, 16:20:00", "-1", "0", commission: "0", profit: "-80.65", code: "C;Ep"),
            .option("AAPL 20NOV26 250 C", "2026-11-20, 16:20:00", "-1", "0", commission: "", profit: "", code: "C;Ex")
        ]).data).trades
        #expect(trades.map(\.optionEnd) == [nil, .assigned, .expired, .exercised])
        #expect(trades[0].realizedProfit == 1_500)
        #expect(trades[1].realizedProfit == 0, "an option that ended without profit is not one that only opened")
        #expect(trades[2].realizedProfit == decimal("-80.65"))
        #expect(trades[2].price == 0)
        #expect(trades[3].commission == 0)
    }

    @Test("A line that closes and opens is one trade with its profit")
    func closesAndOpens() throws {
        let trade = try #require(try ActivityStatementReader.read(StatementWriter(rows: [
            Row(symbol: "NVDA", time: "2026-07-07, 13:38:05", quantity: "-300", price: "10", profit: "50", code: "C;O")
        ]).data).trades.first)
        #expect(trade.opens && trade.closes)
        #expect(trade.realizedProfit == 50)
    }

    @Test("An option that the instruments do not name comes from its symbol", arguments: [
        ("BRK B 20NOV26 450.5 P", "2.00", "200", "BRK B", "450.5", OptionRight.put, 100),
        ("NVDA 18DEC26 1,200 C", "2.00", "200", "NVDA", "1200", .call, 100),
        ("AAPL1 18DEC26 20 C", "2.00", "20", "AAPL1", "20", .call, 10)
    ])
    func optionFromItsSymbol(symbol: String, price: String, proceeds: String, root: String, strike: String, right: OptionRight, shares: Int) throws {
        var row = Row.option(symbol, "2026-07-07, 13:38:05", "-1", price)
        row.proceeds = proceeds
        let contract = try #require(try ActivityStatementReader.read(StatementWriter(rows: [row]).data).trades.first).contract
        #expect(contract.symbol == root)
        #expect(contract.option?.strike == decimal(strike))
        #expect(contract.option?.right == right)
        #expect(contract.multiplier == shares)
    }

    @Test("An option on an index stays in the history, although Keel does not deal in it")
    func indexOption() throws {
        let trade = try #require(try ActivityStatementReader.read(StatementWriter(
            rows: [.option("SPXW 20NOV26 6000 P", "2026-07-07, 13:38:05", "1", "12.5")],
            options: [["SPXW 20NOV26 6000 P", "42", "SPX", "100", "2026-11-20", "P", "6000"]]
        ).data).trades.first)
        #expect(trade.contract.symbol == "SPX")
        #expect(trade.contract.names == ["SPX", "SPXW"])
        #expect(trade.contract.contract == nil)
    }

    @Test("A renamed share has all its names")
    func renamed() throws {
        let trades = try ActivityStatementReader.read(StatementWriter(
            rows: [
                Row(symbol: "OLD", time: "2026-03-02, 10:00:00", quantity: "10", price: "5"),
                Row(symbol: "NEW", time: "2026-09-02, 10:00:00", quantity: "-10", price: "6", profit: "9", code: "C"),
                .option("NEW 20NOV26 5 C", "2026-09-03, 10:00:00", "1", "1")
            ],
            stocks: [("OLD, NEW", "99")]
        ).data).trades
        #expect(trades.map(\.contract.symbol) == ["OLD", "NEW", "NEW"])
        #expect(trades.allSatisfy { $0.contract.names == ["NEW", "OLD"] })
        #expect(trades.prefix(2).allSatisfy { $0.contract.conId == 99 })
        #expect(trades[0].contract.isSame(as: trades[1].contract))
        #expect(!trades[1].contract.isSame(as: trades[2].contract))
    }

    // MARK: - Which lines count

    @Test("Fills beside their order do not count, nor do closed lots; without orders the fills do")
    func detail() throws {
        func row(_ detail: String, _ quantity: String) -> Row {
            Row(detail: detail, symbol: "NVDA", time: "2026-07-07, 13:38:05", quantity: quantity, price: "10")
        }
        func quantities(_ rows: [Row]) throws -> [Decimal] {
            let statement = try ActivityStatementReader.read(StatementWriter(rows: rows).data)
            #expect(statement.leftOut.isEmpty)
            return statement.trades.map(\.signedQuantity)
        }
        #expect(try quantities([row("Order", "30"), row("Trade", "10"), row("Trade", "20"), row("Execution", "5"), row("ClosedLot", "30")]) == [30])
        #expect(try quantities([row("Trade", "10"), row("Execution", "4"), row("Execution", "6"), row("Trade", "20")]) == [10, 20])
        #expect(try quantities([row("Execution", "4"), row("ClosedLot", "4")]) == [4])
        var option = Row.option("NVDA 20NOV26 200 C", "2026-07-07, 13:38:05", "1", "2")
        option.detail = "Trade"
        #expect(try quantities([row("Order", "30"), row("Trade", "30"), option]) == [30, 1], "options without orders are not lost")
    }

    @Test("Two that are alike stay two, with numbers")
    func alike() throws {
        let row = Row(symbol: "NVDA", time: "2026-07-07, 13:38:05", quantity: "10", price: "10.00")
        var other = row
        other.symbol = "AAPL"
        var sameNumbers = row
        sameNumbers.price = "10"
        let trades = try ActivityStatementReader.read(StatementWriter(rows: [row, other, sameNumbers]).data).trades
        #expect(trades.map(\.number) == [1, 1, 2])
        #expect(Set(trades.map(\.id)).count == 3)
    }

    @Test("A cancelled trade and its line with Ca both go; the corrected one stays")
    func cancelledAndCorrected() throws {
        func row(_ quantity: String, _ code: String, commission: String = "-1") -> Row {
            Row(symbol: "NVDA", time: "2026-07-07, 13:38:05", quantity: quantity, price: "10", commission: commission, code: code)
        }
        let pair = try ActivityStatementReader.read(StatementWriter(rows: [row("10", "O"), row("-10", "O;Ca")]).data)
        #expect(pair.trades.isEmpty)
        #expect(pair.cancelled.map(\.signedQuantity) == [10])

        let corrected = try ActivityStatementReader.read(StatementWriter(
            rows: [row("10", "O;Co", commission: "-2"), row("10", "O"), row("-10", "Ca")]
        ).data)
        #expect(corrected.trades.map(\.commission) == [-2])
        #expect(corrected.trades.map(\.number) == [1])

        let one = try ActivityStatementReader.read(StatementWriter(rows: [row("10", "O"), row("10", "O"), row("-10", "Ca")]).data)
        #expect(one.trades.count == 1)
    }

    @Test("Other kinds and other currencies are left out by number and reason")
    func leftOut() throws {
        let writer = StatementWriter(
            rows: [
                Row(symbol: "NVDA", time: "2026-07-07, 13:38:05", quantity: "10", price: "10"),
                Row(currency: "CAD", symbol: "SHOP", time: "2026-07-07, 13:38:06", quantity: "10", price: "10"),
                Row(category: "Futures", symbol: "ESZ6", time: "2026-07-07, 13:38:07", quantity: "1", price: "6000")
            ],
            extraLines: [
                "Trades,Header,DataDiscriminator,Asset Category,Currency,Symbol,Date/Time,Quantity,T. Price,,Proceeds,Comm in USD,,,MTM in USD,Code",
                "Trades,Data,Order,Forex,USD,EUR.USD,\"2026-07-07, 13:38:08\",\"1,000\",1.1,,-1100,-2,,,0.1,",
                "Trades,SubTotal,,Forex,USD,EUR.USD,,\"1,000\",,,-1100,-2,,,0.1,"
            ]
        )
        let statement = try ActivityStatementReader.read(writer.data)
        #expect(statement.trades.map(\.contract.symbol) == ["NVDA"])
        #expect(statement.leftOut == [
            LeftOutLine(line: writer.lineNumber(of: "SHOP"), reason: .otherCurrency("CAD")),
            LeftOutLine(line: writer.lineNumber(of: "ESZ6"), reason: .otherKind("Futures")),
            LeftOutLine(line: writer.lineNumber(of: "Forex,USD,EUR.USD,\"2026"), reason: .otherKind("Forex"))
        ])
    }

    @Test("Every line that cannot be read is counted, and the others stay", arguments: [
        "Trades,Data,Order,Stocks,USD,BAD,\"2026-07-07, 25:38:05\",10,10,10,-100,-1,0,0,0,O",
        "Trades,Data,Order,Stocks,USD,BAD,2026-07-07,10,10,10,-100,-1,0,0,0,O",
        "Trades,Data,Order,Stocks,USD,BAD,\"2026-07-07, 13:38:05\",ten,10,10,-100,-1,0,0,0,O",
        "Trades,Data,Order,Stocks,USD,BAD,\"2026-07-07, 13:38:05\",\"0,5\",10,10,-5,-1,0,0,0,O",
        "Trades,Data,Order,Stocks,USD,BAD,\"2026-07-07, 13:38:05\",0,10,10,-100,-1,0,0,0,O",
        "Trades,Data,Order,Stocks,USD,BAD,\"2026-07-07, 13:38:05\",10,,10,-100,-1,0,0,0,O",
        "Trades,Data,Order,Stocks,USD,BAD,\"2026-07-07, 13:38:05\",10,10,10,-100,--,0,0,0,O",
        "Trades,Data,Order,Stocks,USD,BAD,\"2026-07-07, 13:38:05\",10,10,10,-100,-1,0,?,0,O",
        "Trades,Data,Order,Stocks,USD,,\"2026-07-07, 13:38:05\",10,10,10,-100,-1,0,0,0,O",
        "Trades,Data,Order,Stocks,USD,BAD,\"2026-07-07, 13:38:05,10,10,10,-100,-1,0,0,0,O",
        "Trades,Data,Order,Stocks,USD,BAD,\"2026-07-07, 13:38:05\",1,200,10,10,-100,-1,0,0,0,O",
        "Trades,Data,Order,Stocks,USD,BAD",
        "Trades,Data,Ordre,Stocks,USD,BAD,\"2026-07-07, 13:38:05\",10,10,10,-100,-1,0,0,0,O",
        "Trades,Dat,Order,Stocks,USD,BAD,\"2026-07-07, 13:38:05\",10,10,10,-100,-1,0,0,0,O",
        "Trdes,Data,Order,Stocks,USD,BAD,\"2026-07-07, 13:38:05\",10,10,10,-100,-1,0,0,0,O",
        "Trades,Data,Order,Equity and Index Options,USD,BAD 35NOV26 200 C,\"2026-07-07, 13:38:05\",1,1,1,-100,-1,0,0,0,O"
    ])
    func unreadable(line: String) throws {
        var writer = StatementWriter(rows: [
            Row(symbol: "NVDA", time: "2026-07-07, 13:38:05", quantity: "10", price: "10"),
            .option("NVDA 20NOV26 200 C", "2026-07-08, 13:38:05", "1", "2")
        ])
        writer.extraLines = [line, writer.tradeLine(Row(symbol: "AAPL", time: "2026-07-09, 13:38:05", quantity: "10", price: "10"))]
        let statement = try ActivityStatementReader.read(writer.data)
        #expect(statement.trades.map(\.contract.symbol) == ["NVDA", "NVDA", "AAPL"])
        #expect(statement.leftOut == [LeftOutLine(line: writer.lineNumber(of: line), reason: .unreadable)])
    }

    @Test("The open positions are no trades that could not be read", arguments: [StatementWriter.Language.english, .chinese])
    func openPositions(language: StatementWriter.Language) throws {
        let row = Row(symbol: "NVDA", time: "2026-07-07, 13:38:05", quantity: "10", price: "10")
        // In Chinese only the table of the trades shows which kind of statement it is: see `unknownWords`.
        for rows in language == .english ? [[row], []] : [[row]] {
            let writer = StatementWriter(language: language, rows: rows)
            #expect(writer.openPositions.contains { $0.contains(",Data,Summary,") } && writer.text.contains("ZZHELD"))
            let statement = try ActivityStatementReader.read(writer.data)
            #expect(statement.trades.map(\.contract.symbol) == rows.map(\.symbol))
            #expect(statement.leftOut.isEmpty)
        }
    }

    @Test("Bytes that are no text cost their own line only")
    func badBytes() throws {
        let writer = StatementWriter(rows: [
            Row(symbol: "NVDA", time: "2026-07-07, 13:38:05", quantity: "10", price: "10"),
            Row(symbol: "AAPL", time: "2026-07-09, 13:38:05", quantity: "10", price: "10")
        ])
        var data = writer.data
        let place = try #require(data.range(of: Data("2026-07-07".utf8)))
        data[place.lowerBound] = 0xFF
        let statement = try ActivityStatementReader.read(data)
        #expect(statement.trades.map(\.contract.symbol) == ["AAPL"])
        #expect(statement.leftOut.map(\.reason) == [.unreadable])
    }

    // MARK: - The form of the file

    @Test("LF or CRLF, with a byte order mark or without", arguments: ["\n", "\r\n"], [true, false])
    func forms(lineEnd: String, hasMark: Bool) throws {
        var writer = StatementWriter(rows: [
            Row(symbol: "NVDA", time: "2026-07-07, 13:38:05", quantity: "1,000", price: "10"),
            Row(currency: "EUR", symbol: "SAP", time: "2026-07-07, 13:38:06", quantity: "10", price: "10")
        ])
        writer.lineEnd = lineEnd
        writer.hasByteOrderMark = hasMark
        let statement = try ActivityStatementReader.read(writer.data)
        #expect(statement.trades.map(\.quantity) == [1_000])
        #expect(statement.leftOut.map(\.line) == [writer.lineNumber(of: "SAP")])
        #expect(statement.trades.first?.codes == ["O"], "no part of the line end stays in the last field")
    }

    @Test("A Chinese statement says the same")
    func chinese() throws {
        let rows = [
            Row(symbol: "NVDA", time: "2025-12-02, 13:38:05", quantity: "1,200", price: "10", code: "O;P"),
            Row(symbol: "NVDA", time: "2025-12-03, 13:38:05", quantity: "-0.5", price: "12", profit: "1", code: "C"),
            Row(category: "Forex", symbol: "EUR.USD", time: "2025-12-03, 13:38:05", quantity: "1", price: "1"),
            .option("NVDA 20NOV26 200 C", "2025-12-04, 13:38:05", "1", "2", code: "O")
        ]
        let options = [["NVDA 20NOV26 200 C", "777", "NVDA", "100", "2026-11-20", "C", "200"]]
        let english = try ActivityStatementReader.read(StatementWriter(
            period: "December 2, 2025 - November 1, 2026", rows: rows, options: options
        ).data)
        // December 2, 2025 - November 1, 2026
        let chinese = try ActivityStatementReader.read(StatementWriter(
            language: .chinese, period: "\u{5341}\u{4e8c}\u{6708} 2, 2025 - \u{5341}\u{4e00}\u{6708} 1, 2026", rows: rows, options: options
        ).data)
        #expect(chinese.account == english.account)
        #expect(chinese.period == english.period)
        #expect(chinese.period.lowerBound == TradeDate(year: 2025, month: 12, day: 2))
        #expect(chinese.generatedAt == english.generatedAt)
        #expect(chinese.trades == english.trades)
        #expect(chinese.trades.count == 3)
        #expect(chinese.leftOut == [LeftOutLine(line: english.leftOut[0].line, reason: .otherKind("\u{5916}\u{6c47}"))])
    }

    @Test("A period of one day, and one without trades")
    func emptyPeriod() throws {
        let statement = try ActivityStatementReader.read(StatementWriter(period: "December 22, 2026").data)
        let day = TradeDate(year: 2026, month: 12, day: 22)
        #expect(statement.period == day...day)
        #expect(statement.trades.isEmpty && statement.leftOut.isEmpty)
    }

    @Test("A statement does not say the name of the person")
    func noName() throws {
        let statement = try ActivityStatementReader.read(StatementWriter().data)
        #expect(!String(describing: statement).contains("Somebody"))
    }

    // MARK: - Files that are refused

    @Test("The export of the page Transactions is named")
    func transactionsExport() {
        #expect(refusal(Data("""
            Statement,Header,Field Name,Field Value
            Statement,Data,Title,Transaction History
            Statement,Data,Period,"January 1, 2026 - December 22, 2026"
            Transaction History,Header,Date,Account,Description,Transaction Type,Symbol,Quantity,Price,Gross Amount ,Commission,Net Amount
            Transaction History,Data,2026-07-07,DU***0000,NVIDIA,Buy,NVDA,10,10,-100,-1,-101
            """.utf8)) == .transactionsExport)
    }

    @Test("Other reports, and files that are none")
    func otherFiles() {
        #expect(refusal(StatementWriter(title: "Realized Summary")) == .otherStatement(title: "Realized Summary"))
        #expect(refusal(Data()) == .noStatement)
        #expect(refusal(Data("Date,Symbol,Quantity\n2026-07-07,NVDA,10\n".utf8)) == .noStatement)
        #expect(refusal(Data([0x25, 0x50, 0x44, 0x46, 0x2D, 0x0A, 0xFF, 0x00])) == .noStatement)
    }

    @Test("Another base currency and several accounts")
    func otherAccounts() {
        #expect(refusal(StatementWriter(baseCurrency: "EUR")) == .otherBaseCurrency("EUR"))
        #expect(refusal(StatementWriter(account: "DU0000000, DU0000001")) == .severalAccounts(["DU0000000", "DU0000001"]))
        #expect(refusal(StatementWriter(
            extraLines: ["Account Information,Data,Account,DU0000002"]
        )) == .severalAccounts(["DU0000000", "DU0000002"]))
        #expect(refusal(StatementWriter(account: "DU0000000 (MINE2)")) == nil, "a name of the person's own is no second account")
    }

    @Test("Tables with unknown words are named, not guessed")
    func unknownWords() {
        let row = Row(symbol: "NVDA", time: "2026-07-07, 13:38:05", quantity: "10", price: "10")
        let writer = StatementWriter(rows: [row])
        func changed(_ word: String, to other: String) -> Data { Data(writer.text.replacingOccurrences(of: word, with: other).utf8) }
        #expect(refusal(changed("T. Price", to: "Preis")) == .unknownTable(name: "Trades"))
        #expect(refusal(changed("DataDiscriminator", to: "Art")) == .unknownTable(name: "Trades"))
        #expect(refusal(changed("Asset Category", to: "Klasse")) == .unknownTable(name: "Trades"))
        #expect(refusal(changed("January", to: "Januar")) == .unknownTable(name: "Statement"))
        #expect(refusal(changed("Base Currency", to: "W")) == .unknownTable(name: "Account Information"))
        // Without a table of trades nothing shows which kind of statement it is.
        var empty = StatementWriter(language: .chinese)
        empty.period = "\u{5341}\u{4e8c}\u{6708} 2, 2025"
        #expect(refusal(empty) == .unknownTable(name: empty.word("Statement")))
    }

    @Test("Numbers as IBKR writes them", arguments: [
        ("1,200", "1200"), ("-1,234,567.89", "-1234567.89"), ("0.0371", "0.0371"), (".5", "0.5"), ("-0", "0"), ("7", "7")
    ])
    func numbers(text: String, value: String) { #expect(StatementValues.number(text) == Decimal(string: value)) }

    @Test("What is no number", arguments: ["", "-", "1,20", "1200,300", ",100", "1.2.3", "1,200,", "--", "1 200", "(5)", "+5", "1.200,5"])
    func noNumbers(text: String) { #expect(StatementValues.number(text) == nil) }
}
