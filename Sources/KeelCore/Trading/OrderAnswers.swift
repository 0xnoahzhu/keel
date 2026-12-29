import Foundation
import KeelDomain
import KeelStorage

// What IBKR says about working orders reaches the person (G01): a cancel that did not go through, a notice about an accepted
// order, a warning about the margin.

/// The cancels that are not settled yet, the note about them, and the latest notice of IBKR about each working order.
struct OrderAnswers: Sendable {
    /// One cancel, or one Cancel All, from the click until every order of it is gone or known to work on.
    struct Question: Sendable {
        let number: Int
        /// The orders as they were when IBKR was asked.
        let orders: [Order]
        let isAll: Bool
        /// Why IBKR refused, by order.
        var reasons: [String: String] = [:]
        /// The connection broke before it was settled: only the lists of the next one tell.
        var isLost = false
        /// IBKR had time enough to answer.
        var isDue = false
        /// The entry is gone, and its parts got the time once more: IBKR cancels them after it (A114).
        var hasWaitedForParts = false

        var account: AccountNumber? { orders.first?.accountId }
    }

    /// The note on show that says which orders still work. It goes when they do.
    struct Note: Sendable {
        let question: Question
        var text: String
    }

    var questions: [Question] = []
    /// The orders that the last Cancel All has counted: a refusal that comes afterwards does not take the place of its note (A106).
    var counted: Set<String> = []
    var note: Note?
    var lastNumber = 0
    var notices: [String: OrderBrokerNotice] = [:]
    /// Notices that were a notification already: IBKR repeats some.
    var toldNotices: Set<String> = []

    /// IBKR confirms a cancel within a second. It does not say when it refuses the cancel of another program's order.
    static let patience: Double = 5

    /// Nothing of it counts any more. The numbers go on: whoever still waits for an answer finds no newer question under his number.
    mutating func forget() {
        self = OrderAnswers(lastNumber: lastNumber)
    }
}

// MARK: - Cancelling

extension KeelStore {
    /// Cancels one order and says so when that does not work.
    func cancelAndTell(id: String) async {
        guard let order = liveOpenOrders.first(where: { $0.id == id && $0.status.isWorking }) else {
            await tellAlreadyEnded(id: id)
            return
        }
        let number = ask(about: [order], isAll: false)
        // What was said about an earlier cancel of this order is old.
        if let note = trading.answers.note, note.question.orders.contains(where: { $0.id == id }), !note.question.isAll { await dismissCancelNote() }
        do {
            try await cancelOrder(id: id, in: order.accountId)
            // A change that waits for its review has nothing to change any more.
            portfolioState.pendingModificationsByOrderId.removeValue(forKey: id)
            startWaiting(for: number)
            tellOfCancel([order])
        } catch {
            await cancelFailed(number, error)
        }
    }

    /// Cancels every order of the account and says how many stay.
    func cancelAllAndTell() async {
        let working = ordersOfCancelAll
        guard let account = shownAccount, !working.isEmpty else { return }
        let number = ask(about: working, isAll: true)
        do {
            try await cancelAllOrders(in: account)
            startWaiting(for: number)
            tellOfCancel(working)
        } catch {
            await cancelFailed(number, error)
        }
    }

    private func ask(about orders: [Order], isAll: Bool) -> Int {
        trading.answers.lastNumber += 1
        let ids = Set(orders.map(\.id))
        // Asked once more: only the last question about an order is answered.
        trading.answers.questions.removeAll { $0.orders.allSatisfy { ids.contains($0.id) } }
        trading.answers.questions.append(OrderAnswers.Question(number: trading.answers.lastNumber, orders: orders, isAll: isAll))
        // Asked for by hand once more: that it goes is what the user wants.
        for id in ids where trading.stopsOfFailedClose[id]?.isOfClosing == false { trading.stopsOfFailedClose[id] = nil }
        return trading.answers.lastNumber
    }

    /// The cancels of a closing order that was not sent: they had left, and are followed like any other (A105).
    func followCancel(of orders: [Order]) {
        let number = ask(about: orders, isAll: false)
        guard connectionState.isConnected, let place = trading.answers.questions.firstIndex(where: { $0.number == number }) else {
            if let place = trading.answers.questions.firstIndex(where: { $0.number == number }) { trading.answers.questions[place].isLost = true }
            return
        }
        // Keel has waited for the answer already.
        trading.answers.questions[place].isDue = true
    }

    private func startWaiting(for number: Int) {
        let clock = clock
        Task { @MainActor [weak self] in
            guard (try? await clock.sleep(for: .seconds(OrderAnswers.patience))) != nil, let self,
                  let place = trading.answers.questions.firstIndex(where: { $0.number == number }) else { return }
            trading.answers.questions[place].isDue = true
            await followCancels(listsAreNew: false)
            bumpVersion()
        }
    }

    /// The cancel did not even leave, or IBKR refused it on the spot.
    private func cancelFailed(_ number: Int, _ error: any Error) async {
        guard let place = trading.answers.questions.firstIndex(where: { $0.number == number }) else { return }
        if case .blocked(let gate)? = error as? KeelStoreOrderGateError {
            trading.answers.questions.remove(at: place)
            raiseTradeGateDeniedAlert(gate)
            return
        }
        if case .anotherAccount? = error as? BrokerError {
            // IB Gateway is in another account already. Keel is about to follow, and then says that nobody knows (`leave(for:)`).
            trading.answers.questions[place].isLost = true
            return
        }
        if (error as? BrokerError) == .notConnected || !connectionState.isConnected {
            // How far it came is not known.
            trading.answers.questions[place].isLost = true
            await postCancelNote(about: trading.answers.questions[place], left: trading.answers.questions[place].orders)
            return
        }
        let question = trading.answers.questions.remove(at: place)
        guard let account = question.account, await readOrders(of: account) else { return }
        let left = question.orders.compactMap { workingOrder($0.id) }
        guard !left.isEmpty else {
            if let first = question.orders.first, !question.isAll { await tellAlreadyEnded(id: first.id) }
            return
        }
        trading.cancelsSent.subtract(left.map(\.id))
        await unmarkHandCancelAsked(for: Set(left.map(\.id)))
        await postCancelNote(about: question, left: left, because: words(for: error))
    }

    /// IBKR refused a cancel after it had seemed to take it. The lists were read since: the order works, or it ended meanwhile.
    func cancelWasRefused(orderId: String, reason: String, in account: AccountNumber) async {
        guard await readOrders(of: account) else { return }
        if let order = workingOrder(orderId) {
            if let place = trading.answers.questions.firstIndex(where: { $0.orders.contains { $0.id == orderId } }) {
                trading.answers.questions[place].reasons[orderId] = reason
                // Of a Cancel All the note counts; the reason stands with its order.
                if trading.answers.questions[place].isAll { await notifyStillWorking(order, reason: reason) }
            } else {
                await notifyStillWorking(order, reason: reason)
            }
            return
        }
        guard let ended = liveCompletedOrders.first(where: { $0.order.id == orderId }) else { return }
        guard ended.outcome == .filled else { return await notifyEndOfOrder(id: orderId) }
        await notify(
            .cancelRefused, ended.order, tellsOrder: false, detail: Localizer.english.string("cancel.fact.hadFilled"), isUnread: true
        )
        // The note of a Cancel All counts it with the others.
        guard !trading.answers.counted.contains(orderId),
              !trading.answers.questions.contains(where: { $0.isAll && $0.orders.contains { $0.id == orderId } }) else { return }
        await postCancelNote(localizer.format("cancel.note.filled", name(of: ended.order)), kind: .info, in: account)
    }

    private func notifyStillWorking(_ order: Order, reason: String?, neverArrived: Bool = false) async {
        // It works on, as far as anybody knows. IBKR can confirm the cancel later all the same, and whoever has read this counts on the
        // stop: it is followed until it is clear what became of it (A216).
        if trading.stopsOfFailedClose[order.id] == nil, order.isProtectiveStopOrder {
            trading.stopsOfFailedClose[order.id] = StopOfAFailedClose(order: order, isOfClosing: false)
        }
        trading.stopsOfFailedClose[order.id]?.wasSaidToWork = true
        trading.cancelsSent.remove(order.id)
        for (id, closing) in trading.closingsOnTheDisk where closing.replaced.contains(order.id) { await noteQuestionWasTold(id, of: closing.account) }
        if order.isProtectiveStopOrder, !trading.closingsOnTheDisk.values.contains(where: { $0.replaced.contains(order.id) }) {
            await noteHandCancelAsked(for: [order])
        }
        let english = Localizer.english
        await notify(
            .cancelRefused, order, tellsOrder: false,
            detail: english.string(neverArrived ? "cancel.fact.notArrived" : "cancel.fact.stillWorking"),
            brokerWords: reason, isUnread: true
        )
    }

    /// Called after every message about orders or the connection: settles what is settled, and keeps the note true.
    func followOrderAnswers(after event: BrokerEvent) async {
        if !trading.stopsOfFailedClose.isEmpty {
            await followStopsThatMayGo()
            await forgetSettledClosings()
        }
        switch event {
        case .connectionChanged, .orderUpdated, .orderRejected, .orderCancelled, .orderCancelRefused:
            await followCancels(listsAreNew: false)
        case .ordersSnapshot:
            await followCancels(listsAreNew: true)
        default: return
        }
        await followOrdersWithoutWord()
        await placeSentTimes()
        var listsAreNew = false
        if case .ordersSnapshot = event { listsAreNew = true }
        await followClosingOrders(listsAreNew: listsAreNew)
        await followStopsGone()
        await forgetSettledClosings()
        await followWatchedStops()
        dropChangesInForce()
        await followPartsOfAnotherSize()
        if !trading.answers.notices.isEmpty {
            let working = Set(liveOpenOrders.filter(\.status.isWorking).map(\.id))
            trading.answers.notices = trading.answers.notices.filter { working.contains($0.key) }
        }
    }

    private func followCancels(listsAreNew: Bool) async {
        for question in trading.answers.questions {
            guard let place = trading.answers.questions.firstIndex(where: { $0.number == question.number }) else { continue }
            let left = question.orders.compactMap { workingOrder($0.id) }
            guard connectionState.isConnected else {
                if !question.isLost, !left.isEmpty {
                    trading.answers.questions[place].isLost = true
                    await postCancelNote(about: trading.answers.questions[place], left: left)
                }
                continue
            }
            if question.isLost, !listsAreNew { continue }
            guard !left.isEmpty else {
                trading.answers.questions.remove(at: place)
                if question.isLost { await tellEndsAfterOutage(of: question) }
                if question.isAll { await tellAllCancelled(question) }
                continue
            }
            let isWaiting = left.contains { $0.status == .pendingCancel || $0.status == .preCancelled }
            if question.isLost {
                trading.answers.questions[place].isLost = false
                if isWaiting {
                    // IBKR has the cancel. It is an open question like any other again.
                    trading.answers.questions[place].isDue = false
                    if trading.answers.note?.question.number == question.number { await dismissCancelNote() }
                    startWaiting(for: question.number)
                    continue
                }
                trading.answers.questions.remove(at: place)
                await tellEndsAfterOutage(of: question)
                for order in left { await notifyStillWorking(order, reason: nil, neverArrived: true) }
                await postCancelNote(about: trading.answers.settled(question), left: left, atBell: question.isAll ? .unread : .already)
                continue
            }
            if question.isDue, !question.hasWaitedForParts, left.count < question.orders.count,
               left.allSatisfy({ OrderWaitingReason.hasChildHold($0.whyHeld) && question.reasons[$0.id] == nil }) {
                trading.answers.questions[place].hasWaitedForParts = true
                trading.answers.questions[place].isDue = false
                startWaiting(for: question.number)
                continue
            }
            let isAnswered = left.allSatisfy { question.reasons[$0.id] != nil }
            guard isAnswered || question.isDue && (question.isAll || !isWaiting) else { continue }
            trading.answers.questions.remove(at: place)
            let told = left.filter { $0.status != .pendingCancel && (!question.isAll || question.reasons[$0.id] == nil) }
            for order in told { await notifyStillWorking(order, reason: question.reasons[order.id]) }
            // The entry of the order says it all. The note of a Cancel All counts, which is something else.
            await postCancelNote(
                about: question, left: left, because: sharedReason(of: left, in: question),
                atBell: !question.isAll && told.count == left.count ? .already : .unread
            )
        }
        await followCancelNote()
    }

    /// Nothing of a Cancel All works any more. The note says so in place of an older one, which may no longer be true (A87).
    private func tellAllCancelled(_ question: OrderAnswers.Question) async {
        guard let account = question.account else { return }
        trading.answers.counted = Set(question.orders.map(\.id))
        // The last word about an order can be faster than the list that tells how much of it filled.
        guard await readOrders(of: account) else {
            let note = question.orders.count == 1
                ? localizer.string("became.all.noneOne")
                : localizer.format("became.all.none", KeelFormat.integer(question.orders.count))
            await postCancelNote(note, kind: .info, in: account)
            return
        }
        let ended = question.orders.compactMap { order in liveCompletedOrders.first { $0.order.id == order.id } }
        let filled = ended.count { $0.outcome == .filled }
        let inPart = ended.filter { $0.outcome != .filled && OrderTally($0.order).isInPart }.map(\.order)
        let part: String? = switch inPart.count {
        case 0: nil
        case 1:
            localizer.format(
                "became.all.part", KeelFormat.quantity(inPart[0].filledQuantity), KeelFormat.quantity(inPart[0].totalQuantity), name(of: inPart[0])
            )
        default: localizer.format("became.all.partMany", KeelFormat.integer(inPart.count))
        }
        let cancelled = question.orders.count - filled
        let what = cancelled == 1 ? localizer.string("cancel.note.allDoneOne")
            : localizer.format("cancel.note.allDone", KeelFormat.integer(cancelled))
        let rest = filled == 0 ? nil : filled == 1 ? localizer.string("cancel.note.allFilledOne")
            : localizer.format("cancel.note.allFilled", KeelFormat.integer(filled))
        await postCancelNote(
            answerPhrases.together([what, rest, part].compactMap(\.self), isFullWidth: localizer.language == .simplifiedChinese),
            kind: .info, in: question.account
        )
    }

    /// The new connection brought the lists and not the news: what ended while Keel was away is told here.
    private func tellEndsAfterOutage(of question: OrderAnswers.Question) async {
        for order in question.orders { await notifyEndOfOrder(id: order.id) }
    }

    /// The note claims that orders still work. It counts anew when one of them ends, and goes with the last.
    private func followCancelNote() async {
        guard let note = trading.answers.note else { return }
        guard undoSnapshot.note(for: Self.orderNotes)?.text == note.text else {
            trading.answers.note = nil
            return
        }
        let left = note.question.orders.compactMap { workingOrder($0.id) }
        guard !left.isEmpty else { return await dismissCancelNote() }
        guard note.question.isAll, !note.question.isLost else { return }
        let reason = sharedReason(of: left, in: note.question)
        guard text(about: note.question, left: left, because: reason) != note.text,
              text(about: note.question, left: left, because: nil) != note.text else { return }
        await postCancelNote(about: note.question, left: left, because: reason)
    }

    // MARK: - The Words

    private func text(about question: OrderAnswers.Question, left: [Order], because reason: String?) -> String {
        let count = KeelFormat.integer(left.count)
        let first = left.first.map(name(of:)) ?? ""
        if question.isLost {
            return question.isAll && left.count > 1
                ? localizer.format("cancel.note.unknownMany", count) : localizer.format("cancel.note.unknownOne", first)
        }
        let what: String
        if question.isAll {
            let total = KeelFormat.integer(question.orders.count)
            what = left.count == 1
                ? localizer.format("cancel.note.allOne", total, first) : localizer.format("cancel.note.allMany", count, total)
        } else {
            what = localizer.format("cancel.note.refused", first)
        }
        let end = question.isAll ? nil : localizer.string("cancel.fact.stillWorking")
        return answerPhrases.together([what, reason, end].compactMap(\.self), isFullWidth: localizer.language == .simplifiedChinese)
    }

    /// The reason, when it is the same for every order that is left. Otherwise each stands in the notification of its order.
    private func sharedReason(of left: [Order], in question: OrderAnswers.Question) -> String? {
        let reasons = Set(left.map { question.reasons[$0.id] })
        return reasons.count == 1 ? reasons.first?.map(ibkrSays) : nil
    }

    private func postCancelNote(
        about question: OrderAnswers.Question, left: [Order], because reason: String? = nil, atBell: InlineNoteAtBell = .unread
    ) async {
        let words = text(about: question, left: left, because: reason)
        guard await postCancelNote(words, kind: .warning, in: question.account, atBell: atBell) else { return }
        trading.answers.note = OrderAnswers.Note(question: question, text: words)
    }

    /// `false` when Keel has gone to another account meanwhile: the note says nothing there.
    @discardableResult
    private func postCancelNote(_ text: String, kind: InlineNoteKind, in account: AccountNumber?, atBell: InlineNoteAtBell = .unread) async -> Bool {
        guard account == shownAccount else { return false }
        trading.answers.note = nil
        await undoStack.postNote(in: Self.orderNotes, text: text, kind: kind, atBell: atBell)
        await refreshTradingNotes()
        return account == shownAccount
    }

    private func dismissCancelNote() async {
        trading.answers.note = nil
        await undoStack.dismissNote(in: Self.orderNotes)
        await refreshTradingNotes()
    }

    /// The order was gone before the cancel was even sent.
    private func tellAlreadyEnded(id: String) async {
        guard let ended = liveCompletedOrders.first(where: { $0.order.id == id }) else { return }
        let key = ended.outcome == .filled ? "cancel.note.filled" : "cancel.note.ended"
        let words = [localizer.format(key, name(of: ended.order)), OrderTally(ended.order).hadFilled(localizer)].compactMap(\.self)
        await postCancelNote(
            answerPhrases.together(words, isFullWidth: localizer.language == .simplifiedChinese), kind: .info, in: ended.order.accountId
        )
    }

    /// IBKR's own words are marked as such; a reason of Keel's is a sentence in the user's language.
    private func words(for error: any Error) -> String {
        switch error as? BrokerError {
        case .gatewayError(let code, let message)? where code != 0: ibkrSays(message)
        case .orderRejected(_, let reason)?: ibkrSays(reason)
        default: OrderReviewViewModel.message(for: error, phrases: answerPhrases)
        }
    }

    private func ibkrSays(_ reason: String) -> String {
        localizer.format("notifications.order.ibkrSaid", TradingPhrases.withStop(reason))
    }

    private var answerPhrases: TradingPhrases { TradingPhrases(localizer: localizer, now: clock.now) }

    private func name(of order: Order) -> String { OrderReviewViewModel.name(of: order, phrases: answerPhrases) }

    /// The lines of the question before Cancel All: each order by name, the last ones of a long list by their number.
    func namesOfOrders(_ orders: [Order]) -> [String] {
        let most = 12
        let shown = orders.count <= most ? orders : Array(orders.prefix(most - 1))
        let rest = orders.count - shown.count
        return shown.map(name(of:)) + (rest == 0 ? [] : [localizer.format("review.cancelAlert.more", KeelFormat.integer(rest))])
    }

    /// Short plain labels for open orders that Keel does not show (`A230`), capped so the confirmation alert stays readable.
    func namesOfUnshownOrders(_ orders: [UnshownOrder]) -> [String] {
        let most = 6
        let shown = orders.count <= most ? orders : Array(orders.prefix(most - 1))
        let rest = orders.count - shown.count
        return shown.map { CancelOrderAlerts.unshownLabel(for: $0, localizer: localizer) }
            + (rest == 0 ? [] : [localizer.format("review.cancelAlert.more", KeelFormat.integer(rest))])
    }

    /// The orders whose cancel nobody has confirmed or refused yet.
    var ordersWithOpenCancel: [Order] {
        let ids = Set(trading.answers.questions.flatMap { question in question.orders.map(\.id).filter { question.reasons[$0] == nil } })
        return liveOpenOrders.filter { ids.contains($0.id) && $0.status.isWorking }
    }

    /// Whether a cancel of this order has just left, and its answer is still waited for.
    func awaitsCancel(of id: String) -> Bool {
        trading.answers.questions.contains { question in
            !question.isDue && !question.isLost && question.reasons[id] == nil && question.orders.contains { $0.id == id }
        }
    }

    private func workingOrder(_ id: String) -> Order? { liveOpenOrders.first { $0.id == id && $0.status.isWorking } }

    /// Why a working order cannot be cancelled by itself. `nil` when it can.
    public func reasonNotToCancel(orderId: String) -> String? {
        guard let order = liveOpenOrders.first(where: { $0.id == orderId }) else { return nil }
        let check = canOrderBeCancelled(order)
        return check.allowed ? nil : check.reason
    }
}

extension OrderAnswers {
    /// The question without its doubt: the lists have told.
    func settled(_ question: Question) -> Question {
        var question = question
        question.isLost = false
        return question
    }
}

// MARK: - Notices and Warnings

extension KeelStore {
    /// IBKR says something about an order that it accepted. The order keeps the latest, and each is told once.
    func orderNoticeCame(orderId: String, code: Int, message: String, in account: AccountNumber) async {
        // The notice can be faster than the order.
        if workingOrder(orderId) == nil { guard await readOrders(of: account) else { return } }
        let working = workingOrder(orderId)
        guard let order = working ?? liveCompletedOrders.first(where: { $0.order.id == orderId })?.order else { return }
        let notice = OrderBrokerNotice(code: code, message: message)
        guard !notice.message.isEmpty, !notice.repeatsWhat(order, waitsForAt: clock.now) else { return }
        if working != nil { trading.answers.notices[orderId] = notice }
        guard trading.answers.toldNotices.insert("\(orderId) \(notice.message)").inserted else { return }
        await notify(.message, order, tellsOrder: false, brokerWords: notice.message, isUnread: true)
    }

    /// The order that a refused stop or target waited for, as long as it can still open a position or has opened one.
    func entry(behind order: Order) -> Order? {
        guard let parentId = order.parentId, parentId != 0 else { return nil }
        let entry = (liveOpenOrders + liveCompletedOrders.map(\.order)).first {
            $0.orderId == parentId && $0.clientId == order.clientId && $0.contract.holdingKey == order.contract.holdingKey
        }
        return entry.flatMap { $0.status.isWorking || $0.filledQuantity > 0 ? $0 : nil }
    }

    /// `held`: how many contracts the account had when it was sent.
    @discardableResult
    func noteSentExercise(_ request: OptionExerciseRequest, held: Decimal?) async -> SentExercise {
        let sent = SentExercise(request: request, sentAt: clock.now, held: held)
        trading.sentExercises.append(sent)
        await readSentExercises()
        await saveSentExercises()
        bumpVersionOncePerMessage()
        return sent
    }

    /// It was refused, or did not leave.
    func forgetSentExercise(_ sent: SentExercise) async {
        guard let place = trading.sentExercises.lastIndex(of: sent) else { return }
        trading.sentExercises.remove(at: place)
        await saveSentExercises()
        bumpVersionOncePerMessage()
    }

    /// The bell has said that nobody knows whether it arrived: another account at IB Gateway does not say it once more (A114).
    func noteToldAsLost(_ sent: SentExercise) async {
        guard let place = trading.sentExercises.lastIndex(of: sent) else { return }
        trading.sentExercises[place].isToldAsLost = true
        await saveSentExercises()
    }

    /// Those of an earlier run, of every account: the next review counts them. From then on the list of this run is the one that holds.
    func readSentExercises() async {
        guard !trading.areSentExercisesRead else { return }
        let accountsDisk = accountsDisk
        guard let kept = (await log.attempt("read the exercises that were sent") { try await accountsDisk.sentExercises() }),
              !trading.areSentExercisesRead else { return }
        trading.areSentExercisesRead = true
        // One that was sent while the file was read stands behind those of the file.
        trading.sentExercises = kept.filter { !$0.isOver(at: clock.now) } + trading.sentExercises
    }

    private func saveSentExercises() async {
        // A file that could not be read is not written over.
        guard trading.areSentExercisesRead else { return }
        trading.sentExercises.removeAll { $0.isOver(at: clock.now) }
        let accountsDisk = accountsDisk, list = trading.sentExercises
        await log.attempt("keep the exercises that were sent") { try await accountsDisk.saveSentExercises(list) }
    }

    /// The exercises of `account` that IBKR has not worked on yet, as far as Keel can know. `heldNow` tells its position in a contract.
    func openExercises(of account: AccountNumber?, heldNow: (Contract) -> Decimal?) -> [SentExercise] {
        trading.sentExercises.filter { $0.request.accountId == account && $0.isOpen(at: clock.now, heldNow: heldNow($0.request.contract)) }
    }

    /// IB Gateway was signed in to another account: a refusal of these cannot reach Keel any more. Each is told once in the account it is of.
    func tellOfLeftExercises(_ list: [SentExercise]) async {
        guard !list.isEmpty else { return }
        let english = Localizer.english
        for sent in list where !sent.isToldAsLost {
            if let place = trading.sentExercises.firstIndex(of: sent) { trading.sentExercises[place].isToldAsLost = true }
            let exercise = sent.request
            await deliverCategoryNotification(
                preferenceKind: .order,
                soundCue: .order,
                owner: .account(exercise.accountId),
                item: NotificationItem(
                    id: nextGeneratedNotificationId(prefix: "ex"),
                    timestamp: clock.now,
                    kind: .order,
                    symbol: exercise.contract.symbol,
                    title: english.format("notifications.fact.\(exercise.action == .lapse ? "lapse" : "exercise")Lost", exercise.name),
                    body: english.string("notifications.fact.exerciseLeft"),
                    destination: "positions",
                    actionLabel: "Show in Positions",
                    needsAction: true,
                    isUnread: true
                )
            )
        }
        await saveSentExercises()
    }

    /// IBKR says something about an exercise that was sent: a refusal can come long after it was told as sent.
    func exerciseWasAnswered(
        _ exercise: OptionExerciseRequest, code: Int, message: String, isRefused: Bool, in account: AccountNumber
    ) async {
        if isRefused {
            if let place = trading.sentExercises.lastIndex(where: { $0.request == exercise }) { trading.sentExercises.remove(at: place) }
            await saveSentExercises()
            if account == shownAccount {
                let spokenName = "\(KeelFormat.integer(exercise.quantity)) \(answerPhrases.contractLabel(exercise.contract))"
                // In place of the note that it was sent.
                await postTradingNote(
                    localizer.format(exercise.action == .lapse ? "exercise.note.lapseRefused" : "exercise.note.refused", spokenName),
                    in: Self.orderNotes, kind: .warning, atBell: .already
                )
            }
        }
        let english = Localizer.english
        let name = exercise.name
        let isLapse = exercise.action == .lapse
        await deliverCategoryNotification(
            preferenceKind: isRefused ? .reject : .order,
            soundCue: isRefused ? .reject : .order,
            owner: .account(account),
            item: NotificationItem(
                id: nextGeneratedNotificationId(prefix: "ex"),
                timestamp: clock.now,
                kind: isRefused ? .reject : .order,
                symbol: exercise.contract.symbol,
                title: isRefused
                    ? english.slotted("notifications.text.\(isLapse ? "lapse" : "exercise")Refused", ["sym": name])
                    : english.format("notifications.fact.\(isLapse ? "lapse" : "exercise")Words", name),
                body: "IBKR: \(TradingPhrases.withStop(message))",
                actionGuidance: isRefused ? english.string("notifications.fact.live.exerciseRefused") : "",
                destination: "positions",
                actionLabel: "Show in Positions",
                needsAction: isRefused,
                isUnread: true,
                brokerWrote: .body
            )
        )
    }

    /// Each warning IBKR sends about the margin of the account is one notification, in IBKR's words.
    func marginWarningCame(_ message: String, of account: AccountNumber, at moment: Date) async {
        await deliverCategoryNotification(
            preferenceKind: .marginWarning,
            soundCue: .marginWarning,
            owner: .account(account),
            item: NotificationItem(
                id: nextGeneratedNotificationId(prefix: "margin"),
                timestamp: moment,
                kind: .system,
                title: Localizer.english.string("notifications.fact.marginWarning"),
                body: message.trimmingCharacters(in: .whitespacesAndNewlines),
                needsAction: true,
                isUnread: true,
                brokerWrote: .body
            )
        )
    }

    /// What to do about a rejection. Only a reason that speaks of margin is helped by a smaller size.
    static func adviceAfterRejection(_ reason: String) -> String {
        let isAboutMargin = ["margin", "equity", "buying power"].contains { reason.localizedCaseInsensitiveContains($0) }
        return Localizer.english.string(isAboutMargin ? "notifications.fact.live.reduceSize" : "notifications.fact.live.changeOrder")
    }
}

extension OptionExerciseRequest {
    /// `"2 NVDA Dec 18 180 C"`.
    var name: String { "\(KeelFormat.integer(quantity)) \(contract.displayLabel)" }
}
