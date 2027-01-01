import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
import KeelTestSupport

@Suite("KeelStorage A36 — reading what is left of a damaged file")
struct DamagedFileTests {
    private struct Row: Codable, Sendable, Equatable {
        var id: Int
        var name: String
    }

    private struct Page: Codable, Sendable, Equatable {
        var schemaVersion = 1
        var title = "first"
        var width = 10
        var rows: [Row] = []
        var places: [String: Int] = [:]
        var frame: Row?
    }

    private let clock = TestClock()

    private func withDisk(_ body: (DiskStore, URL) async throws -> Void) async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a36-damaged")
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = try DiskStore(rootDirectory: root, clock: clock)
        try await body(disk, disk.layoutFileURL)
    }

    private let page = Page(
        title: "Mine", width: 42, rows: [Row(id: 1, name: "one"), Row(id: 2, name: "two, [three]"), Row(id: 3, name: "\u{4e09}")],
        places: ["a": 1, "b": 2], frame: Row(id: 9, name: "frame")
    )

    private func names(beside url: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path(percentEncoded: false)).sorted()
    }

    @Test("Every file that is cut off somewhere, or has one bad byte, gives what stands before and after the damage")
    func cutAndBadBytes() async throws {
        try await withDisk { disk, url in
            try await disk.writeJSON(page, to: url)
            let whole = try Data(contentsOf: url)
            // The rows of the page and nothing that was never in it, wherever the damage is.
            func isPart(_ found: Page) -> Bool {
                found.rows.allSatisfy { page.rows.contains($0) } && (found.title == "Mine" || found.title == "first")
                    && found.places.allSatisfy { page.places[$0.key] == $0.value }
            }
            for end in stride(from: 1, to: whole.count - 3, by: 7) {
                let found = DamagedJSON.readable(Page.self, in: whole.prefix(end), defaults: Page())
                #expect(isPart(found), "cut at \(end)")
            }
            var losses = 0
            for place in whole.indices {
                var bytes = whole
                bytes[place] = 0xFF
                let found = DamagedJSON.readable(Page.self, in: bytes, defaults: Page())
                #expect(isPart(found), "bad byte at \(place)")
                losses += page.rows.count - found.rows.count
            }
            // One bad byte costs one row at most, except where the word "rows" itself stands.
            #expect(losses < whole.count + 3 * 20)
        }
    }

    @Test("The file is put aside with the date in its name, twice in one second too, and what is written is read again")
    func setAsideByName() async throws {
        try await withDisk { disk, url in
            for copies in 1...2 {
                try await disk.writeJSON(page, to: url)
                let damaged = try String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: "\"id\" : 2", with: "\"id\" : \"2\"")
                try Data(damaged.utf8).write(to: url)
                let read = try #require(try await disk.readKept(Page.self, at: url, defaults: Page(), newestVersion: 1))
                #expect(read.rows.map(\.id) == [1, 3])
                #expect(read.frame == page.frame && read.width == 42)
                #expect(try names(beside: url).filter { $0.contains(/\.damaged-\d{4}-\d{2}-\d{2}-\d{6}/) }.count == copies)
                #expect(await disk.takeKeptFileNotices().count == 1)
                #expect(try await disk.readKept(Page.self, at: url, defaults: Page(), newestVersion: 1) == read)
                #expect(await disk.takeKeptFileNotices().isEmpty)
            }
        }
    }

    @Test("A disk that lets nothing be written keeps the damaged file, and Keel still reads it")
    func folderThatTakesNothing() async throws {
        try await withDisk { disk, url in
            try await disk.writeJSON(page, to: url)
            let damaged = Data(try String(contentsOf: url, encoding: .utf8).replacingOccurrences(of: "\"id\" : 2", with: "\"id\" : \"2\"").utf8)
            try damaged.write(to: url)
            let folder = url.deletingLastPathComponent().path(percentEncoded: false)
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder) }
            let read = try #require(try await disk.readKept(Page.self, at: url, defaults: Page(), newestVersion: 1))
            #expect(read.rows.map(\.id) == [1, 3])
            #expect(await disk.takeKeptFileNotices().map(\.finding) == [.unreadable])
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)
            try await disk.writeJSON(read, to: url)
            #expect(try Data(contentsOf: url) == damaged)
        }
    }

    @Test("The first plain list of notifications is still read, and a damaged one keeps its other entries")
    func plainListOfNotifications() async throws {
        try await withDisk { disk, _ in
            let items = (1...3).map { NotificationItem(id: "n\($0)", timestamp: clock.now, kind: .system, title: "t\($0)", body: "b") }
            try await disk.writeJSON(items, to: disk.notificationsFileURL)
            #expect(try await NotificationStore(diskStore: disk).load().count == 3)
            let text = try String(contentsOf: disk.notificationsFileURL, encoding: .utf8)
            try Data(text.replacingOccurrences(of: "\"title\" : \"t2\"", with: "\"title\" : 2").utf8).write(to: disk.notificationsFileURL)
            #expect(try await NotificationStore(diskStore: disk).load().map(\.item.id).sorted() == ["n1", "n3"])
        }
    }

    @Test("A76: damaged candles of the lock screen are named as damaged, and the next ones make a whole file again")
    func lockBars() async throws {
        try await withDisk { disk, _ in
            let bars = [Bar(timestamp: clock.now, open: 10, high: 12, low: 9, close: 11, volume: 5)]
            try await disk.cacheLockBars(symbol: "NVDA", bars: bars, at: clock.now)
            try await disk.cacheLockBars(symbol: "AMD", bars: bars, at: clock.now)
            let whole = try Data(contentsOf: disk.lockBarsCacheFileURL)
            for damaged in [Data(whole.prefix(whole.count / 2)), Data(), Data("[]".utf8)] {
                try damaged.write(to: disk.lockBarsCacheFileURL)
                await #expect(throws: StorageError.self) { _ = try await disk.cachedLockBars(symbol: "NVDA") }
                try await disk.cacheLockBars(symbol: "NVDA", bars: bars, at: clock.now)
                #expect(try await disk.cachedLockBars(symbol: "NVDA")?.bars == bars)
                #expect(try await disk.cachedLockBars(symbol: "AMD") == nil)
            }
        }
    }

    @Test("A76: damaged price steps are named as damaged, and the next ones make a whole file again")
    func marketRules() async throws {
        try await withDisk { disk, _ in
            let rules = try [26, 32].map { try PriceIncrementRule(ruleId: $0, bands: [PriceIncrementBand(lowEdge: 0, increment: 0.01)]) }
            for rule in rules { try await disk.cacheMarketRule(rule, at: clock.now) }
            let whole = try Data(contentsOf: disk.marketRulesCacheFileURL)
            for damaged in [Data(whole.prefix(whole.count / 2)), Data(), Data("[]".utf8)] {
                try damaged.write(to: disk.marketRulesCacheFileURL)
                await #expect(throws: StorageError.self) { _ = try await disk.cachedMarketRule(ruleId: 26) }
                try await disk.cacheMarketRule(rules[1], at: clock.now)
                #expect(try await disk.allCachedMarketRules().map(\.rule) == [rules[1]])
            }
        }
    }
}
