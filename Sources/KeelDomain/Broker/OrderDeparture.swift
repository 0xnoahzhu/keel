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
    /// Internal marker for an order that neither open nor finished IBKR lists named (`IBOrderRegistry.sweep`, A220).
    /// Never shown to the user: `displayStatusText` maps it to `"Cancelled"`.
    public static let endedUnseenText = "keel.ended-unseen"

    /// `true` when Keel ended this order because neither open nor finished IBKR lists named it.
    public var isEndedUnseen: Bool { statusText == Self.endedUnseenText }

    /// User-facing status text: never exposes internal markers.
    public var displayStatusText: String { isEndedUnseen ? "Cancelled" : statusText }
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

/// A protective stop that Keel last saw working for a held position, kept across runs per account (A220).
/// Also carries whether the user asked Keel to cancel it by hand before quitting (point 3).
public struct WatchedStop: Sendable, Hashable, Codable {
    public let account: AccountNumber
    public let order: Order
    /// Since when Keel has seen it at work with this time in force: it tells which day a day order belongs to.
    public let seenAt: Date
    /// Whether the user asked Keel to cancel it by hand without a confirmed end yet.
    public var cancelAsked: Bool

    public init(account: AccountNumber, order: Order, seenAt: Date, cancelAsked: Bool = false) {
        self.account = account
        self.order = order
        self.seenAt = seenAt
        self.cancelAsked = cancelAsked
    }

    /// Matches across runs where order ids are assigned anew: permanent number first, then `(orderId, clientId, holdingKey)`.
    public func matches(_ other: Order) -> Bool {
        if let permId = order.permId, let known = other.permId { return permId == known }
        if order.orderId != 0 || other.orderId != 0 {
            return order.orderId == other.orderId && order.clientId == other.clientId && order.contract.holdingKey == other.contract.holdingKey
        }
        return order.id == other.id
    }

    /// Whether this order's own time in force (DAY, GTD, OPG, IOC, FOK) has already ended by `now`.
    /// Hours come strictly from `schedule` (`design/docs/HOURS-SPEC.md`): a day or OPG order entered after its session close,
    /// in the evening, or on a non-trading day belongs to the next trading day.
    public func hasRunOut(at now: Date, schedule: SessionSchedule) -> Bool {
        let choice = order.fillingHours
        func sessionDay(onOrAfter day: TradeDate) -> TradeDate {
            schedule.isTradingDay(day) ? day : schedule.nextTradingDay(after: day)
        }
        func closeInstant(on day: TradeDate) -> Date {
            let active = sessionDay(onOrAfter: day)
            return active.easternDate(minuteOfDay: choice.closingMinute(on: active, schedule: schedule))
        }
        func openInstant(on day: TradeDate) -> Date {
            let active = sessionDay(onOrAfter: day)
            let minute = schedule.regularOpenMinute(on: active) ?? schedule.defaultRegularOpenMinute
            return active.easternDate(minuteOfDay: minute)
        }
        switch order.tif {
        case .gtc:
            return false
        case .ioc, .fok:
            return now > seenAt
        case .opg:
            var activeDay = sessionDay(onOrAfter: schedule.tradeDate(at: seenAt))
            var open = openInstant(on: activeDay)
            if seenAt >= open {
                activeDay = schedule.nextTradingDay(after: activeDay)
                open = openInstant(on: activeDay)
            }
            return now >= open
        case .day:
            var activeDay = sessionDay(onOrAfter: schedule.tradeDate(at: seenAt))
            var close = closeInstant(on: activeDay)
            if seenAt >= close {
                activeDay = schedule.nextTradingDay(after: activeDay)
                close = closeInstant(on: activeDay)
            }
            return now >= close
        case .gtd:
            guard let raw = order.goodTillDate?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty,
                  let deadline = Self.goodTillDeadline(raw, closeOn: closeInstant) else { return false }
            return now >= deadline
        }
    }

    private static func goodTillDeadline(_ raw: String, closeOn: (TradeDate) -> Date) -> Date? {
        let parts = raw.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let datePart = parts.first, let day = parseDate(datePart) else { return nil }
        if parts.count >= 2 {
            let clockParts = parts[1].split(separator: ":").compactMap { Int($0) }
            if clockParts.count >= 2, (0...23).contains(clockParts[0]), (0...59).contains(clockParts[1]) {
                let sec = clockParts.count >= 3 && (0...59).contains(clockParts[2]) ? clockParts[2] : 0
                return day.easternDate(hour: clockParts[0], minute: clockParts[1], second: sec)
            }
        }
        return closeOn(day)
    }

    private static func parseDate(_ raw: String) -> TradeDate? {
        if raw.count == 8, raw.allSatisfy(\.isNumber) { return TradeDate(yyyymmdd: raw) }
        let dash = raw.split(separator: "-")
        guard dash.count == 3, let y = Int(dash[0]), let m = Int(dash[1]), let d = Int(dash[2]),
              (1990...2100).contains(y), (1...12).contains(m), (1...31).contains(d) else { return nil }
        return TradeDate(year: y, month: m, day: d)
    }
}
