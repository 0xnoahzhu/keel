import Foundation
import KeelDomain
import KeelStorage

// What became of an order (`PLAN.md` A106): how much of it filled, how it ended, and what its end leaves behind. The note, the bell, the
// row, the question before a cancel and Cancel All take their numbers from here.

/// What an order has done, counted in one place.
struct OrderTally: Sendable, Hashable {
    let total: Decimal
    let filled: Decimal

    init(_ order: Order) { self.init(total: order.totalQuantity, filled: order.filledQuantity) }

    init(total: Decimal, filled: Decimal) {
        self.total = total
        self.filled = filled
    }

    var rest: Decimal { max(0, total - filled) }
    /// Some of it filled, and not all.
    var isInPart: Bool { filled > 0 && filled < total }

    /// `400 / 600` as in the row of a working order, or the whole number.
    var quantityText: String {
        isInPart ? "\(KeelFormat.quantity(filled)) / \(KeelFormat.quantity(total))" : KeelFormat.quantity(total)
    }

    /// `400 of 600 had filled.`, about an order that has ended. `nil` when nothing or everything filled.
    func hadFilled(_ localizer: Localizer) -> String? {
        isInPart ? localizer.format("became.part.hadFilled", KeelFormat.quantity(filled), KeelFormat.quantity(total)) : nil
    }

    /// `400 of 600 filled, 200 still work.`, about one that goes on.
    func stillWorks(_ localizer: Localizer) -> String? {
        guard isInPart else { return nil }
        return localizer.format(
            rest == 1 ? "became.part.stillWorksOne" : "became.part.stillWorks",
            arguments: [KeelFormat.quantity(filled), KeelFormat.quantity(total), KeelFormat.quantity(rest)]
        )
    }
}

// MARK: - The Stop That Went

extension KeelStore {
    /// How much of a held position working protective stops cover (A220).
    enum StopCoverageState: Sendable, Equatable {
        /// Not held on the opposite side of `exit`, or working protective stops cover all of the held position.
        case covered
        /// Held, with no working protective stop covering any of it.
        case none(position: Decimal)
        /// Held, with working protective stops covering `covered` of `position` (`0 < covered < position`).
        case partial(covered: Decimal, position: Decimal)

        var coveredQuantity: Decimal {
            switch self {
            case .covered: .greatestFiniteMagnitude
            case .none: 0
            case .partial(let covered, _): covered
            }
        }
    }

    /// Adds up the working protective stops on `(contract, exit)`: `remaining(side, of:)`; stops of one OCA group count once with the largest;
    /// those held for an entry count nothing (A220). `nil` until connected with complete positions and orders.
    func stopCoverage(of contract: Contract, exit side: OrderSide, besides ids: [String] = []) -> StopCoverageState? {
        guard connectionState.isConnected, alertWatch.hasLivePositions, alertWatch.hasLiveOrders else { return nil }
        let raw = livePositions.filter { $0.contract.holdingKey == contract.holdingKey }.reduce(Decimal.zero) { $0 + $1.quantity }
        let position: Decimal = switch side {
        case .sell: raw > 0 ? raw : 0
        case .buy: raw < 0 ? -raw : 0
        }
        guard position > 0 else { return .covered }
        let covered = Self.stopCoverageSum(
            among: liveOpenOrders.filter { !ids.contains($0.id) }, contract: contract, exit: side
        )
        if covered >= position { return .covered }
        if covered <= 0 { return .none(position: position) }
        return .partial(covered: covered, position: position)
    }

    /// Sums working protective stop sizes on `(contract, exit)` with the OCA-group max rule and excluding child-held stops.
    static func stopCoverageSum(among orders: [Order], contract: Contract, exit side: OrderSide) -> Decimal {
        var standalone = Decimal.zero
        var byGroup: [String: Decimal] = [:]
        for order in orders where order.isProtectiveStopOrder && !OrderWaitingReason.hasChildHold(order.whyHeld) {
            let remaining = order.remaining(side, of: contract)
            guard remaining > 0 else { continue }
            if let group = order.ocaGroup, !group.isEmpty {
                byGroup[group] = max(byGroup[group] ?? 0, remaining)
            } else {
                standalone += remaining
            }
        }
        return standalone + byGroup.values.reduce(Decimal.zero, +)
    }

    /// Whether the account holds what an order on this side would close, and no stop works for it. `nil` as long as the positions or the
    /// orders are not known: after the start and after an outage they come one after the other.
    func isHeldWithoutStop(_ contract: Contract, exit side: OrderSide, besides ids: [String] = []) -> Bool? {
        guard connectionState.isConnected, alertWatch.hasLivePositions, alertWatch.hasLiveOrders else { return nil }
        guard let held = livePositions.first(where: { $0.contract.holdingKey == contract.holdingKey })?.quantity,
              side == .sell ? held > 0 : held < 0 else { return false }
        return !liveOpenOrders.contains {
            !ids.contains($0.id) && $0.isProtectiveStopOrder && $0.remaining(side, of: contract) > 0 && !OrderWaitingReason.hasChildHold($0.whyHeld)
        }
    }

    /// Puts into the notice what went for an order that has not filled: the stops as those that the position lacks, as long as it has no
    /// other one. While nobody knows that, they are named as cancelled and no more is said.
    func nameGone(_ replaced: [Order], for order: OrderDraft, besides id: String? = nil, in notice: inout OrderNotice) {
        let isHeldWithoutStop = isHeldWithoutStop(order.contract, exit: order.side, besides: [id].compactMap(\.self))
        let isStop = { (other: Order) in
            other.contract.holdingKey == order.contract.holdingKey && other.side == order.side && other.isProtectiveStopOrder
        }
        let stops = isHeldWithoutStop == true ? replaced.filter(isStop) : []
        notice.stopsGone = stops.isEmpty ? nil : stops.map(OrderTicketViewModel.draft(for:))
        notice.cancelledBefore = replaced.filter { isHeldWithoutStop == nil || !isStop($0) }.map(OrderTicketViewModel.draft(for:))
    }

    /// The orders that went for a closing order and work no more. From now on nothing keeps them, here or on the disk.
    func takeReplaced(by id: String) async -> [Order] {
        // An end can be faster than the way back of the order: then only the disk has heard of them.
        let replaced = trading.replacedOrders.removeValue(forKey: id)
            ?? trading.sentTimes.first { $0.closing?.order.id == id && $0.account == shownAccount }?.closing?.replaced
            // Its end came before anybody could say that it had arrived.
            ?? trading.unanswered[id]?.cancelled ?? trading.withoutWord[id]?.question.cancelled ?? []
        await forgetClosing(id)
        return replaced.filter { order in !liveOpenOrders.contains { $0.id == order.id && $0.status.isWorking } }
    }

    /// An order has ended without filling as a whole: the part that filled is named, and a stop that went for it as long as the position has
    /// no other one.
    func tellEnd(_ order: Order, as news: OrderNotice.News, id: String? = nil, detail: String, replaced: [Order]) async {
        var notice = OrderNotice(
            news, draftToTell(of: order), quote: quote(for: order.contract), tellsOrder: news != .rejected, detail: detail,
            orderQuantity: order.totalQuantity
        )
        notice.take(OrderTally(total: order.totalQuantity, filled: max(order.filledQuantity, filledQuantityInExecutions(for: order))))
        nameGone(replaced, for: notice.draft, besides: order.id, in: &notice)
        await notify(
            notice, id: id, destination: notice.stopsGone == nil ? "none" : "chart", facts: Self.orderIdFacts(order),
            isUnread: notice.stopsGone != nil || !notice.cancelledBefore.isEmpty, needsAction: notice.stopsGone != nil, in: order.accountId, orderId: order.id
        )
    }

    /// Called when positions or orders have changed: a notice that says the position has no stop is over when it has one, or is closed;
    /// one that says stops cover a part is over when stops cover the whole position again, or the position is gone.
    func followStopsGone() async {
        let over = notificationEntries.filter { entry in
            guard !entry.isOver, entry.item.needsAction, let notice = entry.item.order else { return false }
            if notice.news == .stopsCoverPart {
                return stopCoverage(of: notice.draft.contract, exit: notice.draft.side) == .covered
            }
            guard let stop = notice.stopsGone?.first ?? (notice.news == .leftWithoutStop ? notice.draft : nil) else { return false }
            return isHeldWithoutStop(notice.draft.contract, exit: stop.side) == false
        }
        guard !over.isEmpty else { return }
        let ids = Dictionary(over.map { ($0.id, true) }) { first, _ in first }
        await log.attempt("settle a notice about a stop that went") { try await notificationStore.setOver(ids, in: shownAccount) }
        await refreshNotificationsAndUndoState()
    }

    /// A new notice about the stops of a position has been told: the earlier ones that said how much the stops cover are over, two of them
    /// would contradict each other. Nothing else is judged here: the orders may still name the stop that has just gone as working.
    func endEarlierCoverage(than id: String, of order: Order) async {
        let over = notificationEntries.filter { entry in
            guard entry.id != id, !entry.isOver, let notice = entry.item.order, notice.news == .stopsCoverPart else { return false }
            return notice.draft.side == order.side && notice.draft.contract.holdingKey == order.contract.holdingKey
        }
        guard !over.isEmpty, notificationEntries.contains(where: { $0.id == id }) else { return }
        let ids = Dictionary(over.map { ($0.id, true) }) { first, _ in first }
        await log.attempt("settle an earlier notice about stops") { try await notificationStore.setOver(ids, in: shownAccount) }
        await refreshNotificationsAndUndoState()
    }

    // MARK: - Closing Orders

    /// Called after every message about orders. A closing order that filled needs the names of its stops no more; the lists that come after
    /// an outage tell of one that ended meanwhile.
    func followClosingOrders(listsAreNew: Bool) async {
        for id in trading.replacedOrders.keys.sorted() {
            guard !liveOpenOrders.contains(where: { $0.id == id && $0.status.isWorking }),
                  let ended = liveCompletedOrders.first(where: { $0.order.id == id }) else { continue }
            switch ended.outcome {
            case .filled: _ = await takeReplaced(by: id)
            case .cancelled, .expired: if listsAreNew { await notifyEndOfOrder(id: id) }
            // A refusal has a message of its own.
            case .rejected: break
            }
        }
    }

    /// After a start, or back in an account: the closing orders that have not filled, with the stops that went for them. One that ended
    /// meanwhile is told now.
    func findClosingOrders() async {
        guard let account = shownAccount else { return }
        let missing = await takeUpClosingOrders(of: account)
        guard !missing.isEmpty else { return }
        // The finished orders can come some moments after the open ones, and the positions after both.
        let clock = clock
        Task { @MainActor [weak self] in
            var isWaiting = true
            while isWaiting {
                guard (try? await clock.sleep(for: .seconds(OrderAnswers.patience))) != nil, let self, account == shownAccount,
                      connectionState.accountId == account, await readOrders(of: account) else { return }
                isWaiting = false
                for closing in await takeUpClosingOrders(of: account) {
                    guard let isWithoutStop = isHeldWithoutStop(closing.order.contract, exit: closing.order.side) else {
                        isWaiting = true
                        continue
                    }
                    await forgetClosing(closing.order.id)
                    // Without the lists it is only worth a word when the position has no stop.
                    guard isWithoutStop else { continue }
                    await tellEnd(
                        closing.order, as: .endedUnseen, detail: Localizer.english.string("became.fact.unseen"), replaced: closing.replaced
                    )
                }
                bumpVersion()
            }
        }
    }

    /// Returns those that are in none of the lists.
    private func takeUpClosingOrders(of account: AccountNumber) async -> [SentClosing] {
        var missing: [SentClosing] = []
        for time in trading.sentTimes where time.account == account {
            guard let closing = time.closing, trading.replacedOrders[closing.order.id] == nil else { continue }
            // The ids of orders are given anew after a start, and a number of IBKR's can start again: the permanent one tells.
            func isIt(_ order: Order) -> Bool { order.permId.map { $0 == time.permId } ?? (order.id == closing.order.id) }
            if let open = liveOpenOrders.first(where: { isIt($0) && $0.status.isWorking }) {
                trading.replacedOrders[open.id] = closing.replaced
                if open != closing.order, let place = trading.sentTimes.firstIndex(where: { $0.permId == time.permId && $0.account == account }) {
                    trading.sentTimes[place].closing = SentClosing(order: open, replaced: closing.replaced)
                    await saveSentTimes()
                }
            } else if let ended = liveCompletedOrders.first(where: { isIt($0.order) }) {
                trading.replacedOrders[ended.order.id] = closing.replaced
                switch ended.outcome {
                case .filled: _ = await takeReplaced(by: ended.order.id)
                case .cancelled, .expired: await notifyEndOfOrder(id: ended.order.id)
                case .rejected:
                    let reason = ended.order.rejectReason ?? ended.displayStatusText
                    await tellEnd(
                        ended.order, as: .rejected, detail: reason.isEmpty ? "" : "IBKR: \(TradingPhrases.withStop(reason))",
                        replaced: await takeReplaced(by: ended.order.id)
                    )
                }
                // Under another name than the one it was kept by.
                await forgetClosing(closing.order.id)
            } else {
                missing.append(closing)
            }
        }
        return missing
    }

    /// The disk keeps the stops of a closing order with the time it was sent.
    private func forgetClosing(_ id: String) async {
        guard let place = trading.sentTimes.firstIndex(where: { $0.closing?.order.id == id && $0.account == shownAccount }) else { return }
        trading.sentTimes[place].closing = nil
        await saveSentTimes()
    }

    /// A changed closing order is kept as it is now.
    func keepClosing(_ order: Order) async {
        guard let place = trading.sentTimes.firstIndex(where: { $0.closing?.order.id == order.id && $0.account == order.accountId }),
              let closing = trading.sentTimes[place].closing else { return }
        trading.sentTimes[place].closing = SentClosing(order: order, replaced: closing.replaced)
        await saveSentTimes()
    }

    // MARK: - A Parked Change That Is in Force

    /// IBKR can show a change after its review has given up waiting. What waits in the row then has nothing left to change.
    func dropChangesInForce() {
        for (id, parked) in portfolioState.pendingModificationsByOrderId where !(isReviewBeingSent && idOfOrderInChange == id) {
            guard !parked.patch.isEmpty, let order = liveOpenOrders.first(where: { $0.id == id && $0.status.isWorking }),
                  changeTicket(for: order)?.patch.isEmpty == true else { continue }
            orderThreads.told("parked-change-in-force", orderId: id, [:])
            dropPendingOrderModification(orderId: id)
        }
    }
}

extension ConfirmationAlertKind {
    /// What it names can be another one by the time the PIN is typed: such a question is asked anew, not brought back.
    var isAboutOrders: Bool {
        switch self {
        case .cancelSingleOrder, .cancelAllOrders, .quitWithOrderOnItsWay: true
        case .tradeGateDenied, .informational: false
        }
    }
}

extension OrderNotice {
    /// The part that filled, when it was one.
    mutating func take(_ tally: OrderTally) { filled = tally.isInPart ? tally.filled : nil }
}

// MARK: - What Stands Behind a Sold Call

extension OrderReviewViewModel {
    /// Selling the shares or the long call that cover a sold call leaves it naked (`JN3-C-X5`, `PRF-orders-4`): a line with the number of the
    /// calls, to tick.
    var soldCallsWarning: [ReviewWarning] {
        let calls: Int
        let isOfShares: Bool
        if kind == .combo {
            calls = combo?.builder?.callsLeftNaked ?? 0
            isOfShares = false
        } else {
            // A change counts with what it sells more than the order as it works now (`JN4-O-X2`).
            let before = kind == .modify ? ticket?.modifiedOrder?.remainingQuantity.wholeShares : 0
            guard kind == .place || kind == .close || kind == .modify && ticket?.patch.quantity != nil, let before,
                  let draft = remainingDraft, draft.side == .sell, !draft.isCombo, let cover = environment.soldCallCover else { return [] }
            isOfShares = !draft.isOption
            var asItWorks = draft
            asItWorks.quantity = before
            let already = before > 0 ? cover.callsLeftNaked(after: [StrategyLeg(tradedBy: asItWorks)]) : 0
            calls = cover.callsLeftNaked(after: [StrategyLeg(tradedBy: draft)], besideOthers: kind == .place) - already
        }
        guard calls > 0 else { return [] }
        let text = isOfShares
            ? environment.localizer.format(
                calls == 1 ? "became.calls.one" : "became.calls.many", KeelFormat.integer(calls), environment.contract.symbol
            )
            : environment.phrases.callsLeftNaked(calls, of: environment.contract.symbol)
        return [ReviewWarning(id: "soldCalls", text: text, mustTick: true)]
    }
}

extension StrategyLeg {
    /// The one leg of an order that is no combination.
    init(tradedBy draft: OrderDraft) {
        let option = draft.contract.option
        self.init(
            kind: draft.isOption ? .option : .stock, symbol: draft.contract.symbol, right: option?.right, strike: option?.strike,
            expiryId: option?.expiry, quantity: draft.side == .buy ? draft.quantity : -draft.quantity, multiplier: option?.multiplier
        )
    }
}

extension TradingPhrases {
    /// `"After this order 3 SPY calls that you have sold or offer for sale have neither a long call nor shares behind them: …"`
    func callsLeftNaked(_ calls: Int, of symbol: String) -> String {
        localizer.format(calls == 1 ? "became.calls.uncoveredOne" : "became.calls.uncoveredMany", KeelFormat.integer(calls), symbol)
    }
}

extension StrategyBuilderViewModel {
    /// How many sold calls of the account lose what stands behind them when this strategy has filled.
    var callsLeftNaked: Int {
        SoldCallCover(
            of: environment.underlying.symbol, positions: environment.positions, workingOrders: environment.workingOrders, beside: contractsSold
        )?.callsLeftNaked(after: legs, besideOthers: true) ?? 0
    }
}
