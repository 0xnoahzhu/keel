import Synchronization

/// How near what a question brings is to the person (`A82`): the questions that wait for their turn leave in this order. A question
/// keeps the object it was asked with, so whoever asked can move it forward or back while it still waits.
public final class BrokerAttention: Sendable {
    public enum Rank: Int, Sendable, Hashable, Comparable, CaseIterable {
        /// The chart, the preview and the order window in front of the person.
        case inFront
        /// The rest of the page in sight. Who says nothing is here.
        case inSight
        /// Small charts below the edge, hours of other days, alerts looked up again, lists.
        case outOfSight

        public static func < (one: Rank, other: Rank) -> Bool { one.rawValue < other.rawValue }
    }

    private struct State {
        var rank: Rank
        var waiting = 0
        var left = 0
    }

    private let state: Mutex<State>

    public init(_ rank: Rank = .inSight) { state = Mutex(State(rank: rank)) }

    public var rank: Rank {
        get { state.withLock { $0.rank } }
        set { state.withLock { $0.rank = newValue } }
    }

    // MARK: - What became of its questions for candles. A broker without a queue says nothing.

    /// A question for candles waits for its turn.
    public func waits() { state.withLock { $0.waiting += 1 } }

    /// It has left, or will not leave any more.
    public func endsWait(hasLeft: Bool) {
        state.withLock {
            $0.waiting -= 1
            if hasLeft { $0.left += 1 }
        }
    }

    /// Nothing has left yet: whoever does not want it any more takes it back, and it has cost nothing.
    public var onlyWaits: Bool { state.withLock { $0.waiting > 0 && $0.left == 0 } }
    /// Everything has left: the answer is paid for, so it is worth keeping.
    public var hasLeft: Bool { state.withLock { $0.waiting == 0 && $0.left > 0 } }
}

extension BrokerAsker {
    /// Set around a call of the broker, like `name`. `nil` is `inSight`.
    @TaskLocal public static var attention: BrokerAttention?
}
