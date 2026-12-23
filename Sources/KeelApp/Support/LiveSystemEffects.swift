import AppKit
import Foundation
import KeelCore
import KeelDomain
import KeelStorage
@preconcurrency import UserNotifications

// MARK: - Sound Cue Mapping & Anti-Overlap Playback Gate (`PLAN.md` A16 §1, `LOCK-SPEC.md` §7)

/// Declarative macOS system sound plan for each `KeelSoundCue`.
///
/// Pure value type so unit tests verify every cue's sound selection, distinctness, and two-click lock/unlock
/// cadence without playing audio on the host Mac (`RULES.md` Rule 15).
public struct SoundCueSpec: Sendable, Hashable {
    public let cue: KeelSoundCue
    public let soundNames: [String]
    public let interClickDelay: Duration

    public init(cue: KeelSoundCue, soundNames: [String], interClickDelay: Duration = .zero) {
        self.cue = cue
        self.soundNames = soundNames
        self.interClickDelay = interClickDelay
    }

    public var isTwoSoftClicks: Bool {
        soundNames.count == 2 && interClickDelay > .zero
    }

    /// Maps every `KeelSoundCue` to short built-in macOS `NSSound(named:)` cues that are easy to tell apart:
    /// fills, alerts, and rejections never sound alike, and locking/unlocking are two mirrored soft clicks (`LOCK-SPEC.md` §7).
    public static func spec(for cue: KeelSoundCue) -> SoundCueSpec {
        switch cue {
        case .fill:
            return SoundCueSpec(cue: .fill, soundNames: ["Glass"])
        case .order:
            return SoundCueSpec(cue: .order, soundNames: ["Morse"])
        case .reject:
            return SoundCueSpec(cue: .reject, soundNames: ["Basso"])
        case .priceAlert:
            return SoundCueSpec(cue: .priceAlert, soundNames: ["Ping"])
        case .optionRisk:
            return SoundCueSpec(cue: .optionRisk, soundNames: ["Sosumi"])
        case .connectionLost:
            return SoundCueSpec(cue: .connectionLost, soundNames: ["Funk"])
        case .marginWarning:
            return SoundCueSpec(cue: .marginWarning, soundNames: ["Submarine"])
        case .systemNotice:
            return SoundCueSpec(cue: .systemNotice, soundNames: ["Bottle"])
        case .lock:
            return SoundCueSpec(cue: .lock, soundNames: ["Pop", "Tink"], interClickDelay: .milliseconds(110))
        case .unlock:
            return SoundCueSpec(cue: .unlock, soundNames: ["Tink", "Pop"], interClickDelay: .milliseconds(110))
        }
    }
}

/// Pure playback concurrency gate guaranteeing a sound that is currently playing is never started again on top of itself (`PLAN.md` A16 §1).
public struct SoundPlaybackGate: Sendable, Hashable {
    public private(set) var activeCues: Set<KeelSoundCue> = []
    public private(set) var activeSoundNames: Set<String> = []

    public init() {}

    public func canStart(
        _ cue: KeelSoundCue,
        spec: SoundCueSpec? = nil,
        currentlyPlayingSystemSounds: Set<String> = []
    ) -> Bool {
        let resolved = spec ?? SoundCueSpec.spec(for: cue)
        guard !resolved.soundNames.isEmpty else { return false }
        if activeCues.contains(cue) {
            return false
        }
        if !activeSoundNames.isDisjoint(with: resolved.soundNames) {
            return false
        }
        if !currentlyPlayingSystemSounds.isDisjoint(with: resolved.soundNames) {
            return false
        }
        return true
    }

    @discardableResult
    public mutating func tryBegin(
        _ cue: KeelSoundCue,
        spec: SoundCueSpec? = nil,
        currentlyPlayingSystemSounds: Set<String> = []
    ) -> Bool {
        let resolved = spec ?? SoundCueSpec.spec(for: cue)
        guard canStart(cue, spec: resolved, currentlyPlayingSystemSounds: currentlyPlayingSystemSounds) else {
            return false
        }
        activeCues.insert(cue)
        for name in resolved.soundNames {
            activeSoundNames.insert(name)
        }
        return true
    }

    public mutating func finish(_ cue: KeelSoundCue) {
        activeCues.remove(cue)
        activeSoundNames = Set(activeCues.flatMap { SoundCueSpec.spec(for: $0).soundNames })
    }
}

// MARK: - macOS Notification Payload & Permission Policy (`PLAN.md` A16 §2)

/// Pure representation of an outbound `UNNotificationRequest` built from `SystemNotificationRequest` so tests verify
/// every notification kind's content, replacement ID, interruption level, and click routing without `UNUserNotificationCenter`.
public struct MacOSNotificationPayload: Sendable, Hashable {
    public let identifier: String
    public let inAppNotificationId: String
    public let title: String
    public let body: String
    public let kind: NotificationKind
    public let threadIdentifier: String
    public let categoryIdentifier: String
    public let isTimeSensitive: Bool
    public let playsBannerSound: Bool
    public let actionIdentifiers: [String]
    public let userInfo: [String: String]

    /// The category names the buttons of a notice; one without buttons has the category of its kind, which offers none.
    public static func categoryIdentifier(for kind: NotificationKind, actions: [AlertPostFireAction]) -> String {
        actions.isEmpty ? "keel.category.\(kind.rawValue)" : NoticeButtonSet.id(for: actions)
    }

    public static func make(from request: SystemNotificationRequest) -> MacOSNotificationPayload {
        let actions = request.actions.map(\.rawValue)
        let category = categoryIdentifier(for: request.kind, actions: request.actions)
        var info: [String: String] = [
            SystemNotificationIds.inAppNotificationIdUserInfoKey: request.inAppNotificationId,
            SystemNotificationIds.notificationKindUserInfoKey: request.kind.rawValue
        ]
        info[SystemNotificationIds.accountUserInfoKey] = request.account?.text
        return MacOSNotificationPayload(
            identifier: request.id,
            inAppNotificationId: request.inAppNotificationId,
            title: request.title,
            body: request.body,
            kind: request.kind,
            threadIdentifier: "keel.thread.\(request.kind.rawValue)",
            categoryIdentifier: category,
            isTimeSensitive: request.isTimeSensitive,
            playsBannerSound: false,
            actionIdentifiers: actions,
            userInfo: info
        )
    }
}

/// Moment at which notification authorization is evaluated (`PLAN.md` A16 §2).
public enum NotificationPermissionTrigger: Sendable, Hashable {
    case appLaunch
    case firstNotificationPost
    case userToggledSendToMacOS(isOn: Bool)
}

/// Pure rules deciding when macOS is prompted for notification permission (`PLAN.md` A16 §2: never at launch).
public enum NotificationPermissionPolicy {
    public static func shouldPromptMacOS(
        trigger: NotificationPermissionTrigger,
        currentState: NotificationPermissionState
    ) -> Bool {
        switch trigger {
        case .appLaunch:
            return false
        case .firstNotificationPost:
            return currentState == .notDetermined
        case .userToggledSendToMacOS(let isOn):
            return isOn && currentState == .notDetermined
        }
    }

    public static func mapAuthorizationStatus(_ status: UNAuthorizationStatus) -> NotificationPermissionState {
        switch status {
        case .notDetermined:
            return .notDetermined
        case .denied:
            return .denied
        case .authorized, .provisional, .ephemeral:
            return .authorized
        @unknown default:
            return .denied
        }
    }
}

// MARK: - Dock Badge & Graceful Quit Decisions (`PLAN.md` A16 §2, Quit)

/// How the Dock badge is written.
public enum LiveEffectDecisions {
    /// Formats the Dock tile unread badge (`nil` clears the badge when `unreadCount <= 0`; never shows prices or balances).
    public static func dockBadgeLabel(forUnreadCount unreadCount: Int) -> String? {
        unreadCount > 0 ? String(unreadCount) : nil
    }
}

/// Result of a graceful application quit sequence (`PLAN.md` A16 Quit).
public struct WorkspaceTerminationOutcome: Sendable, Hashable {
    public let writesCompletedBeforeTimeout: Bool
    public let brokerDisconnected: Bool

    public init(writesCompletedBeforeTimeout: Bool, brokerDisconnected: Bool) {
        self.writesCompletedBeforeTimeout = writesCompletedBeforeTimeout
        self.brokerDisconnected = brokerDisconnected
    }
}

/// Coordinates waiting up to 2 seconds for in-flight `DiskStore` writes before tearing down windows and disconnecting `broker`.
public enum WorkspaceTerminationCoordinator {
    public static let defaultMaxWriteWait: Duration = .seconds(2)

    @MainActor
    @discardableResult
    public static func performTermination(
        store: KeelStore?,
        windowController: MainWindowController?,
        maxWriteWait: Duration = defaultMaxWriteWait
    ) async -> WorkspaceTerminationOutcome {
        guard let store else {
            await windowController?.shutdown()
            return WorkspaceTerminationOutcome(writesCompletedBeforeTimeout: true, brokerDisconnected: true)
        }
        let finishedWrites = await store.waitForPendingWrites(maxWait: maxWriteWait)
        await windowController?.shutdown()
        await store.shutdown()
        let conn = await store.broker.connectionState()
        return WorkspaceTerminationOutcome(
            writesCompletedBeforeTimeout: finishedWrites,
            brokerDisconnected: conn == .disconnected
        )
    }
}

// MARK: - Live Production `SystemEffects` Implementations (Interactive App Only; Never Used in Tests per Rule 15)

/// Live macOS `NSSound(named:)` output honoring `SoundCueSpec` and `SoundPlaybackGate`.
@MainActor
public final class LiveSoundOutput: NSObject, SoundOutput, NSSoundDelegate {
    private var gate = SoundPlaybackGate()
    private var activeContinuations: [ObjectIdentifier: CheckedContinuation<Void, Never>] = [:]
    private var retainedSounds: [ObjectIdentifier: NSSound] = [:]

    override public init() {
        super.init()
    }

    @MainActor public func play(_ cue: KeelSoundCue) async {
        let spec = SoundCueSpec.spec(for: cue)
        let sysPlaying = Set(
            spec.soundNames.filter { NSSound(named: NSSound.Name($0))?.isPlaying == true }
        )
        guard gate.tryBegin(cue, spec: spec, currentlyPlayingSystemSounds: sysPlaying) else {
            return
        }
        defer {
            gate.finish(cue)
        }

        for (index, name) in spec.soundNames.enumerated() {
            if index > 0, spec.interClickDelay > .zero {
                try? await ContinuousClock().sleep(for: spec.interClickDelay)
            }
            await playSingleSystemSound(named: name)
        }
    }

    private func playSingleSystemSound(named name: String) async {
        guard let template = NSSound(named: NSSound.Name(name)), !template.isPlaying else {
            return
        }
        let soundInstance = (template.copy() as? NSSound) ?? template
        let key = ObjectIdentifier(soundInstance)
        soundInstance.delegate = self
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            retainedSounds[key] = soundInstance
            activeContinuations[key] = continuation
            if !soundInstance.play() {
                retainedSounds.removeValue(forKey: key)
                if let cont = activeContinuations.removeValue(forKey: key) {
                    cont.resume()
                }
            }
        }
    }

    public func sound(_ sound: NSSound, didFinishPlaying flag: Bool) {
        _ = flag
        let key = ObjectIdentifier(sound)
        retainedSounds.removeValue(forKey: key)
        if let cont = activeContinuations.removeValue(forKey: key) {
            cont.resume()
        }
    }
}

/// Live macOS `UNUserNotificationCenter` & Dock badge adapter (`PLAN.md` A16 §2).
///
/// Never requests macOS permission at launch; asks only on the first `post(_:)` or when the user enables `Send to macOS`.
@MainActor
public final class LiveUserNotifier: NSObject, UserNotifier, UNUserNotificationCenterDelegate {
    private let onAnswer: (@MainActor @Sendable (NoticeAnswer) -> Void)?
    private var hasConfiguredCenter = false
    private let log: KeelLog

    public init(log: KeelLog = .silent, onAnswer: (@MainActor @Sendable (NoticeAnswer) -> Void)? = nil) {
        self.log = log
        self.onAnswer = onAnswer
        super.init()
        configureCenterDelegateIfAvailable()
    }

    private var notificationCenterIfBundled: UNUserNotificationCenter? {
        guard let bundleId = Bundle.main.bundleIdentifier, !bundleId.isEmpty else {
            return nil
        }
        return UNUserNotificationCenter.current()
    }

    private func configureCenterDelegateIfAvailable() {
        guard !hasConfiguredCenter, let center = notificationCenterIfBundled else {
            return
        }
        hasConfiguredCenter = true
        center.delegate = self
    }

    @MainActor public func permissionState() async -> NotificationPermissionState {
        configureCenterDelegateIfAvailable()
        guard let center = notificationCenterIfBundled else {
            return .denied
        }
        let status = await center.notificationSettings().authorizationStatus
        return NotificationPermissionPolicy.mapAuthorizationStatus(status)
    }

    /// macOS answers `notSupported` for an app that is signed without `com.apple.developer.usernotifications.time-sensitive`.
    @MainActor public func canBeTimeSensitive() async -> Bool {
        configureCenterDelegateIfAvailable()
        guard let center = notificationCenterIfBundled else { return false }
        return await center.notificationSettings().timeSensitiveSetting != .notSupported
    }

    @MainActor public func requestPermissionIfNeeded() async -> NotificationPermissionState {
        configureCenterDelegateIfAvailable()
        guard let center = notificationCenterIfBundled else {
            return .denied
        }
        let current = await permissionState()
        guard NotificationPermissionPolicy.shouldPromptMacOS(
            trigger: .userToggledSendToMacOS(isOn: true),
            currentState: current
        ) else {
            return current
        }
        let granted = await log.attempt("ask macOS for notifications") {
            try await center.requestAuthorization(options: [.alert, .badge])
        } ?? false
        if granted {
            return .authorized
        }
        return await permissionState()
    }

    @MainActor public func post(_ request: SystemNotificationRequest) async {
        configureCenterDelegateIfAvailable()
        guard let center = notificationCenterIfBundled else {
            return
        }
        var permission = await permissionState()
        if NotificationPermissionPolicy.shouldPromptMacOS(
            trigger: .firstNotificationPost,
            currentState: permission
        ) {
            let granted = await log.attempt("ask macOS for notifications") {
                try await center.requestAuthorization(options: [.alert, .badge])
            } ?? false
            permission = granted ? .authorized : (await permissionState())
        }
        guard permission == .authorized else {
            log.write(.do, "macos-notification", ["result": "refused", "of": request.id, "why": "permission \(permission)"])
            return
        }

        let payload = MacOSNotificationPayload.make(from: request)
        let content = UNMutableNotificationContent()
        content.title = payload.title
        content.body = payload.body
        content.threadIdentifier = payload.threadIdentifier
        content.categoryIdentifier = payload.categoryIdentifier
        content.interruptionLevel = payload.isTimeSensitive ? .timeSensitive : .active
        content.sound = nil
        content.userInfo = payload.userInfo

        let unRequest = UNNotificationRequest(
            identifier: payload.identifier,
            content: content,
            trigger: nil
        )
        do {
            try await center.add(unRequest)
            log.write(.do, "macos-notification", ["result": "done", "of": request.id])
        } catch {
            log.failed("hand a notification to macOS", error)
        }
    }

    @MainActor public func removeDelivered(ids: [String]) async {
        guard !ids.isEmpty else { return }
        configureCenterDelegateIfAvailable()
        guard let center = notificationCenterIfBundled else {
            return
        }
        center.removeDeliveredNotifications(withIdentifiers: ids)
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }

    /// The buttons of 3.6 as macOS wants them. `Move Level…` brings Keel forward, where its field is; the others work behind.
    public static func categories(of sets: [NoticeButtonSet]) -> Set<UNNotificationCategory> {
        Set(sets.map { set in
            UNNotificationCategory(
                identifier: set.id,
                actions: set.buttons.map {
                    UNNotificationAction(
                        identifier: $0.action.rawValue, title: $0.title, options: $0.action == .moveLevel ? [.foreground] : []
                    )
                },
                intentIdentifiers: []
            )
        })
    }

    @MainActor public func offerButtons(_ sets: [NoticeButtonSet]) async {
        configureCenterDelegateIfAvailable()
        notificationCenterIfBundled?.setNotificationCategories(Self.categories(of: sets))
    }

    @MainActor public func setBadgeCount(_ unreadCount: Int) async {
        let label = LiveEffectDecisions.dockBadgeLabel(forUnreadCount: unreadCount)
        if NSApplication.shared.activationPolicy() == .regular {
            NSApplication.shared.dockTile.badgeLabel = label
            NSApplication.shared.dockTile.display()
        }
    }

    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        _ = center
        _ = notification
        completionHandler([.banner, .list, .badge])
    }

    nonisolated public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        _ = center
        let req = response.notification.request
        let identifier = req.identifier
        let actionIdentifier = response.actionIdentifier
        var stringInfo: [String: String] = [:]
        for (rawKey, rawVal) in req.content.userInfo {
            if let k = rawKey as? String, let v = rawVal as? String {
                stringInfo[k] = v
            }
        }
        let answer = NoticeAnswer(
            actionIdentifier: actionIdentifier,
            isClick: actionIdentifier == UNNotificationDefaultActionIdentifier,
            notificationIdentifier: identifier,
            userInfo: stringInfo
        )
        completionHandler()
        guard let answer else { return }
        Task { @MainActor [weak self] in
            self?.onAnswer?(answer)
        }
    }
}

/// Live macOS `NSPasteboard.general` clipboard adapter (`PLAN.md` A16 §3).
public struct LivePasteboardOutput: PasteboardOutput, Sendable {
    public init() {}

    public func copyText(_ text: String) async {
        await MainActor.run {
            let pb = NSPasteboard.general
            pb.clearContents()
            _ = pb.setString(text, forType: .string)
        }
    }

    public func readText() async -> String? {
        await MainActor.run {
            NSPasteboard.general.string(forType: .string)
        }
    }
}

extension SystemEffects {
    /// Real macOS side effects (`NSSound`, `UNUserNotificationCenter`, `NSPasteboard.general` and `LocalAuthenticationBiometricAuth`) for
    /// the opened interactive app (`PLAN.md` A16). What the lock keeps goes into files in `lockFolder`, never into the Keychain (Rule 21).
    ///
    /// Never used in unit tests, `isHeadless`, or `--snapshot` runs (`RULES.md` Rule 15).
    @MainActor
    public static func live(
        lockFolder: URL,
        log: KeelLog = .silent,
        onAnswer: (@MainActor @Sendable (NoticeAnswer) -> Void)? = nil
    ) -> SystemEffects {
        SystemEffects(
            sound: LiveSoundOutput(),
            notifier: LiveUserNotifier(log: log, onAnswer: onAnswer),
            pasteboard: LivePasteboardOutput(),
            secretStore: FileSecretStore(folder: lockFolder),
            biometricAuth: LocalAuthenticationBiometricAuth()
        )
    }
}
