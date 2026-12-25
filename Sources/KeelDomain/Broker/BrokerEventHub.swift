import Foundation
import Synchronization

/// Current broker state replayed at the head of every new `KeelBroker.events()` stream (`PLAN.md` `T21` §3).
///
/// Replaying the current connection, gateway metadata, account snapshot, positions, and orders atomically when
/// a subscriber attaches guarantees that no state transition can fall between an initial read and the live stream.
public struct BrokerStateSnapshot: Sendable, Hashable, Codable {
    public var connection: BrokerConnectionState
    public var gatewayInfo: GatewayInfoSnapshot?
    public var account: AccountFigures?
    public var positions: [Position]?
    /// The account that `positions` and the orders belong to.
    public var accountId: AccountNumber? { connection.accountId ?? account?.accountId ?? gatewayInfo?.accountId }
    public var openOrders: [Order]?
    public var completedOrders: [CompletedOrder]?

    public init(
        connection: BrokerConnectionState = .disconnected,
        gatewayInfo: GatewayInfoSnapshot? = nil,
        account: AccountFigures? = nil,
        positions: [Position]? = nil,
        openOrders: [Order]? = nil,
        completedOrders: [CompletedOrder]? = nil
    ) {
        self.connection = connection
        self.gatewayInfo = gatewayInfo
        self.account = account
        self.positions = positions
        self.openOrders = openOrders
        self.completedOrders = completedOrders
    }

    /// Ordered initial-state events emitted when a caller subscribes to `events()`.
    public var initialEvents: [BrokerEvent] {
        var out: [BrokerEvent] = [.connectionChanged(connection)]
        if let gatewayInfo {
            out.append(.gatewayInfoUpdated(gatewayInfo))
        }
        if let account {
            out.append(.accountUpdated(account))
        }
        guard let accountId else { return out }
        if let positions {
            out.append(.positionsUpdated(accountId: accountId, positions: positions))
        }
        if openOrders != nil || completedOrders != nil {
            out.append(
                .ordersSnapshot(
                    accountId: accountId,
                    open: openOrders ?? [],
                    completed: completedOrders ?? []
                )
            )
        }
        return out
    }

    /// Another account is named: nothing of the one before stays.
    private mutating func forgetAccount(unlessIt next: AccountNumber?) {
        guard let next, next != accountId else { return }
        (account, positions, openOrders, completedOrders) = (nil, nil, nil, nil)
    }

    /// Folds an outgoing `BrokerEvent` into this cached snapshot so late subscribers observe the newest state.
    public mutating func apply(_ event: BrokerEvent) {
        // Late words about an account that is not shown any more change nothing.
        if let owner = event.accountId, let accountId, owner != accountId { return }
        switch event {
        case .connectionChanged(let nextConnection):
            forgetAccount(unlessIt: nextConnection.accountId)
            connection = nextConnection

        case .gatewayInfoUpdated(let nextGateway):
            forgetAccount(unlessIt: nextGateway.accountId)
            gatewayInfo = nextGateway

        case .dataBudgetUpdated(let nextBudget):
            if let gw = gatewayInfo {
                gatewayInfo = GatewayInfoSnapshot(
                    host: gw.host,
                    port: gw.port,
                    clientId: gw.clientId,
                    accountId: gw.accountId,
                    accountMode: gw.accountMode,
                    serverVersion: gw.serverVersion,
                    gatewayVersionLabel: gw.gatewayVersionLabel,
                    isReadOnlyAPI: gw.isReadOnlyAPI,
                    nightlyRestartMinuteET: gw.nightlyRestartMinuteET,
                    nightlyRestartLabel: gw.nightlyRestartLabel,
                    autoReconnect: gw.autoReconnect,
                    usEquitiesPermission: gw.usEquitiesPermission,
                    usEquitiesPermissionLabel: gw.usEquitiesPermissionLabel,
                    usOptionsPermission: gw.usOptionsPermission,
                    usOptionsPermissionLabel: gw.usOptionsPermissionLabel,
                    delayedSymbols: gw.delayedSymbols,
                    farms: gw.farms,
                    budget: nextBudget,
                    unreadMessages: gw.unreadMessages,
                    readOnlyReasons: gw.readOnlyReasons,
                    problem: gw.problem,
                    showsOrders: gw.showsOrders,
                    knowsPositions: gw.knowsPositions,
                    knowsOrders: gw.knowsOrders,
                    dataSeen: gw.dataSeen
                )
            }

        case .accountUpdated(let nextAccount):
            account = nextAccount

        case .accountPnLUpdated(_, let livePnL):
            if let currentAccount = account {
                account = AccountProjection.mergingLivePnL(
                    snapshot: currentAccount,
                    livePnL: livePnL
                )
            }

        case .positionsUpdated(_, let nextPositions):
            positions = nextPositions

        case .positionPnLUpdated(_, let positionId, let marketPrice, let dayPnL, let unrealizedPnL, let realizedPnL):
            if var list = positions,
               let idx = list.firstIndex(where: { $0.id == positionId }) {
                let existing = list[idx]
                if let updated = try? Position(
                    id: existing.id,
                    accountId: existing.accountId,
                    contract: existing.contract,
                    quantity: existing.quantity,
                    averagePrice: existing.averagePrice,
                    marketPrice: marketPrice ?? existing.marketPrice,
                    previousClose: existing.previousClose,
                    dayPnL: dayPnL ?? existing.dayPnL,
                    unrealizedPnL: unrealizedPnL ?? existing.unrealizedPnL,
                    realizedPnL: realizedPnL ?? existing.realizedPnL,
                    greeks: existing.greeks
                ) {
                    list[idx] = updated
                    positions = list
                }
            }

        case .ordersSnapshot(_, let open, let completed):
            openOrders = open
            completedOrders = completed

        case .orderUpdated(let updatedOrder):
            var open = openOrders ?? []
            var completed = completedOrders ?? []
            if updatedOrder.status.isWorking {
                if let idx = open.firstIndex(where: { $0.id == updatedOrder.id }) {
                    open[idx] = updatedOrder
                } else {
                    open.append(updatedOrder)
                }
                completed.removeAll { $0.id == updatedOrder.id }
            } else {
                open.removeAll { $0.id == updatedOrder.id }
                if updatedOrder.status == .filled
                    || updatedOrder.status == .cancelled
                    || updatedOrder.status == .apiCancelled
                    || updatedOrder.status == .inactive {
                    let prior = completed.first { $0.id == updatedOrder.id }
                    completed.removeAll { $0.id == updatedOrder.id }
                    let defaultText: String
                    if let priorText = prior?.statusText, !priorText.isEmpty {
                        defaultText = priorText
                    } else if let reject = updatedOrder.rejectReason, !reject.isEmpty {
                        defaultText = reject
                    } else if updatedOrder.status == .filled {
                        defaultText = "Filled Size: \(updatedOrder.filledQuantity)"
                    } else {
                        defaultText = updatedOrder.status.displayLabel
                    }
                    completed.insert(
                        CompletedOrder(
                            order: updatedOrder,
                            completedAt: prior?.completedAt,
                            statusText: defaultText
                        ),
                        at: 0
                    )
                }
            }
            openOrders = open
            completedOrders = completed

        case .orderCancelled(_, let orderId, let reason, let timestamp):
            finishOrder(id: orderId, as: .cancelled, words: reason, at: timestamp)

        case .orderRejected(_, let orderId, _, let reason):
            finishOrder(id: orderId, as: .inactive, outcome: .rejected, words: reason, at: nil)

        case .executionRecorded(let execution):
            // The status of a filled order comes without a time: it is the time of its last fill.
            if let idx = completedOrders?.firstIndex(where: { finished in
                finished.outcome == .filled && finished.order.isOrder(of: execution)
            }), let finished = completedOrders?[idx], (finished.completedAt ?? .distantPast) < execution.timestamp {
                completedOrders?[idx] = CompletedOrder(
                    order: finished.order,
                    completedAt: execution.timestamp,
                    outcome: finished.outcome,
                    statusText: finished.statusText
                )
            }

        case .optionGreeksUpdated(let contract, let greeks):
            if let idx = positions?.firstIndex(where: { $0.contract.id == contract.id }),
               let position = positions?[idx],
               let updated = try? Position(
                   id: position.id,
                   accountId: position.accountId,
                   contract: position.contract,
                   quantity: position.quantity,
                   averagePrice: position.averagePrice,
                   marketPrice: position.marketPrice,
                   previousClose: position.previousClose,
                   dayPnL: position.dayPnL,
                   unrealizedPnL: position.unrealizedPnL,
                   realizedPnL: position.realizedPnL,
                   greeks: greeks
               ) {
                positions?[idx] = updated
            }

        default:
            break
        }
    }

    /// Moves an order that ends to the finished ones, or completes the entry that its last update has already made there.
    private mutating func finishOrder(
        id: String,
        as status: IBOrderStatus,
        outcome: CompletedOrderOutcome? = nil,
        words: String,
        at timestamp: Date?
    ) {
        var completed = completedOrders ?? []
        if let idx = completed.firstIndex(where: { $0.id == id }) {
            let existing = completed[idx]
            completed[idx] = CompletedOrder(
                order: existing.order,
                completedAt: existing.completedAt ?? timestamp,
                outcome: outcome,
                statusText: words.isEmpty ? existing.statusText : words
            )
        } else if let order = openOrders?.first(where: { $0.id == id }) {
            completed.insert(
                CompletedOrder(
                    order: order.ended(as: status, rejectReason: outcome == .rejected && !words.isEmpty ? words : nil),
                    completedAt: timestamp,
                    outcome: outcome,
                    statusText: words.isEmpty ? status.displayLabel : words
                ),
                at: 0
            )
        } else {
            return
        }
        openOrders?.removeAll { $0.id == id }
        completedOrders = completed
    }
}

/// Reusable multi-subscriber `BrokerEvent` hub shared by `SimulatedBroker` and `IBBroker` (`PLAN.md` `T21` §3).
///
/// Guarantees:
/// 1. Every caller of `subscribe()` receives its own independent `AsyncStream<BrokerEvent>` seeded atomically
///    with the current `BrokerStateSnapshot` (`connection`, `gatewayInfo`, `account`, `positions`, `orders`),
///    so no event can fall between an initial read and the stream.
/// 2. Connection, gateway, account, position, order, and execution events are never dropped.
/// 3. For a slow reader, unread `quoteUpdated`, `depthUpdated`, and `optionGreeksUpdated` events are merged
///    in `O(1)` amortized time to at most one newest waiting event per `Contract.id`, keeping memory bounded.
/// 4. A reader that watches alerts (`feed()`) also gets the prices and deltas at which the course turned while it did not read,
///    at most `mostTurns` for each contract: a level that was crossed and left again meanwhile is not lost.
public final class BrokerEventHub: Sendable {
    private enum CoalesceKey: Hashable, Sendable {
        case quote(contractId: String)
        case depth(contractId: String)
        case greeks(contractId: String)
    }

    /// How many turns of one contract wait at most. Beyond that the smallest move goes, never the highest or the lowest.
    private static let mostTurns = 16

    private struct SubscriberQueue: Sendable {
        struct Slot: Sendable {
            let seq: UInt64
            let event: BrokerEvent
        }

        var keepsTurns: Bool = false
        var slots: [Slot?] = []
        var head: Int = 0
        var liveCount: Int = 0
        var deliveredCount: Int = 0
        var nextSeq: UInt64 = 0
        var lastPoppedSeq: UInt64 = 0
        var completedSeq: UInt64 = 0
        var isTerminated: Bool = false
        var waitingConsumer: CheckedContinuation<BrokerEvent?, Never>?
        var indexByCoalesceKey: [CoalesceKey: Int] = [:]
        /// The waiting turns before the newest event of a key, oldest first.
        private var turnsByKey: [CoalesceKey: [Int]] = [:]
        private var lastValueRead: [CoalesceKey: Double] = [:]

        /// Nothing waits, and what was taken last has been worked off: the reader has come back for more.
        var isRead: Bool { liveCount == 0 && (waitingConsumer != nil || isTerminated) }

        private static func coalesceKey(for event: BrokerEvent) -> CoalesceKey? {
            switch event {
            case .quoteUpdated(let contractId, _):
                return .quote(contractId: contractId)
            case .depthUpdated(let contractId, _):
                return .depth(contractId: contractId)
            case .optionGreeksUpdated(let contract, _):
                return .greeks(contractId: contract.id)
            default:
                return nil
            }
        }

        /// What alerts measure on an event that is merged. A book has none.
        private static func value(of event: BrokerEvent?) -> Double? {
            switch event {
            case .quoteUpdated(let contractId, let quote):
                Contract.isOptionId(contractId) ? quote.midpoint ?? quote.last : quote.last ?? quote.midpoint
            case .optionGreeksUpdated(_, let greeks):
                greeks.delta
            default:
                nil
            }
        }

        /// Whether the course turned at the waiting event `idx`, seen from the one before it and from `next`.
        private func isTurn(at idx: Int, of key: CoalesceKey, before next: BrokerEvent) -> Bool {
            guard keepsTurns, let here = Self.value(of: slots[idx]?.event), let after = Self.value(of: next) else { return false }
            let before = turnsByKey[key]?.last.flatMap { Self.value(of: slots[$0]?.event) } ?? lastValueRead[key]
            guard let before else { return here != after }
            return (here - before) * (after - here) < 0
        }

        private mutating func keepTurn(at idx: Int, of key: CoalesceKey, before next: BrokerEvent) {
            var turns = turnsByKey[key, default: []]
            turns.append(idx)
            if turns.count > BrokerEventHub.mostTurns {
                let values = turns.map { Self.value(of: slots[$0]?.event) ?? 0 }
                func move(_ place: Int) -> Double { values[place] - values[place + 1] }
                let place = (0..<turns.count - 1).min { abs(move($0)) < abs(move($1)) } ?? 0
                // The turns on either side go at least as far, so the pair takes no extreme with it. At the two ends one side is open:
                // there only the turn goes that the other side outdoes.
                let isOpenAfter = place == turns.count - 2 && ((Self.value(of: next) ?? 0) - values[place]) * move(place) <= 0
                let gone = place == 0 ? 0..<1 : isOpenAfter ? place + 1..<place + 2 : place..<place + 2
                for turn in turns[gone] { slots[turn] = nil }
                turns.removeSubrange(gone)
                liveCount -= gone.count
            }
            turnsByKey[key] = turns
        }

        mutating func enqueue(_ event: BrokerEvent) {
            guard !isTerminated else { return }
            let key = Self.coalesceKey(for: event)
            if let key,
               let oldIdx = indexByCoalesceKey[key],
               oldIdx >= head,
               oldIdx < slots.count,
               slots[oldIdx] != nil {
                if isTurn(at: oldIdx, of: key, before: event) {
                    keepTurn(at: oldIdx, of: key, before: event)
                } else {
                    slots[oldIdx] = nil
                    liveCount -= 1
                }
            }

            nextSeq &+= 1
            let newIdx = slots.count
            slots.append(Slot(seq: nextSeq, event: event))
            liveCount += 1
            if let key {
                indexByCoalesceKey[key] = newIdx
            }
            maybeCompact()
        }

        mutating func popNext() -> BrokerEvent? {
            while head < slots.count {
                let idx = head
                head += 1
                guard let slot = slots[idx] else { continue }
                let event = slot.event
                slots[idx] = nil
                liveCount -= 1
                if let key = Self.coalesceKey(for: event) {
                    if indexByCoalesceKey[key] == idx {
                        indexByCoalesceKey.removeValue(forKey: key)
                    }
                    if keepsTurns {
                        if turnsByKey[key]?.first == idx { turnsByKey[key]?.removeFirst() }
                        lastValueRead[key] = Self.value(of: event)
                    }
                }
                lastPoppedSeq = liveCount == 0 ? max(lastPoppedSeq, nextSeq) : max(lastPoppedSeq, slot.seq)
                if liveCount == 0 {
                    slots.removeAll(keepingCapacity: true)
                    head = 0
                    indexByCoalesceKey.removeAll(keepingCapacity: true)
                } else {
                    maybeCompact()
                }
                return event
            }
            slots.removeAll(keepingCapacity: true)
            head = 0
            liveCount = 0
            indexByCoalesceKey.removeAll(keepingCapacity: true)
            return nil
        }

        private mutating func maybeCompact() {
            let deadSlots = slots.count - liveCount
            guard deadSlots >= 512 && deadSlots >= liveCount else { return }

            var compacted: [Slot?] = []
            compacted.reserveCapacity(liveCount)
            var rebuiltTurns: [CoalesceKey: [Int]] = [:]
            var rebuiltKeys: [CoalesceKey: Int] = [:]
            rebuiltKeys.reserveCapacity(indexByCoalesceKey.count)

            for idx in head..<slots.count {
                guard let slot = slots[idx] else { continue }
                let newIdx = compacted.count
                compacted.append(slot)
                if let key = Self.coalesceKey(for: slot.event) {
                    if let turn = rebuiltKeys[key] { rebuiltTurns[key, default: []].append(turn) }
                    rebuiltKeys[key] = newIdx
                }
            }

            slots = compacted
            head = 0
            liveCount = compacted.count
            indexByCoalesceKey = rebuiltKeys
            turnsByKey = rebuiltTurns
        }
    }

    private struct HubState: Sendable {
        var snapshot: BrokerStateSnapshot
        var subscribers: [UUID: SubscriberQueue] = [:]
        var isHubFinished: Bool = false
    }

    private final class SubscriptionLifecycleToken: Sendable {
        let hub: BrokerEventHub
        let subscriberId: UUID

        init(hub: BrokerEventHub, subscriberId: UUID) {
            self.hub = hub
            self.subscriberId = subscriberId
        }

        func next() async -> BrokerEvent? {
            await hub.nextEvent(for: subscriberId)
        }

        deinit {
            hub.unsubscribe(subscriberId)
        }
    }

    private let state: Mutex<HubState>
    private let log: KeelLog
    private let clock: any KeelClock

    /// `clock` says to which trade date an order in the log belongs.
    public init(
        initialState: BrokerStateSnapshot = BrokerStateSnapshot(), log: KeelLog = .silent, clock: any KeelClock = SystemClock()
    ) {
        self.state = Mutex(HubState(snapshot: initialState))
        self.log = log
        self.clock = clock
    }

    deinit {
        finishAll()
    }

    // MARK: - Current State Management

    /// Returns the hub's current cached `BrokerStateSnapshot`.
    public func stateSnapshot() -> BrokerStateSnapshot {
        state.withLock { $0.snapshot }
    }

    /// Replaces the hub's cached `BrokerStateSnapshot` without emitting events to existing subscribers.
    public func setState(_ snapshot: BrokerStateSnapshot) {
        state.withLock { hubState in
            hubState.snapshot = snapshot
        }
    }

    /// Mutates the hub's cached `BrokerStateSnapshot` in place without emitting events to existing subscribers.
    public func modifyState(_ transform: (inout BrokerStateSnapshot) -> Void) {
        state.withLock { hubState in
            transform(&hubState.snapshot)
        }
    }

    // MARK: - Stream Subscription

    /// Creates an independent `AsyncStream<BrokerEvent>` starting with the hub's current state snapshot.
    public func subscribe() -> AsyncStream<BrokerEvent> {
        subscribeTracked().stream
    }

    /// Creates an independent `AsyncStream<BrokerEvent>` alongside its subscriber `UUID` for diagnostics and deterministic test watermarks.
    public func subscribeTracked() -> (id: UUID, stream: AsyncStream<BrokerEvent>) {
        subscribe(keepsTurns: false)
    }

    /// The stream for a reader that watches alerts, with word whether it has read everything.
    public func feed() -> BrokerEventFeed {
        let (id, stream) = subscribe(keepsTurns: true)
        return BrokerEventFeed(
            events: stream,
            isRead: { [weak self] in
                self?.state.withLock { $0.subscribers[id]?.isRead ?? true } ?? true
            },
            mark: { [weak self] in
                let target = self?.state.withLock { $0.subscribers[id]?.nextSeq } ?? 0
                return { [weak self] in
                    self?.state.withLock { hubState in
                        guard let sub = hubState.subscribers[id] else { return true }
                        return sub.isTerminated || sub.completedSeq >= target
                    } ?? true
                }
            }
        )
    }

    private func subscribe(keepsTurns: Bool) -> (id: UUID, stream: AsyncStream<BrokerEvent>) {
        let id = UUID()
        state.withLock { hubState in
            var queue = SubscriberQueue(keepsTurns: keepsTurns)
            for initial in hubState.snapshot.initialEvents {
                queue.enqueue(initial)
            }
            if hubState.isHubFinished {
                queue.isTerminated = true
            }
            hubState.subscribers[id] = queue
        }

        let token = SubscriptionLifecycleToken(hub: self, subscriberId: id)
        let stream = AsyncStream<BrokerEvent>(
            unfolding: {
                await token.next()
            },
            onCancel: { [weak self] in
                self?.unsubscribe(id)
            }
        )
        return (id, stream)
    }

    // MARK: - Publishing & Termination

    /// Publishes a single `BrokerEvent`, folding it into the cached state snapshot and delivering/coalescing to all subscribers.
    public func publish(_ event: BrokerEvent) {
        publish([event])
    }

    /// Publishes an ordered batch of `BrokerEvent`s atomically under one lock acquisition.
    public func publish(_ events: [BrokerEvent]) {
        guard !events.isEmpty else { return }
        // Here every event still stands by itself: behind this place quotes that nobody has read yet are put together.
        for event in events { log.event(event, now: clock.now) }

        let resumptions: [(CheckedContinuation<BrokerEvent?, Never>, BrokerEvent?)] = state.withLock { hubState in
            guard !hubState.isHubFinished else { return [] }
            for event in events {
                hubState.snapshot.apply(event)
            }
            guard !hubState.subscribers.isEmpty else { return [] }

            var ready: [(CheckedContinuation<BrokerEvent?, Never>, BrokerEvent?)] = []
            let subscriberIds = Array(hubState.subscribers.keys)
            for id in subscriberIds {
                guard var sub = hubState.subscribers[id], !sub.isTerminated else { continue }
                for event in events {
                    sub.enqueue(event)
                }
                if let waiter = sub.waitingConsumer, let next = sub.popNext() {
                    sub.waitingConsumer = nil
                    sub.deliveredCount += 1
                    ready.append((waiter, next))
                }
                hubState.subscribers[id] = sub
            }
            return ready
        }

        for (continuation, event) in resumptions {
            continuation.resume(returning: event)
        }
    }

    /// Finishes all active streams (waking idle consumers immediately; subscribers with unread events finish once drained)
    /// and resets the hub's termination flag only when `permanentlyClose` is `false`.
    public func finishAll(permanentlyClose: Bool = false) {
        let parkedWaiters: [CheckedContinuation<BrokerEvent?, Never>] = state.withLock { hubState in
            if permanentlyClose {
                hubState.isHubFinished = true
            }
            var waiters: [CheckedContinuation<BrokerEvent?, Never>] = []
            var remaining: [UUID: SubscriberQueue] = [:]
            for (id, var sub) in hubState.subscribers {
                sub.isTerminated = true
                if let waiter = sub.waitingConsumer {
                    sub.waitingConsumer = nil
                    waiters.append(waiter)
                } else if sub.liveCount > 0 {
                    remaining[id] = sub
                }
            }
            hubState.subscribers = remaining
            return waiters
        }

        for waiter in parkedWaiters {
            waiter.resume(returning: nil)
        }
    }

    // MARK: - Diagnostics & Test Inspection

    /// Number of currently registered subscriber queues.
    public var activeSubscriberCount: Int {
        state.withLock { $0.subscribers.count }
    }

    /// Number of unread events currently queued (post-coalescing) for `subscriberId`.
    public func pendingEventCount(for subscriberId: UUID) -> Int {
        state.withLock { $0.subscribers[subscriberId]?.liveCount ?? 0 }
    }

    /// Total number of events popped/delivered so far to `subscriberId`.
    public func deliveredEventCount(for subscriberId: UUID) -> Int {
        state.withLock { $0.subscribers[subscriberId]?.deliveredCount ?? 0 }
    }

    /// Internal backing-array slot count for verifying bounded memory compaction in `BrokerEventHubTests`.
    internal func allocatedSlotCount(for subscriberId: UUID) -> Int {
        state.withLock { $0.subscribers[subscriberId]?.slots.count ?? 0 }
    }

    // MARK: - Private Async Demand & Unsubscribe Plumbing

    fileprivate func unsubscribe(_ subscriberId: UUID) {
        let waiter: CheckedContinuation<BrokerEvent?, Never>? = state.withLock { hubState in
            guard var sub = hubState.subscribers.removeValue(forKey: subscriberId) else {
                return nil
            }
            let parked = sub.waitingConsumer
            sub.waitingConsumer = nil
            sub.isTerminated = true
            return parked
        }
        waiter?.resume(returning: nil)
    }

    fileprivate func nextEvent(for subscriberId: UUID) async -> BrokerEvent? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<BrokerEvent?, Never>) in
                // A stream has one waiting reader: a second one takes its place, and the first one's wait ends.
                typealias Decision = (resumeImmediately: Bool, value: BrokerEvent?, replaced: CheckedContinuation<BrokerEvent?, Never>?)
                let decision: Decision = state.withLock { hubState in
                    guard var sub = hubState.subscribers[subscriberId] else {
                        return (true, nil, nil)
                    }
                    sub.completedSeq = max(sub.completedSeq, sub.lastPoppedSeq)
                    if Task.isCancelled {
                        hubState.subscribers.removeValue(forKey: subscriberId)
                        return (true, nil, sub.waitingConsumer)
                    }
                    if let next = sub.popNext() {
                        sub.deliveredCount += 1
                        if sub.isTerminated && sub.liveCount == 0 {
                            hubState.subscribers.removeValue(forKey: subscriberId)
                        } else {
                            hubState.subscribers[subscriberId] = sub
                        }
                        return (true, next, nil)
                    }
                    if sub.isTerminated || hubState.isHubFinished {
                        hubState.subscribers.removeValue(forKey: subscriberId)
                        return (true, nil, sub.waitingConsumer)
                    }
                    let replaced = sub.waitingConsumer
                    sub.waitingConsumer = continuation
                    hubState.subscribers[subscriberId] = sub
                    return (false, nil, replaced)
                }

                decision.replaced?.resume(returning: nil)
                if decision.resumeImmediately {
                    continuation.resume(returning: decision.value)
                }
            }
        } onCancel: {
            self.unsubscribe(subscriberId)
        }
    }
}
