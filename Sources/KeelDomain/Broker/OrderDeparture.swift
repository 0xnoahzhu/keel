import Foundation

/// An order is written down before its message leaves (`PLAN.md` A95). Only the broker knows the number IBKR will know it by, and only
/// the store has the disk: the broker says the name here, and goes on when it is written.
public enum OrderDeparture {
    /// Set around a call that sends an order or a change of one. It returns when the name stands on the disk, or when the disk refused:
    /// the order goes in both cases.
    @TaskLocal public static var writeDown: (@Sendable (_ id: String) async -> Void)?

    /// Called by the broker with the name of the order (`Order.id`), before the first byte leaves.
    public static func isAboutToLeave(_ id: String) async { await writeDown?(id) }
}

extension OrderWaitingReason {
    /// The word in `whyHeld` for an order that left Keel some seconds ago and of which IBKR has not said anything. IBKR never sends it.
    public static let unconfirmedToken = "unconfirmed"
}

extension Order {
    /// Keel has sent it, the time for an answer is over, and IBKR has not said a word about it.
    public var isUnconfirmed: Bool { OrderWaitingReason.parseWhyHeldTokens(whyHeld).contains(OrderWaitingReason.unconfirmedToken) }

    /// It is on its way: IBKR has not given it a number of its own yet.
    public var isOnItsWay: Bool { permId == nil && (status == .pendingSubmit || status == .apiPending) }
}

extension CompletedOrder {
    /// It left Keel, and the lists of IBKR never had it: nothing of it was cancelled.
    public var neverArrived: Bool { outcome == .cancelled && order.isUnconfirmed }

    /// What stands behind it in a list.
    public var endLabel: String { neverArrived ? Self.neverArrivedLabel : outcome.label }

    public static let neverArrivedLabel = "Did not arrive"
    public static let neverArrivedText = "IBKR does not know this order. It did not arrive."
}

/// When Keel sent an order: IBKR does not tell it with its lists (`PLAN.md` A95).
public struct SentOrderTime: Sendable, Hashable, Codable {
    public let account: AccountNumber
    public let clientId: Int
    public let orderId: Int
    /// The number that stays the same on every day and in every connection.
    public let permId: Int
    public let sentAt: Date
    /// For a closing order that has cancelled others, until it has filled or its end was told (`PLAN.md` A106).
    public var closing: SentClosing?

    public init(account: AccountNumber, clientId: Int, orderId: Int, permId: Int, sentAt: Date, closing: SentClosing? = nil) {
        self.account = account
        self.clientId = clientId
        self.orderId = orderId
        self.permId = permId
        self.sentAt = sentAt
        self.closing = closing
    }
}

/// A closing order and the orders it took the place of: when it ends without a fill, the position stands without them.
public struct SentClosing: Sendable, Hashable, Codable {
    public let order: Order
    public let replaced: [Order]

    public init(order: Order, replaced: [Order]) {
        self.order = order
        self.replaced = replaced
    }
}
