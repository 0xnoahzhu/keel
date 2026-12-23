import Foundation
import KeelDomain
import Testing
@testable import KeelStorage

@Suite("KeelStorage A41 — the database layer")
struct SQLiteDatabaseTests {
    /// What a store of Keel does: an actor that owns a file.
    private actor Notes {
        private let database: SQLiteDatabase

        init(_ url: URL, migrations: [String] = Notes.first) {
            database = SQLiteDatabase(url: url, migrations: migrations, clock: TestClock())
        }

        static let first = ["CREATE TABLE note (id INTEGER PRIMARY KEY, text TEXT NOT NULL, size REAL, bytes BLOB) STRICT;"]
        static let second = first + ["ALTER TABLE note ADD COLUMN mark INTEGER NOT NULL DEFAULT 7; UPDATE note SET text = text || '!';"]

        func use<T: Sendable>(_ body: @Sendable (SQLiteConnection) throws -> T) throws -> T { try database.use(body) }
        func add(_ text: String) throws { _ = try database.use { try $0.run("INSERT INTO note (text) VALUES (?)", [.text(text)]) } }
        func texts() throws -> [String] { try database.use { try $0.rows("SELECT text FROM note ORDER BY id") { $0.text(0) } } }
        func notices() -> [KeptFileNotice] { database.takeKeptFileNotices() }
        func close() { database.close() }
    }

    private struct Stop: Error {}

    private func withFile(_ body: (URL) async throws -> Void) async throws {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a41-database")
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(folder.appendingPathComponent("data/notes.sqlite"))
    }

    private func names(beside url: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path(percentEncoded: false)).sorted()
    }

    @Test("Values come back as they went in, also those that look like a statement")
    func values() async throws {
        try await withFile { url in
            let notes = Notes(url)
            let texts = ["'); DROP TABLE note; --", "", "a\u{0}b", "\u{4e09} \u{1F4C8}", "?1"]
            for text in texts { try await notes.add(text) }
            #expect(try await notes.texts() == texts)
            let row = try await notes.use { connection in
                try connection.run("INSERT INTO note (id, text, size, bytes) VALUES (?, ?, ?, ?)", [
                    .integer(Int64.max), DatabaseValue(Decimal(string: "-1200.50")), .real(0.1), .blob(Data([0, 1, 255]))
                ])
                return try connection.first("SELECT id, text, size, bytes, NULL FROM note WHERE id = ?", [.integer(Int64.max)]) {
                    ($0.integer(0), try $0.decimal(1), $0.real(2), $0.blob(3), $0.integerOrNil(4), $0.text(1))
                }
            }
            #expect(row?.0 == Int.max && row?.1 == Decimal(string: "-1200.5") && row?.2 == 0.1 && row?.3 == Data([0, 1, 255]) && row?.4 == nil)
            #expect(row?.5 == "-1200.5", "equal numbers are equal text")
            await #expect(throws: DatabaseError.unexpectedValue(column: 0)) {
                try await notes.use { try $0.first("SELECT 'abc'") { try $0.decimal(0) } }
            }
            await #expect(throws: DatabaseError.self) { try await notes.use { try $0.run("INSERT INTO note (text) VALUES (?)", []) } }
        }
    }

    @Test("The file has the promised settings")
    func settings() async throws {
        try await withFile { url in
            let found = try await Notes(url).use { connection in
                try ["journal_mode", "synchronous", "foreign_keys", "user_version"].map { name in
                    try connection.first("PRAGMA \(name)") { $0.text(0) }
                }
            }
            #expect(found == ["wal", "1", "1", "1"])
        }
    }

    @Test("A transaction that throws leaves nothing; one inside another only its own part")
    func transactions() async throws {
        try await withFile { url in
            let notes = Notes(url)
            await #expect(throws: Stop.self) {
                try await notes.use { connection in
                    try connection.transaction {
                        try connection.run("INSERT INTO note (text) VALUES ('lost')")
                        throw Stop()
                    }
                }
            }
            #expect(try await notes.texts().isEmpty)
            try await notes.use { connection in
                try connection.transaction {
                    try connection.run("INSERT INTO note (text) VALUES ('outer')")
                    try? connection.transaction {
                        try connection.run("INSERT INTO note (text) VALUES ('inner')")
                        throw Stop()
                    }
                    try connection.transaction { _ = try connection.run("INSERT INTO note (text) VALUES ('second')") }
                }
            }
            #expect(try await notes.texts() == ["outer", "second"])
            // A mistake in a statement undoes it too, and the next one works.
            await #expect(throws: DatabaseError.self) {
                try await notes.use { connection in
                    try connection.transaction {
                        try connection.run("DELETE FROM note")
                        try connection.run("INSERT INTO note (text) VALUES (NULL)")
                    }
                }
            }
            try await notes.add("third")
            #expect(try await notes.texts() == ["outer", "second", "third"])
        }
    }

    @Test("A statement inside the rows of the same statement")
    func sameStatementInside() async throws {
        try await withFile { url in
            let notes = Notes(url)
            for text in ["a", "b"] { try await notes.add(text) }
            let pairs = try await notes.use { connection in
                try connection.rows("SELECT text FROM note ORDER BY id") { outer in
                    let inner = try connection.rows("SELECT text FROM note ORDER BY id") { $0.text(0) }
                    return inner.map { outer.text(0) + $0 }
                }
            }
            #expect(pairs == [["aa", "ab"], ["ba", "bb"]])
        }
    }

    @Test("A newer version brings an older file along and keeps what is in it")
    func migration() async throws {
        try await withFile { url in
            let old = Notes(url)
            try await old.add("one")
            await old.close()
            let new = Notes(url, migrations: Notes.second)
            #expect(try await new.texts() == ["one!"])
            #expect(try await new.use { try $0.first("SELECT mark FROM note") { $0.integer(0) } } == 7)
        }
    }

    @Test("A migration that fails changes nothing")
    func failedMigration() async throws {
        try await withFile { url in
            let old = Notes(url)
            try await old.add("one")
            await old.close()
            let broken = Notes(url, migrations: Notes.first + ["UPDATE note SET text = 'x'; CREATE TABLE note (id INTEGER);"])
            await #expect(throws: DatabaseError.self) { try await broken.texts() }
            #expect(try await Notes(url).texts() == ["one"])
        }
    }

    @Test("A file of a newer version is left alone to the byte, and nothing is written beside it")
    func newerVersion() async throws {
        try await withFile { url in
            let new = Notes(url, migrations: Notes.second)
            try await new.add("one")
            await new.close()
            // The SQLite of macOS leaves an empty log beside a file that is closed.
            let (before, beside) = (try Data(contentsOf: url), try names(beside: url))
            let old = Notes(url)
            for _ in 1...2 {
                await #expect(throws: DatabaseError.newerVersion(2)) { try await old.add("two") }
            }
            #expect(await old.notices() == [KeptFileNotice(fileName: "notes.sqlite", finding: .newerVersion)], "said once")
            #expect(try Data(contentsOf: url) == before)
            #expect(try names(beside: url) == beside)
        }
    }

    @Test("A file that is no database is put aside, and a new one begun", arguments: [
        Data("not a database".utf8), Data(repeating: 0x41, count: 9_000), Data("SQLite format 3\u{0}".utf8) + Data(repeating: 0, count: 5_000)
    ])
    func noDatabase(bytes: Data) async throws {
        try await withFile { url in
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: url)
            let notes = Notes(url)
            try await notes.add("new")
            #expect(try await notes.texts() == ["new"])
            let copy = try #require(try names(beside: url).first { $0.hasPrefix("notes.sqlite.damaged-") })
            #expect(try Data(contentsOf: url.deletingLastPathComponent().appendingPathComponent(copy)) == bytes)
            #expect(await notes.notices() == [KeptFileNotice(fileName: "notes.sqlite", finding: .damaged(copyPath: "data/\(copy)"))])
            #expect(await notes.notices().isEmpty)
        }
    }

    @Test("A file that the disk does not give is left alone, and read again when it does")
    func unreadable() async throws {
        try await withFile { url in
            let notes = Notes(url)
            try await notes.add("one")
            await notes.close()
            let path = url.path(percentEncoded: false)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
            for _ in 1...2 { await #expect(throws: DatabaseError.self) { try await notes.add("two") } }
            #expect(await notes.notices() == [KeptFileNotice(fileName: "notes.sqlite", finding: .unreadable)])
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
            #expect(try await notes.texts() == ["one"])
        }
    }

    @Test("Pages that were overwritten are found when the file is opened")
    func damagedPages() async throws {
        try await withFile { url in
            let notes = Notes(url)
            try await notes.use { connection in
                try connection.transaction {
                    for number in 0..<2_000 { try connection.run("INSERT INTO note (text) VALUES (?)", [.text("note \(number)")]) }
                }
            }
            await notes.close()
            var bytes = try Data(contentsOf: url)
            try #require(bytes.count > 20_000)
            bytes.replaceSubrange(8_192..<16_384, with: Data(repeating: 0x5A, count: 8_192))
            try bytes.write(to: url)
            #expect(try await notes.texts().isEmpty)
            #expect(await notes.notices().count == 1)
        }
    }

    @Test("Removing the files under an open connection: the next use begins anew, copies and logs are gone")
    func removedWhileOpen() async throws {
        try await withFile { url in
            let notes = Notes(url)
            try await notes.add("one")
            let folder = url.deletingLastPathComponent()
            for name in ["notes.sqlite.damaged-2026-01-01-000000", "notes.json"] {
                try Data("x".utf8).write(to: folder.appendingPathComponent(name))
            }
            try SQLiteDatabase.removeFiles(at: url)
            #expect(try names(beside: url) == ["notes.json"])
            #expect(try await notes.texts().isEmpty)
            try await notes.add("two")
            await notes.close()
            #expect(try await Notes(url).texts() == ["two"])
        }
    }

    @Test("Two connections that write at the same time wait for each other")
    func twoWriters() async throws {
        try await withFile { url in
            try await withThrowingTaskGroup(of: Void.self) { group in
                for writer in 0..<4 {
                    group.addTask {
                        let notes = Notes(url)
                        for number in 0..<25 {
                            try await notes.use { connection in
                                try connection.transaction {
                                    let count = try connection.first("SELECT count(*) FROM note") { $0.integer(0) } ?? 0
                                    try connection.run("INSERT INTO note (id, text) VALUES (?, ?)", [DatabaseValue(count + 1), .text("\(writer)-\(number)")])
                                }
                            }
                        }
                    }
                }
                try await group.waitForAll()
            }
            #expect(try await Notes(url).texts().count == 100)
        }
    }
}
