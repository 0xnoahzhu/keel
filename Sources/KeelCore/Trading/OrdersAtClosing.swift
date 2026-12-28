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
/// cancel somebody asked for, and of which Keel has said that it still works (A216).
struct StopOfAFailedClose: Sendable {
    let order: Order
    /// `false`: the cancel was a wish of its own, and there is no closing order to speak of.
    var isOfClosing = true
    /// Keel has said that it still works. Whoever has read that counts on it.
    var wasSaidToWork = false
    /// It has ended, and it is not clear yet what that means: the positions or the orders are not known, or the position may just be going.
    var end: (completed: CompletedOrder, entryId: String, since: Date)?
    /// Since when it is in none of the lists.
    var missingSince: Date?

    var isStop: Bool { order.isProtectiveStopOrder }

    /// When a target fills, IBKR cancels the stop beside it, and can say so before it says that the position is gone.
    static let secondsForThePosition = 2.0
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

    /// Tells the end of such an order as what it is: the closing order was not sent, and the position has no stop. `false` for every other one.
    func tellEndAfterFailedClose(_ ended: CompletedOrder, id: String) async -> Bool {
        guard let stop = trading.stopsOfFailedClose[ended.id] else { return false }
        let order = ended.order
        if stop.isStop, stop.end == nil {
            let isWithout = isHeldWithoutStop(order.contract, exit: order.side, besides: [order.id])
            // After an outage the lists come one after the other. `followStopsThatMayGo` tells it when it is clear.
            if isWithout == nil || (isWithout == true && stop.wasSaidToWork) {
                trading.stopsOfFailedClose[ended.id]?.end = (ended, id, clock.now)
                lookAgainAtStops()
                return true
            }
        }
        trading.stopsOfFailedClose[ended.id] = nil
        // One that worked on until its own time was over did what it was to do.
        let hasRunOut = ended.outcome == .expired && stop.wasSaidToWork
        let isUnprotected = stop.isStop && !hasRunOut && isLeftWithoutStop([order])
        // It worked on, and its end takes nothing away: an end like any other, unless the sheet still waits for it.
        if stop.wasSaidToWork, !isUnprotected, !(stop.isOfClosing && trading.review?.review.waitsForEnd(of: order.id) == true) { return false }
        let english = Localizer.english
        let detail = [
            stop.isOfClosing ? english.string("close.fact.notSentThen") : nil,
            ended.statusText == Self.endedUnseen ? english.string("became.fact.unseen") : nil,
            isUnprotected ? english.string("close.fact.noStopNow") : nil
        ].compactMap(\.self).joined(separator: " ")
        let phrases = TradingPhrases(localizer: .english, now: clock.now)
        let notice = OrderNotice(
            isUnprotected ? .leftWithoutStop : ended.outcome == .expired ? .expired : .cancelled, OrderTicketViewModel.draft(for: order), quote: quote(for: order.contract),
            detail: detail, orderQuantity: order.totalQuantity
        )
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
        await sayLateEnd(of: order, isOfClosing: stop.isOfClosing)
        return true
    }

    /// Stands in for IBKR's words about an order that is in none of its lists any more.
    static let endedUnseen = "keel.ended-unseen"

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
                guard !stop.wasSaidToWork || clock.now.timeIntervalSince(end.since) >= StopOfAFailedClose.secondsForThePosition else { continue }
                if await !tellEndAfterFailedClose(end.completed, id: end.entryId) {
                    await tellEnd(end.completed.order, as: end.completed.outcome == .expired ? .expired : .cancelled, id: end.entryId, detail: "", replaced: [])
                }
                continue
            }
            if liveOpenOrders.contains(where: { $0.id == id && $0.status.isWorking }) {
                trading.stopsOfFailedClose[id]?.missingSince = nil
                if stop.wasSaidToWork, !isHeld(stop.order.contract, exit: stop.order.side) { trading.stopsOfFailedClose[id] = nil }
            } else if let ended = liveCompletedOrders.first(where: { $0.order.id == id }) {
                switch ended.outcome {
                case .cancelled, .expired:
                    await notifyEndOfOrder(id: id)
                    if trading.stopsOfFailedClose[id]?.end == nil { trading.stopsOfFailedClose[id] = nil }
                // Both have a message of their own.
                case .filled, .rejected: trading.stopsOfFailedClose[id] = nil
                }
            } else if let since = stop.missingSince {
                guard clock.now.timeIntervalSince(since) >= OrderAnswers.patience else { continue }
                let unseen = CompletedOrder(order: stop.order, completedAt: clock.now, outcome: .cancelled, statusText: Self.endedUnseen)
                if isLeftWithoutStop([stop.order]) {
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
    private func sayLateEnd(of order: Order, isOfClosing: Bool) async {
        guard order.accountId == shownAccount else { return }
        if isOfClosing { trading.goneOfFailedClose.append(order) }
        let gone = isOfClosing ? trading.goneOfFailedClose.filter { $0.contract.holdingKey == order.contract.holdingKey } : [order]
        let isUnprotected = isLeftWithoutStop(gone)
        let phrases = TradingPhrases(localizer: localizer, now: clock.now)
        let label = phrases.contractLabel(order.contract)
        let text = phrases.together([
            localizer.format("late.cancelledNow", localizer.list(gone.map { OrderReviewViewModel.name(of: $0, phrases: phrases) })),
            isOfClosing ? localizer.string("close.fact.notSentThen") : nil,
            isUnprotected ? localizer.format("late.noStop", label) : nil
        ].compactMap(\.self), isFullWidth: localizer.language == .simplifiedChinese)
        let isLast = !liveOpenOrders.contains { trading.stopsOfFailedClose[$0.id] != nil && $0.status.isWorking && $0.works(on: order.contract) }
        if isOfClosing { trading.review?.replacedOrderEnded(order.id, text: text, isLast: isLast) }
        // Behind the sheet: it stands there when the sheet closes, whatever else the page had to say before.
        await undoStack.postNote(in: Self.orderNotes, text: text, kind: isUnprotected ? .warning : .info, atBell: .already)
        await refreshTradingNotes()
    }
}
