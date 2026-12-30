import Foundation

/// Writes invented activity statements in the form that `docs/dev/STATEMENT-CSV.md` describes. No real one is in the tests.
public struct StatementWriter {
    public enum Language: Sendable { case english, chinese }

    public struct Row: Sendable {
        public var detail = "Order"
        public var category = "Stocks"
        public var currency = "USD"
        public var symbol: String
        public var time: String
        public var quantity: String
        public var price: String
        /// Worked out from quantity and price when it is not given.
        public var proceeds: String?
        public var commission = "-1"
        public var profit = "0"
        public var code = "O"

        public init(
            detail: String = "Order", category: String = "Stocks", currency: String = "USD", symbol: String, time: String, quantity: String,
            price: String, proceeds: String? = nil, commission: String = "-1", profit: String = "0", code: String = "O"
        ) {
            (self.detail, self.category, self.currency, self.symbol, self.time) = (detail, category, currency, symbol, time)
            (self.quantity, self.price, self.proceeds) = (quantity, price, proceeds)
            (self.commission, self.profit, self.code) = (commission, profit, code)
        }

        public static func option(
            _ symbol: String, _ time: String, _ quantity: String, _ price: String, commission: String = "-0.65", profit: String = "0",
            code: String = "O"
        ) -> Row {
            Row(
                category: "Equity and Index Options", symbol: symbol, time: time, quantity: quantity, price: price,
                commission: commission, profit: profit, code: code
            )
        }
    }

    public var language = Language.english
    public var title = "Activity Statement"
    public var account = "DU0000000"
    public var baseCurrency = "USD"
    public var period = "January 1, 2026 - December 22, 2026"
    public var generated: String? = "2026-12-23, 01:25:23 EST"
    public var rows: [Row] = []
    /// Symbol and Conid of the shares.
    public var stocks: [(symbol: String, conId: String)] = [("NVDA", "4815747"), ("AAPL", "265598")]
    /// Optional `Security ID` (e.g. ISIN) keyed by stock `symbol`, written into `Financial Instrument Information`.
    public var securityIds: [String: String] = [:]
    /// Symbol, Conid, Underlying, Multiplier, Expiry, Type, Strike.
    public var options: [[String]] = []
    /// Whole lines behind the trades.
    public var extraLines: [String] = []
    public var lineEnd = "\n"
    public var hasByteOrderMark = true

    public init(
        language: Language = .english, title: String = "Activity Statement", account: String = "DU0000000", baseCurrency: String = "USD",
        period: String = "January 1, 2026 - December 22, 2026", generated: String? = "2026-12-23, 01:25:23 EST", rows: [Row] = [],
        stocks: [(symbol: String, conId: String)] = [("NVDA", "4815747"), ("AAPL", "265598")],
        securityIds: [String: String] = [:],
        options: [[String]] = [],
        extraLines: [String] = [], lineEnd: String = "\n", hasByteOrderMark: Bool = true
    ) {
        (self.language, self.title, self.account, self.baseCurrency) = (language, title, account, baseCurrency)
        (self.period, self.generated, self.rows) = (period, generated, rows)
        (self.stocks, self.securityIds, self.options, self.extraLines) = (stocks, securityIds, options, extraLines)
        (self.lineEnd, self.hasByteOrderMark) = (lineEnd, hasByteOrderMark)
    }

    private static let chinese = [
        "Account Information": "\u{8d26}\u{6237}\u{4fe1}\u{606f}",
        "Trades": "\u{4ea4}\u{6613}",
        "Open Positions": "\u{672a}\u{5e73}\u{4ed3}\u{5934}\u{5bf8}",
        "Financial Instrument Information": "\u{91d1}\u{878d}\u{4ea7}\u{54c1}\u{4fe1}\u{606f}",
        "Period": "\u{671f}\u{95f4}",
        "Account": "\u{8d26}\u{6237}",
        "Base Currency": "\u{57fa}\u{7840}\u{8d27}\u{5e01}",
        "Asset Category": "\u{8d44}\u{4ea7}\u{5206}\u{7c7b}",
        "Currency": "\u{8d27}\u{5e01}",
        "Symbol": "\u{4ee3}\u{7801}",
        "Code": "\u{4ee3}\u{7801}",
        "Date/Time": "\u{65e5}\u{671f}/\u{65f6}\u{95f4}",
        "Quantity": "\u{6570}\u{91cf}",
        "T. Price": "\u{4ea4}\u{6613}\u{4ef7}\u{683c}",
        "Proceeds": "\u{6536}\u{76ca}",
        "Comm/Fee": "\u{4f63}\u{91d1}/\u{7a0e}",
        "Basis": "\u{57fa}\u{7840}",
        "Realized P/L": "\u{5df2}\u{5b9e}\u{73b0}\u{7684}\u{635f}\u{76ca}",
        "Stocks": "\u{80a1}\u{7968}",
        "Equity and Index Options": "\u{80a1}\u{7968}\u{548c}\u{6307}\u{6570}\u{671f}\u{6743}",
        "Forex": "\u{5916}\u{6c47}",
        "Total": "\u{603b}\u{6570}",
        "Title": "\u{6807}\u{9898}",
        "Statement": "\u{62a5}\u{8868}",
        "Activity Statement": "\u{6d3b}\u{52a8}\u{62a5}\u{8868}",
        "WhenGenerated": "\u{751f}\u{6210}\u{65f6}\u{95f4}"
    ]

    public func word(_ english: String) -> String { language == .chinese ? Self.chinese[english] ?? english : english }

    public static func line(_ fields: [String]) -> String {
        fields.map { $0.contains(",") || $0.contains("\"") ? "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : $0 }
            .joined(separator: ",")
    }

    public static func number(_ text: String) -> Decimal {
        Decimal(string: text.replacingOccurrences(of: ",", with: ""), locale: Locale(identifier: "en_US_POSIX")) ?? 0
    }

    public var tradeColumns: [String] {
        ["DataDiscriminator"] + ["Asset Category", "Currency", "Symbol", "Date/Time", "Quantity", "T. Price"].map(word)
            + ["C. Price"] + ["Proceeds", "Comm/Fee", "Basis", "Realized P/L"].map(word) + ["MTM P/L", word("Code")]
    }

    public func tradeLine(_ row: Row) -> String {
        let shares: Decimal = row.category == "Equity and Index Options" ? 100 : 1
        let proceeds = row.proceeds ?? "\(-Self.number(row.quantity) * Self.number(row.price) * shares)"
        return Self.line([
            word("Trades"), "Data", row.detail, word(row.category), row.currency, row.symbol, row.time, row.quantity, row.price, row.price,
            proceeds, row.commission, "0", row.profit, "0", row.code
        ])
    }

    /// Every real statement has this table. Like the trades it has a `DataDiscriminator`, and its lines are no trades.
    public var openPositions: [String] {
        let table = word("Open Positions"), stocks = word("Stocks")
        return [
            Self.line(
                [table, "Header", "DataDiscriminator"] + ["Asset Category", "Currency", "Symbol", "Quantity"].map(word)
                    + ["Mult", "Cost Price", "Cost Basis", "Close Price", "Value", "Unrealized P/L", word("Code")]
            ),
            Self.line([table, "Data", "Summary", stocks, "USD", "ZZHELD", "10", "1", "100", "1,000", "110", "1,100", "100", ""]),
            Self.line([table, "Data", "Lot", stocks, "USD", "ZZHELD", "10", "1", "100", "1,000", "110", "1,100", "100", "LT"]),
            Self.line([table, "Total", "", stocks, "USD", "", "", "", "", "1,000", "", "1,100", "100", ""])
        ]
    }

    public var text: String {
        func about(_ name: String, _ value: String) -> String { Self.line([word("Statement"), "Data", word(name), value]) }
        func account(_ name: String, _ value: String) -> String {
            Self.line([word("Account Information"), "Data", word(name), value])
        }
        var lines = [
            Self.line([word("Statement"), "Header", "Field Name", "Field Value"]),
            about("BrokerName", "Interactive Brokers"), about("Title", word(title)), about("Period", period)
        ]
        if let generated { lines.append(about("WhenGenerated", generated)) }
        lines += [
            Self.line([word("Account Information"), "Header", "Field Name", "Field Value"]),
            account("Name", "Somebody Invented"), account("Account", self.account), account("Account Type", "Individual"),
            account("Base Currency", baseCurrency),
            "Net Asset Value,Header,Asset Class,Prior Total,Current Long,Current Short,Current Total,Change",
            "Net Asset Value,Data,Cash,\"10,000\",\"9,000\",0,\"9,000\",\"-1,000\""
        ] + openPositions
        for category in ["Stocks", "Equity and Index Options"] {
            let own = rows.filter { ($0.category == "Equity and Index Options") == (category == "Equity and Index Options") }
            guard !own.isEmpty else { continue }
            lines.append(Self.line([word("Trades"), "Header"] + tradeColumns))
            lines += own.map(tradeLine)
            lines.append(Self.line([word("Trades"), "SubTotal", "", word(category), "USD", "", "", "1", "", "", "1", "1", "1", "1", "1", ""]))
            lines.append(Self.line([word("Trades"), "Total", "", word(category), "USD", "", "", "", "", "", "1", "1", "1", "1", "1", ""]))
        }
        lines += extraLines
        let instruments = word("Financial Instrument Information")
        lines.append(Self.line([
            instruments, "Header", word("Asset Category"), word("Symbol"), "Description", "Conid", "Security ID", "Underlying",
            "Listing Exch", "Multiplier", "Type", "Code"
        ]))
        lines += stocks.map {
            Self.line([instruments, "Data", word("Stocks"), $0.symbol, "SOMETHING, INC", $0.conId, securityIds[$0.symbol] ?? "", "", "NASDAQ", "1", "COMMON", ""])
        }
        if !options.isEmpty {
            lines.append(Self.line([
                instruments, "Header", word("Asset Category"), word("Symbol"), "Description", "Conid", "Underlying", "Listing Exch",
                "Multiplier", "Expiry", "Delivery Month", "Type", "Strike", "Code"
            ]))
            lines += options.map {
                Self.line([
                    instruments, "Data", word("Equity and Index Options"), $0[0], $0[0], $0[1], $0[2], "CBOE", $0[3], $0[4], "2026-11", $0[5], $0[6], ""
                ])
            }
        }
        lines += ["Codes,Header,Code,Meaning", "Codes,Data,O,Opening Trade"]
        return lines.joined(separator: lineEnd) + lineEnd
    }

    public var data: Data { (hasByteOrderMark ? Data([0xEF, 0xBB, 0xBF]) : Data()) + Data(text.utf8) }

    /// The number of the first line that holds `part`.
    public func lineNumber(of part: String) -> Int {
        (text.components(separatedBy: lineEnd).firstIndex { $0.contains(part) } ?? -1) + 1
    }
}
