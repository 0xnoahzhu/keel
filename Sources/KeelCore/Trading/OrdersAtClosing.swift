import Foundation
import KeelDomain
import KeelStorage

// Which orders a closing order meets, what it waits for, and what a changed position does to an open review (A105).

extension OrderReviewViewModel {
    /// The orders of Keel that go when all of `contract` is closed: single ones on it, and strategies with a leg of it. The review cancels
    /// them and the preview of the position names them.
    public static func ordersCancelled(byClosing contract: Contract, among workingOrders: [Order], clientId: Int) -> [Order] {
        workingOrders.filter { $0.works(on: contract) && $0.isPlacedByKeel(clientId: clientId) }
    }

    /// The orders of other programs on `contract`: Keel cannot cancel them, and they stay.
    public static func ordersStaying(afterClosing contract: Contract, among workingOrders: [Order], clientId: Int) -> [Order] {
        workingOrders.filter { $0.works(on: contract) && !$0.isPlacedByKeel(clientId: clientId) }
    }

    /// The legs of a strategy as they are traded: `Sell 5 NVDA Dec 11 200 C, Buy 5 NVDA Dec 11 210 C`.
    static func legNames(of order: Order, phrases: TradingPhrases) -> String {
        order.comboLegs.map { leg in
            let name = leg.contract.map(phrases.contractLabel) ?? phrases.localizer.string("close.leg.unnamed")
            let size = KeelFormat.quantity(Decimal(leg.ratio) * order.remainingQuantity)
            return phrases.localizer.format(leg.side == .buy ? "ticket.title.buy" : "ticket.title.sell", "\(size) \(name)")
        }.joined(separator: phrases.localizer.language == .simplifiedChinese ? "\u{FF0C}" : ", ")
    }

    // MARK: - What a Closing Order Waits For

    /// An order that was to be cancelled is not in the list any more. Cancelled as it stood, it is out of the way. One that has filled has
    /// changed the position, which follows moments later; until it has, the size of the closing order is wrong (JN3-C-X1).
    func problemOfGoneOrders(_ named: [Order], workingOrders: [Order]?, finishedOrders: [CompletedOrder]?) -> String? {
        guard kind == .close, let workingOrders, let finishedOrders else { return nil }
        let phrases = environment.phrases
        for order in named where !workingOrders.contains(where: { $0.id == order.id && $0.status.isWorking && $0.remainingQuantity > 0 }) {
            let name = Self.name(of: order, phrases: phrases)
            guard let end = finishedOrders.first(where: { $0.order.id == order.id }) else {
                return environment.localizer.format("close.waits.end", name)
            }
            if end.outcome == .filled || end.order.filledQuantity > order.filledQuantity {
                return environment.localizer.format("close.waits.position", name)
            }
        }
        return nil
    }

    // MARK: - The Limit

    private static let typesWithLimit: Set<String> = ["LMT", "LOC", "STP LMT", "LIT"]

    /// A limit order without a limit: nothing is previewed and nothing sent before there is one (JN3-S1).
    var isWithoutLimit: Bool {
        guard kind == .place || kind == .close, let draft = ticket?.draft, !draft.isCombo else { return false }
        return Self.typesWithLimit.contains(draft.orderType) && (draft.limitPrice ?? 0) <= 0
    }

    var limitProblem: String? {
        guard isWithoutLimit else { return nil }
        guard kind == .close, let side = ticket?.draft.side else { return environment.localizer.string("close.noLimit") }
        // IBKR has said that no price will come (A114).
        if let reason = environment.reasonForNoPrice {
            return environment.localizer.format("notKnown.close.noPrices", environment.phrases.contractLabel(environment.contract), reason)
        }
        return environment.localizer.string(side == .sell ? "close.noLimitBid" : "close.noLimitAsk")
    }

    /// The limit that Keel proposes for a closing order: the market's side. Where nobody buys, the bid is 0.00 and no limit: then the lower
    /// of the last price and the ask, where the order waits for a buyer. Never the smallest price step: at an opening it would sell at any price.
    static func proposedLimit(for draft: OrderDraft, in environment: OrderTicketEnvironment) -> Double? {
        if case .nobody(let price) = ClosingPrice(side: draft.side, in: environment) {
            return price.map { OrderPriceGrid.snap($0, contract: draft.contract, rule: environment.priceIncrementRule) }.flatMap { $0 > 0 ? $0 : nil }
        }
        return OrderDraft.defaultLimitPrice(
            side: draft.side, quote: environment.quote, contract: draft.contract, rule: environment.priceIncrementRule
        )
    }
}

extension ComboReviewSubject {
    /// The same order beside other positions and orders: its legs with what covers them, and what it can lose. `nil` without the builder,
    /// and while neither has changed: prices move at every tick and change nothing here.
    func beside(positions: [Position], workingOrders: [Order]) -> ComboReviewSubject? {
        guard let builder, let price = draft.limitPrice else { return nil }
        var market = builder.environment
        guard Self.cover(positions, workingOrders, of: market.underlying) != Self.cover(market.positions, market.workingOrders, of: market.underlying)
        else { return nil }
        market.positions = positions
        market.workingOrders = workingOrders
        var renewed = builder
        renewed.receive(market, expiryId: builder.expiryId)
        guard let subject = renewed.subject(at: price) else { return nil }
        var result = ComboReviewSubject(
            draft: draft, legs: subject.legs, summary: subject.summary, marketPrice: marketPrice, isMarketOnOtherSide: isMarketOnOtherSide
        )
        result.builder = renewed
        return result
    }

    /// What can cover a leg: how much is held of each contract, and what the working orders still take of it.
    private static func cover(_ positions: [Position], _ workingOrders: [Order], of underlying: Contract) -> [String: Decimal] {
        var cover: [String: Decimal] = [:]
        for position in positions where position.contract.symbol == underlying.symbol { cover[position.contract.id, default: 0] += position.quantity }
        for order in workingOrders where order.contract.symbol == underlying.symbol && order.status.isWorking {
            cover["order \(order.id)"] = order.remainingQuantity
        }
        return cover
    }
}

// MARK: - A Stop Whose End Came Too Late

/// An order whose cancel had left for a closing order when Keel stopped waiting: the closing order was not sent (JN3-C3). Also a stop whose
/// cancel somebody asked for, and of which Keel has said that it still works (A216), and one that was cancelled without Keel (A220).
struct StopOfAFailedClose: Sendable {
    let order: Order
    /// `false`: the cancel was a wish of its own, and there is no closing order to speak of.
    var isOfClosing = true
    /// Keel has said that it still works. Whoever has read that counts on it.
    var wasSaidToWork = false
    /// Somebody at TWS has cancelled it, or IBKR: nobody has asked Keel for it, and nobody here has read that it goes.
    var isFromElsewhere = false
    /// Whether partial stop coverage counts as uncovered (`stopsCoverPart`, A220). `false` for A105/A106/A216 closing orders.
    var checksFullCoverage = false
    /// Working protective stop ids on the same contract and side that were already open before this stop ended (detects cancel-and-replace).
    var stopsAlreadyWorking: Set<String> = []
    /// It has ended, and it is not clear yet what that means: the positions or the orders are not known, or the position may just be going.
    var end: (completed: CompletedOrder, entryId: String, since: Date)?
    /// Since when it is in none of the lists.
    var missingSince: Date?

    var isStop: Bool { order.isProtectiveStopOrder }

    /// When a target fills, IBKR cancels the stop beside it, and can say so before it says that the position is gone.
    static let secondsForThePosition = 2.0
    /// How long `WatchedStops` waits for finished orders (`reqCompletedOrders`) before judging stops missing from the
    /// open list without guessing why they ended (`A240`).
    static let secondsWithoutFinishedOrders = 10.0
}

extension KeelStore {
    /// How long `Close…` waits for the first price. The review takes one that comes later.
    static let longestWaitForPrice: Duration = .seconds(1)

    /// Waits until IBKR has sent the price that a closing order goes to.
    func waitForClosingPrice(of position: Position) async {
        let side: OrderSide = position.quantity > 0 ? .sell : .buy
        func isMissing() -> Bool {
            guard let environment = reviewEnvironment(for: position.contract) else { return false }
            // An ask alone is no market yet: the bid can come a moment after it.
            return ClosingPrice(side: side, in: environment) == .missing || (side == .sell ? environment.quote?.bid : environment.quote?.ask) == nil
        }
        guard connectionState.isConnected, isMissing() else { return }
        for _ in 0 ..< 10 {
            guard (try? await clock.sleep(for: Self.longestWaitForPrice / 10)) != nil else { return }
            await flushBrokerEvents()
            if !isMissing() { return }
        }
    }

    /// A closing order was not sent because IBKR has not confirmed the cancel of an order it takes the place of. The cancel has left: it is
    /// followed like any other, and its end is told as what it is, a position without its stop.
    func followCancels(ofFailedClose error: BrokerError, among replaced: [Order], in account: AccountNumber) async {
        guard case .closeStopped(_, nil, let cancelled) = error else { return }
        let gone = Set(cancelled.map(\.id))
        let open = replaced.filter { order in !gone.contains(order.id) }
        guard account == shownAccount else {
            // Nobody follows the orders of that account any more: it hears that they are open.
            for order in open {
                await tellOfLostAnswer(
                    OrderTicketViewModel.draft(for: order), in: account, detail: "cancel.fact.accountChanged", quantity: order.totalQuantity, cancelled: []
                )
            }
            return
        }
        for order in open { trading.stopsOfFailedClose[order.id] = StopOfAFailedClose(order: order) }
        let replacedIds = Set(replaced.map(\.id))
        trading.goneOfFailedClose.removeAll { gone in replaced.contains { $0.contract.holdingKey == gone.contract.holdingKey } }
        trading.goneOfFailedClose += cancelled.filter { replacedIds.contains($0.id) }
        let left = open.filter { order in !liveCompletedOrders.contains { $0.order.id == order.id && $0.outcome == .filled } }
        guard !left.isEmpty else { return }
        followCancel(of: left)
    }

    /// Working protective stop ids currently on `(contract, side)` (excluding `ids` and child-held stops).
    func workingStopIds(for contract: Contract, side: OrderSide, besides ids: [String] = [], among orders: [Order]? = nil) -> Set<String> {
        Set((orders ?? liveOpenOrders).filter {
            !ids.contains($0.id) && $0.isProtectiveStopOrder && !OrderWaitingReason.hasChildHold($0.whyHeld)
                && $0.remaining(side, of: contract) > 0
        }.map(\.id))
    }

    private static func matchesStop(_ a: Order, _ b: Order) -> Bool {
        if let p = a.permId, let q = b.permId { return p == q }
        return a.id == b.id
    }

    /// Total quantity of `order` already covered by known executions (deduplicated by `fillId`, matched by `permId` first,
    /// else `(orderId, clientId, holdingKey)`; for multi-leg combos counts whole combo units via leg ratios, `A240`).
    func filledQuantityInExecutions(for order: Order) -> Decimal {
        var seen: Set<String> = []
        var matched: [OrderExecution] = []
        for execution in liveExecutions {
            guard seen.insert(execution.fillId).inserted else { continue }
            let isMatch: Bool
            if let p = execution.permId, p != 0, let q = order.permId, q != 0 {
                isMatch = p == q
            } else {
                isMatch = execution.orderId != 0 && execution.orderId == order.orderId
                    && execution.clientId == order.clientId
                    && (order.isCombo || execution.contract.holdingKey == order.contract.holdingKey)
            }
            if isMatch { matched.append(execution) }
        }
        if order.isCombo {
            guard !order.comboLegs.isEmpty else { return 0 }
            var counts: [Decimal] = []
            for leg in order.comboLegs where leg.ratio > 0 {
                let legQty = matched.filter { exec in
                    leg.contract.map { $0.id == exec.contract.id } ?? (exec.contract.conId == leg.conId)
                }.reduce(Decimal.zero) { $0 + $1.quantity }
                counts.append(Decimal(NSDecimalNumber(decimal: legQty / Decimal(leg.ratio)).intValue))
            }
            return counts.min() ?? 0
        }
        return matched.reduce(Decimal.zero) { $0 + $1.quantity }
    }

    /// A stop that worked was cancelled, and not by Keel: at TWS, by another program or by IBKR (A220). Its position may have none now
    /// or only a part covered, which is told like the end of a stop that Keel had said to work.
    func followIfCancelledElsewhere(_ ended: CompletedOrder, stopsBefore: Set<String>? = nil) {
        let order = ended.order
        guard ended.outcome == .cancelled, order.isProtectiveStopOrder,
              !trading.stopsOfFailedClose.values.contains(where: { Self.matchesStop($0.order, order) }),
              !isCancelledByKeel(order), !wentWithAnother(ended) else { return }
        // A stop whose fills cover its whole size filled, and is no missing stop (`A240`).
        let filled = max(order.filledQuantity, filledQuantityInExecutions(for: order))
        if order.totalQuantity > 0, filled >= order.totalQuantity { return }
        // A DAY/GTD stop whose own time ran out overnight (e.g. Mac slept over the close and neither list names it) is no alarm (5a).
        if (ended.isEndedUnseen || ended.statusText == "Cancelled" || ended.statusText.isEmpty), hasStopRunOut(order) { return }
        let existing = stopsBefore ?? workingStopIds(for: order.contract, side: order.side, besides: [order.id])
        trading.stopsOfFailedClose[order.id] = StopOfAFailedClose(
            order: order, isOfClosing: false, wasSaidToWork: true, isFromElsewhere: true, checksFullCoverage: true,
            stopsAlreadyWorking: existing
        )
    }

    /// Whether Keel has sent the cancel itself, in this run or, for a closing order that still works, in an earlier one.
    private func isCancelledByKeel(_ order: Order) -> Bool {
        trading.cancelsSent.contains(order.id) || trading.replacedOrders.values.joined().contains { replaced in
            if let permId = replaced.permId, let own = order.permId { return permId == own }
            return replaced.id == order.id
        }
    }

    /// Whether IBKR cancelled this stop because another order ended: its entry, which has a word of its own (`followPartsOfAnotherSize`), or
    /// the target beside it, which filled. A stop whose entry has not filled protected nothing yet.
    func wentWithAnother(_ ended: CompletedOrder) -> Bool {
        wentWithAnotherOrder(ended.order, completedAt: ended.completedAt)
    }

    /// Same check usable when finished orders have not arrived yet (`A240`).
    func wentWithAnotherOrder(_ order: Order, completedAt: Date? = nil) -> Bool {
        if let group = order.ocaGroup, !group.isEmpty,
           liveCompletedOrders.contains(where: { $0.order.id != order.id && $0.outcome == .filled && $0.order.ocaGroup == group }) { return true }
        // A filled sibling sharing the same parent entry (bracket target even without an OCA group name).
        if liveCompletedOrders.contains(where: { other in
            guard other.order.id != order.id, other.outcome == .filled,
                  other.order.contract.holdingKey == order.contract.holdingKey, other.order.side == order.side else { return false }
            if let p = order.parentPermId, let q = other.order.parentPermId { return p == q }
            if let p = order.parentId, p != 0, other.order.parentId == p, other.order.clientId == order.clientId { return true }
            return false
        }) { return true }
        if let entry = liveOpenOrders.first(where: { $0.status.isWorking && Self.isPart(order, of: $0) }) { return entry.filledQuantity == 0 }
        guard let entry = liveCompletedOrders.first(where: { Self.isPart(order, of: $0.order) }) else { return false }
        guard entry.order.filledQuantity > 0 else { return true }
        // Its parts were looked at already, and the stop worked on.
        guard entry.outcome != .filled, !trading.judgedEntries.contains(entry.order.id), let its = completedAt, let the = entry.completedAt else { return false }
        return abs(its.timeIntervalSince(the)) <= Self.secondsWithTheEntry
    }

    /// Tells the end of such an order as what it is: the closing order was not sent, and the position has no stop (or stops cover a part).
    /// `false` for every other one.
    func tellEndAfterFailedClose(_ ended: CompletedOrder, id: String) async -> Bool {
        let trackedKey = trading.stopsOfFailedClose[ended.id] != nil
            ? ended.id
            : trading.stopsOfFailedClose.first { Self.matchesStop($0.value.order, ended.order) }?.key
        guard let trackedKey, let stop = trading.stopsOfFailedClose[trackedKey] else { return false }
        let order = ended.order
        if stop.isStop, stop.end == nil {
            let needsWait: Bool
            if stop.checksFullCoverage {
                let coverage = stopCoverage(of: order.contract, exit: order.side, besides: [order.id])
                needsWait = coverage == nil || (coverage != .covered && stop.wasSaidToWork)
            } else {
                let isWithout = isHeldWithoutStop(order.contract, exit: order.side, besides: [order.id])
                needsWait = isWithout == nil || (isWithout == true && stop.wasSaidToWork)
            }
            // After an outage the lists come one after the other. `followStopsThatMayGo` tells it when it is clear.
            if needsWait {
                trading.stopsOfFailedClose[trackedKey]?.end = (ended, id, clock.now)
                lookAgainAtStops()
                return true
            }
        }
        trading.stopsOfFailedClose[trackedKey] = nil
        // One that worked on until its own time was over did what it was to do (including DAY/GTD after sleep, 5a).
        let hasRunOut = stop.wasSaidToWork && (
            ended.outcome == .expired
                || (ended.outcome == .cancelled && (ended.isEndedUnseen || ended.statusText == "Cancelled" || ended.statusText.isEmpty) && hasStopRunOut(order))
        )
        let isReplaced = stop.isFromElsewhere
            && !workingStopIds(for: order.contract, side: order.side, besides: [order.id]).subtracting(stop.stopsAlreadyWorking).isEmpty
        let isAsExpected = stop.isFromElsewhere && (isCancelledByKeel(order) || wentWithAnother(ended) || isReplaced)
        let coverage: StopCoverageState?
        if stop.isStop && !hasRunOut && !isAsExpected {
            if stop.checksFullCoverage {
                coverage = stopCoverage(of: order.contract, exit: order.side, besides: [order.id])
            } else {
                coverage = isLeftWithoutStop([order]) ? .none(position: 0) : .covered
            }
        } else {
            coverage = .covered
        }
        let isUnprotected = coverage != nil && coverage != .covered
        // It worked on, and its end takes nothing away: an end like any other, unless the sheet still waits for it.
        if stop.wasSaidToWork, !isUnprotected, !(stop.isOfClosing && trading.review?.review.waitsForEnd(of: order.id) == true) { return false }
        if isUnprotected, let coverage {
            let isKnownCancelled = !ended.isEndedUnseen
            let tellsElsewhere = stop.isFromElsewhere && isKnownCancelled
            await deliverStopWarning(
                order: order,
                coverage: coverage,
                id: id,
                isOfClosing: stop.isOfClosing,
                isFromElsewhere: tellsElsewhere,
                isKnownCancelled: isKnownCancelled,
                isUnseenAfterOutage: ended.isEndedUnseen && !stop.isFromElsewhere,
                brokerWords: tellsElsewhere ? Self.reasonOfEnd(ended) : nil
            )
            return true
        }
        let english = Localizer.english
        let detail = [
            stop.isOfClosing ? english.string("close.fact.notSentThen") : nil,
            ended.isEndedUnseen ? english.string("became.fact.unseen") : nil
        ].compactMap(\.self).joined(separator: " ")
        let phrases = TradingPhrases(localizer: .english, now: clock.now)
        var notice = OrderNotice(
            ended.isEndedUnseen ? .endedUnseen : ended.outcome == .expired ? .expired : .cancelled,
            OrderTicketViewModel.draft(for: order), quote: quote(for: order.contract),
            detail: detail, orderQuantity: order.totalQuantity
        )
        notice.take(OrderTally(total: order.totalQuantity, filled: max(order.filledQuantity, filledQuantityInExecutions(for: order))))
        await deliverCategoryNotification(
            preferenceKind: .reject,
            soundCue: .reject,
            owner: .account(order.accountId),
            item: NotificationItem(
                id: id,
                timestamp: clock.now,
                kind: .order,
                symbol: order.contract.symbol,
                title: phrases.title(of: notice),
                body: phrases.body(of: notice, at: clock.now),
                destination: "orders",
                actionLabel: "Show in Orders",
                facts: Self.orderIdFacts(order),
                needsAction: true,
                isUnread: true,
                order: notice
            ),
            orderId: order.id
        )
        await sayLateEnd(of: order, isOfClosing: stop.isOfClosing, coverage: .covered, isKnownCancelled: !ended.isEndedUnseen)
        return true
    }

    /// Delivers the red warning notice (`leftWithoutStop` or `stopsCoverPart`) at the bell and on the page behind it (A109, A216, A220).
    func deliverStopWarning(
        order: Order,
        coverage: StopCoverageState,
        id: String,
        isOfClosing: Bool,
        isFromElsewhere: Bool,
        isKnownCancelled: Bool,
        isUnseenAfterOutage: Bool,
        brokerWords: String?
    ) async {
        let english = Localizer.english
        let isPartial: Bool
        if case .partial = coverage { isPartial = true } else { isPartial = false }
        let detail = [
            isOfClosing ? english.string("close.fact.notSentThen") : nil,
            isFromElsewhere ? english.string("close.fact.elsewhere") : nil,
            isUnseenAfterOutage ? english.string("became.fact.unseen") : nil,
            isPartial ? nil : english.string("close.fact.noStopNow")
        ].compactMap(\.self).joined(separator: " ")
        let phrases = TradingPhrases(localizer: .english, now: clock.now)
        var notice = OrderNotice(
            isPartial ? .stopsCoverPart : .leftWithoutStop, OrderTicketViewModel.draft(for: order), quote: quote(for: order.contract),
            detail: detail, orderQuantity: order.totalQuantity, brokerWords: brokerWords
        )
        if case .partial(let covered, let position) = coverage {
            notice.stopsCover = covered
            notice.positionSize = position
        }
        notice.take(OrderTally(total: order.totalQuantity, filled: max(order.filledQuantity, filledQuantityInExecutions(for: order))))
        await deliverCategoryNotification(
            preferenceKind: .reject,
            soundCue: .reject,
            owner: .account(order.accountId),
            item: NotificationItem(
                id: id,
                timestamp: clock.now,
                kind: .order,
                symbol: order.contract.symbol,
                title: phrases.title(of: notice),
                body: phrases.body(of: notice, at: clock.now),
                destination: "orders",
                actionLabel: "Show in Orders",
                facts: Self.orderIdFacts(order),
                needsAction: true,
                isUnread: true,
                order: notice
            ),
            orderId: order.id
        )
        await sayLateEnd(of: order, isOfClosing: isOfClosing, coverage: coverage, isKnownCancelled: isKnownCancelled)
        await endEarlierCoverage(than: id, of: order)
    }

    /// What IBKR said about the end of an order, when it is more than that it was cancelled.
    static func reasonOfEnd(_ ended: CompletedOrder) -> String? {
        guard !ended.isEndedUnseen else { return nil }
        let words = ended.statusText
        return ["", "Cancelled", "Cancelled by Trader", "Expired"].contains(words) ? nil : words
    }

    /// Called after every message. A stop that a closing order was to take the place of is followed until it is clear what became of it,
    /// however often it was said to work on: IBKR can confirm a cancel at any time (A216). Its record goes when the position is gone, when
    /// the stop has filled, when its end is told, and in `confirm` when the next closing order leaves.
    func followStopsThatMayGo() async {
        guard !trading.stopsOfFailedClose.isEmpty else { return }
        defer { lookAgainAtStops() }
        guard connectionState.isConnected, areOrdersKnown, arePositionsKnown else {
            // The lists of the next connection come one after the other: the wait for a missing one begins anew.
            for id in trading.stopsOfFailedClose.keys { trading.stopsOfFailedClose[id]?.missingSince = nil }
            return
        }
        for id in trading.stopsOfFailedClose.keys.sorted() {
            guard let stop = trading.stopsOfFailedClose[id], stop.isStop else { continue }
            if let end = stop.end {
                let currentCompleted = liveCompletedOrders.first(where: { Self.matchesStop(stop.order, $0.order) }) ?? end.completed
                if currentCompleted.outcome == .filled || currentCompleted.outcome == .rejected {
                    trading.stopsOfFailedClose[id] = nil
                    continue
                }
                guard !stop.wasSaidToWork || clock.now.timeIntervalSince(end.since) >= StopOfAFailedClose.secondsForThePosition else { continue }
                if await !tellEndAfterFailedClose(currentCompleted, id: end.entryId) {
                    let news: OrderNotice.News = currentCompleted.isEndedUnseen
                        ? .endedUnseen
                        : currentCompleted.outcome == .expired ? .expired : .cancelled
                    let detail = currentCompleted.isEndedUnseen
                        ? Localizer.english.string("became.fact.unseen")
                        : (stop.isFromElsewhere ? Self.reasonOfEnd(currentCompleted).map(TradingPhrases.withStop) : nil) ?? ""
                    await tellEnd(currentCompleted.order, as: news, id: end.entryId, detail: detail, replaced: [])
                }
                continue
            }
            if liveOpenOrders.contains(where: { Self.matchesStop(stop.order, $0) && $0.status.isWorking }) {
                trading.stopsOfFailedClose[id]?.missingSince = nil
                if stop.wasSaidToWork, !isHeld(stop.order.contract, exit: stop.order.side) { trading.stopsOfFailedClose[id] = nil }
            } else if let ended = liveCompletedOrders.first(where: { Self.matchesStop(stop.order, $0.order) }) {
                switch ended.outcome {
                case .cancelled, .expired:
                    await notifyEndOfOrder(id: ended.order.id)
                    if trading.stopsOfFailedClose[id]?.end == nil { trading.stopsOfFailedClose[id] = nil }
                // Both have a message of their own.
                case .filled, .rejected: trading.stopsOfFailedClose[id] = nil
                }
            } else if let since = stop.missingSince {
                guard clock.now.timeIntervalSince(since) >= OrderAnswers.patience else { continue }
                let filled = max(stop.order.filledQuantity, filledQuantityInExecutions(for: stop.order))
                if stop.order.totalQuantity > 0, filled >= stop.order.totalQuantity {
                    trading.stopsOfFailedClose[id] = nil
                    continue
                }
                let unseen = CompletedOrder(order: stop.order, completedAt: clock.now, outcome: .cancelled, statusText: CompletedOrder.endedUnseenText)
                let needsNotice = stop.checksFullCoverage
                    ? stopCoverage(of: stop.order.contract, exit: stop.order.side, besides: [stop.order.id]).map { $0 != .covered } == true
                    : isLeftWithoutStop([stop.order])
                if needsNotice {
                    trading.stopsOfFailedClose[id]?.end = (unseen, "ord-end-\(id)-unseen", since)
                    _ = await tellEndAfterFailedClose(unseen, id: "ord-end-\(id)-unseen")
                }
                trading.stopsOfFailedClose[id] = nil
            } else {
                trading.stopsOfFailedClose[id]?.missingSince = clock.now
            }
        }
    }

    /// Another try to close did not leave, for a reason that has nothing to do with its cancels (A216). One that ended meanwhile was told as
    /// an end like any other, for the closing order was on its way then: what it means for the position is told now.
    func followAgain(_ stops: [String: StopOfAFailedClose]) async {
        for (id, stop) in stops.sorted(by: { $0.key < $1.key }) where trading.stopsOfFailedClose[id] == nil {
            trading.stopsOfFailedClose[id] = stop
            guard stop.isStop, let ended = liveCompletedOrders.first(where: { $0.order.id == id }), ended.outcome == .cancelled else { continue }
            trading.stopsOfFailedClose[id]?.end = (ended, "ord-end-\(id)-again", clock.now)
        }
        await followStopsThatMayGo()
    }

    /// In how many seconds to look again, one at most, for another stop can be due sooner; `nil` when nothing is open. What is overdue waits
    /// for the positions, the lists, or a clock that is a few milliseconds behind the one that sleeps.
    private var secondsToNextLookAtStops: Double? {
        trading.stopsOfFailedClose.values.compactMap { stop -> Double? in
            guard let since = stop.end?.since ?? stop.missingSince else { return nil }
            let patience = stop.end == nil ? OrderAnswers.patience : stop.wasSaidToWork ? StopOfAFailedClose.secondsForThePosition : 0
            let left = patience - clock.now.timeIntervalSince(since)
            return left > 0 ? min(1, max(0.02, left)) : 1
        }.min()
    }

    /// On a quiet account nothing else need happen meanwhile: looks until it is clear what became of every stop. The finished orders can come
    /// some moments after the open ones: they are read once more.
    private func lookAgainAtStops() {
        guard trading.stopWatch == nil, connectionState.isConnected, secondsToNextLookAtStops != nil else { return }
        let clock = clock, account = shownAccount
        trading.stopWatch = Task { @MainActor [weak self] in
            while let seconds = self?.secondsToNextLookAtStops {
                guard (try? await clock.sleep(for: .seconds(seconds))) != nil, !Task.isCancelled else { return }
                // The next connection looks for itself.
                guard let self, let account, account == shownAccount, connectionState.accountId == account else { break }
                let isMissing = trading.stopsOfFailedClose.values.contains { stop in
                    stop.missingSince.map { clock.now.timeIntervalSince($0) >= OrderAnswers.patience } == true
                }
                if isMissing { _ = await readOrders(of: account) }
                await followStopsThatMayGo()
                await forgetSettledClosings()
                await syncWatchedStops()
                bumpVersion()
            }
            guard !Task.isCancelled else { return }
            self?.trading.stopWatch = nil
        }
    }

    /// Whether the account holds what an order on this side would close.
    func isHeld(_ contract: Contract, exit side: OrderSide) -> Bool {
        livePositions.contains { $0.contract.holdingKey == contract.holdingKey && (side == .sell ? $0.quantity > 0 : $0.quantity < 0) }
    }

    /// Whether a position is left that has no stop at work: `order` ended, and what else had to go for the same closing order did before it.
    private func isLeftWithoutStop(_ gone: [Order]) -> Bool {
        gone.filter(\.isProtectiveStopOrder).contains { isHeldWithoutStop($0.contract, exit: $0.side, besides: gone.map(\.id)) == true }
    }

    /// The same where the user looks: in the sheet that is still open, with `Review Again`, and on the page behind it (`PRF-orders-8`).
    /// The orders of one closing order can end one after the other: the words name all of them, so that the end of a limit order does not
    /// take the place of the word that the stop is gone.
    private func sayLateEnd(of order: Order, isOfClosing: Bool, coverage: StopCoverageState, isKnownCancelled: Bool) async {
        guard order.accountId == shownAccount else { return }
        if isOfClosing { trading.goneOfFailedClose.append(order) }
        let gone = isOfClosing ? trading.goneOfFailedClose.filter { $0.contract.holdingKey == order.contract.holdingKey } : [order]
        let phrases = TradingPhrases(localizer: localizer, now: clock.now)
        let label = phrases.contractLabel(order.contract)
        let stateLine: String?
        let isWarning: Bool
        switch coverage {
        case .partial(let covered, let position):
            isWarning = true
            let head = localizer.format(
                "notifications.fact.sample.stopsCoverPart", label, KeelFormat.quantity(covered), KeelFormat.quantity(position)
            )
            stateLine = localizer.format("notifications.order.sentence", head)
        case .none:
            isWarning = true
            stateLine = localizer.format("late.noStop", label)
        case .covered:
            isWarning = isOfClosing ? isLeftWithoutStop(gone) : false
            stateLine = isWarning ? localizer.format("late.noStop", label) : nil
        }
        let text = phrases.together([
            isKnownCancelled ? localizer.format("late.cancelledNow", localizer.list(gone.map { OrderReviewViewModel.name(of: $0, phrases: phrases) })) : nil,
            isOfClosing ? localizer.string("close.fact.notSentThen") : nil,
            stateLine
        ].compactMap(\.self), isFullWidth: localizer.language == .simplifiedChinese)
        let isLast = !liveOpenOrders.contains { trading.stopsOfFailedClose[$0.id] != nil && $0.status.isWorking && $0.works(on: order.contract) }
        if isOfClosing { trading.review?.replacedOrderEnded(order.id, text: text, isLast: isLast) }
        // Behind the sheet: it stands there when the sheet closes, whatever else the page had to say before.
        await undoStack.postNote(in: Self.orderNotes, text: text, kind: isWarning ? .warning : .info, atBell: .already)
        await refreshTradingNotes()
    }
}
