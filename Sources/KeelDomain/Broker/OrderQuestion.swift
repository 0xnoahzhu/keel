import Foundation

/// An order, or a change of one, whose answer was lost with the connection (`BrokerError.answerUnknown`). It is kept on the disk with its
/// account until the lists of IBKR say what became of it (`PLAN.md` `G04`). It is only looked for, never sent.
public struct OrderQuestion: Sendable, Hashable, Codable, Identifiable {
    public enum Message: Sendable, Hashable, Codable {
        case order(BrokerOrderRequest)
        /// `before`: the order as it was when the change left Keel.
        case change(before: Order, BrokerOrderPatch)
    }

    /// The name the broker gave the order (`Order.id`).
    public let id: String
    public let account: AccountNumber
    public let sentAt: Date
    public let message: Message
    /// What the order window offers again when the order never arrived. `nil` for a change, a closing and a combination.
    public let draft: OrderDraft?
    /// The order as its notification tells it.
    public let told: OrderDraft?
    /// The working orders that were cancelled for this one before it left. A file of before `A84` does not have them.
    public let cancelled: [Order]?
    /// The client that sent it: IBKR counts the numbers of orders for each client. A file of before `A95` does not have it.
    public let clientId: Int?
    /// The account was left while nobody could tell, and a notice has said so (`A107`). A file of before has no such word.
    public var wasToldAsLost: Bool?

    public init(
        id: String, account: AccountNumber, sentAt: Date, message: Message, draft: OrderDraft?, told: OrderDraft?, cancelled: [Order]? = nil,
        clientId: Int? = nil
    ) {
        self.id = id
        self.account = account
        self.sentAt = sentAt
        self.message = message
        self.draft = draft
        self.told = told
        self.cancelled = cancelled
        self.clientId = clientId
    }

    public var isChange: Bool {
        if case .change = message { true } else { false }
    }
}

/// An exercise or a lapse that Keel has sent. IBKR confirms none and has no list of them: until it has worked on it only Keel knows (`A84`).
public struct SentExercise: Sendable, Hashable, Codable {
    public let request: OptionExerciseRequest
    public let sentAt: Date
    /// How many contracts the account held then, when Keel knew it.
    public let held: Decimal?
    /// The account was left before IBKR had worked on it, and a notice has said so.
    public var isToldAsLost = false

    public init(request: OptionExerciseRequest, sentAt: Date, held: Decimal?) {
        self.request = request
        self.sentAt = sentAt
        self.held = held
    }

    /// IBKR works on exercises in the evening and at night: with the first regular session after the trade date in which it was sent, it
    /// has done so.
    public func isOver(at now: Date, schedule: SessionSchedule = .usEquities) -> Bool {
        let next = schedule.nextTradingDay(after: schedule.tradeDate(at: sentAt))
        return now >= next.easternDate(minuteOfDay: schedule.regularOpenMinute(on: next) ?? 570)
    }

    /// Whether IBKR may still have to work on it. `heldNow` is `nil` while the positions are not known. A sale of a few contracts of the same
    /// position is not what the exercise does to it.
    public func isOpen(at now: Date, heldNow: Decimal?, schedule: SessionSchedule = .usEquities) -> Bool {
        if isOver(at: now, schedule: schedule) { return false }
        guard let held, let heldNow else { return true }
        return heldNow > held - Decimal(request.quantity)
    }
}

/// What the lists of IBKR say about an `OrderQuestion`.
public enum OrderFinding: Sendable, Hashable {
    /// The order, or the order with the change in it, as IBKR has it.
    case arrived(Order)
    /// The lists do not have it. For a change: the order as it stands without the change.
    case notArrived(Order?)
    /// The lists do not tell.
    case unknown
}

extension OrderQuestion {
    /// Looks for the order in lists that name orders as the question does.
    public func finding(in orders: [Order]) -> OrderFinding { finding(about: orders.first { $0.id == id }) }

    /// What `found`, the order of that name in the lists of IBKR, says.
    public func finding(about found: Order?) -> OrderFinding {
        switch message {
        case .order(let request):
            guard let found else { return .notArrived(nil) }
            // The number of an order that never arrived can be given again, to another one.
            guard found.contract.symbol == request.contract.symbol else { return .notArrived(nil) }
            let isSame = found.side == request.side && found.totalQuantity == Decimal(request.quantity)
                && (!found.comboLegs.isEmpty || found.contract.option.map(\.terms) == request.contract.option.map(\.terms))
            return isSame ? .arrived(found) : .unknown
        case .change(let before, let patch):
            guard let found, let isChanged = found.isChanged(since: before, by: patch) else { return .unknown }
            return isChanged ? .arrived(found) : .notArrived(found)
        }
    }
}

extension Order {
    /// Whether anything that `patch` touches is different now. What moves by itself, as the stop and the limit of a trailing order do, says
    /// nothing: `nil` when the patch touches nothing else.
    func isChanged(since before: Order, by patch: BrokerOrderPatch) -> Bool? {
        let isTrailing = before.orderType.hasPrefix("TRAIL")
        var parts: [(Order) -> AnyHashable?] = []
        if patch.quantity != nil { parts.append { $0.totalQuantity } }
        if patch.limitPrice != nil || patch.priceCap != nil || patch.removesPriceCap, !isTrailing { parts.append { $0.limitPrice } }
        if patch.limitPrice != nil || patch.stopPrice != nil || patch.triggerPrice != nil || patch.offsetValue != nil, !isTrailing {
            parts += [{ $0.auxPrice }, { $0.percentOffset }]
        }
        if patch.trailing != nil { parts += [{ $0.auxPrice }, { $0.trailingPercent }] }
        if patch.limitPriceOffset != nil { parts.append { $0.limitPriceOffset } }
        if patch.tif != nil || patch.goodTillDate != nil { parts += [{ $0.tif }, { $0.goodTillDate }] }
        if patch.tradingHours != nil { parts += [{ $0.tradingHours }, { $0.outsideRth }, { $0.includeEarly }] }
        if patch.displaySize != nil { parts.append { $0.displaySize } }
        if patch.adjustableStop != nil { parts += [{ $0.adjustedOrderType }, { $0.adjustedTriggerPrice }, { $0.adjustedStopPrice }] }
        guard !parts.isEmpty else { return nil }
        return parts.contains { $0(self) != $0(before) }
    }
}

extension OptionSpec {
    /// Which option it is, without what a Gateway may leave out.
    fileprivate var terms: [AnyHashable] { [expiry, strike, right] }
}
