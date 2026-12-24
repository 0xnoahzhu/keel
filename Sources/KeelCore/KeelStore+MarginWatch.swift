import Foundation
import KeelDomain
import KeelStorage

/// Whether the excess liquidity of an account is below zero (`PLAN.md` A84).
struct MarginBelowZero: Sendable, Hashable {
    /// It was told, and has not been above zero since.
    var isTold = false
    /// It has been above zero in this run.
    var wasAbove = false
    var toldAt: Date?

    /// An account that moves about zero is told of once in this time.
    static let pause: TimeInterval = 15 * 60
}

extension KeelStore {
    /// Called with every new set of figures. IBKR warns about the margin in its own words before it closes positions (2148); this notice comes
    /// by itself as soon as nothing is left. The answer is `true` when the notifications changed.
    func marginMayHaveChanged() async -> Bool {
        guard let account = liveAccount, account.isAccountReady, !account.missing.contains(.excessLiquidity),
              account.excessLiquidity.isFinite, connectionState.isConnected else { return false }
        let number = account.accountId
        var watch = accountDesk.belowZero[number] ?? MarginBelowZero()
        guard account.excessLiquidity < 0 else {
            (watch.isTold, watch.wasAbove) = (false, true)
            accountDesk.belowZero[number] = watch
            return false
        }
        if let toldAt = watch.toldAt, clock.now.timeIntervalSince(toldAt) < MarginBelowZero.pause { return false }
        guard !watch.isTold else { return false }
        (watch.isTold, watch.toldAt) = (true, clock.now)
        // Kept before anything is waited for: the next figures come while this is being told.
        accountDesk.belowZero[number] = watch
        // Keel was opened again on the same day: that notice still stands in the list.
        let id = "margin-below-\(SessionSchedule.usEquities.tradeDate(at: clock.now).yyyymmdd)"
        let isInList = (try? await notificationStore.allEntries(for: number))?.contains { $0.item.id == id } == true
        guard watch.wasAbove || !isInList else { return false }
        let english = Localizer.english
        await deliverCategoryNotification(
            preferenceKind: .marginWarning,
            soundCue: .marginWarning,
            owner: .account(number),
            item: NotificationItem(
                id: id,
                timestamp: clock.now,
                kind: .system,
                title: english.string("notifications.text.belowZero"),
                body: english.slotted("notifications.text.belowZeroBody", ["v": KeelFormat.decimal(account.excessLiquidity, decimals: 2)]),
                needsAction: true,
                isUnread: true
            )
        )
        return true
    }
}
