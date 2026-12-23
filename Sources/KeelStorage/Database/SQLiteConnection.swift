import Foundation
import SQLite3

/// Why a database did not do what it was asked.
public enum DatabaseError: Error, Sendable, Hashable, CustomStringConvertible {
    /// The file is no database, or one that is broken.
    case damaged(String)
    /// A newer Keel wrote the file. It is left alone.
    case newerVersion(Int)
    /// The disk does not give the file. It is left alone.
    case unreadable(String)
    /// A value in a row is not what the column should hold.
    case unexpectedValue(column: Int)
    /// Anything else that SQLite answers: a full disk, a lock that did not open, a statement with a mistake.
    case failed(code: Int, message: String)

    public var description: String {
        switch self {
        case .damaged(let detail): "The database is damaged: \(detail)"
        case .newerVersion(let version): "The database is of a newer version (\(version))."
        case .unreadable(let detail): "The database cannot be read: \(detail)"
        case .unexpectedValue(let column): "Column \(column) holds an unexpected value."
        case .failed(let code, let message): "SQLite answered \(code): \(message)"
        }
    }
}

/// A value for a statement. Text is never put together with values: they are always bound.
public enum DatabaseValue: Sendable, Hashable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)

    public init(_ value: Int?) { self = value.map { .integer(Int64($0)) } ?? .null }
    public init(_ value: String?) { self = value.map { .text($0) } ?? .null }
    /// Exact, and written in one way only, so that equal numbers are equal text.
    public init(_ value: Decimal?) { self = value.map { .text(NSDecimalNumber(decimal: $0).stringValue) } ?? .null }
}

/// The row a statement stands on. It is valid only inside the closure that was given it.
public struct DatabaseRow {
    fileprivate let statement: OpaquePointer

    public func isNull(_ column: Int) -> Bool { sqlite3_column_type(statement, Int32(column)) == SQLITE_NULL }
    public func integer(_ column: Int) -> Int { Int(sqlite3_column_int64(statement, Int32(column))) }
    public func integerOrNil(_ column: Int) -> Int? { isNull(column) ? nil : integer(column) }
    public func real(_ column: Int) -> Double { sqlite3_column_double(statement, Int32(column)) }

    public func text(_ column: Int) -> String {
        guard let bytes = sqlite3_column_text(statement, Int32(column)) else { return "" }
        let count = Int(sqlite3_column_bytes(statement, Int32(column)))
        return String(decoding: UnsafeBufferPointer(start: bytes, count: count), as: UTF8.self)
    }

    public func textOrNil(_ column: Int) -> String? { isNull(column) ? nil : text(column) }

    public func blob(_ column: Int) -> Data {
        guard let bytes = sqlite3_column_blob(statement, Int32(column)) else { return Data() }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, Int32(column))))
    }

    /// A number that was stored as text. One that is none is an error, never 0.
    public func decimal(_ column: Int) throws(DatabaseError) -> Decimal {
        guard let value = Decimal(string: text(column), locale: Locale(identifier: "en_US_POSIX")) else {
            throw .unexpectedValue(column: column)
        }
        return value
    }

    public func decimalOrNil(_ column: Int) throws(DatabaseError) -> Decimal? { isNull(column) ? nil : try decimal(column) }
}

/// One open connection. It is not `Sendable`: the actor that opened it is the only one that uses it.
public final class SQLiteConnection {
    private struct Handle: @unchecked Sendable {
        let pointer: OpaquePointer
        func close() { sqlite3_close_v2(pointer) }
    }

    /// SQLite copies the bytes while they are bound.
    private static let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private let handle: Handle
    private var kept: [String: OpaquePointer] = [:]
    private var depth = 0

    /// Another connection to the same file may be writing: a statement waits so long for it, then it fails.
    private static let patienceInMilliseconds: Int32 = 5_000

    init(path: String) throws(DatabaseError) {
        var pointer: OpaquePointer?
        let answer = sqlite3_open_v2(path, &pointer, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX, nil)
        guard let pointer else { throw .failed(code: Int(answer), message: "no memory") }
        handle = Handle(pointer: pointer)
        guard answer == SQLITE_OK else { throw error(answer) }
        sqlite3_busy_timeout(pointer, Self.patienceInMilliseconds)
    }

    deinit {
        for statement in kept.values { sqlite3_finalize(statement) }
        // Closing writes the log into the file. The last one to let go of an actor can be the main thread.
        let handle = handle
        if Thread.isMainThread {
            DispatchQueue.global(qos: .utility).async { handle.close() }
        } else {
            handle.close()
        }
    }

    // MARK: - Statements

    /// Runs one statement and says how many rows it changed.
    @discardableResult
    public func run(_ sql: String, _ values: [DatabaseValue] = []) throws -> Int {
        _ = try rows(sql, values) { _ in }
        return Int(sqlite3_changes(handle.pointer))
    }

    /// Every row that the statement gives, read by `read`.
    public func rows<T>(
        _ sql: String,
        _ values: [DatabaseValue] = [],
        read: (DatabaseRow) throws -> T
    ) throws -> [T] {
        assert(!Thread.isMainThread, "no database on the main thread")
        let (statement, isKept) = try prepared(sql)
        defer {
            if isKept {
                sqlite3_reset(statement)
                sqlite3_clear_bindings(statement)
            } else {
                sqlite3_finalize(statement)
            }
        }
        try bind(values, to: statement)
        var result: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: result.append(try read(DatabaseRow(statement: statement)))
            case SQLITE_DONE: return result
            case let answer: throw error(answer)
            }
        }
    }

    public func first<T>(
        _ sql: String,
        _ values: [DatabaseValue] = [],
        read: (DatabaseRow) throws -> T
    ) throws -> T? {
        try rows(sql, values, read: read).first
    }

    public var lastInsertedId: Int { Int(sqlite3_last_insert_rowid(handle.pointer)) }

    /// All of it or nothing: whatever `body` throws, everything it wrote is undone. One inside another undoes only its own part.
    public func transaction<T>(_ body: () throws -> T) throws -> T {
        let name = "level\(depth)"
        // The lock for writing is taken at once: taken later, two that have both read would fail instead of waiting.
        try run(depth == 0 ? "BEGIN IMMEDIATE" : "SAVEPOINT \(name)")
        depth += 1
        defer { depth -= 1 }
        do {
            let result = try body()
            try run(depth == 1 ? "COMMIT" : "RELEASE \(name)")
            return result
        } catch {
            if depth > 1 {
                _ = try? run("ROLLBACK TO \(name)")
                _ = try? run("RELEASE \(name)")
            } else if sqlite3_get_autocommit(handle.pointer) == 0 {
                // After some errors, a full disk for example, SQLite has already undone it.
                _ = try? run("ROLLBACK")
            }
            throw error
        }
    }

    // MARK: - For the file

    /// Several statements without values: the steps of a migration.
    func script(_ sql: String) throws(DatabaseError) {
        let answer = sqlite3_exec(handle.pointer, sql, nil, nil, nil)
        guard answer == SQLITE_OK else { throw error(answer) }
    }

    // MARK: - Private

    private func prepared(_ sql: String) throws(DatabaseError) -> (statement: OpaquePointer, isKept: Bool) {
        // One that still gives rows further out is not started again under its reader.
        if let statement = kept[sql], sqlite3_stmt_busy(statement) == 0 { return (statement, true) }
        var statement: OpaquePointer?
        let answer = sqlite3_prepare_v3(handle.pointer, sql, -1, UInt32(SQLITE_PREPARE_PERSISTENT), &statement, nil)
        guard answer == SQLITE_OK else { throw error(answer) }
        guard let statement else { throw .failed(code: Int(SQLITE_MISUSE), message: "an empty statement") }
        guard kept[sql] == nil else { return (statement, false) }
        kept[sql] = statement
        return (statement, true)
    }

    private func bind(_ values: [DatabaseValue], to statement: OpaquePointer) throws(DatabaseError) {
        guard sqlite3_bind_parameter_count(statement) == values.count else {
            throw .failed(code: Int(SQLITE_RANGE), message: "\(values.count) values for \(sqlite3_bind_parameter_count(statement)) places")
        }
        for (index, value) in values.enumerated() {
            let place = Int32(index + 1)
            let answer: Int32 = switch value {
            case .null: sqlite3_bind_null(statement, place)
            case .integer(let number): sqlite3_bind_int64(statement, place, number)
            case .real(let number): sqlite3_bind_double(statement, place, number)
            case .text(let text): sqlite3_bind_text(statement, place, text, Int32(text.utf8.count), Self.copied)
            case .blob(let data): data.withUnsafeBytes { bytes in
                bytes.isEmpty
                    ? sqlite3_bind_zeroblob(statement, place, 0)
                    : sqlite3_bind_blob(statement, place, bytes.baseAddress, Int32(bytes.count), Self.copied)
            }
            }
            guard answer == SQLITE_OK else { throw error(answer) }
        }
    }

    private func error(_ answer: Int32) -> DatabaseError {
        let message = String(cString: sqlite3_errmsg(handle.pointer))
        return switch answer & 0xFF {
        case SQLITE_CORRUPT, SQLITE_NOTADB: .damaged(message)
        case SQLITE_CANTOPEN, SQLITE_PERM, SQLITE_READONLY, SQLITE_AUTH: .unreadable(message)
        default: .failed(code: Int(answer), message: message)
        }
    }
}
