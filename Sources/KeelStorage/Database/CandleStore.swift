import Foundation
import KeelDomain

/// Which candles are meant: everything that makes two candles of the same moment different.
public struct CandleSeriesID: Sendable, Hashable {
    public let contractId: String
    public let interval: BarInterval
    public let extendedHours: Bool
    /// IB's word for the kind of price.
    public let price: String
    /// The last day of an option.
    public let expiry: TradeDate?

    public init(contract: Contract, interval: BarInterval, extendedHours: Bool, price: String = "TRADES") {
        contractId = contract.id
        self.interval = interval
        self.extendedHours = extendedHours && interval.isIntraday
        self.price = price
        expiry = contract.option.flatMap { TradeDate(yyyymmdd: $0.expiry) }
    }
}

/// The candles of one whole finished trade date (of one finished week or month in series of weeks and months).
public struct CandleDay: Sendable, Hashable {
    public let tradeDate: TradeDate
    /// The trade date right before it in the answer it came from: between the two nothing is missing. `nil` when that is not known.
    public let follows: TradeDate?
    public let bars: [Bar]

    public init(tradeDate: TradeDate, follows: TradeDate?, bars: [Bar]) {
        self.tradeDate = tradeDate
        self.follows = follows
        self.bars = bars
    }
}

/// Finished candles, in `caches/candles.sqlite` (`PLAN.md` `A43`): one row for a trade date of a series. It keeps what it is
/// given; which trade dates are whole and finished is decided by who gives them (`KeptCandles`).
///
/// It is a cache. A damaged file is thrown away and begun anew, and whoever asks and gets an error goes on without it. Paper and
/// live share one file. Those of the simulated market lie in the folder of the sample day, and carry their own name besides.
public actor CandleStore {
    public static let defaultLimit = 200_000_000
    /// Candles of an expired option go after so many days.
    public static let daysAfterExpiry = 30

    public enum Source: String, Sendable {
        case ibkr = "IBKR"
        case simulated
    }

    private let database: SQLiteDatabase
    private let url: URL
    private let source: Source
    private let clock: any KeelClock
    private let limit: Int
    private var expiredWereRemovedOn: TradeDate?
    private var seriesIds: [CandleSeriesID: Int] = [:]
    private var lookedAt: [Int: Date] = [:]
    /// Reads the whole file once after each start, beside the questions: with millions of candles that takes seconds.
    private(set) var wholeFileCheck: Task<Void, Never>?

    public init(fileURL: URL, source: Source, clock: any KeelClock, limit: Int = CandleStore.defaultLimit, log: KeelLog = .silent) {
        database = SQLiteDatabase(url: fileURL, migrations: Self.migrations, clock: clock, isCache: true, log: log)
        url = fileURL
        self.source = source
        self.clock = clock
        self.limit = limit
    }

    public init(diskStore: DiskStore, source: Source, clock: any KeelClock) {
        self.init(fileURL: diskStore.candleDatabaseURL, source: source, clock: clock, log: diskStore.log)
    }

    // MARK: - Reading

    /// The newest kept trade date, or `day` itself, and those before it, oldest first, until `count` candles are together. It ends
    /// where something could be missing.
    public func days(_ series: CandleSeriesID, endingWith day: TradeDate? = nil, count: Int) throws -> [CandleDay] {
        try use { connection in
            guard let id = try existingId(series, connection) else { return [] }
            try look(at: id, connection)
            var found: [CandleDay] = []
            var candles = 0
            var last = day.map { Self.place(of: $0, in: id) } ?? Self.places(of: id).upperBound
            let atOnce = series.interval.isIntraday ? 16 : max(16, min(count, 1_000))
            while candles < count {
                let rows = try connection.rows(
                    "SELECT id, follows, start, sessions, candles FROM day WHERE id BETWEEN ? AND ? ORDER BY id DESC LIMIT ?",
                    [DatabaseValue(Self.places(of: id).lowerBound), DatabaseValue(last), DatabaseValue(atOnce)]
                ) { try Self.day($0, interval: series.interval) }
                for row in rows {
                    if let newer = found.last { guard newer.follows == row.tradeDate else { return found.reversed() } }
                    if found.isEmpty, let day, row.tradeDate != day { return [] }
                    found.append(row)
                    candles += row.bars.count
                    if candles >= count { return found.reversed() }
                }
                guard rows.count == atOnce, let oldest = rows.last else { break }
                last = Self.place(of: oldest.tradeDate, in: id) - 1
            }
            return found.reversed()
        }
    }

    // MARK: - Writing

    /// Keeps `days` in the place of what was kept of them. What is known of the day before stays known.
    public func keep(_ days: [CandleDay], of series: CandleSeriesID) throws {
        guard !days.isEmpty else { return }
        try use { connection in
            let id = try connection.transaction { () -> Int in
                let id = try existingId(series, connection) ?? newId(series, connection)
                for day in days {
                    let packed = Self.pack(day.bars)
                    try connection.run(
                        """
                        INSERT INTO day (id, follows, start, sessions, candles) VALUES (?1, ?2, ?3, ?4, ?5)
                        ON CONFLICT (id) DO UPDATE SET follows = coalesce(?2, follows), start = ?3, sessions = ?4, candles = ?5
                        """,
                        [
                            DatabaseValue(Self.place(of: day.tradeDate, in: id)), DatabaseValue(day.follows?.number),
                            .real(packed.start), DatabaseValue(packed.sessions), .blob(packed.candles)
                        ]
                    )
                }
                return id
            }
            try look(at: id, connection)
            try makeRoom(keeping: id, connection)
        }
    }

    /// Forgets some trade dates of a series: they are asked for again.
    public func forget(_ days: [TradeDate], of series: CandleSeriesID) throws {
        try use { connection in
            guard let id = try existingId(series, connection) else { return }
            try connection.transaction {
                for day in days { try connection.run("DELETE FROM day WHERE id = ?", [DatabaseValue(Self.place(of: day, in: id))]) }
            }
        }
    }

    /// Forgets every series of a contract, in all intervals and hours: its shares were split.
    public func forgetEverything(ofContract contractId: String) throws {
        try use { connection in
            try connection.transaction {
                let ids = try connection.rows(
                    "SELECT id FROM series WHERE source = ? AND contract = ?", [DatabaseValue(source.rawValue), DatabaseValue(contractId)]
                ) { $0.integer(0) }
                for id in ids { try remove(id, connection) }
            }
        }
    }

    // MARK: - Size

    /// The bytes that the candles take.
    public func size() throws -> Int {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return 0 }
        return try use { connection in
            let count = try connection.first("SELECT 1 FROM day LIMIT 1") { $0.integer(0) } ?? 0
            return count == 0 ? 0 : try Self.usedBytes(connection)
        }
    }

    /// Everything goes, and the room on the disk is free again.
    public func clear() throws {
        close()
        try SQLiteDatabase.removeFiles(at: url)
    }

    public func close() {
        seriesIds = [:]
        lookedAt = [:]
        database.close()
    }

    // MARK: - Private

    static let migrations = [
        """
        CREATE TABLE series (
            id INTEGER PRIMARY KEY,
            source TEXT NOT NULL,
            contract TEXT NOT NULL,
            price TEXT NOT NULL,
            interval TEXT NOT NULL,
            extended INTEGER NOT NULL,
            expiry INTEGER,
            looked REAL NOT NULL,
            UNIQUE (source, contract, price, interval, extended)
        );
        -- id is the series and the trade date in one number, so the days of a series lie side by side.
        CREATE TABLE day (
            id INTEGER PRIMARY KEY,
            follows INTEGER,
            start REAL NOT NULL,
            sessions TEXT NOT NULL,
            candles BLOB NOT NULL
        );
        """
    ]

    private func use<T>(_ body: (SQLiteConnection) throws -> T) throws -> T {
        try database.use { connection in
            if database.takeWasOpened() {
                // Another file can have the name by now (Reset Keel), and its numbers mean other series.
                seriesIds = [:]
                lookedAt = [:]
                checkTheWholeFile()
            }
            try removeExpired(connection)
            return try body(connection)
        }
    }

    private func checkTheWholeFile() {
        guard wholeFileCheck == nil else { return }
        let url = url
        wholeFileCheck = Task.detached(priority: .background) { [weak self] in
            guard !SQLiteDatabase.isWhole(url) else { return }
            await self?.lookAgain()
        }
    }

    private func lookAgain() {
        database.checkAtNextUse()
    }

    private func existingId(_ series: CandleSeriesID, _ connection: SQLiteConnection) throws -> Int? {
        if let known = seriesIds[series] { return known }
        let id = try connection.first(
            "SELECT id, looked FROM series WHERE source = ? AND contract = ? AND price = ? AND interval = ? AND extended = ?",
            [
                DatabaseValue(source.rawValue), DatabaseValue(series.contractId), DatabaseValue(series.price),
                DatabaseValue(series.interval.rawValue), DatabaseValue(series.extendedHours ? 1 : 0)
            ]
        ) { row in
            lookedAt[row.integer(0)] = Date(timeIntervalSinceReferenceDate: row.real(1))
            return row.integer(0)
        }
        seriesIds[series] = id
        return id
    }

    private func newId(_ series: CandleSeriesID, _ connection: SQLiteConnection) throws -> Int {
        try connection.run(
            "INSERT INTO series (source, contract, price, interval, extended, expiry, looked) VALUES (?, ?, ?, ?, ?, ?, ?)",
            [
                DatabaseValue(source.rawValue), DatabaseValue(series.contractId), DatabaseValue(series.price),
                DatabaseValue(series.interval.rawValue), DatabaseValue(series.extendedHours ? 1 : 0),
                DatabaseValue(series.expiry?.number), .real(clock.now.timeIntervalSinceReferenceDate)
            ]
        )
        return connection.lastInsertedId
    }

    /// Remembers that somebody looked at the series; to the minute is enough.
    private func look(at id: Int, _ connection: SQLiteConnection) throws {
        let now = clock.now
        if let last = lookedAt[id], abs(now.timeIntervalSince(last)) < 60 { return }
        lookedAt[id] = now
        try connection.run("UPDATE series SET looked = ? WHERE id = ?", [.real(now.timeIntervalSinceReferenceDate), DatabaseValue(id)])
    }

    private func remove(_ id: Int, _ connection: SQLiteConnection) throws {
        let places = Self.places(of: id)
        try connection.run("DELETE FROM day WHERE id BETWEEN ? AND ?", [DatabaseValue(places.lowerBound), DatabaseValue(places.upperBound)])
        try connection.run("DELETE FROM series WHERE id = ?", [DatabaseValue(id)])
        seriesIds = seriesIds.filter { $0.value != id }
        lookedAt[id] = nil
    }

    private func removeExpired(_ connection: SQLiteConnection) throws {
        let today = TradeDate(easternCalendarDateOf: clock.now)
        guard expiredWereRemovedOn != today else { return }
        expiredWereRemovedOn = today
        let ids = try connection.rows(
            "SELECT id FROM series WHERE expiry < ?", [DatabaseValue(today.addingCalendarDays(-Self.daysAfterExpiry).number)]
        ) { $0.integer(0) }
        guard !ids.isEmpty else { return }
        try connection.transaction { for id in ids { try remove(id, connection) } }
    }

    /// Over the limit, what was not looked at for the longest time goes first, down to nine tenths of it. A series that fills
    /// the file alone loses its oldest days.
    private func makeRoom(keeping id: Int, _ connection: SQLiteConnection) throws {
        guard try Self.usedBytes(connection) > limit else { return }
        let goal = limit / 10 * 9
        for old in try connection.rows("SELECT id FROM series WHERE id <> ? ORDER BY looked, id", [DatabaseValue(id)], read: { $0.integer(0) }) {
            try connection.transaction { try remove(old, connection) }
            if try Self.usedBytes(connection) <= goal { return }
        }
        let places = Self.places(of: id)
        while try Self.usedBytes(connection) > goal {
            let gone = try connection.run(
                "DELETE FROM day WHERE id IN (SELECT id FROM day WHERE id BETWEEN ? AND ? ORDER BY id LIMIT 20)",
                [DatabaseValue(places.lowerBound), DatabaseValue(places.upperBound)]
            )
            if gone == 0 { return }
        }
    }

    private static func usedBytes(_ connection: SQLiteConnection) throws -> Int {
        func number(_ name: String) throws -> Int { try connection.first("PRAGMA \(name)") { $0.integer(0) } ?? 0 }
        return try (number("page_count") - number("freelist_count")) * number("page_size")
    }

    // MARK: Rows

    /// Eight decimal digits of a date fit under it.
    private static let seriesStep = 100_000_000

    private static func place(of day: TradeDate, in id: Int) -> Int { id * seriesStep + day.number }
    private static func places(of id: Int) -> ClosedRange<Int> { id * seriesStep...(id + 1) * seriesStep - 1 }

    /// Seconds after the first candle, four prices, volume, average, number of trades.
    private static let bytesPerCandle = 4 + 4 * 8 + 8 + 8 + 4

    private static func pack(_ bars: [Bar]) -> (start: Double, sessions: String, candles: Data) {
        let start = bars.first?.timestamp ?? .distantPast
        var bytes: [UInt8] = []
        bytes.reserveCapacity(bars.count * bytesPerCandle)
        func add(_ value: some BitwiseCopyable) { withUnsafeBytes(of: value) { bytes.append(contentsOf: $0) } }
        var sessions: [(name: String, count: Int)] = []
        for bar in bars {
            add(Int32(clamping: Int(bar.timestamp.timeIntervalSince(start).rounded())))
            for price in [bar.open, bar.high, bar.low, bar.close] { add(price) }
            add(Int64(bar.volume))
            add(bar.vwap ?? .nan)
            add(Int32(clamping: bar.tradeCount ?? -1))
            let name = bar.session ?? ""
            if sessions.last?.name == name { sessions[sessions.count - 1].count += 1 } else { sessions.append((name, 1)) }
        }
        return (start.timeIntervalSinceReferenceDate, sessions.map { "\($0.name):\($0.count)" }.joined(separator: ","), Data(bytes))
    }

    private static func day(_ row: DatabaseRow, interval: BarInterval) throws -> CandleDay {
        guard let day = TradeDate(number: row.integer(0) % seriesStep) else { throw DatabaseError.unexpectedValue(column: 0) }
        let start = Date(timeIntervalSinceReferenceDate: row.real(2))
        let bytes = row.blob(4)
        var sessions: [String?] = []
        for part in row.text(3).split(separator: ",") {
            let pair = part.split(separator: ":", omittingEmptySubsequences: false)
            guard pair.count == 2, let count = Int(pair[1]), (1...100_000).contains(count) else { throw DatabaseError.unexpectedValue(column: 3) }
            sessions += Array(repeating: pair[0].isEmpty ? nil : String(pair[0]), count: count)
        }
        guard bytes.count == sessions.count * bytesPerCandle else { throw DatabaseError.unexpectedValue(column: 4) }
        let bars = bytes.withUnsafeBytes { raw in
            sessions.enumerated().map { index, session in
                let at = index * bytesPerCandle
                func price(_ n: Int) -> Double { raw.loadUnaligned(fromByteOffset: at + 4 + 8 * n, as: Double.self) }
                let average = price(5)
                let trades = raw.loadUnaligned(fromByteOffset: at + 52, as: Int32.self)
                return Bar(
                    timestamp: start.addingTimeInterval(Double(raw.loadUnaligned(fromByteOffset: at, as: Int32.self))),
                    open: price(0), high: price(1), low: price(2), close: price(3),
                    volume: Int(raw.loadUnaligned(fromByteOffset: at + 36, as: Int64.self)),
                    vwap: average.isNaN ? nil : average, tradeCount: trades < 0 ? nil : Int(trades), interval: interval, session: session
                )
            }
        }
        return CandleDay(tradeDate: day, follows: row.integerOrNil(1).flatMap(TradeDate.init(number:)), bars: bars)
    }
}

extension TradeDate {
    /// `20261204`.
    fileprivate var number: Int { year * 10_000 + month * 100 + day }

    fileprivate init?(number: Int) {
        guard number > 0, (1...12).contains(number / 100 % 100), (1...31).contains(number % 100) else { return nil }
        self.init(year: number / 10_000, month: number / 100 % 100, day: number % 100)
    }
}
