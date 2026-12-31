import Foundation
import Synchronization

/// When this Mac last held Keel up (`A246`).
///
/// A Mac that has no processor, memory or disk left for Keel makes it stand still for seconds. A Gateway that says nothing just then may
/// be there all the same, so who judges its silence looks here first. Times are those of `KeelClock.uptime`.
public final class Standstill: Sendable {
    /// The one of this program: `HangWatch` writes into it, and the connection to the Gateway reads it.
    public static let ofThisProgram = Standstill()

    private struct State {
        var isHeldUp = false
        var endedAt: TimeInterval?
    }

    private let state = Mutex(State())

    public init() {}

    public func begins() { state.withLock { $0.isHeldUp = true } }

    public func ends(at uptime: TimeInterval) {
        state.withLock { state in
            state.isHeldUp = false
            state.endedAt = max(uptime, state.endedAt ?? uptime)
        }
    }

    /// Seconds since Keel went on: 0 while it is held up, `nil` when that never happened.
    public func age(at uptime: TimeInterval) -> TimeInterval? {
        state.withLock { state in
            state.isHeldUp ? 0 : state.endedAt.map { max(0, uptime - $0) }
        }
    }
}

extension Standstill: Equatable {
    public static func == (left: Standstill, right: Standstill) -> Bool { left === right }
}
