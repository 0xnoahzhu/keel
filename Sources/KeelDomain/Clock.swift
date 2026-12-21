import Foundation
import Synchronization

/// Deterministic time abstraction used for every timer, 0.6 s review arming delay, lockout countdown, heartbeat, and replay tick.
public protocol KeelClock: Sendable {
    /// Current instant on this clock.
    var now: Date { get }

    /// Suspends until `duration` has elapsed on this clock, or throws `CancellationError` if cancelled.
    func sleep(for duration: Duration) async throws
}

extension KeelClock {
    /// Suspends for `seconds` on this clock.
    public func sleep(seconds: Double) async throws {
        guard seconds.isFinite, seconds > 0 else {
            try Task.checkCancellation()
            return
        }
        try await sleep(for: .seconds(seconds))
    }

    /// Suspends until `deadline` is reached on this clock.
    public func sleep(until deadline: Date) async throws {
        let delta = deadline.timeIntervalSince(now)
        guard delta > 0 else {
            try Task.checkCancellation()
            return
        }
        try await sleep(for: .seconds(delta))
    }
}

/// Production wall/monotonic clock backed by `Date()` and `ContinuousClock`.
public struct SystemClock: KeelClock, Sendable {
    public init() {}

    public var now: Date {
        Date()
    }

    public func sleep(for duration: Duration) async throws {
        try Task.checkCancellation()
        guard duration > .zero else { return }
        try await ContinuousClock().sleep(for: duration)
    }
}

/// Deterministic manual-stepping clock for unit and integration tests. Never touches real wall timers.
public final class TestClock: KeelClock, Sendable {
    /// Canonical mockup instant: Friday, Dec 4, 2026 at 1:52:00 PM ET (`18:52:00 UTC`).
    public static let canonicalNow = Date(timeIntervalSince1970: 1_796_410_320)

    private struct Sleeper: Sendable {
        let id: UInt64
        let deadline: Duration
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct SleeperObserver: Sendable {
        let targetCount: Int
        let continuation: CheckedContinuation<Void, Never>
    }

    private struct State: Sendable {
        var anchorDate: Date
        var elapsed: Duration = .zero
        var nextId: UInt64 = 1
        var pendingRegistrations: Set<UInt64> = []
        var sleepers: [Sleeper] = []
        var observers: [SleeperObserver] = []

        var currentDate: Date {
            let (seconds, attoseconds) = elapsed.components
            let totalSeconds = Double(seconds) + Double(attoseconds) * 1e-18
            return anchorDate.addingTimeInterval(totalSeconds)
        }
    }

    private let state: Mutex<State>

    public init(now initialDate: Date = TestClock.canonicalNow) {
        self.state = Mutex(State(anchorDate: initialDate))
    }

    public var now: Date {
        state.withLock { $0.currentDate }
    }

    /// Exact accumulated simulated duration since initialization.
    public var elapsed: Duration {
        state.withLock { $0.elapsed }
    }

    /// Number of tasks currently suspended inside `sleep(for:)`.
    public var pendingSleeperCount: Int {
        state.withLock { $0.sleepers.count }
    }

    public func sleep(for duration: Duration) async throws {
        try Task.checkCancellation()
        guard duration > .zero else { return }

        let (registrationId, deadline) = state.withLock { state -> (UInt64, Duration) in
            let id = state.nextId
            state.nextId += 1
            state.pendingRegistrations.insert(id)
            return (id, state.elapsed + duration)
        }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let outcome = state.withLock { state -> (inserted: Bool, readyObservers: [CheckedContinuation<Void, Never>]) in
                    guard state.pendingRegistrations.remove(registrationId) != nil, !Task.isCancelled else {
                        return (false, [])
                    }
                    state.sleepers.append(
                        Sleeper(
                            id: registrationId,
                            deadline: deadline,
                            continuation: continuation
                        )
                    )
                    let currentCount = state.sleepers.count
                    var fired: [CheckedContinuation<Void, Never>] = []
                    state.observers.removeAll { observer in
                        if currentCount >= observer.targetCount {
                            fired.append(observer.continuation)
                            return true
                        }
                        return false
                    }
                    return (true, fired)
                }

                guard outcome.inserted else {
                    continuation.resume(throwing: CancellationError())
                    return
                }

                for observer in outcome.readyObservers {
                    observer.resume()
                }
            }
        } onCancel: {
            let cancelledSleeper: CheckedContinuation<Void, any Error>? = state.withLock { state in
                if state.pendingRegistrations.remove(registrationId) != nil {
                    return nil
                }
                if let index = state.sleepers.firstIndex(where: { $0.id == registrationId }) {
                    return state.sleepers.remove(at: index).continuation
                }
                return nil
            }
            cancelledSleeper?.resume(throwing: CancellationError())
        }
    }

    /// Advances simulated time by `duration`, waking all sleepers whose deadlines are reached in deadline/FIFO order.
    public func advance(by duration: Duration) {
        guard duration >= .zero else { return }
        let ready: [CheckedContinuation<Void, any Error>] = state.withLock { state in
            state.elapsed += duration
            let nowElapsed = state.elapsed
            var due: [Sleeper] = []
            state.sleepers.removeAll { sleeper in
                if sleeper.deadline <= nowElapsed {
                    due.append(sleeper)
                    return true
                }
                return false
            }
            due.sort { lhs, rhs in
                if lhs.deadline != rhs.deadline {
                    return lhs.deadline < rhs.deadline
                }
                return lhs.id < rhs.id
            }
            return due.map(\.continuation)
        }
        for continuation in ready {
            continuation.resume()
        }
    }

    /// Convenience helper advancing simulated time by `seconds`.
    public func advance(seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        advance(by: .seconds(seconds))
    }

    /// Moves the clock to an explicit `Date`; if moving forward, wakes any sleepers whose deadlines fall at or before `newDate`.
    public func setNow(_ newDate: Date) {
        let delta = newDate.timeIntervalSince(now)
        if delta > 0 {
            advance(by: .seconds(delta))
        } else {
            state.withLock { state in
                state.anchorDate = newDate.addingTimeInterval(-Self.seconds(of: state.elapsed))
            }
        }
    }

    /// Suspends deterministically (with zero polling) until at least `targetCount` tasks are parked inside `sleep(for:)`.
    public func waitForSleepers(atLeast targetCount: Int = 1) async {
        guard targetCount > 0 else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let satisfiedImmediately = state.withLock { state -> Bool in
                if state.sleepers.count >= targetCount {
                    return true
                }
                state.observers.append(SleeperObserver(targetCount: targetCount, continuation: continuation))
                return false
            }
            if satisfiedImmediately {
                continuation.resume()
            }
        }
    }

    private static func seconds(of duration: Duration) -> Double {
        let (sec, atto) = duration.components
        return Double(sec) + Double(atto) * 1e-18
    }
}
