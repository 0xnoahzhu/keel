import Foundation
import KeelDomain
import KeelStorage

// MARK: - Presentation Values

/// One line of the bell's list or of the Notifications page.
public struct NotificationRow: Sendable, Hashable, Identifiable {
    public let id: String
    public let kind: NotificationKind
    public let title: String
    /// `"9:35 AM"`, `"Yesterday 11:45 PM"` or `"Dec 1 10:40 AM"`.
    public let timeText: String
    public let kindText: String
    public let needsAction: Bool
    public let isUnread: Bool
    public let isSelected: Bool
    /// Help tag of the time, which replays that moment.
    public let replayTooltip: String
}

/// Rows of one day group under its title.
public struct NotificationRowGroup: Sendable, Hashable, Identifiable {
    public let id: NotificationDayBucket
    public let title: String
    public let rows: [NotificationRow]
}

/// One category in the left column of the page, or one entry of its pop-up in a narrow window.
public struct NotificationCategoryRow: Sendable, Hashable, Identifiable {
    public let id: NotificationPageCategory
    public let title: String
    /// Blank for an empty category.
    public let countText: String
    /// `"Fills (3)"`, for the pop-up.
    public let menuTitle: String
    public let isSelected: Bool
    /// `Needs Action` with something in it.
    public let isUrgent: Bool
}

/// One of the four filter chips of the bell's list.
public struct NotificationFilterChip: Sendable, Hashable, Identifiable {
    public let id: NotificationPopoverFilter
    public let title: String
    public let isSelected: Bool
}

/// What can be done with one notification.
public enum NotificationCommand: Sendable, Hashable {
    /// The blue button: fix the order, open the chain, show the fill, reconnect.
    case primary
    /// The second button: where the notification leads when the first one fixes an order.
    case showDestination
    case toggleRead
    case setHandled(Bool)
    case replayMoment
    case openNotificationSettings
    case delete
    /// A button of an alert that has sounded.
    case afterSound(AlertPostFireAction)
}

public struct NotificationButton: Sendable, Hashable {
    public let command: NotificationCommand
    public let title: String
    public let tooltip: String?
    /// Why the button is dimmed, or `nil` when it works.
    public let offReason: String?

    public init(command: NotificationCommand, title: String, tooltip: String? = nil, offReason: String? = nil) {
        self.command = command
        self.title = title
        self.tooltip = tooltip
        self.offReason = offReason
    }
}

public enum NotificationMenuEntry: Sendable, Hashable {
    case item(NotificationButton, isDestructive: Bool)
    case separator
}

/// One step of `Timeline`.
public struct NotificationTimelineStep: Sendable, Hashable {
    /// Clock time, or blank when it is not known.
    public let timeText: String
    public let text: String
}

/// The stock on the day an alert sounded, with the alert's level.
public struct NotificationSparkline: Sendable, Hashable {
    public let frame: ChartFrame
    public let levelY: Double
    public let caption: String
}

/// The reading column of the page.
public struct NotificationReader: Sendable, Hashable, Identifiable {
    public let id: String
    public let kind: NotificationKind
    public let kindText: String
    public let whenText: String
    public let needsAction: Bool
    public let title: String
    public let text: String
    /// The second text, when the first one is a longer explanation of it.
    public let quote: String?
    public let guidance: String?
    public let primary: NotificationButton?
    public let second: NotificationButton?
    /// `I’ve Handled It`, or `Mark as Not Handled` afterwards.
    public let handled: NotificationButton?
    /// `Not Again Today`, `Move Level…` and the like for an alert that still exists.
    public let afterSound: [NotificationButton]
    public let toggleRead: NotificationButton
    public let delete: NotificationButton
    public let sparkline: NotificationSparkline?
    public let facts: [NotificationFact]
    public let timeline: [NotificationTimelineStep]
}

/// Where a notification leads. The page of `portfolio` is chosen by the caller, who owns its tabs.
public enum NotificationDestination: String, Sendable, Hashable {
    case none
    case stopTicket = "ticketStop"
    case positions
    case optionChain = "chain"
    case filled
    case orders
    case chart
    case notificationsPage = "notifications"
    case dataBudget = "settings.budget"
    case about = "settings.about"
}

/// The bell in the toolbar.
public struct NotificationBell: Sendable, Hashable {
    public let countText: String
    public let showsBadge: Bool
    public let isUrgent: Bool
    /// `Do Not Disturb` is on: the bell is drawn with a slash.
    public let isQuiet: Bool
    public let tooltip: String
    public let accessibilityLabel: String
}

public enum NotificationPopoverTab: String, Sendable, Hashable, CaseIterable {
    case notifications
    case alerts
}

/// One alert in the bell's `Alerts` tab.
public struct AlertListRow: Sendable, Hashable, Identifiable {
    public let id: String
    public let symbol: String?
    public let sentence: String
    public let note: String
    /// `"3.1% above the market · Only Once"`.
    public let stateText: String
    /// What Keel could not look up for this alert, once the state line shows where the market is.
    public var stateHelp: String?
    public let isDelayed: Bool
    public let isOn: Bool
    public let isSelected: Bool
    public let switchTooltip: String
    /// `Not Again Today` and `Move Level…` once it has sounded today. The switch turns it off and on.
    public let afterSound: [AlertRowButton]
    /// `Free a Line…` while IB has no market data line left for the alert; its bell is red then.
    public let freeLine: AlertRowButton?
}

public enum AlertRowCommand: Sendable, Hashable {
    case showChart
    case edit
    case setOn(Bool)
    case delete
    case afterSound(AlertPostFireAction)
    case freeLine
}

public struct AlertRowButton: Sendable, Hashable {
    public let command: AlertRowCommand
    public let title: String
}

public enum AlertRowMenuEntry: Sendable, Hashable {
    case item(AlertRowButton, isChecked: Bool, isDestructive: Bool)
    case separator
}

/// A warning that Keel derives from the positions, under `From Your Positions`.
public struct PositionRiskRow: Sendable, Hashable, Identifiable {
    public let id: String
    public let positionId: String
    public let symbol: String
    public let title: String
    public let text: String
    public let isUrgent: Bool
    public let isSelected: Bool
    /// `Open the Option Chain` or `Show NVDA Chart`.
    public let openTitle: String
    public let opensOptionChain: Bool
}

/// The small field of `Move Level…`, filled in with a new level beyond the current price.
public struct AlertLevelEditor: Sendable, Hashable {
    public let ruleId: String
    public let sentence: String
    public var text: String
    public var isValid: Bool
}

// MARK: - Bell and Notifications Page

/// State and presentation of the bell with its popover (`Notifications | Alerts`) and of the Notifications page (⇧⌘N):
/// categories, the list by day, and the reading column (`FEATURE-SPEC.md` §1 and §7, `notifications.js`).
@MainActor
public final class NotificationsViewModel {
    public static let popoverId = "notifications.bell"
    public static let popoverWidth: Double = 380
    public static let popoverHeight: Double = 520
    /// Below this width the categories become a pop-up over the list.
    public static let narrowPageWidth: Double = 900
    static let sparklineHeight: Double = 96

    public let store: KeelStore
    public var onChange: (@MainActor () -> Void)?

    /// Kept in the store: the preview shows what the page lists.
    public private(set) var category: NotificationPageCategory {
        get { store.notificationsCategory }
        set { store.notificationsCategory = newValue }
    }
    public private(set) var filter: NotificationPopoverFilter = .all
    public private(set) var tab: NotificationPopoverTab = .notifications
    /// Limits the `Alerts` tab to one symbol: the chart's alert count opens it so. Kept in the store so Peek arrows follow it.
    public private(set) var alertSymbol: String? {
        get { store.notificationsAlertSymbol }
        set { store.notificationsAlertSymbol = newValue }
    }
    public private(set) var selectedRiskId: String? {
        get { store.notificationsSelectedRiskId }
        set { store.notificationsSelectedRiskId = newValue }
    }
    public private(set) var levelEditor: AlertLevelEditor?

    /// The five-minute bars of a whole trade date, from 8:00 PM to 8:00 PM.
    private static let sparklineBarCount = 288
    private var observerId: UUID?

    public init(store: KeelStore) {
        self.store = store
    }

    /// Keeps the bars coming that alerts on averages, indicators, and usual volume are measured on. The app calls this once, at
    /// launch.
    public func start() {
        guard observerId == nil else { return }
        observerId = store.addObserver { [weak self] in self?.feedAlerts() }
        store.startAlertClock()
        feedAlerts()
    }

    public func stop() {
        observerId.map(store.removeObserver)
        observerId = nil
        store.stopAlertClock()
    }

    private func feedAlerts() {
        guard store.needsAlertBarChange else { return }
        let store = store
        Task { await store.feedAlertsWithBars() }
    }

    private var localizer: Localizer { store.localizer }
    private var engine: EngineText { store.engineText }
    private var dayNames: WorkspaceDayNames { WorkspaceDayNames(language: store.localizer.language) }

    private func changed() {
        onChange?()
    }

    // MARK: Entries

    /// Newest first. While a past moment is replayed, only what had arrived by then.
    public var entries: [StoredNotificationEntry] { store.effectiveNotificationEntries }

    private func entry(_ id: String) -> StoredNotificationEntry? {
        entries.first { $0.id == id }
    }

    public var selectedId: String? {
        guard case .notification(let id)? = store.selection else { return nil }
        return id
    }

    private var hasUnread: Bool { entries.contains { $0.item.isUnread } }

    // MARK: Bell

    public var bell: NotificationBell {
        let badge = store.shownNotificationBadge
        let key: String
        switch (badge.unreadCount, badge.isUrgent ? badge.needsActionCount : 0) {
        case (0, _): key = "notifications.bell.tip"
        case (_, 0): key = "notifications.bell.tipUnread"
        case (_, 1): key = "notifications.bell.tipUrgent"
        default: key = "notifications.bell.tipUrgentMany"
        }
        return NotificationBell(
            countText: badge.badgeText,
            showsBadge: badge.isVisible,
            isUrgent: badge.isUrgent,
            isQuiet: store.alertEngineState.doNotDisturb.isActive(at: store.clock.now),
            tooltip: localizer.slotted(key, [
                "n": KeelFormat.integer(badge.unreadCount),
                "m": KeelFormat.integer(badge.needsActionCount)
            ]),
            accessibilityLabel: store.accessibilityLabels.notificationsBellLabel(badge: badge)
        )
    }

    public var isPopoverOpen: Bool { store.overlays.popover?.id == Self.popoverId }

    /// The bell opens on every alert; the chart's alert count opens it on that symbol's alerts.
    public func togglePopover(anchor: OverlayAnchorRect? = nil) {
        alertSymbol = nil
        store.togglePopover(Self.popoverId, anchor: anchor)
    }

    public func showAlerts(on symbol: String?, anchor: OverlayAnchorRect? = nil) {
        let act = LoggedAct(store.log, "show-alerts", ["symbol": symbol]); defer { act.end() }
        tab = .alerts
        alertSymbol = symbol
        if !isPopoverOpen {
            store.togglePopover(Self.popoverId, anchor: anchor)
        }
        changed()
    }

    public func showEveryAlert() {
        let act = LoggedAct(store.log, "show-every-alert"); defer { act.end() }
        alertSymbol = nil
        changed()
    }

    public func chooseTab(_ next: NotificationPopoverTab) {
        let act = LoggedAct(store.log, "choose-notifications-tab", ["tab": String(describing: next)]); defer { act.end() }
        tab = next
        levelEditor = nil
        changed()
    }

    public func tabTitle(_ tab: NotificationPopoverTab) -> String {
        localizer.string(tab == .notifications ? "page.notifications" : "notifications.tab.alerts")
    }

    // MARK: Popover List

    public var filterChips: [NotificationFilterChip] {
        NotificationPopoverFilter.allCases.map { filter in
            NotificationFilterChip(id: filter, title: title(of: filter), isSelected: filter == self.filter)
        }
    }

    private func title(of filter: NotificationPopoverFilter) -> String {
        switch filter {
        case .all: return title(of: NotificationPageCategory.all)
        case .unread: return title(of: NotificationPageCategory.unread)
        case .trading: return localizer.string("notifications.filter.trading")
        case .connection: return title(of: .kind(.connection))
        }
    }

    public func chooseFilter(_ next: NotificationPopoverFilter) {
        let act = LoggedAct(store.log, "choose-notifications-filter", ["filter": String(describing: next)]); defer { act.end() }
        filter = next
        changed()
    }

    public var popoverGroups: [NotificationRowGroup] {
        groups(of: entries.filter { filter.matches($0.item) }, shown: nil)
    }

    public var popoverEmptyText: String {
        localizer.string(filter == .unread ? "notifications.allRead" : "notifications.empty.popover")
    }

    public var canMarkAllRead: Bool { hasUnread }
    public var markAllReadTitle: String { localizer.string("notifications.markAll") }
    /// Why `Mark All Read` is dimmed.
    public var markAllReadOffReason: String? { hasUnread ? nil : localizer.string("notifications.allRead") }

    public func markAllRead() async {
        guard hasUnread else { return }
        await store.markAllNotificationsRead()
    }

    public var settingsTooltip: String { localizer.string("notifications.settings.tip") }
    public var seeAllTitle: String { localizer.string("notifications.seeAll") }
    /// `See All` alone would not say of what.
    public var seeAllSpoken: String { localizer.string("notifications.seeAll.spoken") }
    public var seeAllTooltip: String { localizer.string("notifications.seeAll.tip") }

    public func openSettings() {
        store.openSettings(pane: .notifications)
    }

    public func seeAll() async {
        store.closePopover()
        await store.navigate(to: .notifications)
    }

    /// A click on a row of the popover follows the notification and closes the popover.
    @discardableResult
    public func openFromPopover(_ id: String) async -> NotificationDestination {
        store.setSelection(.notification(id: id))
        store.closePopover()
        return await openDestination(of: id)
    }

    // MARK: Page

    public var categories: [NotificationCategoryRow] {
        let all = entries
        return NotificationPageCategory.allCategories.map { category in
            let count = all.count { category.matches($0) }
            let title = title(of: category)
            let countText = count == 0 ? "" : KeelFormat.integer(count)
            return NotificationCategoryRow(
                id: category,
                title: title,
                countText: countText,
                menuTitle: countText.isEmpty ? title : localizer.bracketed(title, countText),
                isSelected: category == self.category,
                isUrgent: category == .needsAction && count > 0
            )
        }
    }

    private func title(of category: NotificationPageCategory) -> String {
        switch category {
        case .needsAction: return localizer.string("notifications.category.needsAction")
        case .all: return localizer.string("notifications.category.all")
        case .unread: return localizer.string("notifications.category.unread")
        case .kind(let kind): return localizer.string("notifications.category.\(kind.rawValue)")
        }
    }

    public func chooseCategory(_ next: NotificationPageCategory) {
        let act = LoggedAct(store.log, "choose-notifications-category", ["category": String(describing: next)]); defer { act.end() }
        category = next
        store.notifyT16StateChanged()
        changed()
    }

    private var pageEntries: [StoredNotificationEntry] { store.listedNotificationEntries }

    /// The notification in the reading column: the selected one, or the first of the list.
    public var shownId: String? { store.shownNotificationEntry?.id }

    public var pageTitle: String { title(of: category) }

    public var pageCountText: String {
        localizer.counted(pageEntries.count, one: "notifications.count.one", many: "notifications.count.many")
    }

    public var pageGroups: [NotificationRowGroup] {
        groups(of: pageEntries, shown: shownId)
    }

    public var pageEmptyText: String {
        switch category {
        case .needsAction: return localizer.string("notifications.empty.needsAction")
        case .unread: return localizer.string("notifications.allRead")
        default:
            return localizer.counted(
                store.settings.notificationRetentionDays,
                one: "notifications.empty.kindOne",
                many: "notifications.empty.kind"
            )
        }
    }

    /// `Show All` under an empty category.
    public var showAllTitle: String? {
        category == .all ? nil : localizer.string("notifications.showAll")
    }

    /// `"Replaying Thu, Dec 3, 2:00 PM ET: notifications up to that moment."`
    public var replayText: String? {
        guard store.replayEngine.isReplaying else { return nil }
        let moment = store.replayEngine.moment
        if localizer.clock.isDefault {
            return localizer.slotted(
                "notifications.replaying",
                ["day": dayNames.weekdayAndDate(moment.calendarDate), "t": KeelFormat.timeOfDay(minute: moment.calendarMinuteET)]
            )
        }
        let localWall = localizer.clock.wallTime(of: moment.timestamp)
        return localizer.slotted(
            "time.notifications.replaying",
            ["day": dayNames.weekdayAndDate(localWall.date), "t": localizer.formattedTimeWithZone(of: moment.timestamp)]
        )
    }

    public var emptyReaderText: String { localizer.string("notifications.none") }
    public var detailsTitle: String { localizer.string("notifications.details") }
    public var timelineTitle: String { localizer.string("notifications.timeline") }
    public var needsActionTag: String { localizer.string("notifications.action") }

    public var readerFooter: String {
        localizer.counted(
            store.settings.notificationRetentionDays,
            one: "notifications.footOne",
            many: "notifications.foot"
        )
    }

    /// A click on a row of the page shows the notification and marks it as read.
    public func select(_ id: String) async {
        store.setSelection(.notification(id: id))
        levelEditor = nil
        if entry(id)?.item.isUnread == true {
            await store.setNotificationRead(id: id, true)
        }
        changed()
    }

    // MARK: Rows

    private func groups(of entries: [StoredNotificationEntry], shown: String?) -> [NotificationRowGroup] {
        let now = store.clock.now
        let byDay = Dictionary(grouping: entries) { NotificationDayBucket.bucket(for: $0.item.timestamp, relativeTo: now) }
        return NotificationDayBucket.allCases.compactMap { bucket in
            guard let members = byDay[bucket] else { return nil }
            return NotificationRowGroup(
                id: bucket,
                title: localizer.string("notifications.day.\(Self.dayKey(bucket))"),
                rows: members.map { row(for: $0, shown: shown) }
            )
        }
    }

    private static func dayKey(_ bucket: NotificationDayBucket) -> String {
        switch bucket {
        case .today: return "today"
        case .yesterday: return "yesterday"
        case .thisWeek: return "thisWeek"
        case .earlier: return "earlier"
        }
    }

    private func row(for entry: StoredNotificationEntry, shown: String?) -> NotificationRow {
        let item = entry.item
        let bucket = NotificationDayBucket.bucket(for: item.timestamp, relativeTo: store.clock.now)
        let localMoment = localizer.clock.wallTime(of: item.timestamp)
        let localNow = localizer.clock.wallTime(of: store.clock.now)
        let timeStr = localizer.clock.time(minute: localMoment.minuteOfDay)
        let zonedStr = localizer.formattedTimeWithZone(of: item.timestamp)
        let localDaysAgo = localNow.date.calendarDays(from: localMoment.date)
        let timeText: String
        switch bucket {
        case .today:
            timeText = localMoment.date == localNow.date
                ? timeStr
                : "\(localizer.shortWeekday(localMoment.date.weekday)) \(timeStr)"
        case .yesterday:
            timeText = localDaysAgo == 1
                ? localizer.slotted("notifications.time.yesterday", ["t": timeStr])
                : "\(dayNames.date(localMoment.date)) \(timeStr)"
        case .thisWeek, .earlier:
            timeText = "\(dayNames.date(localMoment.date)) \(timeStr)"
        }
        let replayTooltip: String
        if localMoment.date == localNow.date {
            replayTooltip = localizer.clock.isDefault
                ? localizer.slotted("notifications.replay.today", ["t": timeStr])
                : localizer.slotted("time.notifications.replay.today", ["t": zonedStr])
        } else {
            replayTooltip = localizer.clock.isDefault
                ? localizer.slotted("notifications.replay.day", ["day": dayNames.weekdayAndDate(localMoment.date), "t": timeStr])
                : localizer.slotted("time.notifications.replay.day", ["day": dayNames.weekdayAndDate(localMoment.date), "t": zonedStr])
        }
        return NotificationRow(
            id: item.id,
            kind: item.sign,
            title: BulletinNotice.sentence(of: item) ?? engine.title(of: item).withSignsKept,
            timeText: timeText,
            kindText: kindText(item),
            needsAction: entry.activeNeedsAction,
            isUnread: item.isUnread,
            isSelected: item.id == (shown ?? (selectedRiskId == nil ? selectedId : nil)),
            replayTooltip: replayTooltip
        )
    }

    private func kindText(_ item: NotificationItem) -> String {
        localizer.string("notifications.kind.\(BulletinNotice.isBulletin(item) ? "bulletin" : item.kind.rawValue)")
    }

    public var dismissTooltip: String { localizer.string("notifications.dismiss.tip") }

    // MARK: Reading Column

    /// The notification shown in the reading column, laid out for a column of `width`.
    public func reader(width: Double) -> NotificationReader? {
        guard let entry = shownId.flatMap(entry) else { return nil }
        let item = store.asItIsNow(entry.item)
        let text = engine.lead(of: item)
        let body = engine.body(of: item)
        let actions = primaryButtons(for: entry)
        let handled: NotificationButton?
        if entry.activeNeedsAction {
            handled = NotificationButton(
                command: .setHandled(true),
                title: localizer.string("notifications.handled"),
                tooltip: localizer.string("notifications.handled.tip")
            )
        } else if entry.isHandled {
            handled = NotificationButton(command: .setHandled(false), title: localizer.string("notifications.unhandled"))
        } else {
            handled = nil
        }
        return NotificationReader(
            id: item.id,
            kind: item.sign,
            kindText: kindText(item),
            whenText: whenText(item.timestamp),
            needsAction: entry.activeNeedsAction,
            title: engine.title(of: item),
            text: text.isEmpty ? body : text,
            quote: !text.isEmpty && !body.isEmpty && body != text ? body : nil,
            guidance: item.actionGuidance.isEmpty ? nil : engine.guidance(of: item),
            primary: actions.first,
            second: actions.count > 1 ? actions[1] : nil,
            handled: handled,
            afterSound: afterSoundButtons(for: item),
            toggleRead: toggleReadButton(for: item),
            delete: NotificationButton(
                command: .delete,
                title: localizer.string("notifications.delete"),
                tooltip: localizer.string("notifications.delete.tip")
            ),
            sparkline: sparkline(for: item, width: width),
            facts: facts(of: item),
            timeline: timeline(of: entry)
        )
    }

    /// `"Today, 1:00 PM ET"` or `"Thu, Dec 3, 11:45 PM ET"`.
    private func whenText(_ timestamp: Date) -> String {
        let localMoment = localizer.clock.wallTime(of: timestamp)
        let localNow = localizer.clock.wallTime(of: store.clock.now)
        if localizer.clock.isDefault {
            guard localMoment.date != localNow.date else {
                return localizer.slotted("notifications.when.today", ["t": localizer.clock.time(minute: localMoment.minuteOfDay)])
            }
            return localizer.slotted(
                "notifications.when.day",
                ["day": dayNames.weekdayAndDate(localMoment.date), "t": localizer.clock.time(minute: localMoment.minuteOfDay)]
            )
        }
        let zoned = localizer.formattedTimeWithZone(of: timestamp)
        guard localMoment.date != localNow.date else {
            return localizer.slotted("time.notifications.when.today", ["t": zoned])
        }
        return localizer.slotted("time.notifications.when.day", ["day": dayNames.weekdayAndDate(localMoment.date), "t": zoned])
    }

    private func toggleReadButton(for item: NotificationItem) -> NotificationButton {
        NotificationButton(
            command: .toggleRead,
            title: localizer.string(item.isUnread ? "notifications.markRead" : "notifications.markUnread")
        )
    }

    private func facts(of item: NotificationItem) -> [NotificationFact] {
        var facts = (item.facts.isEmpty ? executionFacts(of: item) : item.facts).map(Self.inWords)
        if let shown = store.shownAccount, store.isDemo {
            // Keel's own market has no account of IBKR, also in what an older Keel wrote down.
            facts = facts.map { $0.label == "Account" ? NotificationFact(label: $0.label, value: store.modeText(of: shown)) : $0 }
        }
        let scopedEngine = engine.at(item.timestamp)
        switch item.kind {
        case .fill, .order, .reject, .connection, .system:
            let localMoment = localizer.clock.wallTime(of: item.timestamp)
            let localNow = localizer.clock.wallTime(of: store.clock.now)
            let isToday = localMoment.date == localNow.date
            facts = facts.map(scopedEngine.fact)
            let timeValue: String
            if localizer.clock.isDefault {
                let t = localizer.clock.time(minute: localMoment.minuteOfDay)
                timeValue = isToday
                    ? localizer.slotted("notifications.fact.time.today", ["t": t])
                    : localizer.slotted("notifications.fact.time.day", ["t": t, "day": dayNames.weekdayAndDate(localMoment.date)])
            } else {
                let zoned = localizer.formattedTimeWithZone(of: item.timestamp)
                timeValue = isToday
                    ? localizer.slotted("time.notifications.fact.time.today", ["t": zoned])
                    : localizer.slotted("time.notifications.fact.time.day", ["t": zoned, "day": dayNames.weekdayAndDate(localMoment.date)])
            }
            facts.append(NotificationFact(
                label: localizer.string(Self.carriesTimeOfIB(item) ? "notifications.fact.time" : "notifications.fact.keelTime"),
                value: timeValue
            ))
            return facts
        case .priceAlert, .optionRisk:
            return facts.map(scopedEngine.fact)
        }
    }

    /// IB sends a time with a fill. Every other entry has the time of this Mac: when Keel heard of it, or found it out (A111).
    private static func carriesTimeOfIB(_ item: NotificationItem) -> Bool { item.kind == .fill }

    /// `SLD 50 AAPL @ 222.80`, as IB writes a side and as an earlier Keel kept it, in words.
    private static func inWords(_ fact: NotificationFact) -> NotificationFact {
        guard fact.label == "Fill" else { return fact }
        for (code, word) in [("BOT ", "Bought "), ("SLD ", "Sold ")] where fact.value.hasPrefix(code) {
            return NotificationFact(label: fact.label, value: word + fact.value.dropFirst(code.count))
        }
        return fact
    }

    /// The entry of a fill. IB numbers a fill once for ever, Keel's own market begins again at every start: without the second in which it
    /// happened the fill of today would take the place of an older one, and the number at the bell would stand still.
    static func noteId(of fill: OrderExecution) -> String { "fill-\(fill.execId)-\(Int(fill.timestamp.timeIntervalSince1970))" }

    /// A fill that IB reported in this session, with what IB said about it since. An older Keel wrote the entry without the second.
    private func executionFacts(of item: NotificationItem) -> [NotificationFact] {
        guard item.kind == .fill, item.id.hasPrefix("fill-"), let fill = store.liveExecutions.first(where: {
            Self.noteId(of: $0) == item.id || ("fill-\($0.execId)" == item.id && abs($0.timestamp.timeIntervalSince(item.timestamp)) < 1)
        }) else {
            return []
        }
        let price = KeelFormat.price(fill.price, isOption: fill.contract.kind == .option)
        let trade = "\(fill.side == .buy ? "Bought" : "Sold") \(KeelFormat.quantity(fill.quantity)) \(fill.contract.displayLabel) @ \(price)"
        var facts = [NotificationFact(label: "Fill", value: "\(trade) \u{00B7} \(fill.venue)")]
        if let commission = fill.commission {
            facts.append(NotificationFact(label: "Commission", value: KeelFormat.decimal(commission, decimals: 2)))
        }
        if let realized = fill.realizedPnL {
            facts.append(NotificationFact(label: "Realized", value: KeelFormat.signed(realized)))
        }
        return facts
    }

    // MARK: Timeline

    private func timeline(of entry: StoredNotificationEntry) -> [NotificationTimelineStep] {
        let item = entry.item
        let time = localizer.formattedTime(of: item.timestamp)
        let title = engine.title(of: item)
        switch item.kind {
        case .connection:
            return connectionTimeline(of: item, time: time)
        case .system:
            return systemTimeline(of: item, time: time, title: title)
        case .reject: return failedSteps(of: entry, time: time)
        // A closing order can be stopped before it leaves: nothing was sent then.
        case .order where item.order?.isClosingNotSent == true: return failedSteps(of: entry, time: time)
        case .fill:
            return [step("", "working"), NotificationTimelineStep(timeText: time, text: title)]
        case .priceAlert:
            return alertTimeline(of: item, time: time, title: title)
        case .optionRisk:
            let underlying = item.facts.first { $0.label == "Underlying" }?.value ?? item.symbol ?? ""
            return [step(time, "checked", ["v": underlying])]
        case .order:
            return [NotificationTimelineStep(timeText: time, text: title)]
        }
    }

    private func failedSteps(of entry: StoredNotificationEntry, time: String) -> [NotificationTimelineStep] {
        var steps = [
            step(time, entry.item.order?.news == .notArrived ? "notArrived" : "sent"),
            NotificationTimelineStep(timeText: time, text: engine.body(of: entry.item))
        ]
        if entry.activeNeedsAction {
            steps.append(step(localizer.string("notifications.step.now"), "notSent"))
        } else if entry.isHandled {
            steps.append(step("", "handled"))
        }
        return steps
    }

    private func step(_ time: String, _ key: String, _ values: [String: String] = [:]) -> NotificationTimelineStep {
        NotificationTimelineStep(timeText: time, text: localizer.slotted("notifications.step.\(key)", values))
    }

    private func triedStep(_ attempts: Int) -> NotificationTimelineStep {
        NotificationTimelineStep(
            timeText: "",
            text: localizer.counted(attempts, one: "notifications.step.triedOne", many: "notifications.step.tried")
        )
    }

    /// `Caught up 1 bar · 2 fills arrived meanwhile`.
    private func caughtUpStep(bars: Int, fills: Int) -> NotificationTimelineStep {
        var parts: [String] = []
        if bars > 0 { parts.append(localizer.counted(bars, one: "notifications.step.caughtUp.barsOne", many: "notifications.step.caughtUp.bars")) }
        if fills > 0 { parts.append(localizer.counted(fills, one: "notifications.step.caughtUp.fillsOne", many: "notifications.step.caughtUp.fills")) }
        return NotificationTimelineStep(timeText: "", text: parts.joined(separator: " \u{00B7} "))
    }

    /// IBKR's servers were away behind IB Gateway (1100), or the connection to IB Gateway itself ended.
    private func lostStep(_ time: String, isOnlyServers: Bool) -> NotificationTimelineStep {
        isOnlyServers ? step(time, "linkLost") : NotificationTimelineStep(timeText: time, text: localizer.string("outage.step.lost"))
    }

    private func connectionTimeline(of item: NotificationItem, time: String) -> [NotificationTimelineStep] {
        // The outage that is still going on.
        if item.id == store.activeOutageNotificationId, !store.connectionState.isConnected {
            var steps = [lostStep(time, isOnlyServers: store.areServersAway)]
            if case .reconnecting(_, let attempt) = store.connectionState, attempt > 0, !store.areServersAway {
                steps.append(triedStep(attempt))
            }
            return steps + [step("", store.areServersAway ? "waitingServers" : "waiting")]
        }
        // The last outage of this session, with what was caught up.
        if let recovery = store.outageDesk.last, recovery.restoredAt == item.timestamp {
            let found = store.findings(of: recovery)
            var caughtUp = found.isNothing ? [step("", "nothingMissed")] : []
            if found.bars > 0 || found.fills > 0 { caughtUp.append(caughtUpStep(bars: found.bars, fills: found.fills)) }
            func say(_ key: String) { caughtUp.append(NotificationTimelineStep(timeText: "", text: localizer.string(key))) }
            if !found.fillsWereRead { say("outage.fillsNotRead") }
            if found.alertsCameTrue > 0 {
                let text = localizer.counted(found.alertsCameTrue, one: "outage.alert", many: "outage.alerts")
                caughtUp.append(NotificationTimelineStep(timeText: "", text: text))
            }
            if found.alertsNotChecked > 0 {
                let text = localizer.counted(found.alertsNotChecked, one: "outage.alertNotChecked", many: "outage.alertsNotChecked")
                caughtUp.append(NotificationTimelineStep(timeText: "", text: text))
            }
            if found.alerts != .lookedUp { say(found.alerts == .beingLookedUp ? "outage.lookingUp" : "outage.notLookedUp") }
            let series = store.outageDesk.series
            let isOnlyServers = store.outageDesk.lastWasOnlyServers
            var steps = [lostStep(localizer.formattedTime(of: recovery.lostAt), isOnlyServers: isOnlyServers)]
            if let series, series.count > 1 {
                let values = ["n": KeelFormat.integer(series.count), "from": localizer.formattedTime(of: series.firstLostAt, seconds: true)]
                steps.insert(NotificationTimelineStep(timeText: "", text: localizer.slotted("outage.step.times", values)), at: 0)
            }
            // Nobody tries anything while only IBKR's servers are away.
            if !isOnlyServers { steps.append(triedStep(recovery.retryAttempts)) }
            steps.append(
                isOnlyServers ? step(time, recovery.subscriptionsPreservedByGateway ? "restoredKept" : "restoredAsked")
                    : NotificationTimelineStep(timeText: time, text: localizer.string("outage.step.back"))
            )
            return steps + caughtUp
        }
        let facts = Dictionary(item.facts.map { ($0.label, $0.value) }, uniquingKeysWith: { first, _ in first })
        func firstPart(_ label: String) -> String? {
            facts[label]?.components(separatedBy: " \u{00B7} ").first
        }
        if let lost = firstPart("Lost"), let restored = firstPart("Restored") {
            var steps = [step(convertTimelineClock(lost, anchor: item.timestamp), "linkLost")]
            if let attempts = facts["Retries"].flatMap({ Int($0) }) {
                steps.append(triedStep(attempts))
            }
            steps.append(step(convertTimelineClock(restored, anchor: item.timestamp), "restoredKept"))
            let counts = (facts["Backfilled"] ?? "").components(separatedBy: " \u{00B7} ")
                .compactMap { $0.split(separator: " ").first.flatMap { Int($0.replacing(",", with: "")) } }
            if counts.count == 2, counts.contains(where: { $0 > 0 }) {
                steps.append(caughtUpStep(bars: counts[0], fills: counts[1]))
            }
            return steps
        }
        // An outage of an earlier session: its title keeps how long it was.
        func slot(_ name: String, _ keys: [String]) -> String? {
            keys.lazy.compactMap { EngineText.englishTemplate("notifications.text.\($0)").slots(in: item.title)?[name] }.first
        }
        if slot("n", ["lostTimes", "serversLostTimes"]) != nil, item.body.hasPrefix("The first time") { return [step(time, "restored")] }
        if let span = slot("span", ["lostFor", "serversLostFor"]) {
            let parts = span.split(separator: ":").compactMap { Int($0) }
            if parts.count == 2 {
                let lostAt = item.timestamp.addingTimeInterval(-Double(parts[0] * 60 + parts[1]))
                return [
                    lostStep(localizer.formattedTime(of: lostAt), isOnlyServers: slot("span", ["serversLostFor"]) != nil),
                    step(time, "restored")
                ]
            }
        }
        return [lostStep(time, isOnlyServers: item.title.hasPrefix("IBKR "))]
    }

    private func systemTimeline(of item: NotificationItem, time: String, title: String) -> [NotificationTimelineStep] {
        let restarted = item.facts.first { $0.label == "Restart" }?.value
        let reconnected = item.facts.first { $0.label == "Reconnected" }?.value
        if let restarted, let reconnected {
            return [
                step(convertTimelineClock(restarted, anchor: item.timestamp), "restarted"),
                step(convertTimelineClock(reconnected, anchor: item.timestamp), "reconnected")
            ]
        }
        let bodyKey = "notifications.text.reconnectedAfter"
        if let span = EngineText.englishTemplate(bodyKey).slots(in: item.body)?["span"],
           let seconds = Int(span.dropLast()) {
            let restartedAt = item.timestamp.addingTimeInterval(-Double(seconds))
            return [step(localizer.formattedTime(of: restartedAt), "restarted"), step(time, "reconnected")]
        }
        return [NotificationTimelineStep(timeText: time, text: title)]
    }

    /// Converts a stored English NY clock string (e.g. `"1:53 PM ET"`, `"1:53:12 PM ET"`, `"1:53 PM"`) for timeline columns.
    private func convertTimelineClock(_ raw: String, anchor: Date) -> String {
        guard !localizer.clock.isDefault else {
            return raw.components(separatedBy: " ET").first ?? raw
        }
        let stripped = raw.replacingOccurrences(of: " ET", with: "").trimmingCharacters(in: .whitespaces)
        let anchorDay = EasternWallTime(date: anchor).calendarDate
        if let parsed = TradingPhrases.parseEasternClock(stripped) {
            let instant = EasternWallTime(calendarDate: anchorDay, minuteOfDay: parsed.minute, second: parsed.second ?? 0).toDate()
            return localizer.formattedTime(of: instant, seconds: parsed.second != nil)
        }
        return engine.at(anchor).whenText(stripped)
    }

    private func alertTimeline(of item: NotificationItem, time: String, title: String) -> [NotificationTimelineStep] {
        // The entry about a stretch that nobody watched is of no one alert.
        if item.id.hasPrefix("missed-") { return [NotificationTimelineStep(timeText: time, text: title)] }
        let created = alertRule(of: item).map { localizer.clock.wallTime(of: $0.createdAt) }
        let itemDay = localizer.clock.wallTime(of: item.timestamp).date
        let setTime: String
        if let created {
            if created.date == itemDay {
                setTime = localizer.clock.time(minute: created.minuteOfDay)
            } else if created.date.year == itemDay.year {
                setTime = dayNames.date(created.date)
            } else {
                setTime = dayNames.translated("\(created.date.shortLabel) \(created.date.year)")
            }
        } else {
            setTime = ""
        }
        let scopedEngine = engine.at(item.timestamp)
        var steps = [step(setTime, "alertSet")]
        let template = EngineText.englishTemplate("notifications.fact.soundAt")
        let plainTemplate = EngineText.englishTemplate("notifications.fact.soundAtPlain")
        let ofEvent = EngineText.englishTemplate("notifications.fact.eventAt")
        let plainEvent = EngineText.englishTemplate("notifications.fact.eventAtPlain")
        let sounds = item.facts.filter { $0.label.hasPrefix("Sound ") || $0.label.hasPrefix("Silent ") }
        guard sounds.count > 1 else {
            let triggered = item.facts.first { $0.label == "Triggered" }?.value
            let moment: String? = triggered.map { raw in
                let stripped = raw.components(separatedBy: " ET").first ?? raw
                if let translated = scopedEngine.translated(stripped, from: ["notifications.fact.soundAtPlain", "notifications.fact.eventAtPlain"]) {
                    return translated
                }
                return convertTimelineClock(raw, anchor: item.timestamp)
            }
            steps.append(NotificationTimelineStep(timeText: moment ?? time, text: title))
            return steps
        }
        for sound in sounds {
            if sound.label.hasPrefix("Silent ") {
                let raw = sound.value.components(separatedBy: " ET").first ?? sound.value
                let moment = scopedEngine.translated(raw, from: ["notifications.fact.soundAtPlain", "notifications.fact.eventAtPlain"])
                    ?? convertTimelineClock(sound.value, anchor: item.timestamp)
                steps.append(step(moment, "silenced"))
                continue
            }
            // Of a headline or a halt what happened follows its time.
            if let slots = ofEvent.slots(in: sound.value), slots["t"]?.contains(" at ") == false {
                steps.append(NotificationTimelineStep(timeText: convertTimelineClock(slots["t"] ?? "", anchor: item.timestamp), text: slots["event"].map(scopedEngine.value) ?? ""))
            } else if let slots = plainEvent.slots(in: sound.value), slots["t"]?.contains(" at ") == false {
                steps.append(NotificationTimelineStep(timeText: convertTimelineClock(slots["t"] ?? "", anchor: item.timestamp), text: slots["event"].map(scopedEngine.value) ?? ""))
            } else if let slots = template.slots(in: sound.value) {
                steps.append(step(convertTimelineClock(slots["t"] ?? "", anchor: item.timestamp), "soundedAt", ["v": slots["v"].map(scopedEngine.value) ?? ""]))
            } else if let slots = plainTemplate.slots(in: sound.value) {
                steps.append(step(convertTimelineClock(slots["t"] ?? "", anchor: item.timestamp), "soundedAt", ["v": slots["v"].map(scopedEngine.value) ?? ""]))
            } else {
                let raw = sound.value.replacingOccurrences(of: " ET", with: "")
                let moment = scopedEngine.translated(raw, from: ["notifications.fact.soundAtPlain", "notifications.fact.eventAtPlain"])
                    ?? convertTimelineClock(sound.value, anchor: item.timestamp)
                steps.append(step(moment, "sounded"))
            }
        }
        return steps
    }

    // MARK: Sparkline

    /// Needs the five-minute bars of the day of the alert that is shown. The page calls this whenever it draws itself, and
    /// `releaseSparkline()` when it goes out of sight.
    public func needSparkline() {
        guard let key = shownId.flatMap(entry).flatMap({ sparklineKey(of: $0.item) }) else {
            releaseSparkline()
            return
        }
        store.market.setNeeds([.bars(key, count: Self.sparklineBarCount)], for: .notifications)
    }

    public func releaseSparkline() {
        store.market.release(.notifications)
    }

    private func sparklineKey(of item: NotificationItem) -> MarketBarSeriesKey? {
        guard item.kind == .priceAlert, let symbol = item.symbol, alertLevel(of: item) != nil,
              let contract = item.alertedLevel?.optionContract ?? store.equityOrIndexContract(forSymbol: symbol) else { return nil }
        return MarketBarSeriesKey(
            contract: contract,
            interval: .minute5,
            extendedHours: true,
            tradeDate: item.alertedLevel?.tradeDate ?? SessionSchedule.usEquities.tradeDate(at: item.timestamp)
        )
    }

    private func sparkline(for item: NotificationItem, width: Double) -> NotificationSparkline? {
        guard let key = sparklineKey(of: item), let level = alertLevel(of: item), let answered = store.market.bars(key).value else {
            return nil
        }
        let bars = answered.filter { SessionSchedule.usEquities.tradeDate(at: $0.timestamp) == key.tradeDate }
        guard !bars.isEmpty else { return nil }
        let frame = ChartGeometry.frame(
            bars: bars,
            box: ChartBox(width: max(200, width), height: Self.sparklineHeight),
            options: ChartFrameOptions(
                showVolume: false, padTop: 6, padBottom: 6, includePrices: [level], gapRight: 0, minStep: 0, mode: .line
            )
        )
        return NotificationSparkline(
            frame: frame,
            levelY: frame.y(forPrice: level),
            caption: localizer.slotted(
                "notifications.sparkline",
                ["sym": engine.contractLabel(key.contract), "v": KeelFormat.price(level)]
            )
        )
    }

    /// The price the alert stood at when it sounded. An entry of an earlier version does not carry it: there the title has it, and the
    /// alert itself only while it still says the same. The numbers about an option contract are none of the stock's prices.
    private func alertLevel(of item: NotificationItem) -> Double? {
        if let level = item.alertedLevel { return level.price }
        let sentence = item.title.components(separatedBy: " \u{00B7} ").first ?? item.title
        guard sentence.firstMatch(of: /[0-9] [CP]\b/) == nil else { return nil }
        let price = sentence.split(separator: " ")
            .first { $0.wholeMatch(of: /[0-9][0-9,]*\.[0-9]{2,4}/) != nil }
            .flatMap { Double($0.replacingOccurrences(of: ",", with: "")) }
        return price ?? alertRule(of: item).flatMap { $0.summaryText == sentence ? $0.chartLevelPrice : nil }
    }

    private func alertRule(of item: NotificationItem) -> AlertRule? {
        item.kind == .priceAlert ? alertRule(ofNotice: item.id) : nil
    }

    /// The alert behind `alert-<id>-<yyyymmdd>`, when it still exists.
    private func alertRule(ofNotice id: String) -> AlertRule? {
        store.alertEngineState.rules.first { rule in
            let prefix = "alert-\(rule.id)-"
            return id.hasPrefix(prefix) && id.count == prefix.count + 8
        }
    }

    /// Whether the alert that a notice of macOS tells of still exists.
    public func hasAlert(ofNotice id: String) -> Bool { alertRule(ofNotice: id) != nil }

    /// A button in a notice of macOS. It does what the same button in the bell does; the notice may stand in no list, when the
    /// person has switched off that Keel keeps it. The field for the new level opens in the bell, over the chart of the symbol.
    public func press(_ action: AlertPostFireAction, inNotice id: String) async {
        guard !store.isLocked, let rule = alertRule(ofNotice: id) else { return }
        if action == .moveLevel {
            guard rule.chartLevelPrice != nil else { return }
            if let symbol = rule.subject.underlyingSymbol {
                store.setDisplayMode(.list, for: .trade)
                await store.selectSymbol(symbol, page: .trade, tradeSubView: .chart)
            }
            showAlerts(on: nil)
        }
        await perform(action, onAlert: rule.id)
    }

    // MARK: Buttons

    /// The blue button and, when that one fixes an order, the way to where the notification leads.
    private func primaryButtons(for entry: StoredNotificationEntry) -> [NotificationButton] {
        let item = entry.item
        if item.id == store.activeOutageNotificationId, !store.connectionState.isConnected, !store.areServersAway {
            return [NotificationButton(command: .primary, title: localizer.string("phrase.reconnectNow"))]
        }
        let destination = NotificationDestination(rawValue: item.destination) ?? .none
        let gate = store.currentTradeGate(forSymbol: item.symbol)
        let gateReason = gate.isAllowed ? nil : gate.reason
        let title = destinationTitle(destination, symbol: item.symbol)
        if entry.activeNeedsAction, let rejected = rejectedOrder(for: item) {
            let fix = NotificationButton(
                command: .primary,
                title: localizer.string("notifications.go.ticketStop"),
                offReason: gateReason ?? (rejected.isUnknownCombination ? localizer.string("portfolio.menu.legsUnknown") : nil)
            )
            return [fix] + (title.map { [NotificationButton(command: .showDestination, title: $0)] } ?? [])
        }
        if let waiting = waitingOrder(for: item) {
            let mod = store.canOrderBeModified(waiting)
            let change = NotificationButton(
                command: .primary,
                title: localizer.string("review.sent.changePrice"),
                offReason: mod.allowed ? nil : mod.reason
            )
            return [change] + (title.map { [NotificationButton(command: .showDestination, title: $0)] } ?? [])
        }
        return title.map {
            [NotificationButton(command: .primary, title: $0, offReason: destination == .stopTicket ? gateReason : nil)]
        } ?? []
    }

    private func destinationTitle(_ destination: NotificationDestination, symbol: String?) -> String? {
        switch destination {
        case .none, .notificationsPage:
            return nil
        case .chart:
            return symbol.map { localizer.slotted("notifications.go.chart", ["sym": $0]) }
        case .stopTicket, .optionChain, .filled, .orders, .positions:
            return localizer.string("notifications.go.\(destination.rawValue)")
        case .dataBudget:
            return localizer.string("notifications.go.budget")
        case .about:
            return localizer.string("notifications.go.about")
        }
    }

    /// The order that IB turned down, as long as IB still lists it today.
    private func rejectedOrder(for item: NotificationItem) -> Order? {
        guard item.kind == .reject else { return nil }
        let finished = store.liveCompletedOrders.filter { $0.outcome == .rejected }
        let inactive = store.liveOpenOrders
            .filter { order in order.status == .inactive && !finished.contains { $0.order.id == order.id } }
            .map { CompletedOrder(order: $0, outcome: .rejected, statusText: $0.rejectReason ?? "") }
        let rejected = finished + inactive
        if let id = item.facts.first(where: { $0.label == KeelStore.orderIdFact })?.value {
            return rejected.first {
                String($0.order.orderId) == id && (item.symbol == nil || $0.order.contract.symbol == item.symbol)
            }?.order
        }
        return rejected.first { completed in
            (item.symbol == nil || completed.order.contract.symbol == item.symbol)
                && item.body == "IBKR: \(completed.order.rejectReason ?? completed.displayStatusText)."
        }?.order
    }

    /// The waiting closing order named by a `waits-<id>` entry, while it still works.
    private func waitingOrder(for item: NotificationItem) -> Order? {
        guard item.id.hasPrefix("waits-") else { return nil }
        let orderId = String(item.id.dropFirst("waits-".count))
        return store.liveOpenOrders.first { $0.id == orderId && $0.status.isWorking }
    }

    private func afterSoundButtons(for item: NotificationItem) -> [NotificationButton] {
        guard let rule = alertRule(of: item) else { return [] }
        let today = SessionSchedule.usEquities.tradeDate(at: store.clock.now)
        return rule.postFireActions(on: today)
            .filter { $0 != .moveLevel || rule.chartLevelPrice != nil }
            .map { NotificationButton(command: .afterSound($0), title: title(of: $0)) }
    }

    private func title(of action: AlertPostFireAction) -> String {
        localizer.string("alerts.after.\(action.rawValue)")
    }

    /// The context menu of a notification.
    public func menu(for id: String) -> [NotificationMenuEntry] {
        guard let entry = entry(id) else { return [] }
        var menu = primaryButtons(for: entry).map { NotificationMenuEntry.item($0, isDestructive: false) }
        func add(_ command: NotificationCommand, _ key: String, isDestructive: Bool = false) {
            menu.append(.item(
                NotificationButton(command: command, title: localizer.string("notifications.\(key)")),
                isDestructive: isDestructive
            ))
        }
        menu.append(.item(toggleReadButton(for: entry.item), isDestructive: false))
        if entry.activeNeedsAction {
            add(.setHandled(true), "handled")
        } else if entry.isHandled {
            add(.setHandled(false), "unhandled")
        }
        add(.replayMoment, "replayMoment")
        add(.openNotificationSettings, "openSettings")
        menu.append(.separator)
        add(.delete, "delete", isDestructive: true)
        return menu
    }

    // MARK: Doing It

    /// Runs a button or a menu command. The answer says where it led.
    @discardableResult
    public func perform(_ command: NotificationCommand, on id: String) async -> NotificationDestination {
        guard let entry = entry(id) else { return .none }
        switch command {
        case .primary:
            guard primaryButtons(for: entry).first?.offReason == nil else { return .none }
            store.setSelection(.notification(id: id))
            if id == store.activeOutageNotificationId, !store.connectionState.isConnected {
                await store.reconnectNow()
            } else if entry.activeNeedsAction, let order = rejectedOrder(for: entry.item) {
                await store.setNotificationRead(id: id, true)
                if !order.isCombo {
                    await store.selectSymbol(order.contract.symbol, page: .trade)
                    store.setSelection(.notification(id: id))
                }
                await store.openOrderTicket(correcting: order)
            } else if let waiting = waitingOrder(for: entry.item) {
                await store.setNotificationRead(id: id, true)
                await store.openOrderChange(id: waiting.id)
            } else {
                return await openDestination(of: id)
            }
        case .showDestination:
            return await openDestination(of: id)
        case .toggleRead:
            await store.setNotificationRead(id: id, entry.item.isUnread)
        case .setHandled(let isHandled):
            await store.setNotificationHandled(id: id, isHandled)
        case .replayMoment:
            replay(entry.item.timestamp)
        case .openNotificationSettings:
            openSettings()
        case .delete:
            await delete(id)
        case .afterSound(let action):
            guard let rule = alertRule(of: entry.item) else { return .none }
            await perform(action, onAlert: rule.id)
        }
        return .none
    }

    /// Marks the notification as read and goes where it leads. The Portfolio tab is the caller's.
    private func openDestination(of id: String) async -> NotificationDestination {
        guard let item = entry(id)?.item else { return .none }
        if item.isUnread {
            await store.setNotificationRead(id: id, true)
        }
        let destination = NotificationDestination(rawValue: item.destination) ?? .none
        switch destination {
        case .none:
            break
        case .chart, .optionChain, .stopTicket:
            guard let symbol = item.symbol else { return .none }
            if destination == .optionChain {
                await store.openOptionChain(of: symbol, at: store.optionContract(named: item))
            } else {
                store.setDisplayMode(.list, for: .trade)
                await store.selectSymbol(symbol, page: .trade, tradeSubView: .chart)
            }
            if destination == .stopTicket {
                store.openReplacementStopTicket(symbol: symbol, rejected: RejectedStop(notificationTitle: item.title))
            }
        case .filled:
            await store.navigate(to: .portfolio)
        case .positions:
            await store.showPosition(namedBy: item)
            return destination
        case .orders:
            await store.navigate(to: .portfolio)
            store.setPortfolioOrderSymbolFilter(nil)
            if let row = store.rowOfOrder(named: item) {
                store.setSelection(row)
                return destination
            }
        case .notificationsPage:
            category = .kind(item.kind)
            await store.navigate(to: .notifications)
            changed()
        case .dataBudget:
            store.openSettings(pane: .dataBudget)
        case .about:
            store.openSettings(pane: .about)
        }
        // The notification stays the selected thing, so its preview stays open.
        store.setSelection(.notification(id: id))
        return destination
    }

    /// Deletes with Undo. The selection moves to the next row of the list, or to the one before at its end.
    public func delete(_ id: String) async {
        let list = isPopoverOpen ? entries.filter { filter.matches($0.item) } : pageEntries
        let wasShown = selectedId == id || (selectedId == nil && list.first?.id == id)
        let place = list.firstIndex { $0.id == id }
        await store.deleteNotification(id: id)
        if wasShown, let place {
            let next = place + 1 < list.count ? list[place + 1] : (place > 0 ? list[place - 1] : nil)
            store.setSelection(next.map { .notification(id: $0.id) })
        }
        changed()
    }

    /// Shows the market as it was at that moment. The evening after 8:00 PM ET belongs to the next trading day.
    private func replay(_ timestamp: Date) {
        let day = SessionSchedule.usEquities.tradeDate(at: timestamp)
        let moment = EasternWallTime(date: timestamp)
        let minute = moment.minuteOfDay + moment.calendarDate.calendarDays(from: day) * 1_440
        store.enterReplay(dayOffset: day.calendarDays(from: store.replayEngine.liveTradeDate), relativeMinuteET: minute)
    }

    // MARK: Keys

    /// Up and Down walk the list, Space previews the chosen bell row, Return does the first button, U marks as read or unread,
    /// Delete deletes with Undo. They act on the popover while it is open, and on the page while it is shown.
    public func handleKey(_ event: KeyInputEvent) async -> Bool {
        let overlays = store.overlays
        guard !event.isEditingText,
              event.modifiers.isDisjoint(with: [.command, .control, .option]),
              overlays.sheet == nil, overlays.auxiliaryWindow == nil,
              overlays.contextMenu == nil, overlays.openMenuId == nil,
              overlays.confirmationAlert == nil,
              !store.isOrderReviewOpen, !store.isReviewBeingSent else {
            return false
        }
        let inPopover = isPopoverOpen
        if inPopover {
            if event.key == .space, event.modifiers.isEmpty {
                guard !event.isRepeat else { return true }
                _ = openPreviewFromBell()
                return true
            }
            if tab == .alerts {
                switch event.key {
                case .arrowDown:
                    return walkAlerts(by: 1)
                case .arrowUp:
                    return walkAlerts(by: -1)
                default:
                    return false
                }
            }
        }
        guard inPopover ? tab == .notifications : store.navigation.page == .notifications else { return false }

        switch event.key {
        case .arrowDown:
            return walk(by: 1, inPopover: inPopover)
        case .arrowUp:
            return walk(by: -1, inPopover: inPopover)
        default:
            break
        }
        let id = inPopover ? selectedId : shownId
        guard let id, entry(id) != nil else { return false }
        switch event.key {
        case .return:
            if inPopover {
                await openFromPopover(id)
            } else {
                await perform(.primary, on: id)
            }
        case .character(let text) where text.uppercased() == "U":
            await perform(.toggleRead, on: id)
        case .delete, .forwardDelete:
            await delete(id)
        default:
            return false
        }
        return true
    }

    private func walk(by step: Int, inPopover: Bool) -> Bool {
        let ids = (inPopover ? popoverGroups : pageGroups).flatMap(\.rows).map(\.id)
        guard !ids.isEmpty else { return false }
        let next: Int
        if let current = ids.firstIndex(where: { $0 == selectedId }) {
            next = current + step
        } else {
            // Nothing is selected: the popover starts at its first row, the page already shows it.
            next = inPopover ? 0 : max(0, step)
        }
        store.setSelection(.notification(id: ids[min(max(next, 0), ids.count - 1)]))
        changed()
        return true
    }

    /// Visible rows of the bell's Alerts tab (alerts first, then risks under From Your Positions).
    public var shownBellAlertRows: [BellPopoverRow] {
        store.bellVisibleAlertTabRows(alertSymbol: alertSymbol)
    }

    /// The currently chosen row in the bell's visible list (`tab`, `filter`, `alertSymbol`), or `nil` when none is shown (`A170`).
    public func chosenVisibleBellRow() -> BellPopoverRow? {
        switch tab {
        case .notifications:
            guard selectedRiskId == nil, let id = selectedId else { return nil }
            let visibleIds = store.bellVisibleNotificationEntries(filter: filter).map(\.id)
            guard visibleIds.contains(id) else { return nil }
            return .notification(id: id)
        case .alerts:
            let rows = shownBellAlertRows
            if let riskId = selectedRiskId {
                return rows.first {
                    if case .risk(let id, _) = $0 { return id == riskId }
                    return false
                }
            }
            if case .alert(let ruleId)? = store.selection {
                return rows.first { $0 == .alert(id: ruleId) }
            }
            return nil
        }
    }

    /// Closes the bell and opens the preview of the chosen visible row in one step (`A170`).
    @discardableResult
    public func openPreviewFromBell() -> Bool {
        guard isPopoverOpen, let row = chosenVisibleBellRow() else { return false }
        return store.openPeekFromBell(row: row, tab: tab, filter: filter, alertSymbol: alertSymbol)
    }

    private func walkAlerts(by step: Int) -> Bool {
        let rows = shownBellAlertRows
        guard !rows.isEmpty else { return false }
        let next: Int
        if let current = chosenVisibleBellRow(), let index = rows.firstIndex(of: current) {
            next = index + step
        } else {
            next = 0
        }
        switch rows[min(max(next, 0), rows.count - 1)] {
        case .alert(let id):
            selectAlert(id)
        case .risk(let id, _):
            selectRisk(id)
        case .notification:
            return false
        }
        changed()
        return true
    }

    // MARK: Alerts Tab

    private var shownRules: [AlertRule] {
        store.alertEngineState.rules.filter { alertSymbol == nil || $0.subject.underlyingSymbol == alertSymbol }
    }

    public var alertRows: [AlertListRow] {
        let states = store.alertStatusLines()
        let texts = AlertTexts(engine: store.engineText)
        let today = SessionSchedule.usEquities.tradeDate(at: store.clock.now)
        return shownRules.map { rule in
            let state = engine.alertStatus(states[rule.id] ?? "")
            let isWithoutLine = states[rule.id] == AlertEvaluator.noLineStatus
            let symbol = rule.subject.underlyingSymbol
            let quote = symbol.flatMap { store.equityOrIndexContract(forSymbol: $0) }.flatMap(store.liveQuote)
            let offers = rule.sounds(on: today).isEmpty ? [] : rule.postFireActions(on: today)
            // The remark that made place for the distance to the market stands in the help (`A107`).
            let remark = store.alertRemark(rule).map { engine.alertStatus($0) }
            return AlertListRow(
                id: rule.id,
                symbol: symbol,
                sentence: engine.alertSentence(rule).withSignsKept,
                note: rule.note,
                stateText: [state, texts.repeatTitle(rule.repeatRule)].filter { !$0.isEmpty }.joined(separator: " \u{00B7} "),
                stateHelp: remark == state ? nil : remark,
                isDelayed: quote?.feedKind == .delayed,
                isOn: rule.isEnabled,
                isSelected: selectedRiskId == nil && store.selection == .alert(id: rule.id),
                switchTooltip: localizer.string(rule.isEnabled ? "notifications.alerts.pause.tip" : "notifications.alerts.resume.tip"),
                afterSound: offers
                    .filter { $0 == .notAgainToday || ($0 == .moveLevel && rule.chartLevelPrice != nil) }
                    .map { AlertRowButton(command: .afterSound($0), title: title(of: $0)) },
                freeLine: isWithoutLine
                    ? AlertRowButton(command: .freeLine, title: localizer.string("notifications.go.budget"))
                    : nil
            )
        }
    }

    public var alertCountText: String { KeelFormat.integer(shownRules.count) }

    /// The chip that says the list is limited to one symbol, or `nil`.
    public var alertSymbolChip: String? {
        alertSymbol.map { localizer.slotted("notifications.alerts.only", ["sym": $0]) }
    }

    public var alertSymbolChipTooltip: String { localizer.string("notifications.alerts.only.tip") }
    public var addAlertTitle: String { localizer.string("notifications.alerts.add") }
    public var addAlertTooltip: String { localizer.string("notifications.alerts.add.tip") }
    public var editAlertTitle: String { localizer.string("notifications.alerts.edit") }
    public var deleteAlertTitle: String { localizer.string("notifications.alerts.delete") }

    public var alertsEmptyText: String {
        alertSymbol.map { localizer.slotted("notifications.alerts.emptySymbol", ["sym": $0]) }
            ?? localizer.string("notifications.alerts.empty")
    }

    /// `"Frozen since 1:52 PM ET: distances wait for IB Gateway."`
    public var alertsFrozenText: String? {
        guard !store.connectionState.isConnected else { return nil }
        guard !store.isAwaitingFirstConnection else { return localizer.string("start.alertsWait") }
        let lostAt = store.currentLostConnectionAt() ?? store.clock.now
        let key = store.isOnlyIBKRAway ? "notifications.alerts.serversAway" : "notifications.alerts.frozen"
        return localizer.slotted(key, ["t": localizer.standingTime(lostAt, now: store.clock.now)])
    }

    public var alertsFooter: String { store.phraseBook.alertProvenanceFull }

    /// Opens the New Alert window, for the symbol the list is limited to or for the one that is shown.
    public func addAlert() async {
        let symbol = alertSymbol
        store.closePopover()
        if let symbol {
            store.openAlertWindow(.symbol(symbol))
        } else {
            _ = await store.dispatchCommand(.alert)
        }
    }

    public func alertMenu(for id: String) -> [AlertRowMenuEntry] {
        guard let rule = store.alertEngineState.rules.first(where: { $0.id == id }) else { return [] }
        func item(_ command: AlertRowCommand, _ title: String, isChecked: Bool = false, isDestructive: Bool = false) -> AlertRowMenuEntry {
            .item(AlertRowButton(command: command, title: title), isChecked: isChecked, isDestructive: isDestructive)
        }
        var menu: [AlertRowMenuEntry] = []
        if let symbol = rule.subject.underlyingSymbol {
            menu.append(item(.showChart, localizer.slotted("notifications.go.chart", ["sym": symbol])))
        }
        menu.append(item(.edit, editAlertTitle))
        menu.append(item(.setOn(!rule.isEnabled), localizer.string("notifications.alerts.turnedOn"), isChecked: rule.isEnabled))
        menu.append(.separator)
        menu.append(item(.delete, deleteAlertTitle, isDestructive: true))
        return menu
    }

    public func selectAlert(_ id: String) {
        selectedRiskId = nil
        store.setSelection(.alert(id: id))
    }

    public func perform(_ command: AlertRowCommand, onAlert id: String) async {
        guard store.alertEngineState.rules.contains(where: { $0.id == id }) else { return }
        switch command {
        case .delete:
            if levelEditor?.ruleId == id {
                levelEditor = nil
            }
            await store.performAlertRowCommand(.delete, onAlert: id)
        case .afterSound(.moveLevel):
            beginMovingLevel(of: id)
        case .showChart, .edit, .setOn, .afterSound, .freeLine:
            await store.performAlertRowCommand(command, onAlert: id)
        }
    }

    private func perform(_ action: AlertPostFireAction, onAlert id: String) async {
        switch action {
        case .watchAgain, .turnOff, .notAgainToday:
            await store.performAlertRowCommand(.afterSound(action), onAlert: id)
        case .moveLevel:
            beginMovingLevel(of: id)
        }
    }

    // MARK: Move Level

    /// Opens the field with a level beyond the current price that no other alert on that side uses.
    public func beginMovingLevel(of id: String) {
        let act = LoggedAct(store.log, "begin-moving-alert-level", ["alert": id]); defer { act.end() }
        guard let rule = store.alertEngineState.rules.first(where: { $0.id == id }),
              let price = store.alertMarketPrice(for: rule) else {
            act.no("no such alert, or no price for it")
            return
        }
        let others = store.alertEngineState.rules
            .filter { $0.id != id && $0.isEnabled && $0.subject.contract?.id == rule.subject.contract?.id }
            .compactMap(\.chartLevelPrice)
        let level = rule.suggestedMoveLevel(from: price, existingLevelsOnSameSide: others)
        levelEditor = AlertLevelEditor(
            ruleId: id,
            sentence: engine.alertSentence(rule).withSignsKept,
            text: KeelFormat.typedPrice(level, isOption: rule.subject.contract?.kind == .option),
            isValid: true
        )
        changed()
    }

    public func typeLevel(_ text: String) {
        levelEditor?.text = text
        levelEditor?.isValid = Self.price(from: text) != nil
        changed()
    }

    public func cancelMovingLevel() {
        let act = LoggedAct(store.log, "cancel-moving-alert-level"); defer { act.end() }
        levelEditor = nil
        changed()
    }

    /// Return in the field: moves the alert and turns it on again. The field stays open while the price cannot be read.
    @discardableResult
    public func commitLevel() async -> Bool {
        let act = LoggedAct(store.log, "commit-alert-level", ["alert": levelEditor?.ruleId]); defer { act.end() }
        guard let editor = levelEditor, let level = Self.price(from: editor.text) else { return act.no("the price cannot be read") }
        levelEditor = nil
        let saved = (await act.attempt("move alert level") { try await store.moveAlertLevel(id: editor.ruleId, to: level) }) != nil
        changed()
        return saved
    }

    private static func price(from text: String) -> Double? {
        let digits = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "")
        guard digits.wholeMatch(of: /[0-9]*\.?[0-9]+/) != nil, let price = Double(digits), price > 0 else { return nil }
        return price
    }

    // MARK: Do Not Disturb

    /// `"Quiet until 3:10 PM"` while alerts are silent.
    public var quietText: String? {
        guard case .until(let end) = store.alertEngineState.doNotDisturb.normalized(at: store.clock.now) else { return nil }
        return localizer.slotted("alerts.quiet.until", ["t": localizer.formattedTime(of: end)])
    }

    public var quietTitle: String { localizer.string("alerts.quiet") }
    public var quietForOneHourTitle: String { localizer.string("alerts.quiet.hour") }
    public var quietUntilNineTitle: String {
        localizer.formattedQuietUntilNine(on: EasternWallTime(date: store.clock.now).calendarDate)
    }
    public var quietOffTitle: String { localizer.string("alerts.quiet.off") }

    public func beQuietForOneHour() { store.setAlertsQuiet(.forOneHour(from: store.clock.now)) }
    public func beQuietUntilNine() { store.setAlertsQuiet(.untilNineAMET(from: store.clock.now)) }
    public func endQuiet() { store.setAlertsQuiet(.off) }

    // MARK: From Your Positions

    public var riskRows: [PositionRiskRow] {
        store.positionRisks().filter { alertSymbol == nil || $0.underlyingSymbol == alertSymbol }.map { risk in
            let text = engine.risk(risk)
            return PositionRiskRow(
                id: risk.id,
                positionId: risk.positionId,
                symbol: risk.underlyingSymbol,
                title: text.title,
                text: text.text,
                isUrgent: risk.isUrgent,
                isSelected: risk.id == selectedRiskId,
                openTitle: risk.opensOptionChain
                    ? localizer.string("notifications.go.chain")
                    : localizer.slotted("notifications.go.chart", ["sym": risk.underlyingSymbol]),
                opensOptionChain: risk.opensOptionChain
            )
        }
    }

    public var risksTitle: String { localizer.string("notifications.risks") }
    /// Nothing in the positions needs a look: that can be said only of positions that IB Gateway has named.
    public var risksEmptyText: String {
        if store.replayEngine.isReplaying == false, !store.arePositionsKnown { return localizer.string("portfolio.positionsAwaited") }
        return noRisksText
    }

    /// How many there are, or nothing while nobody knows.
    public var riskCountText: String? {
        let count = riskRows.count
        return count > 0 || store.replayEngine.isReplaying || store.arePositionsKnown ? KeelFormat.integer(count) : nil
    }

    private var noRisksText: String {
        alertSymbol.map { localizer.slotted("notifications.risks.noneSymbol", ["sym": $0]) } ?? localizer.string("notifications.risks.none")
    }
    public var showInPortfolioTitle: String { localizer.string("notifications.risks.portfolio") }

    public func selectRisk(_ id: String) {
        let act = LoggedAct(store.log, "select-risk", ["id": id]); defer { act.end() }
        selectedRiskId = id
        store.notifyT16StateChanged()
        changed()
    }

    public func openRisk(_ id: String) async {
        let act = LoggedAct(store.log, "open-risk", ["id": id]); defer { act.end() }
        guard let risk = store.positionRisks().first(where: { $0.id == id }) else { act.no("the risk is gone"); return }
        if risk.opensOptionChain {
            let contract = store.effectivePositions.first { $0.id == risk.positionId }?.contract
            await store.openOptionChain(of: risk.underlyingSymbol, at: contract)
        } else {
            store.setDisplayMode(.list, for: .trade)
            await store.selectSymbol(risk.underlyingSymbol, page: .trade, tradeSubView: .chart)
        }
        selectedRiskId = id
        changed()
    }

    public func showRiskInPortfolio(_ id: String) async {
        let act = LoggedAct(store.log, "show-risk-in-portfolio", ["id": id]); defer { act.end() }
        guard let risk = store.positionRisks().first(where: { $0.id == id }) else { act.no("the risk is gone"); return }
        store.closePopover()
        await store.navigate(to: .portfolio)
        store.selectPortfolioTab(.positions)
        store.setSelection(.position(id: risk.positionId))
        changed()
    }
}

/// The stop that the title of its rejection names: `Order rejected · Sell 50 AAPL stop 220.00`.
public struct RejectedStop: Sendable, Hashable {
    public let side: OrderSide
    public let quantity: Int
    public let stopPrice: Double

    public init?(notificationTitle title: String) {
        guard let match = title.firstMatch(of: #/(?i)\b(Buy|Sell)\s+([\d,]+)\s+\S+\s+stop\s+([\d,.]+)/#),
              let quantity = Int(match.2.replacing(",", with: "")), quantity > 0,
              let price = Double(match.3.replacing(",", with: "")), price > 0 else { return nil }
        side = match.1.lowercased() == "buy" ? .buy : .sell
        self.quantity = quantity
        stopPrice = price
    }
}

extension OrderDraft {
    /// A ticket with the fields of an order that IB turned down, ready to be corrected.
    public init(correcting order: Order) {
        var draft = OrderTicketViewModel.draft(for: order)
        draft.id = UUID().uuidString
        draft.quantity = max(1, order.remainingQuantity.wholeShares)
        draft.note = order.orderRef
        draft.isTouched = true
        self = draft
    }
}
