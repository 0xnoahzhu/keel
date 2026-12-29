import Foundation
import KeelDomain
import KeelStorage

// A closing order that cancels others first (`PLAN.md` A114, point 1): between the first cancel and the sale the position may already stand
// without its stop. The disk knows of it before the first cancel leaves, the question at quitting says what is really on its way, and the
// next start tells what became of it.

extension OrderQuestion {
    /// The name of a closing order that has no number yet: Keel gives it, no broker knows it.
    static func newClosingId() -> String { "closing-\(UUID().uuidString)" }

    /// The orders that go for it are being cancelled, and the closing order itself has not left.
    var isClosingUnderWay: Bool { id.hasPrefix("closing-") }
}

/// A closing order that was not sent, whose cancels nobody has answered yet: it stays on the disk until they are.
struct ClosingOnTheDisk: Sendable {
    let account: AccountNumber
    let replaced: Set<String>
}

extension KeelStore {
    // MARK: - Written Down

    /// Before the first cancel leaves. Without an order to cancel nothing can be lost before the closing order has a name.
    func writeDownClosing(_ slip: DepartureSlip) async {
        let id = OrderQuestion.newClosingId()
        let question = slip.question(id)
        guard case .order = question.message, question.cancelled?.isEmpty == false else { return }
        slip.closingId = id
        trading.writtenDownNow.insert(id)
        trading.closingsUnderWay[id] = question
        // The open sheet can be left from now on.
        bumpVersion()
        do {
            try await accountsDisk.keepOrderQuestion(question)
            log.write(.order, "closing-written-down", ["symbol": question.told?.contract.symbol, "cancels": question.cancelled?.count])
        } catch {
            // The position can be closed all the same. The entry with the number of the order comes next, and tells when the disk refuses it too.
            log.failed("write a closing order down before its first cancel", error)
        }
    }

    /// The closing order has its number and leaves: from here on it is an order on its way like any other.
    func closingHasLeft(_ slip: DepartureSlip) {
        guard let id = slip.closingId else { return }
        trading.closingsUnderWay[id] = nil
        renewQuitQuestion()
        bumpVersion()
    }

    /// It did not leave, or IBKR has answered it. When a cancel is still without an answer, the entry waits for it: the open sheet or the
    /// bell tells of its end only as long as Keel runs.
    func strikeOutClosing(_ slip: DepartureSlip, after error: (any Error)? = nil) async {
        guard let id = slip.closingId else { return }
        slip.closingId = nil
        let replaced = trading.closingsUnderWay.removeValue(forKey: id)?.cancelled ?? []
        if case .closeStopped(_, nil, let cancelled)? = error as? BrokerError {
            let open = Set(replaced.map(\.id)).subtracting(cancelled.map(\.id))
            if !open.isEmpty {
                // An earlier try at the same orders has nothing more to tell than this one.
                for (former, closing) in trading.closingsOnTheDisk where closing.account == slip.account && closing.replaced.isSubset(of: open) {
                    trading.closingsOnTheDisk[former] = nil
                    await forgetQuestion(former, of: closing.account)
                }
                trading.closingsOnTheDisk[id] = ClosingOnTheDisk(account: slip.account, replaced: open)
                return
            }
        }
        await forgetQuestion(id, of: slip.account)
    }

    /// Called after every message about orders: a closing order whose cancels are all answered has been told.
    func forgetSettledClosings() async {
        // The review that has just failed names its open cancels a moment after it has failed.
        guard !trading.closingsOnTheDisk.isEmpty, trading.onTheirWay.isEmpty else { return }
        for (id, closing) in trading.closingsOnTheDisk
        where closing.account == shownAccount && !closing.replaced.contains(where: { trading.stopsOfFailedClose[$0] != nil }) {
            trading.closingsOnTheDisk[id] = nil
            await forgetQuestion(id, of: closing.account)
        }
    }

    // MARK: - After the Next Start

    /// The closing orders that Keel had not sent when it ended. The lists of IBKR say which of their orders went.
    func findUnsentClosings(_ closings: [OrderQuestion], in account: AccountNumber) {
        let new = closings.filter { trading.closingsLookedFor.insert($0.id).inserted }
        guard !new.isEmpty else { return }
        let clock = clock
        Task { @MainActor [weak self] in
            var left = new
            var hasWaited = false
            while !left.isEmpty {
                guard let self else { return }
                guard account == shownAccount, connectionState.accountId == account, isStarted else {
                    // The next connection asks again.
                    return trading.closingsLookedFor.subtract(left.map(\.id))
                }
                var open: [OrderQuestion] = []
                for closing in left where await !tellUnsentClosing(closing, hasWaited: hasWaited) { open.append(closing) }
                left = open
                await refreshT17NotificationsAndUndo()
                bumpVersion()
                guard !left.isEmpty else { return }
                do { try await clock.sleep(for: .seconds(OrderAnswers.patience)) } catch { return }
                if account == shownAccount, connectionState.accountId == account { _ = await readOrders(of: account) }
                hasWaited = true
            }
        }
    }

    /// `false` while the lists cannot tell yet.
    private func tellUnsentClosing(_ closing: OrderQuestion, hasWaited: Bool) async -> Bool {
        guard let order = closing.told, let replaced = closing.cancelled, areOrdersKnown, arePositionsKnown,
              let isWithoutStop = isHeldWithoutStop(order.contract, exit: order.side) else {
            guard closing.told != nil else {
                await forgetQuestion(closing.id, of: closing.account)
                return true
            }
            return false
        }
        // The ids of orders are given anew after a start: the permanent number tells, or the number and the client.
        func isIt(_ order: Order, _ kept: Order) -> Bool {
            if let permId = order.permId, let known = kept.permId { return permId == known }
            return order.orderId == kept.orderId && order.clientId == kept.clientId && order.contract.holdingKey == kept.contract.holdingKey
        }
        let ended = liveCompletedOrders.map(\.order)
        // The disk can have refused the number of the closing order: when IBKR has one, it did leave.
        func isTheClosing(_ other: Order, _ moment: Date?) -> Bool {
            other.orderRef == OrderReviewViewModel.closingReference && other.contract.holdingKey == order.contract.holdingKey && other.side == order.side
                && (moment.map { $0 >= closing.sentAt.addingTimeInterval(-1) } ?? true)
        }
        let hasLeft = liveOpenOrders.contains { isTheClosing($0, peekState.sessionOrderPlacedAtById[$0.id]) }
            || liveCompletedOrders.contains { isTheClosing($0.order, $0.completedAt) }
        let working = replaced.filter { kept in liveOpenOrders.contains { isIt($0, kept) && $0.status.isWorking } }
        let gone = replaced.filter { kept in !working.contains { $0.id == kept.id } }
        // A cancel that was on its way, and the finished orders, can come some moments after the open ones.
        let wasTold = closing.wasToldAsLost == true
        if !hasLeft, !hasWaited, !working.isEmpty && !wasTold || gone.contains(where: { kept in !ended.contains { isIt($0, kept) } }) { return false }
        let isHeld = isHeld(order.contract, exit: order.side)
        log.write(.order, "closing-not-sent", [
            "symbol": order.contract.symbol, "gone": gone.count, "working": working.count, "isHeld": isHeld, "hasLeft": hasLeft
        ])
        if !hasLeft, isHeld, wasTold {
            // The run before has said that it was not sent and that its orders still work. New is only a stop that went meanwhile.
            // One that ran until its own time was over did what it was to do; one that filled has told of itself.
            func end(of stop: Order) -> CompletedOrder? { liveCompletedOrders.first { isIt($0.order, stop) } }
            let stop = gone.first {
                $0.side == order.side && $0.isProtectiveStopOrder && end(of: $0)?.outcome != .expired && end(of: $0)?.outcome != .filled
            }
            if isWithoutStop, let stop {
                let words = end(of: stop) == nil ? CompletedOrder.endedUnseenText : ""
                let ended = CompletedOrder(order: stop, completedAt: clock.now, outcome: .cancelled, statusText: words)
                trading.stopsOfFailedClose[stop.id] = StopOfAFailedClose(order: stop, wasSaidToWork: true, end: (ended, "ord-end-\(closing.id)", clock.now))
                _ = await tellEndAfterFailedClose(ended, id: "ord-end-\(closing.id)")
            }
        } else if !hasLeft, isHeld {
            let isUnprotected = isWithoutStop && gone.contains { $0.side == order.side && $0.isProtectiveStopOrder }
            trading.found.append(FoundOrder(unsent: order, gone: gone, fate: isUnprotected ? .notSentNoStop : .notSent))
            await tellOfSentOrder(
                .notArrived, order, id: "sent-\(closing.id)", detail: working.isEmpty ? "closing.fact.notSent" : "closing.fact.notSentStillWork",
                in: closing.account, needsAction: true, replaced: gone
            )
        }
        let left = hasLeft || !isHeld ? [] : liveOpenOrders.filter { open in working.contains { isIt(open, $0) } }
        guard left.isEmpty else {
            // They were to be cancelled, and IBKR can still do it: they are followed as in the run before (A216).
            for order in left { trading.stopsOfFailedClose[order.id] = StopOfAFailedClose(order: order, wasSaidToWork: true) }
            trading.closingsOnTheDisk[closing.id] = ClosingOnTheDisk(account: closing.account, replaced: Set(left.map(\.id)))
            if !wasTold { await noteQuestionWasTold(closing.id, of: closing.account) }
            return true
        }
        await forgetQuestion(closing.id, of: closing.account)
        return true
    }

    /// `MSFT was not closed: Keel ended before the closing order left. Cancelled: Sell stop 443.02 × 120 MSFT. The position has no stop.`
    func textOfUnsentClosing(_ found: FoundOrder) -> String? {
        guard found.fate == .notSent || found.fate == .notSentNoStop, let order = found.order else { return nil }
        let phrases = TradingPhrases(localizer: localizer, now: clock.now)
        return phrases.together([
            localizer.format("closing.found.notSent", phrases.contractLabel(order.contract)),
            found.gone.isEmpty ? nil : localizer.format(
                "closing.found.cancelled", localizer.sentenceList(found.gone.map { OrderReviewViewModel.name(of: $0, phrases: phrases) })
            ),
            found.fate == .notSentNoStop ? localizer.string("close.fact.noStopNow") : nil
        ].compactMap(\.self), isFullWidth: localizer.language == .simplifiedChinese)
    }

    // MARK: - Quitting

    /// What the question at quitting says about closing orders that wait for their cancels: nothing of the sale has left yet.
    var closingsAtQuitting: [String] {
        let phrases = TradingPhrases(localizer: localizer, now: clock.now)
        return trading.closingsUnderWay.values.sorted { $0.sentAt < $1.sentAt }.compactMap { closing in
            guard let order = closing.told, let replaced = closing.cancelled else { return nil }
            let working = replaced.filter { kept in liveOpenOrders.contains { $0.id == kept.id && $0.status.isWorking } }
            let hasStop = replaced.contains { $0.side == order.side && $0.isProtectiveStopOrder }
            return phrases.together([
                localizer.format("closing.quit.notSent", tradingPhrases.titleWithSize(of: order, quantity: Decimal(order.quantity))),
                localizer.format(
                    working.isEmpty ? "closing.quit.cancelled" : "closing.quit.cancelling",
                    localizer.sentenceList((working.isEmpty ? replaced : working).map { OrderReviewViewModel.name(of: $0, phrases: phrases) })
                ),
                localizer.string(hasStop ? "closing.quit.textStop" : "closing.quit.text")
            ], isFullWidth: localizer.language == .simplifiedChinese)
        }
    }

    /// The question stands there and what it says has changed: the closing order has left meanwhile.
    func renewQuitQuestion() {
        guard overlays.confirmationAlert?.kind == .quitWithOrderOnItsWay, hasOrderOnItsWay else { return }
        showQuitQuestion(quitQuestion())
    }
}

// MARK: - Leaving the Sheet While IBKR Cancels

extension OrderReviewViewModel {
    /// The closing order waits for its cancels: nothing of it has left, and nobody has to stay in front of the sheet.
    var canBeLeft: Bool { kind == .close && arming.isSending && environment.waitsForCancels }
}

extension KeelStore {
    /// `Leave` in the sheet of a closing order that waits for its cancels. The closing goes on; the note and the bell tell its end.
    func leaveSendingReview() {
        guard let session = trading.review, session.review.canBeLeft, isReviewBeingSent else { return }
        log.write(.do, "leave-review", ["why": "the closing order waits for its cancels"])
        session.wasLeft = true
        closeOrderWindowParkingDraft()
        let text = localizer.format("closing.note.goesOn", session.review.sentence)
        Task { [weak self] in await self?.postTradingNote(text, in: Self.orderNotes, kind: .info) }
    }

    /// The closing order of a sheet that was left has not been sent: the note says why, and the bell when something was cancelled for it.
    func tellLeftClosing(_ session: OrderReviewSession, isCurrent: Bool) async {
        let reason = session.review.preview.refusalText
        if isCurrent { endReview() }
        if let failed = session.failedClose { await tell(failed, in: session.review.accountNumber) }
        await postTradingNote(reason, in: Self.orderNotes, kind: .warning, atBell: session.failedClose == nil ? .unread : .already)
    }
}
