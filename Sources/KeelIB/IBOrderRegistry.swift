import Foundation
import KeelDomain
import KeelWire

/// Every order Keel has heard of in this session, its own and those of other programs.
///
/// IB names an order by its permId. The pair of client and order id names it only within one run of the Gateway, and is missing from
/// finished orders read after a restart; an order just sent has no permId yet. So an order is found by its permId first, and by
/// the pair when there is none.
struct IBOrderRegistry {
    /// Known fills for an order, deduplicated by fill id with corrections counted once (`A240`).
    struct FillSummary: Equatable {
        let filled: Decimal
        let averagePrice: Double?
        let latestAt: Date?
    }

    struct Entry {
        let id: String
        var contract: IBWireContract
        var wire: IBWireOrder
        var status: IBOrderStatus
        var orderId: Int32?
        var clientId: Int32?
        var permId: Int64?
        var filled: Decimal?
        var averageFillPrice: Double?
        /// Filled quantity and average price reported directly by IB order messages (`orderStatus` / `completedOrder`),
        /// kept separate from fill-derived values so fill corrections can supersede earlier fill totals cleanly (`A240`).
        var reportedFilled: Decimal?
        var reportedAverageFillPrice: Double?
        var whyHeld: String?
        /// The price IBKR capped the order at (`mktCapPrice`), as long as it says so.
        var priceCap: Double?
        var rejectReason: String?
        /// The last words IB sent about it that were no refusal. When it ends as inactive without a reason, they are the reason.
        var lastNotice: String?
        /// Why it was cancelled, in IB's words, when a message said so.
        var cancelReason: String?
        /// Sent, and without an answer in time: what is said of its end for as long as IB has never named it.
        var isUnanswered = false
        /// The order as it was last told to the app.
        var order: Order?
        var finished: CompletedOrder?
        /// The words of IB behind `finished`, which may say it better.
        var brokerWords: String?
        /// How often it was missing from a complete list of the open orders.
        var timesMissing = 0
        /// When this working order was first missing from two complete open-order lists in a row (`A240`).
        var missingTwiceAt: Date?
        /// When IBKR's own message (`openOrder` / `orderStatus`) told Keel that this order ended (`A242`).
        /// `nil` once finished orders cover it, or for ends discovered from missing open-order sweeps.
        var knownEndAt: Date?
        /// Ended by `sweep` because neither open nor finished IBKR lists named it (A220).
        var isEndedUnseen = false
        /// Whether its end was told to the app.
        var isEndPublished = false
        /// `false` until IB has said anything about an order Keel sent.
        var isAcknowledged = true
        /// Whether a message or a list of IB ever named it. `isAcknowledged` alone also means that the lists decide now.
        var isKnownToIB = false
        /// A change that is on its way to IB, until IB shows it or refuses it.
        var change: Change?
        /// Whether Keel ever sent a change of it. An error about such an order can be about the change: the lists tell whether it ended.
        var wasChanged = false
        /// The status before Keel asked for its cancel.
        var statusBeforeCancel: IBOrderStatus?

        var isCombo: Bool { contract.secType.uppercased() == "BAG" }

        /// An order before and after a change.
        struct Change: Equatable {
            let old: IBWireOrder
            let new: IBWireOrder
        }
    }

    /// What an event did to the orders.
    enum Change {
        case none
        case updated(Order)
        case finished(CompletedOrder)
    }

    /// An open order reported by IB that Keel does not show (`A230`), kept by `permId` per account.
    struct UnshownEntry: Equatable {
        var order: UnshownOrder
        var clientId: Int32?
        var orderId: Int32?
        var timesMissing = 0
    }

    /// `nil` before the Gateway has named an account.
    let accountId: AccountNumber?
    private let log: KeelLog
    private let clock: any KeelClock
    /// The message or the decision that changes something at the moment, for the log.
    private var cause = ""
    private(set) var entries: [String: Entry] = [:]
    private var arrival: [String] = []
    private var idByPermId: [Int64: String] = [:]
    private var idByClientOrder: [ClientOrder: String] = [:]
    private var unshownEntries: [Int64: UnshownEntry] = [:]
    private var unshownPermByClientOrder: [ClientOrder: Int64] = [:]

    private struct ClientOrder: Hashable {
        let clientId: Int32
        let orderId: Int32
    }

    init(accountId: AccountNumber?, log: KeelLog = .silent, clock: any KeelClock = SystemClock()) {
        self.accountId = accountId
        self.log = log
        self.clock = clock
    }

    /// A Gateway of several accounts lists the orders of all of them. Only those of this account come in here.
    private func isOfThisAccount(_ order: IBWireOrder) -> Bool {
        IBContractMapper.text(order.account).map { $0 == accountId?.text } ?? true
    }

    // MARK: - Reading

    var open: [Order] {
        arrival.compactMap { id in entries[id].flatMap { $0.finished == nil && $0.status.isWorking ? $0.order : nil } }
    }

    /// Open orders reported by IB that Keel does not show, ordered deterministically by `permId` (`A230`).
    var unshownOpen: [UnshownOrder] {
        unshownEntries.keys.sorted().compactMap { permId in
            guard let entry = unshownEntries[permId], entry.order.isWorking else { return nil }
            return entry.order
        }
    }

    /// The latest first.
    var finished: [CompletedOrder] {
        arrival.compactMap { entries[$0]?.finished }.enumerated().sorted {
            let (left, right) = ($0.element.completedAt ?? .distantPast, $1.element.completedAt ?? .distantPast)
            return left == right ? $0.offset > $1.offset : left > right
        }.map(\.element)
    }

    subscript(id: String) -> Entry? { entries[id] }

    /// An order by the name Keel gives it, or by its order or permanent number as text.
    func entry(named name: String, clientId: Int32) -> Entry? {
        if let entry = entries[name] { return entry }
        guard let number = Int64(name) else { return nil }
        if let id = idByPermId[number] { return entries[id] }
        return Int32(exactly: number).flatMap { idByClientOrder[ClientOrder(clientId: clientId, orderId: $0)] }.flatMap { entries[$0] }
    }

    func entry(clientId: Int32, orderId: Int32) -> Entry? {
        idByClientOrder[ClientOrder(clientId: clientId, orderId: orderId)].flatMap { entries[$0] }
    }

    /// Finds an entry by `permId` first, else by `(clientId, orderId)` (`A240`).
    func entry(permId: Int64?, clientId: Int32?, orderId: Int32?) -> Entry? {
        find(permId: permId.flatMap { $0 != 0 ? $0 : nil }, clientId: clientId, orderId: orderId)
    }

    // MARK: - Orders Keel sends

    /// Enters an order before it goes out, so that the first answer finds it.
    mutating func register(
        orderId: Int32, clientId: Int32, contract: IBWireContract, wire: IBWireOrder, book: IBContractBook
    ) throws -> Order {
        let id = "order-\(orderId)"
        var entry = Entry(id: id, contract: contract, wire: wire, status: .pendingSubmit, orderId: orderId, clientId: clientId)
        entry.isAcknowledged = false
        // IB says so with its first status: until then a stop or a target would look as if it worked already.
        if let parent = wire.parentId, parent != 0 { entry.whyHeld = "child" }
        let order = try mapped(entry, book: book)
        entry.order = order
        cause = "sending"
        say(entry, "sending")
        entries[id] = entry
        arrival.append(id)
        idByClientOrder[ClientOrder(clientId: clientId, orderId: orderId)] = id
        return order
    }

    /// Takes an order back that never left.
    mutating func forget(_ id: String) {
        guard let entry = entries.removeValue(forKey: id) else { return }
        cause = "it never left"
        say(entry, "forgotten")
        arrival.removeAll { $0 == id }
        if let orderId = entry.orderId, let clientId = entry.clientId {
            idByClientOrder[ClientOrder(clientId: clientId, orderId: orderId)] = nil
        }
        if let permId = entry.permId { idByPermId[permId] = nil }
    }

    /// Takes back the stop and the target of an entry that was refused, as far as IB has not shown them.
    mutating func forgetParts(of orderId: Int32, clientId: Int32) {
        for (id, part) in entries where part.clientId == clientId && part.wire.parentId == orderId && !part.isKnownToIB { forget(id) }
    }

    /// Marks an order whose cancellation Keel asked for.
    mutating func markCancelRequested(_ id: String, book: IBContractBook) -> Change {
        guard var entry = entries[id], entry.status.isWorking else { return .none }
        if entry.status != .pendingCancel { entry.statusBeforeCancel = entry.status }
        cause = "cancel requested"
        entry.status = .pendingCancel
        return store(&entry, book: book, now: .distantPast)
    }

    /// The cancel was refused: the order is again what it was, until a list says better.
    mutating func takeCancelBack(_ id: String, book: IBContractBook) -> Change {
        guard var entry = entries[id], entry.finished == nil, entry.status == .pendingCancel, let before = entry.statusBeforeCancel
        else { return .none }
        cause = "cancel refused"
        entry.status = before
        entry.statusBeforeCancel = nil
        return store(&entry, book: book, now: .distantPast)
    }

    /// IB refused an order (`201` and its relatives), or said why it cancelled one (`202`).
    mutating func note(rejection: String? = nil, cancellation: String? = nil, on id: String) {
        if let rejection { entries[id]?.rejectReason = rejection }
        if let cancellation {
            entries[id]?.cancelReason = cancellation
            if var entry = entries[id], let finished = entry.finished,
               finished.outcome == .cancelled, !entry.isEndPublished, entry.brokerWords == nil {
                entry.finished = CompletedOrder(
                    order: finished.order, completedAt: finished.completedAt,
                    statusText: Self.plainWords(cancellation, of: finished.order)
                )
                entries[id] = entry
            }
        }
    }

    /// Words of IB about an order that are no refusal by themselves. They can come after the order came back inactive: then they are
    /// what is known of the reason, as long as nobody was told of its end.
    mutating func hear(_ words: String, on id: String, at now: Date, book: IBContractBook) {
        guard var entry = entries[id], !words.isEmpty else { return }
        entry.lastNotice = words
        guard entry.status == .inactive, let ended = entry.finished, entry.rejectReason == nil, !entry.isEndPublished else {
            entries[id] = entry
            return
        }
        cause = "words of IB"
        entry.finished = nil
        _ = store(&entry, book: book, now: ended.completedAt ?? now)
    }

    /// Orders without an answer count from now on as missing when the lists do not have them. With `orderIds` only these: another one
    /// can be on its way at the same moment.
    mutating func doubtUnanswered(_ orderIds: [Int32]? = nil, book: IBContractBook) {
        for (id, entry) in entries where !entry.isAcknowledged {
            if let orderIds, !orderIds.contains(where: { $0 == entry.orderId }) { continue }
            cause = "no answer"
            say(entry, "doubted")
            entries[id]?.isAcknowledged = true
            entries[id]?.isUnanswered = true
            // A part of a bracket says already what it waits for.
            guard entry.whyHeld == nil, entry.finished == nil else { continue }
            entries[id]?.whyHeld = OrderWaitingReason.unconfirmedToken
            if let order = entries[id].flatMap({ understood($0, book: book) }) { entries[id]?.order = order }
        }
    }

    mutating func markEndPublished(_ id: String) { entries[id]?.isEndPublished = true }

    mutating func markChangeSent(_ id: String, _ change: Entry.Change) {
        entries[id]?.change = change
        entries[id]?.wasChanged = true
    }

    mutating func forgetChange(_ id: String) { entries[id]?.change = nil }

    /// Ends an order that was refused before it ever worked.
    mutating func reject(_ id: String, reason: String, at now: Date, book: IBContractBook) -> Change {
        guard var entry = entries[id], !entry.isEndPublished,
              entry.finished == nil || entry.finished?.outcome == .rejected || !entry.isKnownToIB else { return .none }
        cause = "refused"
        entry.status = .inactive
        entry.rejectReason = reason
        entry.knownEndAt = nil
        // It may have come back inactive already, without the reason.
        entry.finished = nil
        return store(&entry, book: book, now: now)
    }

    /// The permanent number of an order from one of its fills. A finished order may be named by that number alone.
    mutating func learn(permId: Int64, clientId: Int32, orderId: Int32) {
        guard permId != 0, idByPermId[permId] == nil, let entry = entry(clientId: clientId, orderId: orderId) else { return }
        entries[entry.id]?.isKnownToIB = true
        guard entry.permId == nil else { return }
        entries[entry.id]?.permId = permId
        idByPermId[permId] = entry.id
    }

    /// A finished order that can only be this one, although IB does not name its order number any more: read after a restart, it has
    /// only a permanent number, and Keel never heard that of an order whose answer was lost.
    func namelessTwin(of entry: Entry, since sentAt: Date) -> Order? {
        entries.values.first { other in
            other.id != entry.id && (other.orderId ?? 0) == 0 && other.contract.conId == entry.contract.conId
                && other.wire.action == entry.wire.action && other.wire.orderType == entry.wire.orderType
                && other.wire.totalQuantity == entry.wire.totalQuantity && other.wire.lmtPrice == entry.wire.lmtPrice
                && (other.finished?.completedAt ?? .distantPast) >= sentAt.addingTimeInterval(-1)
        }?.order
    }

    // MARK: - What IB says

    mutating func apply(_ event: IBOpenOrderEvent, ownClientId: Int32, at now: Date, book: IBContractBook) -> Change {
        // The answer to a preview looks like an order. It is none.
        guard event.order.whatIf != true else { return .none }
        cause = "openOrder"
        guard isOfThisAccount(event.order) else {
            sayOfAnotherAccount(orderId: event.orderId, clientId: event.order.clientId ?? ownClientId, permId: event.order.permId)
            return .none
        }
        let clientId = event.order.clientId ?? ownClientId
        let permId = event.order.permId.flatMap { $0 != 0 ? $0 : nil }
        let known = find(permId: permId, clientId: clientId, orderId: event.orderId)
        guard known != nil || permId != nil else {
            sayUnknown(orderId: event.orderId, clientId: clientId, permId: permId, status: event.orderState.status)
            return .none
        }
        var entry = known ?? Entry(
            id: permId.map { "perm-\($0)" } ?? "order-\(event.orderId)", contract: event.contract, wire: event.order, status: .submitted
        )
        entry.contract = event.contract
        entry.wire = event.order
        entry.orderId = event.orderId
        entry.clientId = clientId
        entry.permId = permId ?? entry.permId
        entry.isAcknowledged = true
        entry.isKnownToIB = true
        entry.timesMissing = 0
        entry.missingTwiceAt = nil
        entry.isEndedUnseen = false
        if entry.whyHeld == OrderWaitingReason.unconfirmedToken { entry.whyHeld = nil }
        if let status = event.orderState.status.flatMap(IBOrderStatus.init(rawValue:)) { entry.status = status }
        if let reason = event.orderState.rejectReason, !reason.isEmpty { entry.rejectReason = reason }
        // Still in the list of open orders, whatever was thought of it before. With its end goes the mark that the end was told: the
        // real one is news again.
        if entry.status.isWorking, entry.finished != nil {
            entry.finished = nil
            entry.knownEndAt = nil
            entry.isEndPublished = false
            entry.rejectReason = IBContractMapper.text(event.orderState.rejectReason)
            entry.cancelReason = nil
        }
        // IB took the change: what it says later is about the order as it is now.
        if let change = entry.change, entry.status == .submitted || entry.status == .preSubmitted,
           !IBOrderMapper.isUnchanged(event.order, by: change) { entry.change = nil }
        guard let order = understood(entry, book: book) else {
            if let permId {
                let resolvedStatus = event.orderState.status.flatMap(IBOrderStatus.init(rawValue:))
                    ?? unshownEntries[permId]?.order.status ?? .submitted
                recordUnshown(
                    permId: permId, contract: event.contract, wire: event.order,
                    clientId: clientId, orderId: event.orderId, status: resolvedStatus
                )
            }
            return .none
        }
        if let permId = entry.permId { forgetUnshown(permId: permId) }
        return store(&entry, order: order, now: now, isKnownEnd: true)
    }

    mutating func apply(_ event: IBOrderStatusEvent, ownClientId: Int32, at now: Date, book: IBContractBook) -> Change {
        let permId = event.permId.flatMap { $0 != 0 ? $0 : nil }
        cause = "orderStatus"
        let clientId = event.clientId ?? ownClientId
        guard var entry = find(permId: permId, clientId: clientId, orderId: event.orderId) else {
            if let unshownPermId = findUnshownPermId(permId: permId, clientId: clientId, orderId: event.orderId) {
                applyUnshownStatus(event.status, permId: unshownPermId)
                return .none
            }
            sayUnknown(orderId: event.orderId, clientId: clientId, permId: permId, status: event.status)
            return .none
        }
        if let status = IBOrderStatus(rawValue: event.status) { entry.status = status }
        entry.permId = permId ?? entry.permId
        if let filled = event.filled {
            entry.reportedFilled = filled
            entry.filled = filled
        }
        if let price = event.avgFillPrice, price > 0 {
            entry.reportedAverageFillPrice = price
            entry.averageFillPrice = price
        }
        entry.whyHeld = event.whyHeld
        entry.priceCap = event.mktCapPrice.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        entry.isAcknowledged = true
        entry.isKnownToIB = true
        entry.isEndedUnseen = false
        if entry.status.isTerminal {
            entry.timesMissing = 0
            entry.missingTwiceAt = nil
        }
        return store(&entry, book: book, now: now, isKnownEnd: true)
    }

    /// A finished order. It may lack its size, its client and its order id; what Keel knew of it before fills the gaps.
    /// When `isFirstList` is true, an order that Keel never knew before belongs to the initial list and is not news (`A237`).
    mutating func apply(
        _ event: IBCompletedOrderEvent, at now: Date, book: IBContractBook, isFirstList: Bool = false, fills: FillSummary? = nil
    ) -> Change {
        let permId = event.order.permId.flatMap { $0 != 0 ? $0 : nil }
        cause = "completedOrder"
        guard isOfThisAccount(event.order) else {
            sayOfAnotherAccount(orderId: event.order.orderId ?? 0, clientId: event.order.clientId ?? 0, permId: permId)
            return .none
        }
        guard let permId else {
            sayUnknown(orderId: event.order.orderId ?? 0, clientId: event.order.clientId ?? 0, permId: nil, status: event.orderState.status)
            return .none
        }
        if unshownEntries[permId] != nil {
            forgetUnshown(permId: permId)
            log.write(.order, "unshown-ended", ["permId": permId, "by": cause, "status": event.orderState.status])
            return .none
        }
        let known = find(permId: permId, clientId: event.order.clientId, orderId: event.order.orderId)
        var entry = known ?? Entry(id: "perm-\(permId)", contract: event.contract, wire: event.order, status: .cancelled)
        if known == nil, isFirstList { entry.isEndPublished = true }
        let size = entry.wire.totalQuantity
        entry.contract = event.contract
        entry.wire = event.order
        entry.status = event.orderState.status.flatMap(IBOrderStatus.init(rawValue:)) ?? .cancelled
        if (entry.wire.totalQuantity ?? 0) == 0 {
            entry.wire.totalQuantity = entry.status == .filled ? (event.order.filledQuantity ?? size) : size
        }
        entry.permId = permId
        entry.clientId = event.order.clientId ?? entry.clientId
        entry.orderId = event.order.orderId.flatMap { $0 != 0 ? $0 : nil } ?? entry.orderId
        if let filled = event.order.filledQuantity {
            entry.reportedFilled = filled
        }
        let knownFilled = max(entry.reportedFilled ?? 0, fills?.filled ?? 0)
        if knownFilled > 0 {
            entry.filled = knownFilled
        } else if let filled = event.order.filledQuantity {
            entry.filled = filled
        }
        if entry.averageFillPrice == nil, let avg = fills?.averagePrice, avg > 0 {
            entry.averageFillPrice = avg
        }
        entry.whyHeld = nil
        entry.timesMissing = 0
        entry.missingTwiceAt = nil
        entry.knownEndAt = nil
        entry.isAcknowledged = true
        entry.isKnownToIB = true
        entry.isEndedUnseen = false
        if let reason = event.orderState.rejectReason, !reason.isEmpty { entry.rejectReason = reason }
        guard let order = understood(entry, book: book) else { return .none }
        let words = IBContractMapper.text(event.orderState.completedStatus).map { Self.plainWords($0, of: order) }
        let ended = event.orderState.completedTime.flatMap(IBTimeText.moment) ?? entry.finished?.completedAt
        entry.order = order
        if let old = entry.finished, !old.isEndedUnseen, old.order == order, old.completedAt == ended, entry.brokerWords == words {
            keep(entry)
            return .none
        }
        let fallbackText = entry.finished.flatMap { $0.isEndedUnseen ? nil : $0.statusText } ?? ""
        let finished = CompletedOrder(order: order, completedAt: ended, statusText: words ?? fallbackText)
        entry.brokerWords = words
        entry.finished = finished
        say(entry, "ended")
        keep(entry)
        return .finished(finished)
    }

    /// IB ends an order whose time is over with the words "Expired (5)" (`GATEWAY-FACTS.md`): Keel says which time that was.
    private static func plainWords(_ words: String, of order: Order) -> String {
        guard CompletedOrderOutcome.infer(status: .cancelled, statusText: words) == .expired else { return words }
        switch order.tif {
        case .day: return CompletedOrder.expiredWithItsDay
        case .gtd: return CompletedOrder.expiredOnItsDate
        default: return "Expired"
        }
    }

    /// Clears `knownEndAt` for every order whose known end happened at or before a completed finished-orders request (`A242`).
    mutating func clearKnownEnd(atOrBefore moment: Date) {
        for id in arrival {
            guard let knownAt = entries[id]?.knownEndAt, knownAt <= moment else { continue }
            entries[id]?.knownEndAt = nil
        }
    }

    /// Whether any entry still has a known end not yet covered by a finished-orders reply (`A242`).
    var hasUnconfirmedKnownEnd: Bool {
        entries.values.contains { $0.knownEndAt != nil }
    }

    /// Puts words to the orders IB cancelled because the other side of their bracket was filled: IB calls that "Cancelled by Trader"
    /// too (`GATEWAY-FACTS.md`). Runs after a complete list of the finished orders.
    mutating func explainSiblings() {
        for (id, entry) in entries {
            guard let finished = entry.finished, finished.outcome == .cancelled, !finished.isEndedUnseen,
                  let group = finished.order.ocaGroup, let ended = finished.completedAt else { continue }
            let hasFilledSibling = entries.values.contains { other in
                guard other.id != id, let sibling = other.finished, sibling.outcome == .filled, sibling.order.ocaGroup == group,
                      let filled = sibling.completedAt else { return false }
                return abs(filled.timeIntervalSince(ended)) <= 5
            }
            if hasFilledSibling {
                entries[id]?.finished = CompletedOrder(
                    order: finished.order, completedAt: ended, outcome: .cancelled,
                    statusText: "Cancelled by IBKR: the other side of the bracket filled"
                )
            }
        }
    }

    /// Whether any open order (shown or unshown) is still missing from the latest open-order list (`A242`).
    var hasMissingOpenOrders: Bool {
        entries.values.contains { $0.finished == nil && $0.isAcknowledged && $0.timesMissing > 0 }
            || unshownEntries.values.contains { $0.timesMissing > 0 }
    }

    private func isCoveredByFills(_ entry: Entry, fills: FillSummary?) -> Bool {
        let filled = max(entry.reportedFilled ?? 0, fills?.filled ?? 0)
        let total = IBOrderMapper.quantity(entry.wire.totalQuantity) ?? entry.order?.totalQuantity ?? 0
        return total > 0 && filled >= total
    }

    /// Compares what Keel holds with a complete list of the open orders. An order missing from the list whose known fills
    /// already cover its whole size ends immediately as filled on that first complete list without waiting for a second list
    /// or finished orders (`A242`). Any other missing order increments `timesMissing`; missing twice records `missingTwiceAt`
    /// and, when `endMissing` is true, ends immediately as unseen (`A220`, `A240`).
    mutating func sweep(
        listed: [IBOpenOrderEvent],
        ownClientId: Int32,
        at now: Date,
        book: IBContractBook,
        fills: (Entry) -> FillSummary? = { _ in nil },
        excluding excludedIds: Set<String> = [],
        endMissing: Bool = true
    ) -> (isMissing: Bool, gone: [CompletedOrder]) {
        let present = Set(listed.compactMap {
            find(permId: $0.order.permId.flatMap { $0 != 0 ? $0 : nil }, clientId: $0.order.clientId ?? ownClientId, orderId: $0.orderId)?.id
        })
        var isMissing = false
        var gone: [CompletedOrder] = []
        for id in arrival {
            guard var entry = entries[id], entry.finished == nil, entry.isAcknowledged else { continue }
            if present.contains(id) {
                if entry.timesMissing != 0 || entry.missingTwiceAt != nil {
                    entry.timesMissing = 0
                    entry.missingTwiceAt = nil
                    entries[id] = entry
                }
                continue
            }
            let summary = fills(entry)
            if !excludedIds.contains(id), isCoveredByFills(entry, fills: summary) {
                if case .finished(let order) = endMissingEntry(&entry, fills: summary, at: now, book: book) {
                    gone.append(order)
                }
                continue
            }
            isMissing = true
            entry.timesMissing += 1
            if entry.timesMissing >= 2, entry.missingTwiceAt == nil {
                entry.missingTwiceAt = now
            }
            cause = "missing from the list"
            say(entry, "missing")
            if endMissing, entry.timesMissing >= 2 {
                if case .finished(let order) = endMissingEntry(&entry, fills: summary, at: now, book: book) { gone.append(order) }
            } else {
                entries[id] = entry
            }
        }
        let presentUnshown = Set(listed.compactMap { event -> Int64? in
            guard event.order.whatIf != true, isOfThisAccount(event.order),
                  let permId = event.order.permId, permId != 0 else { return nil }
            return permId
        })
        for permId in unshownEntries.keys.sorted() {
            guard var entry = unshownEntries[permId] else { continue }
            if presentUnshown.contains(permId) {
                entry.timesMissing = 0
                unshownEntries[permId] = entry
                continue
            }
            isMissing = true
            entry.timesMissing += 1
            cause = "missing from the list"
            log.write(.order, "unshown-missing", ["permId": permId, "timesMissing": entry.timesMissing, "by": cause])
            if entry.timesMissing >= 2 {
                forgetUnshown(permId: permId)
                log.write(.order, "unshown-ended", ["permId": permId, "by": cause])
            } else {
                unshownEntries[permId] = entry
            }
        }
        return (isMissing, gone)
    }

    /// Ends orders already missing from at least one complete open-order list whose known fills now cover their whole size (`A242`).
    @discardableResult
    mutating func finalizeFilledMissing(
        excluding excludedIds: Set<String>,
        at now: Date,
        book: IBContractBook,
        fills: (Entry) -> FillSummary?
    ) -> [CompletedOrder] {
        var gone: [CompletedOrder] = []
        for id in arrival {
            guard var entry = entries[id], entry.finished == nil, entry.isAcknowledged,
                  entry.timesMissing >= 1, !excludedIds.contains(id) else { continue }
            let summary = fills(entry)
            guard isCoveredByFills(entry, fills: summary) else { continue }
            if case .finished(let order) = endMissingEntry(&entry, fills: summary, at: now, book: book) {
                gone.append(order)
            }
        }
        return gone
    }

    /// Earliest `missingTwiceAt` among open orders eligible for unseen-end finalization (`A240`).
    func earliestMissingTwice(excluding excludedIds: Set<String>, keepUnansweredInDoubt: Bool) -> Date? {
        entries.values.compactMap { entry -> Date? in
            guard entry.finished == nil, entry.isAcknowledged, entry.timesMissing >= 2,
                  let since = entry.missingTwiceAt, !excludedIds.contains(entry.id) else { return nil }
            if keepUnansweredInDoubt, entry.isUnanswered, !entry.isKnownToIB { return nil }
            return since
        }.min()
    }

    /// Finalizes orders that have been missing from two complete open-order lists in a row and reached `dueBefore`,
    /// deciding filled vs ended-unseen from known fills (`A240`).
    @discardableResult
    mutating func finalizeMissing(
        dueBefore cutoff: Date,
        excluding excludedIds: Set<String>,
        keepUnansweredInDoubt: Bool,
        at now: Date,
        book: IBContractBook,
        fills: (Entry) -> FillSummary?
    ) -> [CompletedOrder] {
        var gone: [CompletedOrder] = []
        for id in arrival {
            guard var entry = entries[id], entry.finished == nil, entry.isAcknowledged, entry.timesMissing >= 2,
                  let since = entry.missingTwiceAt, since <= cutoff, !excludedIds.contains(id) else { continue }
            if keepUnansweredInDoubt, entry.isUnanswered, !entry.isKnownToIB { continue }
            if case .finished(let order) = endMissingEntry(&entry, fills: fills(entry), at: now, book: book) {
                gone.append(order)
            }
        }
        return gone
    }

    /// Clears missing-list counters on open orders when connectivity drops so reconnection always requires two fresh lists (`A240`).
    mutating func resetMissingCounts() {
        for id in arrival {
            guard entries[id]?.finished == nil else { continue }
            entries[id]?.timesMissing = 0
            entries[id]?.missingTwiceAt = nil
        }
    }

    /// Reconciles late or corrected fills against an already-ended order without re-publishing its end (`A240`).
    /// Returns `true` when `entry.finished` changed and the updated order list should be published.
    mutating func reconcileFills(
        permId: Int64?, clientId: Int32, orderId: Int32, summary: FillSummary, at now: Date, book: IBContractBook
    ) -> Bool {
        guard var entry = find(permId: permId.flatMap { $0 != 0 ? $0 : nil }, clientId: clientId, orderId: orderId),
              let old = entry.finished else { return false }
        let filled = max(entry.reportedFilled ?? 0, summary.filled)
        let total = IBOrderMapper.quantity(entry.wire.totalQuantity) ?? entry.order?.totalQuantity ?? 0
        if entry.isEndedUnseen {
            if filled > 0 { entry.filled = filled }
            if let avg = summary.averagePrice, avg > 0 { entry.averageFillPrice = avg }
            if total > 0, filled >= total {
                cause = "filled by late fills"
                entry.status = .filled
                entry.isEndedUnseen = false
                entry.whyHeld = nil
                guard let order = understood(entry, book: book) else { return false }
                entry.order = order
                entry.finished = CompletedOrder(
                    order: order, completedAt: summary.latestAt ?? old.completedAt ?? now, statusText: endWords(of: entry)
                )
                say(entry, "ended")
                keep(entry)
                return true
            }
            guard let order = understood(entry, book: book), order != old.order else { return false }
            entry.order = order
            entry.finished = CompletedOrder(
                order: order, completedAt: old.completedAt ?? now, outcome: .cancelled, statusText: CompletedOrder.endedUnseenText
            )
            keep(entry)
            return true
        }
        if old.outcome == .filled {
            if entry.brokerWords == nil || filled > (entry.filled ?? 0), filled > 0 { entry.filled = filled }
            if let avg = summary.averagePrice, avg > 0 { entry.averageFillPrice = avg }
            guard let order = understood(entry, book: book), order != old.order else { return false }
            entry.order = order
            let text = entry.brokerWords ?? endWords(of: entry)
            entry.finished = CompletedOrder(order: order, completedAt: old.completedAt ?? summary.latestAt ?? now, statusText: text)
            keep(entry)
            return true
        }
        if old.outcome == .cancelled {
            if filled > (entry.filled ?? 0) { entry.filled = filled }
            if entry.averageFillPrice == nil, let avg = summary.averagePrice, avg > 0 { entry.averageFillPrice = avg }
            guard let order = understood(entry, book: book), order != old.order else { return false }
            entry.order = order
            entry.finished = CompletedOrder(order: order, completedAt: old.completedAt, outcome: old.outcome, statusText: old.statusText)
            keep(entry)
            return true
        }
        return false
    }

    private mutating func endMissingEntry(_ entry: inout Entry, fills: FillSummary?, at now: Date, book: IBContractBook) -> Change {
        let filled = max(entry.reportedFilled ?? 0, fills?.filled ?? 0)
        if filled > 0 { entry.filled = filled }
        if let avg = fills?.averagePrice, avg > 0 { entry.averageFillPrice = avg }
        let total = IBOrderMapper.quantity(entry.wire.totalQuantity) ?? entry.order?.totalQuantity ?? 0
        entry.missingTwiceAt = nil
        entry.knownEndAt = nil
        if total > 0, filled >= total {
            cause = "filled by fills"
            entry.status = .filled
            entry.isEndedUnseen = false
            entry.whyHeld = nil
            return store(&entry, book: book, now: fills?.latestAt ?? now)
        }
        cause = "missing from the list"
        if entry.status.isWorking { entry.status = .cancelled }
        let isLost = entry.isUnanswered && !entry.isKnownToIB
        if !isLost { entry.whyHeld = nil }
        entry.isEndedUnseen = !isLost
        return store(&entry, book: book, now: now)
    }

    // MARK: - Private

    private func find(permId: Int64?, clientId: Int32?, orderId: Int32?) -> Entry? {
        if let permId, let id = idByPermId[permId] { return entries[id] }
        guard let clientId, let orderId, orderId != 0,
              let id = idByClientOrder[ClientOrder(clientId: clientId, orderId: orderId)], let entry = entries[id] else { return nil }
        // The Gateway counts order ids anew after a reset: the same pair with another permId is another order.
        if let permId, let known = entry.permId, known != permId { return nil }
        return entry
    }

    private func mapped(_ entry: Entry, book: IBContractBook) throws -> Order {
        guard let accountId else { throw BrokerError.notConnected }
        return try IBOrderMapper.order(
            from: entry.wire, contract: entry.contract,
            context: IBOrderMapper.Context(
                id: entry.id, accountId: accountId, orderId: entry.orderId, clientId: entry.clientId, status: entry.status,
                filled: entry.filled, averageFillPrice: entry.averageFillPrice, whyHeld: entry.whyHeld,
                knownTotal: entry.order?.totalQuantity,
                rejectReason: entry.rejectReason ?? (entry.status == .inactive ? entry.lastNotice : nil)
            ),
            book: book
        ).capped(at: entry.status.isWorking ? entry.priceCap : nil)
    }

    private mutating func store(_ entry: inout Entry, book: IBContractBook, now: Date, isKnownEnd: Bool = false) -> Change {
        guard let order = understood(entry, book: book) else { return .none }
        return store(&entry, order: order, now: now, isKnownEnd: isKnownEnd)
    }

    private mutating func store(_ entry: inout Entry, order: Order, now: Date, isKnownEnd: Bool = false) -> Change {
        let isNews = order != entry.order
        entry.order = order
        if entry.status.isTerminal, entry.finished == nil {
            if isKnownEnd { entry.knownEndAt = now }
            let finished = CompletedOrder(order: order, completedAt: now, statusText: endWords(of: entry))
            entry.finished = finished
            say(entry, "ended")
            keep(entry)
            return .finished(finished)
        }
        if isNews || entries[entry.id]?.status != entry.status { say(entry, isNews ? "changed" : "same") }
        keep(entry)
        return isNews ? .updated(order) : .none
    }

    private func findUnshownPermId(permId: Int64?, clientId: Int32, orderId: Int32) -> Int64? {
        if let permId, unshownEntries[permId] != nil { return permId }
        guard orderId != 0,
              let known = unshownPermByClientOrder[ClientOrder(clientId: clientId, orderId: orderId)],
              unshownEntries[known] != nil else { return nil }
        if let permId, known != permId { return nil }
        return known
    }

    private mutating func recordUnshown(
        permId: Int64, contract: IBWireContract, wire: IBWireOrder, clientId: Int32, orderId: Int32, status: IBOrderStatus
    ) {
        guard let accountId else { return }
        guard status.isWorking else {
            if unshownEntries[permId] != nil {
                forgetUnshown(permId: permId)
                log.write(.order, "unshown-ended", ["permId": permId, "by": cause, "status": status])
            }
            return
        }
        let action = wire.action.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let side: OrderSide? = action.hasPrefix("B") ? .buy : action.hasPrefix("S") ? .sell : nil
        let order = UnshownOrder(
            permId: Int(permId),
            accountId: accountId,
            symbol: IBContractMapper.text(contract.symbol) ?? IBContractMapper.text(contract.localSymbol) ?? "",
            localSymbol: IBContractMapper.text(contract.localSymbol),
            currency: IBContractMapper.text(contract.currency)?.uppercased(),
            contractKind: UnshownContractKind(ibSecType: contract.secType),
            side: side,
            totalQuantity: IBOrderMapper.quantity(wire.totalQuantity).flatMap { $0 > 0 ? $0 : nil },
            cashQuantity: wire.cashQty.flatMap { $0.isFinite && $0 > 0 ? $0 : nil },
            clientId: Int(clientId),
            orderId: Int(orderId),
            status: status
        )
        let previous = unshownEntries[permId]
        unshownEntries[permId] = UnshownEntry(order: order, clientId: clientId, orderId: orderId, timesMissing: 0)
        if orderId != 0 { unshownPermByClientOrder[ClientOrder(clientId: clientId, orderId: orderId)] = permId }
        if previous?.order != order {
            log.writeWhenChanged(.order, "unshown", of: "perm-\(permId)", [
                "permId": permId, "symbol": order.symbol, "secType": contract.secType, "currency": order.currency,
                "side": order.side, "quantity": order.totalQuantity, "cashQty": order.cashQuantity,
                "clientId": clientId, "orderId": orderId, "status": status, "by": cause
            ])
        }
    }

    private mutating func applyUnshownStatus(_ rawStatus: String, permId: Int64) {
        guard var entry = unshownEntries[permId], let status = IBOrderStatus(rawValue: rawStatus) else { return }
        if status.isWorking {
            let updated = entry.order.withStatus(status)
            let changed = updated != entry.order
            entry.order = updated
            entry.timesMissing = 0
            unshownEntries[permId] = entry
            if changed {
                log.write(.order, "unshown-status", ["permId": permId, "status": status, "by": cause])
            }
        } else {
            forgetUnshown(permId: permId)
            log.write(.order, "unshown-ended", ["permId": permId, "status": status, "by": cause])
        }
    }

    private mutating func forgetUnshown(permId: Int64) {
        guard let removed = unshownEntries.removeValue(forKey: permId) else { return }
        if let clientId = removed.clientId, let orderId = removed.orderId, orderId != 0,
           unshownPermByClientOrder[ClientOrder(clientId: clientId, orderId: orderId)] == permId {
            unshownPermByClientOrder[ClientOrder(clientId: clientId, orderId: orderId)] = nil
        }
    }

    private func endWords(of entry: Entry) -> String {
        switch entry.status {
        case .filled: return "Filled Size: \(IBOrderMapper.quantity(entry.filled) ?? entry.order?.filledQuantity ?? 0)"
        case .inactive: return entry.rejectReason ?? entry.lastNotice ?? "Rejected"
        default:
            let isLost = entry.isUnanswered && !entry.isKnownToIB
            if let reason = entry.cancelReason { return reason }
            if isLost { return CompletedOrder.neverArrivedText }
            return entry.isEndedUnseen ? CompletedOrder.endedUnseenText : "Cancelled"
        }
    }

    // MARK: - The log (`A53`)

    /// The order as Keel has it, or nothing, with a line, when its fields make no order.
    private func understood(_ entry: Entry, book: IBContractBook) -> Order? {
        do { return try mapped(entry, book: book) } catch {
            log.writeWhenChanged(.order, "not-understood", of: entry.id, about(entry).with(["by": cause, "error": String(describing: error)]))
            return nil
        }
    }

    /// The old and the new status and what caused it. `entries` still has the order as it was.
    private func say(_ entry: Entry, _ result: String) {
        guard !log.isSilent else { return }
        log.write(.order, "status", about(entry).with([
            "from": entries[entry.id]?.status, "to": entry.status, "by": cause, "result": result, "filled": entry.filled,
            "price": entry.averageFillPrice, "held": entry.whyHeld, "why": entry.rejectReason ?? entry.cancelReason,
            "timesMissing": entry.timesMissing > 0 ? entry.timesMissing : nil
        ]))
    }

    private func about(_ entry: Entry) -> LogFields {
        (["id": entry.id, "orderId": entry.orderId, "permId": entry.permId, "parentId": entry.wire.parentId, "group": entry.wire.ocaGroup] as LogFields)
            .with(IBLogbook.fields(of: entry.contract)).with(["tradeDate": SessionSchedule.usEquities.tradeDate(at: clock.now)])
    }

    private func sayUnknown(orderId: Int32, clientId: Int32, permId: Int64?, status: String?) {
        log.writeWhenChanged(.order, "unknown", of: "\(clientId) \(orderId) \(permId ?? 0)", [
            "orderId": orderId, "clientId": clientId, "permId": permId, "status": status, "by": cause
        ])
    }

    /// The lists of a Gateway with several accounts name such an order again and again: one line for each.
    private func sayOfAnotherAccount(orderId: Int32, clientId: Int32, permId: Int64?) {
        log.writeWhenChanged(.order, "of-another-account", of: "\(clientId) \(orderId) \(permId ?? 0)", [
            "orderId": orderId, "clientId": clientId, "permId": permId, "by": cause
        ])
    }

    private mutating func keep(_ entry: Entry) {
        if entries[entry.id] == nil { arrival.append(entry.id) }
        entries[entry.id] = entry
        if let permId = entry.permId { idByPermId[permId] = entry.id }
        if let clientId = entry.clientId, let orderId = entry.orderId, orderId != 0 {
            idByClientOrder[ClientOrder(clientId: clientId, orderId: orderId)] = entry.id
        }
    }

    /// Maps every order anew, after Keel learned more about the contracts.
    mutating func remap(book: IBContractBook) {
        for id in arrival {
            guard var entry = entries[id], let order = try? mapped(entry, book: book) else { continue }
            entry.order = order
            if let old = entry.finished {
                entry.finished = CompletedOrder(order: order, completedAt: old.completedAt, outcome: old.outcome, statusText: old.statusText)
            }
            entries[id] = entry
        }
    }

    var contracts: [IBWireContract] { arrival.compactMap { entries[$0]?.contract } }
}
