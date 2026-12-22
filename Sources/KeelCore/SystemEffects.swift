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
public protocol SoundOutput: Sendable {
    func play(_ cue: KeelSoundCue) async
}

/// Outbound macOS Notification Center payload produced only when Keel is in the background (`LIQUID-GLASS-RULES.md` §9, `ALERTS.md` §3.7).
///
/// Carries no sensitive account balances or position quantities; when Keel is locked, symbols and prices are redacted.
public struct SystemNotificationRequest: Sendable, Hashable, Codable, Identifiable {
    /// Stable replacement identifier (`alertId + tradeDate` for alerts) so repeated fires update in place rather than stacking banners.
    public let id: String
    public let title: String
    public let body: String
    public let kind: NotificationKind
    public let isTimeSensitive: Bool
    public let actions: [AlertPostFireAction]
    public let timestamp: Date

    public init(
        id: String,
        title: String,
        body: String,
        kind: NotificationKind,
        isTimeSensitive: Bool = false,
        actions: [AlertPostFireAction] = [],
        timestamp: Date
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.kind = kind
        self.isTimeSensitive = isTimeSensitive
        self.actions = actions
        self.timestamp = timestamp
    }
}

/// Abstract macOS Notification Center & Dock-badge sink (`RULES.md` Rule 15, `LIQUID-GLASS-RULES.md` §9).
public protocol UserNotifier: Sendable {
    func post(_ request: SystemNotificationRequest) async
    func removeDelivered(ids: [String]) async
    /// Sets the Dock unread count badge (`0` clears the badge; never displays stock prices or figures).
    func setBadgeCount(_ unreadCount: Int) async
}

/// Abstract clipboard sink isolating tests and headless snapshots from the host macOS `NSPasteboard`.
public protocol PasteboardOutput: Sendable {
    func copyText(_ text: String) async
    func readText() async -> String?
}

/// Aggregated host side-effect boundary injected into `KeelStore` (`RULES.md` Rule 15, `PLAN.md` §1.3).
public struct SystemEffects: Sendable {
    public let sound: any SoundOutput
    public let notifier: any UserNotifier
    public let pasteboard: any PasteboardOutput
    public let secretStore: any SecretStore
    public let biometricAuth: any BiometricAuth

    public init(
        sound: any SoundOutput,
        notifier: any UserNotifier,
        pasteboard: any PasteboardOutput = InMemoryPasteboardOutput(),
        secretStore: any SecretStore = InMemorySecretStore(),
        biometricAuth: any BiometricAuth = MockBiometricAuth()
    ) {
        self.sound = sound
        self.notifier = notifier
        self.pasteboard = pasteboard
        self.secretStore = secretStore
        self.biometricAuth = biometricAuth
    }

    /// Completely silent, zero-OS-side-effect bundle for unit tests and `--snapshot` mode (`RULES.md` Rule 15).
    public static func silent(
        sound: SilentSoundOutput = SilentSoundOutput(),
        notifier: SilentUserNotifier = SilentUserNotifier(),
        pasteboard: InMemoryPasteboardOutput = InMemoryPasteboardOutput(),
        secretStore: InMemorySecretStore = InMemorySecretStore(),
        biometricAuth: MockBiometricAuth = MockBiometricAuth()
    ) -> SystemEffects {
        SystemEffects(
            sound: sound,
            notifier: notifier,
            pasteboard: pasteboard,
            secretStore: secretStore,
            biometricAuth: biometricAuth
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

    public func play(_ cue: KeelSoundCue) async {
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
    }

    private let state = Mutex(State())

    public init() {}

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

    public func post(_ request: SystemNotificationRequest) async {
        state.withLock { state in
            state.posted.append(request)
            state.activeById[request.id] = request
        }
    }

    public func removeDelivered(ids: [String]) async {
        state.withLock { state in
            state.removedIds.append(contentsOf: ids)
            for id in ids {
                state.activeById.removeValue(forKey: id)
            }
        }
    }

    public func setBadgeCount(_ unreadCount: Int) async {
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
