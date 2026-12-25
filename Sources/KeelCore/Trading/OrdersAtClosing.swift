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

/// An order whose cancel had left for a closing order when Keel stopped waiting: the closing order was not sent (JN3-C3).
struct StopOfAFailedClose: Sendable {
    let isStop: Bool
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
        for order in open { trading.stopsOfFailedClose[order.id] = StopOfAFailedClose(isStop: order.isProtectiveStopOrder) }
        let replacedIds = Set(replaced.map(\.id))
        trading.goneOfFailedClose.removeAll { gone in replaced.contains { $0.contract.holdingKey == gone.contract.holdingKey } }
        trading.goneOfFailedClose += cancelled.filter { replacedIds.contains($0.id) }
        let left = open.filter { order in !liveCompletedOrders.contains { $0.order.id == order.id && $0.outcome == .filled } }
        guard !left.isEmpty else { return }
        followCancel(of: left)
    }

    /// Tells the end of such an order as what it is: the closing order was not sent, and the position has no stop. `false` for every other one.
    func tellEndAfterFailedClose(_ ended: CompletedOrder, id: String) async -> Bool {
        guard let stop = trading.stopsOfFailedClose.removeValue(forKey: ended.id) else { return false }
        let order = ended.order
        let isUnprotected = stop.isStop && isLeftWithoutStop([order])
        let english = Localizer.english
        let detail = [english.string("close.fact.notSentThen"), isUnprotected ? english.string("close.fact.noStopNow") : nil]
            .compactMap(\.self).joined(separator: " ")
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
                kind: .reject,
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
        await sayLateEnd(of: order)
        return true
    }

    /// Whether a position is left that has no stop at work: `order` ended, and what else had to go for the same closing order did before it.
    private func isLeftWithoutStop(_ gone: [Order]) -> Bool {
        gone.filter(\.isProtectiveStopOrder).contains { isHeldWithoutStop($0.contract, exit: $0.side, besides: gone.map(\.id)) == true }
    }

    /// The same where the user looks: in the sheet that is still open, with `Review Again`, and on the page behind it (`PRF-orders-8`).
    /// The orders of one closing order can end one after the other: the words name all of them, so that the end of a limit order does not
    /// take the place of the word that the stop is gone.
    private func sayLateEnd(of order: Order) async {
        guard order.accountId == shownAccount else { return }
        trading.goneOfFailedClose.append(order)
        let gone = trading.goneOfFailedClose.filter { $0.contract.holdingKey == order.contract.holdingKey }
        let isUnprotected = isLeftWithoutStop(gone)
        let phrases = TradingPhrases(localizer: localizer, now: clock.now)
        let label = phrases.contractLabel(order.contract)
        let text = phrases.together([
            localizer.format("late.cancelledNow", localizer.list(gone.map { OrderReviewViewModel.name(of: $0, phrases: phrases) })),
            localizer.string("close.fact.notSentThen"),
            isUnprotected ? localizer.format("late.noStop", label) : nil
        ].compactMap(\.self), isFullWidth: localizer.language == .simplifiedChinese)
        let isLast = !liveOpenOrders.contains { trading.stopsOfFailedClose[$0.id] != nil && $0.status.isWorking && $0.works(on: order.contract) }
        trading.review?.replacedOrderEnded(order.id, text: text, isLast: isLast)
        // Behind the sheet: it stands there when the sheet closes, whatever else the page had to say before.
        await undoStack.postNote(in: Self.orderNotes, text: text, kind: isUnprotected ? .warning : .info, atBell: .already)
        await refreshTradingNotes()
    }
}
