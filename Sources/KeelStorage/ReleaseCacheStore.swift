import Foundation
import KeelDomain

/// Persisted state of the last software update check (`caches/release-check.json`, `A192`).
///
/// Stores the discovered release (version, size, release page URL, and both English and Chinese note lists),
/// the last `ETag` for `If-None-Match`, the last check timestamp, and the last version already announced
/// through the bell so restarts neither re-announce nor lose `304 Not Modified` details.
public struct ReleaseCheckCache: Sendable, Hashable, Codable {
    public var etag: String?
    public var lastCheckedAt: Date?
    public var availableRelease: ReleaseInfo?
    public var notifiedVersion: AppVersion?
    /// Where the person was when Keel closed to put a new version in place; used once, by the next start (`A193`).
    public var placeToReturnTo: PlaceToReturnTo?

    public struct PlaceToReturnTo: Sendable, Hashable, Codable {
        public let page: String
        public let symbol: String
        public let tradeSubView: String

        public init(page: String, symbol: String, tradeSubView: String) {
            self.page = page
            self.symbol = symbol
            self.tradeSubView = tradeSubView
        }
    }

    public init(
        etag: String? = nil,
        lastCheckedAt: Date? = nil,
        availableRelease: ReleaseInfo? = nil,
        notifiedVersion: AppVersion? = nil
    ) {
        self.etag = etag
        self.lastCheckedAt = lastCheckedAt
        self.availableRelease = availableRelease
        self.notifiedVersion = notifiedVersion
    }
}

/// Reads and writes `caches/release-check.json` inside `DiskStore`'s folder (`A192`).
///
/// A missing or broken file always reads as never checked (`ReleaseCheckCache()`, no `ETag` sent).
public actor ReleaseCacheStore {
    public let diskStore: DiskStore
    private let beforeLoad: (@Sendable () async -> Void)?

    public init(diskStore: DiskStore) {
        self.diskStore = diskStore
        self.beforeLoad = nil
    }

    package init(diskStore: DiskStore, beforeLoad: (@Sendable () async -> Void)?) {
        self.diskStore = diskStore
        self.beforeLoad = beforeLoad
    }

    public func load() async -> ReleaseCheckCache {
        if let beforeLoad {
            await beforeLoad()
        }
        do {
            guard var loaded = try await diskStore.readJSON(ReleaseCheckCache.self, at: diskStore.releaseCheckCacheFileURL) else {
                return ReleaseCheckCache()
            }
            // Guard against a tampered cache pointing the Update button outside GitHub.
            if let release = loaded.availableRelease, !ReleaseHostPolicy.isAllowedBrowserURL(release.pageURL) {
                if let fallback = ReleaseHostPolicy.allReleasesPageURL {
                    loaded.availableRelease = ReleaseInfo(
                        version: release.version,
                        tag: release.tag,
                        sizeBytes: release.sizeBytes,
                        pageURL: fallback,
                        notes: release.notes,
                        package: release.package
                    )
                } else {
                    loaded.availableRelease = nil
                }
            }
            // The same for the archive: without it the button opens the page of the release.
            if let release = loaded.availableRelease, let package = release.package, !ReleasePackage.isAllowed(package.url) {
                loaded.availableRelease = ReleaseInfo(
                    version: release.version, tag: release.tag, sizeBytes: release.sizeBytes, pageURL: release.pageURL, notes: release.notes
                )
            }
            return loaded
        } catch {
            diskStore.log.write(.data, "release-cache-unreadable", ["error": LogFields(error: error)])
            return ReleaseCheckCache()
        }
    }

    public func save(_ cache: ReleaseCheckCache) async {
        do {
            try await diskStore.writeJSON(cache, to: diskStore.releaseCheckCacheFileURL)
        } catch {
            diskStore.log.write(.data, "release-cache-write-failed", ["error": LogFields(error: error)])
        }
    }
}
