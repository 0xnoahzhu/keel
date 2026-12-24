import Foundation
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
        var waitsUntil: Date?
    }

    private let state: Mutex<State>

    private let waitChanged: (@Sendable () -> Void)?

    /// `waitChanged` is told whenever `waitsUntil` is another moment.
    public init(_ rank: Rank = .inSight, waitChanged: (@Sendable () -> Void)? = nil) {
        state = Mutex(State(rank: rank))
        self.waitChanged = waitChanged
    }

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

    /// About when its question leaves, when Keel itself holds it back because it has asked for as much as it may in ten minutes
    /// (`A100`). `nil`: it does not wait for that.
    public var waitsUntil: Date? { state.withLock { $0.waitsUntil } }

    public func waits(until moment: Date?) {
        let isNew = state.withLock { state in
            defer { state.waitsUntil = moment }
            // A second more or less is no news.
            return switch (state.waitsUntil, moment) {
            case (nil, nil): false
            case (let before?, let now?): abs(before.timeIntervalSince(now)) >= 1
            default: true
            }
        }
        if isNew { waitChanged?() }
    }

    /// Nothing has left yet: whoever does not want it any more takes it back, and it has cost nothing.
    public var onlyWaits: Bool { state.withLock { $0.waiting > 0 && $0.left == 0 } }
    /// Everything has left: the answer is paid for, so it is worth keeping.
    public var hasLeft: Bool { state.withLock { $0.waiting == 0 && $0.left > 0 } }
}

extension BrokerAsker {
    /// Set around a call of the broker, like `name`. `nil` is `inSight`.
    @TaskLocal public static var attention: BrokerAttention?

    /// Whether the facts of a stock are wanted with what it costs to borrow it. That is a question to IBKR's history, which answers
    /// slowly after about sixty: the hub says `false` for a stock whose facts nobody looks at.
    @TaskLocal public static var wantsBorrowFee = true
}

/// Who keeps a market data line when there are fewer lines than quotes (`A97`). The hub gives every quote it reads its place, and
/// the broker never takes a line from a higher place for a lower one. The one order of the lines stands here.
public struct QuotePlace: Sendable, Hashable, Comparable {
    /// The highest place first.
    public enum Tier: Int, Sendable, Hashable, Comparable, CaseIterable {
        /// The contract of an open order window or review, and the legs of the strategy that is being built.
        case order
        /// The stock of the page in front, that of the open option chain included.
        case page
        /// Positions, working orders and price alerts.
        case held
        case strip
        /// The rows of a list and the tiles in sight.
        case rows
        /// The strikes of an option chain in sight.
        case strikes
        /// Rows of a list that cannot be seen at the moment.
        case outOfSight
        /// What nobody reads any more: it is kept for a moment, because people come back.
        case left

        public static func < (one: Tier, other: Tier) -> Bool { one.rawValue < other.rawValue }
    }

    public let tier: Tier
    /// Within a tier the higher number keeps its line: the one that was opened later, and of strikes the one nearer to the money.
    public let order: Int

    public init(_ tier: Tier, order: Int = 0) {
        self.tier = tier
        self.order = order
    }

    /// The place that keeps its line longer comes first.
    public static func < (one: QuotePlace, other: QuotePlace) -> Bool {
        one.tier == other.tier ? one.order > other.order : one.tier < other.tier
    }
}
