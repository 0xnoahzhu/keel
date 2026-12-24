import Foundation
import KeelDomain
import KeelStorage

/// An order or a position that was selected when it left the account's lists.
struct DepartedSelection {
    enum Thing {
        case order(Order)
        /// Closed by a fill on this side.
        case position(closing: OrderSide)
    }

    var selection: WorkspaceSelection
    let contract: Contract
    let thing: Thing
    let leftAt: Date
}

extension DepartedSelection {
    fileprivate func moved(to next: WorkspaceSelection) -> DepartedSelection {
        var copy = self
        copy.selection = next
        return copy
    }
}

/// The selection stays with the thing that the user chose (`PLAN.md` A30): an order that was cancelled or filled and a position
/// that was closed are followed to what became of them, so that the row and the preview never jump to another stock.
extension KeelStore {
    func followSelection(gone before: [Order]) {
        if case .order(let id)? = selection, !liveOpenOrders.contains(where: { $0.id == id }),
           let order = before.first(where: { $0.id == id }) {
            departedSelection = DepartedSelection(
                selection: .order(id: id),
                contract: order.contract,
                thing: .order(order),
                leftAt: clock.now
            )
        }
        followSelection()
    }

    func followSelection(gone before: [Position]) {
        if case .position(let id)? = selection, !livePositions.contains(where: { $0.id == id }),
           let position = before.first(where: { $0.id == id }) {
            departedSelection = DepartedSelection(
                selection: .position(id: id),
                contract: position.contract,
                thing: .position(closing: position.quantity > 0 ? .sell : .buy),
                leftAt: clock.now
            )
        }
        followSelection()
    }

    /// Asked again whenever IB says more: the order of its messages is not fixed.
    func followSelection() {
        guard let departed = departedSelection else { return }
        guard departed.selection == selection else {
            departedSelection = nil
            return
        }
        guard let next = whatBecame(of: departed) else { return }
        // An earlier part of the same trade may have been named; its last fill may still be on its way.
        departedSelection = next.isSettled ? nil : departed.moved(to: next.selection)
        if next.selection != selection { replaceSelection(with: next.selection) }
    }

    private func whatBecame(of departed: DepartedSelection) -> (selection: WorkspaceSelection, isSettled: Bool)? {
        switch departed.thing {
        case .order(let order):
            let done = liveCompletedOrders.first { $0.order.id == order.id }
            if let done, done.outcome != .filled { return (.cancelledOrder(id: order.id), true) }
            // Orders of TWS share the number 0: without the number that IBKR keeps for good, the contract tells them apart as far as
            // anything does.
            let last = newestFill {
                order.isOrder(of: $0) || order.permId == nil && order.orderId == 0 && $0.orderId == 0 && $0.clientId == order.clientId
                    && $0.contract.id == departed.contract.id
            }
            return last.map { (.fill(id: $0.id), false) }
        case .position(let closing):
            let last = newestFill { $0.contract.id == departed.contract.id && $0.side == closing }
            return last.map { (.fill(id: $0.id), $0.timestamp > departed.leftAt.addingTimeInterval(-60)) }
        }
    }

    private func newestFill(where isItsOwn: (OrderExecution) -> Bool) -> OrderExecution? {
        liveExecutions.filter(isItsOwn).max { $0.timestamp < $1.timestamp }
    }

    // MARK: - Notifications Page

    /// Newest first. While a past moment is replayed, only what had arrived by then.
    var effectiveNotificationEntries: [StoredNotificationEntry] {
        guard replayEngine.isReplaying else { return notificationEntries }
        let moment = replayEngine.moment.timestamp
        return notificationEntries.filter { $0.item.timestamp <= moment }
    }

    /// The number at the bell and in the sidebar: of what had arrived by the moment shown. The Dock keeps that of now.
    public var shownNotificationBadge: NotificationBadgeSummary {
        guard replayEngine.isReplaying else { return notificationBadge }
        return NotificationStore.badgeSummary(of: effectiveNotificationEntries, isConnectionUp: connectionState.isConnected)
    }

    /// What the Notifications page lists: the chosen category.
    var listedNotificationEntries: [StoredNotificationEntry] {
        effectiveNotificationEntries.filter { notificationsCategory.matches($0) }
    }

    /// What its reading column shows, and the preview with it: the selected one, or the first of the list.
    var shownNotificationEntry: StoredNotificationEntry? {
        let listed = listedNotificationEntries
        if case .notification(let id)? = selection, let chosen = listed.first(where: { $0.id == id }) { return chosen }
        return listed.first
    }
}
