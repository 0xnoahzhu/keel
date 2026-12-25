import Darwin
import Foundation
import Synchronization

/// Deterministic time abstraction used for every timer, 0.6 s review arming delay, lockout countdown, heartbeat, and replay tick.
public protocol KeelClock: Sendable {
    /// Current instant on this clock.
    var now: Date { get }

    /// Seconds since the Mac was started, asleep or awake. Nobody can set this one: it measures how long something lasts.
    var uptime: TimeInterval { get }

    /// Suspends until `duration` has elapsed on this clock, or throws `CancellationError` if cancelled.
    func sleep(for duration: Duration) async throws

    /// Suspends until `deadline` is reached on this clock, or throws `CancellationError` if cancelled.
    func sleep(until deadline: Date) async throws
}

extension KeelClock {
    public var uptime: TimeInterval {
        TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    }

    /// Suspends for `seconds` on this clock, preserving exact decimal millisecond/microsecond values without IEEE-754 mantissa drift.
    public func sleep(seconds: Double) async throws {
        guard seconds.isFinite, seconds > 0 else {
            try Task.checkCancellation()
            return
        }
        try await sleep(for: keelsDurationFromSeconds(seconds))
    }

    /// Suspends until `deadline` is reached on this clock.
    public func sleep(until deadline: Date) async throws {
        let delta = deadline.timeIntervalSince(now)
        guard delta > 0 else {
            try Task.checkCancellation()
            return
        }
        try await sleep(for: keelsDurationFromSeconds(delta))
    }
}

private let keelClockPosixLocale = Locale(identifier: "en_US_POSIX")

internal func keelsDurationFromSeconds(_ seconds: Double) -> Duration {
    guard seconds.isFinite, seconds > 0 else { return .zero }
    if let dec = Decimal(string: String(seconds), locale: keelClockPosixLocale), !dec.isNaN {
        var wholeDec = Decimal()
        var source = dec
        NSDecimalRound(&wholeDec, &source, 0, .down)
        let fracDec = dec - wholeDec
        var attoDec = fracDec * Decimal(sign: .plus, exponent: 18, significand: 1)
        var roundedAtto = Decimal()
        NSDecimalRound(&roundedAtto, &attoDec, 0, .plain)
        if let wholeInt = Int64(NSDecimalString(&wholeDec, keelClockPosixLocale)),
           let attoInt = Int64(NSDecimalString(&roundedAtto, keelClockPosixLocale)) {
            let oneSecondAtto: Int64 = 1_000_000_000_000_000_000
            if attoInt >= oneSecondAtto, wholeInt < Int64.max {
                return Duration(secondsComponent: wholeInt + 1, attosecondsComponent: attoInt - oneSecondAtto)
            }
            return Duration(secondsComponent: wholeInt, attosecondsComponent: attoInt)
        }
    }
    return .seconds(seconds)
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

/// Real-pace monotonic clock that begins at a given moment, so that the opened app on the simulated broker runs at the
/// speed of the wall clock through the day that broker plays (`PLAN.md` A16). Who chooses the broker names the moment.
public struct SampleDayClock: KeelClock, Sendable {
    public let startDate: Date
    private let bootInstant: ContinuousClock.Instant

    public init(startDate: Date) {
        self.startDate = startDate
        self.bootInstant = ContinuousClock.now
    }

    public var now: Date {
        let elapsed = bootInstant.duration(to: ContinuousClock.now)
        let (seconds, attoseconds) = elapsed.components
        let delta = max(0.0, Double(seconds) + Double(attoseconds) * 1e-18)
        return startDate.addingTimeInterval(delta)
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
        let targetDate: Date?
        let continuation: CheckedContinuation<Void, any Error>
    }

    private struct SleeperObserver: Sendable {
        let id: UUID
        let targetCount: Int?
        let dueRange: ClosedRange<Duration>?
        let continuation: CheckedContinuation<Void, Never>

        func isSatisfied(by sleepers: [Sleeper]) -> Bool {
            if let dueRange {
                return sleepers.contains { dueRange.contains($0.deadline) }
            }
            return sleepers.count >= (targetCount ?? 1)
        }
    }

    private struct State: Sendable {
        var anchorDate: Date
        var elapsed: Duration = .zero
        var explicitNow: Date?
        var nextId: UInt64 = 1
        var pendingRegistrations: Set<UInt64> = []
        var sleepers: [Sleeper] = []
        var observers: [SleeperObserver] = []

        var currentDate: Date {
            if let explicitNow {
                return explicitNow
            }
            let (seconds, attoseconds) = elapsed.components
            let totalSeconds = Double(seconds) + Double(attoseconds) * 1e-18
            return anchorDate.addingTimeInterval(totalSeconds)
        }
    }

    private let state: Mutex<State>
    /// What `uptime` counts from; two clocks of one test agree when their dates do.
    private let startUptime: TimeInterval

    public init(now initialDate: Date = TestClock.canonicalNow, uptime: TimeInterval? = nil) {
        self.state = Mutex(State(anchorDate: initialDate))
        self.startUptime = uptime ?? initialDate.timeIntervalSince1970
    }

    public var uptime: TimeInterval {
        startUptime + Self.seconds(of: elapsed)
    }

    /// Somebody sets the clock of the Mac: the date is another one, and no time has passed. With `passed`, both at the same moment,
    /// so that nobody on another thread sees one without the other; this wakes no sleeper.
    public func setWallClock(to newDate: Date, passed: Duration = .zero) {
        state.withLock { state in
            state.elapsed += passed
            state.anchorDate = newDate.addingTimeInterval(-Self.seconds(of: state.elapsed))
            state.explicitNow = newDate
        }
    }

    public var now: Date {
        state.withLock { $0.currentDate }
    }

    /// Exact accumulated simulated duration since initialization.
    public var elapsed: Duration {
        state.withLock { $0.elapsed }
    }

    /// Whether somebody sleeps who wakes exactly `duration` from now. How many sleep says little while others come and go.
    public func hasSleeper(dueIn duration: Duration) -> Bool {
        state.withLock { state in state.sleepers.contains { $0.deadline == state.elapsed + duration } }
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

        try await parkSleeper(registrationId: registrationId, deadline: deadline, targetDate: nil)
    }

    public func sleep(until deadlineDate: Date) async throws {
        try Task.checkCancellation()
        let registration = state.withLock { state -> (id: UInt64, deadline: Duration)? in
            let delta = deadlineDate.timeIntervalSince(state.currentDate)
            guard delta > 0 else { return nil }
            let id = state.nextId
            state.nextId += 1
            state.pendingRegistrations.insert(id)
            return (id, state.elapsed + keelsDurationFromSeconds(delta))
        }
        guard let registration else { return }
        try await parkSleeper(registrationId: registration.id, deadline: registration.deadline, targetDate: deadlineDate)
    }

    private func parkSleeper(
        registrationId: UInt64,
        deadline: Duration,
        targetDate: Date?
    ) async throws {
        enum ParkStatus { case parked, alreadyDue, cancelled }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let outcome = state.withLock { state -> (status: ParkStatus, readyObservers: [CheckedContinuation<Void, Never>]) in
                    guard state.pendingRegistrations.remove(registrationId) != nil, !Task.isCancelled else {
                        return (.cancelled, [])
                    }
                    if deadline <= state.elapsed || targetDate.map({ $0 <= state.currentDate }) == true {
                        return (.alreadyDue, [])
                    }
                    state.sleepers.append(
                        Sleeper(
                            id: registrationId,
                            deadline: deadline,
                            targetDate: targetDate,
                            continuation: continuation
                        )
                    )
                    var fired: [CheckedContinuation<Void, Never>] = []
                    state.observers.removeAll { observer in
                        if observer.isSatisfied(by: state.sleepers) {
                            fired.append(observer.continuation)
                            return true
                        }
                        return false
                    }
                    return (.parked, fired)
                }

                switch outcome.status {
                case .cancelled:
                    continuation.resume(throwing: CancellationError())
                    return
                case .alreadyDue:
                    continuation.resume()
                    return
                case .parked:
                    for observer in outcome.readyObservers {
                        observer.resume()
                    }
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
            if let explicitNow = state.explicitNow {
                state.anchorDate = explicitNow.addingTimeInterval(-Self.seconds(of: state.elapsed))
                state.explicitNow = nil
            }
            state.elapsed += duration
            let nowElapsed = state.elapsed
            let nowDate = state.currentDate
            var due: [Sleeper] = []
            state.sleepers.removeAll { sleeper in
                let reachedByDuration = sleeper.deadline <= nowElapsed
                let reachedByDate = sleeper.targetDate.map { $0 <= nowDate } ?? false
                if reachedByDuration || reachedByDate {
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

    /// Convenience helper advancing simulated time by `seconds` without IEEE-754 mantissa drift.
    public func advance(seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        advance(by: keelsDurationFromSeconds(seconds))
    }

    /// Moves the clock to an explicit `Date`; if moving forward, wakes any sleepers whose deadlines fall at or before `newDate`.
    public func setNow(_ newDate: Date) {
        let ready: [CheckedContinuation<Void, any Error>] = state.withLock { state in
            let anchorBefore = state.explicitNow.map { $0.addingTimeInterval(-Self.seconds(of: state.elapsed)) } ?? state.anchorDate
            let delta = newDate.timeIntervalSince(state.currentDate)
            if delta > 0 {
                state.elapsed += keelsDurationFromSeconds(delta)
                var due: [Sleeper] = []
                state.sleepers.removeAll { sleeper in
                    let reachedByDuration = sleeper.deadline <= state.elapsed
                    let reachedByTargetDate = sleeper.targetDate.map { $0 <= newDate } ?? false
                    let reachedByProjectedDate = anchorBefore.addingTimeInterval(Self.seconds(of: sleeper.deadline)) <= newDate
                    if reachedByDuration || reachedByTargetDate || reachedByProjectedDate {
                        if sleeper.deadline > state.elapsed {
                            state.elapsed = sleeper.deadline
                        }
                        due.append(sleeper)
                        return true
                    }
                    return false
                }
                state.anchorDate = newDate.addingTimeInterval(-Self.seconds(of: state.elapsed))
                state.explicitNow = newDate
                due.sort { lhs, rhs in
                    if lhs.deadline != rhs.deadline {
                        return lhs.deadline < rhs.deadline
                    }
                    return lhs.id < rhs.id
                }
                return due.map(\.continuation)
            } else {
                state.anchorDate = newDate.addingTimeInterval(-Self.seconds(of: state.elapsed))
                state.explicitNow = newDate
                return []
            }
        }
        for continuation in ready {
            continuation.resume()
        }
    }

    /// Suspends deterministically (with zero polling) until at least `targetCount` tasks are parked inside `sleep(for:)`, or
    /// until the waiting task is cancelled.
    public func waitForSleepers(atLeast targetCount: Int = 1) async {
        guard targetCount > 0 else { return }
        await waitForSleeperObserver(targetCount: targetCount, dueIn: nil, tolerance: .zero)
    }

    /// Suspends deterministically (with zero polling) until a sleeper is parked to wake within `tolerance` of `duration` from now,
    /// ignoring unrelated sleepers on the same clock, or until cancelled.
    public func waitForSleeper(dueIn duration: Duration, tolerance: Duration = .zero) async {
        await waitForSleeperObserver(targetCount: nil, dueIn: duration, tolerance: tolerance)
    }

    private func waitForSleeperObserver(targetCount: Int?, dueIn duration: Duration?, tolerance: Duration) async {
        let observerId = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let isDone = state.withLock { state -> Bool in
                    let dueRange: ClosedRange<Duration>?
                    if let duration {
                        let target = state.elapsed + duration
                        let low = target > tolerance ? target - tolerance : .zero
                        let high = target + tolerance
                        dueRange = low...high
                    } else {
                        dueRange = nil
                    }
                    let observer = SleeperObserver(
                        id: observerId,
                        targetCount: targetCount,
                        dueRange: dueRange,
                        continuation: continuation
                    )
                    // Cancelled before this lock: the handler found nothing to end, so it ends here.
                    if observer.isSatisfied(by: state.sleepers) || Task.isCancelled {
                        return true
                    }
                    state.observers.append(observer)
                    return false
                }
                if isDone {
                    continuation.resume()
                }
            }
        } onCancel: {
            let waiting = state.withLock { state -> CheckedContinuation<Void, Never>? in
                guard let place = state.observers.firstIndex(where: { $0.id == observerId }) else { return nil }
                return state.observers.remove(at: place).continuation
            }
            waiting?.resume()
        }
    }

    private static func seconds(of duration: Duration) -> Double {
        let (sec, atto) = duration.components
        return Double(sec) + Double(atto) * 1e-18
    }
}
