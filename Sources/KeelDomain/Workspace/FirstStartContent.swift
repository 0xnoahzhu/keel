import Foundation

/// What a workspace holds before the user has saved anything: lists, alerts, notifications and the symbol on the Trade page.
///
/// `.empty` is the first start of a real account. Only who chooses a simulated broker passes something else
/// (`DemoContent` in `KeelSimulate`; `PLAN.md` `A18`).
public struct FirstStartContent: Sendable, Hashable {
    /// The user's lists; the automatic lists (`All`, `Held`, `With alerts`) are added where they are missing.
    public let lists: [Watchlist]
    public let alerts: [AlertRule]
    public let notifications: [NotificationItem]
    /// The symbol the Trade page opens with; `nil` leaves the choice to the positions, the lists and the index strip.
    public let activeSymbol: String?

    public init(
        lists: [Watchlist] = [],
        alerts: [AlertRule] = [],
        notifications: [NotificationItem] = [],
        activeSymbol: String? = nil
    ) {
        self.lists = lists
        self.alerts = alerts
        self.notifications = notifications
        self.activeSymbol = activeSymbol
    }

    /// One empty list called `Mine`, no alert, no notification.
    public static let empty = FirstStartContent()
}
