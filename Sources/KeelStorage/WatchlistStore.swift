import Foundation
import KeelDomain

/// Built-in IB market scanner presets surfaced under `New Scanner List` (`keel-data.js` `SCANNER_NAMES`, `watchlist.js`).
public enum WatchlistScannerPreset: String, Sendable, Hashable, Codable, CaseIterable {
    case topPercentGainers = "TOP_PERC_GAIN"
    case topPercentLosers = "TOP_PERC_LOSE"
    case mostActive = "MOST_ACTIVE"
    case hotByVolume = "HOT_BY_VOLUME"
    case gapUpAtOpen = "TOP_OPEN_PERC_GAIN"
    case highestOptionIV = "HIGH_OPT_IMP_VOLAT"

    public var displayName: String {
        switch self {
        case .topPercentGainers: return "Top % gainers"
        case .topPercentLosers: return "Top % losers"
        case .mostActive: return "Most active"
        case .hotByVolume: return "Hot by volume"
        case .gapUpAtOpen: return "Gap up at the open"
        case .highestOptionIV: return "Highest option IV"
        }
    }

    public static func displayName(forScannerCode code: String) -> String {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let preset = WatchlistScannerPreset(rawValue: trimmed) {
            return preset.displayName
        }
        return trimmed
    }
}

/// Shared Watchlist / Charts set record persisted in `data/watchlists.json` (`FEATURE-SPEC.md` §3, §5, §8).
///
/// Trade Watchlist tabs/sections and Charts multi-chart sets read and mutate the exact same list collection;
/// automatic lists (`All`, `Held`, `With alerts`) cannot be renamed or deleted (only shown/hidden and reordered),
/// and neither automatic lists nor IB scanner lists accept manual symbol additions or removals.
public struct WatchlistSet: Sendable, Hashable, Codable, Identifiable {
    public static let automaticAllId = Watchlist.automaticAllId
    public static let automaticHeldId = Watchlist.automaticHeldId
    public static let automaticWithAlertsId = Watchlist.automaticWithAlertsId
    public static let defaultSelectedId = "mine"
    public static let maxListNameLength = 40
    public static let maxChartsGridSymbols = 16

    public let id: String
    public let name: String
    public let symbols: [String]
    public let isAutomatic: Bool
    public let isHidden: Bool
    public let scannerCode: String?

    public init(
        id: String,
        name: String,
        symbols: [String],
        isAutomatic: Bool = false,
        isHidden: Bool = false,
        scannerCode: String? = nil
    ) {
        let validSymbols = symbols.compactMap { try? Contract.normalizeUSSymbol($0) }
        let base = Watchlist(
            id: id,
            name: String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxListNameLength)),
            symbols: validSymbols,
            isAutomatic: isAutomatic,
            isHidden: isHidden
        )
        let cleanedScanner = scannerCode?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.id = base.id
        self.name = base.name
        self.symbols = base.symbols
        self.isAutomatic = base.isAutomatic
        self.isHidden = base.isHidden
        self.scannerCode = (base.isAutomatic || cleanedScanner?.isEmpty != false) ? nil : cleanedScanner
    }

    public init(_ watchlist: Watchlist, scannerCode: String? = nil) {
        self.init(
            id: watchlist.id,
            name: watchlist.name,
            symbols: watchlist.symbols,
            isAutomatic: watchlist.isAutomatic,
            isHidden: watchlist.isHidden,
            scannerCode: scannerCode
        )
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(String.self, forKey: .id),
            name: try container.decode(String.self, forKey: .name),
            symbols: try container.decodeIfPresent([String].self, forKey: .symbols) ?? [],
            isAutomatic: try container.decodeIfPresent(Bool.self, forKey: .isAutomatic) ?? false,
            isHidden: try container.decodeIfPresent(Bool.self, forKey: .isHidden) ?? false,
            scannerCode: try container.decodeIfPresent(String.self, forKey: .scannerCode)
        )
    }

    public var isScanner: Bool { scannerCode != nil }
    public var canRename: Bool { !isAutomatic }
    public var canDelete: Bool { !isAutomatic }
    public var canEditSymbols: Bool { !isAutomatic && !isScanner }

    /// Display label used in `Manage Lists` (`"<Name> (IB scanner)"` for scanner-backed lists, `watchlist.js` line 211).
    public var manageListsTitle: String {
        isScanner ? "\(name) (IB scanner)" : name
    }

    /// Reason shown when manual symbol removal or addition is disabled (`watchlist.js` lines 32, 235).
    public var symbolEditDisabledReason: String? {
        if isScanner {
            return "IB\u{2019}s scanner decides what this list holds."
        }
        if isAutomatic {
            return "\(name) is automatic: Keel fills it."
        }
        return nil
    }

    /// Warning note posted to `.lists` when pressing `Delete` on a symbol in a fixed list (`watchlist.js` line 235).
    public var symbolDeleteNoteWarning: String? {
        if isScanner {
            return "\(name) is filled by IB\u{2019}s scanner: its symbols cannot be removed."
        }
        if isAutomatic {
            return "\(name) is filled by Keel: its symbols cannot be removed."
        }
        return nil
    }

    /// Projects to `KeelDomain.Watchlist`.
    public var asWatchlist: Watchlist {
        Watchlist(
            id: id,
            name: name,
            symbols: symbols,
            isAutomatic: isAutomatic,
            isHidden: isHidden
        )
    }

    /// Canonical `DATA-KIT` v1.1 default lists (`keel-data.js` line 175).
    public static let canonicalDefaults: [WatchlistSet] = {
        let mine = ["NVDA", "AAPL", "MSFT", "AMZN", "META", "TSLA", "AMD", "SPY", "QQQ"]
        let macro = ["SPY", "QQQ", "IWM", "AAPL", "AMZN", "META"]
        let semis = ["NVDA", "AMD", "AVGO", "TSM"]
        let etfs = ["SPY", "QQQ", "IWM"]
        let heldDefault = ["NVDA", "AAPL", "MSFT", "AMD", "META", "TSLA", "SPY"]
        let alertsDefault = ["NVDA", "AAPL", "TSLA"]
        return [
            WatchlistSet(id: automaticAllId, name: "All", symbols: mine + semis + macro, isAutomatic: true),
            WatchlistSet(id: automaticHeldId, name: "Held", symbols: heldDefault, isAutomatic: true),
            WatchlistSet(id: "mine", name: "Mine", symbols: mine),
            WatchlistSet(id: "macro", name: "Macro", symbols: macro),
            WatchlistSet(id: "semis", name: "Semis", symbols: semis),
            WatchlistSet(id: "etfs", name: "Index ETFs", symbols: etfs),
            WatchlistSet(id: automaticWithAlertsId, name: "With alerts", symbols: alertsDefault, isAutomatic: true)
        ]
    }()
}

/// Trade Watchlist column identifiers and measured min/max/default widths (`FEATURE-SPEC.md` §3, `watchlist.js` `COLS`).
public enum WatchlistColumnId: String, Sendable, Hashable, Codable, CaseIterable {
    case symbol = "sym"
    case last = "last"
    case change = "chg"
    case changePercent = "pct"

    public static let defaultOrder: [WatchlistColumnId] = [.symbol, .last, .change, .changePercent]

    public var label: String {
        switch self {
        case .symbol: return "Symbol"
        case .last: return "Last"
        case .change: return "Chg"
        case .changePercent: return "Chg %"
        }
    }

    public var minWidth: Int {
        switch self {
        case .symbol: return 72
        case .last: return 48
        case .change: return 44
        case .changePercent: return 52
        }
    }

    public var maxWidth: Int {
        switch self {
        case .symbol: return 160
        case .last: return 132
        case .change: return 120
        case .changePercent: return 120
        }
    }

    public var defaultWidth: Int {
        switch self {
        case .symbol: return 84
        case .last: return 64
        case .change: return 56
        case .changePercent: return 64
        }
    }

    public func clampWidth(_ rawWidth: Int) -> Int {
        min(maxWidth, max(minWidth, rawWidth))
    }
}

/// Persisted Watchlist table column order and custom widths (`Symbol` pinned first).
public struct WatchlistColumnLayout: Sendable, Hashable, Codable {
    public let columns: [WatchlistColumnId]
    public let customWidths: [WatchlistColumnId: Int]

    public init(
        columns: [WatchlistColumnId] = WatchlistColumnId.defaultOrder,
        customWidths: [WatchlistColumnId: Int] = [:]
    ) {
        var ordered: [WatchlistColumnId] = [.symbol]
        for col in columns where col != .symbol && !ordered.contains(col) {
            ordered.append(col)
        }
        for col in WatchlistColumnId.defaultOrder where !ordered.contains(col) {
            ordered.append(col)
        }
        var clamped: [WatchlistColumnId: Int] = [:]
        for (col, width) in customWidths {
            clamped[col] = col.clampWidth(width)
        }
        self.columns = ordered
        self.customWidths = clamped
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedCols = try container.decodeIfPresent([WatchlistColumnId].self, forKey: .columns)
            ?? WatchlistColumnId.defaultOrder
        var decodedWidths: [WatchlistColumnId: Int] = [:]
        if let stringKeyed = try? container.decodeIfPresent([String: Int].self, forKey: .customWidths) {
            for (rawKey, value) in stringKeyed {
                if let col = WatchlistColumnId(rawValue: rawKey) {
                    decodedWidths[col] = value
                }
            }
        } else if let enumKeyed = try? container.decodeIfPresent([WatchlistColumnId: Int].self, forKey: .customWidths) {
            decodedWidths = enumKeyed
        }
        self.init(columns: decodedCols, customWidths: decodedWidths)
    }

    public var isDefault: Bool {
        columns == WatchlistColumnId.defaultOrder && customWidths.isEmpty
    }

    public func width(for column: WatchlistColumnId) -> Int {
        if let custom = customWidths[column] {
            return column.clampWidth(custom)
        }
        return column.defaultWidth
    }

    public func movingColumn(_ column: WatchlistColumnId, to destinationIndex: Int) -> WatchlistColumnLayout {
        guard column != .symbol else { return self }
        var remaining = columns.filter { $0 != column }
        let clampedIndex = min(remaining.count, max(1, destinationIndex))
        remaining.insert(column, at: clampedIndex)
        return WatchlistColumnLayout(columns: remaining, customWidths: customWidths)
    }

    public func settingWidth(_ rawWidth: Int, for column: WatchlistColumnId) -> WatchlistColumnLayout {
        var nextWidths = customWidths
        nextWidths[column] = column.clampWidth(rawWidth)
        return WatchlistColumnLayout(columns: columns, customWidths: nextWidths)
    }

    public func resettingWidth(for column: WatchlistColumnId) -> WatchlistColumnLayout {
        var nextWidths = customWidths
        nextWidths.removeValue(forKey: column)
        return WatchlistColumnLayout(columns: columns, customWidths: nextWidths)
    }
}

/// Per-list sort field and 3-click cycle (`My Order`, `Symbol`, `Last`, `Chg`, `Change %`, `watchlist.js` lines 11–17).
public enum WatchlistSortField: String, Sendable, Hashable, Codable, CaseIterable {
    case myOrder = "my"
    case symbol = "sym"
    case last = "last"
    case change = "chg"
    case changePercent = "pct"
}

public struct WatchlistSortState: Sendable, Hashable, Codable {
    public let field: WatchlistSortField
    public let ascending: Bool

    public init(field: WatchlistSortField = .myOrder, ascending: Bool = true) {
        self.field = field
        self.ascending = (field == .myOrder) ? true : ascending
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            field: try container.decodeIfPresent(WatchlistSortField.self, forKey: .field) ?? .myOrder,
            ascending: try container.decodeIfPresent(Bool.self, forKey: .ascending) ?? true
        )
    }

    /// Three-click header cycle: ascending -> descending -> `myOrder` (`watchlist.js` `nextSort`).
    public func next(toggling clickedField: WatchlistSortField) -> WatchlistSortState {
        guard clickedField != .myOrder else {
            return WatchlistSortState(field: .myOrder, ascending: true)
        }
        if field != clickedField {
            return WatchlistSortState(field: clickedField, ascending: true)
        }
        if ascending {
            return WatchlistSortState(field: clickedField, ascending: false)
        }
        return WatchlistSortState(field: .myOrder, ascending: true)
    }
}

/// Complete persisted Watchlist / Charts workspace snapshot stored in `data/watchlists.json`.
public struct WatchlistWorkspaceSnapshot: Sendable, Hashable, Codable {
    public var schemaVersion: Int
    public var lists: [WatchlistSet]
    public var selectedListId: String
    public var collapsedListIds: Set<String>
    public var sortByListId: [String: WatchlistSortState]
    public var columnLayout: WatchlistColumnLayout
    public var nextListSequence: Int

    public init(
        schemaVersion: Int = 1,
        lists: [WatchlistSet] = WatchlistSet.canonicalDefaults,
        selectedListId: String = WatchlistSet.defaultSelectedId,
        collapsedListIds: Set<String> = [WatchlistSet.automaticAllId, WatchlistSet.automaticHeldId],
        sortByListId: [String: WatchlistSortState] = [:],
        columnLayout: WatchlistColumnLayout = WatchlistColumnLayout(),
        nextListSequence: Int = 1
    ) {
        var seenIds = Set<String>()
        var uniqueLists: [WatchlistSet] = []
        for list in lists where !list.id.isEmpty && seenIds.insert(list.id).inserted {
            uniqueLists.append(list)
        }
        if uniqueLists.isEmpty {
            uniqueLists = WatchlistSet.canonicalDefaults
        }
        self.schemaVersion = schemaVersion
        self.lists = uniqueLists
        if uniqueLists.contains(where: { $0.id == selectedListId && !$0.isHidden }) {
            self.selectedListId = selectedListId
        } else if let mine = uniqueLists.first(where: { $0.id == WatchlistSet.defaultSelectedId && !$0.isHidden }) {
            self.selectedListId = mine.id
        } else if let firstVisible = uniqueLists.first(where: { !$0.isHidden }) {
            self.selectedListId = firstVisible.id
        } else {
            self.selectedListId = uniqueLists[0].id
        }
        self.collapsedListIds = collapsedListIds
        self.sortByListId = sortByListId
        self.columnLayout = columnLayout
        self.nextListSequence = max(1, nextListSequence)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            schemaVersion: try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1,
            lists: try container.decodeIfPresent([WatchlistSet].self, forKey: .lists) ?? WatchlistSet.canonicalDefaults,
            selectedListId: try container.decodeIfPresent(String.self, forKey: .selectedListId) ?? WatchlistSet.defaultSelectedId,
            collapsedListIds: try container.decodeIfPresent(Set<String>.self, forKey: .collapsedListIds)
                ?? [WatchlistSet.automaticAllId, WatchlistSet.automaticHeldId],
            sortByListId: try container.decodeIfPresent([String: WatchlistSortState].self, forKey: .sortByListId) ?? [:],
            columnLayout: try container.decodeIfPresent(WatchlistColumnLayout.self, forKey: .columnLayout) ?? WatchlistColumnLayout(),
            nextListSequence: try container.decodeIfPresent(Int.self, forKey: .nextListSequence) ?? 1
        )
    }

    public var visibleLists: [WatchlistSet] {
        lists.filter { !$0.isHidden }
    }

    public var selectedList: WatchlistSet? {
        lists.first(where: { $0.id == selectedListId }) ?? visibleLists.first ?? lists.first
    }

    /// Resolves automatic lists (`All`, `Held`, `With alerts`) dynamically against live held positions and active alerts (`core.js` `KA.lists`).
    public func resolvedLists(
        heldSymbols: [String]? = nil,
        activeAlertSymbols: [String]? = nil
    ) -> [WatchlistSet] {
        var unionUserSymbols: [String] = []
        var seenUnion = Set<String>()
        for list in lists where !list.isAutomatic && !list.isScanner {
            for sym in list.symbols where seenUnion.insert(sym).inserted {
                unionUserSymbols.append(sym)
            }
        }

        return lists.map { list in
            switch list.id {
            case WatchlistSet.automaticAllId where list.isAutomatic:
                return WatchlistSet(
                    id: list.id,
                    name: list.name,
                    symbols: unionUserSymbols,
                    isAutomatic: true,
                    isHidden: list.isHidden
                )
            case WatchlistSet.automaticHeldId where list.isAutomatic:
                let resolved = heldSymbols ?? list.symbols
                return WatchlistSet(
                    id: list.id,
                    name: list.name,
                    symbols: resolved,
                    isAutomatic: true,
                    isHidden: list.isHidden
                )
            case WatchlistSet.automaticWithAlertsId where list.isAutomatic:
                let resolved = activeAlertSymbols ?? list.symbols
                return WatchlistSet(
                    id: list.id,
                    name: list.name,
                    symbols: resolved,
                    isAutomatic: true,
                    isHidden: list.isHidden
                )
            default:
                return list
            }
        }
    }
}

/// Persistent store managing shared Trade Watchlist lists, Charts multi-chart sets, and IB scanner lists (`data/watchlists.json`).
public actor WatchlistStore {
    private let diskStore: DiskStore
    private let undoStack: UndoStack?
    private var state: WatchlistWorkspaceSnapshot
    private var hasLoadedFromDisk: Bool = false

    public init(diskStore: DiskStore, undoStack: UndoStack? = nil) {
        self.diskStore = diskStore
        self.undoStack = undoStack
        self.state = WatchlistWorkspaceSnapshot()
    }

    /// Loads `data/watchlists.json` if present (or initializes canonical defaults in memory) and returns the current workspace snapshot.
    @discardableResult
    public func load() async throws(StorageError) -> WatchlistWorkspaceSnapshot {
        if let loaded = try await diskStore.readJSON(WatchlistWorkspaceSnapshot.self, at: diskStore.watchlistsFileURL) {
            state = loaded
        } else {
            state = WatchlistWorkspaceSnapshot()
        }
        hasLoadedFromDisk = true
        return state
    }

    /// Returns the current shared Watchlist / Charts workspace snapshot, loading from disk on first access.
    public func snapshot() async throws(StorageError) -> WatchlistWorkspaceSnapshot {
        try await ensureLoaded()
        return state
    }

    /// Returns all lists (shared identically between Trade Watchlist and Charts sets).
    public func lists(
        heldSymbols: [String]? = nil,
        activeAlertSymbols: [String]? = nil
    ) async throws(StorageError) -> [WatchlistSet] {
        try await ensureLoaded()
        return state.resolvedLists(heldSymbols: heldSymbols, activeAlertSymbols: activeAlertSymbols)
    }

    // MARK: - List / Charts Set Lifecycle (Create, Scanner, Rename, Reorder, Delete, Hide, Select)

    /// Creates a new shared Watchlist / Charts set (auto-numbering duplicates `"New List 2"`, `"New List 3"` per `core.js`), selects it, persists, and pushes Undo.
    @discardableResult
    public func createList(
        name: String = "New List",
        symbols: [String] = [],
        scannerCode: String? = nil
    ) async throws(StorageError) -> WatchlistSet {
        try await ensureLoaded()
        var validatedSymbols: [String] = []
        for raw in symbols {
            do {
                let normalized = try Contract.normalizeUSSymbol(raw)
                if !validatedSymbols.contains(normalized) {
                    validatedSymbols.append(normalized)
                }
            } catch {
                throw .validationFailed(error.description)
            }
        }

        let existingNames = Set(state.lists.map(\.name))
        let baseName = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(WatchlistSet.maxListNameLength))
        let seedName = baseName.isEmpty ? "New List" : baseName
        var uniqueName = seedName
        if existingNames.contains(uniqueName) {
            var suffix = 2
            while true {
                let suffixText = " \(suffix)"
                let maxBaseChars = max(1, WatchlistSet.maxListNameLength - suffixText.count)
                let candidateBase = String(seedName.prefix(maxBaseChars)).trimmingCharacters(in: .whitespaces)
                let candidate = "\(candidateBase)\(suffixText)"
                if !existingNames.contains(candidate) {
                    uniqueName = candidate
                    break
                }
                suffix += 1
            }
        }

        var seq = state.nextListSequence
        while state.lists.contains(where: { $0.id == "l\(seq)" }) {
            seq += 1
        }
        let listId = "l\(seq)"
        let created = WatchlistSet(
            id: listId,
            name: uniqueName,
            symbols: validatedSymbols,
            isAutomatic: false,
            isHidden: false,
            scannerCode: scannerCode
        )

        let previousSelectedId = state.selectedListId
        state.lists.append(created)
        state.selectedListId = created.id
        state.collapsedListIds.remove(created.id)
        state.nextListSequence = seq + 1
        try await persist()

        await undoStack?.record(
            label: "New List",
            area: .lists,
            noteText: "List \u{201C}\(uniqueName)\u{201D} created.",
            undo: { [weak self] in
                try await self?.applyUndoRemoveCreatedList(id: listId, restoreSelectedId: previousSelectedId)
            },
            redo: { [weak self] in
                try await self?.applyRedoAppendList(created)
            }
        )
        return created
    }

    /// Creates a new IB scanner-backed Watchlist / Charts set from a `WatchlistScannerPreset`.
    @discardableResult
    public func createScannerList(
        preset: WatchlistScannerPreset,
        symbols: [String] = []
    ) async throws(StorageError) -> WatchlistSet {
        try await createList(
            name: preset.displayName,
            symbols: symbols,
            scannerCode: preset.rawValue
        )
    }

    /// Renames a user or scanner list across both Watchlist and Charts (`core.js` `listRename`), rejecting automatic lists.
    @discardableResult
    public func renameList(id: String, to rawName: String) async throws(StorageError) -> WatchlistSet {
        try await ensureLoaded()
        guard let index = state.lists.firstIndex(where: { $0.id == id }) else {
            throw .validationFailed("Watchlist '\(id)' does not exist.")
        }
        let existing = state.lists[index]
        guard existing.canRename else {
            throw .validationFailed("\(existing.name) is automatic and cannot be renamed.")
        }
        let cleaned = String(rawName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(WatchlistSet.maxListNameLength))
        guard !cleaned.isEmpty else {
            throw .validationFailed("List name must not be empty.")
        }
        if cleaned == existing.name {
            return existing
        }

        let oldName = existing.name
        let renamed = WatchlistSet(
            id: existing.id,
            name: cleaned,
            symbols: existing.symbols,
            isAutomatic: false,
            isHidden: existing.isHidden,
            scannerCode: existing.scannerCode
        )
        state.lists[index] = renamed
        try await persist()

        await undoStack?.record(
            label: "Rename List",
            area: .lists,
            noteText: nil,
            undo: { [weak self] in
                try await self?.applySetListName(id: id, name: oldName)
            },
            redo: { [weak self] in
                try await self?.applySetListName(id: id, name: cleaned)
            }
        )
        return renamed
    }

    /// Moves a list relative to its current position (`-1` up/left, `+1` down/right, `⌥↑`/`⌥↓`).
    @discardableResult
    public func moveList(id: String, by offset: Int) async throws(StorageError) -> Bool {
        try await ensureLoaded()
        guard offset != 0, let currentIndex = state.lists.firstIndex(where: { $0.id == id }) else {
            return false
        }
        let destination = currentIndex + offset
        guard (0..<state.lists.count).contains(destination) else {
            return false
        }
        return try await reorderList(id: id, toIndex: destination)
    }

    /// Reorders a list to `destinationIndex` (drag-to-reorder in `Manage Lists` / `Manage Sets`), updating both Watchlist and Charts.
    @discardableResult
    public func reorderList(id: String, toIndex destinationIndex: Int) async throws(StorageError) -> Bool {
        try await ensureLoaded()
        guard let fromIndex = state.lists.firstIndex(where: { $0.id == id }) else {
            return false
        }
        let clampedDestination = min(state.lists.count - 1, max(0, destinationIndex))
        guard clampedDestination != fromIndex else {
            return false
        }

        let previousOrder = state.lists.map(\.id)
        let moved = state.lists.remove(at: fromIndex)
        state.lists.insert(moved, at: clampedDestination)
        let nextOrder = state.lists.map(\.id)
        try await persist()

        await undoStack?.record(
            label: "Move List",
            area: .lists,
            noteText: nil,
            undo: { [weak self] in
                try await self?.applyListOrder(previousOrder)
            },
            redo: { [weak self] in
                try await self?.applyListOrder(nextOrder)
            }
        )
        return true
    }

    /// Deletes a non-automatic list (and its shared Charts set), falling back selection to `"mine"` or the first remaining list (`core.js` `listDelete`).
    @discardableResult
    public func deleteList(id: String) async throws(StorageError) -> WatchlistSet {
        try await ensureLoaded()
        guard let index = state.lists.firstIndex(where: { $0.id == id }) else {
            throw .validationFailed("Watchlist '\(id)' does not exist.")
        }
        let target = state.lists[index]
        guard target.canDelete else {
            throw .validationFailed("\(target.name) is automatic: hide it instead.")
        }

        let previousSelectedId = state.selectedListId
        let wasCollapsed = state.collapsedListIds.remove(id) != nil
        let previousSort = state.sortByListId.removeValue(forKey: id)
        state.lists.remove(at: index)
        if state.selectedListId == id {
            if let mine = state.lists.first(where: { $0.id == WatchlistSet.defaultSelectedId && !$0.isHidden }) {
                state.selectedListId = mine.id
            } else if let firstVisible = state.lists.first(where: { !$0.isHidden }) {
                state.selectedListId = firstVisible.id
            } else if let firstAny = state.lists.first {
                state.selectedListId = firstAny.id
            }
        }
        try await persist()

        await undoStack?.record(
            label: "Delete List",
            area: .lists,
            noteText: "List \u{201C}\(target.name)\u{201D} deleted.",
            undo: { [weak self] in
                try await self?.applyRestoreDeletedList(
                    target,
                    at: index,
                    restoreSelectedId: previousSelectedId,
                    wasCollapsed: wasCollapsed,
                    previousSort: previousSort
                )
            },
            redo: { [weak self] in
                try await self?.applyUndoRemoveCreatedList(id: id, restoreSelectedId: nil)
            }
        )
        return target
    }

    /// Shows or hides an automatic or user list (`Manage Lists` switch / section `Hide`).
    @discardableResult
    public func setListHidden(id: String, isHidden: Bool) async throws(StorageError) -> WatchlistSet {
        try await ensureLoaded()
        guard let index = state.lists.firstIndex(where: { $0.id == id }) else {
            throw .validationFailed("Watchlist '\(id)' does not exist.")
        }
        let existing = state.lists[index]
        if existing.isHidden == isHidden {
            return existing
        }
        let previousSelectedId = state.selectedListId
        let updated = WatchlistSet(
            id: existing.id,
            name: existing.name,
            symbols: existing.symbols,
            isAutomatic: existing.isAutomatic,
            isHidden: isHidden,
            scannerCode: existing.scannerCode
        )
        state.lists[index] = updated
        if isHidden && state.selectedListId == id {
            if let mine = state.lists.first(where: { $0.id == WatchlistSet.defaultSelectedId && !$0.isHidden }) {
                state.selectedListId = mine.id
            } else if let fallback = state.visibleLists.first {
                state.selectedListId = fallback.id
            }
        }
        let newSelectedId = state.selectedListId
        try await persist()

        await undoStack?.record(
            label: isHidden ? "Hide \(existing.name)" : "Show \(existing.name)",
            area: .lists,
            noteText: "\(existing.name) is \(isHidden ? "hidden" : "shown").",
            undo: { [weak self] in
                try await self?.applySetListHidden(id: id, isHidden: !isHidden, selectedId: previousSelectedId)
            },
            redo: { [weak self] in
                try await self?.applySetListHidden(id: id, isHidden: isHidden, selectedId: newSelectedId)
            }
        )
        return updated
    }

    /// Selects the active shared Watchlist / Charts set.
    @discardableResult
    public func selectList(id: String) async throws(StorageError) -> Bool {
        try await ensureLoaded()
        guard state.lists.contains(where: { $0.id == id }) else {
            return false
        }
        guard state.selectedListId != id else {
            return false
        }
        state.selectedListId = id
        try await persist()
        return true
    }

    /// Updates sidebar section disclosure state (`collapsedListIds`).
    public func setListCollapsed(id: String, isCollapsed: Bool) async throws(StorageError) {
        try await ensureLoaded()
        if isCollapsed {
            state.collapsedListIds.insert(id)
        } else {
            state.collapsedListIds.remove(id)
        }
        try await persist()
    }

    /// Updates per-list sort order (`My Order`, `Symbol`, `Last`, `Chg`, `Change %`).
    public func setSort(_ sort: WatchlistSortState, forListId id: String) async throws(StorageError) {
        try await ensureLoaded()
        if sort.field == .myOrder {
            state.sortByListId.removeValue(forKey: id)
        } else {
            state.sortByListId[id] = sort
        }
        try await persist()
    }

    // MARK: - Symbol Operations (Add, Remove, Move Between Lists, Reorder, Scanner Refresh)

    /// Adds a validated US stock, ETF, or read-only index symbol to a user Watchlist / Charts set.
    @discardableResult
    public func addSymbol(
        _ rawSymbol: String,
        toListId listId: String,
        enforceChartsGridLimit: Bool = false
    ) async throws(StorageError) -> WatchlistSet {
        try await ensureLoaded()
        guard let index = state.lists.firstIndex(where: { $0.id == listId }) else {
            throw .validationFailed("Watchlist '\(listId)' does not exist.")
        }
        let target = state.lists[index]
        if let reason = target.symbolEditDisabledReason {
            throw .validationFailed(reason)
        }
        let symbol: String
        do {
            symbol = try Contract.normalizeUSSymbol(rawSymbol)
        } catch {
            throw .validationFailed(error.description)
        }
        guard !target.symbols.contains(symbol) else {
            return target
        }
        if enforceChartsGridLimit && target.symbols.count >= WatchlistSet.maxChartsGridSymbols {
            throw .validationFailed("A Charts set holds up to \(WatchlistSet.maxChartsGridSymbols) symbols.")
        }

        let updated = WatchlistSet(
            id: target.id,
            name: target.name,
            symbols: target.symbols + [symbol],
            isAutomatic: false,
            isHidden: target.isHidden,
            scannerCode: nil
        )
        state.lists[index] = updated
        try await persist()

        await undoStack?.record(
            label: "Add \(symbol) to \(target.name)",
            area: .lists,
            noteText: "Added \(symbol) to \(target.name).",
            undo: { [weak self] in
                try await self?.applyRemoveSymbolDirect(symbol: symbol, listId: listId)
            },
            redo: { [weak self] in
                try await self?.applyInsertSymbolDirect(symbol: symbol, listId: listId, atIndex: nil)
            }
        )
        return updated
    }

    /// Removes a symbol from a user Watchlist / Charts set, posting the verbatim `.lists` warning note when called on an automatic or scanner list (`watchlist.js` line 235).
    @discardableResult
    public func removeSymbol(
        _ rawSymbol: String,
        fromListId listId: String
    ) async throws(StorageError) -> WatchlistSet {
        try await ensureLoaded()
        guard let index = state.lists.firstIndex(where: { $0.id == listId }) else {
            throw .validationFailed("Watchlist '\(listId)' does not exist.")
        }
        let target = state.lists[index]
        if let warning = target.symbolDeleteNoteWarning {
            await undoStack?.postNote(in: .lists, text: warning, kind: .warning)
            throw .validationFailed(warning)
        }
        let symbol: String
        do {
            symbol = try Contract.normalizeUSSymbol(rawSymbol)
        } catch {
            throw .validationFailed(error.description)
        }
        guard let symbolIndex = target.symbols.firstIndex(of: symbol) else {
            return target
        }

        var nextSymbols = target.symbols
        nextSymbols.remove(at: symbolIndex)
        let updated = WatchlistSet(
            id: target.id,
            name: target.name,
            symbols: nextSymbols,
            isAutomatic: false,
            isHidden: target.isHidden,
            scannerCode: nil
        )
        state.lists[index] = updated
        try await persist()

        await undoStack?.record(
            label: "Remove \(symbol) from \(target.name)",
            area: .lists,
            noteText: "Removed \(symbol) from \(target.name).",
            undo: { [weak self] in
                try await self?.applyInsertSymbolDirect(symbol: symbol, listId: listId, atIndex: symbolIndex)
            },
            redo: { [weak self] in
                try await self?.applyRemoveSymbolDirect(symbol: symbol, listId: listId)
            }
        )
        return updated
    }

    /// Moves a symbol to `destinationListId` (removing from `sourceListId` when `sourceListId` is editable, matching `watchlist.js` `Move to List`).
    public func moveSymbol(
        _ rawSymbol: String,
        fromListId sourceListId: String,
        toListId destinationListId: String
    ) async throws(StorageError) {
        try await ensureLoaded()
        guard sourceListId != destinationListId else { return }
        guard let srcIndex = state.lists.firstIndex(where: { $0.id == sourceListId }) else {
            throw .validationFailed("Source watchlist '\(sourceListId)' does not exist.")
        }
        guard let destIndex = state.lists.firstIndex(where: { $0.id == destinationListId }) else {
            throw .validationFailed("Destination watchlist '\(destinationListId)' does not exist.")
        }
        let dest = state.lists[destIndex]
        if let reason = dest.symbolEditDisabledReason {
            throw .validationFailed(reason)
        }
        let symbol: String
        do {
            symbol = try Contract.normalizeUSSymbol(rawSymbol)
        } catch {
            throw .validationFailed(error.description)
        }
        guard !dest.symbols.contains(symbol) else {
            throw .validationFailed("Already in \(dest.name).")
        }

        var removedFromSourceIndex: Int?
        let src = state.lists[srcIndex]
        if src.canEditSymbols, let symIdx = src.symbols.firstIndex(of: symbol) {
            var trimmed = src.symbols
            trimmed.remove(at: symIdx)
            state.lists[srcIndex] = WatchlistSet(
                id: src.id,
                name: src.name,
                symbols: trimmed,
                isAutomatic: false,
                isHidden: src.isHidden,
                scannerCode: nil
            )
            removedFromSourceIndex = symIdx
        }

        let refreshedDestIndex = state.lists.firstIndex(where: { $0.id == destinationListId }) ?? destIndex
        let currentDest = state.lists[refreshedDestIndex]
        state.lists[refreshedDestIndex] = WatchlistSet(
            id: currentDest.id,
            name: currentDest.name,
            symbols: currentDest.symbols + [symbol],
            isAutomatic: false,
            isHidden: currentDest.isHidden,
            scannerCode: nil
        )
        try await persist()

        let capturedSourceRemovalIndex = removedFromSourceIndex
        await undoStack?.record(
            label: "Move \(symbol) to \(dest.name)",
            area: .lists,
            noteText: "Moved \(symbol) to \(dest.name).",
            undo: { [weak self] in
                try await self?.applyRemoveSymbolDirect(symbol: symbol, listId: destinationListId)
                if let capturedSourceRemovalIndex {
                    try await self?.applyInsertSymbolDirect(
                        symbol: symbol,
                        listId: sourceListId,
                        atIndex: capturedSourceRemovalIndex
                    )
                }
            },
            redo: { [weak self] in
                if capturedSourceRemovalIndex != nil {
                    try await self?.applyRemoveSymbolDirect(symbol: symbol, listId: sourceListId)
                }
                try await self?.applyInsertSymbolDirect(symbol: symbol, listId: destinationListId, atIndex: nil)
            }
        )
    }

    /// Reorders a symbol within a user Watchlist / Charts set.
    @discardableResult
    public func reorderSymbol(
        _ rawSymbol: String,
        inListId listId: String,
        toIndex destinationIndex: Int
    ) async throws(StorageError) -> Bool {
        try await ensureLoaded()
        guard let listIndex = state.lists.firstIndex(where: { $0.id == listId }) else {
            return false
        }
        let target = state.lists[listIndex]
        guard target.canEditSymbols else { return false }
        let symbol = (try? Contract.normalizeUSSymbol(rawSymbol))
            ?? rawSymbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let fromIndex = target.symbols.firstIndex(of: symbol) else {
            return false
        }
        let clamped = min(target.symbols.count - 1, max(0, destinationIndex))
        guard clamped != fromIndex else { return false }

        let oldSymbols = target.symbols
        var workingSymbols = oldSymbols
        workingSymbols.remove(at: fromIndex)
        workingSymbols.insert(symbol, at: clamped)
        let nextSymbols = workingSymbols
        state.lists[listIndex] = WatchlistSet(
            id: target.id,
            name: target.name,
            symbols: nextSymbols,
            isAutomatic: false,
            isHidden: target.isHidden,
            scannerCode: nil
        )
        try await persist()

        await undoStack?.record(
            label: "Reorder \(target.name)",
            area: .lists,
            noteText: nil,
            undo: { [weak self] in
                try await self?.applyReplaceSymbolsDirect(listId: listId, symbols: oldSymbols)
            },
            redo: { [weak self] in
                try await self?.applyReplaceSymbolsDirect(listId: listId, symbols: nextSymbols)
            }
        )
        return true
    }

    /// Refreshes symbols on all scanner-backed lists matching `scannerCode` without pushing onto `UndoStack`.
    public func refreshScannerSymbols(
        scannerCode: String,
        symbols: [String]
    ) async throws(StorageError) {
        try await ensureLoaded()
        let cleanedCode = scannerCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let normalized = symbols.compactMap { try? Contract.normalizeUSSymbol($0) }
        var changed = false
        for index in state.lists.indices where state.lists[index].scannerCode == cleanedCode {
            let current = state.lists[index]
            let updated = WatchlistSet(
                id: current.id,
                name: current.name,
                symbols: normalized,
                isAutomatic: false,
                isHidden: current.isHidden,
                scannerCode: current.scannerCode
            )
            if updated != current {
                state.lists[index] = updated
                changed = true
            }
        }
        if changed {
            try await persist()
        }
    }

    // MARK: - Watchlist Column Layout (`Symbol` pinned first, bounded resize, Undo)

    @discardableResult
    public func updateColumnLayout(
        _ newLayout: WatchlistColumnLayout,
        noteText: String? = nil
    ) async throws(StorageError) -> WatchlistColumnLayout {
        try await ensureLoaded()
        let oldLayout = state.columnLayout
        guard newLayout != oldLayout else { return oldLayout }
        state.columnLayout = newLayout
        try await persist()

        await undoStack?.record(
            label: "Undo Column Change",
            area: .columns,
            noteText: noteText,
            undo: { [weak self] in
                try await self?.applyColumnLayoutDirect(oldLayout)
            },
            redo: { [weak self] in
                try await self?.applyColumnLayoutDirect(newLayout)
            }
        )
        return newLayout
    }

    // MARK: - Internal Direct Undo/Redo Applicators

    private func ensureLoaded() async throws(StorageError) {
        guard !hasLoadedFromDisk else { return }
        _ = try await load()
    }

    private func persist() async throws(StorageError) {
        try await diskStore.writeJSON(state, to: diskStore.watchlistsFileURL)
    }

    private func applyUndoRemoveCreatedList(id: String, restoreSelectedId: String?) async throws(StorageError) {
        try await ensureLoaded()
        state.lists.removeAll { $0.id == id }
        state.collapsedListIds.remove(id)
        state.sortByListId.removeValue(forKey: id)
        if let restoreSelectedId, state.lists.contains(where: { $0.id == restoreSelectedId }) {
            state.selectedListId = restoreSelectedId
        } else if state.selectedListId == id {
            if let mine = state.lists.first(where: { $0.id == WatchlistSet.defaultSelectedId && !$0.isHidden }) {
                state.selectedListId = mine.id
            } else if let firstVisible = state.lists.first(where: { !$0.isHidden }) {
                state.selectedListId = firstVisible.id
            } else if let first = state.lists.first {
                state.selectedListId = first.id
            }
        }
        try await persist()
    }

    private func applyRedoAppendList(_ list: WatchlistSet) async throws(StorageError) {
        try await ensureLoaded()
        if !state.lists.contains(where: { $0.id == list.id }) {
            state.lists.append(list)
        }
        state.selectedListId = list.id
        state.collapsedListIds.remove(list.id)
        try await persist()
    }

    private func applyRestoreDeletedList(
        _ list: WatchlistSet,
        at index: Int,
        restoreSelectedId: String,
        wasCollapsed: Bool,
        previousSort: WatchlistSortState?
    ) async throws(StorageError) {
        try await ensureLoaded()
        guard !state.lists.contains(where: { $0.id == list.id }) else { return }
        let clamped = min(state.lists.count, max(0, index))
        state.lists.insert(list, at: clamped)
        if wasCollapsed {
            state.collapsedListIds.insert(list.id)
        }
        if let previousSort {
            state.sortByListId[list.id] = previousSort
        }
        if state.lists.contains(where: { $0.id == restoreSelectedId }) {
            state.selectedListId = restoreSelectedId
        }
        try await persist()
    }

    private func applySetListName(id: String, name: String) async throws(StorageError) {
        try await ensureLoaded()
        guard let index = state.lists.firstIndex(where: { $0.id == id }) else { return }
        let existing = state.lists[index]
        state.lists[index] = WatchlistSet(
            id: existing.id,
            name: name,
            symbols: existing.symbols,
            isAutomatic: existing.isAutomatic,
            isHidden: existing.isHidden,
            scannerCode: existing.scannerCode
        )
        try await persist()
    }

    private func applyListOrder(_ orderedIds: [String]) async throws(StorageError) {
        try await ensureLoaded()
        let byId = Dictionary(uniqueKeysWithValues: state.lists.map { ($0.id, $0) })
        var reordered: [WatchlistSet] = []
        var used = Set<String>()
        for id in orderedIds {
            if let found = byId[id], used.insert(id).inserted {
                reordered.append(found)
            }
        }
        for leftover in state.lists where used.insert(leftover.id).inserted {
            reordered.append(leftover)
        }
        state.lists = reordered
        try await persist()
    }

    private func applySetListHidden(id: String, isHidden: Bool, selectedId: String) async throws(StorageError) {
        try await ensureLoaded()
        guard let index = state.lists.firstIndex(where: { $0.id == id }) else { return }
        let existing = state.lists[index]
        state.lists[index] = WatchlistSet(
            id: existing.id,
            name: existing.name,
            symbols: existing.symbols,
            isAutomatic: existing.isAutomatic,
            isHidden: isHidden,
            scannerCode: existing.scannerCode
        )
        if state.lists.contains(where: { $0.id == selectedId }) {
            state.selectedListId = selectedId
        }
        try await persist()
    }

    private func applyInsertSymbolDirect(
        symbol: String,
        listId: String,
        atIndex: Int?
    ) async throws(StorageError) {
        try await ensureLoaded()
        guard let index = state.lists.firstIndex(where: { $0.id == listId }) else { return }
        let current = state.lists[index]
        guard !current.symbols.contains(symbol) else { return }
        var syms = current.symbols
        if let atIndex {
            syms.insert(symbol, at: min(syms.count, max(0, atIndex)))
        } else {
            syms.append(symbol)
        }
        state.lists[index] = WatchlistSet(
            id: current.id,
            name: current.name,
            symbols: syms,
            isAutomatic: current.isAutomatic,
            isHidden: current.isHidden,
            scannerCode: current.scannerCode
        )
        try await persist()
    }

    private func applyRemoveSymbolDirect(symbol: String, listId: String) async throws(StorageError) {
        try await ensureLoaded()
        guard let index = state.lists.firstIndex(where: { $0.id == listId }) else { return }
        let current = state.lists[index]
        state.lists[index] = WatchlistSet(
            id: current.id,
            name: current.name,
            symbols: current.symbols.filter { $0 != symbol },
            isAutomatic: current.isAutomatic,
            isHidden: current.isHidden,
            scannerCode: current.scannerCode
        )
        try await persist()
    }

    private func applyReplaceSymbolsDirect(listId: String, symbols: [String]) async throws(StorageError) {
        try await ensureLoaded()
        guard let index = state.lists.firstIndex(where: { $0.id == listId }) else { return }
        let current = state.lists[index]
        state.lists[index] = WatchlistSet(
            id: current.id,
            name: current.name,
            symbols: symbols,
            isAutomatic: current.isAutomatic,
            isHidden: current.isHidden,
            scannerCode: current.scannerCode
        )
        try await persist()
    }

    private func applyColumnLayoutDirect(_ layout: WatchlistColumnLayout) async throws(StorageError) {
        try await ensureLoaded()
        state.columnLayout = layout
        try await persist()
    }
}
