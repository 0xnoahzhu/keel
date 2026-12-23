import Foundation
import KeelDomain

/// One US stock or ETF entry in the Lock Screen stock list (`r13/LOCK-SYMBOLS.md`, `ANSWERS.md` Q3, `locklist.js`).
public struct LockSymbolEntry: Sendable, Hashable, Codable, Identifiable {
    private static let knownReadOnlyIndexSymbols: Set<String> = [
        "SPX", "SPXW", "NDX", "NDXP", "RUT", "RUTW", "VIX", "VIXW",
        "DJX", "OEX", "XSP", "TICK-NYSE", "TRIN-NYSE", "AD-NYSE", "VOL-NYSE"
    ]

    public let symbol: String
    public let name: String
    public let primaryExchange: String
    public let kind: AssetKind
    public let conId: Int?
    public let isBuiltIn: Bool

    public init(
        symbol rawSymbol: String,
        name rawName: String,
        primaryExchange rawExchange: String,
        kind: AssetKind = .stock,
        conId: Int? = nil,
        isBuiltIn: Bool = false
    ) throws(StorageError) {
        guard kind == .stock || kind == .etf else {
            throw .validationFailed("Lock Screen Stocks accepts US stocks and ETFs only (got \(kind.rawValue)).")
        }
        let normalizedSymbol: String
        do {
            normalizedSymbol = try Contract.normalizeUSSymbol(rawSymbol)
        } catch {
            throw .validationFailed(error.description)
        }
        if Self.knownReadOnlyIndexSymbols.contains(normalizedSymbol) {
            throw .validationFailed("Lock Screen Stocks accepts US stocks and ETFs only (\(normalizedSymbol) is a read-only index).")
        }
        // Validate US exchange scope via Contract construction.
        do {
            if kind == .etf {
                _ = try Contract.etf(normalizedSymbol, conId: conId, name: rawName, primaryExchange: rawExchange)
            } else {
                _ = try Contract.stock(normalizedSymbol, conId: conId, name: rawName, primaryExchange: rawExchange)
            }
        } catch {
            throw .validationFailed(error.description)
        }

        let trimmedName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedExchange = rawExchange.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.symbol = normalizedSymbol
        self.name = trimmedName.isEmpty ? normalizedSymbol : trimmedName
        self.primaryExchange = trimmedExchange.isEmpty ? "SMART" : trimmedExchange
        self.kind = kind
        self.conId = conId
        self.isBuiltIn = isBuiltIn
    }

    public init(contract: Contract, isBuiltIn: Bool = false) throws(StorageError) {
        try self.init(
            symbol: contract.symbol,
            name: contract.name ?? contract.symbol,
            primaryExchange: contract.primaryExchange ?? contract.exchange,
            kind: contract.kind,
            conId: contract.conId,
            isBuiltIn: isBuiltIn
        )
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            symbol: try container.decode(String.self, forKey: .symbol),
            name: try container.decodeIfPresent(String.self, forKey: .name) ?? "",
            primaryExchange: try container.decodeIfPresent(String.self, forKey: .primaryExchange) ?? "NASDAQ",
            kind: try container.decodeIfPresent(AssetKind.self, forKey: .kind) ?? .stock,
            conId: try container.decodeIfPresent(Int.self, forKey: .conId),
            isBuiltIn: try container.decodeIfPresent(Bool.self, forKey: .isBuiltIn) ?? false
        )
    }

    public var id: String { symbol }

    /// Class- and key-safe identifier converting spaces to underscores (`"BRK B"` -> `"BRK_B"`, `locklist.js` `cid`).
    public var keyIdentifier: String {
        symbol.replacingOccurrences(of: " ", with: "_")
    }
}

/// One row in the Lock Screen stock-picker menu (`LOCK-SYMBOLS.md` §2–3, `lock.js` line 118).
public struct LockPickerItem: Sendable, Hashable, Codable, Identifiable {
    public let entry: LockSymbolEntry
    public let index: Int
    /// Thin separator appears strictly before the first user-added symbol; omitted when no user symbols exist (`LOCK-SYMBOLS.md` §3).
    public let hasSeparatorBefore: Bool
    public let isChecked: Bool
    public let isHighlighted: Bool

    public init(
        entry: LockSymbolEntry,
        index: Int,
        hasSeparatorBefore: Bool,
        isChecked: Bool,
        isHighlighted: Bool
    ) {
        self.entry = entry
        self.index = index
        self.hasSeparatorBefore = hasSeparatorBefore
        self.isChecked = isChecked
        self.isHighlighted = isHighlighted
    }

    public var id: String { entry.symbol }
    public var symbol: String { entry.symbol }
    public var name: String { entry.name }
}

/// One result row in the `Settings › Privacy and Security › Lock Screen Stocks` `+` search popover (`locklist.js` `popVals`).
public struct LockSymbolSearchMatch: Sendable, Hashable, Codable, Identifiable {
    public let entry: LockSymbolEntry
    public let isInList: Bool

    public init(entry: LockSymbolEntry, isInList: Bool) {
        self.entry = entry
        self.isInList = isInList
    }

    public var id: String { entry.symbol }
    public var symbol: String { entry.symbol }
    public var name: String { entry.name }
    public var canAdd: Bool { !isInList }

    /// Trailing column label: `"In the list"` when dimmed, or primary exchange when selectable (`LOCK-SYMBOLS.md` §2, `locklist.js` line 146).
    public var trailingLabel: String {
        isInList ? "In the list" : entry.primaryExchange
    }

    /// Tooltip shown on dimmed rows already present in built-in or user symbols (`locklist.js` line 147).
    public var tooltipText: String? {
        isInList ? "\(entry.symbol) is in the list already." : nil
    }
}

/// Immutable state snapshot of `LockSymbolList` shared by the Lock Screen picker and `Settings › Privacy and Security`.
public struct LockSymbolListSnapshot: Sendable, Hashable, Codable {
    public let builtInSymbols: [LockSymbolEntry]
    public let userSymbols: [LockSymbolEntry]
    public let activeSymbol: String
    public let selectedSettingsSymbol: String?
    public let isGatewayConnected: Bool
    public let isEditingLocked: Bool

    public init(
        builtInSymbols: [LockSymbolEntry],
        userSymbols: [LockSymbolEntry],
        activeSymbol: String,
        selectedSettingsSymbol: String?,
        isGatewayConnected: Bool = true,
        isEditingLocked: Bool = false
    ) {
        self.builtInSymbols = builtInSymbols
        self.userSymbols = userSymbols
        let combined = builtInSymbols + userSymbols
        if combined.contains(where: { $0.symbol == activeSymbol }) {
            self.activeSymbol = activeSymbol
        } else {
            self.activeSymbol = LockSymbolList.fallbackSymbol
        }
        if let selectedSettingsSymbol, userSymbols.contains(where: { $0.symbol == selectedSettingsSymbol }) {
            self.selectedSettingsSymbol = selectedSettingsSymbol
        } else {
            self.selectedSettingsSymbol = nil
        }
        self.isGatewayConnected = isGatewayConnected
        self.isEditingLocked = isEditingLocked
    }

    /// All selectable lock-screen symbols: 9 built-in stocks followed by up to 20 user symbols in added order.
    public var allEntries: [LockSymbolEntry] {
        builtInSymbols + userSymbols
    }

    /// Active `LockSymbolEntry` currently shown on the lock screen (guaranteed valid, falling back to `NVDA`).
    public var activeEntry: LockSymbolEntry {
        allEntries.first { $0.symbol == activeSymbol } ?? LockSymbolList.builtInNVDA
    }

    public var isEmpty: Bool { userSymbols.isEmpty }
    public var isFull: Bool { userSymbols.count >= LockSymbolList.maxUserSymbols }

    public var builtInSummaryLine: String {
        builtInSymbols.map(\.symbol).joined(separator: ", ")
    }

    public var builtInTooltipLine: String {
        builtInSymbols.map { "\($0.symbol) \($0.name)" }.joined(separator: " \u{00B7} ")
    }

    public var countText: String {
        "\(userSymbols.count) of \(LockSymbolList.maxUserSymbols)"
    }

    public var countAccessibilityLabel: String {
        "\(userSymbols.count) of \(LockSymbolList.maxUserSymbols) symbols added"
    }

    public var emptyPlaceholderText: String {
        "No symbols added yet"
    }

    public var canAddSymbol: Bool {
        !isEditingLocked && isGatewayConnected && !isFull
    }

    public var canRemoveSelectedSymbol: Bool {
        !isEditingLocked && selectedSettingsSymbol != nil
    }

    public var addTooltipText: String {
        "Add a symbol"
    }

    public var removeTooltipText: String {
        if let selected = selectedSettingsSymbol {
            return "Remove \(selected)"
        }
        return "Select a symbol to remove it."
    }

    /// Inline reason line below the `+/-` bar when offline or at the 20-symbol limit (`LOCK-SYMBOLS.md` §2–3, `locklist.js` line 134).
    public var statusLine: String? {
        if !isGatewayConnected {
            return "Connect to IB Gateway to add a symbol."
        }
        if isFull {
            return "The list is full. Remove a symbol to add another."
        }
        return nil
    }

    public var footerText: String {
        "The lock screen can show any of these. Built-in stocks cannot be removed."
    }

    public func contains(_ rawSymbol: String) -> Bool {
        guard let normalized = try? Contract.normalizeUSSymbol(rawSymbol) else {
            return false
        }
        return allEntries.contains { $0.symbol == normalized }
    }

    public func pickerItems(highlightedIndex: Int? = nil) -> [LockPickerItem] {
        let entries = allEntries
        let builtInCount = builtInSymbols.count
        return entries.enumerated().map { index, entry in
            LockPickerItem(
                entry: entry,
                index: index,
                hasSeparatorBefore: index == builtInCount && !userSymbols.isEmpty,
                isChecked: entry.symbol == activeSymbol,
                isHighlighted: highlightedIndex == index
            )
        }
    }
}

private struct PersistedLockSymbolsEnvelope: Sendable, Codable {
    var schemaVersion: Int = 1
    var activeSymbol: String
    var userSymbols: [LockSymbolEntry]
}

/// Persistent Lock Screen stock list (`data/lock-symbols.json`, surviving **Reset Keel** per `LOCK-SPEC.md` §5 and `PLAN.md` §1.5).
///
/// Implements `r13/LOCK-SYMBOLS.md` and `ANSWERS.md` Q3:
/// - 9 immutable built-in stocks (`AAPL, AMZN, AVGO, GOOGL, META, MSFT, NVDA, TSLA, TSM`).
/// - Up to 20 user-added US stocks/ETFs in added order, edited solely in `Settings › Privacy and Security` while unlocked.
/// - `NVDA` is shown first and is the automatic fallback whenever the currently displayed symbol is removed.
/// - Every Settings add and remove records a reversible `.settings` inline note on `UndoStack`.
public actor LockSymbolList {
    public static let fallbackSymbol = "NVDA"
    public static let maxUserSymbols = 20
    public static let maxSearchResults = 16
    public static let searchDebounceMilliseconds = 400

    internal static let builtInNVDA = makeStaticEntry("NVDA", "NVIDIA Corp", "NASDAQ", .stock, isBuiltIn: true)

    /// The 9 immutable built-in US stocks (`ANSWERS.md` Q3, `locklist.js` `BUILT`).
    public static let builtInSymbols: [LockSymbolEntry] = [
        makeStaticEntry("AAPL", "Apple Inc", "NASDAQ", .stock, isBuiltIn: true),
        makeStaticEntry("AMZN", "Amazon.com Inc", "NASDAQ", .stock, isBuiltIn: true),
        makeStaticEntry("AVGO", "Broadcom Inc", "NASDAQ", .stock, isBuiltIn: true),
        makeStaticEntry("GOOGL", "Alphabet Inc Class A", "NASDAQ", .stock, isBuiltIn: true),
        makeStaticEntry("META", "Meta Platforms Inc", "NASDAQ", .stock, isBuiltIn: true),
        makeStaticEntry("MSFT", "Microsoft Corp", "NASDAQ", .stock, isBuiltIn: true),
        builtInNVDA,
        makeStaticEntry("TSLA", "Tesla Inc", "NASDAQ", .stock, isBuiltIn: true),
        makeStaticEntry("TSM", "Taiwan Semiconductor ADR", "NYSE", .stock, isBuiltIn: true)
    ]

    /// Initial user symbols shipped in the canonical mockup (`locklist.js` `MINE0 = ['AMD', 'SPY']`).
    public static let canonicalDefaultUserSymbols: [LockSymbolEntry] = [
        makeStaticEntry("AMD", "Advanced Micro Devices", "NASDAQ", .stock, isBuiltIn: false),
        makeStaticEntry("SPY", "SPDR S&P 500 ETF Trust", "ARCA", .etf, isBuiltIn: false)
    ]

    /// The 26 additional US stocks and ETFs in the mockup search catalog (`locklist.js` `CAT`), combined with `builtInSymbols` (35 total).
    public static let canonicalSearchCatalog: [LockSymbolEntry] = builtInSymbols + [
        makeStaticEntry("AMD", "Advanced Micro Devices", "NASDAQ", .stock, isBuiltIn: false),
        makeStaticEntry("ARM", "Arm Holdings ADR", "NASDAQ", .stock, isBuiltIn: false),
        makeStaticEntry("BAC", "Bank of America Corp", "NYSE", .stock, isBuiltIn: false),
        makeStaticEntry("BRK B", "Berkshire Hathaway Inc Class B", "NYSE", .stock, isBuiltIn: false),
        makeStaticEntry("COST", "Costco Wholesale Corp", "NASDAQ", .stock, isBuiltIn: false),
        makeStaticEntry("CRM", "Salesforce Inc", "NYSE", .stock, isBuiltIn: false),
        makeStaticEntry("DIA", "SPDR Dow Jones Industrial ETF", "ARCA", .etf, isBuiltIn: false),
        makeStaticEntry("DIS", "Walt Disney Co", "NYSE", .stock, isBuiltIn: false),
        makeStaticEntry("INTC", "Intel Corp", "NASDAQ", .stock, isBuiltIn: false),
        makeStaticEntry("IWM", "iShares Russell 2000 ETF", "ARCA", .etf, isBuiltIn: false),
        makeStaticEntry("JPM", "JPMorgan Chase & Co", "NYSE", .stock, isBuiltIn: false),
        makeStaticEntry("LLY", "Eli Lilly & Co", "NYSE", .stock, isBuiltIn: false),
        makeStaticEntry("MRVL", "Marvell Technology", "NASDAQ", .stock, isBuiltIn: false),
        makeStaticEntry("MU", "Micron Technology", "NASDAQ", .stock, isBuiltIn: false),
        makeStaticEntry("NFLX", "Netflix Inc", "NASDAQ", .stock, isBuiltIn: false),
        makeStaticEntry("ORCL", "Oracle Corp", "NYSE", .stock, isBuiltIn: false),
        makeStaticEntry("PFE", "Pfizer Inc", "NYSE", .stock, isBuiltIn: false),
        makeStaticEntry("PLD", "Prologis Inc", "NYSE", .stock, isBuiltIn: false),
        makeStaticEntry("PLTR", "Palantir Technologies", "NASDAQ", .stock, isBuiltIn: false),
        makeStaticEntry("QCOM", "Qualcomm Inc", "NASDAQ", .stock, isBuiltIn: false),
        makeStaticEntry("QQQ", "Invesco QQQ Trust", "NASDAQ", .etf, isBuiltIn: false),
        makeStaticEntry("SPY", "SPDR S&P 500 ETF Trust", "ARCA", .etf, isBuiltIn: false),
        makeStaticEntry("UBER", "Uber Technologies", "NYSE", .stock, isBuiltIn: false),
        makeStaticEntry("V", "Visa Inc Class A", "NYSE", .stock, isBuiltIn: false),
        makeStaticEntry("WMT", "Walmart Inc", "NASDAQ", .stock, isBuiltIn: false),
        makeStaticEntry("XOM", "Exxon Mobil Corp", "NYSE", .stock, isBuiltIn: false)
    ]

    private static let builtInSymbolSet: Set<String> = Set(builtInSymbols.map(\.symbol))

    private let diskStore: DiskStore
    private let undoStack: UndoStack?
    /// The simulated market makes its contract numbers up: they never go into the file, which both markets read (`PLAN.md` `H03`).
    private let hasInventedNumbers: Bool
    /// Those that stood in the file, or came from another Mac: they are IBKR's, and stay.
    private var realNumbers: [String: Int] = [:]
    public nonisolated let defaultUserSymbols: [LockSymbolEntry]

    private var userSymbols: [LockSymbolEntry]
    private var activeSymbol: String
    private var selectedSettingsSymbol: String?
    private var isGatewayConnected: Bool = true
    private var isEditingLocked: Bool = false
    private var hasLoadedFromDisk: Bool = false

    public init(
        diskStore: DiskStore,
        undoStack: UndoStack? = nil,
        defaultUserSymbols: [LockSymbolEntry] = LockSymbolList.canonicalDefaultUserSymbols,
        hasInventedNumbers: Bool = false
    ) {
        self.diskStore = diskStore
        self.undoStack = undoStack
        self.hasInventedNumbers = hasInventedNumbers
        let sanitizedDefaults = Self.sanitizeUserEntries(defaultUserSymbols)
        self.defaultUserSymbols = sanitizedDefaults
        self.userSymbols = sanitizedDefaults
        self.activeSymbol = Self.fallbackSymbol
        self.selectedSettingsSymbol = nil
    }

    // MARK: - Loading & Snapshots

    /// Loads `data/lock-symbols.json` if present, or initializes with `defaultUserSymbols` and `NVDA` selected.
    @discardableResult
    public func load() async throws(StorageError) -> LockSymbolListSnapshot {
        let first = PersistedLockSymbolsEnvelope(activeSymbol: Self.fallbackSymbol, userSymbols: defaultUserSymbols)
        if let persisted = try await diskStore.readKept(
            PersistedLockSymbolsEnvelope.self, at: diskStore.lockSymbolsFileURL, defaults: first, newestVersion: first.schemaVersion
        ) {
            userSymbols = Self.sanitizeUserEntries(persisted.userSymbols)
            realNumbers = Self.numbers(of: userSymbols)
            let normalizedActive = (try? Contract.normalizeUSSymbol(persisted.activeSymbol)) ?? Self.fallbackSymbol
            if Self.builtInSymbolSet.contains(normalizedActive)
                || userSymbols.contains(where: { $0.symbol == normalizedActive }) {
                activeSymbol = normalizedActive
            } else {
                activeSymbol = Self.fallbackSymbol
            }
        } else {
            userSymbols = defaultUserSymbols
            activeSymbol = Self.fallbackSymbol
        }
        if let selectedSettingsSymbol, !userSymbols.contains(where: { $0.symbol == selectedSettingsSymbol }) {
            self.selectedSettingsSymbol = nil
        }
        hasLoadedFromDisk = true
        return makeSnapshot()
    }

    /// Returns an immutable snapshot of built-in symbols, user symbols, active lock symbol, and Settings UI state.
    public func snapshot() async throws(StorageError) -> LockSymbolListSnapshot {
        try await ensureLoaded()
        return makeSnapshot()
    }

    /// Updates IB Gateway connectivity status (`LOCK-SYMBOLS.md` §2: offline disables `+` adding while keeping `-` removal active).
    @discardableResult
    public func setGatewayConnected(_ connected: Bool) async throws(StorageError) -> LockSymbolListSnapshot {
        try await ensureLoaded()
        isGatewayConnected = connected
        return makeSnapshot()
    }

    /// Synchronizes whether Keel is currently locked so Settings-only mutations (`addSymbol`/`removeSymbol`) are rejected while locked (`ANSWERS.md` Q3).
    internal func setEditingLocked(_ locked: Bool) {
        isEditingLocked = locked
    }

    // MARK: - Lock Screen Choice (Choose-Only, Allowed While Locked & During Lockout)

    /// Selects which stock or ETF from the existing list is displayed on the lock screen (`LOCK-SYMBOLS.md` §2).
    ///
    /// Does not add or remove symbols and never records a Settings Undo note.
    @discardableResult
    public func chooseLockSymbol(_ rawSymbol: String) async throws(StorageError) -> LockSymbolListSnapshot {
        try await ensureLoaded()
        let normalized: String
        do {
            normalized = try Contract.normalizeUSSymbol(rawSymbol)
        } catch {
            throw .validationFailed(error.description)
        }
        let all = Self.builtInSymbols + userSymbols
        guard all.contains(where: { $0.symbol == normalized }) else {
            throw .validationFailed("\(normalized) is not in Lock Screen Stocks.")
        }
        guard activeSymbol != normalized else {
            return makeSnapshot()
        }
        activeSymbol = normalized
        try await persist()
        return makeSnapshot()
    }

    // MARK: - Settings › Privacy and Security › Lock Screen Stocks Editing (Unlocked Only)

    /// Selects a row in `Settings › Privacy and Security › Lock Screen Stocks` (`Added by You`).
    @discardableResult
    public func selectSettingsRow(_ rawSymbol: String?) async throws(StorageError) -> LockSymbolListSnapshot {
        try await ensureLoaded()
        try assertUnlockedForSettingsEdit()
        guard let rawSymbol else {
            selectedSettingsSymbol = nil
            return makeSnapshot()
        }
        let normalized: String
        do {
            normalized = try Contract.normalizeUSSymbol(rawSymbol)
        } catch {
            throw .validationFailed(error.description)
        }
        guard userSymbols.contains(where: { $0.symbol == normalized }) else {
            throw .validationFailed("\(normalized) is not in Added by You.")
        }
        selectedSettingsSymbol = normalized
        return makeSnapshot()
    }

    /// Moves the Settings list selection up (`offset = -1`) or down (`offset = +1`) (`locklist.js` `listKey`).
    @discardableResult
    public func moveSettingsSelection(by offset: Int) async throws(StorageError) -> LockSymbolListSnapshot {
        try await ensureLoaded()
        try assertUnlockedForSettingsEdit()
        guard !userSymbols.isEmpty, offset != 0 else {
            return makeSnapshot()
        }
        let targetIndex: Int
        if let current = selectedSettingsSymbol,
           let currentIndex = userSymbols.firstIndex(where: { $0.symbol == current }) {
            targetIndex = max(0, min(userSymbols.count - 1, currentIndex + (offset > 0 ? 1 : -1)))
        } else {
            targetIndex = offset > 0 ? 0 : (userSymbols.count - 1)
        }
        selectedSettingsSymbol = userSymbols[targetIndex].symbol
        return makeSnapshot()
    }

    /// Adds a US stock or ETF to `Added by You` in added order (up to 20), normalizing `BRK.B` -> `BRK B` and recording a `.settings` Undo note (`LOCK-SYMBOLS.md` §2–3).
    @discardableResult
    public func addSymbol(
        _ rawSymbol: String,
        name: String? = nil,
        primaryExchange: String? = nil,
        kind: AssetKind? = nil,
        conId: Int? = nil
    ) async throws(StorageError) -> LockSymbolListSnapshot {
        let normalized: String
        do {
            normalized = try Contract.normalizeUSSymbol(rawSymbol)
        } catch {
            throw .validationFailed(error.description)
        }
        let catalogMatch = Self.canonicalSearchCatalog.first { $0.symbol == normalized }
        let entry = try LockSymbolEntry(
            symbol: normalized,
            name: name ?? catalogMatch?.name ?? normalized,
            primaryExchange: primaryExchange ?? catalogMatch?.primaryExchange ?? "NASDAQ",
            kind: kind ?? catalogMatch?.kind ?? .stock,
            conId: conId ?? catalogMatch?.conId,
            isBuiltIn: false
        )
        return try await addSymbol(entry)
    }

    /// Adds a validated `LockSymbolEntry` in `Settings › Privacy and Security › Lock Screen Stocks` with Undo/Redo.
    @discardableResult
    public func addSymbol(_ incoming: LockSymbolEntry) async throws(StorageError) -> LockSymbolListSnapshot {
        try await ensureLoaded()
        try assertUnlockedForSettingsEdit()
        guard isGatewayConnected else {
            throw .validationFailed("Connect to IB Gateway to add a symbol.")
        }
        guard userSymbols.count < Self.maxUserSymbols else {
            throw .validationFailed("The list is full. Remove a symbol to add another.")
        }
        let entry = try LockSymbolEntry(
            symbol: incoming.symbol,
            name: incoming.name,
            primaryExchange: incoming.primaryExchange,
            kind: incoming.kind,
            conId: incoming.conId,
            isBuiltIn: false
        )
        guard !Self.builtInSymbolSet.contains(entry.symbol),
              !userSymbols.contains(where: { $0.symbol == entry.symbol }) else {
            throw .validationFailed("\(entry.symbol) is in the list already.")
        }

        userSymbols.append(entry)
        selectedSettingsSymbol = entry.symbol
        try await persist()

        await undoStack?.record(
            label: "Add Symbol",
            area: .settings,
            noteText: "\(entry.symbol) added to Lock Screen Stocks.",
            undo: { [weak self] in
                try await self?.dropAddedSymbolForUndo(entry.symbol)
            },
            redo: { [weak self] in
                try await self?.reappendSymbolForRedo(entry)
            }
        )
        return makeSnapshot()
    }

    /// Removes the currently selected symbol in `Settings › Privacy and Security › Lock Screen Stocks` (`-` button, `Delete`, or `Forward Delete`).
    @discardableResult
    public func removeSelectedSymbol() async throws(StorageError) -> LockSymbolListSnapshot {
        try await ensureLoaded()
        try assertUnlockedForSettingsEdit()
        guard let selected = selectedSettingsSymbol else {
            throw .validationFailed("Select a symbol to remove it.")
        }
        return try await removeSymbol(selected)
    }

    /// Removes `rawSymbol` from `Added by You` immediately (works offline, falls back active lock symbol to `NVDA`, and records Undo to restore at its exact old index).
    @discardableResult
    public func removeSymbol(_ rawSymbol: String) async throws(StorageError) -> LockSymbolListSnapshot {
        try await ensureLoaded()
        try assertUnlockedForSettingsEdit()
        let normalized: String
        do {
            normalized = try Contract.normalizeUSSymbol(rawSymbol)
        } catch {
            throw .validationFailed(error.description)
        }
        if Self.builtInSymbolSet.contains(normalized) {
            throw .validationFailed("Built-in stocks cannot be removed.")
        }
        guard let removedIndex = userSymbols.firstIndex(where: { $0.symbol == normalized }) else {
            throw .validationFailed("\(normalized) is not in Lock Screen Stocks.")
        }

        let removedEntry = userSymbols.remove(at: removedIndex)
        updateSelectionAfterRemoval(at: removedIndex, removedSymbol: removedEntry.symbol)
        if activeSymbol == removedEntry.symbol {
            activeSymbol = Self.fallbackSymbol
        }
        try await persist()

        await undoStack?.record(
            label: "Remove Symbol",
            area: .settings,
            noteText: "\(removedEntry.symbol) removed from Lock Screen Stocks.",
            undo: { [weak self] in
                try await self?.putBackRemovedSymbolForUndo(removedEntry, at: removedIndex)
            },
            redo: { [weak self] in
                try await self?.removeSymbolDirectForRedo(removedEntry.symbol)
            }
        )
        return makeSnapshot()
    }

    // MARK: - Symbol Search (`LOCK-SYMBOLS.md` §2–4, `locklist.js` `norm` & `search`)

    /// Normalizes search text to IB US symbol notation (`"brk.b"`, `"BRK-B"`, `"BRK/B"` -> `"BRK B"`, `locklist.js` `norm`).
    public static func normalizeSearchQuery(_ rawQuery: String) -> String {
        let upper = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !upper.isEmpty else { return "" }
        var replaced = ""
        replaced.reserveCapacity(upper.count)
        for ch in upper {
            if ch == "." || ch == "/" || ch == "-" || ch.isWhitespace {
                replaced.append(" ")
            } else {
                replaced.append(ch)
            }
        }
        return replaced
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    /// Formats the verbatim empty-search sentence with curly double quotes (`LOCK-SYMBOLS.md` §2–3, `locklist.js` line 153).
    public static func noMatchMessage(for rawQuery: String) -> String {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return "No US stock or ETF matches \u{201C}\(trimmed)\u{201D}"
    }

    /// Searches a catalog of US stocks/ETFs using `locklist.js` matching rules (exact ticker first, ticker prefixes, then 2+-letter company-name word prefixes, max 16 rows).
    public func search(
        _ rawQuery: String,
        catalog: [LockSymbolEntry] = LockSymbolList.canonicalSearchCatalog
    ) async throws(StorageError) -> [LockSymbolSearchMatch] {
        try await ensureLoaded()
        let query = Self.normalizeSearchQuery(rawQuery)
        guard !query.isEmpty else { return [] }
        let wordQuery = Self.normalizeCompanyWords(query)

        var seenCatalog = Set<String>()
        var uniqueCatalog: [LockSymbolEntry] = []
        for item in catalog where (item.kind == .stock || item.kind == .etf) && seenCatalog.insert(item.symbol).inserted {
            uniqueCatalog.append(item)
        }

        var byTicker: [LockSymbolEntry] = []
        var byName: [LockSymbolEntry] = []
        let rawNeedleWithLeadingSpace = " " + query
        let wordNeedleWithLeadingSpace = " " + wordQuery

        for item in uniqueCatalog {
            if item.symbol.hasPrefix(query) {
                byTicker.append(item)
            } else if query.count >= 2 {
                let normalizedName = " " + Self.normalizeCompanyWords(item.name)
                let rawCollapsedName = " " + item.name.uppercased()
                    .split(whereSeparator: \.isWhitespace)
                    .joined(separator: " ")
                if (wordQuery.count >= 2 && normalizedName.contains(wordNeedleWithLeadingSpace))
                    || rawCollapsedName.contains(rawNeedleWithLeadingSpace) {
                    byName.append(item)
                }
            }
        }

        let comparator: (LockSymbolEntry, LockSymbolEntry) -> Bool = { lhs, rhs in
            if lhs.symbol == query && rhs.symbol != query { return true }
            if rhs.symbol == query && lhs.symbol != query { return false }
            return lhs.symbol < rhs.symbol
        }
        byTicker.sort(by: comparator)
        byName.sort(by: comparator)

        let existingSet = Self.builtInSymbolSet.union(userSymbols.map(\.symbol))
        return (byTicker + byName)
            .prefix(Self.maxSearchResults)
            .map { entry in
                LockSymbolSearchMatch(
                    entry: entry,
                    isInList: existingSet.contains(entry.symbol)
                )
            }
    }

    // MARK: - Internal Undo / Redo & Persistence Helpers

    private func assertUnlockedForSettingsEdit() throws(StorageError) {
        if isEditingLocked {
            throw .validationFailed("Unlock Keel to edit Lock Screen Stocks in Settings.")
        }
    }

    private func ensureLoaded() async throws(StorageError) {
        guard !hasLoadedFromDisk else { return }
        _ = try await load()
    }

    private func persist() async throws(StorageError) {
        let envelope = PersistedLockSymbolsEnvelope(
            activeSymbol: activeSymbol,
            userSymbols: hasInventedNumbers ? userSymbols.map { $0.withContractNumber(realNumbers[$0.symbol]) } : userSymbols
        )
        try await diskStore.writeJSON(envelope, to: diskStore.lockSymbolsFileURL)
        await diskStore.note(.lockStocks, PersonData(lockStocks: envelope.userSymbols.map(\.lockStock)))
    }

    /// Takes over what another Mac or an undo brings (`PLAN.md` `A50`), and gives back what stands in the file then.
    public func take(_ stocks: [LockStock]) async throws(StorageError) -> PersonData {
        try await ensureLoaded()
        userSymbols = Self.sanitizeUserEntries(stocks.compactMap { try? LockSymbolEntry($0) })
        realNumbers.merge(Self.numbers(of: userSymbols)) { $1 }
        let known = Self.builtInSymbolSet.union(userSymbols.map(\.symbol))
        if !known.contains(activeSymbol) { activeSymbol = Self.fallbackSymbol }
        if let selectedSettingsSymbol, !userSymbols.contains(where: { $0.symbol == selectedSettingsSymbol }) { self.selectedSettingsSymbol = nil }
        let taken = PersonData(lockStocks: userSymbols.map(\.lockStock))
        try await persist()
        return taken
    }

    private static func numbers(of stocks: [LockSymbolEntry]) -> [String: Int] {
        Dictionary(stocks.compactMap { stock in stock.conId.map { (stock.symbol, $0) } }) { first, _ in first }
    }

    private func makeSnapshot() -> LockSymbolListSnapshot {
        LockSymbolListSnapshot(
            builtInSymbols: Self.builtInSymbols,
            userSymbols: userSymbols,
            activeSymbol: activeSymbol,
            selectedSettingsSymbol: selectedSettingsSymbol,
            isGatewayConnected: isGatewayConnected,
            isEditingLocked: isEditingLocked
        )
    }

    private func updateSelectionAfterRemoval(at removedIndex: Int, removedSymbol: String) {
        guard selectedSettingsSymbol == removedSymbol else { return }
        if removedIndex < userSymbols.count {
            selectedSettingsSymbol = userSymbols[removedIndex].symbol
        } else if removedIndex > 0, !userSymbols.isEmpty {
            selectedSettingsSymbol = userSymbols[removedIndex - 1].symbol
        } else {
            selectedSettingsSymbol = nil
        }
    }

    private func dropAddedSymbolForUndo(_ symbol: String) async throws(StorageError) {
        try await ensureLoaded()
        try assertUnlockedForSettingsEdit()
        guard let idx = userSymbols.firstIndex(where: { $0.symbol == symbol }) else { return }
        userSymbols.remove(at: idx)
        if selectedSettingsSymbol == symbol {
            selectedSettingsSymbol = nil
        }
        if activeSymbol == symbol {
            activeSymbol = Self.fallbackSymbol
        }
        try await persist()
    }

    private func reappendSymbolForRedo(_ entry: LockSymbolEntry) async throws(StorageError) {
        try await ensureLoaded()
        try assertUnlockedForSettingsEdit()
        guard !Self.builtInSymbolSet.contains(entry.symbol),
              !userSymbols.contains(where: { $0.symbol == entry.symbol }),
              userSymbols.count < Self.maxUserSymbols else {
            return
        }
        userSymbols.append(entry)
        selectedSettingsSymbol = entry.symbol
        try await persist()
    }

    private func putBackRemovedSymbolForUndo(_ entry: LockSymbolEntry, at originalIndex: Int) async throws(StorageError) {
        try await ensureLoaded()
        try assertUnlockedForSettingsEdit()
        guard !Self.builtInSymbolSet.contains(entry.symbol),
              !userSymbols.contains(where: { $0.symbol == entry.symbol }),
              userSymbols.count < Self.maxUserSymbols else {
            return
        }
        let targetIndex = max(0, min(originalIndex, userSymbols.count))
        userSymbols.insert(entry, at: targetIndex)
        selectedSettingsSymbol = entry.symbol
        try await persist()
    }

    private func removeSymbolDirectForRedo(_ symbol: String) async throws(StorageError) {
        try await ensureLoaded()
        try assertUnlockedForSettingsEdit()
        guard let idx = userSymbols.firstIndex(where: { $0.symbol == symbol }) else { return }
        userSymbols.remove(at: idx)
        updateSelectionAfterRemoval(at: idx, removedSymbol: symbol)
        if activeSymbol == symbol {
            activeSymbol = Self.fallbackSymbol
        }
        try await persist()
    }

    /// More than `maxUserSymbols` can come from joining two Macs: all of them stay, only none can be added until there are fewer. One
    /// that was cut off here would count as deleted, on the other Mac too.
    private static func sanitizeUserEntries(_ rawEntries: [LockSymbolEntry]) -> [LockSymbolEntry] {
        var seen = builtInSymbolSet
        var output: [LockSymbolEntry] = []
        for candidate in rawEntries {
            guard candidate.kind == .stock || candidate.kind == .etf else { continue }
            guard seen.insert(candidate.symbol).inserted else { continue }
            if let clean = try? LockSymbolEntry(
                symbol: candidate.symbol,
                name: candidate.name,
                primaryExchange: candidate.primaryExchange,
                kind: candidate.kind,
                conId: candidate.conId,
                isBuiltIn: false
            ) {
                output.append(clean)
            }
        }
        return output
    }

    private static func normalizeCompanyWords(_ name: String) -> String {
        var buffer = ""
        buffer.reserveCapacity(name.count)
        for ch in name.uppercased() {
            if ch == "." || ch == "," || ch == "&" || ch == "/" || ch == "-" || ch.isWhitespace {
                buffer.append(" ")
            } else {
                buffer.append(ch)
            }
        }
        return buffer
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private static func makeStaticEntry(
        _ symbol: String,
        _ name: String,
        _ primaryExchange: String,
        _ kind: AssetKind,
        isBuiltIn: Bool
    ) -> LockSymbolEntry {
        // Known valid compile-time US stocks/ETFs.
        do {
            return try LockSymbolEntry(
                symbol: symbol,
                name: name,
                primaryExchange: primaryExchange,
                kind: kind,
                conId: nil,
                isBuiltIn: isBuiltIn
            )
        } catch {
            preconditionFailure("Invalid static LockSymbolEntry '\(symbol)': \(error)")
        }
    }
}

private extension LockSymbolEntry {
    func withContractNumber(_ number: Int?) -> LockSymbolEntry {
        guard number != conId else { return self }
        let entry = try? LockSymbolEntry(
            symbol: symbol, name: name, primaryExchange: primaryExchange, kind: kind, conId: number, isBuiltIn: isBuiltIn
        )
        return entry ?? self
    }
}
