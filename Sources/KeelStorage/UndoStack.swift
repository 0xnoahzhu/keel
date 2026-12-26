import Foundation
import KeelDomain

/// Logical UI surface area hosting at most one persistent inline note (`FEATURE-SPEC.md` §9.6, `GLASS-KIT.md` R6).
public struct UndoArea: Sendable, Hashable, Codable, ExpressibleByStringLiteral, CustomStringConvertible {
    public let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public init(stringLiteral value: StringLiteralType) {
        self.init(value)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(try container.decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var description: String { rawValue }

    /// Shared Trade Watchlist and Charts sets / `Manage Lists` sheet (`'lists'` in `core.js`).
    public static let lists = UndoArea("lists")
    /// Six-pane Settings window, including Market Strip and Lock Screen Stocks (`'settings'` in `settings.js`).
    public static let settings = UndoArea("settings")
    /// Bell popover Alerts tab and chart instant-alert actions (`'alerts'` in `core.js`).
    public static let alerts = UndoArea("alerts")
    /// Bell popover Notifications tab and `⇧⌘N` Notifications reading page (`'notifs'` in `notifications.js`).
    public static let notifications = UndoArea("notifs")
    /// Portfolio / Orders trading feedback bar (`'orders'` in `core.js`).
    public static let orders = UndoArea("orders")
    /// Portfolio and Watchlist table column chooser / header drag-resize (`'columns'` in `portfolio.js`).
    public static let columns = UndoArea("columns")
    /// Order Window draft feedback (`'draft'` in `core.js`).
    public static let draft = UndoArea("draft")
}

/// Visual tone for an inline per-area feedback note (`GLASS-KIT.md` R6, Rule 17 no toasts).
public enum InlineNoteKind: String, Sendable, Hashable, Codable, CaseIterable {
    case info
    case warning = "warn"
    case error = "err"
}

/// Where the change was made that a note tells about. The note stands there, and nowhere else at the same time.
public enum InlineNoteOrigin: Sendable, Hashable, Codable {
    case page
    /// On the chart of this symbol: an alert that was set or moved there.
    case chart(symbol: String)
    case bell
}

/// How a warning or an error is found again when its capsule has gone (A124).
public enum InlineNoteAtBell: String, Sendable, Hashable, Codable {
    /// Its cause has an entry of its own there.
    case already
    /// A refusal of what the person has just tried: an entry that counts as read.
    case quietly
    /// The person must not miss it.
    case unread
}

/// Persistent in-place feedback banner shown in a specific `UndoArea` until the next operation in that area or explicit user dismissal (`FEATURE-SPEC.md` §9.6).
public struct InlineNote: Sendable, Hashable, Codable, Identifiable {
    public let area: UndoArea
    public let text: String
    /// Optional quieter second line when the note goes out of the bell (`A169`).
    public let detail: String?
    public let kind: InlineNoteKind
    public let undoEntryId: Int?
    public let undoLabel: String?
    public let origin: InlineNoteOrigin
    public let atBell: InlineNoteAtBell
    /// True when the note belongs outside a sheet (e.g. a kept draft on window close) and must not be repeated inside it (`A169`).
    public let isOutsideWindow: Bool

    public init(
        area: UndoArea,
        text: String,
        detail: String? = nil,
        kind: InlineNoteKind = .info,
        undoEntryId: Int? = nil,
        undoLabel: String? = nil,
        origin: InlineNoteOrigin = .page,
        atBell: InlineNoteAtBell = .quietly,
        isOutsideWindow: Bool = false
    ) {
        self.area = area
        self.text = text
        self.detail = detail
        self.kind = kind
        self.undoEntryId = undoEntryId
        self.undoLabel = undoLabel
        self.origin = origin
        self.atBell = atBell
        self.isOutsideWindow = isOutsideWindow
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        area = try c.decode(UndoArea.self, forKey: .area)
        text = try c.decode(String.self, forKey: .text)
        detail = try c.decodeIfPresent(String.self, forKey: .detail)
        kind = try c.decode(InlineNoteKind.self, forKey: .kind)
        undoEntryId = try c.decodeIfPresent(Int.self, forKey: .undoEntryId)
        undoLabel = try c.decodeIfPresent(String.self, forKey: .undoLabel)
        origin = try c.decode(InlineNoteOrigin.self, forKey: .origin)
        atBell = try c.decode(InlineNoteAtBell.self, forKey: .atBell)
        isOutsideWindow = try c.decodeIfPresent(Bool.self, forKey: .isOutsideWindow) ?? false
    }

    public var id: String { area.rawValue }
    public var canUndo: Bool { undoEntryId != nil }
}

/// Metadata descriptor for an undoable or redoable operation on `UndoStack`.
public struct UndoEntryDescriptor: Sendable, Hashable, Codable, Identifiable {
    public let id: Int
    public let label: String
    public let area: UndoArea?
    public let noteText: String?
    public let origin: InlineNoteOrigin

    public init(id: Int, label: String, area: UndoArea? = nil, noteText: String? = nil, origin: InlineNoteOrigin = .page) {
        self.id = id
        self.label = label
        self.area = area
        self.noteText = noteText
        self.origin = origin
    }
}

/// Immutable snapshot of `UndoStack` state for `Edit › Undo` (`⌘Z`), `Edit › Redo` (`⇧⌘Z`), and per-area inline notes.
public struct UndoSnapshot: Sendable, Hashable, Codable {
    public let undoEntries: [UndoEntryDescriptor]
    public let redoEntries: [UndoEntryDescriptor]
    public let notesByArea: [UndoArea: InlineNote]

    public init(
        undoEntries: [UndoEntryDescriptor],
        redoEntries: [UndoEntryDescriptor],
        notesByArea: [UndoArea: InlineNote]
    ) {
        self.undoEntries = undoEntries
        self.redoEntries = redoEntries
        self.notesByArea = notesByArea
    }

    public var canUndo: Bool { !undoEntries.isEmpty }
    public var canRedo: Bool { !redoEntries.isEmpty }
    public var topUndo: UndoEntryDescriptor? { undoEntries.last }
    public var topRedo: UndoEntryDescriptor? { redoEntries.last }
    public var undoLabel: String? { topUndo?.label }
    public var redoLabel: String? { topRedo?.label }

    /// Menu bar title for `Edit › Undo` (`"Undo <Label>"` when available, else `"Undo"`).
    public var undoMenuTitle: String {
        guard let label = undoLabel, !label.isEmpty else { return "Undo" }
        return "Undo \(label)"
    }

    /// Menu bar title for `Edit › Redo` (`"Redo <Label>"` when available, else `"Redo"`).
    public var redoMenuTitle: String {
        guard let label = redoLabel, !label.isEmpty else { return "Redo" }
        return "Redo \(label)"
    }

    public func note(for area: UndoArea) -> InlineNote? {
        notesByArea[area]
    }
}

/// Multi-step `⌘Z` / `⇧⌘Z` undo-redo coordinator with per-area inline notes (`FEATURE-SPEC.md` §9.6, `GLASS-KIT.md` R6).
///
/// - Retains up to `maxDepth` reversible operations (default `50`, matching `core.js`).
/// - Recording a new operation clears the redo stack and updates `area`'s inline note:
///   if `noteText` is non-empty, replaces `area`'s note with an Undo-linked banner;
///   if `noteText` is `nil` while `area` is set, clears any previous note in `area` (`"stays until the next operation in that area or until you dismiss it"`).
/// - Dismissing an inline note removes only the banner while leaving the operation undoable via `⌘Z`.
/// - Undoing via `⌘Z` (`undo()`) or via an inline note's `Undo` button (`undo(entryId:)` / `undoNote(in:)`) runs the inverse action, clears matching inline notes, and pushes onto the multi-step `⇧⌘Z` redo stack.
public actor UndoStack {
    private struct Entry: Sendable {
        let descriptor: UndoEntryDescriptor
        let undoAction: @Sendable () async throws -> Void
        let redoAction: (@Sendable () async throws -> Void)?
    }

    public let maxDepth: Int
    private var nextSequenceId: Int = 1
    private var undoEntries: [Entry] = []
    private var redoEntries: [Entry] = []
    private var notesByArea: [UndoArea: InlineNote] = [:]
    /// What was noted since `takeNews`, in its order: two notes of one area can come between two looks (A124).
    private var news: [InlineNote] = []

    private let log: KeelLog

    public init(maxDepth: Int = 50, log: KeelLog = .silent) {
        self.maxDepth = max(1, maxDepth)
        self.log = log
    }

    /// Records a reversible async operation on the undo stack, clearing redo history and updating `area`'s inline note.
    @discardableResult
    public func record(
        label: String,
        area: UndoArea? = nil,
        noteText: String? = nil,
        origin: InlineNoteOrigin = .page,
        undo: @escaping @Sendable () async throws -> Void,
        redo: (@Sendable () async throws -> Void)? = nil
    ) -> UndoEntryDescriptor {
        let id = nextSequenceId
        nextSequenceId += 1
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedNote: String?
        if let rawNote = noteText?.trimmingCharacters(in: .whitespacesAndNewlines), !rawNote.isEmpty {
            cleanedNote = rawNote
        } else {
            cleanedNote = nil
        }

        let descriptor = UndoEntryDescriptor(
            id: id,
            label: trimmedLabel.isEmpty ? "Action" : trimmedLabel,
            area: area,
            noteText: cleanedNote,
            origin: origin
        )
        let entry = Entry(descriptor: descriptor, undoAction: undo, redoAction: redo)
        undoEntries.append(entry)
        if undoEntries.count > maxDepth {
            let overflowCount = undoEntries.count - maxDepth
            let droppedIds = Set(undoEntries.prefix(overflowCount).map(\.descriptor.id))
            undoEntries.removeFirst(overflowCount)
            clearNotesMatching(entryIds: droppedIds)
        }
        redoEntries.removeAll()
        // The label can hold the name of a list, which is typed text: only labels without one stand in the log whole.
        log.write(.do, "changed", [
            "what": Self.verb(of: descriptor), "area": area?.rawValue, "undo": id, "result": "done"
        ])

        if let area {
            if let cleanedNote {
                notesByArea[area] = InlineNote(
                    area: area,
                    text: cleanedNote,
                    kind: .info,
                    undoEntryId: id,
                    undoLabel: descriptor.label,
                    origin: origin
                )
                if let note = notesByArea[area] { news.append(note) }
            } else {
                notesByArea.removeValue(forKey: area)
            }
        }
        return descriptor
    }

    /// Convenience overload for synchronous reversible mutations.
    @discardableResult
    public func recordSync(
        label: String,
        area: UndoArea? = nil,
        noteText: String? = nil,
        undo: @escaping @Sendable () -> Void,
        redo: (@Sendable () -> Void)? = nil
    ) -> UndoEntryDescriptor {
        let asyncRedo: (@Sendable () async throws -> Void)?
        if let redo {
            asyncRedo = { redo() }
        } else {
            asyncRedo = nil
        }
        return record(
            label: label,
            area: area,
            noteText: noteText,
            undo: { undo() },
            redo: asyncRedo
        )
    }

    /// Posts a non-undoable informational, warning, or error inline note in `area`, replacing any previous note in that area.
    public func postNote(
        in area: UndoArea,
        text: String,
        detail: String? = nil,
        kind: InlineNoteKind = .info,
        origin: InlineNoteOrigin = .page,
        atBell: InlineNoteAtBell = .quietly,
        isOutsideWindow: Bool = false
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            notesByArea.removeValue(forKey: area)
            return
        }
        let cleanedDetail = detail?.trimmingCharacters(in: .whitespacesAndNewlines)
        log.write(.view, "note", ["area": area.rawValue, "tone": kind.rawValue])
        let note = InlineNote(
            area: area,
            text: trimmed,
            detail: cleanedDetail?.isEmpty == false ? cleanedDetail : nil,
            kind: kind,
            undoEntryId: nil,
            undoLabel: nil,
            origin: origin,
            atBell: atBell,
            isOutsideWindow: isOutsideWindow
        )
        notesByArea[area] = note
        news.append(note)
    }

    /// The notes since the last call, for the capsule at the bell.
    public func takeNews() -> [InlineNote] {
        defer { news = [] }
        return news
    }

    /// Dismisses the inline note in `area` without removing its operation from the `⌘Z` undo stack (`GLASS-KIT.md` R6).
    public func dismissNote(in area: UndoArea) {
        notesByArea.removeValue(forKey: area)
    }

    /// Clears the note of `entry` in `area` and what its `Undo` and those before it would do there: the user has worked on, and undoing
    /// would throw that away. A newer note stays.
    public func forgetNote(_ entry: Int, in area: UndoArea) {
        if notesByArea[area]?.undoEntryId == entry { notesByArea.removeValue(forKey: area) }
        undoEntries.removeAll { $0.descriptor.area == area && $0.descriptor.id <= entry }
    }

    /// Clears all inline notes across all areas without altering undo/redo history.
    public func dismissAllNotes() {
        notesByArea.removeAll()
    }

    /// Returns the active inline note for `area`, if any.
    public func note(for area: UndoArea) -> InlineNote? {
        notesByArea[area]
    }

    /// Returns an immutable snapshot of undo entries, redo entries, menu titles, and per-area inline notes.
    public func snapshot() -> UndoSnapshot {
        UndoSnapshot(
            undoEntries: undoEntries.map(\.descriptor),
            redoEntries: redoEntries.map(\.descriptor),
            notesByArea: notesByArea
        )
    }

    public var canUndo: Bool { !undoEntries.isEmpty }
    public var canRedo: Bool { !redoEntries.isEmpty }

    /// Executes `Edit › Undo` (`⌘Z`) on the most recent undoable operation, or on a specific `entryId` when triggered from an inline note's `Undo` button.
    @discardableResult
    public func undo(entryId: Int? = nil) async throws -> UndoEntryDescriptor? {
        let entry: Entry
        if let entryId {
            guard let found = undoEntries.last(where: { $0.descriptor.id == entryId }) else {
                return nil
            }
            entry = found
        } else {
            guard let last = undoEntries.last else { return nil }
            entry = last
        }

        do { try await entry.undoAction() } catch {
            log.write(.do, "undo", ["undo": entry.descriptor.id, "result": "refused", "error": LogFields(error: error)])
            throw error
        }
        log.write(.do, "undo", [
            "undo": entry.descriptor.id, "what": Self.verb(of: entry.descriptor), "area": entry.descriptor.area?.rawValue, "result": "done"
        ])

        if let postAwaitIndex = undoEntries.lastIndex(where: { $0.descriptor.id == entry.descriptor.id }) {
            undoEntries.remove(at: postAwaitIndex)
        }
        clearNotesMatching(entryIds: [entry.descriptor.id])
        if entry.redoAction != nil {
            redoEntries.append(entry)
            if redoEntries.count > maxDepth {
                redoEntries.removeFirst(redoEntries.count - maxDepth)
            }
        }
        return entry.descriptor
    }

    /// Triggers Undo specifically for the active inline note in `area`, if that note carries an undoable entry.
    @discardableResult
    public func undoNote(in area: UndoArea) async throws -> UndoEntryDescriptor? {
        guard let activeNote = notesByArea[area], let entryId = activeNote.undoEntryId else {
            return nil
        }
        return try await undo(entryId: entryId)
    }

    /// Executes `Edit › Redo` (`⇧⌘Z`) on the most recently undone operation, pushing it back onto the undo stack and restoring its inline note.
    @discardableResult
    public func redo() async throws -> UndoEntryDescriptor? {
        guard let entry = redoEntries.last, let redoAction = entry.redoAction else {
            return nil
        }

        do { try await redoAction() } catch {
            log.write(.do, "redo", ["undo": entry.descriptor.id, "result": "refused", "error": LogFields(error: error)])
            throw error
        }
        log.write(.do, "redo", [
            "undo": entry.descriptor.id, "what": Self.verb(of: entry.descriptor), "area": entry.descriptor.area?.rawValue, "result": "done"
        ])

        if let postAwaitIndex = redoEntries.lastIndex(where: { $0.descriptor.id == entry.descriptor.id }) {
            redoEntries.remove(at: postAwaitIndex)
        }
        undoEntries.append(entry)
        if undoEntries.count > maxDepth {
            let overflowCount = undoEntries.count - maxDepth
            let droppedIds = Set(undoEntries.prefix(overflowCount).map(\.descriptor.id))
            undoEntries.removeFirst(overflowCount)
            clearNotesMatching(entryIds: droppedIds)
        }
        if let area = entry.descriptor.area {
            if let text = entry.descriptor.noteText {
                notesByArea[area] = InlineNote(
                    area: area,
                    text: text,
                    kind: .info,
                    undoEntryId: entry.descriptor.id,
                    undoLabel: entry.descriptor.label,
                    origin: entry.descriptor.origin
                )
            } else {
                notesByArea.removeValue(forKey: area)
            }
        }
        return entry.descriptor
    }

    /// Resets all undo history, redo history, and active inline notes.
    public func clearAll() {
        undoEntries.removeAll()
        redoEntries.removeAll()
        notesByArea.removeAll()
    }

    private static let plainLabels: Set<String> = [
        "Add Alert", "Move Alert", "Add Symbol", "Remove Symbol", "Move Symbol", "New List", "Rename List", "Move List", "Delete List",
        "Column Change", "Setting Change", "Discard Draft", "Dismiss Notification", "Remove Statement"
    ]

    private static func verb(of descriptor: UndoEntryDescriptor) -> String {
        if plainLabels.contains(descriptor.label) { return descriptor.label }
        return descriptor.label.split(separator: " ").first.map(String.init) ?? "Action"
    }

    private func clearNotesMatching(entryIds: Set<Int>) {
        guard !entryIds.isEmpty else { return }
        for (area, note) in notesByArea {
            if let id = note.undoEntryId, entryIds.contains(id) {
                notesByArea.removeValue(forKey: area)
            }
        }
    }
}
