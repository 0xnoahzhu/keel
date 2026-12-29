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
    public var unshownOpenOrders: [UnshownOrder]?
    public var completedOrders: [CompletedOrder]?

    public init(
        connection: BrokerConnectionState = .disconnected,
        gatewayInfo: GatewayInfoSnapshot? = nil,
        account: AccountFigures? = nil,
        positions: [Position]? = nil,
        openOrders: [Order]? = nil,
        unshownOpenOrders: [UnshownOrder]? = nil,
        completedOrders: [CompletedOrder]? = nil
    ) {
        self.connection = connection
        self.gatewayInfo = gatewayInfo
        self.account = account
        self.positions = positions
        self.openOrders = openOrders
        self.unshownOpenOrders = unshownOpenOrders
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
        if let unshownOpenOrders {
            out.append(.unshownOrdersUpdated(accountId: accountId, orders: unshownOpenOrders))
        }
        return out
    }

    /// Another account is named: nothing of the one before stays.
    private mutating func forgetAccount(unlessIt next: AccountNumber?) {
        guard let next, next != accountId else { return }
        (account, positions, openOrders, unshownOpenOrders, completedOrders) = (nil, nil, nil, nil, nil)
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
                    knowsFinishedOrders: gw.knowsFinishedOrders,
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

        case .unshownOrdersUpdated(_, let orders):
            unshownOpenOrders = orders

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
/// 3. For a slow reader, unread `quoteUpdated`, `depthUpdated`, `optionGreeksUpdated`, `accountPnLUpdated`,
///    and `positionPnLUpdated` events are merged in `O(1)` amortized time to at most one newest waiting event per key,
///    preserving any optional PnL fields from replaced events and keeping memory bounded.
/// 4. A reader that watches alerts (`feed()`) also gets the prices, deltas, and P&L values at which the course turned
///    while it did not read, at most `mostTurns` for each key: a level that was crossed and left again meanwhile is not lost.
public final class BrokerEventHub: Sendable {
    private enum CoalesceKey: Hashable, Sendable {
        case quote(contractId: String)
        case depth(contractId: String)
        case greeks(contractId: String)
        case accountPnL(accountId: AccountNumber)
        case positionPnL(accountId: AccountNumber, positionId: String)
    }

    /// How many turns of one contract wait at most. Beyond that the smallest move goes, never the highest or the lowest.
    private static let mostTurns = 16
    /// Maximum remembered last-read values per subscriber queue so long sessions with many opened symbols stay bounded.
    private static let maxRememberedValues = 512

    private struct SubscriberQueue: Sendable {
        struct Slot: Sendable {
            let seq: UInt64
            let event: BrokerEvent
        }

        struct MetricPair: Sendable {
            let first: Double?
            let second: Double?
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
        private var lastValueRead: [CoalesceKey: MetricPair] = [:]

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
            case .accountPnLUpdated(let accountId, _):
                return .accountPnL(accountId: accountId)
            case .positionPnLUpdated(let accountId, let positionId, _, _, _, _):
                return .positionPnL(accountId: accountId, positionId: positionId)
            default:
                return nil
            }
        }

        /// Merges optional fields from an older waiting event into a newer event of the same key so partial PnL ticks never drop fields.
        private static func mergingOptionalFields(older: BrokerEvent?, into newer: BrokerEvent) -> BrokerEvent {
            if case .quoteUpdated(_, let newQuote) = newer {
                guard newQuote.awaitsPrices else { return newer }
                if case .quoteUpdated(let contractId, let oldQuote)? = older, newQuote.leavesPrice(of: oldQuote) {
                    return .quoteUpdated(contractId: contractId, quote: oldQuote)
                }
                return newer
            }
            switch (older, newer) {
            case (.accountPnLUpdated(_, let oldPnL)?, .accountPnLUpdated(let accountId, let newPnL)):
                let merged = LiveAccountPnLUpdate(
                    dayPnL: newPnL.dayPnL ?? oldPnL.dayPnL,
                    unrealizedPnL: newPnL.unrealizedPnL ?? oldPnL.unrealizedPnL,
                    realizedPnL: newPnL.realizedPnL ?? oldPnL.realizedPnL
                )
                return .accountPnLUpdated(accountId: accountId, pnl: merged)
            case (.positionPnLUpdated(_, _, let oldPrice, let oldDay, let oldUnreal, let oldReal)?,
                  .positionPnLUpdated(let accountId, let positionId, let newPrice, let newDay, let newUnreal, let newReal)):
                return .positionPnLUpdated(
                    accountId: accountId,
                    positionId: positionId,
                    marketPrice: newPrice ?? oldPrice,
                    dayPnL: newDay ?? oldDay,
                    unrealizedPnL: newUnreal ?? oldUnreal,
                    realizedPnL: newReal ?? oldReal
                )
            default:
                return newer
            }
        }

        /// What alerts measure on an event that is merged. A book has none; position PnL alerts watch both day and unrealized P&L.
        private static func values(of event: BrokerEvent?) -> MetricPair {
            switch event {
            case .quoteUpdated(let contractId, let quote):
                MetricPair(first: Contract.isOptionId(contractId) ? quote.midpoint ?? quote.last : quote.last ?? quote.midpoint, second: nil)
            case .optionGreeksUpdated(_, let greeks):
                MetricPair(first: greeks.delta, second: nil)
            case .accountPnLUpdated(_, let pnl):
                MetricPair(first: pnl.dayPnL, second: nil)
            case .positionPnLUpdated(_, _, _, let dayPnL, let unrealizedPnL, _):
                MetricPair(first: dayPnL, second: unrealizedPnL)
            default:
                MetricPair(first: nil, second: nil)
            }
        }

        private static func value(of event: BrokerEvent?) -> Double? {
            let pair = values(of: event)
            return pair.first ?? pair.second
        }

        private static func metricTurned(before: Double?, here: Double?, after: Double?) -> Bool {
            guard let here, let after else { return false }
            guard let before else { return here != after }
            return (here - before) * (after - here) < 0
        }

        /// Whether the course turned at the waiting event `idx`, seen from the one before it and from `next`.
        private func isTurn(at idx: Int, of key: CoalesceKey, before next: BrokerEvent) -> Bool {
            guard keepsTurns else { return false }
            let here = Self.values(of: slots[idx]?.event)
            let after = Self.values(of: next)
            let beforeSlot = turnsByKey[key]?.last.flatMap { Self.values(of: slots[$0]?.event) }
            let before = beforeSlot ?? lastValueRead[key]
            return Self.metricTurned(before: before?.first, here: here.first, after: after.first)
                || Self.metricTurned(before: before?.second, here: here.second, after: after.second)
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

        mutating func deliver(_ event: BrokerEvent) -> (CheckedContinuation<BrokerEvent?, Never>, BrokerEvent?)? {
            guard !isTerminated else { return nil }
            enqueue(event)
            guard let waiter = waitingConsumer, let next = popNext() else { return nil }
            waitingConsumer = nil
            deliveredCount += 1
            return (waiter, next)
        }

        mutating func deliver(_ events: [BrokerEvent]) -> (CheckedContinuation<BrokerEvent?, Never>, BrokerEvent?)? {
            guard !isTerminated else { return nil }
            for event in events {
                enqueue(event)
            }
            guard let waiter = waitingConsumer, let next = popNext() else { return nil }
            waitingConsumer = nil
            deliveredCount += 1
            return (waiter, next)
        }

        mutating func enqueue(_ event: BrokerEvent) {
            guard !isTerminated else { return }
            let key = Self.coalesceKey(for: event)
            var effectiveEvent = event
            if let key,
               let oldIdx = indexByCoalesceKey[key],
               oldIdx >= head,
               oldIdx < slots.count,
               let oldSlot = slots[oldIdx] {
                effectiveEvent = Self.mergingOptionalFields(older: oldSlot.event, into: event)
                if isTurn(at: oldIdx, of: key, before: effectiveEvent) {
                    keepTurn(at: oldIdx, of: key, before: effectiveEvent)
                } else {
                    slots[oldIdx] = nil
                    liveCount -= 1
                }
            }

            nextSeq &+= 1
            let newIdx = slots.count
            slots.append(Slot(seq: nextSeq, event: effectiveEvent))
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
                        if var turns = turnsByKey[key], turns.first == idx {
                            turns.removeFirst()
                            turnsByKey[key] = turns.isEmpty ? nil : turns
                        }
                        let pair = Self.values(of: event)
                        if pair.first != nil || pair.second != nil {
                            if let prev = lastValueRead[key] {
                                lastValueRead[key] = MetricPair(
                                    first: pair.first ?? prev.first,
                                    second: pair.second ?? prev.second
                                )
                            } else {
                                lastValueRead[key] = pair
                            }
                            if lastValueRead.count > BrokerEventHub.maxRememberedValues {
                                pruneRememberedValues()
                            }
                        }
                    }
                }
                lastPoppedSeq = liveCount == 0 ? max(lastPoppedSeq, nextSeq) : max(lastPoppedSeq, slot.seq)
                if liveCount == 0 {
                    slots.removeAll(keepingCapacity: true)
                    head = 0
                    indexByCoalesceKey.removeAll(keepingCapacity: true)
                    turnsByKey.removeAll(keepingCapacity: true)
                } else {
                    maybeCompact()
                }
                return event
            }
            slots.removeAll(keepingCapacity: true)
            head = 0
            liveCount = 0
            indexByCoalesceKey.removeAll(keepingCapacity: true)
            turnsByKey.removeAll(keepingCapacity: true)
            return nil
        }

        private mutating func pruneRememberedValues() {
            let keep = Set(indexByCoalesceKey.keys).union(turnsByKey.keys)
            for key in Array(lastValueRead.keys) where !keep.contains(key) {
                lastValueRead.removeValue(forKey: key)
                if lastValueRead.count <= BrokerEventHub.maxRememberedValues / 2 {
                    break
                }
            }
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

    private struct MarketLineKey: Hashable, Sendable {
        let contractId: String
        let line: MarketLineKind
    }

    private struct LineRefusal: Hashable, Sendable {
        let code: Int
        let message: String
    }

    /// Newest word on every open market-data line of the current connection, replayed atomically to new listeners (`A177`).
    private struct OpenMarketLines: Sendable {
        var quotes: [String: Quote] = [:]
        var greeks: [String: (contract: Contract, greeks: OptionGreeks)] = [:]
        var books: [String: OrderBookSnapshot] = [:]
        var closedLines: Set<MarketLineKey> = []
        var refusals: [MarketLineKey: LineRefusal] = [:]

        var isEmpty: Bool {
            quotes.isEmpty && greeks.isEmpty && books.isEmpty && closedLines.isEmpty && refusals.isEmpty
        }

        var count: Int {
            quotes.count + greeks.count + books.count + closedLines.count + refusals.count
        }

        mutating func clearAll() {
            quotes.removeAll(keepingCapacity: false)
            greeks.removeAll(keepingCapacity: false)
            books.removeAll(keepingCapacity: false)
            closedLines.removeAll(keepingCapacity: false)
            refusals.removeAll(keepingCapacity: false)
        }

        mutating func forget(_ line: MarketLineKind, contractId: String) {
            let key = MarketLineKey(contractId: contractId, line: line)
            closedLines.remove(key)
            refusals.removeValue(forKey: key)
            switch line {
            case .quote:
                quotes.removeValue(forKey: contractId)
                greeks.removeValue(forKey: contractId)
            case .book:
                books.removeValue(forKey: contractId)
            case .trades:
                break
            }
        }

        mutating func forgetGreeks(contractId: String) {
            greeks.removeValue(forKey: contractId)
        }

        mutating func clearRefusal(_ line: MarketLineKind, contractId: String) {
            guard !refusals.isEmpty else { return }
            refusals.removeValue(forKey: MarketLineKey(contractId: contractId, line: line))
        }

        mutating func applyQuote(contractId: String, quote: Quote) {
            if quote.awaitsPrices, quote.leavesPrice(of: quotes[contractId]) {
                return
            }
            quotes[contractId] = quote
        }

        mutating func apply(_ event: BrokerEvent) {
            switch event {
            case .quoteUpdated(let contractId, let quote):
                applyQuote(contractId: contractId, quote: quote)
            case .optionGreeksUpdated(let contract, let value):
                greeks[contract.id] = (contract, value)
            case .depthUpdated(let contractId, let book):
                if book.bids.isEmpty && book.asks.isEmpty && !book.isFullDepthSubscribed && book.limitation == nil && book.note == nil {
                    books.removeValue(forKey: contractId)
                } else {
                    books[contractId] = book
                    if !book.bids.isEmpty || !book.asks.isEmpty {
                        clearRefusal(.book, contractId: contractId)
                    }
                }
            case .marketLineChanged(let contractId, let line, let hasLine):
                let key = MarketLineKey(contractId: contractId, line: line)
                if hasLine {
                    closedLines.remove(key)
                } else {
                    closedLines.insert(key)
                }
            case .marketLineRefused(let contractId, let line, let code, let message):
                let key = MarketLineKey(contractId: contractId, line: line)
                if let message {
                    refusals[key] = LineRefusal(code: code, message: message)
                } else {
                    refusals.removeValue(forKey: key)
                }
            default:
                break
            }
        }

        var initialEvents: [BrokerEvent] {
            guard !isEmpty else { return [] }
            var out: [BrokerEvent] = []
            out.reserveCapacity(count)
            for contractId in quotes.keys.sorted() {
                if let quote = quotes[contractId] {
                    out.append(.quoteUpdated(contractId: contractId, quote: quote))
                }
            }
            for contractId in greeks.keys.sorted() {
                if let entry = greeks[contractId] {
                    out.append(.optionGreeksUpdated(contract: entry.contract, greeks: entry.greeks))
                }
            }
            for contractId in books.keys.sorted() {
                if let book = books[contractId] {
                    out.append(.depthUpdated(contractId: contractId, book: book))
                }
            }
            for key in closedLines.sorted(by: { ($0.contractId, $0.line.rawValue) < ($1.contractId, $1.line.rawValue) }) {
                out.append(.marketLineChanged(contractId: key.contractId, line: key.line, hasLine: false))
            }
            for key in refusals.keys.sorted(by: { ($0.contractId, $0.line.rawValue) < ($1.contractId, $1.line.rawValue) }) {
                if let refusal = refusals[key] {
                    out.append(.marketLineRefused(contractId: key.contractId, line: key.line, code: refusal.code, message: refusal.message))
                }
            }
            return out
        }
    }

    private struct HubState: Sendable {
        var snapshot: BrokerStateSnapshot
        var openLines: OpenMarketLines = OpenMarketLines()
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
            let previousAccount = hubState.snapshot.accountId
            hubState.snapshot = snapshot
            let currentAccount = hubState.snapshot.accountId
            if !snapshot.connection.isConnected
                || (previousAccount != nil && currentAccount != nil && currentAccount != previousAccount) {
                hubState.openLines.clearAll()
            }
        }
    }

    /// Mutates the hub's cached `BrokerStateSnapshot` in place without emitting events to existing subscribers.
    public func modifyState(_ transform: (inout BrokerStateSnapshot) -> Void) {
        state.withLock { hubState in
            let previousAccount = hubState.snapshot.accountId
            transform(&hubState.snapshot)
            let currentAccount = hubState.snapshot.accountId
            if !hubState.snapshot.connection.isConnected
                || (previousAccount != nil && currentAccount != nil && currentAccount != previousAccount) {
                hubState.openLines.clearAll()
            }
        }
    }

    /// Removes remembered market-line state when a line is given up so closed lines are neither replayed nor retained (`A177`).
    public func forgetMarketLine(_ line: MarketLineKind, contractId: String) {
        state.withLock { hubState in
            hubState.openLines.forget(line, contractId: contractId)
        }
    }

    /// Removes remembered option Greeks for a contract whose quote line was reopened without Greeks yet (`A177`).
    public func forgetMarketLineGreeks(contractId: String) {
        state.withLock { hubState in
            hubState.openLines.forgetGreeks(contractId: contractId)
        }
    }

    /// Removes all remembered market-line state (for example on reset or explicit teardown, `A177`).
    public func forgetAllMarketLines() {
        state.withLock { hubState in
            hubState.openLines.clearAll()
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
            if hubState.snapshot.connection.isConnected {
                for initial in hubState.openLines.initialEvents {
                    queue.enqueue(initial)
                }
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

    private static func recordEvent(_ event: BrokerEvent, into hubState: inout HubState) {
        switch event {
        case .quoteUpdated(let contractId, let quote):
            if hubState.snapshot.connection.isConnected {
                hubState.openLines.applyQuote(contractId: contractId, quote: quote)
            }
        case .optionGreeksUpdated:
            hubState.snapshot.apply(event)
            if hubState.snapshot.connection.isConnected {
                hubState.openLines.apply(event)
            }
        case .depthUpdated, .marketLineChanged, .marketLineRefused:
            if hubState.snapshot.connection.isConnected {
                hubState.openLines.apply(event)
            }
        case .tradePrint(let contractId, _):
            if hubState.snapshot.connection.isConnected {
                hubState.openLines.clearRefusal(.trades, contractId: contractId)
            }
        default:
            let previousAccount = hubState.snapshot.accountId
            hubState.snapshot.apply(event)
            let currentAccount = hubState.snapshot.accountId
            if !hubState.snapshot.connection.isConnected
                || (previousAccount != nil && currentAccount != nil && currentAccount != previousAccount) {
                if !hubState.openLines.isEmpty { hubState.openLines.clearAll() }
            }
        }
    }

    /// Publishes a single `BrokerEvent`, folding it into the cached state snapshot and delivering/coalescing to all subscribers.
    public func publish(_ event: BrokerEvent) {
        log.event(event, now: clock.now)

        let resumptions: (first: (CheckedContinuation<BrokerEvent?, Never>, BrokerEvent?)?, extra: [(CheckedContinuation<BrokerEvent?, Never>, BrokerEvent?)]) = state.withLock { hubState in
            guard !hubState.isHubFinished else { return (nil, []) }
            Self.recordEvent(event, into: &hubState)
            guard !hubState.subscribers.isEmpty else { return (nil, []) }

            var first: (CheckedContinuation<BrokerEvent?, Never>, BrokerEvent?)? = nil
            var extra: [(CheckedContinuation<BrokerEvent?, Never>, BrokerEvent?)] = []
            for idx in hubState.subscribers.indices {
                if let resumption = hubState.subscribers.values[idx].deliver(event) {
                    if first == nil {
                        first = resumption
                    } else {
                        extra.append(resumption)
                    }
                }
            }
            return (first, extra)
        }

        if let (continuation, next) = resumptions.first {
            continuation.resume(returning: next)
        }
        for (continuation, next) in resumptions.extra {
            continuation.resume(returning: next)
        }
    }

    /// Publishes an ordered batch of `BrokerEvent`s atomically under one lock acquisition.
    public func publish(_ events: [BrokerEvent]) {
        guard !events.isEmpty else { return }
        if events.count == 1 {
            publish(events[0])
            return
        }
        // Here every event still stands by itself: behind this place quotes that nobody has read yet are put together.
        for event in events { log.event(event, now: clock.now) }

        let resumptions: [(CheckedContinuation<BrokerEvent?, Never>, BrokerEvent?)] = state.withLock { hubState in
            guard !hubState.isHubFinished else { return [] }
            for event in events {
                Self.recordEvent(event, into: &hubState)
            }
            guard !hubState.subscribers.isEmpty else { return [] }

            var ready: [(CheckedContinuation<BrokerEvent?, Never>, BrokerEvent?)] = []
            for idx in hubState.subscribers.indices {
                if let resumption = hubState.subscribers.values[idx].deliver(events) {
                    ready.append(resumption)
                }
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

    /// Number of remembered open market-line entries across quotes, Greeks, books, closed flags, and refusals (`A177`).
    internal var rememberedMarketLineCount: Int {
        state.withLock { $0.openLines.count }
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
