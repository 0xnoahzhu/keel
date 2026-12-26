import Foundation
import KeelDomain

/// Shared post-PIN key guard in front of every window of Keel (`A176`).
///
/// After an unlock by PIN, keyboard presses do nothing until the hand has rested for `restDuration` (0.3 s)
/// measured by the events' own timestamps, and never longer than `maxDuration` (1.0 s) after the unlock.
/// Keys already held down before the unlock, or pressed and held during the guard window, have their repeats
/// (`isRepeat == true`) swallowed until released or until a new non-repeat press arrives after the time window
/// ends (even past 1.0 s), and repeats never extend the rest interval. A non-repeat press (`isRepeat == false`)
/// proves the key was released beforehand even when macOS omits `.keyUp` (e.g. Command shortcuts or lost focus).
/// Command-Q alone always works.
///
/// Uses `clock` and `eventClockNow` only (no running timer, nothing written to disk) and writes one summary
/// log line (`unlock-keys-dropped`) with the dropped count only — never recording which keys were dropped.
@MainActor
public final class PostPinKeyGuard {
    public static let restDuration: TimeInterval = 0.3
    public static let maxDuration: TimeInterval = 1.0

    /// Tolerance for IEEE-754 rounding when subtracting epoch-sized timestamps.
    private static let comparisonEpsilon: TimeInterval = 1e-6

    public struct KeyEventInfo: Sendable {
        public let keyCode: UInt16
        public let timestamp: TimeInterval
        public let isRepeat: Bool
        public let isCommandQAlone: Bool

        public init(keyCode: UInt16, timestamp: TimeInterval, isRepeat: Bool, isCommandQAlone: Bool) {
            self.keyCode = keyCode
            self.timestamp = timestamp
            self.isRepeat = isRepeat
            self.isCommandQAlone = isCommandQAlone
        }
    }

    private struct ActiveWindow {
        let unlockedAt: TimeInterval
        let eventTimeAtUnlock: TimeInterval
        var lastSwallowedAt: TimeInterval?
    }

    private let clock: any KeelClock
    private let log: KeelLog

    /// Current time in the timebase used to stamp incoming key events (`ProcessInfo.processInfo.systemUptime` in live AppKit;
    /// tests stamping synthetic events on their own clock inject that clock here).
    public var eventClockNow: @MainActor () -> TimeInterval

    /// Keys seen going down before `arm()` without a matching `.keyUp` yet, so pre-unlock held keys are known at unlock.
    private var downKeyCodes: Set<UInt16> = []

    /// Active post-PIN rest/cap window (`nil` when inactive).
    private var window: ActiveWindow?

    /// Key codes whose press started before unlock or was swallowed during the window; only their repeats are blocked past the window.
    private var blockedHeldKeyCodes: Set<UInt16> = []

    /// Number of swallowed keyDown events for the current PIN unlock, logged at most once.
    private var droppedCount: Int = 0
    private var hasLoggedForCurrentUnlock: Bool = false

    /// Deduplicates the same `NSEvent` object if AppKit checks both `performKeyEquivalent` and `sendEvent`.
    private weak var lastSwallowedEvent: AnyObject?

    public init(
        clock: any KeelClock,
        log: KeelLog,
        eventClockNow: @escaping @MainActor () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.clock = clock
        self.log = log
        self.eventClockNow = eventClockNow
    }

    /// True while either the post-PIN time window is active or any held key remains blocked for repeats.
    public var isArmed: Bool {
        window != nil || !blockedHeldKeyCodes.isEmpty
    }

    /// Arms the guard immediately upon a successful unlock by PIN.
    public func arm() {
        flushLogIfNeeded()
        window = ActiveWindow(
            unlockedAt: clock.uptime,
            eventTimeAtUnlock: eventClockNow(),
            lastSwallowedAt: nil
        )
        blockedHeldKeyCodes = downKeyCodes
        droppedCount = 0
        hasLoggedForCurrentUnlock = false
        lastSwallowedEvent = nil
    }

    /// Disarms the guard when Keel locks again or shuts down, logging any dropped count once.
    public func disarm() {
        flushLogIfNeeded()
        window = nil
        blockedHeldKeyCodes.removeAll()
        lastSwallowedEvent = nil
    }

    /// Clears tracked pre-unlock key-down state when the live app resigns active.
    public func clearPhysicallyDownKeys() {
        downKeyCodes.removeAll()
        blockedHeldKeyCodes.removeAll()
        if window == nil {
            flushLogIfNeeded()
        }
    }

    /// Records a key press on any window of Keel (before queuing or routing) so keys held across unlock are remembered.
    public func noteKeyDown(keyCode: UInt16) {
        downKeyCodes.insert(keyCode)
    }

    /// Records a key release on any window of Keel, lifting any held-key repeat block for that key.
    public func noteKeyUp(keyCode: UInt16, timestamp: TimeInterval) {
        downKeyCodes.remove(keyCode)
        blockedHeldKeyCodes.remove(keyCode)
        if let active = window {
            let time = normalizedEventTime(timestamp, relativeTo: active)
            if hasTimeWindowExpired(active, at: time) {
                window = nil
                flushLogIfNeeded()
            }
        }
        if window == nil && blockedHeldKeyCodes.isEmpty {
            flushLogIfNeeded()
        }
    }

    /// Pure read-only check of whether an unlocked `.keyDown` would be swallowed right now, without mutating state or logs.
    public func wouldSwallow(_ info: KeyEventInfo) -> Bool {
        if info.isCommandQAlone {
            return false
        }
        let isWithinTimeWindow: Bool
        if let active = window {
            let time = normalizedEventTime(info.timestamp, relativeTo: active)
            isWithinTimeWindow = !hasTimeWindowExpired(active, at: time)
        } else {
            isWithinTimeWindow = false
        }
        if info.isRepeat {
            return blockedHeldKeyCodes.contains(info.keyCode) || isWithinTimeWindow
        }
        return isWithinTimeWindow
    }

    /// Decides whether an unlocked `.keyDown` event must be swallowed by the post-PIN guard.
    ///
    /// Call only when Keel is unlocked; while locked, keys belong to the lock screen.
    public func shouldSwallow(_ info: KeyEventInfo, eventObject: AnyObject? = nil) -> Bool {
        if info.isCommandQAlone {
            return false
        }
        if let eventObject, lastSwallowedEvent === eventObject {
            return true
        }

        var isWithinTimeWindow = false
        var eventTime: TimeInterval?
        if let active = window {
            let time = normalizedEventTime(info.timestamp, relativeTo: active)
            if hasTimeWindowExpired(active, at: time) {
                window = nil
                flushLogIfNeeded()
            } else {
                isWithinTimeWindow = true
                eventTime = time
            }
        }

        if info.isRepeat {
            if blockedHeldKeyCodes.contains(info.keyCode) {
                recordDropped(eventObject: eventObject)
                return true
            }
            if isWithinTimeWindow {
                blockedHeldKeyCodes.insert(info.keyCode)
                recordDropped(eventObject: eventObject)
                return true
            }
            return false
        }

        // A non-repeat keyDown proves the key was released beforehand, even if macOS never sent keyUp.
        if isWithinTimeWindow, let time = eventTime {
            recordSwallowedTimestamp(time)
            blockedHeldKeyCodes.insert(info.keyCode)
            recordDropped(eventObject: eventObject)
            return true
        }

        blockedHeldKeyCodes.remove(info.keyCode)
        if blockedHeldKeyCodes.isEmpty {
            flushLogIfNeeded()
        }
        return false
    }

    // MARK: - Internal helpers

    private func normalizedEventTime(_ timestamp: TimeInterval, relativeTo active: ActiveWindow) -> TimeInterval {
        guard timestamp > 0 else {
            return clock.uptime
        }
        return active.unlockedAt + (timestamp - active.eventTimeAtUnlock)
    }

    private func hasTimeWindowExpired(_ active: ActiveWindow, at eventTime: TimeInterval) -> Bool {
        let sinceUnlock = eventTime - active.unlockedAt
        if sinceUnlock >= Self.maxDuration - Self.comparisonEpsilon {
            return true
        }
        let restStart = active.lastSwallowedAt ?? active.unlockedAt
        let restElapsed = eventTime - restStart
        return restElapsed >= Self.restDuration - Self.comparisonEpsilon
    }

    private func recordSwallowedTimestamp(_ time: TimeInterval) {
        guard var active = window else { return }
        if let previous = active.lastSwallowedAt {
            active.lastSwallowedAt = max(previous, time)
        } else {
            active.lastSwallowedAt = time
        }
        window = active
    }

    private func recordDropped(eventObject: AnyObject?) {
        droppedCount += 1
        lastSwallowedEvent = eventObject
    }

    private func flushLogIfNeeded() {
        guard droppedCount > 0, !hasLoggedForCurrentUnlock else { return }
        let count = droppedCount
        droppedCount = 0
        hasLoggedForCurrentUnlock = true
        log.write(.app, "unlock-keys-dropped", ["count": count])
    }
}
