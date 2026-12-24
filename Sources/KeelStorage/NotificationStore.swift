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
    /// Whom it belongs to; `nil` in files of before `A49` for what belongs to an account whose number nobody wrote down
    /// (`NotificationStore.claim`).
    public let owner: DataOwner?
    /// What it warned of is over (`G03`): nothing is left to do, and nobody had to say so.
    public let isOver: Bool

    public init(
        item: NotificationItem,
        owner: DataOwner?,
        isHandled: Bool = false,
        originallyNeededAction: Bool? = nil,
        isOver: Bool = false
    ) {
        let baseNeedsAction = originallyNeededAction ?? (item.needsAction || isHandled)
        let activeNeedsAction = baseNeedsAction && !isHandled && !isOver
        self.isOver = isOver
        self.originallyNeededAction = baseNeedsAction
        self.owner = owner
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
            order: item.order,
            brokerWrote: item.brokerWrote,
            interruptions: item.interruptions
        )
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedItem = try container.decode(NotificationItem.self, forKey: .item)
        let decodedHandled = try container.decodeIfPresent(Bool.self, forKey: .isHandled) ?? false
        let decodedOrig = try container.decodeIfPresent(Bool.self, forKey: .originallyNeededAction)
        let decodedOwner = try container.decodeIfPresent(String.self, forKey: .owner)
        self.init(
            item: decodedItem,
            owner: decodedOwner == Self.everyone ? .everyone
                : try decodedOwner.map { .account(try AccountNumber($0)) } ?? Self.ownerWithoutNumber(of: decodedItem.kind),
            isHandled: decodedHandled,
            originallyNeededAction: decodedOrig,
            isOver: try container.decodeIfPresent(Bool.self, forKey: .isOver) ?? false
        )
    }

    private static let everyone = "everyone"

    private enum CodingKeys: String, CodingKey {
        case item, isHandled, originallyNeededAction, owner, isOver
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(item, forKey: .item)
        try container.encode(isHandled, forKey: .isHandled)
        try container.encode(originallyNeededAction, forKey: .originallyNeededAction)
        try container.encodeIfPresent(owner.map { $0.account?.text ?? Self.everyone }, forKey: .owner)
        try container.encode(isOver, forKey: .isOver)
    }

    /// What is known of the owner when nothing says it: notices about orders are of some account, the others of nobody.
    static func ownerWithoutNumber(of kind: NotificationKind) -> DataOwner? {
        kind.belongsToAccount ? nil : .everyone
    }

    public var id: String { item.id }
    public var activeNeedsAction: Bool { originallyNeededAction && !isHandled && !isOver }

    public func redactedForLockedScreen() -> StoredNotificationEntry {
        StoredNotificationEntry(
            item: item.redactedForLockedScreen(),
            owner: owner,
            isHandled: isHandled,
            originallyNeededAction: originallyNeededAction,
            isOver: isOver
        )
    }
}

private struct NotificationPersistenceEnvelope: Sendable, Codable {
    /// 2: every entry says whom it belongs to (`A49`). An older Keel would show two accounts beside each other.
    var schemaVersion: Int = 2
    var retentionDays: Int
    var entries: [StoredNotificationEntry]
}

/// Local 90-day notification store persisted in `data/notifications.json` (`FEATURE-SPEC.md` §1, §7, `LOCK-SPEC.md` §5).
///
/// - Retains notifications for up to `retentionDays` (default `90` days) relative to the supplied `KeelClock`/reference `Date`.
/// - All accounts are in one file, and every entry says whom it belongs to. Whoever reads names the account on show and gets its entries
///   and the common ones; whoever writes names the owner (`PLAN.md` `A49`).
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

    /// Whether `entry` stands in the lists while `shown` is the account on show.
    private static func isVisible(_ entry: StoredNotificationEntry, in shown: AccountNumber?) -> Bool {
        entry.owner?.isVisible(in: shown) ?? false
    }

    private func index(of id: String, in shown: AccountNumber?) -> Int? {
        entries.firstIndex { $0.id == id && Self.isVisible($0, in: shown) }
    }

    /// Notices of before `A49` name no account: they go to the first one that connects.
    public func claim(for account: AccountNumber) async throws(StorageError) {
        try await ensureLoaded(asOf: nil)
        guard entries.contains(where: { $0.owner == nil }) else { return }
        entries = entries.map { entry in
            guard entry.owner == nil else { return entry }
            return StoredNotificationEntry(
                item: entry.item, owner: .account(account), isHandled: entry.isHandled,
                originallyNeededAction: entry.originallyNeededAction, isOver: entry.isOver
            )
        }
        try await persist()
    }

    /// Loads `data/notifications.json` (accepting either the structured envelope or a plain `[NotificationItem]` array) and prunes items older than `retentionDays` relative to `now`.
    @discardableResult
    public func load(for shown: AccountNumber?, asOf now: Date? = nil) async throws(StorageError) -> [StoredNotificationEntry] {
        try await loadFile(asOf: now)
        return entries.filter { Self.isVisible($0, in: shown) }
    }

    private func loadFile(asOf now: Date?) async throws(StorageError) {
        let url = diskStore.notificationsFileURL
        if await diskStore.holdsPlainList(at: url) {
            let legacyItems = try await diskStore.readKept([NotificationItem].self, at: url, defaults: []) ?? []
            entries = Self.sortedDescending(legacyItems.map {
                StoredNotificationEntry(item: $0, owner: StoredNotificationEntry.ownerWithoutNumber(of: $0.kind))
            })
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
        of owner: DataOwner,
        isHandled: Bool = false,
        asOf now: Date? = nil
    ) async throws(StorageError) -> StoredNotificationEntry {
        try await ensureLoaded(asOf: nil)
        let referenceDate = now ?? item.timestamp
        let cutoff = referenceDate.addingTimeInterval(-Double(retentionDays) * Self.secondsPerDay)
        // Order numbers of two accounts may be the same.
        entries.removeAll { ($0.id == item.id && $0.owner == owner) || $0.item.timestamp < cutoff }

        let entry = StoredNotificationEntry(item: item, owner: owner, isHandled: isHandled)
        if entry.item.timestamp >= cutoff {
            entries.insert(entry, at: 0)
            entries = Self.sortedDescending(entries)
        }
        try await persist()
        return entry
    }

    /// Inserts a batch of notifications, those about orders for `account`, deduplicating by `id`, sorting newest-first, and pruning against `now` when provided.
    public func appendAll(
        _ items: [NotificationItem],
        for account: AccountNumber,
        asOf now: Date? = nil
    ) async throws(StorageError) {
        try await ensureLoaded(asOf: nil)
        let cutoff = now.map { $0.addingTimeInterval(-Double(retentionDays) * Self.secondsPerDay) }
        for item in items {
            if let cutoff, item.timestamp < cutoff { continue }
            let owner = StoredNotificationEntry.ownerWithoutNumber(of: item.kind) ?? .account(account)
            entries.removeAll { $0.id == item.id && $0.owner == owner }
            entries.append(StoredNotificationEntry(item: item, owner: owner))
        }
        if let cutoff { entries.removeAll { $0.item.timestamp < cutoff } }
        entries = Self.sortedDescending(entries)
        try await persist()
    }

    /// Returns the retained entries of `shown` and the common ones newest-first, applying locked-screen redaction when `isLocked == true` (`LOCK-SPEC.md` §1, `ANSWERS.md` Q2).
    public func allEntries(
        for shown: AccountNumber?, isLocked: Bool = false
    ) async throws(StorageError) -> [StoredNotificationEntry] {
        try await ensureLoaded(asOf: nil)
        let visible = entries.filter { Self.isVisible($0, in: shown) }
        return isLocked ? visible.map { $0.redactedForLockedScreen() } : visible
    }

    /// Convenience accessor returning `[NotificationItem]` newest-first (redacted when `isLocked == true`).
    /// The ids of every entry, whoever it belongs to.
    public func allIdentifiers() async throws(StorageError) -> [String] {
        try await ensureLoaded(asOf: nil)
        return entries.map(\.id)
    }

    public func allItems(for shown: AccountNumber?, isLocked: Bool = false) async throws(StorageError) -> [NotificationItem] {
        try await allEntries(for: shown, isLocked: isLocked).map(\.item)
    }

    /// Marks one notification as read or unread (`U` key / context menu).
    @discardableResult
    public func markRead(id: String, in shown: AccountNumber?, isRead: Bool = true) async throws(StorageError) -> Bool {
        try await ensureLoaded(asOf: nil)
        guard let index = index(of: id, in: shown) else {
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
    public func markAllRead(in shown: AccountNumber?) async throws(StorageError) -> Int {
        try await ensureLoaded(asOf: nil)
        var changedCount = 0
        for index in entries.indices where entries[index].item.isUnread && Self.isVisible(entries[index], in: shown) {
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
    public func setHandled(id: String, in shown: AccountNumber?, isHandled: Bool = true) async throws(StorageError) -> StoredNotificationEntry? {
        try await ensureLoaded(asOf: nil)
        guard let index = index(of: id, in: shown) else {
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
            order: previous.item.order,
            brokerWrote: previous.item.brokerWrote,
            interruptions: previous.item.interruptions
        )
        let updated = StoredNotificationEntry(
            item: updatedItem,
            owner: previous.owner,
            isHandled: isHandled,
            originallyNeededAction: previous.originallyNeededAction,
            isOver: previous.isOver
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
    public func dismiss(id: String, in shown: AccountNumber?) async throws(StorageError) -> StoredNotificationEntry? {
        try await ensureLoaded(asOf: nil)
        guard let index = index(of: id, in: shown) else {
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
                try await self?.applyRemoveDirect(removed)
            }
        )
        return removed
    }

    /// Says for some notifications of an account whether what they warned of is over (`G03`). No undo step: it is Keel that saw it.
    public func setOver(_ isOver: [String: Bool], in shown: AccountNumber?) async throws(StorageError) {
        try await ensureLoaded(asOf: nil)
        var hasChanged = false
        for (index, entry) in entries.enumerated() {
            guard let now = isOver[entry.id], now != entry.isOver, Self.isVisible(entry, in: shown) else { continue }
            entries[index] = StoredNotificationEntry(
                item: entry.item, owner: entry.owner, isHandled: entry.isHandled, originallyNeededAction: entry.originallyNeededAction,
                isOver: now
            )
            hasChanged = true
        }
        if hasChanged { try await persist() }
    }

    // MARK: - Views, Grouping & Badge Summary

    /// Computes toolbar Bell badge counts and red urgency (`isDisconnected` or unread `Needs Action` item, `notifications.js` `bellVals`).
    public func badgeSummary(
        for shown: AccountNumber?, isConnectionUp: Bool = true
    ) async throws(StorageError) -> NotificationBadgeSummary {
        Self.badgeSummary(of: try await allEntries(for: shown), isConnectionUp: isConnectionUp)
    }

    /// The same count for some of the entries, such as those of a replayed moment.
    public static func badgeSummary(of entries: [StoredNotificationEntry], isConnectionUp: Bool) -> NotificationBadgeSummary {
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
        for shown: AccountNumber?,
        filter: NotificationPopoverFilter = .all,
        relativeTo now: Date,
        isLocked: Bool = false
    ) async throws(StorageError) -> [NotificationDayGroup] {
        let source = try await allEntries(for: shown, isLocked: isLocked)
        let filtered = source.filter { filter.matches($0.item) }
        return Self.groupByDayBucket(filtered, relativeTo: now)
    }

    /// Filters and groups notifications into `Today / Yesterday / This Week / Earlier` for the `⇧⌘N` reading page (`Needs Action` by default).
    public func pageGroups(
        for shown: AccountNumber?,
        category: NotificationPageCategory = .needsAction,
        relativeTo now: Date,
        isLocked: Bool = false
    ) async throws(StorageError) -> [NotificationDayGroup] {
        let source = try await allEntries(for: shown, isLocked: isLocked)
        let filtered = source.filter { category.matches($0) }
        return Self.groupByDayBucket(filtered, relativeTo: now)
    }

    // MARK: - Internal Helpers

    private func ensureLoaded(asOf now: Date?) async throws(StorageError) {
        guard !hasLoadedFromDisk else { return }
        try await loadFile(asOf: now)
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
        guard let index = entries.firstIndex(where: { $0.id == replacement.id && $0.owner == replacement.owner }) else { return }
        entries[index] = replacement
        try await persist()
    }

    private func applyRestoreDismissedDirect(_ entry: StoredNotificationEntry) async throws(StorageError) {
        try await ensureLoaded(asOf: nil)
        guard !entries.contains(where: { $0.id == entry.id && $0.owner == entry.owner }) else { return }
        entries.append(entry)
        entries = Self.sortedDescending(entries)
        try await persist()
    }

    private func applyRemoveDirect(_ entry: StoredNotificationEntry) async throws(StorageError) {
        try await ensureLoaded(asOf: nil)
        entries.removeAll { $0.id == entry.id && $0.owner == entry.owner }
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
                order: entry.item.order,
                brokerWrote: entry.item.brokerWrote,
                interruptions: entry.item.interruptions
            ),
            owner: entry.owner,
            isHandled: entry.isHandled,
            originallyNeededAction: entry.originallyNeededAction,
            isOver: entry.isOver
        )
    }

    private static func sortedDescending(_ input: [StoredNotificationEntry]) -> [StoredNotificationEntry] {
        // IB gives the time of a fill in whole seconds, Keel its own to the thousandth: within one second only the order in which the
        // entries came says what happened last (A111). `input` has the later ones first.
        func second(_ entry: StoredNotificationEntry) -> Double { entry.item.timestamp.timeIntervalSince1970.rounded(.down) }
        return input.enumerated().sorted { lhs, rhs in
            let (left, right) = (second(lhs.element), second(rhs.element))
            return left == right ? lhs.offset < rhs.offset : left > right
        }.map(\.element)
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
