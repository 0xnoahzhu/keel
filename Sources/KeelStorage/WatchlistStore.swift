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

    /// Column header replacing `Chg` for scanners that display their own figure (`ANSWERS.md`, `watchlist.js` `FIG`).
    /// Top % gainers and losers keep `Chg` (`nil`).
    public var customFigureHeader: String? {
        switch self {
        case .topPercentGainers, .topPercentLosers:
            return nil
        case .mostActive:
            return "Vol"
        case .hotByVolume:
            return "\u{00D7} Vol"
        case .gapUpAtOpen:
            return "Open %"
        case .highestOptionIV:
            return "IV"
        }
    }

    /// Human-readable sort field name used in tooltips and `"Sorted by <field>."` notes (`watchlist.js` `FIG`).
    public var customFigureSortName: String? {
        switch self {
        case .topPercentGainers, .topPercentLosers:
            return nil
        case .mostActive:
            return "Volume"
        case .hotByVolume:
            return "Times Usual Volume"
        case .gapUpAtOpen:
            return "Change at the Open"
        case .highestOptionIV:
            return "Implied Volatility"
        }
    }

    public var usesScannerFigureColumn: Bool {
        customFigureHeader != nil
    }

    /// Formats a scanner row's `metricValue` for the scanner figure column (`watchlist.js` `FIG`).
    public func formatScannerFigure(_ metricValue: Double) -> String? {
        guard metricValue.isFinite else { return nil }
        switch self {
        case .topPercentGainers, .topPercentLosers:
            return nil
        case .mostActive:
            return KeelFormat.compact(metricValue)
        case .hotByVolume:
            return "\(KeelFormat.decimal(metricValue, decimals: 1))\u{00D7}"
        case .gapUpAtOpen:
            return KeelFormat.percent(metricValue, decimals: 2)
        case .highestOptionIV:
            return "\(Int((metricValue * 100.0).rounded()))%"
        }
    }

    public static func preset(forScannerCode code: String?) -> WatchlistScannerPreset? {
        guard let code else { return nil }
        return WatchlistScannerPreset(rawValue: code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
    }

    public static func displayName(forScannerCode code: String) -> String {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let preset = WatchlistScannerPreset(rawValue: trimmed) {
            return preset.displayName
        }
        return trimmed
    }
}

/// Shared Watchlist / Charts set record persisted in `data/watchlists.json` (`FEATURE-SPEC.md` §3, §5, §8; `ANSWERS.md`).
///
/// Trade Watchlist lists and Charts multi-chart sets read and mutate the exact same list collection:
/// - Automatic lists (`All`, `Held`, `With alerts`) cannot be renamed or deleted (only shown/hidden), and keep
///   any user-arranged symbol order (`customSymbolOrder`) beside their dynamically resolved members so new members join at the end.
/// - Neither automatic lists nor IB scanner lists accept manual symbol additions or removals, and scanner lists keep IB's ranks.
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
    /// Optional user-defined symbol order preserved on automatic lists (`core.js` `l.order`, `ANSWERS.md`).
    public let customSymbolOrder: [String]?

    public init(
        id: String,
        name: String,
        symbols: [String],
        isAutomatic: Bool = false,
        isHidden: Bool = false,
        scannerCode: String? = nil,
        customSymbolOrder: [String]? = nil
    ) {
        let validSymbols = Self.normalizeUniqueSymbols(symbols)
        let base = Watchlist(
            id: id,
            name: String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxListNameLength)),
            symbols: validSymbols,
            isAutomatic: isAutomatic,
            isHidden: isHidden
        )
        let cleanedScanner = scannerCode?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let resolvedScanner = (base.isAutomatic || cleanedScanner?.isEmpty != false) ? nil : cleanedScanner
        let normalizedOrder: [String]?
        if base.isAutomatic, let customSymbolOrder {
            let cleanOrder = Self.normalizeUniqueSymbols(customSymbolOrder)
            normalizedOrder = cleanOrder.isEmpty ? nil : cleanOrder
        } else {
            normalizedOrder = nil
        }

        self.id = base.id
        self.name = base.name
        self.symbols = base.symbols
        self.isAutomatic = base.isAutomatic
        self.isHidden = base.isHidden
        self.scannerCode = resolvedScanner
        self.customSymbolOrder = normalizedOrder
    }

    public init(_ watchlist: Watchlist, scannerCode: String? = nil, customSymbolOrder: [String]? = nil) {
        self.init(
            id: watchlist.id,
            name: watchlist.name,
            symbols: watchlist.symbols,
            isAutomatic: watchlist.isAutomatic,
            isHidden: watchlist.isHidden,
            scannerCode: scannerCode,
            customSymbolOrder: customSymbolOrder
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
            scannerCode: try container.decodeIfPresent(String.self, forKey: .scannerCode),
            customSymbolOrder: try container.decodeIfPresent([String].self, forKey: .customSymbolOrder)
        )
    }

    public var isScanner: Bool { scannerCode != nil }
    public var scannerPreset: WatchlistScannerPreset? { WatchlistScannerPreset.preset(forScannerCode: scannerCode) }
    public var canRename: Bool { !isAutomatic }
    public var canDelete: Bool { !isAutomatic }
    public var canEditSymbols: Bool { !isAutomatic && !isScanner }
    /// User lists and automatic lists can both be put in order by dragging or `⌥↑`/`⌥↓`; scanner lists keep IB's ranks (`ANSWERS.md`).
    public var canReorderSymbols: Bool { !isScanner }

    /// Display label used in `Manage Lists` (`"<Name> (IB scanner)"` for scanner-backed lists, `watchlist.js` line 198).
    public var manageListsTitle: String {
        isScanner ? "\(name) (IB scanner)" : name
    }

    /// Exact reason from `watchlist.js` `fillWhy` explaining why `+` and `Remove from List` are dimmed on fixed lists.
    public var fillReason: String? {
        if isScanner {
            return "IB\u{2019}s scanner fills \(name)."
        }
        guard isAutomatic else { return nil }
        switch id {
        case Self.automaticAllId:
            return "All holds every symbol of your lists. Choose a list to add to."
        case Self.automaticHeldId:
            return "Held is filled from your positions."
        case Self.automaticWithAlertsId:
            return "With alerts is filled from your alerts."
        default:
            return "\(name) is automatic: Keel fills it."
        }
    }

    /// Reason shown when manual symbol addition or removal is disabled (`watchlist.js` `fillWhy`).
    public var symbolEditDisabledReason: String? {
        fillReason
    }

    /// Verbatim warning note posted to `.lists` when pressing `Delete` on a symbol in a fixed list (`watchlist.js` line 231).
    public var symbolDeleteNoteWarning: String? {
        guard let reason = fillReason else { return nil }
        return "\(reason) Its symbols cannot be removed."
    }

    /// Verbatim warning note posted to `.lists` when dragging a symbol in a scanner list (`watchlist.js` line 46, `ANSWERS.md`).
    public var scannerRankDragRefusalNote: String? {
        guard isScanner else { return nil }
        return "IB\u{2019}s scanner ranks \(name): its order cannot be changed."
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

    internal static func normalizeUniqueSymbols(_ rawSymbols: [String]) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for raw in rawSymbols {
            if let norm = try? Contract.normalizeUSSymbol(raw), seen.insert(norm).inserted {
                result.append(norm)
            }
        }
        return result
    }

    internal static func applySavedOrder(_ members: [String], savedOrder: [String]?) -> [String] {
        guard let savedOrder, !savedOrder.isEmpty else { return members }
        let memberSet = Set(members)
        var ordered: [String] = []
        var placed = Set<String>()
        for sym in savedOrder where memberSet.contains(sym) && placed.insert(sym).inserted {
            ordered.append(sym)
        }
        for sym in members where placed.insert(sym).inserted {
            ordered.append(sym)
        }
        return ordered
    }

    /// The lists of a first start: the automatic ones, which fill themselves, and one empty list of the user called `Mine`.
    public static let firstStart: [WatchlistSet] = [
        WatchlistSet(id: automaticAllId, name: "All", symbols: [], isAutomatic: true),
        WatchlistSet(id: automaticHeldId, name: "Held", symbols: [], isAutomatic: true),
        WatchlistSet(id: "mine", name: "Mine", symbols: []),
        WatchlistSet(id: automaticWithAlertsId, name: "With alerts", symbols: [], isAutomatic: true)
    ]

    /// The lists of a first start with other content than an empty list (`FirstStartContent.lists`).
    public static func firstStart(with lists: [Watchlist]) -> [WatchlistSet] {
        guard !lists.isEmpty else { return firstStart }
        let given = lists.map { WatchlistSet($0) }
        return given + firstStart.filter { automatic in automatic.isAutomatic && !given.contains { $0.id == automatic.id } }
    }
}

/// Watchlist column identifiers and measured min/max/default widths (`ANSWERS.md`, `watchlist.js` `COLS`).
///
/// Widths: `Last` 60 (48 to 132), `Chg` 50 (44 to 120), `Chg %` 54 (48 to 120); `Symbol` takes what is left, at least 72.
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
        case .last: return 54
        case .change: return 48
        case .changePercent: return 54
        }
    }

    public var maxWidth: Int {
        switch self {
        case .symbol: return 180
        case .last: return 154
        case .change: return 140
        case .changePercent: return 140
        }
    }

    public var defaultWidth: Int {
        switch self {
        case .symbol: return 72
        case .last: return 66
        case .change: return 54
        case .changePercent: return 60
        }
    }

    public func clampWidth(_ rawWidth: Int) -> Int {
        min(maxWidth, max(minWidth, rawWidth))
    }
}

/// Effective visible columns and computed widths for a given sidebar/pane width (`ANSWERS.md`, `watchlist.js` `layoutCols`).
public struct WatchlistResolvedColumnLayout: Sendable, Hashable, Codable {
    public let containerWidth: Int
    public let visibleColumns: [WatchlistColumnId]
    public let omittedColumn: WatchlistColumnId?
    public let symbolWidth: Int
    public let widthsByColumn: [WatchlistColumnId: Int]
    public let availableResizeRoom: Int

    public init(
        containerWidth: Int,
        visibleColumns: [WatchlistColumnId],
        omittedColumn: WatchlistColumnId?,
        symbolWidth: Int,
        widthsByColumn: [WatchlistColumnId: Int],
        availableResizeRoom: Int
    ) {
        self.containerWidth = containerWidth
        self.visibleColumns = visibleColumns
        self.omittedColumn = omittedColumn
        self.symbolWidth = symbolWidth
        self.widthsByColumn = widthsByColumn
        self.availableResizeRoom = availableResizeRoom
    }

    /// The same columns, wide enough for what they hold at the moment: a price can always be read whole (A31).
    ///
    /// The room comes from `Symbol` down to its smallest width, then from columns with more than they need, then from what
    /// `Symbol` itself has left. A width that the user has set (`fixed`) stays.
    public func fitting(_ needed: [WatchlistColumnId: Int], fixed: Set<WatchlistColumnId>) -> WatchlistResolvedColumnLayout {
        let free = visibleColumns.filter { $0 != .symbol && !fixed.contains($0) }
        var widths = widthsByColumn
        for column in free {
            widths[column] = min(column.maxWidth, max(widths[column] ?? column.defaultWidth, needed[column] ?? 0))
        }
        guard widths != widthsByColumn else { return self }
        let room = containerWidth - WatchlistColumnLayout.horizontalPadding
        func others() -> Int { visibleColumns.reduce(0) { $1 == .symbol ? $0 : $0 + (widths[$1] ?? 0) } }
        for column in free.reversed() {
            let missing = WatchlistColumnId.symbol.minWidth + others() - room
            guard missing > 0, let width = widths[column], let need = needed[column], need < width else { continue }
            widths[column] = max(need, width - missing)
        }
        let smallestSymbol = min(WatchlistColumnId.symbol.minWidth, needed[.symbol] ?? .max)
        let symbol = max(smallestSymbol, room - others())
        widths[.symbol] = symbol
        return WatchlistResolvedColumnLayout(
            containerWidth: containerWidth,
            visibleColumns: visibleColumns,
            omittedColumn: omittedColumn,
            symbolWidth: symbol,
            widthsByColumn: widths,
            availableResizeRoom: max(0, symbol - WatchlistColumnId.symbol.minWidth)
        )
    }

    /// The same columns in a list that has only `room` for them, because a scroll bar takes a part of its width: the air in the columns of
    /// figures goes to `Symbol` until it has what it needs. A width that the user has set (`fixed`) stays.
    public func giving(
        symbol least: Int, within room: Int, needed: [WatchlistColumnId: Int], fixed: Set<WatchlistColumnId>
    ) -> WatchlistResolvedColumnLayout {
        var widths = widthsByColumn
        func left() -> Int { room - visibleColumns.reduce(0) { $1 == .symbol ? $0 : $0 + (widths[$1] ?? 0) } }
        let giving = visibleColumns.filter { $0 != .symbol && !fixed.contains($0) }
        // A point from each in turn, so that no column is tight while its neighbor has air.
        while left() < least {
            let before = left()
            for column in giving where left() < least {
                guard let width = widths[column], let need = needed[column], width > need else { continue }
                widths[column] = width - 1
            }
            if left() == before { break }
        }
        guard widths != widthsByColumn else { return self }
        widths[.symbol] = max(least, left())
        return WatchlistResolvedColumnLayout(
            containerWidth: containerWidth,
            visibleColumns: visibleColumns,
            omittedColumn: omittedColumn,
            symbolWidth: widths[.symbol] ?? symbolWidth,
            widthsByColumn: widths,
            availableResizeRoom: availableResizeRoom
        )
    }
}

/// Persisted Watchlist table column order and custom widths (`Symbol` pinned first).
public struct WatchlistColumnLayout: Sendable, Hashable, Codable {
    public static let formerDefaultSidebarWidth = 264
    public static let defaultSidebarWidth = 296
    public static let minSidebarWidth = 244
    public static let maxSidebarWidth = 380
    public static let narrowOmitThreshold = 276
    public static let horizontalPadding = 24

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
        for (col, width) in customWidths where col != .symbol {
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
                if let col = WatchlistColumnId(rawValue: rawKey), col != .symbol {
                    decodedWidths[col] = value
                }
            }
        } else if let enumKeyed = try? container.decodeIfPresent([WatchlistColumnId: Int].self, forKey: .customWidths) {
            for (col, value) in enumKeyed where col != .symbol {
                decodedWidths[col] = value
            }
        }
        self.init(columns: decodedCols, customWidths: decodedWidths)
    }

    public var isDefault: Bool {
        columns == WatchlistColumnId.defaultOrder && customWidths.isEmpty
    }

    public static func clampSidebarWidth(_ rawWidth: Int) -> Int {
        min(maxSidebarWidth, max(minSidebarWidth, rawWidth))
    }

    /// Migrates the former standard sidebar width (`264`) in a saved layout to the current standard (`296`),
    /// leaving any width the user dragged intact within bounds (`A150`).
    public static func migratedSidebarWidth(_ rawWidth: Int) -> Int {
        let adjusted = (rawWidth == formerDefaultSidebarWidth) ? defaultSidebarWidth : rawWidth
        return clampSidebarWidth(adjusted)
    }

    public func width(for column: WatchlistColumnId) -> Int {
        if column != .symbol, let custom = customWidths[column] {
            return column.clampWidth(custom)
        }
        return column.defaultWidth
    }

    /// Resolves visible columns and dynamic `Symbol` width for `containerWidth` (`ANSWERS.md`, `watchlist.js` `layoutCols`):
    /// - Below `276 pt` (`narrowOmitThreshold`), `Chg` is left out unless `Chg` or `scannerFigure` actively sorts the list, in which case `Chg %` is left out instead so the sorting column header always shows.
    public func resolved(
        forContainerWidth rawContainerWidth: Int = WatchlistColumnLayout.defaultSidebarWidth,
        activeSortField: WatchlistSortField = .myOrder
    ) -> WatchlistResolvedColumnLayout {
        let clampedContainer = Self.clampSidebarWidth(rawContainerWidth)
        let omitted: WatchlistColumnId?
        if clampedContainer < Self.narrowOmitThreshold {
            if activeSortField == .change || activeSortField == .scannerFigure {
                omitted = .changePercent
            } else {
                omitted = .change
            }
        } else {
            omitted = nil
        }

        let visible = columns.filter { $0 != omitted }
        let trailingSum = visible.dropFirst().reduce(0) { $0 + width(for: $1) }
        let symWidth = max(
            WatchlistColumnId.symbol.minWidth,
            clampedContainer - Self.horizontalPadding - trailingSum
        )
        var widthsMap: [WatchlistColumnId: Int] = [.symbol: symWidth]
        for col in visible where col != .symbol {
            widthsMap[col] = width(for: col)
        }
        return WatchlistResolvedColumnLayout(
            containerWidth: clampedContainer,
            visibleColumns: visible,
            omittedColumn: omitted,
            symbolWidth: symWidth,
            widthsByColumn: widthsMap,
            availableResizeRoom: max(0, symWidth - WatchlistColumnId.symbol.minWidth)
        )
    }

    public func movingColumn(_ column: WatchlistColumnId, to destinationIndex: Int) -> WatchlistColumnLayout {
        guard column != .symbol else { return self }
        var remaining = columns.filter { $0 != column }
        let clampedIndex = min(remaining.count, max(1, destinationIndex))
        remaining.insert(column, at: clampedIndex)
        return WatchlistColumnLayout(columns: remaining, customWidths: customWidths)
    }

    public func settingWidth(_ rawWidth: Int, for column: WatchlistColumnId) -> WatchlistColumnLayout {
        guard column != .symbol else { return self }
        var nextWidths = customWidths
        nextWidths[column] = column.clampWidth(rawWidth)
        return WatchlistColumnLayout(columns: columns, customWidths: nextWidths)
    }

    public func resettingWidth(for column: WatchlistColumnId) -> WatchlistColumnLayout {
        var nextWidths = customWidths
        nextWidths.removeValue(forKey: column)
        return WatchlistColumnLayout(columns: columns, customWidths: nextWidths)
    }

    public func resettingAll() -> WatchlistColumnLayout {
        WatchlistColumnLayout()
    }
}

/// Per-list sort field (`My Order` / `IB's Rank`, `Symbol`, `Last`, `Change`, `Change %`, or `scannerFigure`, `ANSWERS.md`, `watchlist.js`).
public enum WatchlistSortField: String, Sendable, Hashable, Codable, CaseIterable {
    case myOrder = "my"
    case symbol = "sym"
    case last = "last"
    case change = "chg"
    case changePercent = "pct"
    case scannerFigure = "fig"

    /// True when the field sorts on a live ticking number (`LIVE = /^(last|chg|pct|fig)$/` in `watchlist.js`).
    public var isLiveNumeric: Bool {
        switch self {
        case .last, .change, .changePercent, .scannerFigure:
            return true
        case .myOrder, .symbol:
            return false
        }
    }

    /// Numbers sort from the largest first (`ascending == false`) on the first click; `Symbol` sorts from `A` (`ascending == true`) (`ANSWERS.md`).
    public var firstClickAscending: Bool {
        switch self {
        case .symbol, .myOrder:
            return true
        case .last, .change, .changePercent, .scannerFigure:
            return false
        }
    }

    /// Human-readable field name used in sort tooltips and `"Sorted by <field>."` notes (`watchlist.js` `SORTS` & `sortsOf`).
    public func displayName(
        scannerPreset: WatchlistScannerPreset? = nil,
        isScannerList: Bool = false
    ) -> String {
        switch self {
        case .myOrder:
            return (isScannerList || scannerPreset != nil) ? "IB\u{2019}s Rank" : "My Order"
        case .symbol:
            return "Symbol"
        case .last:
            return "Last"
        case .change:
            return "Change"
        case .changePercent:
            return "Change %"
        case .scannerFigure:
            return scannerPreset?.customFigureSortName ?? "Change"
        }
    }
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

    public var isSorted: Bool {
        field != .myOrder
    }

    /// Three-click header cycle (`ANSWERS.md`, `watchlist.js` `nextSort`):
    /// - 1st click: numbers from largest first (`ascending: false`), `Symbol` from `A` (`ascending: true`)
    /// - 2nd click: turns the order round
    /// - 3rd click: returns to `myOrder` (`IB's Rank` on scanner lists)
    public func next(toggling clickedField: WatchlistSortField) -> WatchlistSortState {
        guard clickedField != .myOrder else {
            return WatchlistSortState(field: .myOrder, ascending: true)
        }
        let firstAscending = clickedField.firstClickAscending
        if field != clickedField {
            return WatchlistSortState(field: clickedField, ascending: firstAscending)
        }
        if ascending == firstAscending {
            return WatchlistSortState(field: clickedField, ascending: !firstAscending)
        }
        return WatchlistSortState(field: .myOrder, ascending: true)
    }
}

/// Complete persisted Watchlist / Charts workspace snapshot stored in `data/watchlists.json`.
///
/// One list is shown at a time (`ANSWERS.md`); any legacy `collapsedListIds` field in an older `watchlists.json`
/// is ignored cleanly during decoding so older workspaces load without migration failure.
public struct WatchlistWorkspaceSnapshot: Sendable, Hashable, Codable {
    public var schemaVersion: Int
    public var lists: [WatchlistSet]
    public var selectedListId: String
    public var sortByListId: [String: WatchlistSortState]
    public var columnLayout: WatchlistColumnLayout
    public var nextListSequence: Int

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case lists
        case selectedListId
        case sortByListId
        case columnLayout
        case nextListSequence
    }

    public init(
        schemaVersion: Int = 2,
        lists: [WatchlistSet] = WatchlistSet.firstStart,
        selectedListId: String = WatchlistSet.defaultSelectedId,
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
            uniqueLists = WatchlistSet.firstStart
        }
        self.schemaVersion = max(1, schemaVersion)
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
        let validIds = Set(uniqueLists.map(\.id))
        self.sortByListId = sortByListId.filter { validIds.contains($0.key) }
        self.columnLayout = columnLayout
        self.nextListSequence = max(1, nextListSequence)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            schemaVersion: try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1,
            lists: try container.decodeIfPresent([WatchlistSet].self, forKey: .lists) ?? WatchlistSet.firstStart,
            selectedListId: try container.decodeIfPresent(String.self, forKey: .selectedListId) ?? WatchlistSet.defaultSelectedId,
            sortByListId: try container.decodeIfPresent([String: WatchlistSortState].self, forKey: .sortByListId) ?? [:],
            columnLayout: try container.decodeIfPresent(WatchlistColumnLayout.self, forKey: .columnLayout) ?? WatchlistColumnLayout(),
            nextListSequence: try container.decodeIfPresent(Int.self, forKey: .nextListSequence) ?? 1
        )
    }

    public var visibleLists: [WatchlistSet] {
        lists.filter { !$0.isHidden }
    }

    public var selectedList: WatchlistSet? {
        visibleLists.first(where: { $0.id == selectedListId })
            ?? lists.first(where: { $0.id == selectedListId })
            ?? visibleLists.first
            ?? lists.first
    }

    public func sortState(forListId listId: String) -> WatchlistSortState {
        sortByListId[listId] ?? WatchlistSortState()
    }

    /// Counts how many symbols of `listId` exist in no other user-owned list (`watchlist.js` `askDelete`).
    public func exclusiveUserSymbolCount(ifDeletingListId listId: String) -> Int {
        guard let target = lists.first(where: { $0.id == listId }), !target.isScanner else {
            return 0
        }
        var otherUserSymbols = Set<String>()
        for other in lists where !other.isAutomatic && !other.isScanner && other.id != listId {
            otherUserSymbols.formUnion(other.symbols)
        }
        return target.symbols.filter { !otherUserSymbols.contains($0) }.count
    }

    /// Builds the verbatim delete-confirmation title and body (`nil` when empty so empty lists delete immediately, `watchlist.js` `askDelete`).
    public func deleteConfirmationPrompt(forListId listId: String) -> (title: String, message: String)? {
        guard let target = lists.first(where: { $0.id == listId }),
              target.canDelete,
              !target.symbols.isEmpty else {
            return nil
        }
        let n = target.symbols.count
        let k = exclusiveUserSymbolCount(ifDeletingListId: listId)
        let leadSentence: String
        if target.isScanner {
            leadSentence = "IB\u{2019}s scanner fills it, so you can make it again at any time."
        } else if k == 0 {
            leadSentence = (n == 1)
                ? "Its symbol stays in your other lists."
                : "Its \(n) symbols stay in your other lists."
        } else if k == n {
            leadSentence = (n == 1)
                ? "Its symbol is in no other list."
                : "Its \(n) symbols are in no other list."
        } else {
            leadSentence = "\(k) of its \(n) symbols \(k == 1 ? "is" : "are") in no other list."
        }
        return (
            title: "Delete the list \(target.name)?",
            message: "\(leadSentence) The Charts set of the same name goes too."
        )
    }

    /// Resolves automatic lists (`All`, `Held`, `With alerts`) dynamically against live held positions and active alerts (`core.js` `KA.lists`, `ANSWERS.md`).
    ///
    /// - `All` holds every symbol of the user's own lists, then what is held.
    /// - Automatic lists apply any saved `customSymbolOrder`, with newly added members joining at the end.
    public func resolvedLists(
        heldSymbols: [String]? = nil,
        activeAlertSymbols: [String]? = nil
    ) -> [WatchlistSet] {
        let normalizedHeld = heldSymbols.map(WatchlistSet.normalizeUniqueSymbols)
        let normalizedAlerts = activeAlertSymbols.map(WatchlistSet.normalizeUniqueSymbols)
        let fallbackHeld = normalizedHeld
            ?? lists.first(where: { $0.id == WatchlistSet.automaticHeldId && $0.isAutomatic })?.symbols
            ?? []

        var allMembers: [String] = []
        var seenAll = Set<String>()
        for list in lists where !list.isAutomatic && !list.isScanner {
            for sym in list.symbols where seenAll.insert(sym).inserted {
                allMembers.append(sym)
            }
        }
        for sym in fallbackHeld where seenAll.insert(sym).inserted {
            allMembers.append(sym)
        }

        return lists.map { list in
            switch list.id {
            case WatchlistSet.automaticAllId where list.isAutomatic:
                let ordered = WatchlistSet.applySavedOrder(allMembers, savedOrder: list.customSymbolOrder)
                return WatchlistSet(
                    id: list.id,
                    name: list.name,
                    symbols: ordered,
                    isAutomatic: true,
                    isHidden: list.isHidden,
                    customSymbolOrder: list.customSymbolOrder
                )
            case WatchlistSet.automaticHeldId where list.isAutomatic:
                let members = normalizedHeld ?? list.symbols
                let ordered = WatchlistSet.applySavedOrder(members, savedOrder: list.customSymbolOrder)
                return WatchlistSet(
                    id: list.id,
                    name: list.name,
                    symbols: ordered,
                    isAutomatic: true,
                    isHidden: list.isHidden,
                    customSymbolOrder: list.customSymbolOrder
                )
            case WatchlistSet.automaticWithAlertsId where list.isAutomatic:
                let members = normalizedAlerts ?? list.symbols
                let ordered = WatchlistSet.applySavedOrder(members, savedOrder: list.customSymbolOrder)
                return WatchlistSet(
                    id: list.id,
                    name: list.name,
                    symbols: ordered,
                    isAutomatic: true,
                    isHidden: list.isHidden,
                    customSymbolOrder: list.customSymbolOrder
                )
            default:
                if list.isAutomatic {
                    let ordered = WatchlistSet.applySavedOrder(list.symbols, savedOrder: list.customSymbolOrder)
                    return WatchlistSet(
                        id: list.id,
                        name: list.name,
                        symbols: ordered,
                        isAutomatic: true,
                        isHidden: list.isHidden,
                        customSymbolOrder: list.customSymbolOrder
                    )
                }
                return list
            }
        }
    }
}

/// Persistent store managing shared Trade Watchlist lists, Charts multi-chart sets, and IB scanner lists (`data/watchlists.json`).
public actor WatchlistStore {
    private let diskStore: DiskStore
    private let undoStack: UndoStack?
    /// The lists shown while nothing has been saved yet.
    public nonisolated let firstLists: [WatchlistSet]
    private var state: WatchlistWorkspaceSnapshot
    private var hasLoadedFromDisk: Bool = false

    public init(
        diskStore: DiskStore,
        undoStack: UndoStack? = nil,
        firstLists: [WatchlistSet] = WatchlistSet.firstStart
    ) {
        self.diskStore = diskStore
        self.undoStack = undoStack
        self.firstLists = firstLists
        self.state = WatchlistWorkspaceSnapshot(lists: firstLists)
    }

    /// Loads `data/watchlists.json` if present (including older pre-T16 snapshots) or begins with the lists of a first start.
    @discardableResult
    public func load() async throws(StorageError) -> WatchlistWorkspaceSnapshot {
        let first = WatchlistWorkspaceSnapshot(lists: firstLists)
        if let loaded = try await diskStore.readKept(
            WatchlistWorkspaceSnapshot.self, at: diskStore.watchlistsFileURL, defaults: first, newestVersion: first.schemaVersion
        ) {
            state = loaded
        } else {
            state = first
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

        // Random, so that two Macs never give one id to two lists (`PLAN.md` `A50`).
        let listId = Self.randomListId()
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

    /// Moves a list relative to its current position in `Manage Lists` (`-1` up, `+1` down, `⌥↑`/`⌥↓`).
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

    /// Reorders a list to `destinationIndex` in `Manage Lists`, updating both Watchlist and Charts as one undo step.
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
        var nextIds = state.lists.map(\.id)
        let moved = nextIds.remove(at: fromIndex)
        nextIds.insert(moved, at: clampedDestination)
        return try await arrangeLists(nextIds)
    }

    /// Moves one of the currently shown lists (`shownIds`, e.g. visible lists in the popover or fitting tabs on `Charts`)
    /// from `fromShownIndex` to `toShownIndex` while keeping hidden/unshown lists in their places (`chrome.js` `KA.moveList`, `ANSWERS.md`).
    @discardableResult
    public func moveVisibleList(
        shownIds: [String],
        from fromShownIndex: Int,
        to toShownIndex: Int
    ) async throws(StorageError) -> Bool {
        try await ensureLoaded()
        guard shownIds.indices.contains(fromShownIndex), shownIds.count >= 2 else {
            return false
        }
        let clampedTo = min(shownIds.count - 1, max(0, toShownIndex))
        guard clampedTo != fromShownIndex else {
            return false
        }

        var movedShown = shownIds
        let movedId = movedShown.remove(at: fromShownIndex)
        movedShown.insert(movedId, at: clampedTo)

        var allIds = state.lists.map(\.id).filter { $0 != movedId }
        let insertionIndex: Int
        if clampedTo > 0 {
            let predecessorId = movedShown[clampedTo - 1]
            insertionIndex = (allIds.firstIndex(of: predecessorId) ?? (allIds.count - 1)) + 1
        } else {
            let successorId = movedShown[1]
            insertionIndex = allIds.firstIndex(of: successorId) ?? 0
        }
        allIds.insert(movedId, at: min(allIds.count, max(0, insertionIndex)))
        return try await arrangeLists(allIds)
    }

    /// Applies an explicit full list ordering (`core.js` `listArrange`) as one `"Move List"` undo step.
    @discardableResult
    public func arrangeLists(_ orderedIds: [String]) async throws(StorageError) -> Bool {
        try await ensureLoaded()
        let previousOrder = state.lists.map(\.id)
        guard orderedIds.count == previousOrder.count,
              Set(orderedIds) == Set(previousOrder),
              orderedIds != previousOrder else {
            return false
        }
        try await applyListOrder(orderedIds)
        let nextOrder = state.lists.map(\.id)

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

    /// Deletes a non-automatic list (and its shared Charts set), falling back selection to `"mine"` or the first remaining visible list (`core.js` `listDelete`).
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
                    previousSort: previousSort
                )
            },
            redo: { [weak self] in
                try await self?.applyUndoRemoveCreatedList(id: id, restoreSelectedId: nil)
            }
        )
        return target
    }

    /// Shows or hides an automatic, scanner, or user list (`Manage Lists` switch / list menu `Hide List`).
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
            scannerCode: existing.scannerCode,
            customSymbolOrder: existing.customSymbolOrder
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

    /// Selects the active shared Watchlist (`watchlist.js` `show`: clears any active `.lists` note).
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

    /// Updates per-list sort order (`My Order` / `IB's Rank`, `Symbol`, `Last`, `Chg`, `Change %`, or `scannerFigure`).
    public func setSort(_ sort: WatchlistSortState, forListId id: String) async throws(StorageError) {
        try await ensureLoaded()
        if sort.field == .myOrder {
            state.sortByListId.removeValue(forKey: id)
        } else {
            state.sortByListId[id] = sort
        }
        try await persist()
    }

    // MARK: - Symbol Operations (Add, Remove, Move Between Lists, Reorder incl. Automatic Lists, Scanner Refresh)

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

    /// Removes a symbol from a user Watchlist / Charts set, posting the verbatim `.lists` warning note when called on an automatic or scanner list (`watchlist.js` line 231).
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

    /// Moves a symbol to `destinationListId` (removing from `sourceListId` when `sourceListId` is editable, matching `watchlist.js` `Move to List` / `Add to List`).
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
        let wasMove = (capturedSourceRemovalIndex != nil)
        let verbLabel = wasMove ? "Move \(symbol) to \(dest.name)" : "Add \(symbol) to \(dest.name)"
        let note = wasMove ? "Moved \(symbol) to \(dest.name)." : "Added \(symbol) to \(dest.name)."
        await undoStack?.record(
            label: verbLabel,
            area: .lists,
            noteText: note,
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

    /// Reorders a symbol within a user OR automatic Watchlist / Charts set (`ANSWERS.md`, `core.js` `symArrange`).
    ///
    /// - Rejects scanner lists (posting `"IB’s scanner ranks <list>: its order cannot be changed."`) and lists currently sorted by a column head (posting `"Sorted by <field>."`).
    /// - For automatic lists (`All`, `Held`, `With alerts`), saves the user's arrangement in `customSymbolOrder` beside the dynamic members so new members join at the end.
    @discardableResult
    public func reorderSymbol(
        _ rawSymbol: String,
        inListId listId: String,
        toIndex destinationIndex: Int,
        heldSymbols: [String]? = nil,
        activeAlertSymbols: [String]? = nil
    ) async throws(StorageError) -> Bool {
        try await ensureLoaded()
        guard let listIndex = state.lists.firstIndex(where: { $0.id == listId }) else {
            return false
        }
        let target = state.lists[listIndex]
        if let scannerRefusal = target.scannerRankDragRefusalNote {
            await undoStack?.postNote(in: .lists, text: scannerRefusal, kind: .warning)
            return false
        }
        let currentSort = state.sortState(forListId: listId)
        if currentSort.isSorted {
            let fieldName = currentSort.field.displayName(
                scannerPreset: target.scannerPreset,
                isScannerList: target.isScanner
            )
            await undoStack?.postNote(in: .lists, text: "Sorted by \(fieldName).", kind: .info)
            return false
        }

        let symbol = (try? Contract.normalizeUSSymbol(rawSymbol))
            ?? rawSymbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        let currentMembers: [String]
        if target.isAutomatic {
            let resolved = state.resolvedLists(heldSymbols: heldSymbols, activeAlertSymbols: activeAlertSymbols)
            currentMembers = resolved.first(where: { $0.id == listId })?.symbols ?? target.symbols
        } else {
            currentMembers = target.symbols
        }

        guard let fromIndex = currentMembers.firstIndex(of: symbol), currentMembers.count >= 2 else {
            return false
        }
        let clamped = min(currentMembers.count - 1, max(0, destinationIndex))
        guard clamped != fromIndex else { return false }

        var working = currentMembers
        working.remove(at: fromIndex)
        working.insert(symbol, at: clamped)
        return try await arrangeSymbols(working, inListId: listId)
    }

    /// Applies an explicit symbol order to a user or automatic list (`core.js` `symArrange`) as one `"Move Symbol"` undo step.
    @discardableResult
    public func arrangeSymbols(
        _ orderedSymbols: [String],
        inListId listId: String
    ) async throws(StorageError) -> Bool {
        try await ensureLoaded()
        guard let listIndex = state.lists.firstIndex(where: { $0.id == listId }) else {
            return false
        }
        let target = state.lists[listIndex]
        if let scannerRefusal = target.scannerRankDragRefusalNote {
            await undoStack?.postNote(in: .lists, text: scannerRefusal, kind: .warning)
            return false
        }
        let normalized = WatchlistSet.normalizeUniqueSymbols(orderedSymbols)
        guard !normalized.isEmpty else { return false }

        if target.isAutomatic {
            let previousOrder = target.customSymbolOrder
            let currentEffective = WatchlistSet.applySavedOrder(target.symbols, savedOrder: previousOrder)
            if previousOrder == normalized || (previousOrder == nil && normalized == currentEffective) {
                return false
            }
            var mergedOrder = normalized
            if let previousOrder {
                for sym in previousOrder where !mergedOrder.contains(sym) {
                    mergedOrder.append(sym)
                }
            }
            let nextSavedOrder = mergedOrder
            state.lists[listIndex] = WatchlistSet(
                id: target.id,
                name: target.name,
                symbols: WatchlistSet.applySavedOrder(target.symbols, savedOrder: nextSavedOrder),
                isAutomatic: true,
                isHidden: target.isHidden,
                customSymbolOrder: nextSavedOrder
            )
            try await persist()

            await undoStack?.record(
                label: "Move Symbol",
                area: .lists,
                noteText: nil,
                undo: { [weak self] in
                    try await self?.applyAutomaticCustomOrderDirect(listId: listId, customOrder: previousOrder)
                },
                redo: { [weak self] in
                    try await self?.applyAutomaticCustomOrderDirect(listId: listId, customOrder: nextSavedOrder)
                }
            )
            return true
        } else {
            let oldSymbols = target.symbols
            guard normalized.count == oldSymbols.count,
                  Set(normalized) == Set(oldSymbols),
                  normalized != oldSymbols else {
                return false
            }
            state.lists[listIndex] = WatchlistSet(
                id: target.id,
                name: target.name,
                symbols: normalized,
                isAutomatic: false,
                isHidden: target.isHidden,
                scannerCode: nil
            )
            try await persist()

            await undoStack?.record(
                label: "Move Symbol",
                area: .lists,
                noteText: nil,
                undo: { [weak self] in
                    try await self?.applyReplaceSymbolsDirect(listId: listId, symbols: oldSymbols)
                },
                redo: { [weak self] in
                    try await self?.applyReplaceSymbolsDirect(listId: listId, symbols: normalized)
                }
            )
            return true
        }
    }

    /// Refreshes symbols on all scanner-backed lists matching `scannerCode` without pushing onto `UndoStack`.
    public func refreshScannerSymbols(
        scannerCode: String,
        symbols: [String]
    ) async throws(StorageError) {
        try await ensureLoaded()
        let cleanedCode = scannerCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let normalized = WatchlistSet.normalizeUniqueSymbols(symbols)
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

    // MARK: - Watchlist Column Layout (`Symbol` pinned first, bounded resize, Reset Columns, Undo)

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
            label: "Column Change",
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

    private static func randomListId() -> String { "l-" + UUID().uuidString.lowercased() }

    /// The lists of before `A50` are called `l1`, `l2` on every Mac. Gives them random ids, and says which list has which.
    public func giveListsRandomIds() async throws(StorageError) -> [String: String] {
        try await ensureLoaded()
        let numbered = state.lists.map(\.id).filter { $0.first == "l" && $0.count > 1 && $0.dropFirst().allSatisfy(\.isNumber) }
        guard !numbered.isEmpty else { return [:] }
        let ids = Dictionary(uniqueKeysWithValues: numbered.map { ($0, Self.randomListId()) })
        func renamed(_ id: String) -> String { ids[id] ?? id }
        state = WatchlistWorkspaceSnapshot(
            schemaVersion: state.schemaVersion,
            lists: state.lists.map { list in
                WatchlistSet(
                    id: renamed(list.id), name: list.name, symbols: list.symbols, isAutomatic: list.isAutomatic, isHidden: list.isHidden,
                    scannerCode: list.scannerCode, customSymbolOrder: list.customSymbolOrder
                )
            },
            selectedListId: renamed(state.selectedListId),
            sortByListId: Dictionary(uniqueKeysWithValues: state.sortByListId.map { (renamed($0.key), $0.value) }),
            columnLayout: state.columnLayout, nextListSequence: state.nextListSequence
        )
        try await persist()
        return ids
    }

    /// Takes over what another Mac or an undo brings, and gives back what stands in the file then.
    public func take(_ lists: [PersonList], _ values: [PersonSetting: SettingValue]) async throws(StorageError) -> PersonData {
        try await ensureLoaded()
        state = state.taking(lists, values)
        let taken = state.personData
        try await persist()
        return taken
    }

    private func ensureLoaded() async throws(StorageError) {
        guard !hasLoadedFromDisk else { return }
        _ = try await load()
    }

    private func persist() async throws(StorageError) {
        let written = state
        try await diskStore.writeJSON(written, to: diskStore.watchlistsFileURL)
        await diskStore.note(.lists, written.personData)
    }

    private func applyUndoRemoveCreatedList(id: String, restoreSelectedId: String?) async throws(StorageError) {
        try await ensureLoaded()
        state.lists.removeAll { $0.id == id }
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
        try await persist()
    }

    private func applyRestoreDeletedList(
        _ list: WatchlistSet,
        at index: Int,
        restoreSelectedId: String,
        previousSort: WatchlistSortState?
    ) async throws(StorageError) {
        try await ensureLoaded()
        guard !state.lists.contains(where: { $0.id == list.id }) else { return }
        let clamped = min(state.lists.count, max(0, index))
        state.lists.insert(list, at: clamped)
        if let previousSort, previousSort.field != .myOrder {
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
            scannerCode: existing.scannerCode,
            customSymbolOrder: existing.customSymbolOrder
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
            scannerCode: existing.scannerCode,
            customSymbolOrder: existing.customSymbolOrder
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
            scannerCode: current.scannerCode,
            customSymbolOrder: current.customSymbolOrder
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
            scannerCode: current.scannerCode,
            customSymbolOrder: current.customSymbolOrder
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
            scannerCode: current.scannerCode,
            customSymbolOrder: current.customSymbolOrder
        )
        try await persist()
    }

    private func applyAutomaticCustomOrderDirect(
        listId: String,
        customOrder: [String]?
    ) async throws(StorageError) {
        try await ensureLoaded()
        guard let index = state.lists.firstIndex(where: { $0.id == listId }) else { return }
        let current = state.lists[index]
        state.lists[index] = WatchlistSet(
            id: current.id,
            name: current.name,
            symbols: WatchlistSet.applySavedOrder(current.symbols, savedOrder: customOrder),
            isAutomatic: current.isAutomatic,
            isHidden: current.isHidden,
            scannerCode: current.scannerCode,
            customSymbolOrder: customOrder
        )
        try await persist()
    }

    private func applyColumnLayoutDirect(_ layout: WatchlistColumnLayout) async throws(StorageError) {
        try await ensureLoaded()
        state.columnLayout = layout
        try await persist()
    }
}
