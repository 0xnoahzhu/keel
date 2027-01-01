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

/// All states of the `Settings › About` software update panel (`sample/about/FEATURE-SPEC.md`, `A192`, `A193`).
public enum ReleaseUpdateState: Sendable, Hashable {
    case idle(lastCheckedAt: Date?)
    case checking
    case upToDate(checkedAt: Date)
    case available(ReleaseInfo)
    case offline
    case downloading(ReleaseInfo, percent: Int)
    /// Downloaded and proved; waits for the user to confirm before Keel restarts (`A236`).
    case ready(ReleaseInfo)
    case reopening(ReleaseInfo)
    /// Update was pressed and nothing was changed; the exact reason stands in the log (`A193`).
    case refused(ReleaseInfo, ReleaseRefusal)

    public var release: ReleaseInfo? {
        switch self {
        case .available(let info), .downloading(let info, _), .ready(let info), .reopening(let info), .refused(let info, _):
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
        case .idle, .upToDate, .available, .offline, .ready, .refused:
            return false
        }
    }
}

/// Complete localized presentation of the `Settings › About` page (`A192`).
public struct AboutPagePresentation: Sendable, Hashable {
    public enum PrimaryAction: Sendable, Hashable {
        case check
        case openRelease(URL)
        /// Downloads and proves the new version (`A193`, `A236`).
        case install
        /// Hands over the ready version and restarts Keel (`A236`).
        case restart
    }

    public let appName: String
    public let iconAccessibilityLabel: String
    public let versionText: String
    public let statusText: String?
    /// The longest words the line of the state and the button can have: their places stay when the state changes.
    public let statusRoom: [String]
    public let buttonRoom: [String]
    public let buttonTitle: String
    public let isButtonPrimary: Bool
    public let isButtonEnabled: Bool
    public let primaryAction: PrimaryAction
    /// Warning shown only when updating will close Keel and unsent order drafts exist.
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
            primaryAction = willCloseOnUpdate ? .install : .openRelease(release.pageURL)

        case .offline:
            statusText = localizer.string("about.offline")
            buttonTitle = localizer.string("about.tryAgain")
            isButtonPrimary = false
            isButtonEnabled = true
            primaryAction = .check

        case .downloading(_, let percent):
            let clamped = min(100, max(0, percent))
            statusText = localizer.slotted("about.downloading", ["p": "\(clamped)"])
            buttonTitle = localizer.string("about.update")
            isButtonPrimary = false
            isButtonEnabled = false
            primaryAction = .install

        case .ready(let release):
            statusText = localizer.slotted("about.ready", ["v": release.version.displayString])
            buttonTitle = localizer.string("about.restart")
            isButtonPrimary = true
            isButtonEnabled = true
            primaryAction = .restart

        case .reopening:
            statusText = localizer.string("about.reopening")
            buttonTitle = localizer.string("about.restart")
            isButtonPrimary = false
            isButtonEnabled = false
            primaryAction = .restart

        case .refused(let release, let refusal):
            let key = switch refusal {
            case .notVerified: "about.notVerified"
            case .noSpace: "about.noSpace"
            case .notAllowed: "about.notAllowed"
            }
            statusText = localizer.slotted(key, ["v": release.version.displayString])
            buttonTitle = localizer.string("about.tryAgain")
            isButtonPrimary = false
            isButtonEnabled = true
            primaryAction = .install
        }

        let anyVersion = (state.release?.version ?? currentVersion).displayString
        let anotherDay = ReleaseCheckTimeFormat.timeText(for: now.addingTimeInterval(-86_400), now: now, localizer: localizer)
        let statusRoom = [
            statusText, localizer.string("about.offline"), localizer.slotted("about.upToDateOn", ["t": anotherDay]),
            localizer.slotted("about.availableSize", ["v": anyVersion, "size": state.release?.formattedSize ?? "88.8 MB"]),
            localizer.slotted("about.ready", ["v": anyVersion]),
            localizer.slotted("about.notVerified", ["v": anyVersion]), localizer.slotted("about.noSpace", ["v": anyVersion]),
            localizer.string("about.notAllowed")
        ].compactMap(\.self)
        let buttonRoom = ["about.check", "about.tryAgain", "about.update", "about.restart"].map { localizer.string($0) }

        // Belongs to the button that closes Keel: shown when ready and while downloading as the next step, not in plain available (`A236`).
        // A button that only opens the browser closes nothing.
        let closesKeel = switch state {
        case .downloading, .ready: willCloseOnUpdate
        case .idle, .checking, .upToDate, .available, .offline, .reopening, .refused: false
        }
        let lostOrdersWarning: String?
        if closesKeel, unsentOrderDraftCount > 0 {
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
            statusRoom: statusRoom,
            buttonRoom: buttonRoom,
            buttonTitle: buttonTitle,
            isButtonPrimary: isButtonPrimary,
            isButtonEnabled: isButtonEnabled,
            primaryAction: primaryAction,
            lostOrdersWarning: lostOrdersWarning,
            releaseNotesTitle: releaseNotesTitle,
            releaseNotes: releaseNotes,
            allVersionsTitle: localizer.string("about.allVersions"),
            allVersionsURL: ReleaseHostPolicy.allReleasesPageURL,
            copyrightText: localizer.slotted("about.copyright", ["year": String(Calendar(identifier: .gregorian).component(.year, from: now))])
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
    /// What the page shows: an update that is under way or was refused goes before what a check says.
    public var state: ReleaseUpdateState { updateState ?? checkState }
    private var checkState: ReleaseUpdateState = .idle(lastCheckedAt: nil)
    private var updateState: ReleaseUpdateState?
    public private(set) var cache = ReleaseCheckCache()
    public private(set) var rateLimitedUntil: Date?
    /// Whether this Keel can put a new version in place itself (`A193`). A copy signed ad hoc cannot: its Update opens the release on GitHub.
    public var willCloseOnUpdate: Bool = false
    /// Quits Keel the way the menu does. `AppDelegate` sets it.
    public var quitKeel: (@MainActor () -> Void)?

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
    /// Only an ordinary Keel has one (`AppDelegate`); tests hand in theirs.
    var installer: (any ReleaseInstalling)?
    private var updateTask: Task<Void, Never>?
    private var isDiscardingReady = false
    private var placeToReturnTo: ReleaseCheckCache.PlaceToReturnTo?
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
        log: KeelLog = .silent,
        installer: (any ReleaseInstalling)? = nil
    ) {
        self.currentVersion = currentVersion
        self.installer = installer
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
            if loaded.placeToReturnTo != nil {
                // Used by this start alone.
                self.placeToReturnTo = loaded.placeToReturnTo
                loaded.placeToReturnTo = nil
                await self.cacheStore.save(loaded)
            }
            if let release = loaded.availableRelease {
                if release.version > self.currentVersion {
                    self.cache = loaded
                    self.checkState = .available(release)
                } else {
                    // The running version has caught up to or passed the cached release.
                    loaded.availableRelease = nil
                    self.cache = loaded
                    self.checkState = .idle(lastCheckedAt: loaded.lastCheckedAt)
                    await self.cacheStore.save(loaded)
                }
            } else {
                self.cache = loaded
                self.checkState = .idle(lastCheckedAt: loaded.lastCheckedAt)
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
        askWhetherItCanInstall()
    }

    private func askWhetherItCanInstall() {
        guard let installer, !willCloseOnUpdate else { return }
        Task { @MainActor [weak self] in
            guard await installer.canInstall(), let self else { return }
            self.willCloseOnUpdate = true
            self.notifyChanged()
        }
    }

    public func stop() {
        isRunning = false
        isSleeping = false
        scheduledTask?.cancel()
        scheduledTask = nil
        inFlightTask?.cancel()
        inFlightTask = nil
        inFlightIsManual = false
        updateTask?.cancel()
        updateTask = nil
        pendingNoticeRelease = nil
        if case .ready = updateState {
            updateState = nil
            installer?.discard()
        }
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
        if case .refused = updateState {
            updateState = nil
            notifyChanged()
        }
        switch checkState {
        case .upToDate, .offline:
            checkState = restingState()
            notifyChanged()
        case .idle, .checking, .available, .downloading, .ready, .reopening, .refused:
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
            // A release without an archive is opened in the browser.
            willCloseOnUpdate: willCloseOnUpdate && installer != nil && state.release?.package != nil
        )
    }

    /// Primary button press on `Settings › About`. A Keel that cannot put a new version in place itself opens the release on GitHub.
    public func pressPrimaryAction() {
        switch state {
        case .available(let release):
            if willCloseOnUpdate, installer != nil, release.package != nil {
                update(to: release)
            } else {
                openLink(release.pageURL, reason: "update")
            }
        case .ready(let release):
            restartToUpdate(release)
        case .refused(let release, _):
            tryAgain(release)
        case .idle, .upToDate, .offline:
            startManualCheck()
        case .checking, .downloading, .reopening:
            break
        }
    }

    // MARK: Putting a new version in place (`A193`, `A236`)

    /// Downloads and proves the new version, then waits in `.ready` until the person confirms. A second press finds the first one at work.
    private func update(to release: ReleaseInfo) {
        guard updateTask == nil, let installer else { return }
        updateState = .downloading(release, percent: 0)
        notifyChanged()
        let tell: @Sendable (Int) -> Void = { [weak self] percent in
            Task { @MainActor [weak self] in self?.downloaded(percent, of: release) }
        }
        updateTask = Task { @MainActor [weak self] in
            do {
                try await installer.prepare(release, progress: tell)
                try Task.checkCancellation()
                self?.becameReady(release)
            } catch {
                guard !Task.isCancelled else { return }
                self?.updateEnded(with: error, release)
            }
        }
    }

    private func downloaded(_ percent: Int, of release: ReleaseInfo) {
        guard case .downloading(release, let before) = updateState, percent > before else { return }
        updateState = .downloading(release, percent: percent)
        notifyChanged()
    }

    private func becameReady(_ release: ReleaseInfo) {
        updateTask = nil
        updateState = .ready(release)
        log.write(.do, "update-ready", ["version": release.version.displayString])
        notifyChanged()
    }

    /// The person pressed Restart to Update: hand over the proved version and close Keel (`A236`).
    private func restartToUpdate(_ release: ReleaseInfo) {
        guard updateTask == nil, !isDiscardingReady, installer != nil, store != nil else { return }
        updateState = .reopening(release)
        notifyChanged()
        updateTask = Task { @MainActor [weak self] in
            await self?.closeAndHandOver(release)
        }
    }

    /// The new version lies ready beside this one. From here on Keel only closes.
    private func closeAndHandOver(_ release: ReleaseInfo) async {
        guard let installer, let store else {
            updateTask = nil
            return
        }
        if updateState != .reopening(release) {
            updateState = .reopening(release)
            notifyChanged()
        }
        do {
            try await installer.handOver(release)
        } catch {
            return updateEnded(with: error, release)
        }
        guard !Task.isCancelled else {
            updateTask = nil
            installer.stayOpen()
            return
        }
        let place = store.navigation
        cache.placeToReturnTo = .init(page: place.page.rawValue, symbol: place.activeSymbol, tradeSubView: place.tradeSubView.rawValue)
        await cacheStore.save(cache)
        updateTask = nil
        quitKeel?()
    }

    private func updateEnded(with error: any Error, _ release: ReleaseInfo) {
        updateTask = nil
        switch error as? ReleaseInstallError {
        case .connection:
            updateState = nil
            checkState = isSettingsWindowOpen ? .offline : restingState()
        case .refused(let refusal, _):
            updateState = .refused(release, refusal)
        case nil:
            log.failed("update", error)
            updateState = .refused(release, .notVerified)
        }
        notifyChanged()
    }

    /// Asks GitHub anew, since the release may have been put right, and goes on when the same version is still the one to have.
    private func tryAgain(_ release: ReleaseInfo) {
        Task { @MainActor [weak self] in
            guard let self, self.updateTask == nil else { return }
            self.cache.etag = nil
            await self.checkNow(isManual: true)
            guard case .available(let found) = self.state, found.version == release.version else { return }
            self.pressPrimaryAction()
        }
    }

    /// The person is asked before quitting, because an order is on its way, and Keel stays open: nothing is changed. Gives back the version
    /// that waits, for `quitAfterAll`; `nil` when Keel was not closing for an update.
    public func quitWasCalledOff() -> ReleaseInfo? {
        guard case .reopening(let release) = updateState else { return nil }
        installer?.stayOpen()
        updateState = .ready(release)
        cache.placeToReturnTo = nil
        log.write(.do, "update-waits", ["version": release.version.displayString])
        notifyChanged()
        Task { await cacheStore.save(cache) }
        return release
    }

    /// The person answered that question with Quit: the version that lay ready is put in place after all.
    public func quitAfterAll(for release: ReleaseInfo) {
        guard updateTask == nil else { return }
        guard case .ready(let ready) = updateState, ready == release else {
            quitKeel?()
            return
        }
        restartToUpdate(release)
    }

    /// Keel ends now, its files are written: the helper may begin, or a ready unconfirmed copy is thrown away.
    public func keelIsClosing() {
        if case .ready = updateState {
            updateState = nil
        }
        installer?.closingInOrder()
    }

    /// Where the person was before an update; asked for once.
    func takePlaceToReturnTo() -> ReleaseCheckCache.PlaceToReturnTo? {
        defer { placeToReturnTo = nil }
        return placeToReturnTo
    }

    /// Keel was opened by the helper of an update: the log gets what came of it, and the page About a refusal. The bell says nothing.
    public func arrived(_ arrival: ReleaseArrival) {
        log.write(arrival.failure == nil ? .app : .fault, arrival.failure == nil ? "update-done" : "update-put-back", [
            "from": arrival.from.displayString, "to": arrival.to.displayString, "why": arrival.failure
        ])
        if let refusal = arrival.refusal, let release = cache.availableRelease, release.version == arrival.to {
            updateState = .refused(release, refusal)
            notifyChanged()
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
        switch updateState {
        case .downloading, .reopening:
            // An update is under way: the next look comes in four hours, should Keel still be open.
            if !isManual { scheduleAutomaticCheck(afterSeconds: Self.checkIntervalSeconds) }
            return
        case .refused where isManual:
            updateState = nil
        default: break
        }

        if let existing = inFlightTask {
            if isManual, !inFlightIsManual {
                inFlightIsManual = true
                checkState = .checking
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

    /// Preview/test-only state override (used by snapshots and unit tests to inspect every state, including Downloading, Ready and Opening again).
    public func setStateForPreview(_ next: ReleaseUpdateState) {
        switch next {
        case .downloading, .ready, .reopening, .refused: updateState = next
        case .idle, .checking, .upToDate, .available, .offline: (checkState, updateState) = (next, nil)
        }
        notifyChanged()
    }

    private func discardReadyIfNeeded() async {
        guard case .ready(let ready) = updateState else { return }
        isDiscardingReady = true
        defer { isDiscardingReady = false }
        if let installer {
            await Task.detached(priority: .utility) { installer.discard() }.value
        }
        if case .ready(let current) = updateState, current == ready {
            updateState = nil
        }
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
        case .idle, .checking, .available, .downloading, .ready, .reopening, .refused:
            return false
        }
    }

    private func applyNoNewVersion(checkedAt: Date, wasManual: Bool, stateBeforeCheck: ReleaseUpdateState) {
        if wasManual, !closedSettingsDuringCheck {
            checkState = .upToDate(checkedAt: checkedAt)
            notifyChanged()
            return
        }
        if !wasManual, keepsManualAnswerInOpenWindow(stateBeforeCheck) {
            return
        }
        let next = restingState()
        if checkState != next {
            checkState = next
            notifyChanged()
        }
    }

    private func applyCheckFailure(wasManual: Bool, stateBeforeCheck: ReleaseUpdateState) {
        if wasManual, !closedSettingsDuringCheck {
            checkState = .offline
            notifyChanged()
            return
        }
        if !wasManual, keepsManualAnswerInOpenWindow(stateBeforeCheck) {
            checkState = stateBeforeCheck
            return
        }
        let next = restingState()
        if checkState != next {
            checkState = next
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
        let stateBeforeCheck = checkState
        closedSettingsDuringCheck = false
        inFlightIsManual = initialIsManual
        if inFlightIsManual {
            checkState = .checking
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
            checkState = closedSettingsDuringCheck ? restingState() : stateBeforeCheck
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
                if case .ready(let ready) = updateState, ready.version != cached.version {
                    await discardReadyIfNeeded()
                }
                await cacheStore.save(cache)
                checkState = .available(cached)
                notifyChanged()
                await handleAvailableRelease(cached, isManual: wasManual)
            } else {
                await discardReadyIfNeeded()
                cache.availableRelease = nil
                await cacheStore.save(cache)
                applyNoNewVersion(checkedAt: finishedAt, wasManual: wasManual, stateBeforeCheck: stateBeforeCheck)
            }
            scheduleAutomaticCheck(afterSeconds: Self.checkIntervalSeconds, from: finishedAt)

        case 404:
            // 404 = no release published yet = up to date.
            await discardReadyIfNeeded()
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
                    // A refusal was said of the version before it.
                    if case .refused(let refused, _) = updateState, refused.version != release.version { updateState = nil }
                    // A ready copy of another version is thrown away; the same version stays ready (`A236`).
                    if case .ready(let ready) = updateState, ready.version != release.version {
                        await discardReadyIfNeeded()
                    }
                    cache.availableRelease = release
                    await cacheStore.save(cache)
                    checkState = .available(release)
                    notifyChanged()
                    await handleAvailableRelease(release, isManual: wasManual)
                } else {
                    await discardReadyIfNeeded()
                    cache.availableRelease = nil
                    await cacheStore.save(cache)
                    applyNoNewVersion(checkedAt: finishedAt, wasManual: wasManual, stateBeforeCheck: stateBeforeCheck)
                }

            case .ignored(let reason):
                await discardReadyIfNeeded()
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
        if case .ready(let ready) = updateState, ready.version == release.version { return }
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
