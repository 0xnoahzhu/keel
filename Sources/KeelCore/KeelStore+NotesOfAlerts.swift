import Foundation
import KeelDomain
import KeelStorage

/// The note that a change of an alert leaves, such as `Alert added: …`: it ends after a minute, or when the person goes to another page. Later
/// it would tell of something long done as if it had just happened (`PLAN.md` A121).
struct AlertNoteDesk {
    fileprivate(set) var note: InlineNote?
    fileprivate(set) var leaving: Task<Void, Never>?

    static let seconds: TimeInterval = 60
}

extension KeelStore {
    /// Called whenever the notes were read: a new one about an alert begins its minute.
    func alertNoteMayHaveChanged() {
        let now = undoSnapshot.note(for: .alerts)
        guard now != alertNoteDesk.note else { return }
        alertNoteDesk.leaving?.cancel()
        alertNoteDesk = AlertNoteDesk(note: now)
        guard let now, now.kind == .info else { return }
        alertNoteDesk.leaving = Task { @MainActor [weak self, clock] in
            guard (try? await clock.sleep(for: .seconds(AlertNoteDesk.seconds))) != nil, !Task.isCancelled else { return }
            await self?.endAlertNote(now)
        }
    }

    /// The person goes to another page. A note that belongs to a chart stays with it.
    func leaveAlertNote() async {
        guard let note = undoSnapshot.note(for: .alerts), note.kind == .info, note.origin == .page else { return }
        await endAlertNote(note)
    }

    private func endAlertNote(_ note: InlineNote) async {
        guard undoSnapshot.note(for: .alerts) == note else { return }
        await undoStack.dismissNote(in: .alerts)
        await refreshUndoSnapshot()
        bumpVersion()
    }

    /// An entry of an alert as it is to be read now. It was written when the alert sounded, and the person may have turned the alert on again
    /// or off since: the sentence about that comes from the alert, as the button below it does.
    func asItIsNow(_ item: NotificationItem) -> NotificationItem {
        guard item.kind == .priceAlert, item.id.hasPrefix("alert-"),
              let rule = alertEngineState.rules.first(where: { item.id.hasPrefix("alert-\($0.id)-") && item.id.count == $0.id.count + 15 }) else {
            return item
        }
        let off = " Now off."
        if rule.isEnabled { return item.body.hasSuffix(off) ? item.saying(String(item.body.dropLast(off.count))) : item }
        for next in [". Sounds again after ", ". Can sound again from "] {
            guard let range = item.body.range(of: next, options: .backwards) else { continue }
            return item.saying("\(item.body[..<range.lowerBound]).\(off)")
        }
        return item
    }
}
