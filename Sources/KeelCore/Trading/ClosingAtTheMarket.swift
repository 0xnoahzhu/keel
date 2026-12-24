import Foundation
import KeelDomain
import KeelStorage

// A closing order follows the market until Confirm (A87, REH-O1): while its review is open the limit is the bid of this moment, the
// ask when buying back. It stands still where the price does, and the review says of when that price is.

/// What the price of a closing order rests on.
enum ClosingPrice: Sendable, Hashable {
    /// The market's side moves.
    case live(Double)
    /// It came at this time and does not move: the connection is lost, or IBKR sends the last known price only.
    case old(Double, since: Date?)
    case delayed(Double, since: Date?)
    case missing
    /// The bid is 0.00, or IBKR sends an ask and no bid: nobody buys at this moment. The order would wait at this price, the lower of the
    /// last one and the ask (A105). Buying back without an ask is the same the other way round (A114).
    case nobody(Double?)

    /// `side` is that of the closing order: a sale goes to the bid, buying back to the ask.
    init(side: OrderSide, in environment: OrderTicketEnvironment) {
        let quote = environment.quote
        if side == .sell, let quote, quote.bid == 0 {
            self = .nobody([quote.last, quote.ask].compactMap(\.self).filter { $0.isFinite && $0 > 0 }.min())
            return
        }
        if let quote, let price = Self.withoutTheOtherSide(side, quote) {
            self = .nobody(price)
            return
        }
        guard let quote, let price = side == .sell ? quote.bid : quote.ask, price.isFinite, price > 0 else {
            self = .missing
            return
        }
        if quote.feedKind == .delayed || quote.feedKind == .delayedFrozen {
            self = .delayed(price, since: environment.quoteTime)
        } else if quote.feedKind == .frozen || environment.frozenSince != nil {
            self = .old(price, since: environment.quoteTime)
        } else {
            self = .live(price)
        }
    }

    /// IBKR names no price for an empty side of the book: the other side is there and moves, and this one is not.
    private static func withoutTheOtherSide(_ side: OrderSide, _ quote: Quote) -> Double? {
        guard !quote.feedKind.isFrozen, let other = side == .sell ? quote.ask : quote.bid, other.isFinite, other > 0,
              (side == .sell ? quote.bid : quote.ask).map({ !$0.isFinite || $0 <= 0 }) ?? true else { return nil }
        let last = quote.last.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? other
        return side == .sell ? min(last, other) : max(last, other)
    }

    var price: Double? {
        switch self {
        case .live(let price), .old(let price, _), .delayed(let price, _): price
        case .missing, .nobody: nil
        }
    }

    var isNobody: Bool { if case .nobody = self { true } else { false } }

    /// The bid has gone and the ask is still there: a limit taken from the bid of before stays as long as it is not above the ask (A114).
    static func isWithin(_ limit: Double, _ side: OrderSide, _ quote: Quote?) -> Bool {
        guard let quote, let other = side == .sell ? quote.ask : quote.bid, other > 0, (side == .sell ? quote.bid : quote.ask) == nil else { return false }
        return side == .sell ? limit <= other : limit >= other
    }

    /// The limit goes along with it.
    var isMoving: Bool {
        switch self {
        case .live, .nobody: true
        case .old, .delayed, .missing: false
        }
    }
}

extension OrderReviewViewModel {
    /// The lines whose words change with every price although they say the same: their tick stays.
    static func staysTickedWhilePricesMove(_ id: String) -> Bool {
        !(id.hasPrefix("closing-") || [cancelledOrdersId, "working", "elsewhere", "short"].contains(id))
    }

    /// Whether the limit of a closing order lies beyond the market's side of now, so that it would wait instead of filling. `nil` when
    /// there is no price to compare it with.
    static func isBeyondTheMarket(_ draft: OrderDraft, in environment: OrderTicketEnvironment) -> Bool? {
        guard draft.orderType == "LMT", let limit = draft.limitPrice,
              case .live(let price) = ClosingPrice(side: draft.side, in: environment) else { return nil }
        let reach = OrderPriceGrid.snap(price, contract: draft.contract, rule: environment.priceIncrementRule)
        return draft.side == .sell ? limit > reach + 1e-9 : limit < reach - 1e-9
    }

    /// What the review of a closing order says about its price: nothing while the limit follows the market.
    func closingPriceLines(_ draft: OrderDraft, _ price: ClosingPrice, moved: Bool, isBeyond: Bool) -> [ReviewWarning] {
        let localizer = environment.localizer
        let phrases = environment.phrases
        guard draft.orderType == "LMT" else { return [] }
        let side = draft.side == .sell ? "Bid" : "Ask"
        func text(_ key: String, _ arguments: String...) -> String { localizer.format("review.close.\(key)\(side)", arguments: arguments) }
        func time(_ moment: Date?) -> String {
            moment.map { localizer.format("ticket.when.time", KeelFormat.timeOfDay(minute: EasternWallTime(date: $0).minuteOfDay)) }
                ?? localizer.string("review.close.earlier")
        }
        var lines: [ReviewWarning] = []
        if moved { lines.append(ReviewWarning(id: "moved", text: text("moved"), mustTick: false)) }
        switch price {
        case .live: break
        case .old(let price, let since):
            lines.append(ReviewWarning(id: "price", text: text("old", phrases.price(price), time(since)), mustTick: false))
        case .delayed(let price, let since):
            lines.append(ReviewWarning(id: "price", text: text("delayed", phrases.price(price), time(since)), mustTick: false))
        case .missing:
            // Without a limit there is nothing that could follow: the foot says what the order waits for.
            if draft.limitPrice != nil { lines.append(ReviewWarning(id: "price", text: text("missing"), mustTick: false)) }
        case .nobody:
            let hasZeroBid = draft.side == .sell && quoteAtReview?.bid == 0
            guard let limit = draft.limitPrice else {
                lines.append(ReviewWarning(
                    id: "price", text: localizer.string(hasZeroBid ? "close.nobodyBuysNoPrice" : "notKnown.close.nobodyNoPrice"), mustTick: false
                ))
                break
            }
            let stops = protection(among: cancelledOrders, of: draft)
            let key = hasZeroBid ? "close.nobodyBuys" : draft.side == .sell ? "notKnown.close.noBid" : "notKnown.close.noAsk"
            let waits = localizer.format(key, phrases.price(limit))
            lines.append(ReviewWarning(id: "price", text: stops.isEmpty ? waits : phrases.together(
                [waits, localizer.format("review.close.beyondStop", Self.names(of: stops, phrases: phrases))],
                isFullWidth: localizer.language == .simplifiedChinese
            ), mustTick: true))
        }
        if isBeyond, let limit = draft.limitPrice, let market = price.price {
            let stops = protection(among: cancelledOrders, of: draft)
            var words = text("beyond", phrases.price(limit), phrases.price(market))
            if !stops.isEmpty {
                words = phrases.together(
                    [words, localizer.format("review.close.beyondStop", Self.names(of: stops, phrases: phrases))],
                    isFullWidth: localizer.language == .simplifiedChinese
                )
            }
            lines.append(ReviewWarning(id: "beyond", text: words, mustTick: true))
        }
        return lines
    }

    /// The stops that go for the closing order, unless one of another program stays.
    func protection(among orders: [Order], of draft: OrderDraft) -> [Order] {
        guard !ordersElsewhere.contains(where: { $0.side == draft.side && $0.isProtectiveStopOrder }) else { return [] }
        return orders.filter { $0.side == draft.side && $0.isProtectiveStopOrder }
    }

    /// `Sell stop 173.29 × 596, Sell limit 200.00 × 25`.
    static func names(of orders: [Order], phrases: TradingPhrases) -> String {
        phrases.localizer.list(orders.map {
            "\(phrases.title(of: OrderTicketViewModel.draft(for: $0), quote: nil)) \u{00D7} \(KeelFormat.quantity($0.remainingQuantity))"
        })
    }
}

extension KeelStore {
    /// What the review of an order is worked out from, with the time its price came.
    func reviewEnvironment(for contract: Contract) -> OrderTicketEnvironment? {
        var environment = orderTicketEnvironment(for: contract)
        if case .ready(_, let asOf) = market.quote(contract) { environment?.quoteTime = asOf }
        return environment
    }

    /// Confirm of a closing order whose limit the market has left since it was drawn: nothing is cancelled and nothing sent. The review
    /// goes to the price of now and says so. `false` when it can be sent as it stands.
    func holdsBackClosing(_ session: OrderReviewSession) -> Bool {
        guard session.review.kind == .close, session.review.footer.isConfirmEnabled,
              let environment = reviewEnvironment(for: session.review.environment.contract) else { return false }
        return session.holdBackClosing(environment, workingOrders: liveOpenOrders, finishedOrders: liveCompletedOrders)
    }
}

// MARK: - After the Sending

extension KeelStore {
    /// How long a closing order may work before the note says that it has not filled.
    static let patienceWithClosing: Duration = .seconds(10)

    /// The note about an order that has just gone out: what it began with, and for a closing order which stops went for it. When the
    /// order has not filled after ten seconds, the note says so.
    func followClosing(id: String, sentence: String) async {
        guard var opening = undoSnapshot.note(for: Self.orderNotes)?.text else { return }
        let isUnconfirmed = trading.withoutWord[id] != nil
        // As soon as IBKR has shown the order the note says that it was sent.
        if isUnconfirmed { opening = localizer.format("review.sent", sentence) }
        let order = (liveOpenOrders + liveCompletedOrders.map(\.order)).first { $0.id == id }
        let replaced = trading.replacedOrders[id] ?? []
        let isClosing = !replaced.isEmpty || order?.orderRef == OrderReviewViewModel.closingReference
        trading.sentNote = SentOrderNote(
            orderId: id, sentence: sentence, opening: opening,
            stopsGone: isClosing ? order.flatMap { stopsGone(for: $0, among: replaced) } : nil
        )
        trading.sentNote?.isUnconfirmed = isUnconfirmed
        guard isClosing, let note = trading.sentNote else { return }
        await post(note)
        let clock = clock
        Task { @MainActor [weak self] in
            guard (try? await clock.sleep(for: Self.patienceWithClosing)) != nil else { return }
            await self?.tellClosingWaits(id: id)
        }
    }

    /// The stops that were cancelled for a closing order; `nil` when none was, or when another stop goes on working.
    private func stopsGone(for order: Order, among replaced: [Order]) -> String? {
        func isStop(_ other: Order) -> Bool {
            other.id != order.id && other.contract.holdingKey == order.contract.holdingKey && other.side == order.side && other.isProtectiveStopOrder
        }
        let stops = replaced.filter(isStop)
        guard !stops.isEmpty, !liveOpenOrders.contains(where: { $0.status.isWorking && isStop($0) }) else { return nil }
        return OrderReviewViewModel.names(of: stops, phrases: TradingPhrases(localizer: localizer, now: clock.now))
    }

    private func tellClosingWaits(id: String) async {
        guard var note = trading.sentNote, note.orderId == id, note.fate == .working,
              isOnThePage(note),
              let order = liveOpenOrders.first(where: { $0.id == id && $0.status.isWorking }) else { return }
        var phrases = TradingPhrases(localizer: localizer, now: clock.now)
        phrases.isOption = order.contract.kind == .option
        // The price with the time it came (A106): one of another day, or one whose time nobody knows, is none.
        let environment = reviewEnvironment(for: order.contract)
        let came = environment?.quoteTime
        if isTradingHalted(order.contract) {
            note.wait(at: .halted(order.contract.symbol))
            lookAgainAfterHalt(id: id)
        } else if let price = environment.map({ ClosingPrice(side: order.side, in: $0) })?.price, let came,
           EasternWallTime(date: came).calendarDate == EasternWallTime(date: clock.now).calendarDate {
            let time = localizer.format("ticket.when.time", KeelFormat.timeOfDay(minute: EasternWallTime(date: came).minuteOfDay))
            let isDelayed = environment?.quote?.feedKind.isDelayed == true
            note.wait(at: order.side == .sell
                ? .bid(phrases.price(price), at: time, isDelayed: isDelayed) : .ask(phrases.price(price), at: time, isDelayed: isDelayed))
        } else {
            note.wait(at: .none)
        }
        note.follow(open: liveOpenOrders, completed: [])
        guard note != trading.sentNote else { return }
        trading.sentNote = note
        await post(note)
    }

    /// The word about a halt is true only as long as it lasts: the note is looked at again until trading goes on (A118).
    private func lookAgainAfterHalt(id: String) {
        let clock = clock
        Task { @MainActor [weak self] in
            guard (try? await clock.sleep(for: Self.patienceWithClosing)) != nil else { return }
            await self?.tellClosingWaits(id: id)
        }
    }

    /// The order whose price the note on show offers to change; its button is `Change Price…`.
    public func orderToChange(from note: InlineNote?) -> String? {
        guard let note, note.area == Self.orderNotes, let sent = trading.sentNote, sent.waiting != nil, sent.fate == .working,
              note.text == sent.text(localizer) else { return nil }
        return sent.orderId
    }
}
