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
            // Nothing is left to do about it (`A107`).
            return await setMarginNotices(over: true, of: number)
        }
        guard !watch.isTold else { return false }
        if let toldAt = watch.toldAt, clock.now.timeIntervalSince(toldAt) < MarginBelowZero.pause {
            // Too soon for another sound, but it is not over either.
            return await setMarginNotices(over: false, of: number)
        }
        (watch.isTold, watch.toldAt) = (true, clock.now)
        // Kept before anything is waited for: the next figures come while this is being told.
        accountDesk.belowZero[number] = watch
        // Keel was opened again on the same day: that notice still stands in the list.
        let stem = "\(Self.marginNotice)\(SessionSchedule.usEquities.tradeDate(at: clock.now).yyyymmdd)"
        let earlier = ((try? await notificationStore.allEntries(for: number)) ?? []).filter { $0.id.hasPrefix(stem) }
        guard watch.wasAbove || !earlier.contains(where: { !$0.isOver }) else { return false }
        // Every shortfall has an entry of its own, and only the last one can still be open.
        _ = await setMarginNotices(over: true, of: number)
        let id = earlier.isEmpty ? stem : "\(stem)-\(earlier.count + 1)"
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

    private static let marginNotice = "margin-below-"

    /// Ends the open notices, or opens the last one again. Returns whether anything has changed.
    private func setMarginNotices(over: Bool, of account: AccountNumber) async -> Bool {
        let notices = notificationEntries.filter { $0.owner == .account(account) && $0.id.hasPrefix(Self.marginNotice) && !$0.isHandled }
            .sorted { $0.item.timestamp < $1.item.timestamp }
        let changed = (over ? notices : notices.suffix(1)).filter { $0.isOver != over }
        guard !changed.isEmpty else { return false }
        let isOver = Dictionary(changed.map { ($0.id, over) }) { first, _ in first }
        await log.attempt("settle a notice about the margin") { try await notificationStore.setOver(isOver, in: account) }
        await refreshNotificationsAndUndoState()
        return true
    }
}
