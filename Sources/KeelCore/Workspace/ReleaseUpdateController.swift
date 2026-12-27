import Foundation
import KeelDomain
import KeelStorage

/// Single shared clock formatter for `Checked at …` / `Checked …` and `Up to date at …` / `Up to date …` (`A192`).
///
/// Follows the user's chosen display clock (`localizer.clock`, `A161`/`A162`) in 12-hour or 24-hour
/// format with no zone name. Shows only the time on the same calendar day of that clock, and prepends
/// the localized day on another calendar day.
public enum ReleaseCheckTimeFormat: Sendable {
    public static func isSameDay(_ date: Date, as now: Date, localizer: Localizer) -> Bool {
        localizer.clock.wallTime(of: date).date == localizer.clock.wallTime(of: now).date
    }

    public static func timeText(for date: Date, now: Date, localizer: Localizer) -> String {
        let then = localizer.clock.wallTime(of: date)
        let today = localizer.clock.wallTime(of: now).date
        let time = localizer.clock.time(minute: then.minuteOfDay)
        guard then.date != today else { return time }
        let day = WorkspaceDayNames(language: localizer.language).shortChartDate(then.date)
        return localizer.isChinese ? "\(day) \(time)" : "\(day), \(time)"
    }
}

/// All states of the `Settings › About` software update panel (`sample/about/FEATURE-SPEC.md`, `A192`).
///
/// In A192, `.downloading` and `.reopening` exist in the view model and are unit-tested,
/// but are not reachable through user actions until A193 adds in-app downloading and relaunching.
public enum ReleaseUpdateState: Sendable, Hashable {
    case idle(lastCheckedAt: Date?)
    case checking
    case upToDate(checkedAt: Date)
    case available(ReleaseInfo)
    case offline
    case downloading(ReleaseInfo, percent: Int)
    case reopening(ReleaseInfo)

    public var release: ReleaseInfo? {
        switch self {
        case .available(let info), .downloading(let info, _), .reopening(let info):
            return info
        case .idle, .checking, .upToDate, .offline:
            return nil
        }
    }

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    public var isBusy: Bool {
        switch self {
        case .checking, .downloading, .reopening:
            return true
        case .idle, .upToDate, .available, .offline:
            return false
        }
    }
}

/// Complete localized presentation of the `Settings › About` page (`A192`).
public struct AboutPagePresentation: Sendable, Hashable {
    public enum PrimaryAction: Sendable, Hashable {
        case check
        case openRelease(URL)
    }

    public let appName: String
    public let iconAccessibilityLabel: String
    public let versionText: String
    public let statusText: String?
    public let versionLineText: String
    public let buttonTitle: String
    public let isButtonPrimary: Bool
    public let isButtonEnabled: Bool
    public let primaryAction: PrimaryAction
    /// Warning shown only when updating will close Keel and unsent order drafts exist (`false` in A192).
    public let lostOrdersWarning: String?
    public let releaseNotesTitle: String?
    public let releaseNotes: [String]
    public let allVersionsTitle: String
    public let allVersionsURL: URL?
    public let copyrightText: String

    public static func build(
        currentVersion: AppVersion,
        state: ReleaseUpdateState,
        localizer: Localizer,
        now: Date,
        unsentOrderDraftCount: Int = 0,
        willCloseOnUpdate: Bool = false
    ) -> AboutPagePresentation {
        let versionText = localizer.slotted("about.version", ["v": currentVersion.displayString])
        let statusText: String?
        let buttonTitle: String
        let isButtonPrimary: Bool
        let isButtonEnabled: Bool
        let primaryAction: PrimaryAction

        switch state {
        case .idle(let lastCheckedAt):
            statusText = lastCheckedAt.map { date in
                let key = ReleaseCheckTimeFormat.isSameDay(date, as: now, localizer: localizer)
                    ? "about.checkedAt" : "about.checkedOn"
                return localizer.slotted(key, ["t": ReleaseCheckTimeFormat.timeText(for: date, now: now, localizer: localizer)])
            }
            buttonTitle = localizer.string("about.check")
            isButtonPrimary = false
            isButtonEnabled = true
            primaryAction = .check

        case .checking:
            statusText = localizer.string("about.checking")
            buttonTitle = localizer.string("about.check")
            isButtonPrimary = false
            isButtonEnabled = false
            primaryAction = .check

        case .upToDate(let checkedAt):
            let key = ReleaseCheckTimeFormat.isSameDay(checkedAt, as: now, localizer: localizer)
                ? "about.upToDateAt" : "about.upToDateOn"
            statusText = localizer.slotted(key, ["t": ReleaseCheckTimeFormat.timeText(for: checkedAt, now: now, localizer: localizer)])
            buttonTitle = localizer.string("about.check")
            isButtonPrimary = false
            isButtonEnabled = true
            primaryAction = .check

        case .available(let release):
            if let size = release.formattedSize {
                statusText = localizer.slotted("about.availableSize", ["v": release.version.displayString, "size": size])
            } else {
                statusText = localizer.slotted("about.available", ["v": release.version.displayString])
            }
            buttonTitle = localizer.string("about.update")
            isButtonPrimary = true
            isButtonEnabled = true
            primaryAction = .openRelease(release.pageURL)

        case .offline:
            statusText = localizer.string("about.offline")
            buttonTitle = localizer.string("about.tryAgain")
            isButtonPrimary = false
            isButtonEnabled = true
            primaryAction = .check

        case .downloading(let release, let percent):
            let clamped = min(100, max(0, percent))
            statusText = localizer.slotted("about.downloading", ["p": "\(clamped)"])
            buttonTitle = localizer.string("about.update")
            isButtonPrimary = false
            isButtonEnabled = false
            primaryAction = .openRelease(release.pageURL)

        case .reopening(let release):
            statusText = localizer.string("about.reopening")
            buttonTitle = localizer.string("about.update")
            isButtonPrimary = false
            isButtonEnabled = false
            primaryAction = .openRelease(release.pageURL)
        }

        let versionLineText: String
        if let statusText, !statusText.isEmpty {
            versionLineText = localizer.slotted("about.versionLine", ["version": versionText, "say": statusText])
        } else {
            versionLineText = versionText
        }

        let lostOrdersWarning: String?
        if willCloseOnUpdate, case .available = state, unsentOrderDraftCount > 0 {
            lostOrdersWarning = localizer.counted(unsentOrderDraftCount, one: "about.lostOne", many: "about.lostMany")
        } else {
            lostOrdersWarning = nil
        }

        let releaseNotes: [String]
        let releaseNotesTitle: String?
        if let release = state.release {
            let items = release.notes.items(preferringChinese: localizer.language == .simplifiedChinese)
            if !items.isEmpty {
                releaseNotes = items
                releaseNotesTitle = localizer.slotted("about.newIn", ["v": release.version.displayString])
            } else {
                releaseNotes = []
                releaseNotesTitle = nil
            }
        } else {
            releaseNotes = []
            releaseNotesTitle = nil
        }

        return AboutPagePresentation(
            appName: localizer.string("app.name"),
            iconAccessibilityLabel: localizer.string("about.icon"),
            versionText: versionText,
            statusText: statusText,
            versionLineText: versionLineText,
            buttonTitle: buttonTitle,
            isButtonPrimary: isButtonPrimary,
            isButtonEnabled: isButtonEnabled,
            primaryAction: primaryAction,
            lostOrdersWarning: lostOrdersWarning,
            releaseNotesTitle: releaseNotesTitle,
            releaseNotes: releaseNotes,
            allVersionsTitle: localizer.string("about.allVersions"),
            allVersionsURL: ReleaseHostPolicy.allReleasesPageURL,
            copyrightText: localizer.string("about.copyright")
        )
    }
}

/// Manages GitHub release checking, scheduling (30 s after start, every 4 hours, wake after sleep),
/// `ETag` / `304` caching, rate-limit waiting (`403` / `429`), and once-per-version bell notices (`A192`).
@MainActor
public final class ReleaseUpdateDesk {
    public static let initialDelaySeconds: TimeInterval = 30
    public static let checkIntervalSeconds: TimeInterval = 4 * 3_600
    public static let noticeKey = "about.update"

    public let currentVersion: AppVersion
    public private(set) var state: ReleaseUpdateState = .idle(lastCheckedAt: nil)
    public private(set) var cache = ReleaseCheckCache()
    public private(set) var rateLimitedUntil: Date?
    /// In A192 Update opens the release page in the browser and does not close Keel.
    public var willCloseOnUpdate: Bool = false

    public var hasAddress: Bool {
        transport?.hasAddress == true
    }

    /// True while a check (network fetch, cache save, and rescheduling) is in progress.
    public var isCheckInFlight: Bool {
        inFlightTask != nil
    }

    private let transport: (any ReleaseTransportProtocol)?
    private let cacheStore: ReleaseCacheStore
    private let clock: any KeelClock
    private let log: KeelLog
    private weak var store: KeelStore?

    private var hasLoadedCache = false
    private var loadCacheTask: Task<Void, Never>?
    private var isRunning = false
    private var isSleeping = false
    private var startedAt: Date?
    private var lastAttemptAt: Date?
    private var scheduledTask: Task<Void, Never>?
    private var inFlightTask: Task<Void, Never>?
    private var inFlightIsManual = false
    private var closedSettingsDuringCheck = false
    private var pendingNoticeRelease: ReleaseInfo?
    private var isDeliveringNotice = false

    public init(
        currentVersion: AppVersion = .initial,
        transport: (any ReleaseTransportProtocol)? = nil,
        cacheStore: ReleaseCacheStore,
        clock: any KeelClock,
        log: KeelLog = .silent
    ) {
        self.currentVersion = currentVersion
        self.transport = transport
        self.cacheStore = cacheStore
        self.clock = clock
        self.log = log
    }

    func connect(to store: KeelStore) {
        self.store = store
    }

    public static func notificationId(for version: AppVersion) -> String {
        "update-\(version.displayString)"
    }

    // MARK: - Lifecycle

    public func loadCache() async {
        if hasLoadedCache { return }
        if let existing = loadCacheTask {
            await existing.value
            return
        }
        let task = Task<Void, Never> { @MainActor [weak self] in
            guard let self else { return }
            var loaded = await self.cacheStore.load()
            if let release = loaded.availableRelease {
                if release.version > self.currentVersion {
                    self.cache = loaded
                    self.state = .available(release)
                } else {
                    // The running version has caught up to or passed the cached release.
                    loaded.availableRelease = nil
                    self.cache = loaded
                    self.state = .idle(lastCheckedAt: loaded.lastCheckedAt)
                    await self.cacheStore.save(loaded)
                }
            } else {
                self.cache = loaded
                self.state = .idle(lastCheckedAt: loaded.lastCheckedAt)
            }
            self.hasLoadedCache = true
            self.loadCacheTask = nil
        }
        loadCacheTask = task
        await task.value
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true
        isSleeping = false
        startedAt = clock.now
        guard hasAddress else { return }
        scheduleAutomaticCheck(afterSeconds: Self.initialDelaySeconds)
    }

    public func stop() {
        isRunning = false
        isSleeping = false
        scheduledTask?.cancel()
        scheduledTask = nil
        inFlightTask?.cancel()
        inFlightTask = nil
        inFlightIsManual = false
        pendingNoticeRelease = nil
    }

    public func willSleep() {
        isSleeping = true
        scheduledTask?.cancel()
        scheduledTask = nil
    }

    public func didWake() {
        isSleeping = false
        guard isRunning, hasAddress else { return }
        let now = clock.now
        if let until = rateLimitedUntil, until.timeIntervalSince(now) > 0.001 {
            scheduleAutomaticCheck(afterSeconds: max(Self.initialDelaySeconds, until.timeIntervalSince(now)))
            return
        }
        if let last = lastAttemptAt {
            let elapsed = now.timeIntervalSince(last)
            if elapsed >= Self.checkIntervalSeconds {
                // After sleep the network needs a moment: wait 30 s as after a start.
                scheduleAutomaticCheck(afterSeconds: Self.initialDelaySeconds)
            } else {
                scheduleAutomaticCheck(afterSeconds: max(Self.initialDelaySeconds, Self.checkIntervalSeconds - elapsed))
            }
            return
        }
        scheduleAutomaticCheck(afterSeconds: Self.initialDelaySeconds)
    }

    /// Called when the Settings window closes: returns manual answers (`Up to date at …`, `No connection to GitHub`)
    /// to rest (any previously found version, else `Checked at …` with the last true check).
    public func settingsDidClose() {
        if inFlightTask != nil, inFlightIsManual {
            closedSettingsDuringCheck = true
        }
        switch state {
        case .upToDate, .offline:
            state = restingState()
            notifyChanged()
        case .idle, .checking, .available, .downloading, .reopening:
            break
        }
    }

    // MARK: - Actions

    public func presentation(
        localizer: Localizer,
        unsentOrderDraftCount: Int = 0
    ) -> AboutPagePresentation {
        AboutPagePresentation.build(
            currentVersion: currentVersion,
            state: state,
            localizer: localizer,
            now: clock.now,
            unsentOrderDraftCount: unsentOrderDraftCount,
            willCloseOnUpdate: willCloseOnUpdate
        )
    }

    /// Primary button press on `Settings › About`.
    /// Until A193, Update opens the release page on GitHub through the single `URLOpener`.
    public func pressPrimaryAction() {
        switch state {
        case .available(let release):
            openLink(release.pageURL, reason: "update")
        case .idle, .upToDate, .offline:
            startManualCheck()
        case .checking, .downloading, .reopening:
            break
        }
    }

    /// Opens `https://github.com/0xnoahzhu/keel/releases` through the single `URLOpener`.
    public func openAllVersions() {
        guard let url = ReleaseHostPolicy.allReleasesPageURL else { return }
        openLink(url, reason: "all-versions")
    }

    private func openLink(_ url: URL, reason: String) {
        guard ReleaseHostPolicy.isAllowedBrowserURL(url) else {
            log.write(.fault, "release-link-refused", ["reason": reason])
            return
        }
        let opened = store?.effects.urlOpener.open(url) ?? false
        log.write(.do, "release-open-link", ["reason": reason, "result": opened ? "done" : "refused"])
    }

    /// Starts a user-initiated check (from `Settings › About` or `Keel › Check for Updates…`), resetting the 4-hour timer.
    public func startManualCheck() {
        Task { @MainActor [weak self] in
            await self?.checkNow(isManual: true)
        }
    }

    /// Runs a single release check and awaits its completion. Enforces single-flight concurrency.
    public func checkNow(isManual: Bool) async {
        if !hasLoadedCache {
            await loadCache()
        }
        if case .downloading = state { return }
        if case .reopening = state { return }

        if let existing = inFlightTask {
            if isManual, !inFlightIsManual {
                inFlightIsManual = true
                state = .checking
                notifyChanged()
            }
            await existing.value
            return
        }

        // Manual check restarts the 4-hour cadence from now.
        if isManual {
            scheduledTask?.cancel()
            scheduledTask = nil
        }

        let task = Task<Void, Never> { @MainActor [weak self] in
            guard let self else { return }
            await self.performCheck(initialIsManual: isManual)
        }
        inFlightTask = task
        await task.value
    }

    /// Preview/test-only state override (used by snapshots and unit tests to inspect every state, including Downloading and Opening again).
    public func setStateForPreview(_ next: ReleaseUpdateState) {
        state = next
        notifyChanged()
    }

    // MARK: - Core Check Logic

    private var isSettingsWindowOpen: Bool {
        store?.auxiliaryWindow("settings") != nil
    }

    private func restingState() -> ReleaseUpdateState {
        if let cached = cache.availableRelease, cached.version > currentVersion {
            return .available(cached)
        }
        return .idle(lastCheckedAt: cache.lastCheckedAt)
    }

    private func keepsManualAnswerInOpenWindow(_ prior: ReleaseUpdateState) -> Bool {
        guard isSettingsWindowOpen else { return false }
        switch prior {
        case .upToDate, .offline:
            return true
        case .idle, .checking, .available, .downloading, .reopening:
            return false
        }
    }

    private func applyNoNewVersion(checkedAt: Date, wasManual: Bool, stateBeforeCheck: ReleaseUpdateState) {
        if wasManual, !closedSettingsDuringCheck {
            state = .upToDate(checkedAt: checkedAt)
            notifyChanged()
            return
        }
        if !wasManual, keepsManualAnswerInOpenWindow(stateBeforeCheck) {
            return
        }
        let next = restingState()
        if state != next {
            state = next
            notifyChanged()
        }
    }

    private func applyCheckFailure(wasManual: Bool, stateBeforeCheck: ReleaseUpdateState) {
        if wasManual, !closedSettingsDuringCheck {
            state = .offline
            notifyChanged()
            return
        }
        if !wasManual, keepsManualAnswerInOpenWindow(stateBeforeCheck) {
            state = stateBeforeCheck
            return
        }
        let next = restingState()
        if state != next {
            state = next
            notifyChanged()
        }
    }

    private func scheduleAutomaticCheck(afterSeconds seconds: TimeInterval, from baseDate: Date? = nil) {
        scheduledTask?.cancel()
        scheduledTask = nil
        guard isRunning, !isSleeping, hasAddress else { return }
        let wait = max(0, seconds)
        let deadline = (baseDate ?? clock.now).addingTimeInterval(wait)
        let clock = self.clock
        scheduledTask = Task { @MainActor [weak self] in
            if deadline.timeIntervalSince(clock.now) > 0.001 {
                do {
                    try await clock.sleep(until: deadline)
                } catch {
                    return
                }
            }
            guard !Task.isCancelled, let self, self.isRunning, !self.isSleeping else { return }
            self.scheduledTask = nil
            await self.checkNow(isManual: false)
        }
    }

    private func performCheck(initialIsManual: Bool) async {
        let stateBeforeCheck = state
        closedSettingsDuringCheck = false
        inFlightIsManual = initialIsManual
        if inFlightIsManual {
            state = .checking
            notifyChanged()
        }
        defer {
            inFlightTask = nil
            inFlightIsManual = false
            closedSettingsDuringCheck = false
        }

        guard let transport, transport.hasAddress else {
            log.write(.do, "release-check", ["result": "no-address", "manual": inFlightIsManual])
            applyCheckFailure(wasManual: inFlightIsManual, stateBeforeCheck: stateBeforeCheck)
            return
        }

        let now = clock.now
        if let until = rateLimitedUntil, until.timeIntervalSince(now) > 0.001 {
            log.write(.do, "release-check", ["result": "rate-limited", "manual": inFlightIsManual])
            applyCheckFailure(wasManual: inFlightIsManual, stateBeforeCheck: stateBeforeCheck)
            scheduleAutomaticCheck(afterSeconds: until.timeIntervalSince(now))
            return
        }

        let response: ReleaseHTTPResponse
        do {
            response = try await transport.fetchLatestRelease(etag: cache.etag)
        } catch is CancellationError {
            state = closedSettingsDuringCheck ? restingState() : stateBeforeCheck
            notifyChanged()
            return
        } catch {
            lastAttemptAt = clock.now
            log.failed("check for updates", error)
            applyCheckFailure(wasManual: inFlightIsManual, stateBeforeCheck: stateBeforeCheck)
            scheduleAutomaticCheck(afterSeconds: Self.checkIntervalSeconds)
            return
        }

        let finishedAt = clock.now
        lastAttemptAt = finishedAt
        let wasManual = inFlightIsManual

        switch response.statusCode {
        case 304:
            rateLimitedUntil = nil
            cache.lastCheckedAt = finishedAt
            if let etag = response.header("etag"), !etag.isEmpty {
                cache.etag = etag
            }
            if let cached = cache.availableRelease, cached.version > currentVersion {
                await cacheStore.save(cache)
                state = .available(cached)
                notifyChanged()
                await handleAvailableRelease(cached, isManual: wasManual)
            } else {
                cache.availableRelease = nil
                await cacheStore.save(cache)
                applyNoNewVersion(checkedAt: finishedAt, wasManual: wasManual, stateBeforeCheck: stateBeforeCheck)
            }
            scheduleAutomaticCheck(afterSeconds: Self.checkIntervalSeconds, from: finishedAt)

        case 404:
            // 404 = no release published yet = up to date.
            rateLimitedUntil = nil
            cache.availableRelease = nil
            cache.lastCheckedAt = finishedAt
            if let etag = response.header("etag"), !etag.isEmpty {
                cache.etag = etag
            } else {
                cache.etag = nil
            }
            await cacheStore.save(cache)
            applyNoNewVersion(checkedAt: finishedAt, wasManual: wasManual, stateBeforeCheck: stateBeforeCheck)
            scheduleAutomaticCheck(afterSeconds: Self.checkIntervalSeconds, from: finishedAt)

        case 403, 429:
            let waitUntil = GitHubReleaseParser.retryDate(from: response.headers, now: finishedAt)
                ?? finishedAt.addingTimeInterval(Self.checkIntervalSeconds)
            rateLimitedUntil = waitUntil
            let waitSeconds = max(1, waitUntil.timeIntervalSince(finishedAt))
            log.write(.error, "release-rate-limited", ["status": response.statusCode, "waitSeconds": Int(waitSeconds.rounded())])
            applyCheckFailure(wasManual: wasManual, stateBeforeCheck: stateBeforeCheck)
            scheduleAutomaticCheck(afterSeconds: waitSeconds, from: finishedAt)

        case 200:
            rateLimitedUntil = nil
            switch GitHubReleaseParser.parse(response.body) {
            case .release(let release):
                cache.lastCheckedAt = finishedAt
                if let etag = response.header("etag"), !etag.isEmpty {
                    cache.etag = etag
                }
                if release.version > currentVersion {
                    cache.availableRelease = release
                    await cacheStore.save(cache)
                    state = .available(release)
                    notifyChanged()
                    await handleAvailableRelease(release, isManual: wasManual)
                } else {
                    cache.availableRelease = nil
                    await cacheStore.save(cache)
                    applyNoNewVersion(checkedAt: finishedAt, wasManual: wasManual, stateBeforeCheck: stateBeforeCheck)
                }

            case .ignored(let reason):
                log.write(.error, "release-ignored", ["reason": reason])
                cache.availableRelease = nil
                cache.lastCheckedAt = finishedAt
                if let etag = response.header("etag"), !etag.isEmpty {
                    cache.etag = etag
                }
                await cacheStore.save(cache)
                applyNoNewVersion(checkedAt: finishedAt, wasManual: wasManual, stateBeforeCheck: stateBeforeCheck)

            case .invalidJSON(let detail):
                log.write(.error, "release-invalid-json", ["detail": detail])
                applyCheckFailure(wasManual: wasManual, stateBeforeCheck: stateBeforeCheck)
            }
            scheduleAutomaticCheck(afterSeconds: Self.checkIntervalSeconds, from: finishedAt)

        default:
            log.write(.error, "release-http-error", ["status": response.statusCode])
            applyCheckFailure(wasManual: wasManual, stateBeforeCheck: stateBeforeCheck)
            scheduleAutomaticCheck(afterSeconds: Self.checkIntervalSeconds, from: finishedAt)
        }
    }

    // MARK: - Bell Notice (Once per Version, Deferred on Lock Screen or Active Order Draft)

    private func handleAvailableRelease(_ release: ReleaseInfo, isManual: Bool) async {
        guard cache.notifiedVersion != release.version else { return }
        if isManual, let store, store.auxiliaryWindow("settings")?.settingsPane == .about {
            // The user is already looking at Settings › About: record as told without popping a redundant capsule.
            cache.notifiedVersion = release.version
            await cacheStore.save(cache)
            return
        }
        pendingNoticeRelease = release
        await deliverPendingNoticeIfReadyNow()
    }

    /// Re-checks whether a deferred update notice can now be delivered (e.g. after unlocking or closing the order window).
    public func deliverPendingNoticeIfReady() {
        guard pendingNoticeRelease != nil, !isDeliveringNotice else { return }
        guard let store, !store.isLocked, !store.isWritingOrderForUpdateNotice else { return }
        Task { @MainActor [weak self] in
            await self?.deliverPendingNoticeIfReadyNow()
        }
    }

    public func deliverPendingNoticeIfReadyNow() async {
        guard !isDeliveringNotice, let release = pendingNoticeRelease else { return }
        guard cache.notifiedVersion != release.version else {
            pendingNoticeRelease = nil
            return
        }
        guard let store, !store.isLocked, !store.isWritingOrderForUpdateNotice else { return }

        isDeliveringNotice = true
        defer { isDeliveringNotice = false }
        pendingNoticeRelease = nil
        cache.notifiedVersion = release.version
        await cacheStore.save(cache)

        let id = Self.notificationId(for: release.version)
        let englishTitle = Localizer.english.slotted("about.notice.title", ["v": release.version.displayString])
        let localizedTitle = store.localizer.slotted("about.notice.title", ["v": release.version.displayString])
        let item = NotificationItem(
            id: id,
            timestamp: clock.now,
            kind: .system,
            title: englishTitle,
            body: "",
            destination: NotificationDestination.about.rawValue,
            actionLabel: "Show in Settings",
            isUnread: true
        )
        await store.keep(item, of: .everyone)
        store.tell(
            .info,
            "arrow.down",
            localizedTitle,
            "",
            goal: .about(entryId: id),
            key: Self.noticeKey
        )
    }

    private func notifyChanged() {
        store?.bumpVersion()
    }
}
