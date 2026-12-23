import Darwin
import Foundation
import KeelDomain

/// One database file of Keel: it is opened when it is needed for the first time, brought to the newest version, and looked
/// after like every other file of Keel (`PLAN.md` `A36`): a damaged one is put aside and a new one begun, one of a newer
/// version is left alone.
///
/// It is not `Sendable`: an actor of its own owns it, so nothing of it runs on the main thread, and one thing after the other.
/// It knows nothing of what is kept in it.
public final class SQLiteDatabase {
    public let url: URL
    private let migrations: [String]
    private let clock: any KeelClock
    /// What is in it can be fetched again: a damaged file is thrown away without a word, and nobody waits at the start until the
    /// whole of it has been read (`isWhole`).
    private let isCache: Bool
    private let log: KeelLog
    private var mustCheck: Bool
    private var wasOpened = false
    private var connection: SQLiteConnection?
    /// The file that `connection` has open. Another one can have its name by now.
    private var openFile: FileIdentity?
    private var notices: [KeptFileNotice] = []
    private var reported: Set<KeptFileNotice.Finding> = []

    /// Opening looks at the files beside the database, and so does removing them: never both at the same time.
    private static let filesAreMine = NSLock()

    /// `migrations[n]` is the script that takes a file from version n to n + 1. One that was given out is never changed again.
    public init(url: URL, migrations: [String], clock: any KeelClock, isCache: Bool = false, log: KeelLog = .silent) {
        self.log = log
        self.url = url
        self.migrations = migrations
        self.clock = clock
        self.isCache = isCache
        mustCheck = !isCache
    }

    /// Gives `body` the open database. When the file turns out to be damaged, it is put aside, and `body` runs again on a new one.
    public func use<T>(_ body: (SQLiteConnection) throws -> T) throws -> T {
        do {
            return try body(try opened())
        } catch let error as DatabaseError {
            guard case .damaged = error else { throw error }
            checkAtNextUse()
            // A whole file with one bad answer keeps its place: `opened` looks at it again and decides.
            return try body(try opened())
        }
    }

    /// Writes everything into the one file and lets go of it. The next use opens it again.
    public func close() {
        connection = nil
    }

    /// The next use opens the file anew and reads the whole of it before.
    func checkAtNextUse() {
        connection = nil
        mustCheck = true
    }

    /// Whether the file was opened since the last call.
    func takeWasOpened() -> Bool {
        defer { wasOpened = false }
        return wasOpened
    }

    /// Reads the whole file beside those who use it, for as long as that takes. `false` only for one that is damaged.
    static func isWhole(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return true }
        do {
            let findings = try SQLiteConnection(path: url.path(percentEncoded: false)).rows("PRAGMA quick_check(1)") { $0.text(0) }
            return findings == ["ok"]
        } catch DatabaseError.damaged {
            return false
        } catch {
            return true
        }
    }

    /// What was found since the last call, for the person.
    public func takeKeptFileNotices() -> [KeptFileNotice] {
        defer { notices = [] }
        return notices
    }

    /// Removes a database with everything that belongs to it, also the copies that were put aside. A connection that is still
    /// open notices it at its next use and begins a new file.
    public static func removeFiles(at url: URL) throws {
        try filesAreMine.withLock {
            let fm = FileManager.default
            let folder = url.deletingLastPathComponent()
            guard fm.fileExists(atPath: folder.path(percentEncoded: false)) else { return }
            let name = url.lastPathComponent
            let own = try fm.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).filter { file in
                file == name || file.hasPrefix(name + "-") || file.hasPrefix(name + ".damaged-")
            }
            // The database goes first: what is left of its log is nothing without it.
            for file in own.sorted() { try fm.removeItem(at: folder.appendingPathComponent(file, isDirectory: false)) }
        }
    }

    // MARK: - Opening

    private struct FileIdentity: Equatable {
        let device: dev_t
        let number: ino_t

        init?(_ url: URL) {
            var facts = stat()
            guard stat(url.path(percentEncoded: false), &facts) == 0 else { return nil }
            (device, number) = (facts.st_dev, facts.st_ino)
        }
    }

    private func opened() throws -> SQLiteConnection {
        // Reset Keel removes files that are open; a connection would go on writing into the one that has no name any more.
        if let connection, let file = FileIdentity(url), file == openFile { return connection }
        connection = nil
        return try Self.filesAreMine.withLock {
            let opened = try openedOrBegun()
            openFile = FileIdentity(url)
            connection = opened
            wasOpened = true
            mustCheck = !isCache
            return opened
        }
    }

    private func openedOrBegun() throws -> SQLiteConnection {
        do {
            return try open()
        } catch let error as DatabaseError {
            log.write(.data, "not-opened", ["file": url.lastPathComponent, "error": LogFields(error: error)], atMostPerMinute: 10)
            switch error {
            case .damaged:
                try putAside(because: error)
                return try open()
            case .newerVersion:
                report(.newerVersion)
            case .unreadable:
                report(.unreadable)
            case .unexpectedValue, .failed:
                break
            }
            throw error
        }
    }

    private func open() throws -> SQLiteConnection {
        // Before SQLite touches it: it would write a log beside a file that is to be left alone.
        try lookAtTheHead()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let connection = try SQLiteConnection(path: url.path(percentEncoded: false))
        let version = try Self.version(of: connection)
        guard version <= migrations.count else { throw DatabaseError.newerVersion(version) }
        if version == 0 {
            // Another program's tables are not taken over.
            let tables = try connection.first("SELECT count(*) FROM sqlite_master") { $0.integer(0) }
            guard tables == 0 else { throw DatabaseError.damaged("not a database of Keel") }
        } else if mustCheck {
            let findings = try connection.rows("PRAGMA quick_check(1)") { $0.text(0) }
            guard findings == ["ok"] else { throw DatabaseError.damaged(findings.first ?? "no answer") }
        }
        _ = try connection.rows("PRAGMA journal_mode = WAL") { $0.text(0) }
        try connection.script("PRAGMA synchronous = NORMAL; PRAGMA foreign_keys = ON;")
        if version < migrations.count { try migrate(connection) }
        return connection
    }

    private func migrate(_ connection: SQLiteConnection) throws {
        try connection.transaction {
            // Another connection may have done it while this one waited.
            let version = try Self.version(of: connection)
            guard version < migrations.count else { return }
            for script in migrations[version...] { try connection.script(script) }
            try connection.script("PRAGMA user_version = \(migrations.count)")
        }
        // So that the head of the file says the version, also to an older Keel.
        _ = try connection.rows("PRAGMA wal_checkpoint(TRUNCATE)") { $0.integer(0) }
    }

    private static func version(of connection: SQLiteConnection) throws -> Int {
        try connection.first("PRAGMA user_version") { $0.integer(0) } ?? 0
    }

    /// The first hundred bytes say whether it is a database at all, and which version wrote it.
    private func lookAtTheHead() throws(DatabaseError) {
        let path = url.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { return }
        let head: Data
        do {
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            head = try file.read(upToCount: 100) ?? Data()
        } catch {
            throw .unreadable(error.localizedDescription)
        }
        // SQLite itself begins with an empty file.
        guard !head.isEmpty else { return }
        guard head.count == 100, head.starts(with: Array("SQLite format 3".utf8) + [0]) else { throw .damaged("not a database") }
        let version = Int(head[60..<64].reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
        guard version <= migrations.count else { throw .newerVersion(version) }
    }

    /// The damaged file and its log get a name with the real date in it and stay beside the new one.
    private func putAside(because error: DatabaseError) throws {
        if isCache {
            let path = url.path(percentEncoded: false)
            for file in [path, path + "-wal", path + "-shm"] { unlink(file) }
            log.write(.data, "thrown-away", ["file": url.lastPathComponent, "why": "damaged"])
            return
        }
        let stamp = DiskStore.dateInName(SystemClock().now)
        let folder = url.deletingLastPathComponent()
        for attempt in 1...99 {
            let name = "\(url.lastPathComponent).damaged-\(stamp)" + (attempt == 1 ? "" : "-\(attempt)")
            let copy = folder.appendingPathComponent(name, isDirectory: false).path(percentEncoded: false)
            guard !FileManager.default.fileExists(atPath: copy) else { continue }
            let path = url.path(percentEncoded: false)
            guard rename(path, copy) == 0 else { break }
            _ = rename(path + "-wal", copy + "-wal")
            unlink(path + "-shm")
            notices.append(KeptFileNotice(
                fileName: url.lastPathComponent,
                finding: .damaged(copyPath: folder.lastPathComponent + "/" + name)
            ))
            return
        }
        report(.unreadable)
        throw DatabaseError.unreadable("the damaged file cannot be put aside")
    }

    /// Once: every use tries again, and nobody wants to read it each time.
    private func report(_ finding: KeptFileNotice.Finding) {
        guard !isCache, reported.insert(finding).inserted else { return }
        notices.append(KeptFileNotice(fileName: url.lastPathComponent, finding: finding))
    }
}
