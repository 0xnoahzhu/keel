import Foundation
import KeelDomain
import KeelStorage

// What needs action is never lost and told once (`PLAN.md` A107).

extension NotificationItem {
    /// An order, a change, a cancel or an exercise that did not do what it was sent for, or of which nobody knows. Whatever the switch
    /// "Orders placed or changed" says, it stays in Keel, and it is as loud as a rejection.
    var isFailureOfOrder: Bool {
        guard kind == .order || kind == .reject else { return false }
        if needsAction { return true }
        return switch order?.news {
        case .rejected?, .notArrived?, .answerLost?, .changeRefused?, .cancelRefused?: true
        default: false
        }
    }
}

extension KeelStore {
    /// The question about an order stays on the disk, with the word that its account has been told of it.
    func noteQuestionWasTold(_ id: String, of account: AccountNumber) async {
        let accountsDisk = accountsDisk
        await log.attempt("note that a question about an order was told") {
            guard var question = try await accountsDisk.orderQuestions(of: account).first(where: { $0.id == id }) else { return }
            question.wasToldAsLost = true
            try await accountsDisk.keepOrderQuestion(question)
        }
    }

    /// Keel was closed in the middle of an outage: nobody has ended its entry, and nobody tries anything for it any more.
    func endOutagesOfEarlierRuns() async {
        let open = notificationEntries.filter {
            $0.item.kind == .connection && !$0.item.actionGuidance.isEmpty && $0.id != activeOutageNotificationId
        }
        guard !open.isEmpty else { return }
        for entry in open {
            let item = entry.item
            let ended = NotificationItem(
                id: item.id, timestamp: item.timestamp, kind: item.kind, title: item.title,
                body: EngineText.englishTemplate("notifications.text.closedInOutage").filled(["t": PhraseBook.easternClockLabel(for: item.timestamp)]),
                isUnread: item.isUnread, interruptions: item.interruptions
            )
            await log.attempt("end the entry of an outage") {
                try await notificationStore.append(ended, of: entry.owner ?? .everyone, isHandled: entry.isHandled, asOf: clock.now)
            }
        }
        await refreshNotificationsAndUndoState()
    }
}
