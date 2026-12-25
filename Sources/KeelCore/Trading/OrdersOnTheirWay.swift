import Foundation
import KeelDomain
import KeelStorage

// An order between Confirm and IBKR's first word (`PLAN.md` A95): it is on the disk before it leaves, it is told as sent when IBKR has
// said something about it, and the next start of Keel looks for one whose answer did not come.

/// What becomes the entry on the disk as soon as the broker knows the name of the order.
@MainActor
final class DepartureSlip {
    let account: AccountNumber
    let question: (_ id: String) -> OrderQuestion
    /// Set when the entry was tried: only then is there something to strike out.
    fileprivate(set) var id: String?
    /// The entry of a closing order that waits for its cancels, until the order has its number (A114).
    var closingId: String?

    init(account: AccountNumber, question: @escaping (_ id: String) -> OrderQuestion) {
        self.account = account
        self.question = question
    }
}

/// An order that left Keel, was not refused, and of which IBKR has not said a word yet.
struct OrderWithoutWord: Sendable {
    let question: OrderQuestion
    var account: AccountNumber { question.account }
}

/// What the first lists of IBKR said about an order that Keel had no answer for when it ended.
struct FoundOrder: Sendable, Hashable {
    enum Fate: String, Sendable, Hashable { case working, filled, ended, rejected, notArrived, unknown, notSent, notSentNoStop }
    let order: OrderDraft?
    let isChange: Bool
    let fate: Fate
    /// What had been cancelled for a closing order that was not sent.
    var gone: [Order] = []

    /// A closing order that had not left when Keel ended (A114).
    init(unsent order: OrderDraft, gone: [Order], fate: Fate) {
        self.order = order
        self.gone = gone
        self.fate = fate
        isChange = false
    }

    init(_ question: OrderQuestion, _ finding: OrderFinding) {
        order = question.told
        isChange = question.isChange
        fate = switch finding {
        case .unknown: .unknown
        case .notArrived: .notArrived
        case .arrived(let order):
            switch order.status {
            case .filled: .filled
            case .cancelled, .apiCancelled: .ended
            case .inactive: .rejected
            default: .working
            }
        }
    }
}

extension FoundOrder.Fate {
    var isOfUnsentClosing: Bool { self == .notSent || self == .notSentNoStop }
}

// MARK: - Written Down

extension KeelStore {
    /// Runs `send`; the broker names the order before its first byte leaves, and the name is on the disk before it goes on. A refusal,
    /// and an order that did not leave, are struck out here; so is one that IBKR has answered (`orderWasAnswered`).
    func writingDown<Answer: Sendable>(_ slip: DepartureSlip, _ send: nonisolated(nonsending) () async throws -> Answer) async throws -> Answer {
        await writeDownClosing(slip)
        do {
            return try await OrderDeparture.$writeDown.withValue({ [weak self] id in await self?.writeDown(id, slip) }, operation: send)
        } catch {
            // Without an answer the entry stays: the lists tell.
            if case .answerUnknown? = error as? BrokerError { throw error }
            await strikeOut(slip, after: error)
            throw error
        }
    }

    private func writeDown(_ id: String, _ slip: DepartureSlip) async {
        slip.id = id
        trading.writtenDownNow.insert(id)
        let question = slip.question(id)
        do {
            try await accountsDisk.keepOrderQuestion(question, replacing: slip.closingId)
            closingHasLeft(slip)
            slip.closingId = nil
            orderThreads.writtenDown(id, question.told, isChange: question.isChange)
        } catch {
            // It goes all the same: nothing may keep a person from closing a position. The notice does not hold it up either.
            log.failed("write an order down before it leaves", error)
            closingHasLeft(slip)
            Task {
                await tellOfSentOrder(
                    .notWrittenDown, question.told, id: nextGeneratedNotificationId(prefix: "ord"), detail: "sent.fact.notWrittenDown", in: question.account,
                    needsAction: true
                )
            }
        }
    }

    func strikeOut(_ slip: DepartureSlip, after error: (any Error)? = nil) async {
        await strikeOutClosing(slip, after: error)
        guard let id = slip.id else { return }
        await forgetQuestion(id, of: slip.account)
    }

    /// The broker has come back with the order. When IBKR has said something about it, the entry is struck out and its time kept; when not,
    /// both wait for the first word.
    func orderWasAnswered(_ order: Order, _ slip: DepartureSlip) async {
        let question = slip.question(order.id)
        guard order.isUnconfirmed else {
            await noteSentTime(of: order, at: question.sentAt, replaced: question.cancelled ?? [])
            return await strikeOut(slip)
        }
        orderThreads.told("no-word", orderId: order.id, ["isWrittenDown": slip.id != nil])
        guard slip.account == shownAccount else { return }
        trading.withoutWord[order.id] = OrderWithoutWord(question: question)
        trading.writtenDownNow.remove(order.id)
        // The word may have come while the broker was coming back.
        await followOrdersWithoutWord()
    }

    /// Called after every message about orders.
    func followOrdersWithoutWord() async {
        for (id, sent) in trading.withoutWord {
            let open = liveOpenOrders.first { $0.id == id }
            let ended = liveCompletedOrders.first { $0.order.id == id }
            guard let order = open ?? ended?.order, open?.isUnconfirmed != true, trading.withoutWord.removeValue(forKey: id) != nil else { continue }
            if ended?.neverArrived == true {
                if trading.replacedOrders[id] == nil, let gone = sent.question.cancelled, !gone.isEmpty { trading.replacedOrders[id] = gone }
                await tellNeverArrived(order)
                offerAgain(sent.question.draft)
            } else {
                await noteSentTime(of: order, at: sent.question.sentAt, replaced: sent.question.cancelled ?? [])
                if ended?.outcome != .rejected { noteArrivalBesideReview(sent.question.told) }
                // A refusal has a notice of its own.
                if ended?.outcome != .rejected { await notify(.placed, order, id: noticeId(ofSent: id)) }
            }
            await forgetQuestion(id, of: sent.account)
        }
        endQuitQuestionIfAnswered()
    }

    /// The draft of an order that never arrived, unless something else is being written for the same contract.
    private func offerAgain(_ draft: OrderDraft?) {
        guard let draft, activeOrderDraft?.contract.id != draft.contract.id, parkedOrderDraftsByKey[draft.contract.id] == nil else { return }
        parkOrderDraft(draft, key: draft.contract.id)
    }

    // MARK: - What Is Said

    /// One notice for each order: `placed` or `did not reach IBKR` takes the place of `not confirmed yet`.
    func noticeId(ofSent id: String, at moment: Date? = nil) -> String {
        let day = moment.map { SessionSchedule.usEquities.tradeDate(at: $0) } ?? currentTradeDate
        return "sent-\(id)-\(day.yyyymmdd)"
    }

    /// `Buy limit 184.00 × 100 NVDA placed`, or that IBKR has not confirmed it yet.
    func tellSent(_ order: Order) async {
        guard order.isUnconfirmed else { return await notify(.placed, order) }
        // The word came while the broker was coming back, and `followOrdersWithoutWord` has told of it.
        guard order.accountId != shownAccount || trading.withoutWord[order.id] != nil else { return }
        await notify(.unconfirmed, order, id: noticeId(ofSent: order.id), detail: Localizer.english.string("sent.fact.unconfirmed"), isUnread: true)
    }

    /// Nothing was cancelled: IBKR never knew it. It leads to the chart of its symbol, where the order can be written again.
    func tellNeverArrived(_ order: Order) async {
        let id = noticeId(ofSent: order.id)
        // What went for a closing order is gone although the order never arrived.
        let replaced = await takeReplaced(by: order.id)
        guard !notificationEntries.contains(where: { $0.id == id && $0.item.order?.news == .notArrived }) else { return }
        await tellOfSentOrder(
            .notArrived, OrderTicketViewModel.draft(for: order), id: id, detail: "review.fact.orderNotArrived", in: order.accountId, needsAction: false,
            replaced: replaced, orderId: order.id
        )
    }

    func tellOfSentOrder(
        _ news: OrderNotice.News, _ order: OrderDraft?, id: String, detail key: String, in account: AccountNumber, needsAction: Bool,
        replaced: [Order] = [], orderId: String? = nil
    ) async {
        let phrases = TradingPhrases(localizer: .english, now: clock.now)
        let detail = Localizer.english.string(key)
        let notice = order.map { order in
            var notice = OrderNotice(news, order, detail: detail)
            nameGone(replaced, for: order, in: &notice)
            return notice
        }
        let isWithoutStop = notice?.stopsGone != nil
        if news == .notArrived { trading.lastNotArrivedAt = clock.now }
        // An order that never came is as grave as a refused one (A114).
        let isGrave = isWithoutStop || news == .notArrived
        await deliverCategoryNotification(
            preferenceKind: isGrave ? .reject : .order,
            soundCue: isGrave ? .reject : .order,
            owner: .account(account),
            item: NotificationItem(
                id: id,
                timestamp: clock.now,
                kind: .order,
                symbol: order?.contract.symbol,
                title: notice.map(phrases.title(of:)) ?? Localizer.english.string("notifications.fact.answerLost"),
                body: notice.map { phrases.body(of: $0, at: clock.now) } ?? detail,
                destination: news == .notArrived ? "chart" : "orders",
                actionLabel: news == .notArrived ? "Show Chart" : "Show in Orders",
                needsAction: needsAction || isWithoutStop,
                isUnread: true,
                order: notice
            ),
            orderId: orderId
        )
    }

    /// Orders of this contract that are written down and have no answer: a second one like them could buy twice.
    func ordersWithoutWord(for contract: Contract) -> [String] {
        let open = trading.withoutWord.values.map(\.question.told) + trading.unanswered.values.map(\.order)
        return open.compactMap { $0 }.filter { $0.contract.holdingKey == contract.holdingKey }.map(name(of:)).sorted()
    }

    private func name(of order: OrderDraft) -> String { tradingPhrases.titleWithSize(of: order, quantity: Decimal(order.quantity)) }

    /// A review of the same contract was opened while IBKR said nothing about this one. It is there after all: the review says so.
    func noteArrivalBesideReview(_ order: OrderDraft?) {
        guard let order, trading.review?.review.environment.contract.holdingKey == order.contract.holdingKey else { return }
        trading.arrivedBesideReview.append(name(of: order))
    }

    /// Behind the label of an order on the chart, as long as IBKR has not shown it.
    func wayWords(of order: Order) -> String? {
        if order.isUnconfirmed { return localizer.string("sent.tag.unconfirmed") }
        return order.isOnItsWay ? localizer.string("sent.tag.onItsWay") : nil
    }
}

// MARK: - After the Next Start

extension KeelStore {
    /// One line above the pages about the orders that had no answer when Keel ended.
    var foundOrdersBanner: ConnectionBannerState? {
        guard connectionState.isConnected, !trading.found.isEmpty else { return nil }
        let texts = trading.found.map(text(of:))
        let isProblem = trading.found.contains { ![.working, .filled, .ended].contains($0.fate) }
        return .anotherMac(
            title: texts.count == 1 ? texts[0] : localizer.format("sent.found.many", KeelFormat.integer(texts.count)),
            body: texts.count == 1 ? localizer.string(trading.found[0].fate.isOfUnsentClosing ? "closing.found.why" : "sent.found.why") : texts.joined(separator: localizer.language == .simplifiedChinese ? "\u{FF1B}" : "; "),
            isProblem: isProblem, dismissButtonTitle: phraseBook.dismiss
        )
    }

    private func text(of found: FoundOrder) -> String {
        if let unsent = textOfUnsentClosing(found) { return unsent }
        // The words of its line at the bell.
        let order = found.order.map(name(of:)) ?? localizer.string("sent.found.anOrder")
        return localizer.format("sent.found.\(found.isChange ? "change." : "")\(found.fate.rawValue)", order)
    }
}

// MARK: - The Time of Sending

extension KeelStore {
    /// IBKR tells no time with its orders: Keel keeps the moment it sent each, by IBKR's permanent number.
    /// `replaced`: what a closing order has cancelled. It is kept until the order has filled or its end was told (A106).
    func noteSentTime(of order: Order, at moment: Date, replaced: [Order] = []) async {
        peekState.sessionOrderPlacedAtById[order.id] = moment
        guard let permId = order.permId else { return }
        await readSentTimes()
        guard !trading.sentTimes.contains(where: { $0.permId == permId && $0.account == order.accountId }) else { return }
        var time = SentOrderTime(account: order.accountId, clientId: order.clientId, orderId: order.orderId, permId: permId, sentAt: moment)
        if !replaced.isEmpty { time.closing = SentClosing(order: order, replaced: replaced) }
        trading.sentTimes.append(time)
        await saveSentTimes()
        await placeSentTimes()
    }

    func readSentTimes() async {
        guard !trading.areSentTimesRead else { return }
        let accountsDisk = accountsDisk
        guard let kept = (await log.attempt("read when orders were sent") { try await accountsDisk.sentOrderTimes() }), !trading.areSentTimesRead else { return }
        trading.areSentTimesRead = true
        trading.sentTimes = kept + trading.sentTimes
    }

    func saveSentTimes() async {
        // A file that could not be read is not written over.
        guard trading.areSentTimesRead else { return }
        // An order can stand for months; a year and a half is more than IBKR lets one work.
        let oldest = clock.now.addingTimeInterval(-550 * 86_400)
        trading.sentTimes.removeAll { $0.sentAt < oldest }
        let accountsDisk = accountsDisk, times = trading.sentTimes
        await log.attempt("keep when orders were sent") { try await accountsDisk.saveSentOrderTimes(times) }
    }

    /// Gives the orders on show their time. A stop and a target went with their entry.
    func placeSentTimes() async {
        guard !trading.sentTimes.isEmpty, let account = shownAccount else { return }
        let times = Dictionary(trading.sentTimes.filter { $0.account == account }.map { ($0.permId, $0) }) { first, _ in first }
        var parts: [SentOrderTime] = []
        for order in liveOpenOrders + liveCompletedOrders.map(\.order) where peekState.sessionOrderPlacedAtById[order.id] == nil {
            guard let permId = order.permId else { continue }
            if let time = times[permId] {
                peekState.sessionOrderPlacedAtById[order.id] = time.sentAt
            } else if let parentId = order.parentId, parentId != 0,
                      let entry = times.values.filter({ $0.orderId == parentId && $0.clientId == order.clientId }).max(by: { $0.sentAt < $1.sentAt }),
                      order.orderId > parentId, order.orderId - parentId <= 2 {
                peekState.sessionOrderPlacedAtById[order.id] = entry.sentAt
                parts.append(SentOrderTime(account: account, clientId: order.clientId, orderId: order.orderId, permId: permId, sentAt: entry.sentAt))
            }
        }
        guard !parts.isEmpty else { return }
        trading.sentTimes += parts
        await saveSentTimes()
    }
}

// MARK: - Quitting

extension KeelStore {
    /// An order left the review and IBKR has not said a word about it: whoever quits now is asked first. `true` when the question stands on
    /// the screen; behind the lock screen it could not be read.
    public func asksBeforeQuitting() -> Bool {
        guard hasOrderOnItsWay, !isLocked else { return false }
        log.write(.do, "quit", ["result": "refused", "why": "an order is on its way"])
        showQuitQuestion(quitQuestion())
        return true
    }

    /// Names what is on its way: orders, an exercise, and a closing order that waits for its cancels and has not left (A114).
    func quitQuestion() -> ConfirmationAlertOverlay {
        let closings = closingsAtQuitting
        let review = trading.review?.review
        let sending = review?.arming.isSending == true ? review : nil
        let isUnsentClosing = sending?.kind == .close && !closings.isEmpty
        let waiting = trading.withoutWord.values
            .sorted { $0.question.sentAt != $1.question.sentAt ? $0.question.sentAt < $1.question.sentAt : $0.question.id < $1.question.id }
            .map(\.question.told)
        let names = (isUnsentClosing ? [] : [sending?.reviewedDraft]) + waiting
        let exercise = sending?.exercise == nil ? nil : sending?.sentence
        let orders = names.compactMap { $0 }.map { tradingPhrases.titleWithSize(of: $0, quantity: Decimal($0.quantity)) } + [exercise].compactMap(\.self)
        let isExercise = exercise != nil && orders.count == 1
        // Nobody but the closing order: then the sentence about an order on its way would not be true.
        let isOnTheWay = closings.isEmpty || !orders.isEmpty
        let title = !isOnTheWay ? "closing.quit.title" : isExercise ? "closing.quit.exerciseTitle" : "sent.quit.title"
        let text = isExercise ? "closing.quit.exercise" : "sent.quit.text"
        return ConfirmationAlertOverlay(
            kind: .quitWithOrderOnItsWay,
            title: localizer.string(title),
            message: (closings + orders + (isOnTheWay ? [localizer.string(text)] : [])).joined(separator: "\n"),
            buttons: [
                AlertButtonSpec(id: "stay", title: localizer.string("sent.quit.stay"), role: .cancel),
                AlertButtonSpec(id: "quit", title: localizer.string("sent.quit.quit"), role: .destructive)
            ]
        )
    }

    var hasOrderOnItsWay: Bool { !trading.onTheirWay.isEmpty || !trading.withoutWord.isEmpty || !trading.closingsUnderWay.isEmpty }

    /// The answer came while the question stood there: there is nothing to ask any more, and Keel stays open.
    func endQuitQuestionIfAnswered() {
        guard overlays.confirmationAlert?.kind == .quitWithOrderOnItsWay, !hasOrderOnItsWay else { return }
        showQuitQuestion(nil)
    }
}

// MARK: - A Preview Without an Answer

extension KeelStore {
    /// The button beside the sentence.
    public func askPreviewAgain() {
        let act = LoggedAct(log, "ask-preview-again", ["by": "person"]); defer { act.end() }
        trading.review?.askPreviewAgain()
    }

    /// IB Gateway says something again: the preview that got no answer is asked once more, once by itself.
    func askPreviewAgain(after event: BrokerEvent) {
        guard let session = trading.review, session.review.canAskAgain, !session.hasAskedByItself, session.review.environment.gate.isAllowed else { return }
        if case .connectionChanged(let state) = event, !state.isConnected { return }
        session.hasAskedByItself = true
        log.write(.do, "ask-preview-again", ["by": "Keel"])
        session.askPreviewAgain()
    }
}

extension BrokerError {
    /// Nobody said no: the question got no answer, or could not even be asked.
    var isWithoutAnswer: Bool {
        switch self {
        case .notConnected: true
        case .gatewayError(0, let message): message == Localizer.english.string("review.fact.noAnswer")
        default: false
        }
    }
}
