import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage

@Suite("A192: release check cache persistence")
struct ReleaseCacheStoreA192Tests {
    @Test("Missing and corrupted cache files read as never checked with no ETag")
    func missingAndBrokenFilesReadAsNeverChecked() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a192-cache")
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = try DiskStore(rootDirectory: root, clock: TestClock())
        let store = ReleaseCacheStore(diskStore: disk)

        // 1. Missing file
        let empty = await store.load()
        #expect(empty == ReleaseCheckCache())
        #expect(empty.etag == nil)
        #expect(empty.lastCheckedAt == nil)
        #expect(empty.availableRelease == nil)

        // 2. Broken JSON on disk
        try FileManager.default.createDirectory(at: disk.cachesDirectory, withIntermediateDirectories: true)
        try Data("{broken json".utf8).write(to: disk.releaseCheckCacheFileURL)
        let broken = await store.load()
        #expect(broken == ReleaseCheckCache())
        #expect(broken.etag == nil)
    }

    @Test("A193: the archive and the place to return to are kept; an archive somebody wrote in from elsewhere is not")
    func archiveInTheCache() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a193-cache")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ReleaseCacheStore(diskStore: try DiskStore(rootDirectory: root, clock: TestClock()))
        func cache(_ url: String) throws -> ReleaseCheckCache {
            var cache = ReleaseCheckCache()
            cache.availableRelease = ReleaseInfo(
                version: try #require(AppVersion(parsing: "0.0.2")), tag: "v0.0.2", sizeBytes: 5,
                pageURL: try #require(URL(string: "https://github.com/0xnoahzhu/keel/releases/tag/v0.0.2")), notes: ReleaseNotes(english: ["One"], chinese: []),
                package: ReleasePackage(name: "Keel.zip", url: try #require(URL(string: url)), size: 5, sha256: String(repeating: "0a", count: 32))
            )
            cache.placeToReturnTo = .init(page: "trade", symbol: "MSFT", tradeSubView: "chart")
            return cache
        }
        let good = try cache("https://github.com/0xnoahzhu/keel/releases/download/v0.0.2/Keel.zip")
        await store.save(good)
        #expect(await store.load() == good)

        await store.save(try cache("https://github.com/somebody/keel/releases/download/v0.0.2/Keel.zip"))
        let changed = await store.load()
        #expect(changed.availableRelease?.package == nil && changed.availableRelease?.tag == "v0.0.2")
        #expect(changed.placeToReturnTo?.symbol == "MSFT")
    }

    @Test("Cache round-trips version, size, page URL, both languages of notes, ETag, last check time, and notified version")
    func roundTripAndReset() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a192-cache-rt")
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = try DiskStore(rootDirectory: root, clock: TestClock())
        let store = ReleaseCacheStore(diskStore: disk)

        let release = ReleaseInfo(
            version: try #require(AppVersion(parsing: "0.0.2")),
            tag: "v0.0.2",
            sizeBytes: 18_400_000,
            pageURL: try #require(URL(string: "https://github.com/0xnoahzhu/keel/releases/tag/v0.0.2")),
            notes: ReleaseNotes(
                english: ["Search finds pages and settings too"],
                chinese: ["\u{641C}\u{7D22}\u{652F}\u{6301}\u{9875}\u{9762}\u{548C}\u{8BBE}\u{7F6E}"]
            )
        )
        let saved = ReleaseCheckCache(
            etag: "\"etag-v002\"",
            lastCheckedAt: TestClock.canonicalNow,
            availableRelease: release,
            notifiedVersion: release.version
        )
        await store.save(saved)

        let reloaded = await store.load()
        #expect(reloaded == saved)
        #expect(reloaded.availableRelease?.notes.english == ["Search finds pages and settings too"])
        #expect(reloaded.availableRelease?.notes.chinese == ["\u{641C}\u{7D22}\u{652F}\u{6301}\u{9875}\u{9762}\u{548C}\u{8BBE}\u{7F6E}"])

        // Reset Keel wipes caches/ including release-check.json.
        try await disk.resetConfigurationAndCaches()
        #expect(await store.load() == ReleaseCheckCache())
    }
}
