import Foundation
import KeelDomain
import KeelStorage

// A stop or a target of another size than the entry it belongs to (A87, REH-O3). It is Keel that sees this, not IBKR: the notice says so,
// stands under Needs Action with a banner until the sizes agree, and is looked at once more when the entry fills.

extension KeelStore {
    private static let partsPrefix = "parts-"
    private static let partsFilledPrefix = "parts-filled-"

    /// The stops and targets at work that wait for this entry, or that it has set free.
    private func parts(of entry: Order) -> [Order] {
        guard entry.orderId != 0 else { return [] }
        return liveOpenOrders.filter {
            $0.parentId == entry.orderId && $0.clientId == entry.clientId && $0.status.isWorking && $0.contract.id == entry.contract.id
        }
    }

    /// After a change of the size of an entry: whether IBKR has changed the size of its stop and target too is not known before the
    /// next list of the open orders.
    func compareParts(of changed: Order) {
        let clock = clock
        Task { @MainActor [weak self] in
            guard (try? await clock.sleep(for: .seconds(OrderAnswers.patience))) != nil, let self,
                  await readOrders(of: changed.accountId),
                  let entry = liveOpenOrders.first(where: { $0.id == changed.id && $0.status.isWorking }),
                  let other = parts(of: entry).first(where: { $0.totalQuantity != entry.totalQuantity }) else { return }
            let detail = Localizer.english.format(
                "notifications.fact.partsSize", KeelFormat.quantity(other.totalQuantity), KeelFormat.quantity(entry.totalQuantity)
            )
            await tellParts(id: Self.partsPrefix + entry.id, about: entry, goingTo: entry, detail: detail)
        }
    }

    /// Called after every message about orders: a notice is over when the sizes agree or nothing is left that could differ, and a filled
    /// entry whose stop is still for another size is told again, because now that stop can be changed.
    func followPartsOfAnotherSize() async {
        for notice in notificationEntries where notice.id.hasPrefix(Self.partsPrefix) && !notice.isOver && notice.item.needsAction {
            let isAboutFill = notice.id.hasPrefix(Self.partsFilledPrefix)
            let id = String(notice.id.dropFirst(isAboutFill ? Self.partsFilledPrefix.count : Self.partsPrefix.count))
            if let entry = liveOpenOrders.first(where: { $0.id == id && $0.status.isWorking }) {
                if !parts(of: entry).contains(where: { $0.totalQuantity != entry.totalQuantity }) { await settleParts(notice.id) }
                continue
            }
            // Not in the lists of this moment: nothing is known, and nothing is taken back.
            guard let entry = liveCompletedOrders.first(where: { $0.order.id == id })?.order else { continue }
            let other = parts(of: entry).first { $0.remainingQuantity != entry.filledQuantity }
            if isAboutFill, other != nil { continue }
            await settleParts(notice.id)
            guard let other, entry.filledQuantity > 0 else { continue }
            let detail = Localizer.english.format(
                "notifications.fact.partsAfterFill", KeelFormat.quantity(entry.filledQuantity), KeelFormat.quantity(other.remainingQuantity)
            )
            await tellParts(id: Self.partsFilledPrefix + entry.id, about: entry, goingTo: other, detail: detail)
        }
    }

    private func settleParts(_ id: String) async {
        await log.attempt("settle a notice about a stop of another size") { try await notificationStore.setOver([id: true], in: shownAccount) }
        await refreshNotificationsAndUndoState()
    }

    private func tellParts(id: String, about entry: Order, goingTo order: Order, detail: String) async {
        let notice = OrderNotice(
            .partsDiffer, OrderTicketViewModel.draft(for: entry), quote: quote(for: entry.contract), tellsOrder: false, detail: detail,
            orderQuantity: entry.totalQuantity
        )
        let phrases = TradingPhrases(localizer: .english, now: clock.now)
        await deliverCategoryNotification(
            preferenceKind: .reject,
            soundCue: .reject,
            owner: .account(entry.accountId),
            item: NotificationItem(
                id: id,
                timestamp: clock.now,
                kind: .order,
                symbol: entry.contract.symbol,
                title: phrases.title(of: notice),
                body: phrases.body(of: notice, at: clock.now),
                destination: "orders",
                actionLabel: "Show in Orders",
                facts: Self.orderIdFacts(order),
                needsAction: true,
                isUnread: true,
                order: notice
            )
        )
    }
}
