import Foundation
import KeelDomain

/// Bell popover filter chips (`All / Unread / Trading / Connection`, `notifications.js` `FILTERS`).
public enum NotificationPopoverFilter: String, Sendable, Hashable, Codable, CaseIterable {
    case all = "all"
    case unread = "unread"
    case trading = "trading"
    case connection = "connection"

    public var label: String {
        switch self {
        case .all: return "All"
        case .unread: return "Unread"
        case .trading: return "Trading"
        case .connection: return "Connection"
        }
    }

    public func matches(_ item: NotificationItem) -> Bool {
        switch self {
        case .all:
            return true
        case .unread:
            return item.isUnread
        case .trading:
            switch item.kind {
            case .fill, .order, .reject, .priceAlert, .optionRisk:
                return true
            case .connection, .system:
                return false
            }
        case .connection:
            switch item.kind {
            case .connection, .system:
                return true
            case .fill, .order, .reject, .priceAlert, .optionRisk:
                return false
            }
        }
    }
}

/// Left-column reading-page category on `⇧⌘N` Notifications (`Needs Action` open by default, `FEATURE-SPEC.md` §7, `notifications.js` `CATS`).
public enum NotificationPageCategory: Sendable, Hashable, Codable {
    case needsAction
    case all
    case unread
    case kind(NotificationKind)

    public static let allCategories: [NotificationPageCategory] =
        [.needsAction, .all, .unread] + NotificationKind.allCases.map { .kind($0) }

    public var label: String {
        switch self {
        case .needsAction: return "Needs Action"
        case .all: return "All"
        case .unread: return "Unread"
        case .kind(let kind): return kind.label
        }
    }

    public func matches(_ entry: StoredNotificationEntry) -> Bool {
        switch self {
        case .needsAction:
            return entry.activeNeedsAction
        case .all:
            return true
        case .unread:
            return entry.item.isUnread
        case .kind(let targetKind):
            return entry.item.kind == targetKind
        }
    }
}

/// Chronological day group header in the Bell popover and `⇧⌘N` middle list (`Today / Yesterday / This Week / Earlier`, `notifications.js` `dayGroup`).
public enum NotificationDayBucket: String, Sendable, Hashable, Codable, CaseIterable {
    case today = "Today"
    case yesterday = "Yesterday"
    case thisWeek = "This Week"
    case earlier = "Earlier"

    public static func bucket(for timestamp: Date, relativeTo now: Date) -> NotificationDayBucket {
        let itemDay = EasternWallTime(date: timestamp).calendarDate
        let nowDay = EasternWallTime(date: now).calendarDate
        let delta = itemDay.calendarDays(from: nowDay)
        if delta >= 0 {
            return .today
        }
        if delta == -1 {
            return .yesterday
        }
        if delta >= -4 {
            return .thisWeek
        }
        return .earlier
    }
}

/// Grouped slice of notifications sharing a `NotificationDayBucket`.
public struct NotificationDayGroup: Sendable, Hashable, Codable, Identifiable {
    public let bucket: NotificationDayBucket
    public let entries: [StoredNotificationEntry]

    public init(bucket: NotificationDayBucket, entries: [StoredNotificationEntry]) {
        self.bucket = bucket
        self.entries = entries
    }

    public var id: String { bucket.rawValue }
    public var title: String { bucket.rawValue }
}

/// Toolbar Bell badge count and urgency state (`FEATURE-SPEC.md` §1, `notifications.js` `bellVals`).
public struct NotificationBadgeSummary: Sendable, Hashable, Codable {
    public let unreadCount: Int
    public let needsActionCount: Int
    public let isUrgent: Bool

    public init(unreadCount: Int, needsActionCount: Int, isUrgent: Bool) {
        self.unreadCount = max(0, unreadCount)
        self.needsActionCount = max(0, needsActionCount)
        self.isUrgent = isUrgent
    }

    public var isVisible: Bool {
        unreadCount > 0 || isUrgent
    }

    public var badgeText: String {
        unreadCount > 0 ? String(unreadCount) : ""
    }
}

/// Persisted notification record pairing `KeelDomain.NotificationItem` with reversible `"I’ve Handled It"` tracking (`FEATURE-SPEC.md` §7).
public struct StoredNotificationEntry: Sendable, Hashable, Codable, Identifiable {
    public let item: NotificationItem
    public let isHandled: Bool
    public let originallyNeededAction: Bool

    public init(
        item: NotificationItem,
        isHandled: Bool = false,
        originallyNeededAction: Bool? = nil
    ) {
        let baseNeedsAction = originallyNeededAction ?? (item.needsAction || isHandled)
        let activeNeedsAction = baseNeedsAction && !isHandled
        self.originallyNeededAction = baseNeedsAction
        self.isHandled = isHandled
        self.item = NotificationItem(
            id: item.id,
            timestamp: item.timestamp,
            kind: item.kind,
            symbol: item.symbol,
            title: item.title,
            body: item.body,
            lead: item.lead,
            actionGuidance: item.actionGuidance,
            destination: item.destination,
            actionLabel: item.actionLabel,
            facts: item.facts,
            needsAction: activeNeedsAction,
            isUnread: item.isUnread,
            alertedLevel: item.alertedLevel,
            order: item.order
        )
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedItem = try container.decode(NotificationItem.self, forKey: .item)
        let decodedHandled = try container.decodeIfPresent(Bool.self, forKey: .isHandled) ?? false
        let decodedOrig = try container.decodeIfPresent(Bool.self, forKey: .originallyNeededAction)
        self.init(
            item: decodedItem,
            isHandled: decodedHandled,
            originallyNeededAction: decodedOrig
        )
    }

    public var id: String { item.id }
    public var activeNeedsAction: Bool { originallyNeededAction && !isHandled }

    public func redactedForLockedScreen() -> StoredNotificationEntry {
        StoredNotificationEntry(
            item: item.redactedForLockedScreen(),
            isHandled: isHandled,
            originallyNeededAction: originallyNeededAction
        )
    }
}

private struct NotificationPersistenceEnvelope: Sendable, Codable {
    var schemaVersion: Int = 1
    var retentionDays: Int
    var entries: [StoredNotificationEntry]
}

/// Local 90-day notification store persisted in `data/notifications.json` (`FEATURE-SPEC.md` §1, §7, `LOCK-SPEC.md` §5).
///
/// - Retains notifications for up to `retentionDays` (default `90` days) relative to the supplied `KeelClock`/reference `Date`.
/// - Pruning or deleting notifications never removes fills or cancelled orders from `Portfolio`.
public actor NotificationStore {
    public static let defaultRetentionDays: Int = 90
    private static let secondsPerDay: TimeInterval = 86_400

    private let diskStore: DiskStore
    private let undoStack: UndoStack?
    private var retentionDays: Int
    private var entries: [StoredNotificationEntry] = []
    private var hasLoadedFromDisk: Bool = false

    public init(
        diskStore: DiskStore,
        undoStack: UndoStack? = nil,
        retentionDays: Int = NotificationStore.defaultRetentionDays
    ) {
        self.diskStore = diskStore
        self.undoStack = undoStack
        self.retentionDays = max(1, retentionDays)
    }

    /// Loads `data/notifications.json` (accepting either the structured envelope or a plain `[NotificationItem]` array) and prunes items older than `retentionDays` relative to `now`.
    @discardableResult
    public func load(asOf now: Date? = nil) async throws(StorageError) -> [StoredNotificationEntry] {
        let url = diskStore.notificationsFileURL
        if await diskStore.holdsPlainList(at: url) {
            let legacyItems = try await diskStore.readKept([NotificationItem].self, at: url, defaults: []) ?? []
            entries = Self.sortedDescending(legacyItems.map { StoredNotificationEntry(item: $0) })
        } else {
            let none = NotificationPersistenceEnvelope(retentionDays: retentionDays, entries: [])
            let envelope = try await diskStore.readKept(
                NotificationPersistenceEnvelope.self, at: url, defaults: none, newestVersion: none.schemaVersion
            ) ?? none
            retentionDays = max(1, envelope.retentionDays)
            entries = Self.sortedDescending(envelope.entries)
        }
        hasLoadedFromDisk = true
        if let now {
            _ = try await pruneExpired(asOf: now)
        }
        return entries
    }

    /// Updates the retention window (in days) and prunes expired items relative to `now`.
    @discardableResult
    public func setRetentionDays(_ days: Int, asOf now: Date? = nil) async throws(StorageError) -> Int {
        try await ensureLoaded(asOf: nil)
        retentionDays = max(1, days)
        if let now {
            let removed = try await pruneExpired(asOf: now)
            if removed == 0 {
                try await persist()
            }
            return removed
        }
        try await persist()
        return 0
    }

    /// Prunes notifications older than `retentionDays` (`timestamp < now - retentionDays * 86400`), returning the count of pruned entries.
    @discardableResult
    public func pruneExpired(asOf now: Date) async throws(StorageError) -> Int {
        try await ensureLoaded(asOf: nil)
        let cutoff = now.addingTimeInterval(-Double(retentionDays) * Self.secondsPerDay)
        let beforeCount = entries.count
        entries.removeAll { $0.item.timestamp < cutoff }
        let removedCount = beforeCount - entries.count
        if removedCount > 0 {
            try await persist()
        }
        return removedCount
    }

    /// Appends or replaces a notification (by `id`), pruning entries older than `retentionDays` relative to `now` when supplied.
    @discardableResult
    public func append(
        _ item: NotificationItem,
        isHandled: Bool = false,
        asOf now: Date? = nil
    ) async throws(StorageError) -> StoredNotificationEntry {
        try await ensureLoaded(asOf: nil)
        let referenceDate = now ?? item.timestamp
        let cutoff = referenceDate.addingTimeInterval(-Double(retentionDays) * Self.secondsPerDay)
        entries.removeAll { $0.id == item.id || $0.item.timestamp < cutoff }

        let entry = StoredNotificationEntry(item: item, isHandled: isHandled)
        if entry.item.timestamp >= cutoff {
            entries.append(entry)
            entries = Self.sortedDescending(entries)
        }
        try await persist()
        return entry
    }

    /// Inserts a batch of notifications, deduplicating by `id`, sorting newest-first, and pruning against `now` when provided.
    public func appendAll(
        _ items: [NotificationItem],
        asOf now: Date? = nil
    ) async throws(StorageError) {
        try await ensureLoaded(asOf: nil)
        let cutoff = now.map { $0.addingTimeInterval(-Double(retentionDays) * Self.secondsPerDay) }
        var byId = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        for item in items {
            if let cutoff, item.timestamp < cutoff { continue }
            byId[item.id] = StoredNotificationEntry(item: item)
        }
        if let cutoff {
            byId = byId.filter { $0.value.item.timestamp >= cutoff }
        }
        entries = Self.sortedDescending(Array(byId.values))
        try await persist()
    }

    /// Returns all retained notification entries newest-first, applying locked-screen redaction when `isLocked == true` (`LOCK-SPEC.md` §1, `ANSWERS.md` Q2).
    public func allEntries(isLocked: Bool = false) async throws(StorageError) -> [StoredNotificationEntry] {
        try await ensureLoaded(asOf: nil)
        return isLocked ? entries.map { $0.redactedForLockedScreen() } : entries
    }

    /// Convenience accessor returning `[NotificationItem]` newest-first (redacted when `isLocked == true`).
    public func allItems(isLocked: Bool = false) async throws(StorageError) -> [NotificationItem] {
        try await allEntries(isLocked: isLocked).map(\.item)
    }

    /// Marks one notification as read or unread (`U` key / context menu).
    @discardableResult
    public func markRead(id: String, isRead: Bool = true) async throws(StorageError) -> Bool {
        try await ensureLoaded(asOf: nil)
        guard let index = entries.firstIndex(where: { $0.id == id }) else {
            return false
        }
        let current = entries[index]
        let desiredUnread = !isRead
        guard current.item.isUnread != desiredUnread else {
            return false
        }
        entries[index] = Self.replacingUnread(desiredUnread, on: current)
        try await persist()
        return true
    }

    /// Marks every retained notification as read (`Mark All Read`).
    @discardableResult
    public func markAllRead() async throws(StorageError) -> Int {
        try await ensureLoaded(asOf: nil)
        var changedCount = 0
        for index in entries.indices where entries[index].item.isUnread {
            entries[index] = Self.replacingUnread(false, on: entries[index])
            changedCount += 1
        }
        if changedCount > 0 {
            try await persist()
        }
        return changedCount
    }

    /// Marks a `Needs Action` notification as handled (`"I’ve Handled It"`, moving it out of `Needs Action` and marking it read) or unhandled, with Undo (`core.js` `handled`).
    @discardableResult
    public func setHandled(id: String, isHandled: Bool = true) async throws(StorageError) -> StoredNotificationEntry? {
        try await ensureLoaded(asOf: nil)
        guard let index = entries.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        let previous = entries[index]
        guard previous.originallyNeededAction || previous.isHandled else {
            return nil
        }
        guard previous.isHandled != isHandled else {
            return previous
        }
        let updatedItem = NotificationItem(
            id: previous.item.id,
            timestamp: previous.item.timestamp,
            kind: previous.item.kind,
            symbol: previous.item.symbol,
            title: previous.item.title,
            body: previous.item.body,
            lead: previous.item.lead,
            actionGuidance: previous.item.actionGuidance,
            destination: previous.item.destination,
            actionLabel: previous.item.actionLabel,
            facts: previous.item.facts,
            needsAction: previous.originallyNeededAction && !isHandled,
            isUnread: isHandled ? false : previous.item.isUnread,
            alertedLevel: previous.item.alertedLevel,
            order: previous.item.order
        )
        let updated = StoredNotificationEntry(
            item: updatedItem,
            isHandled: isHandled,
            originallyNeededAction: previous.originallyNeededAction
        )
        entries[index] = updated
        try await persist()

        await undoStack?.record(
            label: isHandled ? "Mark as Handled" : "Mark as Not Handled",
            area: .notifications,
            noteText: isHandled ? "Marked as handled." : nil,
            undo: { [weak self] in
                try await self?.applyReplaceEntryDirect(previous)
            },
            redo: { [weak self] in
                try await self?.applyReplaceEntryDirect(updated)
            }
        )
        return updated
    }

    /// Dismisses/deletes a notification with Undo (`Delete` / `✕` button), leaving fills and orders as they are (`FEATURE-SPEC.md` §7, `core.js` `dismissNotif`).
    @discardableResult
    public func dismiss(id: String) async throws(StorageError) -> StoredNotificationEntry? {
        try await ensureLoaded(asOf: nil)
        guard let index = entries.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        let removed = entries.remove(at: index)
        try await persist()

        await undoStack?.record(
            label: "Dismiss Notification",
            area: .notifications,
            noteText: "Notification dismissed.",
            undo: { [weak self] in
                try await self?.applyRestoreDismissedDirect(removed)
            },
            redo: { [weak self] in
                try await self?.applyRemoveDirect(id: id)
            }
        )
        return removed
    }

    // MARK: - Views, Grouping & Badge Summary

    /// Computes toolbar Bell badge counts and red urgency (`isDisconnected` or unread `Needs Action` item, `notifications.js` `bellVals`).
    public func badgeSummary(isConnectionUp: Bool = true) async throws(StorageError) -> NotificationBadgeSummary {
        try await ensureLoaded(asOf: nil)
        let unreadCount = entries.filter { $0.item.isUnread }.count
        let needsActionCount = entries.filter(\.activeNeedsAction).count
        let hasUrgentItem = entries.contains { $0.activeNeedsAction && $0.item.isUnread }
        return NotificationBadgeSummary(
            unreadCount: unreadCount,
            needsActionCount: needsActionCount,
            isUrgent: !isConnectionUp || hasUrgentItem
        )
    }

    /// Filters and groups notifications into `Today / Yesterday / This Week / Earlier` for the Bell popover.
    public func popoverGroups(
        filter: NotificationPopoverFilter = .all,
        relativeTo now: Date,
        isLocked: Bool = false
    ) async throws(StorageError) -> [NotificationDayGroup] {
        let source = try await allEntries(isLocked: isLocked)
        let filtered = source.filter { filter.matches($0.item) }
        return Self.groupByDayBucket(filtered, relativeTo: now)
    }

    /// Filters and groups notifications into `Today / Yesterday / This Week / Earlier` for the `⇧⌘N` reading page (`Needs Action` by default).
    public func pageGroups(
        category: NotificationPageCategory = .needsAction,
        relativeTo now: Date,
        isLocked: Bool = false
    ) async throws(StorageError) -> [NotificationDayGroup] {
        let source = try await allEntries(isLocked: isLocked)
        let filtered = source.filter { category.matches($0) }
        return Self.groupByDayBucket(filtered, relativeTo: now)
    }

    // MARK: - Internal Helpers

    private func ensureLoaded(asOf now: Date?) async throws(StorageError) {
        guard !hasLoadedFromDisk else { return }
        _ = try await load(asOf: now)
    }

    private func persist() async throws(StorageError) {
        let envelope = NotificationPersistenceEnvelope(
            retentionDays: retentionDays,
            entries: entries
        )
        try await diskStore.writeJSON(envelope, to: diskStore.notificationsFileURL)
    }

    private func applyReplaceEntryDirect(_ replacement: StoredNotificationEntry) async throws(StorageError) {
        try await ensureLoaded(asOf: nil)
        guard let index = entries.firstIndex(where: { $0.id == replacement.id }) else { return }
        entries[index] = replacement
        try await persist()
    }

    private func applyRestoreDismissedDirect(_ entry: StoredNotificationEntry) async throws(StorageError) {
        try await ensureLoaded(asOf: nil)
        guard !entries.contains(where: { $0.id == entry.id }) else { return }
        entries.append(entry)
        entries = Self.sortedDescending(entries)
        try await persist()
    }

    private func applyRemoveDirect(id: String) async throws(StorageError) {
        try await ensureLoaded(asOf: nil)
        entries.removeAll { $0.id == id }
        try await persist()
    }

    private static func replacingUnread(_ isUnread: Bool, on entry: StoredNotificationEntry) -> StoredNotificationEntry {
        StoredNotificationEntry(
            item: NotificationItem(
                id: entry.item.id,
                timestamp: entry.item.timestamp,
                kind: entry.item.kind,
                symbol: entry.item.symbol,
                title: entry.item.title,
                body: entry.item.body,
                lead: entry.item.lead,
                actionGuidance: entry.item.actionGuidance,
                destination: entry.item.destination,
                actionLabel: entry.item.actionLabel,
                facts: entry.item.facts,
                needsAction: entry.activeNeedsAction,
                isUnread: isUnread,
                alertedLevel: entry.item.alertedLevel,
                order: entry.item.order
            ),
            isHandled: entry.isHandled,
            originallyNeededAction: entry.originallyNeededAction
        )
    }

    private static func sortedDescending(_ input: [StoredNotificationEntry]) -> [StoredNotificationEntry] {
        input.sorted { lhs, rhs in
            if lhs.item.timestamp != rhs.item.timestamp {
                return lhs.item.timestamp > rhs.item.timestamp
            }
            return lhs.id < rhs.id
        }
    }

    private static func groupByDayBucket(
        _ list: [StoredNotificationEntry],
        relativeTo now: Date
    ) -> [NotificationDayGroup] {
        var result: [NotificationDayGroup] = []
        for entry in list {
            let bucket = NotificationDayBucket.bucket(for: entry.item.timestamp, relativeTo: now)
            if let last = result.last, last.bucket == bucket {
                result[result.count - 1] = NotificationDayGroup(
                    bucket: bucket,
                    entries: last.entries + [entry]
                )
            } else {
                result.append(NotificationDayGroup(bucket: bucket, entries: [entry]))
            }
        }
        return result
    }
}
