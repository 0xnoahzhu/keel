import Foundation
import Synchronization
import KeelDomain
import KeelStorage

/// Distinct in-app sound cues gated by `Settings › Notifications` and `Settings › Privacy and Security` (`RULES.md` Rule 15, `PLAN.md` §1.3).
public enum KeelSoundCue: String, Sendable, Hashable, Codable, CaseIterable {
    case fill
    case order
    case reject
    case priceAlert
    case optionRisk
    case connectionLost
    case marginWarning
    case systemNotice
    case lock
    case unlock
}

/// Abstract audio output sink so tests and `--snapshot` runs never emit sound on the host Mac (`RULES.md` Rule 15).
///
/// Runs on the caller's actor: a sink that has nothing to wait for has done its work when the call that starts it returns.
public protocol SoundOutput: Sendable {
    /// Returns when the sound has ended. Nobody waits for it but the desk of effects (`SystemEffectsDesk`).
    nonisolated(nonsending) func play(_ cue: KeelSoundCue) async
}

/// macOS Notification Center authorization state observed passively or after an explicit permission prompt (`PLAN.md` A16).
public enum NotificationPermissionState: String, Sendable, Hashable, Codable, CaseIterable {
    case notDetermined
    case authorized
    case denied
}

/// Pure identifier mapping between in-app `NotificationItem.id`s and macOS Notification Center replacement IDs (`PLAN.md` A16).
public enum SystemNotificationIds {
    public static let inAppNotificationIdUserInfoKey = "keelInAppNotificationId"
    public static let notificationKindUserInfoKey = "keelNotificationKind"
    public static let accountUserInfoKey = "keelAccount"

    /// Returns all macOS Notification Center identifiers that could hold a delivered banner for `inAppId`
    /// (both `inAppId` itself and, for `"alert-<ruleId>-<yyyymmdd>"`, the replacement key `"<ruleId>:<yyyymmdd>"`).
    public static func deliveredIdentifiers(forInAppId inAppId: String) -> [String] {
        var ids: [String] = [inAppId]
        let prefix = "alert-"
        if inAppId.hasPrefix(prefix), inAppId.count > prefix.count + 9 {
            let suffixDay = String(inAppId.suffix(8))
            let sepIdx = inAppId.index(inAppId.endIndex, offsetBy: -9)
            if inAppId[sepIdx] == "-", suffixDay.allSatisfy(\.isNumber) {
                let ruleStart = inAppId.index(inAppId.startIndex, offsetBy: prefix.count)
                let ruleId = String(inAppId[ruleStart..<sepIdx])
                if !ruleId.isEmpty {
                    ids.append("\(ruleId):\(suffixDay)")
                }
            }
        }
        return ids
    }

    /// Resolves the Keel in-app `NotificationItem.id` corresponding to a clicked macOS notification request.
    public static func inAppIdentifier(
        fromNotificationIdentifier identifier: String,
        userInfo: [String: String] = [:]
    ) -> String {
        if let explicit = userInfo[inAppNotificationIdUserInfoKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !explicit.isEmpty {
            return explicit
        }
        if identifier.count > 9 {
            let suffixDay = String(identifier.suffix(8))
            let sepIdx = identifier.index(identifier.endIndex, offsetBy: -9)
            if identifier[sepIdx] == ":", suffixDay.allSatisfy(\.isNumber) {
                let ruleId = String(identifier[..<sepIdx])
                if !ruleId.isEmpty {
                    return "alert-\(ruleId)-\(suffixDay)"
                }
            }
        }
        return identifier
    }
}

/// Outbound macOS Notification Center payload produced only when Keel is in the background (`LIQUID-GLASS-RULES.md` §9, `ALERTS.md` §3.7).
///
/// Carries no sensitive account balances or position quantities; when Keel is locked, symbols and prices are redacted.
public struct SystemNotificationRequest: Sendable, Hashable, Codable, Identifiable {
    /// Stable replacement identifier (`alertId + tradeDate` for alerts) so repeated fires update in place rather than stacking banners.
    public let id: String
    /// Corresponding Keel in-app `NotificationItem.id` opened when the user clicks the macOS notification (`PLAN.md` A16).
    public let inAppNotificationId: String
    public let title: String
    public let body: String
    public let kind: NotificationKind
    /// Whose it is; `nil` for what belongs to no account. A press on the notice acts in no other one (`KeelStore.turnsAwayNotice`).
    public let account: AccountNumber?
    public let isTimeSensitive: Bool
    public let actions: [AlertPostFireAction]
    public let timestamp: Date

    public init(
        id: String,
        inAppNotificationId: String? = nil,
        title: String,
        body: String,
        kind: NotificationKind,
        account: AccountNumber? = nil,
        isTimeSensitive: Bool = false,
        actions: [AlertPostFireAction] = [],
        timestamp: Date
    ) {
        self.id = id
        self.inAppNotificationId = inAppNotificationId ?? id
        self.title = title
        self.body = body
        self.kind = kind
        self.account = account
        self.isTimeSensitive = isTimeSensitive
        self.actions = actions
        self.timestamp = timestamp
    }
}

/// Abstract macOS Notification Center & Dock-badge sink (`RULES.md` Rule 15, `LIQUID-GLASS-RULES.md` §9).
public protocol UserNotifier: Sendable {
    nonisolated(nonsending) func post(_ request: SystemNotificationRequest) async
    nonisolated(nonsending) func removeDelivered(ids: [String]) async
    /// Sets the Dock unread count badge (`0` clears the badge; never displays stock prices or figures).
    nonisolated(nonsending) func setBadgeCount(_ unreadCount: Int) async
    /// Passively queries current macOS notification permission without ever prompting the user (`PLAN.md` A16).
    nonisolated(nonsending) func permissionState() async -> NotificationPermissionState
    /// Asks macOS for notification permission only when `.notDetermined` (called on first post or when turning `Send to macOS` on, never at launch).
    nonisolated(nonsending) func requestPermissionIfNeeded() async -> NotificationPermissionState
    /// Whether macOS lets notices of this app be Time Sensitive: only when the app is signed with the permission for it.
    nonisolated(nonsending) func canBeTimeSensitive() async -> Bool
    /// The buttons that notices of alerts can have, in the language of now (`NoticeButtons.swift`). They replace the earlier ones.
    nonisolated(nonsending) func offerButtons(_ sets: [NoticeButtonSet]) async
}

extension UserNotifier {
    public nonisolated(nonsending) func permissionState() async -> NotificationPermissionState {
        .authorized
    }

    public nonisolated(nonsending) func requestPermissionIfNeeded() async -> NotificationPermissionState {
        await permissionState()
    }

    public nonisolated(nonsending) func canBeTimeSensitive() async -> Bool { false }

    public nonisolated(nonsending) func offerButtons(_ sets: [NoticeButtonSet]) async {}
}

/// Abstract clipboard sink isolating tests and headless snapshots from the host macOS `NSPasteboard`.
public protocol PasteboardOutput: Sendable {
    func copyText(_ text: String) async
    func readText() async -> String?
}

/// Opens external web links in the user's browser; silent spy in tests and snapshots (`RULES.md` Rule 15, `A192`).
public protocol URLOpener: Sendable {
    @MainActor @discardableResult
    func open(_ url: URL) -> Bool
}

/// Aggregated host side-effect boundary injected into `KeelStore` (`RULES.md` Rule 15, `PLAN.md` §1.3).
public struct SystemEffects: Sendable {
    public let sound: any SoundOutput
    public let notifier: any UserNotifier
    public let pasteboard: any PasteboardOutput
    public let secretStore: any SecretStore
    public let biometricAuth: any BiometricAuth
    public let dockIcon: any DockIconOutput
    public let urlOpener: any URLOpener

    public init(
        sound: any SoundOutput,
        notifier: any UserNotifier,
        pasteboard: any PasteboardOutput = InMemoryPasteboardOutput(),
        secretStore: any SecretStore = InMemorySecretStore(),
        biometricAuth: any BiometricAuth = MockBiometricAuth(),
        dockIcon: any DockIconOutput = InMemoryDockIcon(),
        urlOpener: any URLOpener = SilentURLOpener()
    ) {
        self.sound = sound
        self.notifier = notifier
        self.pasteboard = pasteboard
        self.secretStore = secretStore
        self.biometricAuth = biometricAuth
        self.dockIcon = dockIcon
        self.urlOpener = urlOpener
    }

    /// Completely silent, zero-OS-side-effect bundle for unit tests and `--snapshot` mode (`RULES.md` Rule 15).
    public static func silent(
        sound: SilentSoundOutput = SilentSoundOutput(),
        notifier: SilentUserNotifier = SilentUserNotifier(),
        pasteboard: InMemoryPasteboardOutput = InMemoryPasteboardOutput(),
        secretStore: any SecretStore = InMemorySecretStore(),
        biometricAuth: MockBiometricAuth = MockBiometricAuth(),
        dockIcon: InMemoryDockIcon = InMemoryDockIcon(),
        urlOpener: SilentURLOpener = SilentURLOpener()
    ) -> SystemEffects {
        SystemEffects(
            sound: sound,
            notifier: notifier,
            pasteboard: pasteboard,
            secretStore: secretStore,
            biometricAuth: biometricAuth,
            dockIcon: dockIcon,
            urlOpener: urlOpener
        )
    }
}

// MARK: - Silent In-Memory Test & Snapshot Implementations (Rule 15)

/// Silent `SoundOutput` spy recording requested sound cues in memory without ever playing audio.
public final class SilentSoundOutput: SoundOutput, Sendable {
    private let recorded = Mutex<[KeelSoundCue]>([])

    public init() {}

    public var playedCues: [KeelSoundCue] {
        recorded.withLock { $0 }
    }

    public var playCount: Int {
        recorded.withLock { $0.count }
    }

    public nonisolated(nonsending) func play(_ cue: KeelSoundCue) async {
        recorded.withLock { $0.append(cue) }
    }

    public func reset() {
        recorded.withLock { $0.removeAll() }
    }
}

/// Silent `UserNotifier` spy recording notification requests and Dock badge updates in memory without touching `UNUserNotificationCenter`.
public final class SilentUserNotifier: UserNotifier, Sendable {
    private struct State: Sendable {
        var posted: [SystemNotificationRequest] = []
        var activeById: [String: SystemNotificationRequest] = [:]
        var removedIds: [String] = []
        var badgeCount: Int = 0
        var permission: NotificationPermissionState = .authorized
        var promptOutcome: NotificationPermissionState = .authorized
        var permissionRequestCount: Int = 0
        var buttonSets: [NoticeButtonSet] = []
        var canBeTimeSensitive = false
    }

    private let state: Mutex<State>

    public init(
        initialPermission: NotificationPermissionState = .authorized,
        promptOutcome: NotificationPermissionState = .authorized
    ) {
        self.state = Mutex(
            State(
                permission: initialPermission,
                promptOutcome: promptOutcome == .notDetermined ? .denied : promptOutcome
            )
        )
    }

    public var postedRequests: [SystemNotificationRequest] {
        state.withLock { $0.posted }
    }

    public var activeDeliveredById: [String: SystemNotificationRequest] {
        state.withLock { $0.activeById }
    }

    public var removedNotificationIds: [String] {
        state.withLock { $0.removedIds }
    }

    public var currentBadgeCount: Int {
        state.withLock { $0.badgeCount }
    }

    public var offeredButtonSets: [NoticeButtonSet] {
        state.withLock { $0.buttonSets }
    }

    public nonisolated(nonsending) func offerButtons(_ sets: [NoticeButtonSet]) async {
        state.withLock { $0.buttonSets = sets }
    }

    public func setCanBeTimeSensitive(_ can: Bool) {
        state.withLock { $0.canBeTimeSensitive = can }
    }

    public nonisolated(nonsending) func canBeTimeSensitive() async -> Bool {
        state.withLock { $0.canBeTimeSensitive }
    }

    public var permissionRequestCount: Int {
        state.withLock { $0.permissionRequestCount }
    }

    public var currentPermission: NotificationPermissionState {
        state.withLock { $0.permission }
    }

    public func setPermission(_ permission: NotificationPermissionState) {
        state.withLock { $0.permission = permission }
    }

    public func setPromptOutcome(_ outcome: NotificationPermissionState) {
        state.withLock { $0.promptOutcome = outcome == .notDetermined ? .denied : outcome }
    }

    public nonisolated(nonsending) func permissionState() async -> NotificationPermissionState {
        state.withLock { $0.permission }
    }

    public nonisolated(nonsending) func requestPermissionIfNeeded() async -> NotificationPermissionState {
        state.withLock { state in
            if state.permission == .notDetermined {
                state.permissionRequestCount += 1
                state.permission = state.promptOutcome
            }
            return state.permission
        }
    }

    public nonisolated(nonsending) func post(_ request: SystemNotificationRequest) async {
        state.withLock { state in
            if state.permission == .notDetermined {
                state.permissionRequestCount += 1
                state.permission = state.promptOutcome
            }
            guard state.permission == .authorized else { return }
            state.posted.append(request)
            state.activeById[request.id] = request
        }
    }

    public nonisolated(nonsending) func removeDelivered(ids: [String]) async {
        state.withLock { state in
            state.removedIds.append(contentsOf: ids)
            for id in ids {
                state.activeById.removeValue(forKey: id)
            }
        }
    }

    public nonisolated(nonsending) func setBadgeCount(_ unreadCount: Int) async {
        let clamped = max(0, unreadCount)
        state.withLock { $0.badgeCount = clamped }
    }

    public func reset() {
        state.withLock { $0 = State() }
    }
}

/// In-memory `PasteboardOutput` isolating tests and snapshots from `NSPasteboard`.
public final class InMemoryPasteboardOutput: PasteboardOutput, Sendable {
    private let storage = Mutex<String?>(nil)

    public init(initialText: String? = nil) {
        self.storage.withLock { $0 = initialText }
    }

    public func copyText(_ text: String) async {
        storage.withLock { $0 = text }
    }

    public func readText() async -> String? {
        storage.withLock { $0 }
    }
}

/// Silent `URLOpener` spy recording requested external URLs in memory without ever opening a browser (`RULES.md` Rule 15).
public final class SilentURLOpener: URLOpener, Sendable {
    private let opened = Mutex<[URL]>([])

    public init() {}

    public var openedURLs: [URL] {
        opened.withLock { $0 }
    }

    @MainActor @discardableResult
    public func open(_ url: URL) -> Bool {
        opened.withLock { $0.append(url) }
        return true
    }

    public func reset() {
        opened.withLock { $0.removeAll() }
    }
}
