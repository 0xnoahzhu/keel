import Foundation
import KeelDomain

/// What an import brought.
public struct StatementImportSummary: Sendable, Hashable {
    /// Trades of the statement that the history did not have.
    public var new = 0
    /// Trades of the statement that the history had, with the same money and codes.
    public var alreadyThere = 0
    /// Trades that the history had, with a commission, a profit or codes that IBKR has corrected since.
    public var changed = 0
    /// Trades that left the history, because the statement says that they were cancelled (`Ca`).
    public var takenOut = 0
    public var leftOut: [LeftOutLine] = []

    public init(new: Int = 0, alreadyThere: Int = 0, changed: Int = 0, takenOut: Int = 0, leftOut: [LeftOutLine] = []) {
        self.new = new
        self.alreadyThere = alreadyThere
        self.changed = changed
        self.takenOut = takenOut
        self.leftOut = leftOut
    }
}

/// A statement in the list of the imported ones.
public struct ImportedStatement: Sendable, Hashable, Identifiable {
    public let id: Int
    public let account: AccountNumber
    public let period: ClosedRange<TradeDate>
    public let generatedAt: Date?
    public let importedAt: Date
    /// Trades of the history on the days of its period.
    public let tradeCount: Int
}

/// What `removeStatement` took out, to put it back with `restore`.
public struct RemovedStatement: Sendable, Hashable {
    fileprivate let statements: [ActivityStatement]
    fileprivate let importedAt: [Date]
    public let account: AccountNumber

    public var keys: [String] { statements.map { RecordedStatement(account: account, period: $0.period, generatedAt: $0.generatedAt, trades: []).key } }
}

/// The trades out of imported statements, in `data/history.sqlite` (`docs/dev/STATEMENT-CSV.md`, "The same trade twice").
///
/// Every statement keeps its own lines. Which of them are the trades of the history is worked out from all lines together after
/// every change, so the order of the imports does not matter, and a statement that is removed leaves nothing behind.
/// Every question names the account: those of two accounts never mix.
public actor TradeHistoryStore {
    private let database: SQLiteDatabase
    private let clock: any KeelClock
    private let calendar: TradingCalendar

    public init(fileURL: URL, clock: any KeelClock, log: KeelLog = .silent) {
        database = SQLiteDatabase(url: fileURL, migrations: Self.migrations, clock: clock, log: log)
        self.clock = clock
        calendar = TradingCalendar(schedule: .usEquities, clock: clock)
    }

    public init(diskStore: DiskStore, clock: any KeelClock) {
        self.init(fileURL: diskStore.historyDatabaseURL, clock: clock, log: diskStore.log)
    }

    // MARK: - Changes

    /// All of the statement or, when anything fails, nothing.
    public func importStatement(_ statement: ActivityStatement) throws -> StatementImportSummary {
        try database.use { connection in
            try connection.transaction { try insert(statement, importedAt: clock.now, connection) }
        }
    }

    /// Takes a statement out, with the older ones whose place it took. Trades that another statement has too stay.
    /// `nil` when this account has no such statement.
    @discardableResult
    public func removeStatement(id: Int, account: AccountNumber) throws -> RemovedStatement? {
        try database.use { connection in
            try connection.transaction { () -> RemovedStatement? in
                let rows = try connection.rows(
                    """
                    WITH RECURSIVE own(id) AS (
                        SELECT id FROM statement WHERE id = ? AND account = ?
                        UNION SELECT statement.id FROM statement JOIN own ON statement.covered_by = own.id)
                    SELECT id, first_day, last_day, generated, imported, rate, has_dividends FROM statement WHERE id IN (SELECT id FROM own) ORDER BY id
                    """,
                    [DatabaseValue(id), DatabaseValue(account.text)],
                    read: StatementRow.init
                )
                guard !rows.isEmpty else { return nil }
                let lines = try rows.map { row in
                    try connection.rows("SELECT \(Line.columns) FROM line WHERE statement = ? ORDER BY id", [DatabaseValue(row.id)]) {
                        try Line($0, account: account)
                    }
                }
                let dividends = try rows.map { row in
                    try connection.rows("SELECT \(DividendRow.columns) FROM dividend WHERE statement = ? ORDER BY id", [DatabaseValue(row.id)]) {
                        try DividendRow($0, account: account)
                    }
                }
                try connection.run("DELETE FROM statement WHERE id = ?", [DatabaseValue(id)])
                let times = lines.joined().map(\.trade.time)
                if let first = times.min(), let last = times.max() { try settle(account, first...last, connection) }
                let dividendDays = dividends.joined().map(\.dividend.day)
                if let first = dividendDays.min(), let last = dividendDays.max() { try settleDividends(account, first...last, connection) }
                return RemovedStatement(
                    statements: rows.indices.map { place in
                        let row = rows[place], rowLines = lines[place], rowDividends = dividends[place]
                        return ActivityStatement(
                            account: account, period: row.period, generatedAt: row.generatedAt,
                            trades: rowLines.filter { !$0.isCancelled }.map(\.trade), cancelled: rowLines.filter(\.isCancelled).map(\.trade),
                            rateOfReturn: row.rateOfReturn, dividends: rowDividends.map(\.dividend), hasDividends: row.hasDividends
                        )
                    },
                    importedAt: rows.map(\.importedAt),
                    account: account
                )
            }
        }
    }

    /// Undoes `removeStatement`, whatever was imported in between.
    public func restore(_ removed: RemovedStatement) throws {
        try database.use { connection in
            try connection.transaction {
                for (statement, date) in zip(removed.statements, removed.importedAt) {
                    _ = try insert(statement, importedAt: date, connection)
                }
            }
        }
    }

    /// Persists fills from a real connection into the `fill` table, merging revisions and commissions (`A247`).
    @discardableResult
    public func keepFills(_ fills: [KeptFill]) throws -> (new: Int, changed: Int) {
        let valid = fills.filter(\.isWhole)
        guard !valid.isEmpty else { return (0, 0) }
        return try database.use { connection in
            try connection.transaction {
                var new = 0, changed = 0
                for fill in valid {
                    switch try upsertFill(fill, connection) {
                    case .inserted: new += 1
                    case .updated: changed += 1
                    case .unchanged: break
                    }
                }
                return (new, changed)
            }
        }
    }

    public func removeEverything(account: AccountNumber) throws {
        try database.use { connection in
            _ = try connection.transaction {
                try connection.run("DELETE FROM statement WHERE account = ?", [DatabaseValue(account.text)])
                try connection.run("DELETE FROM fill WHERE account = ?", [DatabaseValue(account.text)])
            }
        }
    }

    /// Lets go of the file until the next question.
    public func close() {
        database.close()
    }

    // MARK: - Questions

    /// The accounts that have statements or kept fills, the one of the latest import or fill first.
    public func accounts() throws -> [AccountNumber] {
        try database.use { connection in
            try connection.rows(
                """
                SELECT account FROM (
                    SELECT account, max(imported) AS last_at, max(id) AS last_id FROM statement GROUP BY account
                    UNION ALL
                    SELECT account, max(time) AS last_at, 0 AS last_id FROM fill GROUP BY account
                ) GROUP BY account ORDER BY max(last_at) DESC, max(last_id) DESC
                """,
                []
            ) { try AccountNumber($0.text(0)) }
        }
    }

    /// All kept fills of one account, newest first, including those covered by a statement (`A247`).
    public func keptFills(account: AccountNumber) throws -> [KeptFill] {
        try database.use { connection in
            try keptFills(account, connection)
        }
    }

    /// Kept fills of one account whose trade date is covered by no statement of that account (`A247`).
    public func uncoveredKeptFills(account: AccountNumber) throws -> [KeptFill] {
        try database.use { connection in
            try uncoveredKeptFills(account, connection)
        }
    }

    /// The trade-date ranges completely covered by statements of `account` (the same rule as `missingDays(account:)`).
    public func coveredDays(account: AccountNumber) throws -> [ClosedRange<TradeDate>] {
        try database.use { connection in
            coveredRanges(of: try activeStatementRows(account, connection))
        }
    }

    /// Every kept fill of every account, in deterministic order, for export (`A247`).
    public func allKeptFills() throws -> [KeptFill] {
        try database.use { connection in
            try connection.rows("SELECT \(FillRow.columns) FROM fill ORDER BY account, fill_id", []) {
                try FillRow($0).fill
            }
        }
    }

    /// Number of trades that count for one account (statement trades plus uncovered kept fills deduplicated by `TradeSums.joined`).
    public func effectiveTradeCount(account: AccountNumber) throws -> Int {
        try database.use { connection in
            try effectiveTrades(account, connection).count
        }
    }

    /// Newest first.
    public func trades(account: AccountNumber) throws -> [RecordedTrade] {
        try database.use { connection in
            try connection.rows(
                "SELECT \(Line.columns) FROM line WHERE account = ? AND number IS NOT NULL \(Self.newestFirst)", [DatabaseValue(account.text)]
            ) { try Line($0, account: account).trade }
        }
    }

    /// The trades in one share and in the options on it, newest first, also those under an older or a newer name of it.
    public func trades(account: AccountNumber, symbol: String) throws -> [RecordedTrade] {
        let trimmed = symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let name = Line.nameSearch((try? Contract.normalizeUSSymbol(trimmed)) ?? trimmed)
        guard !trimmed.isEmpty else { return [] }
        return try database.use { connection in
            try connection.rows(
                """
                SELECT \(Line.columns) FROM line WHERE account = ?1 AND number IS NOT NULL AND (instr(names, ?2) > 0
                    OR conid IN (SELECT conid FROM line WHERE account = ?1 AND instr(names, ?2) > 0)) \(Self.newestFirst)
                """,
                [DatabaseValue(account.text), .text(name)]
            ) { try Line($0, account: account).trade }
        }
    }

    /// Newest first.
    public func dividends(account: AccountNumber) throws -> [RecordedDividend] {
        try database.use { connection in
            try connection.rows(
                "SELECT \(DividendRow.columns) FROM dividend WHERE account = ? AND number IS NOT NULL \(Self.dividendsNewestFirst)",
                [DatabaseValue(account.text)]
            ) { try DividendRow($0, account: account).dividend }
        }
    }

    /// Days covered by statements imported before dividends were read and not covered by any statement that read them.
    public func missingDividendDays(account: AccountNumber) throws -> [ClosedRange<TradeDate>] {
        try database.use { connection in
            let rows = try connection.rows(
                "SELECT id, first_day, last_day, generated, imported, rate, has_dividends FROM statement WHERE account = ?",
                [DatabaseValue(account.text)], read: StatementRow.init
            )
            let unknown = rows.filter { !$0.hasDividends }.map(\.period)
            guard !unknown.isEmpty else { return [] }
            return Self.subtract(rows.filter(\.hasDividends).map(\.period), from: unknown)
        }
    }

    /// The latest period first. One that a later statement covers is not in the list.
    public func statements(account: AccountNumber) throws -> [ImportedStatement] {
        try database.use { connection in
            try connection.rows(
                """
                SELECT id, first_day, last_day, generated, imported, rate, has_dividends, (SELECT count(*) FROM line WHERE line.account = statement.account
                    AND line.number IS NOT NULL AND line.trade_date BETWEEN statement.first_day AND statement.last_day)
                FROM statement WHERE account = ? AND covered_by IS NULL ORDER BY last_day DESC, first_day DESC, id DESC
                """,
                [DatabaseValue(account.text)]
            ) { row in
                let statement = try StatementRow(row)
                return ImportedStatement(
                    id: statement.id, account: account, period: statement.period, generatedAt: statement.generatedAt,
                    importedAt: statement.importedAt, tradeCount: row.integer(7)
                )
            }
        }
    }

    /// What the statements say about the return of their period, also those that a later one covers. The latest one first.
    public func returns(account: AccountNumber) throws -> [CardReturn] {
        try database.use { connection in
            try connection.rows(
                "SELECT id, first_day, last_day, generated, imported, rate, has_dividends FROM statement WHERE account = ? AND rate IS NOT NULL ORDER BY generated DESC, id DESC",
                [DatabaseValue(account.text)], read: StatementRow.init
            ).compactMap { row in row.rateOfReturn.map { CardReturn(period: row.period, percent: $0) } }
        }
    }

    /// The days with trading between the first statement and yesterday in New York that no statement covers, earliest first.
    /// Days without trading neither make a gap nor divide one.
    public func missingDays(account: AccountNumber) throws -> [ClosedRange<TradeDate>] {
        try database.use { connection in
            let rows = try activeStatementRows(account, connection)
            let covered = coveredRanges(of: rows)
            guard var day = rows.map(\.period.lowerBound).min() else { return [] }
            let today = calendar.wallTimeNow.calendarDate
            var gaps: [ClosedRange<TradeDate>] = []
            var first: TradeDate?
            var last: TradeDate?
            while day < today {
                if calendar.isTradingDay(day) {
                    if covered.contains(where: { $0.contains(day) }) {
                        if let first, let last { gaps.append(first...last) }
                        first = nil
                    } else {
                        first = first ?? day
                        last = day
                    }
                }
                day = day.addingCalendarDays(1)
            }
            if let first, let last { gaps.append(first...last) }
            return gaps
        }
    }

    /// What was found in the file since the last call: a damaged one was put aside, a newer one is left alone.
    public func takeKeptFileNotices() -> [KeptFileNotice] {
        database.takeKeptFileNotices()
    }
}

// MARK: - The tables

extension TradeHistoryStore {
    /// `cancels`: the line takes a trade back, whose quantity it has. `number`: the line is the n-th trade of its kind in the
    /// history; without one it is not shown. `covered_by`: a later statement took this one's place in the list.
    fileprivate static let migrations = [
        """
        CREATE TABLE statement (
            id INTEGER PRIMARY KEY,
            account TEXT NOT NULL,
            first_day INTEGER NOT NULL,
            last_day INTEGER NOT NULL,
            generated INTEGER,
            imported INTEGER NOT NULL,
            covered_by INTEGER REFERENCES statement(id) ON DELETE CASCADE
        ) STRICT;
        CREATE INDEX statement_account ON statement(account);
        CREATE INDEX statement_covered ON statement(covered_by);
        CREATE TABLE line (
            id INTEGER PRIMARY KEY,
            statement INTEGER NOT NULL REFERENCES statement(id) ON DELETE CASCADE,
            account TEXT NOT NULL,
            cancels INTEGER NOT NULL,
            number INTEGER,
            time INTEGER NOT NULL,
            trade_date INTEGER NOT NULL,
            symbol TEXT NOT NULL,
            names TEXT NOT NULL,
            conid INTEGER,
            expiry INTEGER,
            strike TEXT,
            right TEXT,
            multiplier INTEGER,
            quantity TEXT NOT NULL,
            price TEXT NOT NULL,
            amount TEXT NOT NULL,
            commission TEXT NOT NULL,
            profit TEXT,
            codes TEXT NOT NULL
        ) STRICT;
        CREATE INDEX line_time ON line(account, time);
        CREATE INDEX line_statement ON line(statement);
        """,
        // A61: IBKR's own rate of return of the period, in percent.
        "ALTER TABLE statement ADD COLUMN rate TEXT;",
        // A238: dividends, withholding tax and payments in lieu, plus whether a statement was read with dividend support.
        """
        ALTER TABLE statement ADD COLUMN has_dividends INTEGER NOT NULL DEFAULT 0;
        CREATE TABLE dividend (
            id INTEGER PRIMARY KEY,
            statement INTEGER NOT NULL REFERENCES statement(id) ON DELETE CASCADE,
            account TEXT NOT NULL,
            number INTEGER,
            kind TEXT NOT NULL,
            day INTEGER NOT NULL,
            symbol TEXT NOT NULL,
            names TEXT NOT NULL,
            conid INTEGER,
            amount TEXT NOT NULL
        ) STRICT;
        CREATE INDEX dividend_day ON dividend(account, day);
        CREATE INDEX dividend_statement ON dividend(statement);
        """,
        // A247: fills kept as soon as Keel hears of them on a real connection.
        """
        CREATE TABLE fill (
            account TEXT NOT NULL,
            fill_id TEXT NOT NULL,
            exec_id TEXT NOT NULL,
            order_id INTEGER NOT NULL,
            time INTEGER NOT NULL,
            trade_date INTEGER NOT NULL,
            symbol TEXT NOT NULL,
            conid INTEGER,
            expiry INTEGER,
            strike TEXT,
            right TEXT,
            multiplier INTEGER,
            quantity TEXT NOT NULL,
            price TEXT NOT NULL,
            commission TEXT,
            profit TEXT,
            PRIMARY KEY (account, fill_id)
        ) STRICT;
        CREATE INDEX fill_account_date ON fill(account, trade_date);
        CREATE INDEX fill_account_time ON fill(account, time);
        """
    ]

    fileprivate static let newestFirst = "ORDER BY time DESC, symbol, expiry, strike, right, quantity, price, number"
    fileprivate static let fillsNewestFirst = "ORDER BY time DESC, fill_id DESC"
    fileprivate static let dividendsNewestFirst = "ORDER BY day DESC, symbol, kind, amount, number"
}

private extension DatabaseValue {
    init(_ date: Date) { self = .integer(Int64(date.timeIntervalSince1970.rounded())) }
    init(_ day: TradeDate) { self = .integer(Int64(day.year * 10_000 + day.month * 100 + day.day)) }
}

private extension DatabaseRow {
    func date(_ column: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(integer(column))) }

    func day(_ column: Int) throws(DatabaseError) -> TradeDate {
        let number = integer(column)
        guard let day = TradeDate(validatingYear: number / 10_000, month: number / 100 % 100, day: number % 100) else {
            throw .unexpectedValue(column: column)
        }
        return day
    }
}

private struct StatementRow {
    let id: Int
    let period: ClosedRange<TradeDate>
    let generatedAt: Date?
    let importedAt: Date
    let rateOfReturn: Decimal?
    let hasDividends: Bool

    init(_ row: DatabaseRow) throws(DatabaseError) {
        id = row.integer(0)
        let (first, last) = (try row.day(1), try row.day(2))
        guard first <= last else { throw .unexpectedValue(column: 2) }
        period = first...last
        generatedAt = row.isNull(3) ? nil : row.date(3)
        importedAt = row.date(4)
        rateOfReturn = try row.decimalOrNil(5)
        hasDividends = row.integer(6) != 0
    }
}

private struct Line {
    static let columns = """
        id, statement, cancels, number, time, trade_date, symbol, names, conid, expiry, strike, right, multiplier, quantity, price, \
        amount, commission, profit, codes
        """

    let id: Int
    let statement: Int
    let isCancelled: Bool
    let number: Int?
    let trade: RecordedTrade

    init(_ row: DatabaseRow, account: AccountNumber) throws(DatabaseError) {
        id = row.integer(0)
        statement = row.integer(1)
        isCancelled = row.integer(2) != 0
        number = row.integerOrNil(3)
        var option: RecordedContract.Option?
        if !row.isNull(9) {
            guard let right = OptionRight(rawValue: row.text(11)) else { throw .unexpectedValue(column: 11) }
            option = .init(expiry: try row.day(9), strike: try row.decimal(10), right: right, multiplier: row.integer(12))
        }
        trade = RecordedTrade(
            account: account,
            contract: RecordedContract(
                symbol: row.text(6), names: row.text(7).split(separator: "|").map(String.init), conId: row.integerOrNil(8), option: option
            ),
            time: row.date(4),
            tradeDate: try row.day(5),
            signedQuantity: try row.decimal(13),
            price: try row.decimal(14),
            amount: try row.decimal(15),
            commission: try row.decimal(16),
            realizedProfit: try row.decimalOrNil(17),
            codes: row.text(18).split(separator: ";").map(String.init),
            number: number ?? 1
        )
    }

    /// How a name is found in the column `names`, where bars stand around each.
    static func nameSearch(_ name: String) -> String { "|\(name)|" }

    static func insert(_ trade: RecordedTrade, cancels: Bool, statement: Int, _ connection: SQLiteConnection) throws {
        let option = trade.contract.option
        try connection.run(
            """
            INSERT INTO line (statement, account, cancels, time, trade_date, symbol, names, conid, expiry, strike, right, multiplier,
                quantity, price, amount, commission, profit, codes) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [
                DatabaseValue(statement), DatabaseValue(trade.account.text), .integer(cancels ? 1 : 0), DatabaseValue(trade.time),
                DatabaseValue(trade.tradeDate), DatabaseValue(trade.contract.symbol),
                .text("|" + trade.contract.names.joined(separator: "|") + "|"), DatabaseValue(trade.contract.conId),
                option.map { DatabaseValue($0.expiry) } ?? .null, DatabaseValue(option?.strike), DatabaseValue(option?.right.rawValue),
                DatabaseValue(option?.multiplier), DatabaseValue(trade.signedQuantity), DatabaseValue(trade.price),
                DatabaseValue(trade.amount), DatabaseValue(trade.commission), DatabaseValue(trade.realizedProfit),
                DatabaseValue(trade.codes.joined(separator: ";"))
            ]
        )
    }
}

private struct DividendRow {
    static let columns = "id, statement, number, kind, day, symbol, names, conid, amount"

    let id: Int
    let statement: Int
    let number: Int?
    let dividend: RecordedDividend

    init(_ row: DatabaseRow, account: AccountNumber) throws(DatabaseError) {
        id = row.integer(0)
        statement = row.integer(1)
        number = row.integerOrNil(2)
        guard let kind = RecordedDividend.Kind(rawValue: row.text(3)) else {
            throw .unexpectedValue(column: 3)
        }
        dividend = RecordedDividend(
            account: account,
            kind: kind,
            contract: RecordedContract(
                symbol: row.text(5), names: row.text(6).split(separator: "|").map(String.init), conId: row.integerOrNil(7)
            ),
            day: try row.day(4),
            amount: try row.decimal(8),
            number: number ?? 1
        )
    }

    static func insert(_ dividend: RecordedDividend, statement: Int, _ connection: SQLiteConnection) throws {
        try connection.run(
            """
            INSERT INTO dividend (statement, account, kind, day, symbol, names, conid, amount) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [
                DatabaseValue(statement), DatabaseValue(dividend.account.text), DatabaseValue(dividend.kind.rawValue),
                DatabaseValue(dividend.day), DatabaseValue(dividend.contract.symbol),
                .text("|" + dividend.contract.names.joined(separator: "|") + "|"),
                DatabaseValue(dividend.contract.conId), DatabaseValue(dividend.amount)
            ]
        )
    }
}

private struct FillRow {
    static let columns = """
        account, fill_id, exec_id, order_id, time, trade_date, symbol, conid, expiry, strike, right, multiplier, quantity, price, \
        commission, profit
        """

    let fill: KeptFill

    init(_ row: DatabaseRow) throws(DatabaseError) {
        let account: AccountNumber
        do {
            account = try AccountNumber(row.text(0))
        } catch {
            throw .unexpectedValue(column: 0)
        }
        var option: RecordedContract.Option?
        if !row.isNull(8) {
            guard let right = OptionRight(rawValue: row.text(10)) else { throw .unexpectedValue(column: 10) }
            option = .init(expiry: try row.day(8), strike: try row.decimal(9), right: right, multiplier: row.integer(11))
        }
        fill = KeptFill(
            account: account,
            execId: row.text(2),
            orderId: row.integer(3),
            contract: RecordedContract(symbol: row.text(6), conId: row.integerOrNil(7), option: option),
            time: row.date(4),
            tradeDate: try row.day(5),
            signedQuantity: try row.decimal(12),
            price: try row.decimal(13),
            commission: try row.decimalOrNil(14),
            realizedProfit: try row.decimalOrNil(15)
        )
    }

    static func insert(_ fill: KeptFill, _ connection: SQLiteConnection) throws {
        let option = fill.contract.option
        try connection.run(
            """
            INSERT INTO fill (account, fill_id, exec_id, order_id, time, trade_date, symbol, conid, expiry, strike, right, multiplier,
                quantity, price, commission, profit) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [
                DatabaseValue(fill.account.text), DatabaseValue(fill.fillId), DatabaseValue(fill.execId), DatabaseValue(fill.orderId),
                DatabaseValue(fill.time), DatabaseValue(fill.tradeDate), DatabaseValue(fill.contract.symbol),
                DatabaseValue(fill.contract.conId), option.map { DatabaseValue($0.expiry) } ?? .null,
                DatabaseValue(option?.strike), DatabaseValue(option?.right.rawValue), DatabaseValue(option?.multiplier),
                DatabaseValue(fill.signedQuantity), DatabaseValue(fill.price), DatabaseValue(fill.commission),
                DatabaseValue(fill.realizedProfit)
            ]
        )
    }

    static func update(_ fill: KeptFill, _ connection: SQLiteConnection) throws {
        let option = fill.contract.option
        try connection.run(
            """
            UPDATE fill SET exec_id = ?, order_id = ?, time = ?, trade_date = ?, symbol = ?, conid = ?, expiry = ?, strike = ?,
                right = ?, multiplier = ?, quantity = ?, price = ?, commission = ?, profit = ?
            WHERE account = ? AND fill_id = ?
            """,
            [
                DatabaseValue(fill.execId), DatabaseValue(fill.orderId), DatabaseValue(fill.time), DatabaseValue(fill.tradeDate),
                DatabaseValue(fill.contract.symbol), DatabaseValue(fill.contract.conId),
                option.map { DatabaseValue($0.expiry) } ?? .null, DatabaseValue(option?.strike),
                DatabaseValue(option?.right.rawValue), DatabaseValue(option?.multiplier),
                DatabaseValue(fill.signedQuantity), DatabaseValue(fill.price), DatabaseValue(fill.commission),
                DatabaseValue(fill.realizedProfit), DatabaseValue(fill.account.text), DatabaseValue(fill.fillId)
            ]
        )
    }
}

// MARK: - Which lines are the trades

/// What `RecordedTrade.isSame` compares, without the contract.
private struct Kind: Hashable {
    let time: Date
    let quantity, price: Decimal

    init(_ trade: RecordedTrade) { (time, quantity, price) = (trade.time, trade.signedQuantity, trade.price) }
}

/// What `RecordedDividend.isSame` compares, without the contract.
private struct DividendKindKey: Hashable {
    let kind: RecordedDividend.Kind
    let day: TradeDate
    let amount: Decimal

    init(_ dividend: RecordedDividend) { (kind, day, amount) = (dividend.kind, dividend.day, dividend.amount) }
}

private extension TradeHistoryStore {
    func insert(_ statement: ActivityStatement, importedAt: Date, _ connection: SQLiteConnection) throws -> StatementImportSummary {
        let account = DatabaseValue(statement.account.text)
        let period = [DatabaseValue(statement.period.lowerBound), DatabaseValue(statement.period.upperBound)]
        let generated = statement.generatedAt.map { DatabaseValue($0) } ?? .null

        // The same statement again takes its own place.
        let known = try connection.first(
            "SELECT id, has_dividends FROM statement WHERE account = ? AND first_day = ? AND last_day = ? AND generated IS ?",
            [account] + period + [generated]
        ) { (id: $0.integer(0), hasDividends: $0.integer(1) != 0) }
        var times = (statement.trades + statement.cancelled).map(\.time)
        var dividendDays = statement.hasDividends ? statement.dividends.map(\.day) : []
        if let known {
            times += try connection.rows("SELECT time FROM line WHERE statement = ?", [DatabaseValue(known.id)]) { $0.date(0) }
            if statement.hasDividends {
                dividendDays += try connection.rows("SELECT day FROM dividend WHERE statement = ?", [DatabaseValue(known.id)]) { try $0.day(0) }
            }
        }
        let range = times.min().flatMap { first in times.max().map { first...$0 } }
        let dividendRange = dividendDays.min().flatMap { first in dividendDays.max().map { first...$0 } }
        let before = try range.map { try shown(statement.account, $0, connection) } ?? []

        let id: Int
        if let known {
            id = known.id
            try connection.run("DELETE FROM line WHERE statement = ?", [DatabaseValue(known.id)])
            try connection.run("UPDATE statement SET imported = ? WHERE id = ?", [DatabaseValue(importedAt), DatabaseValue(known.id)])
            if statement.hasDividends {
                try connection.run("DELETE FROM dividend WHERE statement = ?", [DatabaseValue(known.id)])
                try connection.run("UPDATE statement SET has_dividends = 1 WHERE id = ?", [DatabaseValue(known.id)])
            }
        } else {
            try connection.run(
                "INSERT INTO statement (account, first_day, last_day, generated, imported, has_dividends) VALUES (?, ?, ?, ?, ?, ?)",
                [account] + period + [generated, DatabaseValue(importedAt), .integer(statement.hasDividends ? 1 : 0)]
            )
            id = connection.lastInsertedId
        }
        if let rate = statement.rateOfReturn {
            try connection.run("UPDATE statement SET rate = ? WHERE id = ?", [.text("\(rate)"), DatabaseValue(id)])
        }
        for trade in statement.trades { try Line.insert(trade, cancels: false, statement: id, connection) }
        for trade in statement.cancelled { try Line.insert(trade, cancels: true, statement: id, connection) }
        if statement.hasDividends {
            for dividend in statement.dividends { try DividendRow.insert(dividend, statement: id, connection) }
        }

        // A later statement takes the place of those whose period it covers, whichever of them was imported first.
        try connection.run(
            """
            UPDATE statement SET covered_by = ?1 WHERE account = ?2 AND id <> ?1 AND covered_by IS NULL
                AND first_day >= ?3 AND last_day <= ?4 AND ifnull(generated, 0) <= ifnull(?5, 0)
            """,
            [DatabaseValue(id), account] + period + [generated]
        )
        try connection.run(
            """
            UPDATE statement SET covered_by = (SELECT id FROM statement WHERE account = ?2 AND id <> ?1 AND covered_by IS NULL
                AND first_day <= ?3 AND last_day >= ?4 AND ifnull(generated, 0) >= ifnull(?5, 0) ORDER BY generated DESC LIMIT 1)
            WHERE id = ?1 AND covered_by IS NULL
            """,
            [DatabaseValue(id), account] + period + [generated]
        )
        if let range { try settle(statement.account, range, connection) }
        if let dividendRange { try settleDividends(statement.account, dividendRange, connection) }
        try connection.run(
            """
            DELETE FROM statement WHERE account = ? AND covered_by IS NOT NULL
                AND NOT EXISTS (SELECT 1 FROM line WHERE statement = statement.id)
                AND NOT EXISTS (SELECT 1 FROM dividend WHERE statement = statement.id)
                AND NOT EXISTS (SELECT 1 FROM statement AS older WHERE older.covered_by = statement.id)
                AND (has_dividends = 0 OR EXISTS (SELECT 1 FROM statement AS cover WHERE cover.id = statement.covered_by AND cover.has_dividends = 1))
            """,
            [account]
        )
        let after = try range.map { try shown(statement.account, $0, connection) } ?? []
        return Self.summary(of: statement, before: before, after: after)
    }

    func shown(_ account: AccountNumber, _ range: ClosedRange<Date>, _ connection: SQLiteConnection) throws -> [RecordedTrade] {
        try connection.rows(
            "SELECT \(Line.columns) FROM line WHERE account = ? AND time BETWEEN ? AND ? AND number IS NOT NULL",
            [DatabaseValue(account.text), DatabaseValue(range.lowerBound), DatabaseValue(range.upperBound)]
        ) { try Line($0, account: account).trade }
    }

    static func summary(of statement: ActivityStatement, before: [RecordedTrade], after: [RecordedTrade]) -> StatementImportSummary {
        var summary = StatementImportSummary(leftOut: statement.leftOut)
        let (old, now) = (Dictionary(grouping: before, by: Kind.init), Dictionary(grouping: after, by: Kind.init))
        for trade in statement.trades {
            func found(_ trades: [Kind: [RecordedTrade]]) -> RecordedTrade? {
                trades[Kind(trade)]?.first { $0.number == trade.number && $0.isSame(as: trade) }
            }
            switch (found(old), found(now)) {
            case (nil, _?): summary.new += 1
            case (let old?, let now?) where old.commission != now.commission || old.realizedProfit != now.realizedProfit
                || old.amount != now.amount || old.codes != now.codes: summary.changed += 1
            // Also one that another statement has cancelled: the history knows it.
            default: summary.alreadyThere += 1
            }
        }
        summary.takenOut = max(0, before.count + summary.new - after.count)
        return summary
    }

    /// Works out the trades of a span of time from the lines of all statements.
    ///
    /// Of trades that are alike there are as many as the statement with the most of them has, and as many are cancelled as the
    /// one with the most lines `Ca` says. The later statement gives the money and the codes. Nothing is missing because one
    /// statement lacks it.
    func settle(_ account: AccountNumber, _ range: ClosedRange<Date>, _ connection: SQLiteConnection) throws {
        struct Statement {
            var trades: [Line] = []
            var cancelled: [Line] = []
        }
        let facts = try connection.rows("SELECT id, ifnull(generated, 0), covered_by FROM statement WHERE account = ?", [DatabaseValue(account.text)]) {
            (id: $0.integer(0), generated: $0.integer(1), coveredBy: $0.integerOrNil(2))
        }
        let generated = Dictionary(uniqueKeysWithValues: facts.map { ($0.id, $0.generated) })
        let coveredBy = Dictionary(uniqueKeysWithValues: facts.map { ($0.id, $0.coveredBy) })
        let lines = try connection.rows(
            "SELECT \(Line.columns) FROM line WHERE account = ? AND time BETWEEN ? AND ? ORDER BY id",
            [DatabaseValue(account.text), DatabaseValue(range.lowerBound), DatabaseValue(range.upperBound)]
        ) { try Line($0, account: account) }

        for alike in Dictionary(grouping: lines, by: { Kind($0.trade) }).values.flatMap(Self.byContract) {
            var statements: [Int: Statement] = [:]
            for line in alike {
                if line.isCancelled {
                    statements[line.statement, default: Statement()].cancelled.append(line)
                } else {
                    statements[line.statement, default: Statement()].trades.append(line)
                }
            }
            // Lines of an older statement that the one in its place has too say nothing more.
            let needless = statements.filter { id, own in
                guard let later = coveredBy[id].flatMap({ $0 }).flatMap({ statements[$0] }) else { return false }
                return later.trades.count >= own.trades.count && later.cancelled.count >= own.cancelled.count
            }
            for (id, own) in needless {
                for line in own.trades + own.cancelled { try connection.run("DELETE FROM line WHERE id = ?", [DatabaseValue(line.id)]) }
                statements[id] = nil
            }

            let all = statements.values.map { $0.trades.count + $0.cancelled.count }.max() ?? 0
            let cancelled = statements.values.map(\.cancelled.count).max() ?? 0
            let latestFirst = statements.sorted { (generated[$0.key] ?? 0, $0.key) > (generated[$1.key] ?? 0, $1.key) }.map(\.value)
            var numbers: [Int: Int] = [:]
            for place in 0..<(all - cancelled) {
                if let line = latestFirst.first(where: { $0.trades.count > place })?.trades[place] { numbers[line.id] = place + 1 }
            }
            for line in latestFirst.flatMap({ $0.trades + $0.cancelled }) where line.number != numbers[line.id] {
                try connection.run("UPDATE line SET number = ? WHERE id = ?", [DatabaseValue(numbers[line.id]), DatabaseValue(line.id)])
            }
        }
    }

    /// Lines of the same moment, quantity and price, divided into those of the same contract.
    static func byContract(_ lines: [Line]) -> [[Line]] {
        var groups: [[Line]] = []
        for line in lines {
            let own = groups.indices.filter { groups[$0].contains { $0.trade.contract.isSame(as: line.trade.contract) } }
            guard let first = own.first else {
                groups.append([line])
                continue
            }
            // One that knows both names of a renamed share brings two groups together.
            for other in own.dropFirst().reversed() { groups[first] += groups.remove(at: other) }
            groups[first].append(line)
        }
        return groups.count == 1 ? [lines] : groups.map { $0.sorted { $0.id < $1.id } }
    }

    /// Works out the dividends of a span of days from the rows of all statements: overlapping statements count a payment once,
    /// while equal payments of one day in one statement stay distinct.
    func settleDividends(_ account: AccountNumber, _ range: ClosedRange<TradeDate>, _ connection: SQLiteConnection) throws {
        let facts = try connection.rows("SELECT id, ifnull(generated, 0), covered_by FROM statement WHERE account = ?", [DatabaseValue(account.text)]) {
            (id: $0.integer(0), generated: $0.integer(1), coveredBy: $0.integerOrNil(2))
        }
        let generated = Dictionary(uniqueKeysWithValues: facts.map { ($0.id, $0.generated) })
        let coveredBy = Dictionary(uniqueKeysWithValues: facts.map { ($0.id, $0.coveredBy) })
        let rows = try connection.rows(
            "SELECT \(DividendRow.columns) FROM dividend WHERE account = ? AND day BETWEEN ? AND ? ORDER BY id",
            [DatabaseValue(account.text), DatabaseValue(range.lowerBound), DatabaseValue(range.upperBound)]
        ) { try DividendRow($0, account: account) }

        for alike in Dictionary(grouping: rows, by: { DividendKindKey($0.dividend) }).values.flatMap(Self.byDividendContract) {
            var statements: [Int: [DividendRow]] = [:]
            for row in alike { statements[row.statement, default: []].append(row) }
            let needless = statements.filter { id, own in
                guard let later = coveredBy[id].flatMap({ $0 }).flatMap({ statements[$0] }) else { return false }
                return later.count >= own.count
            }
            for (id, own) in needless {
                for row in own { try connection.run("DELETE FROM dividend WHERE id = ?", [DatabaseValue(row.id)]) }
                statements[id] = nil
            }

            let all = statements.values.map(\.count).max() ?? 0
            let latestFirst = statements.sorted { (generated[$0.key] ?? 0, $0.key) > (generated[$1.key] ?? 0, $1.key) }.map(\.value)
            var numbers: [Int: Int] = [:]
            for place in 0..<all {
                if let row = latestFirst.first(where: { $0.count > place })?[place] { numbers[row.id] = place + 1 }
            }
            for row in latestFirst.joined() where row.number != numbers[row.id] {
                try connection.run("UPDATE dividend SET number = ? WHERE id = ?", [DatabaseValue(numbers[row.id]), DatabaseValue(row.id)])
            }
        }
    }

    static func byDividendContract(_ rows: [DividendRow]) -> [[DividendRow]] {
        var groups: [[DividendRow]] = []
        for row in rows {
            let own = groups.indices.filter { groups[$0].contains { $0.dividend.contract.isSame(as: row.dividend.contract) } }
            guard let first = own.first else {
                groups.append([row])
                continue
            }
            for other in own.dropFirst().reversed() { groups[first] += groups.remove(at: other) }
            groups[first].append(row)
        }
        return groups.count == 1 ? [rows] : groups.map { $0.sorted { $0.id < $1.id } }
    }

    /// Disjoint sorted ranges of `unknown` not covered by any range in `known`.
    static func subtract(_ known: [ClosedRange<TradeDate>], from unknown: [ClosedRange<TradeDate>]) -> [ClosedRange<TradeDate>] {
        var merged: [ClosedRange<TradeDate>] = []
        for range in unknown.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, range.lowerBound <= last.upperBound.addingCalendarDays(1) {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        var remaining = merged
        for cover in known {
            var next: [ClosedRange<TradeDate>] = []
            for range in remaining {
                if cover.upperBound < range.lowerBound || cover.lowerBound > range.upperBound {
                    next.append(range)
                } else {
                    if range.lowerBound < cover.lowerBound {
                        next.append(range.lowerBound...cover.lowerBound.addingCalendarDays(-1))
                    }
                    if cover.upperBound < range.upperBound {
                        next.append(cover.upperBound.addingCalendarDays(1)...range.upperBound)
                    }
                }
            }
            remaining = next
        }
        return remaining
    }
}

// MARK: - Statements and kept fills of another Mac (`PLAN.md` `A50`, `A247`)

/// The statements and kept fills of the accounts that an import has touched, as they were before it.
public struct StatementsBefore: Sendable {
    fileprivate let before: [(statement: RecordedStatement, importedAt: Date)]
    fileprivate let after: Set<String>
    fileprivate let fillsBefore: [KeptFill]
    fileprivate let fillsAfter: [String: KeptFill]
    public let accounts: Set<AccountNumber>
}

private extension TradeHistoryStore {
    enum UpsertResult { case inserted, updated, unchanged }

    func upsertFill(_ fill: KeptFill, _ connection: SQLiteConnection) throws -> UpsertResult {
        guard fill.isWhole else { return .unchanged }
        let existing = try connection.first(
            "SELECT \(FillRow.columns) FROM fill WHERE account = ? AND fill_id = ?",
            [DatabaseValue(fill.account.text), DatabaseValue(fill.fillId)]
        ) { try FillRow($0).fill }
        guard let existing else {
            try FillRow.insert(fill, connection)
            return .inserted
        }
        let merged = existing.joined(with: fill)
        guard merged != existing else { return .unchanged }
        try FillRow.update(merged, connection)
        return .updated
    }

    func activeStatementRows(_ account: AccountNumber, _ connection: SQLiteConnection) throws -> [StatementRow] {
        try connection.rows(
            "SELECT id, first_day, last_day, generated, imported, rate, has_dividends FROM statement WHERE account = ? AND covered_by IS NULL",
            [DatabaseValue(account.text)],
            read: StatementRow.init
        )
    }

    /// One canonical rule for what `missingDays(account:)` and kept-fill filtering call covered (`A247`).
    /// The trade date that was running when a statement was made is not complete in it.
    func coveredRanges(of statements: [StatementRow]) -> [ClosedRange<TradeDate>] {
        statements.compactMap { statement -> ClosedRange<TradeDate>? in
            let running = calendar.tradeDate(at: statement.generatedAt ?? statement.importedAt)
            let last = min(statement.period.upperBound, running.addingCalendarDays(-1))
            return statement.period.lowerBound <= last ? statement.period.lowerBound...last : nil
        }
    }

    func keptFills(_ account: AccountNumber, _ connection: SQLiteConnection) throws -> [KeptFill] {
        try connection.rows(
            "SELECT \(FillRow.columns) FROM fill WHERE account = ? \(Self.fillsNewestFirst)",
            [DatabaseValue(account.text)]
        ) { try FillRow($0).fill }
    }

    func keptFills(of accounts: Set<AccountNumber>, _ connection: SQLiteConnection) throws -> [KeptFill] {
        var result: [KeptFill] = []
        for account in accounts.sorted() {
            result += try keptFills(account, connection)
        }
        return result
    }

    func uncoveredKeptFills(_ account: AccountNumber, _ connection: SQLiteConnection) throws -> [KeptFill] {
        let fills = try keptFills(account, connection)
        guard !fills.isEmpty else { return [] }
        let covered = coveredRanges(of: try activeStatementRows(account, connection))
        guard !covered.isEmpty else { return fills }
        return fills.filter { fill in !covered.contains { $0.contains(fill.tradeDate) } }
    }

    func effectiveTrades(_ account: AccountNumber, _ connection: SQLiteConnection) throws -> [RecordedTrade] {
        let statementTrades = try trades(account, connection)
        let uncovered = try uncoveredKeptFills(account, connection)
        return TradeSums.joined(statements: statementTrades, keptFills: uncovered).trades
    }
}

extension TradeHistoryStore {
    /// Every statement of every account with its lines, also those that a later one covers.
    public func recordedStatements() throws -> [RecordedStatement] {
        try database.use { try recorded($0).map(\.statement) }
    }

    /// Which statements are here (`RecordedStatement.key`), of every account.
    public func recordedStatementKeys() throws -> [String] {
        try database.use { connection in
            let owners = Dictionary(uniqueKeysWithValues: try connection.rows("SELECT id, account FROM statement", []) { ($0.integer(0), try AccountNumber($0.text(1))) })
            return try connection.rows("SELECT id, first_day, last_day, generated, imported, rate, has_dividends FROM statement ORDER BY id", [], read: StatementRow.init).compactMap { row in
                owners[row.id].map { RecordedStatement(account: $0, period: row.period, generatedAt: row.generatedAt, trades: []).key }
            }
        }
    }

    /// Puts in the statements and kept fills that are not here, takes out statements in `removed`, and says for each account what that brings.
    /// Statements and kept fills are handled as one atomic transaction. With `isTrial` everything stays as it was.
    public func takeIn(
        _ incoming: [RecordedStatement], fills incomingFills: [KeptFill] = [], removing removed: Set<String>, isTrial: Bool = false
    ) throws -> (news: [TradeNews], before: StatementsBefore) {
        struct Trial: Error { let result: ([TradeNews], StatementsBefore) }
        do {
            return try database.use { connection in
                try connection.transaction {
                    let all = try recorded(connection)
                    let known = Dictionary(all.map { ($0.statement.key, $0.statement) }) { first, _ in first }
                    // Of one that both have, the lines can be fewer where a later statement covers it: the fuller one stays.
                    let new = incoming.filter { statement in
                        guard !removed.contains(statement.key) else { return false }
                        guard let here = known[statement.key] else { return true }
                        if here.trades.count + here.cancelled.count < statement.trades.count + statement.cancelled.count { return true }
                        if here.rateOfReturn == nil, statement.rateOfReturn != nil,
                           here.trades.count + here.cancelled.count == statement.trades.count + statement.cancelled.count { return true }
                        if here.dividends == nil, statement.dividends != nil { return true }
                        if let hereDivs = here.dividends, let incomingDivs = statement.dividends, hereDivs.count < incomingDivs.count { return true }
                        return false
                    }
                    let validFills = incomingFills.filter(\.isWhole)
                    let accounts = Set(incoming.map(\.account))
                        .union(removed.compactMap { known[$0]?.account })
                        .union(validFills.map(\.account))
                    let fillsBefore = try keptFills(of: accounts, connection)
                    let before = try accounts.reduce(into: [:]) { $0[$1] = try effectiveTrades($1, connection) }
                    try remove(removed, connection)
                    for statement in new { _ = try insert(ActivityStatement(statement), importedAt: clock.now, connection) }
                    for fill in validFills { _ = try upsertFill(fill, connection) }

                    let fillsAfter = Dictionary(uniqueKeysWithValues: try keptFills(of: accounts, connection).map { ($0.key, $0) })
                    let told = try accounts.sorted().map { account in
                        news(
                            for: account, from: incoming, fills: validFills,
                            before: before[account] ?? [], after: try effectiveTrades(account, connection)
                        )
                    }
                    let result = (told, StatementsBefore(
                        before: all.filter { accounts.contains($0.statement.account) },
                        after: Set(try recorded(connection).map(\.statement.key)),
                        fillsBefore: fillsBefore,
                        fillsAfter: fillsAfter,
                        accounts: accounts
                    ))
                    if isTrial { throw Trial(result: result) }
                    return result
                }
            }
        } catch let trial as Trial {
            return trial.result
        }
    }

    /// Undoes `takeIn`. Statements and kept fills are restored as one transaction; a statement or fill heard after the import stays.
    /// Returns a snapshot of the state right before `putBack` so a failing later step can roll back cleanly.
    @discardableResult
    public func putBack(_ old: StatementsBefore) throws -> StatementsBefore {
        try database.use { connection in
            try connection.transaction {
                let now = try recorded(connection)
                let nowFillsAll = try keptFills(of: old.accounts, connection)
                let nowKeys = Set(now.map(\.statement.key)), former = Set(old.before.map(\.statement.key))
                let since = now.filter { old.accounts.contains($0.statement.account) && !old.after.contains($0.statement.key) && !former.contains($0.statement.key) }
                let removedSince = former.filter { old.after.contains($0) && !nowKeys.contains($0) }
                for account in old.accounts { try connection.run("DELETE FROM statement WHERE account = ?", [DatabaseValue(account.text)]) }
                for (statement, date) in old.before.filter({ !removedSince.contains($0.statement.key) }) + since {
                    _ = try insert(ActivityStatement(statement), importedAt: date, connection)
                }

                let nowFills = Dictionary(uniqueKeysWithValues: nowFillsAll.map { ($0.key, $0) })
                let beforeFills = Dictionary(uniqueKeysWithValues: old.fillsBefore.map { ($0.key, $0) })
                var restoredFills: [KeptFill] = []
                for (key, fill) in beforeFills {
                    if let current = nowFills[key] {
                        restoredFills.append(current == old.fillsAfter[key] ? fill : current)
                    } else if old.fillsAfter[key] == nil {
                        restoredFills.append(fill)
                    }
                }
                for (key, current) in nowFills where beforeFills[key] == nil && current != old.fillsAfter[key] {
                    restoredFills.append(current)
                }
                for account in old.accounts { try connection.run("DELETE FROM fill WHERE account = ?", [DatabaseValue(account.text)]) }
                for fill in restoredFills { try FillRow.insert(fill, connection) }

                return StatementsBefore(
                    before: now.filter { old.accounts.contains($0.statement.account) },
                    after: Set(try recorded(connection).map(\.statement.key)),
                    fillsBefore: nowFillsAll,
                    fillsAfter: Dictionary(uniqueKeysWithValues: try keptFills(of: old.accounts, connection).map { ($0.key, $0) }),
                    accounts: old.accounts
                )
            }
        }
    }

    private func recorded(_ connection: SQLiteConnection) throws -> [(statement: RecordedStatement, importedAt: Date)] {
        let accounts = try connection.rows("SELECT id, account FROM statement", []) { (id: $0.integer(0), account: try AccountNumber($0.text(1))) }
        let owner = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.account) })
        let rows = try connection.rows("SELECT id, first_day, last_day, generated, imported, rate, has_dividends FROM statement ORDER BY id", [], read: StatementRow.init)
        return try rows.compactMap { row in
            guard let account = owner[row.id] else { return nil }
            let lines = try connection.rows("SELECT \(Line.columns) FROM line WHERE statement = ? ORDER BY id", [DatabaseValue(row.id)]) {
                try Line($0, account: account)
            }
            let dividends: [RecordedDividend]? = if row.hasDividends {
                try connection.rows("SELECT \(DividendRow.columns) FROM dividend WHERE statement = ? ORDER BY id", [DatabaseValue(row.id)]) {
                    try DividendRow($0, account: account).dividend
                }
            } else {
                nil
            }
            return (
                RecordedStatement(
                    account: account, period: row.period, generatedAt: row.generatedAt,
                    trades: lines.filter { !$0.isCancelled }.map(\.trade), cancelled: lines.filter(\.isCancelled).map(\.trade),
                    rateOfReturn: row.rateOfReturn, dividends: dividends
                ),
                row.importedAt
            )
        }
    }

    private func trades(_ account: AccountNumber, _ connection: SQLiteConnection) throws -> [RecordedTrade] {
        try connection.rows("SELECT \(Line.columns) FROM line WHERE account = ? AND number IS NOT NULL", [DatabaseValue(account.text)]) {
            try Line($0, account: account).trade
        }
    }

    /// Only these. One that had its place taken by them has it again.
    private func remove(_ keys: Set<String>, _ connection: SQLiteConnection) throws {
        guard !keys.isEmpty else { return }
        let rows = try connection.rows("SELECT id, first_day, last_day, generated, imported, rate, has_dividends FROM statement", [], read: StatementRow.init)
        let owner = Dictionary(uniqueKeysWithValues: try connection.rows("SELECT id, account FROM statement", []) { ($0.integer(0), try AccountNumber($0.text(1))) })
        for row in rows {
            guard let account = owner[row.id],
                  keys.contains(RecordedStatement(account: account, period: row.period, generatedAt: row.generatedAt, trades: []).key) else { continue }
            let id = DatabaseValue(row.id)
            let times = try connection.rows("SELECT time FROM line WHERE statement = ?", [id]) { $0.date(0) }
            let dividendDays = try connection.rows("SELECT day FROM dividend WHERE statement = ?", [id]) { try $0.day(0) }
            try connection.run("UPDATE statement SET covered_by = NULL WHERE covered_by = ?", [id])
            try connection.run("DELETE FROM statement WHERE id = ?", [id])
            if let first = times.min(), let last = times.max() { try settle(account, first...last, connection) }
            if let first = dividendDays.min(), let last = dividendDays.max() { try settleDividends(account, first...last, connection) }
        }
    }

    private func news(
        for account: AccountNumber, from incoming: [RecordedStatement], fills incomingFills: [KeptFill],
        before: [RecordedTrade], after: [RecordedTrade]
    ) -> TradeNews {
        let (old, now) = (Dictionary(grouping: before, by: Kind.init), Dictionary(grouping: after, by: Kind.init))
        func same(as trade: RecordedTrade, in trades: [Kind: [RecordedTrade]]) -> RecordedTrade? {
            trades[Kind(trade)]?.first { $0.number == trade.number && $0.isSame(as: trade) }
        }
        var new = 0, changed = 0, there = 0
        let incomingTrades = incoming.filter { $0.account == account }.flatMap(\.trades)
            + incomingFills.filter { $0.account == account }.map(\.recordedTrade)
        let given = Dictionary(grouping: incomingTrades, by: Kind.init)
        for trade in after {
            guard let former = same(as: trade, in: old) else {
                new += 1
                continue
            }
            if former.commission != trade.commission || former.realizedProfit != trade.realizedProfit || former.amount != trade.amount
                || former.codes != trade.codes { changed += 1 }
            if given[Kind(trade)]?.contains(where: { $0.isSame(as: trade) }) == true { there += 1 }
        }
        return TradeNews(account: account, new: new, alreadyThere: there, changed: changed, takenOut: before.count { same(as: $0, in: now) == nil })
    }
}

private extension ActivityStatement {
    init(_ statement: RecordedStatement) {
        self.init(
            account: statement.account, period: statement.firstDay...statement.lastDay, generatedAt: statement.generatedAt,
            trades: statement.trades, cancelled: statement.cancelled, rateOfReturn: statement.rateOfReturn,
            dividends: statement.dividends ?? [], hasDividends: statement.dividends != nil
        )
    }
}
