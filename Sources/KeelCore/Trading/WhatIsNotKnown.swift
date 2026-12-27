import Foundation
import KeelDomain
import KeelStorage

// What Keel does not know yet is not nothing (`PLAN.md` A114, points 3 and 4): lists that have not come after a connection hold a closing
// order back or are to be ticked, and an order at a limit without a price beside it says what it was compared with.

/// The last price that Keel has of a contract whose quote has none.
struct LastKnownPrice: Sendable, Hashable {
    let price: Double
    /// `nil`: the mark of the position, whose time IBKR does not tell.
    let time: Date?
}

extension KeelStore {
    /// How long a closing order waits for a silent list of open orders before the person may decide.
    static let patienceWithOrders: TimeInterval = 10

    /// IBKR has not sent its list of open orders for ten seconds of this connection. Where IB Gateway hides the orders nobody waits.
    var areOrdersSilent: Bool {
        guard connectionState.isConnected, !areOrdersKnown, gatewayInfo?.showsOrders != false, let since = alertWatch.ordersAwaitedSince else { return false }
        return clock.now.timeIntervalSince(since) >= Self.patienceWithOrders
    }

    /// Called whenever the list may have come: the ten seconds run from the first time it had not. Nothing else may happen when they end.
    func watchForSilentOrders() {
        guard connectionState.isConnected, !areOrdersKnown else {
            alertWatch.ordersAwaitedSince = nil
            return
        }
        guard alertWatch.ordersAwaitedSince == nil else { return }
        let (since, clock) = (clock.now, clock)
        alertWatch.ordersAwaitedSince = since
        Task { @MainActor [weak self] in
            guard (try? await clock.sleep(for: .seconds(Self.patienceWithOrders))) != nil, let self, alertWatch.ordersAwaitedSince == since,
                  areOrdersSilent else { return }
            log.write(.order, "list-is-silent", ["seconds": Int(Self.patienceWithOrders)])
            bumpVersion()
        }
    }
}

extension OrderReviewViewModel {
    // MARK: - Lists That Have Not Come

    /// The person has ticked that the open orders are not known.
    var acceptsUnknownOrders: Bool? {
        (kind == .close || kind == .exercise) && arming.warnings.contains { $0.id == Self.ordersNotKnownId }
            && arming.tickedWarningIds.contains(Self.ordersNotKnownId) ? true : nil
    }

    static let ordersNotKnownId = "ordersNotKnown"

    /// A closing order on the positions of before an outage could turn the position round: it waits for the list of this connection.
    var listProblem: String? {
        guard kind == .close || kind == .exercise else { return nil }
        guard environment.arePositionsKnown else { return environment.localizer.string("notKnown.positions") }
        // The broker would hold it back as well: it could not name what it has to cancel first.
        // After ten seconds of silence that is a line to tick, and no reason that holds Confirm (`A116`).
        guard environment.areOrdersKnown || environment.areOrdersSilent else { return environment.localizer.string(kind == .close ? "notKnown.orders.close" : "notKnown.orders.exercise") }
        return nil
    }

    /// IBKR's list of open orders has not come: a stop or another order may work, and the review cannot name it.
    var ordersNotKnownWarning: [ReviewWarning] {
        if kind == .close || kind == .exercise, environment.areOrdersSilent, !environment.areOrdersKnown {
            let key = kind == .close ? "notKnown.orders.silentClose" : "notKnown.orders.silentExercise"
            return [ReviewWarning(id: Self.ordersNotKnownId, text: environment.localizer.string(key), mustTick: true)]
        }
        guard !environment.areOrdersKnown, kind == .place else { return [] }
        let isStop = [ticket?.draft].contains { draft in
            guard let draft, ["STP", "STP LMT", "TRAIL", "TRAIL LIMIT"].contains(draft.orderType) else { return false }
            return TicketCalculator.reducesPosition(side: draft.side, held: environment.heldQuantity)
        }
        guard isStop else { return [] }
        return [ReviewWarning(id: Self.ordersNotKnownId, text: environment.localizer.string("notKnown.orders.stop"), mustTick: true)]
    }

    // MARK: - A Limit Without a Price Beside It

    /// The market's side has no price: the limit is measured against the last price that Keel knows, or the review says that there is none.
    func limitWithoutPriceWarning(_ draft: OrderDraft) -> [ReviewWarning] {
        guard kind == .place || kind == .close || kind == .modify, draft.orderType == "LMT", !draft.isCombo, let limit = draft.limitPrice, limit > 0,
              draft.side == .buy ? quoteAtReview?.ask == nil : quoteAtReview?.bid == nil else { return [] }
        let localizer = environment.localizer, phrases = environment.phrases
        let now = environment.now
        // An old last price beyond the other side of the book is none.
        let other = draft.side == .buy ? quoteAtReview?.bid : quoteAtReview?.ask
        let ofQuote = quoteAtReview?.last.flatMap { last -> LastKnownPrice? in
            let price = other.map { draft.side == .buy ? max(last, $0) : $0 > 0 ? min(last, $0) : last } ?? last
            return price > 0 ? LastKnownPrice(price: price, time: environment.quoteTime) : nil
        }
        guard let known = ofQuote ?? environment.lastKnownPrice, known.price > 0 else {
            return [ReviewWarning(id: "limitWithoutPrice", text: localizer.string("notKnown.limit.noPrice"), mustTick: false)]
        }
        let share = draft.side == .buy ? limit / known.price - 1 : 1 - limit / known.price
        guard share > 0.03 else { return [] }
        let when = known.time.map { time -> String in
            let local = localizer.clock.wallTime(of: time)
            let localToday = localizer.clock.wallTime(of: now).date
            if local.date == localToday {
                return localizer.formattedTimeWithZone(of: time)
            }
            return localizer.formattedDateAndTime(of: time, includeWeekday: false, includeZone: true, relativeToYear: localToday.year)
        }
        let percent = KeelFormat.percent(share * 100, decimals: 1, signed: false)
        let side = draft.side == .buy ? "Above" : "Below"
        let text = when.map { localizer.format("notKnown.limit.\(side)At", percent, phrases.price(known.price), $0) }
            ?? localizer.format("notKnown.limit.\(side)", percent, phrases.price(known.price))
        return [ReviewWarning(id: "limitWithoutPrice", text: text, mustTick: true)]
    }

    // MARK: - No Price Will Come

    /// `Close…` has waited for a price, and there is none: the person can give the limit. The order window takes the whole position.
    public var canEnterClosingPrice: Bool { kind == .close && isWithoutLimit && !arming.isSending && !isAnswerUnknown }
}

extension KeelStore {
    /// The last price that Keel has of a contract whose quote has none: the last candle of the chart in the order window, else the mark of
    /// the position.
    func lastKnownPrice(of contract: Contract, position: Position?) -> LastKnownPrice? {
        guard !replayEngine.isReplaying else { return nil }
        if contract.kind != .option, let bar = market.bars(orderChartSeriesKey(of: contract)).value?.last, bar.close > 0 {
            return LastKnownPrice(price: bar.close, time: bar.timestamp)
        }
        return position?.marketPrice.flatMap { $0 > 0 ? LastKnownPrice(price: $0, time: nil) : nil }
    }

    /// Why IBKR sends no price of it, in the words of Trade: `Not subscribed`. `nil` while one can still come.
    func reasonForNoPrice(of contract: Contract) -> String? { priceReason(for: contract).map(localizer.words) }

    /// `Enter a Price…` in the review of a closing order without a limit: the order window with the whole position, where the price is typed.
    public func enterClosingPrice() async {
        let act = LoggedAct(log, "enter-closing-price"); defer { act.end() }
        guard let review = trading.review?.review, review.canEnterClosingPrice, var draft = review.ticket?.draft else {
            act.no("the review of a closing order without a limit is not open")
            return
        }
        draft.orderType = "LMT"
        draft.limitPrice = nil
        draft.proposedPrices = []
        draft.isTouched = true
        cancelReview()
        await openOrderTicket(draft: draft, reviews: false, focusesPrice: true)
    }

    /// Whether the order window of `contractId` opens with the keyboard in its price field instead of its quantity (`PRF-orders-13`), once.
    public func takeFocusesPriceInTicket(for contractId: String) -> Bool {
        guard trading.contractFocusingPriceInTicket == contractId else { return false }
        trading.contractFocusingPriceInTicket = nil
        return true
    }
}
