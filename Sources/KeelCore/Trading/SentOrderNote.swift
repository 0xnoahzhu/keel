import Foundation
import KeelDomain
import KeelStorage

/// The note `Sent to IBKR: …` and what became of its order since: once the order is filled, cancelled or rejected the note
/// says so, because it would claim something that is no longer true (`PLAN.md` A21 point 8).
public struct SentOrderNote: Sendable, Hashable {
    public enum Fate: Sendable, Hashable {
        case working
        case filled(price: Double?)
        case cancelled
        case expired
        /// Ended without either IBKR list saying how (`A240`).
        case endedUnseen
        case rejected(reason: String?)
        /// IBKR never knew it (A95).
        case notArrived
    }

    public let orderId: String
    /// `Buy 100 NVDA, limit 184.36, day order, …`, as the review said it.
    public let sentence: String
    public private(set) var fate: Fate = .working
    /// IBKR has not said a word about it yet: the note does not say that it was sent.
    public internal(set) var isUnconfirmed = false
    /// The words the note began with, when they are not `Sent to IBKR: …`: a change is told as a change.
    private var opening: String?
    /// The stops that were cancelled for this closing order: until it fills the position has none (A87).
    private var stopsGone: String?
    /// A closing order has worked for a while without filling: the price of its side of the market, with the time it came.
    private(set) var waiting: WaitingPrice?
    /// How much of it has filled.
    private var tally: OrderTally?

    /// Its price is that of an option contract.
    private(set) var isOption = false

    public init(orderId: String, sentence: String) {
        self.orderId = orderId
        self.sentence = sentence
    }

    init(orderId: String, sentence: String, opening: String?, stopsGone: String?) {
        self.init(orderId: orderId, sentence: sentence)
        self.opening = opening
        self.stopsGone = stopsGone
    }

    enum WaitingPrice: Sendable, Hashable {
        case bid(String, at: String, isDelayed: Bool), ask(String, at: String, isDelayed: Bool), none
        /// Trading in this stock is halted: no price moves, and nothing fills (A118).
        case halted(String)
    }

    /// A closing order still works: with the last price, and the note offers to change its limit.
    mutating func wait(at price: WaitingPrice) {
        if fate == .working { waiting = price }
    }

    var namesStopsGone: Bool { stopsGone != nil }
    /// The position has another stop by now.
    mutating func hasStopAgain() { stopsGone = nil }

    /// Takes the order as IBKR has it now. What ended does not start again, but a reason may still come.
    public mutating func follow(open: [Order], completed: [CompletedOrder], update: Order? = nil) {
        guard fate == .working || fate == .rejected(reason: nil) else { return }
        if let ended = completed.first(where: { $0.order.id == orderId }) {
            isOption = ended.order.contract.kind == .option
            tally = OrderTally(ended.order)
            let words = [reasonSoFar, ended.order.rejectReason, ended.displayStatusText].compactMap(\.self).first { !$0.isEmpty }
            isUnconfirmed = false
            guard !ended.neverArrived else { return fate = .notArrived }
            if ended.isEndedUnseen {
                fate = .endedUnseen
                return
            }
            switch ended.outcome {
            case .filled: fate = .filled(price: ended.order.averageFillPrice)
            case .cancelled: fate = .cancelled
            case .expired: fate = .expired
            case .rejected: fate = .rejected(reason: words)
            }
            return
        }
        guard let order = update?.id == orderId ? update : open.first(where: { $0.id == orderId }) else { return }
        isOption = order.contract.kind == .option
        tally = OrderTally(order)
        isUnconfirmed = order.isUnconfirmed
        switch order.status {
        case .filled: fate = .filled(price: order.averageFillPrice)
        case .cancelled, .apiCancelled: fate = .cancelled
        case .inactive: fate = .rejected(reason: reasonSoFar ?? order.rejectReason)
        default: break
        }
    }

    /// IBKR's own words when it refuses an order come in a message of their own.
    public mutating func reject(reason: String) {
        fate = .rejected(reason: reason.isEmpty ? nil : reason)
    }

    private var reasonSoFar: String? {
        if case .rejected(let reason) = fate { return reason }
        return nil
    }

    public func text(_ localizer: Localizer) -> String {
        let phrases = TradingPhrases(localizer: localizer, now: .distantPast)
        let isFullWidth = localizer.language == .simplifiedChinese
        switch fate {
        case .working:
            let gone = stopsGone.map { localizer.format("review.sent.noStop", $0) }
            guard !isUnconfirmed else { return phrases.together([textOfEnd(localizer), gone].compactMap(\.self), isFullWidth: isFullWidth) }
            return phrases.together(
                [opening ?? localizer.format("review.sent", sentence), gone, waitingWords(localizer)].compactMap(\.self), isFullWidth: isFullWidth
            )
        case .cancelled, .expired, .endedUnseen, .rejected, .notArrived:
            // The closing order ended and its stop is gone: the position is still held, without one.
            let gone = stopsGone.map { localizer.format("review.sent.stillNoStop", $0) }
            return phrases.together([textOfEnd(localizer), tally?.hadFilled(localizer), gone].compactMap(\.self), isFullWidth: isFullWidth)
        case .filled: return textOfEnd(localizer)
        }
    }

    /// `It has not filled yet. The bid was 2.41 at 10:17 AM ET.`, or how much has filled and how much still works.
    private func waitingWords(_ localizer: Localizer) -> String? {
        guard let waiting else { return nil }
        guard let part = tally?.stillWorks(localizer) else {
            return switch waiting {
            case .bid(let price, let time, let isDelayed):
                localizer.format(isDelayed ? "review.sent.waitsDelayedBid" : "review.sent.waitsBid", price, time)
            case .ask(let price, let time, let isDelayed):
                localizer.format(isDelayed ? "review.sent.waitsDelayedAsk" : "review.sent.waitsAsk", price, time)
            case .none: localizer.string("review.sent.waits")
            case .halted(let symbol): Self.haltedWords(symbol, localizer)
            }
        }
        let price = switch waiting {
        case .bid(let price, let time, let isDelayed): localizer.format(isDelayed ? "became.note.delayedBid" : "became.note.bid", price, time)
        case .ask(let price, let time, let isDelayed): localizer.format(isDelayed ? "became.note.delayedAsk" : "became.note.ask", price, time)
        case .none: localizer.string("became.note.noPrice")
        case .halted(let symbol): Self.haltedWords(symbol, localizer)
        }
        return TradingPhrases(localizer: localizer, now: .distantPast).together([part, price], isFullWidth: localizer.language == .simplifiedChinese)
    }

    private static func haltedWords(_ symbol: String, _ localizer: Localizer) -> String {
        localizer.string("ticket.haltedWaits").replacingOccurrences(of: "{sym}", with: symbol)
    }

    private func textOfEnd(_ localizer: Localizer) -> String {
        switch fate {
        case .working: return localizer.format(isUnconfirmed ? "sent.note.unconfirmed" : "review.sent", sentence)
        case .notArrived: return localizer.format("sent.note.notArrived", sentence)
        case .filled(let price?): return localizer.format("review.sent.filledAt", KeelFormat.price(price, isOption: isOption), sentence)
        case .filled(nil): return localizer.format("review.sent.filled", sentence)
        case .cancelled: return localizer.format("review.sent.cancelled", sentence)
        case .expired: return localizer.format("review.sent.expired", sentence)
        case .endedUnseen:
            return localizer.format("notifications.order.sentence", localizer.format("notifications.fact.sample.endedUnseen", sentence))
        case .rejected(let reason?):
            return localizer.format("review.sent.rejectedBecause", sentence, reason.trimmingCharacters(in: CharacterSet(charactersIn: ". ")))
        case .rejected(nil): return localizer.format("review.sent.rejected", sentence)
        }
    }

    public var kind: InlineNoteKind {
        switch fate {
        case .rejected, .notArrived: return .warning
        case .cancelled, .expired, .endedUnseen: return stopsGone == nil ? .info : .warning
        case .working: return waiting == nil && !isUnconfirmed ? .info : .warning
        case .filled: return .info
        }
    }
}

extension KeelStore {
    /// Remembers which order the note of a moment ago is about, and takes what happened to it while the note was made.
    func startFollowingSentOrder(id: String?, sentence: String) async {
        trading.sentNote = id.map { id in
            var note = SentOrderNote(orderId: id, sentence: sentence)
            note.isUnconfirmed = trading.withoutWord[id] != nil
            return note
        }
        if let id { await followClosing(id: id, sentence: sentence) }
        await followSentOrder()
    }

    /// Called with every message about orders. A note that was dismissed, or that another one replaced, stays as it is.
    func followSentOrder(update: Order? = nil, rejection: (orderId: String, reason: String)? = nil) async {
        guard var note = trading.sentNote else { return }
        guard isOnThePage(note) else {
            trading.sentNote = nil
            return
        }
        let before = note
        note.follow(open: liveOpenOrders, completed: liveCompletedOrders, update: update)
        if let rejection, rejection.orderId == note.orderId { note.reject(reason: rejection.reason) }
        guard note != before else { return }
        if note.fate != .working, note.namesStopsGone,
           let order = ([update].compactMap(\.self) + liveCompletedOrders.map(\.order) + liveOpenOrders).first(where: { $0.id == note.orderId }),
           isHeldWithoutStop(order.contract, exit: order.side, besides: [order.id]) == false { note.hasStopAgain() }
        trading.sentNote = note
        // What filled is counted, and has no words of its own before the order has waited or ended.
        guard note.text(localizer) != before.text(localizer) || note.kind != before.kind else { return }
        await post(note)
    }

    /// While a text of the note is on its way the page shows the one before, and nobody can tell that from another note.
    func isOnThePage(_ note: SentOrderNote) -> Bool {
        trading.sentNotesOnTheirWay > 0 || undoSnapshot.note(for: Self.orderNotes)?.text == note.text(localizer)
    }

    func post(_ note: SentOrderNote) async {
        trading.sentNotesOnTheirWay += 1
        await undoStack.postNote(in: Self.orderNotes, text: note.text(localizer), kind: note.kind, atBell: .already)
        await refreshTradingNotes()
        trading.sentNotesOnTheirWay -= 1
    }
}
