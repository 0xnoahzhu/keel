import Foundation
import KeelDomain
import KeelStorage

/// The buttons that one kind of notice has in Notification Center (`ALERTS.md` 3.6, `PLAN.md` G03).
///
/// macOS wants them registered before the first notice comes: one set for each rule an alert can have after it sounded. An alert
/// without a price level cannot be moved, so the sets with `Move Level…` have a sibling without it.
public struct NoticeButtonSet: Sendable, Hashable {
    public struct Button: Sendable, Hashable {
        public let action: AlertPostFireAction
        public let title: String
    }

    /// The category that a notice names to get these buttons.
    public let id: String
    public let buttons: [Button]

    public init(actions: [AlertPostFireAction], localizer: Localizer) {
        id = Self.id(for: actions)
        buttons = actions.map { Button(action: $0, title: localizer.string("alerts.after.\($0.rawValue)")) }
    }

    public static func id(for actions: [AlertPostFireAction]) -> String {
        "keel.category.alert.\(actions.map(\.rawValue).joined(separator: "."))"
    }

    /// Only Once, Once a Day, Every Time, and the first two for an alert that has no price level.
    public static func all(in localizer: Localizer) -> [NoticeButtonSet] {
        [[.watchAgain, .moveLevel], [.turnOff, .moveLevel], [.notAgainToday, .turnOff], [.watchAgain], [.turnOff]]
            .map { NoticeButtonSet(actions: $0, localizer: localizer) }
    }
}

/// What the person did with a notice of macOS.
public enum NoticeAnswer: Sendable, Hashable {
    /// A click on the notice itself.
    case open(noticeId: String, account: AccountNumber? = nil)
    /// One of its buttons.
    case press(AlertPostFireAction, noticeId: String, account: AccountNumber? = nil)

    /// Whose the notice is; `nil` when it belongs to no account.
    public var account: AccountNumber? {
        switch self {
        case .open(_, let account), .press(_, _, let account): account
        }
    }

    /// `isClick` for a click on the notice; anything but a click or a button of Keel (the notice was swept away) is no answer.
    public init?(actionIdentifier: String, isClick: Bool, notificationIdentifier: String, userInfo: [String: String]) {
        let id = SystemNotificationIds.inAppIdentifier(fromNotificationIdentifier: notificationIdentifier, userInfo: userInfo)
        let account = userInfo[SystemNotificationIds.accountUserInfoKey].flatMap { try? AccountNumber($0) }
        if isClick {
            self = .open(noticeId: id, account: account)
        } else if let action = AlertPostFireAction(rawValue: actionIdentifier) {
            self = .press(action, noticeId: id, account: account)
        } else {
            return nil
        }
    }
}

extension KeelStore {
    /// Registers the buttons at the start, and again when the language changes.
    func offerNoticeButtons() {
        let sets = NoticeButtonSet.all(in: localizer)
        effectsDesk.offerButtons(sets)
    }

    /// A notice of macOS that belongs to an account that is not on show changes nothing and leads nowhere: one line says whose it is.
    /// `false` when it belongs to the account on show, or to none.
    public func turnsAwayNotice(of account: AccountNumber?) -> Bool {
        guard let account, account != shownAccount else { return false }
        guard !isLocked else { return true }
        raiseAlert(
            .informational, title: localizer.format("notifications.otherAccount.title", fullName(of: account)),
            message: localizer.string(accountsOfLogin.contains(account) ? "notifications.otherAccount.inLogin" : "notifications.otherAccount.text")
        )
        return true
    }

    /// The buttons of the notice that macOS shows for an alert that has just sounded: those of the bell, and none while Keel is
    /// locked.
    func noticeActions(after delivery: AlertNotificationDelivery) -> [AlertPostFireAction] {
        guard !isLocked, let rule = alertEngineState.rules.first(where: { $0.id == delivery.alertId }) else { return [] }
        return delivery.actions.filter { $0 != .moveLevel || rule.chartLevelPrice != nil }
    }
}
