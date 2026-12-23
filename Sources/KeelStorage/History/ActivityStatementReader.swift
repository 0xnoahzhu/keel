import Foundation
import KeelDomain

/// Reads the activity statement of IBKR that was downloaded as CSV (`docs/dev/STATEMENT-CSV.md`), in English or Chinese.
///
/// Tables and columns are found by their names. What it does not know it names: a line that cannot be read is counted with its
/// number, and a table without the known words refuses the file. Nothing is guessed from where it stands.
public enum ActivityStatementReader {
    public static func read(_ file: Data) throws(ActivityStatementError) -> ActivityStatement {
        var reading = Reading()
        for line in StatementLines(file) { reading.take(line) }
        return try reading.statement()
    }
}

/// The words of a statement: English first, then Chinese (second hand, see `docs/dev/STATEMENT-CSV.md`).
private enum Words {
    static let statement = "Statement"
    static let activityStatement = "Activity Statement"
    static let transactions = "Transaction History"

    // Account Information
    static let accountInformation = ["Account Information", "\u{8d26}\u{6237}\u{4fe1}\u{606f}", "\u{5e10}\u{6237}\u{4fe1}\u{606f}"]
    // Trades
    static let trades = ["Trades", "\u{4ea4}\u{6613}", "\u{6210}\u{4ea4}"]
    // Financial Instrument Information
    static let instruments = ["Financial Instrument Information", "\u{91d1}\u{878d}\u{4ea7}\u{54c1}\u{4fe1}\u{606f}"]

    /// The one number of the net asset value that Keel reads. The Chinese words of it are not known (`docs/dev/STATEMENT-CSV.md`).
    static let netAssetValue = "Net Asset Value"
    static let rateOfReturn = "Time Weighted Rate of Return"

    // Period, Account, Base Currency
    static let period = ["Period", "\u{671f}\u{95f4}"]
    static let account = ["Account", "\u{8d26}\u{6237}"]
    static let accountsIncluded = "Accounts Included"
    static let baseCurrency = ["Base Currency", "\u{57fa}\u{7840}\u{8d27}\u{5e01}"]
    static let generated = "WhenGenerated"

    // The columns of the trades
    static let discriminator = "DataDiscriminator"
    static let category = ["Asset Category", "\u{8d44}\u{4ea7}\u{5206}\u{7c7b}"]
    static let currency = ["Currency", "\u{8d27}\u{5e01}"]
    /// In Chinese the last column, Code, has the same name.
    static let symbol = ["Symbol", "\u{4ee3}\u{7801}"]
    static let code = ["Code", "\u{4ee3}\u{7801}"]
    static let time = ["Date/Time", "\u{65e5}\u{671f}/\u{65f6}\u{95f4}"]
    static let quantity = ["Quantity", "\u{6570}\u{91cf}"]
    static let price = ["T. Price", "\u{4ea4}\u{6613}\u{4ef7}\u{683c}"]
    static let proceeds = ["Proceeds", "\u{6536}\u{76ca}"]
    static let commission = ["Comm/Fee", "\u{4f63}\u{91d1}/\u{7a0e}"]
    static let profit = [
        "Realized P/L", "\u{5df2}\u{5b9e}\u{73b0}\u{7684}\u{635f}\u{76ca}", "\u{5df2}\u{5b9e}\u{73b0}\u{76c8}\u{4e8f}"
    ]

    // Stocks; Equity and Index Options
    static let stocks = ["Stocks", "\u{80a1}\u{7968}"]
    static let options = [
        "Equity and Index Options", "\u{80a1}\u{7968}\u{548c}\u{6307}\u{6570}\u{671f}\u{6743}", "\u{671f}\u{6743}"
    ]

    static let months = [
        "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"
    ]
    /// One to twelve, each with the sign for month behind it.
    static let chineseMonths = [
        "\u{4e00}", "\u{4e8c}", "\u{4e09}", "\u{56db}", "\u{4e94}", "\u{516d}", "\u{4e03}", "\u{516b}", "\u{4e5d}", "\u{5341}",
        "\u{5341}\u{4e00}", "\u{5341}\u{4e8c}"
    ].map { $0 + "\u{6708}" }

    /// As they stand in the symbol of an option.
    static let shortMonths = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
}

/// Which lines of the trades count: single fills only where no order stands.
private enum Detail: String, CaseIterable {
    case order = "Order"
    case trade = "Trade"
    case execution = "Execution"

    static let closedLot = "ClosedLot"
    static func isTrade(_ word: String) -> Bool { word == closedLot || Self(rawValue: word) != nil }
    var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

private enum Category: Hashable {
    case stock
    case option
    case other(String)

    init(_ name: String) {
        self = Words.stocks.contains(name) ? .stock : Words.options.contains(name) ? .option : .other(name)
    }
}

/// Where the columns of a table of trades stand.
private struct TradeColumns {
    let count: Int
    let discriminator: Int
    let category: Int?
    let account: Int?
    /// `nil` when one of the names is not known: the table of the currencies, or a language that Keel does not know.
    let values: Values?

    struct Values {
        let currency, symbol, time, quantity, price, proceeds, commission, profit, code: Int
    }

    init?(_ names: [String]) {
        func place(_ words: [String]) -> Int? { names.firstIndex { words.contains($0) } }
        guard let discriminator = names.firstIndex(of: Words.discriminator) else { return nil }
        count = names.count
        self.discriminator = discriminator
        category = place(Words.category)
        account = place(Words.account)
        guard let currency = place(Words.currency), let symbol = place(Words.symbol), let time = place(Words.time),
              let quantity = place(Words.quantity), let price = place(Words.price), let proceeds = place(Words.proceeds),
              let commission = place(Words.commission), let profit = place(Words.profit),
              let code = names.lastIndex(where: { Words.code.contains($0) }), code != symbol else {
            values = nil
            return
        }
        values = Values(
            currency: currency, symbol: symbol, time: time, quantity: quantity, price: price, proceeds: proceeds,
            commission: commission, profit: profit, code: code
        )
    }
}

private struct TradeLine {
    let number: Int
    let fields: [String]
    let isWhole: Bool
    let columns: TradeColumns?
    let table: String

    func field(_ place: Int?) -> String? {
        guard let place, place < fields.count else { return nil }
        return fields[place]
    }
}

/// What the table of the instruments says about one of them.
private struct Instrument {
    var names: [String]
    var conId: Int?
    var underlying: String?
    var expiry: TradeDate?
    var strike: Decimal?
    var right: OptionRight?
    var multiplier: Int?
}

private struct Reading {
    private var firstSection: String?
    private var hasTables = false
    private var isTransactionsExport = false
    private var headers: [String: [String]] = [:]
    /// The names and values of the first table, `Statement`.
    private var about: [(name: String, value: String)] = []
    private var accountInformation: [(name: String, value: String)] = []
    private var tradeColumns: [String: TradeColumns] = [:]
    private var tradeLines: [TradeLine] = []
    /// Lines that look like trades and stand in no table.
    private var lostLines: [Int] = []
    private var stocks: [String: Instrument] = [:]
    private var options: [String: Instrument] = [:]
    private var rateOfReturn: Decimal?

    // MARK: - Line by line

    mutating func take(_ line: StatementLines.Line) {
        guard let section = line.fields.first, line.fields.count > 1 else {
            if let only = line.fields.first, Words.trades.contains(only) || tradeLines.contains(where: { $0.table == only }) { lostLines.append(line.number) }
            return
        }
        let kind = line.fields[1]
        let values = Array(line.fields.dropFirst(2))
        if kind == "Header" || kind == "Data" {
            hasTables = true
            if firstSection == nil { firstSection = section }
        }
        if section == Words.transactions { isTransactionsExport = true }

        switch kind {
        case "Header":
            headers[section] = values
            if values.contains(Words.discriminator) || Words.trades.contains(section) {
                tradeColumns[section] = TradeColumns(values)
            }
        case "Data":
            if section == Words.statement || section == firstSection {
                if values.count > 1 { about.append((values[0], values[1])) }
            } else if Words.accountInformation.contains(section) {
                if values.count > 1 { accountInformation.append((values[0], values[1])) }
            } else if Words.trades.contains(section) || isTrade(values, in: section) {
                tradeLines.append(TradeLine(
                    number: line.number, fields: values, isWhole: line.isWhole, columns: tradeColumns[section], table: section
                ))
            } else if Words.instruments.contains(section) {
                if line.isWhole, let names = headers[section] { takeInstrument(names, values) }
            } else if section == Words.netAssetValue {
                // A table of its own under the same name: one column, one line, `12.34%`.
                if line.isWhole, let place = headers[section]?.firstIndex(of: Words.rateOfReturn), place < values.count, values[place].hasSuffix("%") {
                    rateOfReturn = StatementValues.number(String(values[place].dropLast()))
                }
            } else if headers[section] == nil, let first = values.first, Detail(rawValue: first) != nil {
                lostLines.append(line.number)
            }
        default:
            // Sums and notes are passed over. A trade whose kind of line was damaged is none of them.
            if let first = values.first, Detail(rawValue: first) != nil { lostLines.append(line.number) }
        }
    }

    /// Under a name that Keel does not know, the lines say whether a table holds trades. The open positions have a `DataDiscriminator`
    /// as well (`Summary`, `Lot`), and they are none.
    private func isTrade(_ values: [String], in section: String) -> Bool {
        guard let place = tradeColumns[section]?.discriminator, place < values.count else { return false }
        return Detail.isTrade(values[place])
    }

    /// `tradeColumns` alone does not say so: the header of the open positions stands there too.
    private var hasTradeTable: Bool { !tradeLines.isEmpty || tradeColumns.keys.contains(where: Words.trades.contains) }

    private mutating func takeInstrument(_ columns: [String], _ values: [String]) {
        guard columns.count == values.count else { return }
        func value(_ words: [String]) -> String? {
            columns.firstIndex { words.contains($0) }.map { values[$0] }.flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let category = value(Words.category).map(Category.init), let symbol = value(Words.symbol) else { return }
        let names = StatementValues.names(symbol)
        var instrument = Instrument(names: names, conId: value(["Conid"]).flatMap { Int($0) })
        switch category {
        case .stock:
            for name in names {
                // One name of two instruments: its number is not known.
                if let known = stocks[name], known.conId != instrument.conId {
                    stocks[name] = Instrument(names: known.names + names, conId: nil)
                } else {
                    stocks[name] = instrument
                }
            }
        case .option:
            instrument.underlying = value(["Underlying"])
            instrument.expiry = value(["Expiry"]).flatMap(StatementValues.day)
            instrument.strike = value(["Strike"]).flatMap(StatementValues.number)
            instrument.right = value(["Type"]).flatMap { OptionRight(parsing: $0) }
            instrument.multiplier = value(["Multiplier"]).flatMap(StatementValues.number)
                .map { NSDecimalNumber(decimal: $0).intValue }.flatMap { $0 > 0 ? $0 : nil }
            for name in names { options[name] = instrument }
        case .other:
            break
        }
    }

    // MARK: - The whole

    func statement() throws(ActivityStatementError) -> ActivityStatement {
        guard hasTables, let firstSection else { throw .noStatement }
        func value(_ words: [String], in rows: [(name: String, value: String)]) -> String? {
            rows.first { words.contains($0.name) && !$0.value.isEmpty }?.value
        }
        let title = value(["Title"], in: about)
        let isInKnownWords = title == Words.activityStatement
        guard !isTransactionsExport, title != Words.transactions else { throw .transactionsExport }
        if let title, !isInKnownWords, title.allSatisfy(\.isASCII) { throw .otherStatement(title: title) }

        let period = value(Words.period, in: about)
        let accounts = try accounts()
        if !isInKnownWords, !hasTradeTable {
            // Without the English title only the table of the trades shows that it is this kind of statement.
            guard title != nil || period != nil || !accounts.isEmpty else { throw .noStatement }
            throw .unknownTable(name: title ?? firstSection)
        }
        guard let period = period.flatMap(StatementValues.period) else { throw .unknownTable(name: firstSection) }
        guard let account = accounts.first, let currency = value(Words.baseCurrency, in: accountInformation) else {
            throw .unknownTable(name: Words.accountInformation[0])
        }
        guard currency == "USD" else { throw .otherBaseCurrency(currency) }

        let generatedAt = value([Words.generated], in: about).flatMap(StatementValues.moment)
            ?? about.lazy.compactMap { StatementValues.moment($0.value) }.first
        let found = try trades(of: account)
        return ActivityStatement(
            account: account,
            period: period,
            generatedAt: generatedAt,
            trades: found.trades,
            cancelled: found.cancelled,
            leftOut: (found.leftOut + lostLines.map { LeftOutLine(line: $0, reason: .unreadable) }).sorted { $0.line < $1.line },
            rateOfReturn: rateOfReturn
        )
    }

    private func accounts() throws(ActivityStatementError) -> [AccountNumber] {
        var found: [AccountNumber] = []
        func add(_ text: String) {
            // Behind the number a name of the person's own can stand in brackets.
            for part in text.prefix(while: { $0 != "(" }).split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace }) {
                guard part.contains(where: \.isNumber), let account = try? AccountNumber(String(part)),
                      !found.contains(account) else { continue }
                found.append(account)
            }
        }
        for row in accountInformation where Words.account.contains(row.name) || row.name == Words.accountsIncluded { add(row.value) }
        for line in tradeLines { if let account = line.field(line.columns?.account) { add(account) } }
        guard found.count < 2 else { throw .severalAccounts(found) }
        return found
    }

    // MARK: - Trades

    private func trades(of account: AccountNumber) throws(ActivityStatementError)
        -> (trades: [RecordedTrade], cancelled: [RecordedTrade], leftOut: [LeftOutLine]) {
        // The finest detail that is needed, for each kind: a statement can hold the orders of one and only the fills of another.
        var ranks: [Category: Int] = [:]
        for line in tradeLines {
            guard let detail = line.field(line.columns?.discriminator).flatMap(Detail.init(rawValue:)),
                  let category = line.field(line.columns?.category).map(Category.init) else { continue }
            ranks[category] = min(ranks[category] ?? .max, detail.rank)
        }

        var trades: [RecordedTrade] = []
        var cancelled: [RecordedTrade] = []
        var leftOut: [LeftOutLine] = []
        for line in tradeLines {
            // Data above the first line with names, although the table has one: that line was damaged.
            guard let columns = line.columns else {
                guard tradeColumns[line.table] != nil else { throw .unknownTable(name: line.table) }
                leftOut.append(LeftOutLine(line: line.number, reason: .unreadable))
                continue
            }
            guard let place = columns.category else { throw .unknownTable(name: line.table) }
            guard let name = line.field(place), !name.isEmpty else {
                leftOut.append(LeftOutLine(line: line.number, reason: .unreadable))
                continue
            }
            let category = Category(name)
            switch line.field(columns.discriminator).flatMap(Detail.init(rawValue:)) {
            case let detail? where detail.rank != ranks[category]: continue
            case nil where line.field(columns.discriminator) == Detail.closedLot: continue
            case nil:
                leftOut.append(LeftOutLine(line: line.number, reason: .unreadable))
                continue
            case _?: break
            }
            if case .other(let name) = category {
                leftOut.append(LeftOutLine(line: line.number, reason: .otherKind(name)))
                continue
            }
            guard let places = columns.values else { throw .unknownTable(name: line.table) }
            guard line.isWhole, line.fields.count == columns.count else {
                leftOut.append(LeftOutLine(line: line.number, reason: .unreadable))
                continue
            }
            let currency = line.fields[places.currency]
            guard currency == "USD" else {
                leftOut.append(LeftOutLine(line: line.number, reason: currency.isEmpty ? .unreadable : .otherCurrency(currency)))
                continue
            }
            guard let trade = trade(line.fields, places, category: category, account: account) else {
                leftOut.append(LeftOutLine(line: line.number, reason: .unreadable))
                continue
            }
            if trade.codes.contains("Ca") {
                cancelled.append(trade.takenBack)
            } else {
                trades.append(trade)
            }
        }
        return (Self.settled(trades, without: cancelled), cancelled, leftOut)
    }

    /// Takes out what was cancelled and numbers those that are alike.
    private static func settled(_ trades: [RecordedTrade], without cancelled: [RecordedTrade]) -> [RecordedTrade] {
        struct Key: Hashable {
            let time: Date
            let quantity, price: Decimal
            init(_ trade: RecordedTrade) { (time, quantity, price) = (trade.time, trade.signedQuantity, trade.price) }
        }
        var places: [Key: [Int]] = [:]
        for (place, trade) in trades.enumerated() { places[Key(trade), default: []].append(place) }
        var isOut = Set<Int>()
        for trade in cancelled {
            let alike = (places[Key(trade)] ?? []).filter { !isOut.contains($0) && trades[$0].isSame(as: trade) }
            // `Co` is the corrected trade that took the place of the cancelled one.
            if let place = alike.first(where: { !trades[$0].codes.contains("Co") }) { isOut.insert(place) }
        }
        return trades.indices.filter { !isOut.contains($0) }.map { place in
            let alike = (places[Key(trades[place])] ?? []).filter { $0 < place && !isOut.contains($0) && trades[$0].isSame(as: trades[place]) }
            return alike.isEmpty ? trades[place] : trades[place].numbered(alike.count + 1)
        }
    }

    private func trade(_ fields: [String], _ places: TradeColumns.Values, category: Category, account: AccountNumber) -> RecordedTrade? {
        guard let wall = StatementValues.wallTime(fields[places.time]),
              let quantity = StatementValues.number(fields[places.quantity]), quantity != 0,
              let price = StatementValues.number(fields[places.price]), price >= 0,
              let amount = StatementValues.number(fields[places.proceeds]) else { return nil }
        // An empty field says that there is none; one that holds something else is not read as 0.
        let commission = fields[places.commission].isEmpty ? 0 : StatementValues.number(fields[places.commission])
        let profit = fields[places.profit].isEmpty ? 0 : StatementValues.number(fields[places.profit])
        guard let commission, let profit else { return nil }
        let symbol = fields[places.symbol]
        let contract = category == .stock
            ? stock(symbol)
            : option(symbol, sharesByAmount: price > 0 ? abs(amount / quantity / price) : nil)
        guard let contract else { return nil }
        let codes = fields[places.code].split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return RecordedTrade(
            account: account,
            contract: contract,
            time: wall.toDate(),
            tradeDate: SessionSchedule.usEquities.tradeDate(wallTime: wall),
            signedQuantity: quantity,
            price: price,
            amount: amount,
            commission: commission,
            realizedProfit: codes.contains("C") || profit != 0 ? profit : nil,
            codes: codes
        )
    }

    private func stock(_ text: String) -> RecordedContract? {
        let names = StatementValues.names(text)
        guard let symbol = names.last else { return nil }
        let known = names.lazy.compactMap { stocks[$0] }.first
        return RecordedContract(symbol: symbol, names: names + (known?.names ?? []), conId: known?.conId)
    }

    private func option(_ text: String, sharesByAmount: Decimal?) -> RecordedContract? {
        let known = options[text]
        let written = StatementValues.option(text)
        guard let underlying = known?.underlying ?? written?.root, let expiry = known?.expiry ?? written?.expiry,
              let strike = known?.strike ?? written?.strike, strike > 0, let right = known?.right ?? written?.right else { return nil }
        // The symbol does not say how many shares: a hundred, unless the amount of the trade shows another number.
        var multiplier = 100
        if let sharesByAmount, abs(sharesByAmount - 100) > 1 {
            multiplier = max(1, Int(NSDecimalNumber(decimal: sharesByAmount).doubleValue.rounded()))
        }
        return RecordedContract(
            symbol: underlying,
            names: (written.map { [$0.root] } ?? []) + (stocks[underlying]?.names ?? []),
            conId: known?.conId,
            option: .init(expiry: expiry, strike: strike, right: right, multiplier: known?.multiplier ?? multiplier)
        )
    }
}

private extension RecordedTrade {
    /// The trade that this line with `Ca` takes back.
    var takenBack: RecordedTrade {
        RecordedTrade(
            account: account, contract: contract, time: time, tradeDate: tradeDate, signedQuantity: -signedQuantity, price: price,
            amount: -amount, commission: -commission, realizedProfit: realizedProfit.map { -$0 }, codes: codes
        )
    }
}

/// How IBKR writes numbers, days and names into a statement.
enum StatementValues {
    private static let posix = Locale(identifier: "en_US_POSIX")

    /// `-1,200.50`. Commas only where they separate thousands: `0,5` is no number here.
    static func number(_ text: String) -> Decimal? {
        var digits: [UInt8] = []
        var sinceComma: Int?
        var hasPoint = false
        var hasDigit = false
        for (place, byte) in text.utf8.enumerated() {
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"):
                hasDigit = true
                if !hasPoint, let count = sinceComma { sinceComma = count + 1 }
                digits.append(byte)
            case UInt8(ascii: "-") where place == 0:
                digits.append(byte)
            case UInt8(ascii: ",") where hasDigit && !hasPoint:
                let before = digits.count - (digits.first == UInt8(ascii: "-") ? 1 : 0)
                guard sinceComma.map({ $0 == 3 }) ?? (before <= 3) else { return nil }
                sinceComma = 0
            case UInt8(ascii: ".") where !hasPoint:
                hasPoint = true
                digits.append(byte)
            default:
                return nil
            }
        }
        guard hasDigit, sinceComma.map({ $0 == 3 }) ?? true else { return nil }
        return Decimal(string: String(decoding: digits, as: UTF8.self), locale: posix)
    }

    /// `2026-11-20`
    static func day(_ text: String) -> TradeDate? {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].utf8.count == 4, parts[1].utf8.count == 2, parts[2].utf8.count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        return TradeDate(validatingYear: year, month: month, day: day)
    }

    /// `2026-07-07, 13:38:05`, in New York.
    static func wallTime(_ text: String) -> EasternWallTime? {
        let parts = text.split(whereSeparator: { $0 == "," || $0 == " " })
        guard parts.count == 2, let day = day(String(parts[0])) else { return nil }
        let clock = parts[1].split(separator: ":", omittingEmptySubsequences: false)
        guard clock.count == 3, clock.allSatisfy({ $0.utf8.count == 2 }), let hour = Int(clock[0]), let minute = Int(clock[1]),
              let second = Int(clock[2]), (0..<24).contains(hour), (0..<60).contains(minute), (0..<60).contains(second) else { return nil }
        return EasternWallTime(calendarDate: day, minuteOfDay: hour * 60 + minute, second: second)
    }

    /// `2026-12-23, 01:25:23 EST`
    static func moment(_ text: String) -> Date? {
        let parts = text.split(whereSeparator: { $0 == "," || $0 == " " })
        guard parts.count == 2 || parts.count == 3 else { return nil }
        return wallTime(parts.prefix(2).joined(separator: " "))?.toDate()
    }

    /// `January 1, 2026 - December 22, 2026`, or one day.
    static func period(_ text: String) -> ClosedRange<TradeDate>? {
        let days = text.components(separatedBy: " - ").map(longDay)
        guard days.count <= 2, let first = days.first ?? nil, let last = days.last ?? nil, first <= last else { return nil }
        return first...last
    }

    private static func longDay(_ text: String) -> TradeDate? {
        let parts = text.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init)
        guard parts.count == 3, let month = Words.months.firstIndex(of: parts[0]) ?? Words.chineseMonths.firstIndex(of: parts[0]),
              let day = Int(parts[1]), let year = Int(parts[2]) else { return nil }
        return TradeDate(validatingYear: year, month: month + 1, day: day)
    }

    /// `OLD, NEW`: every name of a share, the present one last.
    static func names(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// `NVDA 20NOV26 200 C`. The name in front can hold a space (`BRK B`).
    static func option(_ text: String) -> (root: String, expiry: TradeDate, strike: Decimal, right: OptionRight)? {
        let parts = text.split(separator: " ").map(String.init)
        guard parts.count >= 4, let right = OptionRight(rawValue: parts[parts.count - 1]), let strike = number(parts[parts.count - 2]) else {
            return nil
        }
        let date = parts[parts.count - 3]
        guard date.utf8.count == 7, date.allSatisfy(\.isASCII), let day = Int(date.prefix(2)), let year = Int(date.suffix(2)),
              let month = Words.shortMonths.firstIndex(of: date.dropFirst(2).prefix(3).uppercased()),
              let expiry = TradeDate(validatingYear: 2000 + year, month: month + 1, day: day) else { return nil }
        return (parts.dropLast(3).joined(separator: " "), expiry, strike, right)
    }
}
