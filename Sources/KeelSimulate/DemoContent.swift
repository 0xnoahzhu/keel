import Foundation
import KeelDomain

/// The lists, alerts and notifications that belong to the simulated account of the sample day (`PLAN.md` `A18`).
///
/// Only who chooses `SimulatedBroker` passes them to the store. With any other broker a first start has one empty list,
/// the index strip, no alert and no notification.
public enum DemoContent: Sendable {
    /// The lists of the sample day. What is held comes from the positions, so the list `Held` begins with their symbols.
    public static let lists: [Watchlist] = CanonicalMarket.watchlists.map { list in
        guard list.id == Watchlist.automaticHeldId else { return list }
        return Watchlist(
            id: list.id,
            name: list.name,
            symbols: ["NVDA", "AAPL", "MSFT", "AMD", "META", "TSLA", "SPY"],
            isAutomatic: true
        )
    }
    public static let alerts: [AlertRule] = CanonicalMarket.alerts
    public static let notifications: [NotificationItem] = CanonicalMarket.notifications

    public static let sampleDay = FirstStartContent(
        lists: lists,
        alerts: alerts,
        notifications: notifications,
        activeSymbol: "NVDA"
    )
}
