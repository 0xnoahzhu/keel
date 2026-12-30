import Foundation
import KeelDomain
import KeelStorage

// MARK: - Watchlist Drag Sessions, Column Sizing, & UI State (`ANSWERS.md`, `watchlist.js`, `chrome.js`)

/// Target surface of a press-and-drag reorder in the Watchlist system (`watchlist.js` `S.mv.kind`).
public enum WatchlistReorderDragKind: String, Sendable, Hashable, Codable, CaseIterable {
    case symbolRow = "sym"
    case pickerListRow = "pk"
    case manageSheetRow = "mg"
}

/// Active press-and-drag reorder session for symbol rows, list-picker rows, or Manage Lists rows (`chrome.js` `KA.press`, `ANSWERS.md`).
///
/// - Less than `4 pt` of movement is treated as a click (`dragThresholdPoints = 4.0`).
/// - Once lifted (`>= 4 pt`), the pressed row follows the pointer and siblings make room (`0.16 s`, or `0 s` when `reduceMotion` is on).
/// - `Escape` cancels the drag and restores original positions; dropping commits as a single Undo step.
public struct WatchlistReorderDragSession: Sendable, Hashable, Codable {
    public static let dragThresholdPoints: Double = 4.0
    public static let standardMakeRoomDurationSeconds: Double = 0.16
    public static let defaultRowPitchPoints: Double = 36.0

    public let kind: WatchlistReorderDragKind
    public let listId: String
    public let orderedItemIds: [String]
    public let fromIndex: Int
    public var toIndex: Int
    public let startY: Double
    public var currentDeltaY: Double
    public var hasExceededThreshold: Bool
    public let rowPitch: Double
    public let makeRoomDurationSeconds: Double

    public init(
        kind: WatchlistReorderDragKind,
        listId: String,
        orderedItemIds: [String],
        fromIndex: Int,
        toIndex: Int,
        startY: Double,
        currentDeltaY: Double = 0.0,
        hasExceededThreshold: Bool = false,
        rowPitch: Double = WatchlistReorderDragSession.defaultRowPitchPoints,
        reduceMotion: Bool = false
    ) {
        self.kind = kind
        self.listId = listId
        self.orderedItemIds = orderedItemIds
        self.fromIndex = fromIndex
        self.toIndex = toIndex
        self.startY = startY
        self.currentDeltaY = currentDeltaY
        self.hasExceededThreshold = hasExceededThreshold
        self.rowPitch = max(1.0, rowPitch)
        self.makeRoomDurationSeconds = reduceMotion ? 0.0 : Self.standardMakeRoomDurationSeconds
    }

    /// Vertical translation applied to row `index` so neighbors make room around the lifted row (`chrome.js` `pressSty`).
    public func translationY(forRowAt index: Int) -> Double {
        guard hasExceededThreshold else { return 0.0 }
        if index == fromIndex {
            return currentDeltaY
        }
        if index > fromIndex && index <= toIndex {
            return -rowPitch
        }
        if index < fromIndex && index >= toIndex {
            return rowPitch
        }
        return 0.0
    }
}

/// Active Watchlist column-header move drag (`> 4 pt`, `Symbol` pinned first).
public struct WatchlistColumnMoveDragSession: Sendable, Hashable, Codable {
    public static let dragThresholdPoints: Double = 4.0

    public let column: WatchlistColumnId
    public let effectiveSortField: WatchlistSortField
    public let startX: Double
    public var currentX: Double
    public var hasExceededThreshold: Bool
    public var destinationVisibleIndex: Int
}

/// Active Watchlist column left-edge resize drag (`watchlist.js` `sizeDown`).
public struct WatchlistColumnResizeSession: Sendable, Hashable, Codable {
    public let column: WatchlistColumnId
    public let startX: Double
    public let initialWidth: Int
    public let maxAllowedWidth: Int
    public var currentWidth: Int
    public var badgeText: String
    public let previousLayout: WatchlistColumnLayout
}

/// Actionable banner shown when attempting to drag a symbol in a sorted list (`"Sorted by <field>."` + `[My Order]`, `ANSWERS.md`, `watchlist.js` `refuse`).
public struct WatchlistSortedRefusalNote: Sendable, Hashable, Codable {
    public let listId: String
    public let text: String
    public let actionButtonTitle: String

    public init(listId: String, text: String, actionButtonTitle: String = "My Order") {
        self.listId = listId
        self.text = text
        self.actionButtonTitle = actionButtonTitle
    }
}

/// Mutable UI state slice for the Watchlist pane, list picker popover, add field, and Manage Lists sheet (`KeelStore.watchlistUIState`).
public struct WatchlistUIState: Sendable, Hashable, Codable {
    public var sidebarWidth: Int
    public var isPointerOverRows: Bool
    public var heldSymbolOrderByListId: [String: [String]]
    public var renamingTitleListId: String?
    public var titleRenameText: String
    public var openAddAfterTitleRename: Bool
    public var isAddFieldActive: Bool
    public var addQuery: String
    public var pickerHighlightedIndex: Int
    public var manageFocusedListId: String?
    public var manageRenamingListId: String?
    public var manageRenameText: String
    public var reorderDrag: WatchlistReorderDragSession?
    public var columnMoveDrag: WatchlistColumnMoveDragSession?
    public var columnResize: WatchlistColumnResizeSession?
    public var sortedDragRefusal: WatchlistSortedRefusalNote?
    public var pendingDeleteListId: String?
    public var scannerRowsByCode: [String: [ScannerRow]]
    public var lastSeenPriceBySymbol: [String: Double]
    public var flashDirectionBySymbol: [String: Int]
    public var flashTickBySymbol: [String: Int]

    public init(
        sidebarWidth: Int = WatchlistColumnLayout.defaultSidebarWidth,
        isPointerOverRows: Bool = false,
        heldSymbolOrderByListId: [String: [String]] = [:],
        renamingTitleListId: String? = nil,
        titleRenameText: String = "",
        openAddAfterTitleRename: Bool = false,
        isAddFieldActive: Bool = false,
        addQuery: String = "",
        pickerHighlightedIndex: Int = 0,
        manageFocusedListId: String? = nil,
        manageRenamingListId: String? = nil,
        manageRenameText: String = "",
        reorderDrag: WatchlistReorderDragSession? = nil,
        columnMoveDrag: WatchlistColumnMoveDragSession? = nil,
        columnResize: WatchlistColumnResizeSession? = nil,
        sortedDragRefusal: WatchlistSortedRefusalNote? = nil,
        pendingDeleteListId: String? = nil,
        scannerRowsByCode: [String: [ScannerRow]] = [:],
        lastSeenPriceBySymbol: [String: Double] = [:],
        flashDirectionBySymbol: [String: Int] = [:],
        flashTickBySymbol: [String: Int] = [:]
    ) {
        self.sidebarWidth = WatchlistColumnLayout.clampSidebarWidth(sidebarWidth)
        self.isPointerOverRows = isPointerOverRows
        self.heldSymbolOrderByListId = heldSymbolOrderByListId
        self.renamingTitleListId = renamingTitleListId
        self.titleRenameText = titleRenameText
        self.openAddAfterTitleRename = openAddAfterTitleRename
        self.isAddFieldActive = isAddFieldActive
        self.addQuery = addQuery
        self.pickerHighlightedIndex = max(0, pickerHighlightedIndex)
        self.manageFocusedListId = manageFocusedListId
        self.manageRenamingListId = manageRenamingListId
        self.manageRenameText = manageRenameText
        self.reorderDrag = reorderDrag
        self.columnMoveDrag = columnMoveDrag
        self.columnResize = columnResize
        self.sortedDragRefusal = sortedDragRefusal
        self.pendingDeleteListId = pendingDeleteListId
        self.scannerRowsByCode = scannerRowsByCode
        self.lastSeenPriceBySymbol = lastSeenPriceBySymbol
        self.flashDirectionBySymbol = flashDirectionBySymbol
        self.flashTickBySymbol = flashTickBySymbol
    }
}

// MARK: - Watchlist Presentation Value Types (`ANSWERS.md`, `watchlist.js`)

/// Real button column header in the Watchlist (`ANSWERS.md`: keyboard & VoiceOver reachable, reading e.g. `"Change %, sorted, largest first"`).
public struct WatchlistColumnHeaderViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: WatchlistColumnId
    public let label: String
    public let width: Int
    public let effectiveSortField: WatchlistSortField
    public let isSorting: Bool
    public let isBold: Bool
    public let sortArrowDirection: SortDirection?
    public let isNumeric: Bool
    public let hasLeftResizeGrip: Bool
    public let isResizeActive: Bool
    public let resizeBadgeText: String?
    public let isDragMoveSource: Bool
    public let tooltip: String
    public let accessibilityLabel: String
}

/// Trailing numeric cell on a Watchlist row (`Last`, `Chg` or scanner figure, `Chg %`).
public struct WatchlistRowCellViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: WatchlistColumnId
    public let text: String
    public let isScannerFigure: Bool
    public let tone: SemanticValueTone
    public let colorRole: SemanticColorRole
    public let flashDirection: Int
}

/// Single symbol row in the on-screen Watchlist (`watchlist.js` `secs[0].rows`).
public struct WatchlistSymbolRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let symbol: String
    public let companyName: String
    /// One sentence when IB Gateway refuses the symbol or its quotes.
    public let refusalText: String?
    public let index: Int
    public let isSelected: Bool
    public let isHeld: Bool
    public let heldDotTooltip: String?
    public let hasActiveAlert: Bool
    public let alertBellTooltip: String?
    public let hasParkedDraft: Bool
    public let isDelayed: Bool
    public let isFrozen: Bool
    public let isLiftedForDrag: Bool
    public let dragTranslationY: Double
    public let cells: [WatchlistRowCellViewModel]
    public let contextMenuItems: [ContextMenuItemSpec]
}

/// Single 28 pt list row in the 236 pt Popover of Lists (`watchlist.pick`, `ANSWERS.md`).
public struct WatchlistPickerRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let name: String
    public let symbolCount: Int
    public let symbolCountText: String
    public let isCurrent: Bool
    public let showsCheckmark: Bool
    public let showsIBScannerTag: Bool
    public let isHighlighted: Bool
    public let isLiftedForDrag: Bool
    public let dragTranslationY: Double
    public let contextMenuItems: [ContextMenuItemSpec]
}

/// Submenu entry for `New Scanner List` inside the Popover of Lists (its 6 presets open beside the row, `ANSWERS.md`).
public struct WatchlistScannerMenuOption: Sendable, Hashable, Codable, Identifiable {
    public let preset: WatchlistScannerPreset
    public let title: String
    public var id: String { preset.rawValue }
}

/// Popover of Lists (`popover id: "watchlist.pick"`, `300 pt` wide, `30 pt` rows, `13.5` visible rows when `> 14` lists, scrolled to current list).
public struct WatchlistPickerPopoverViewModel: Sendable, Hashable, Codable {
    public static let popoverId = "watchlist.pick"
    public static let widthPoints: Double = 300.0
    public static let rowHeightPoints: Double = 30.0
    public static let maxUnscrolledRows: Int = 14
    public static let scrolledVisibleRowSlots: Double = 13.5

    public let isOpen: Bool
    public let widthPoints: Double
    public let rowHeightPoints: Double
    public let visibleRowSlots: Double
    public let listViewportHeightPoints: Double
    public let scrollsVertically: Bool
    public let initialScrollTargetListId: String?
    public let rows: [WatchlistPickerRowViewModel]
    public let newListTitle: String
    public let newScannerListTitle: String
    public let scannerPresets: [WatchlistScannerMenuOption]
    public let manageListsTitle: String
    public let makeRoomAnimationDurationSeconds: Double
}

/// Candidate row under the `"Add to <list>"` inline field (`popover id: "watchlist.add"`).
public struct WatchlistAddCandidateRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let symbol: String
    public let displayName: String
    public let assetKindLabel: String
    public let isAlreadyInTargetList: Bool
    public let isHighlighted: Bool
    public let tooltip: String?
}

public struct WatchlistAddResultsPopoverViewModel: Sendable, Hashable, Codable {
    public static let popoverId = "watchlist.add"

    public let isOpen: Bool
    public let targetListId: String?
    public let targetListName: String?
    public let query: String
    public let rows: [WatchlistAddCandidateRowViewModel]
    public let isEmpty: Bool
    public let emptyText: String
}

/// Row inside the `Manage Lists` sheet (`sheet id: "watchlist.lists"`).
/// Per `ANSWERS.md`, the `Manage Lists` sheet orders, renames, deletes, shows and hides, and has **no** `New List` button.
public struct WatchlistManageRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let displayName: String
    public let rawName: String
    public let symbolCountText: String
    public let isAutomatic: Bool
    public let isScanner: Bool
    public let isHidden: Bool
    public let visibilityStatusText: String
    public let visibilitySwitchTooltip: String
    public let canRename: Bool
    public let canDelete: Bool
    public let isFocused: Bool
    public let isRenaming: Bool
    public let renameText: String
    public let isLiftedForDrag: Bool
    public let dragTranslationY: Double
}

public struct WatchlistManageSheetViewModel: Sendable, Hashable, Codable {
    public static let sheetId = "watchlist.lists"
    public static let rowHeightPoints: Double = 32.0

    public let isOpen: Bool
    public let rows: [WatchlistManageRowViewModel]
    public let makeRoomAnimationDurationSeconds: Double
    public var hasNewListButton: Bool { false }
}

/// Complete testable presentation model for the Watchlist sidebar / Trade pane (`PLAN.md` T16, `ANSWERS.md`, `watchlist.js`).
public struct WatchlistViewModel: Sendable, Hashable, Codable {
    public let containerWidth: Int
    public let listId: String?
    public let listName: String
    public let isAutomaticList: Bool
    public let isScannerList: Bool
    public let showsIBScannerTag: Bool
    public let ibScannerTagTooltip: String?
    public var hasEllipsisMoreButton: Bool { false }

    // Title Row Modes (Pull-down title | Inline rename | Inline "Add to <list>" field)
    public let showsTitlePullDown: Bool
    public let isPickerPopoverOpen: Bool
    public let titlePullDownTooltip: String
    public let titleContextMenuItems: [ContextMenuItemSpec]
    public let isPlusButtonEnabled: Bool
    public let plusButtonTooltip: String
    public let plusButtonDisabledReason: String?

    public let isRenamingInTitle: Bool
    public let titleRenameText: String
    public let isAddingInTitle: Bool
    public let addPlaceholderText: String
    public let addQueryText: String

    // Columns & Sorting
    public let resolvedColumnLayout: WatchlistResolvedColumnLayout
    public let columnHeaders: [WatchlistColumnHeaderViewModel]
    public let columnHeaderContextMenuItems: [ContextMenuItemSpec]
    public let activeSort: WatchlistSortState

    // Rows, Live Hover Hold Overlay, & Notes
    public let rows: [WatchlistSymbolRowViewModel]
    public let isEmpty: Bool
    public let emptyText: String
    public let isFrozen: Bool
    public let frozenText: String?
    public let isReplaying: Bool
    public let replayText: String?
    /// True while sorted by a live numeric field and the pointer is over the rows; shows `"Order held while you point"` over the end of the list (`ANSWERS.md`).
    public let isOrderHeldOverlayVisible: Bool
    public let orderHeldOverlayText: String
    public let makeRoomAnimationDurationSeconds: Double
    public let sortedDragRefusalNote: WatchlistSortedRefusalNote?

    // Popovers & Sheet
    public let pickerPopover: WatchlistPickerPopoverViewModel
    public let addResultsPopover: WatchlistAddResultsPopoverViewModel
    public let manageListsSheet: WatchlistManageSheetViewModel
}

extension WatchlistScannerPreset {
    public func localizedDisplayName(using localizer: Localizer) -> String {
        localizer.string("watchlist.scanner.\(rawValue)")
    }

    public func localizedFigureHeader(using localizer: Localizer) -> String? {
        guard localizer.language != .english else { return customFigureHeader }
        switch self {
        case .topPercentGainers, .topPercentLosers:
            return nil
        case .mostActive:
            return localizer.string("shell.col.volume")
        case .hotByVolume:
            return "\u{00D7} \(localizer.string("shell.col.volume"))"
        case .gapUpAtOpen:
            return localizer.string("shell.col.openGapPercent")
        case .highestOptionIV:
            return localizer.string("shell.col.impliedVol")
        }
    }

    public func localizedFigureSortName(using localizer: Localizer) -> String? {
        guard localizer.language != .english else { return customFigureSortName }
        switch self {
        case .topPercentGainers, .topPercentLosers:
            return nil
        case .mostActive:
            return localizer.string("watchlist.spoken.volume")
        case .hotByVolume:
            return localizer.string("watchlist.spoken.relativeVolume")
        case .gapUpAtOpen:
            return localizer.string("watchlist.spoken.openGap")
        case .highestOptionIV:
            return localizer.string("watchlist.spoken.impliedVol")
        }
    }
}

extension WatchlistColumnId {
    public func localizedLabel(using localizer: Localizer) -> String {
        switch self {
        case .symbol: return localizer.string("shell.col.symbol")
        case .last: return localizer.string("shell.col.last")
        case .change: return localizer.string("shell.col.change")
        case .changePercent: return localizer.string("shell.col.changePercent")
        }
    }
}

extension WatchlistSortField {
    public func localizedDisplayName(
        scannerPreset: WatchlistScannerPreset?,
        isScannerList: Bool,
        using localizer: Localizer
    ) -> String {
        guard localizer.language != .english else {
            return displayName(scannerPreset: scannerPreset, isScannerList: isScannerList)
        }
        switch self {
        case .myOrder:
            return isScannerList ? localizer.string("watchlist.ibRank") : localizer.string("watchlist.myOrder")
        case .symbol:
            return localizer.string("shell.col.symbol")
        case .last:
            return localizer.string("shell.col.last")
        case .change:
            return localizer.string("watchlist.spoken.change")
        case .changePercent:
            return localizer.string("watchlist.spoken.changePercent")
        case .scannerFigure:
            return scannerPreset?.localizedFigureSortName(using: localizer) ?? localizer.string("watchlist.spoken.change")
        }
    }
}

extension WatchlistSet {
    public func localizedDisplayName(using localizer: Localizer) -> String {
        if isAutomatic {
            switch id {
            case Self.automaticAllId: return localizer.string("watchlist.auto.all")
            case Self.automaticHeldId: return localizer.string("watchlist.auto.held")
            case Self.automaticWithAlertsId: return localizer.string("watchlist.auto.alerts")
            default: return name
            }
        }
        if isScanner, let preset = scannerPreset, name == preset.displayName {
            return preset.localizedDisplayName(using: localizer)
        }
        // The four lists of a new Keel carry their language until the user renames them.
        let defaultKey = "watchlist.default.\(id)"
        if Localizer.english.hasKey(defaultKey), Localizer.english.string(defaultKey) == name {
            return localizer.string(defaultKey)
        }
        return name
    }

    public func localizedManageListsTitle(using localizer: Localizer) -> String {
        let base = localizedDisplayName(using: localizer)
        guard isScanner else { return base }
        return localizer.bracketed(base, PhraseBook(localizer: localizer).scanner)
    }
}

// MARK: - KeelStore Watchlist Extensions

extension KeelStore {
    /// Builds the complete `WatchlistViewModel` for `containerWidth` (defaulting to `watchlistUIState.sidebarWidth`, `296 pt`, bounded `244...380 pt`).
    public func watchlistViewModel(containerWidth: Int? = nil) async -> WatchlistViewModel {
        let snapshot = (await log.attempt("read the lists") { try await watchlistStore.snapshot() }) ?? WatchlistWorkspaceSnapshot(
            lists: watchlists,
            selectedListId: selectedWatchlistId
        )
        return buildWatchlistViewModel(snapshot: snapshot, containerWidth: containerWidth)
    }

    // MARK: - Sidebar Width (`244...380 pt`, `< 248 pt` Column Omission)

    public func setWatchlistSidebarWidth(_ rawWidth: Int) {
        let clamped = WatchlistColumnLayout.clampSidebarWidth(rawWidth)
        guard watchlistUIState.sidebarWidth != clamped else { return }
        watchlistUIState.sidebarWidth = clamped
        scheduleWorkspaceLayoutSave()
        notifyT16StateChanged()
    }

    // MARK: - List Selection, Walking (`Left`/`Right`), & Charts Sync (`ANSWERS.md`)

    /// Selects a list in the sidebar. Per `ANSWERS.md`, choosing a list in the sidebar while `Charts` is open updates the `Charts` set too.
    @discardableResult
    public func selectWatchlist(id: String) async -> Bool {
        let act = LoggedAct(log, "select-watchlist", ["id": id]); defer { act.end() }
        await act.attempt("select list") { try await watchlistStore.selectList(id: id) }
        await undoStack.dismissNote(in: .lists)
        watchlistUIState.isAddFieldActive = false
        watchlistUIState.addQuery = ""
        watchlistUIState.renamingTitleListId = nil
        watchlistUIState.heldSymbolOrderByListId.removeAll()
        watchlistUIState.reorderDrag = nil
        watchlistUIState.sortedDragRefusal = nil
        closeT16PopoverIfMatching(WatchlistAddResultsPopoverViewModel.popoverId)
        closeT16PopoverIfMatching(WatchlistPickerPopoverViewModel.popoverId)

        if navigation.page == .charts {
            chartsGridState.activeSetId = id
            chartsGridState.isSetChosen = true
            letGoOfChartsLens()
        }

        await refreshT16UndoAndWatchlists()
        return true
    }

    /// Steps to the previous (`-1`) or next (`+1`) visible list (`Left` / `Right` keys while watchlist has focus).
    @discardableResult
    public func stepVisibleWatchlist(by delta: Int) async -> Bool {
        let act = LoggedAct(log, "step-visible-watchlist", ["delta": delta]); defer { act.end() }
        guard delta != 0, let snap = (await act.attempt("read the lists") { try await watchlistStore.snapshot() }) else { return act.no("delta != 0, let snap = (await act.attempt('read the lists') { try await watchlistStore....") }
        let visible = snap.visibleLists
        guard visible.count > 1 else { return act.no("visible.count > 1") }
        let currentIdx = visible.firstIndex(where: { $0.id == snap.selectedListId }) ?? 0
        let count = visible.count
        let nextIdx = ((currentIdx + delta) % count + count) % count
        return act.said(await selectWatchlist(id: visible[nextIdx].id))
    }

    // MARK: - Popover of Lists (`watchlist.pick`), `New List`, `New Scanner List`, `Manage Lists`

    public func toggleWatchlistPickerPopover(anchor: OverlayAnchorRect? = nil) async {
        let act = LoggedAct(log, "toggle-watchlist-picker-popover"); defer { act.end() }
        if let snap = (await act.attempt("read the lists") { try await watchlistStore.snapshot() }) {
            let visible = snap.visibleLists
            if let idx = visible.firstIndex(where: { $0.id == snap.selectedListId }) {
                watchlistUIState.pickerHighlightedIndex = idx
            }
        }
        togglePopover(WatchlistPickerPopoverViewModel.popoverId, anchor: anchor)
    }

    /// Creates a new list, reveals the sidebar if hidden, puts an inline rename field in the title's place, and advances to `"Add to <list>"` on `Return` (`ANSWERS.md`, `watchlist.js` `newList`).
    @discardableResult
    public func startNewWatchlistFlow(initialName: String? = nil) async -> WatchlistSet? {
        let act = LoggedAct(log, "start-new-list"); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        closeT16PopoverIfMatching(WatchlistPickerPopoverViewModel.popoverId)
        if !isSidebarVisible {
            await setSidebarVisible(true)
        }
        guard let created = (await act.attempt("create list") { try await watchlistStore.createList(name: initialName ?? localizer.string("watchlist.newListName")) }) else {
            return nil
        }
        if navigation.page == .charts {
            chartsGridState.activeSetId = created.id
            chartsGridState.isSetChosen = true
            letGoOfChartsLens()
        }
        watchlistUIState.isAddFieldActive = false
        watchlistUIState.addQuery = ""
        watchlistUIState.renamingTitleListId = created.id
        watchlistUIState.titleRenameText = created.localizedDisplayName(using: localizer)
        watchlistUIState.openAddAfterTitleRename = true
        setTextInputFocused(true)
        await refreshT16UndoAndWatchlists()
        return created
    }

    /// Creates and selects a new IB scanner list from one of the 6 `WatchlistScannerPreset`s (`ANSWERS.md`).
    @discardableResult
    public func createWatchlistScanner(preset: WatchlistScannerPreset) async -> WatchlistSet? {
        let act = LoggedAct(log, "create-scanner-list", ["preset": preset.rawValue]); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        closeT16PopoverIfMatching(WatchlistPickerPopoverViewModel.popoverId)
        // The list begins empty; its rows come in when IB has answered the scan (`takeScannerRows`).
        let symbols = (market.scan(preset.rawValue).value ?? []).map(\.symbol)
        guard let created = (await act.attempt("create scanner list") { try await watchlistStore.createScannerList(preset: preset, symbols: symbols) }) else {
            return nil
        }
        if navigation.page == .charts {
            chartsGridState.activeSetId = created.id
            chartsGridState.isSetChosen = true
            letGoOfChartsLens()
        }
        await refreshT16UndoAndWatchlists()
        return created
    }

    public func openManageWatchlistsSheet() {
        let act = LoggedAct(log, "open-manage-watchlists-sheet"); defer { act.end() }
        closeT16PopoverIfMatching(WatchlistPickerPopoverViewModel.popoverId)
        watchlistUIState.manageRenamingListId = nil
        openSheet(WatchlistManageSheetViewModel.sheetId)
    }

    // MARK: - Inline Title Rename, Manage Lists Rename, Hide, & Delete Confirmation (`askDelete`)

    public func beginWatchlistTitleRename(listId: String? = nil) async {
        let act = LoggedAct(log, "begin-watchlist-title-rename", ["listId": listId]); defer { act.end() }
        closeT16PopoverIfMatching(WatchlistPickerPopoverViewModel.popoverId)
        guard let snap = (await act.attempt("read the lists") { try await watchlistStore.snapshot() }) else { act.no("let snap = (await act.attempt('read the lists') { try await watchlistStore.snapshot() })"); return }
        let targetId = listId ?? snap.selectedListId
        guard let target = snap.lists.first(where: { $0.id == targetId }), target.canRename else {
            act.no("let target = snap.lists.first(where: { $0.id == targetId }), target.canRename")
            return
        }
        if snap.selectedListId != targetId {
            _ = await selectWatchlist(id: targetId)
        }
        if !isSidebarVisible {
            await setSidebarVisible(true)
        }
        watchlistUIState.isAddFieldActive = false
        watchlistUIState.renamingTitleListId = target.id
        watchlistUIState.titleRenameText = target.localizedDisplayName(using: localizer)
        watchlistUIState.openAddAfterTitleRename = false
        setTextInputFocused(true)
    }

    public func updateWatchlistTitleRenameText(_ text: String) {
        watchlistUIState.titleRenameText = text
        notifyT16StateChanged()
    }

    /// - Parameter goesOnToAdd: false when the person left the field for something else: a new list then waits for its symbols.
    public func commitWatchlistTitleRename(goesOnToAdd: Bool = true) async {
        let act = LoggedAct(log, "commit-watchlist-title-rename", ["goesOnToAdd": goesOnToAdd]); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        guard let listId = watchlistUIState.renamingTitleListId else { act.no("let listId = watchlistUIState.renamingTitleListId"); return }
        let shouldOpenAddNext = watchlistUIState.openAddAfterTitleRename && goesOnToAdd
        let newName = watchlistUIState.titleRenameText
        watchlistUIState.renamingTitleListId = nil
        watchlistUIState.openAddAfterTitleRename = false
        setTextInputFocused(false)
        await act.attempt("rename list") { try await watchlistStore.renameList(id: listId, to: newName) }
        await refreshT16UndoAndWatchlists()
        if shouldOpenAddNext {
            _ = await openWatchlistAddSymbolField()
        }
    }

    public func cancelWatchlistTitleRename() {
        watchlistUIState.renamingTitleListId = nil
        watchlistUIState.openAddAfterTitleRename = false
        setTextInputFocused(false)
    }

    public func beginManageListsRename(listId: String) async {
        let act = LoggedAct(log, "begin-manage-lists-rename", ["listId": listId]); defer { act.end() }
        guard let snap = (await act.attempt("read the lists") { try await watchlistStore.snapshot() }),
              let target = snap.lists.first(where: { $0.id == listId }),
              target.canRename else {
            act.no("let snap = (await act.attempt('read the lists') { try await watchlistStore.snapshot() }...")
            return
        }
        watchlistUIState.manageFocusedListId = listId
        watchlistUIState.manageRenamingListId = listId
        watchlistUIState.manageRenameText = target.localizedDisplayName(using: localizer)
        setTextInputFocused(true)
    }

    public func updateManageListsRenameText(_ text: String) {
        watchlistUIState.manageRenameText = text
        notifyT16StateChanged()
    }

    public func commitManageListsRename() async {
        let act = LoggedAct(log, "commit-manage-lists-rename"); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        guard let listId = watchlistUIState.manageRenamingListId else { act.no("let listId = watchlistUIState.manageRenamingListId"); return }
        let text = watchlistUIState.manageRenameText
        watchlistUIState.manageRenamingListId = nil
        setTextInputFocused(false)
        await act.attempt("rename list") { try await watchlistStore.renameList(id: listId, to: text) }
        await refreshT16UndoAndWatchlists()
    }

    public func cancelManageListsRename() {
        watchlistUIState.manageRenamingListId = nil
        setTextInputFocused(false)
    }

    public func setWatchlistHidden(id: String, isHidden: Bool? = nil) async {
        let act = LoggedAct(log, "set-watchlist-hidden", ["id": id, "isHidden": isHidden]); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        closeT16PopoverIfMatching(WatchlistPickerPopoverViewModel.popoverId)
        guard let snap = (await act.attempt("read the lists") { try await watchlistStore.snapshot() }),
              let target = snap.lists.first(where: { $0.id == id }) else {
            act.no("let snap = (await act.attempt('read the lists') { try await watchlistStore.snapshot() }...")
            return
        }
        let nextHidden = isHidden ?? !target.isHidden
        if nextHidden && snap.selectedListId == id {
            let visible = snap.visibleLists
            if let idx = visible.firstIndex(where: { $0.id == id }) {
                let neighbor = (visible.indices.contains(idx + 1) ? visible[idx + 1] : nil)
                    ?? (idx > 0 ? visible[idx - 1] : nil)
                if let neighbor {
                    _ = await selectWatchlist(id: neighbor.id)
                }
            }
        }
        await act.attempt("set list hidden") { try await watchlistStore.setListHidden(id: id, isHidden: nextHidden) }
        await refreshT16UndoAndWatchlists()
    }

    /// Deletes an empty list immediately, or presents the `askDelete` confirmation alert naming how many symbols are in no other list (`ANSWERS.md`, `watchlist.js`).
    @discardableResult
    public func requestDeleteWatchlist(id: String) async -> Bool {
        let act = LoggedAct(log, "request-delete-watchlist", ["id": id]); defer { act.end() }
        closeT16PopoverIfMatching(WatchlistPickerPopoverViewModel.popoverId)
        guard let snap = (await act.attempt("read the lists") { try await watchlistStore.snapshot() }),
              let target = snap.lists.first(where: { $0.id == id }),
              target.canDelete else {
            return act.no("let snap = (await act.attempt('read the lists') { try await watchlistStore.snapshot() }...")
        }
        guard let prompt = snap.deleteConfirmationPrompt(forListId: id) else {
            changesOnTheWay.begin(); defer { changesOnTheWay.end() }
            await act.attempt("delete list") { try await watchlistStore.deleteList(id: id) }
            await refreshT16UndoAndWatchlists()
            return true
        }
        watchlistUIState.pendingDeleteListId = id
        presentT16ConfirmationAlert(
            ConfirmationAlertOverlay(
                kind: .informational,
                title: explained(prompt.title),
                message: explained(prompt.message),
                buttons: [
                    AlertButtonSpec(id: "cancel", title: localizer.string("portfolio.modify.cancel"), role: .cancel),
                    AlertButtonSpec(id: "deleteList", title: localizer.string("watchlist.deleteListButton"), role: .destructive)
                ]
            )
        )
        return true
    }

    @discardableResult
    public func confirmPendingWatchlistDeletion() async -> Bool {
        let act = LoggedAct(log, "confirm-pending-watchlist-deletion"); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        guard let id = watchlistUIState.pendingDeleteListId else { return act.no("let id = watchlistUIState.pendingDeleteListId") }
        watchlistUIState.pendingDeleteListId = nil
        dismissT16ConfirmationAlert()
        guard (await act.attempt("delete list") { try await watchlistStore.deleteList(id: id) }) != nil else { return act.no("(await act.attempt('delete list') { try await watchlistStore.deleteList(id: id) }) != nil") }
        await refreshT16UndoAndWatchlists()
        return true
    }

    // MARK: - Inline `"Add to <list>"` Field (`+`, `A`, `File > Add Symbol`)

    /// Opens `"Add to <list>"` in the title's place (`ANSWERS.md`, `watchlist.js` `openAdd`):
    /// - If the sidebar is hidden, shows it first.
    /// - If an automatic or scanner list is on screen, switches to the user's first visible editable list (or creates a new list if none exists).
    @discardableResult
    public func openWatchlistAddSymbolField() async -> Bool {
        let act = LoggedAct(log, "open-watchlist-add-symbol-field"); defer { act.end() }
        if !isSidebarVisible {
            await setSidebarVisible(true)
        }
        guard let snap = (await act.attempt("read the lists") { try await watchlistStore.snapshot() }) else { return act.no("let snap = (await act.attempt('read the lists') { try await watchlistStore.snapshot() })") }
        let current = snap.lists.first(where: { $0.id == snap.selectedListId })
        let editableTarget: WatchlistSet?
        if let current, current.canEditSymbols, !current.isHidden {
            editableTarget = current
        } else {
            editableTarget = snap.lists.first(where: { $0.canEditSymbols && !$0.isHidden })
        }
        guard let target = editableTarget else {
            return await startNewWatchlistFlow() != nil
        }
        if target.id != snap.selectedListId {
            _ = await selectWatchlist(id: target.id)
        }
        watchlistUIState.renamingTitleListId = nil
        watchlistUIState.openAddAfterTitleRename = false
        watchlistUIState.isAddFieldActive = true
        watchlistUIState.addQuery = ""
        setTextInputFocused(true)
        return true
    }

    public func updateWatchlistAddQuery(_ query: String, anchor: OverlayAnchorRect? = nil) {
        watchlistUIState.addQuery = query
        addFieldPointedRow = nil
        heldReturn.end()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = market.search(trimmed)
        waitingAdds.letterTyped()
        if !trimmed.isEmpty || !waitingAdds.isQuiet {
            openT16Popover(WatchlistAddResultsPopoverViewModel.popoverId, anchor: anchor)
        } else {
            closeT16PopoverIfMatching(WatchlistAddResultsPopoverViewModel.popoverId)
        }
        notifyT16StateChanged()
    }

    public func closeWatchlistAddSymbolField() {
        let act = LoggedAct(log, "close-watchlist-add-symbol-field"); defer { act.end() }
        guard watchlistUIState.isAddFieldActive else { act.no("watchlistUIState.isAddFieldActive"); return }
        heldReturn.end()
        waitingAdds.end()
        watchlistUIState.isAddFieldActive = false
        watchlistUIState.addQuery = ""
        closeT16PopoverIfMatching(WatchlistAddResultsPopoverViewModel.popoverId)
        setTextInputFocused(false)
    }

    /// An arrow key or the pointer has chosen a row: it keeps its place when IBKR finds more for the same text.
    public func pointInAddField(at symbol: String, place: Int) {
        addFieldPointedRow = .init(symbol: symbol, place: place)
    }

    /// Return in the add field. What it takes is decided now: an answer or a refusal that comes a moment later changes nothing.
    /// - Parameter pointedAt: the row to which an arrow key or the pointer has moved the highlight.
    public func pressReturnInAddField(pointedAt: String?, thenRefresh refresh: @escaping @MainActor () async -> Void) {
        guard let symbol = symbolForReturn(pointedAt: pointedAt) else {
            // The next letter waits until the field is empty again.
            if typedAddQuery.isEmpty, !waitingAdds.isQuiet { keyAnswers.answer { await refresh() } }
            return
        }
        keyAnswers.answer { [weak self] in
            _ = await self?.commitWatchlistAddSymbol(symbol)
            await refresh()
        }
    }

    /// What Return takes in the add field (`ReturnInField`); nil when it takes nothing or waits for IB.
    private func symbolForReturn(pointedAt: String? = nil) -> String? {
        let current = watchlists.first(where: { $0.id == selectedWatchlistId })
        let target = (current?.canEditSymbols == true ? current : nil) ?? watchlists.first(where: { $0.canEditSymbols && !$0.isHidden })
        let typed = typedAddQuery
        let rows = returnRows(searchWatchlistCandidates(query: typed), in: target)
        let answer = searchAnswer(for: typed, hasRows: !rows.isEmpty)
        switch ReturnInField.outcome(typed: typed, rows: rows, pointedAt: pointedAt, answer: answer) {
        case .take(let symbol):
            guard let target, !waitingAdds.entries.isEmpty else { return symbol }
            // Behind those that wait: the list keeps the order in which they were typed (`A102`).
            addWhenAnswered(typed, to: target.id, chosen: symbol)
            return nil
        case .wait:
            // It waits on its own, and the field is free for the next symbol (`A102`).
            if let target { addWhenAnswered(typed, to: target.id) }
            return nil
        case .nothing:
            // Said under the field, which is free all the same: the next symbol is not glued to this one (`A102`).
            if let target, !typed.isEmpty, answer != .refused {
                watchlistUIState.addQuery = ""
                addFieldPointedRow = nil
                waitingAdds.refuse(typed, rows.isEmpty ? .noMatch : .inListAlready(target.localizedDisplayName(using: localizer)))
            }
            return nil
        }
    }

    /// Adds `symbol`, or what Return takes, to the target user list while keeping the add field open for the next symbol (`ANSWERS.md`).
    @discardableResult
    public func commitWatchlistAddSymbol(_ explicitSymbol: String? = nil) async -> Bool {
        let act = LoggedAct(log, "commit-watchlist-add-symbol", ["explicitSymbol": explicitSymbol]); defer { act.end() }
        guard let chosenSymbol = explicitSymbol ?? symbolForReturn() else { return act.no("nothing to take, or IBKR has not answered yet") }
        guard let snap = (await act.attempt("read the lists") { try await watchlistStore.snapshot() }) else { return act.no("let snap = (await act.attempt('read the lists') { try await watchlistStore.snapshot() })") }
        let current = snap.lists.first(where: { $0.id == snap.selectedListId })
        let target = (current?.canEditSymbols == true ? current : nil)
            ?? snap.lists.first(where: { $0.canEditSymbols && !$0.isHidden })
        guard let target else { return act.no("let target") }

        let matches = searchWatchlistCandidates(query: watchlistUIState.addQuery)
        if let found = matches.first(where: { $0.symbol == chosenSymbol })?.contract {
            registerT16Contract(found)
            market.registerKnownContracts([found])
        }

        let isAdded = await changesOnTheWay.during {
            guard (await act.attempt("add symbol") { try await watchlistStore.addSymbol(chosenSymbol, toListId: target.id) }) != nil else { return false }
            // Field stays active with cleared query so the user can immediately type the next symbol (`ANSWERS.md`).
            watchlistUIState.addQuery = ""
            if waitingAdds.isQuiet { closeT16PopoverIfMatching(WatchlistAddResultsPopoverViewModel.popoverId) }
            await refreshT16UndoAndWatchlists()
            return true
        }
        guard isAdded else {
            return act.no("(await act.attempt('add symbol') { try await watchlistStore.addSymbol(chosenSymbol, toL...")
        }
        if let contract = knownContract(forSymbol: chosenSymbol) {
            await askForQuote(of: contract)
            bumpVersion()
        }
        return true
    }

    var typedAddQuery: String { watchlistUIState.addQuery.trimmingCharacters(in: .whitespacesAndNewlines) }

    // MARK: - Taking Symbols Out of a List

    /// Every way to take a symbol out of a list ends here: the Delete key and the menu of its row leave the same note with Undo.
    public func removeSymbol(_ symbol: String, fromWatchlist listId: String) async {
        let act = LoggedAct(log, "remove-symbol", ["symbol": symbol, "listId": listId]); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        await act.attempt("remove symbol") { try await watchlistStore.removeSymbol(symbol, fromListId: listId) }
        await refreshT16UndoAndWatchlists()
    }

    public func moveSymbol(_ symbol: String, fromWatchlist listId: String, toWatchlist destinationId: String) async {
        let act = LoggedAct(log, "move-symbol", ["symbol": symbol, "listId": listId, "destinationId": destinationId]); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        await act.attempt("move symbol") { try await watchlistStore.moveSymbol(symbol, fromListId: listId, toListId: destinationId) }
        await refreshT16UndoAndWatchlists()
    }

    // MARK: - Column Header Sorting, Live Pointer Hold (`"Order held while you point"`), & Column Drag/Resize

    /// Cycles a column header through `1st click (numbers largest first, Symbol A..Z) -> 2nd click (reversed) -> 3rd click (My Order / IB's Rank)`.
    public func cycleWatchlistSort(column: WatchlistColumnId, forListId explicitListId: String? = nil) async {
        let act = LoggedAct(log, "cycle-watchlist-sort",
            ["column": String(describing: column), "explicitListId": explicitListId]
        ); defer { act.end() }
        guard let snap = (await act.attempt("read the lists") { try await watchlistStore.snapshot() }) else { act.no("let snap = (await act.attempt('read the lists') { try await watchlistStore.snapshot() })"); return }
        let listId = explicitListId ?? snap.selectedListId
        guard let list = snap.lists.first(where: { $0.id == listId }) else { act.no("let list = snap.lists.first(where: { $0.id == listId })"); return }
        let effectiveField: WatchlistSortField
        if column == .change && (list.scannerPreset?.usesScannerFigureColumn == true) {
            effectiveField = .scannerFigure
        } else {
            switch column {
            case .symbol: effectiveField = .symbol
            case .last: effectiveField = .last
            case .change: effectiveField = .change
            case .changePercent: effectiveField = .changePercent
            }
        }
        let current = snap.sortState(forListId: listId)
        await sortWatchlist(current.next(toggling: effectiveField), forListId: listId)
    }

    /// Sorts a list and keeps it so.
    public func sortWatchlist(_ sort: WatchlistSortState, forListId listId: String) async {
        let act = LoggedAct(log, "sort-watchlist", ["listId": listId, "field": String(describing: sort.field), "ascending": sort.ascending]); defer { act.end() }
        await act.attempt("set sort") { try await watchlistStore.setSort(sort, forListId: listId) }
        watchlistUIState.heldSymbolOrderByListId.removeValue(forKey: listId)
        if sort.field == .myOrder, watchlistUIState.sortedDragRefusal?.listId == listId {
            watchlistUIState.sortedDragRefusal = nil
        }
        await refreshT16UndoAndWatchlists()
    }

    /// Resets `listId`'s sorting back to `My Order` / `IB's Rank` (used by the `[My Order]` button on the sorted-drag refusal banner).
    public func resetWatchlistSortToMyOrder(forListId explicitListId: String? = nil) async {
        let act = LoggedAct(log, "reset-watchlist-sort-to-my-order", ["explicitListId": explicitListId]); defer { act.end() }
        guard let snap = (await act.attempt("read the lists") { try await watchlistStore.snapshot() }) else { act.no("let snap = (await act.attempt('read the lists') { try await watchlistStore.snapshot() })"); return }
        let listId = explicitListId ?? snap.selectedListId
        await act.attempt("set sort") { try await watchlistStore.setSort(WatchlistSortState(field: .myOrder), forListId: listId) }
        watchlistUIState.heldSymbolOrderByListId.removeValue(forKey: listId)
        watchlistUIState.sortedDragRefusal = nil
        await undoStack.dismissNote(in: .lists)
        await refreshT16UndoAndWatchlists()
    }

    /// Holds or releases the rendered symbol order while pointing at a list sorted by a live numeric field (`ANSWERS.md`).
    public func setWatchlistRowsPointerHovered(_ hovered: Bool) async {
        watchlistUIState.isPointerOverRows = hovered
        if hovered {
            let vm = await watchlistViewModel()
            if let listId = vm.listId, movesByItself(vm.activeSort.field, isScanner: vm.isScannerList) {
                watchlistUIState.heldSymbolOrderByListId[listId] = vm.rows.map(\.symbol)
            }
        } else {
            watchlistUIState.heldSymbolOrderByListId.removeAll()
        }
        notifyT16StateChanged()
    }

    public func beginWatchlistColumnMoveOrSort(column: WatchlistColumnId, startX: Double) async {
        guard let snap = (await log.attempt("read the lists") { try await watchlistStore.snapshot() }) else { return }
        let list = snap.selectedList
        let sortField: WatchlistSortField
        if column == .change && (list?.scannerPreset?.usesScannerFigureColumn == true) {
            sortField = .scannerFigure
        } else {
            switch column {
            case .symbol: sortField = .symbol
            case .last: sortField = .last
            case .change: sortField = .change
            case .changePercent: sortField = .changePercent
            }
        }
        let resolved = snap.columnLayout.resolved(
            forContainerWidth: watchlistUIState.sidebarWidth,
            activeSortField: snap.sortState(forListId: snap.selectedListId).field
        )
        let idx = resolved.visibleColumns.firstIndex(of: column) ?? 0
        watchlistUIState.columnMoveDrag = WatchlistColumnMoveDragSession(
            column: column,
            effectiveSortField: sortField,
            startX: startX,
            currentX: startX,
            hasExceededThreshold: false,
            destinationVisibleIndex: idx
        )
        notifyT16StateChanged()
    }

    public func updateWatchlistColumnMoveDrag(currentX: Double, headerMidpoints: [Double] = []) {
        guard var drag = watchlistUIState.columnMoveDrag else { return }
        drag.currentX = currentX
        if abs(currentX - drag.startX) > WatchlistColumnMoveDragSession.dragThresholdPoints {
            drag.hasExceededThreshold = true
        }
        if drag.column != .symbol && drag.hasExceededThreshold && headerMidpoints.count >= 2 {
            var target = 1
            for idx in 1..<headerMidpoints.count where currentX > headerMidpoints[idx] {
                target = idx
            }
            drag.destinationVisibleIndex = max(1, min(headerMidpoints.count - 1, target))
        }
        watchlistUIState.columnMoveDrag = drag
        notifyT16StateChanged()
    }

    public func endWatchlistColumnMoveOrSort(cancelled: Bool = false) async {
        let act = LoggedAct(log, "end-watchlist-column-move-or-sort", ["cancelled": cancelled]); defer { act.end() }
        guard let drag = watchlistUIState.columnMoveDrag else { act.no("let drag = watchlistUIState.columnMoveDrag"); return }
        watchlistUIState.columnMoveDrag = nil
        if !drag.hasExceededThreshold {
            if !cancelled {
                await cycleWatchlistSort(column: drag.column)
            } else {
                notifyT16StateChanged()
            }
            return
        }
        guard !cancelled, drag.column != .symbol, let snap = (await act.attempt("read the lists") { try await watchlistStore.snapshot() }) else {
            notifyT16StateChanged()
            return
        }
        let resolved = snap.columnLayout.resolved(
            forContainerWidth: watchlistUIState.sidebarWidth,
            activeSortField: snap.sortState(forListId: snap.selectedListId).field
        )
        guard resolved.visibleColumns.indices.contains(drag.destinationVisibleIndex) else {
            notifyT16StateChanged()
            return
        }
        let targetCol = resolved.visibleColumns[drag.destinationVisibleIndex]
        let fullDestIdx = snap.columnLayout.columns.firstIndex(of: targetCol) ?? drag.destinationVisibleIndex
        let nextLayout = snap.columnLayout.movingColumn(drag.column, to: fullDestIdx)
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        await act.attempt("update column layout") { try await watchlistStore.updateColumnLayout(nextLayout, noteText: "Moved \(drag.column.label).") }
        await refreshT16UndoAndWatchlists()
    }

    /// Starts resizing a Watchlist column at its left edge (`ANSWERS.md`, `watchlist.js` `sizeDown`).
    public func beginWatchlistColumnResize(
        column: WatchlistColumnId,
        startX: Double,
        shownWidth: Int? = nil,
        maxAvailableRoom: Int? = nil
    ) async {
        guard column != .symbol, let snap = (await log.attempt("read the lists") { try await watchlistStore.snapshot() }) else { return }
        let resolved = snap.columnLayout.resolved(
            forContainerWidth: watchlistUIState.sidebarWidth,
            activeSortField: snap.sortState(forListId: snap.selectedListId).field
        )
        // A column may be shown wider than its own width because its prices need it: the drag begins there.
        let w0 = shownWidth ?? snap.columnLayout.width(for: column)
        let room = maxAvailableRoom ?? resolved.availableResizeRoom
        let maxTop = min(column.maxWidth, w0 + room)
        watchlistUIState.columnResize = WatchlistColumnResizeSession(
            column: column,
            startX: startX,
            initialWidth: w0,
            maxAllowedWidth: maxTop,
            currentWidth: w0,
            badgeText: "\(w0) px",
            previousLayout: snap.columnLayout
        )
        notifyT16StateChanged()
    }

    public func updateWatchlistColumnResize(currentX: Double) {
        let act = LoggedAct(log, "update-watchlist-column-resize", ["currentX": currentX]); defer { act.end() }
        guard var session = watchlistUIState.columnResize else { act.no("var session = watchlistUIState.columnResize"); return }
        // Dragging the left edge leftward (`dx < 0`) widens the column (`w = w0 - dx`, `watchlist.js` line 125).
        let dx = currentX - session.startX
        let rawProposed = Int((Double(session.initialWidth) - dx).rounded())
        let clamped = max(session.column.minWidth, min(session.maxAllowedWidth, rawProposed))
        let badge: String
        if rawProposed < session.column.minWidth {
            badge = "min"
        } else if rawProposed > session.maxAllowedWidth {
            badge = (session.maxAllowedWidth < session.column.maxWidth) ? localizer.string("watchlist.noRoom") : "max"
        } else {
            badge = "\(clamped) px"
        }
        session.currentWidth = clamped
        session.badgeText = badge
        watchlistUIState.columnResize = session
        notifyT16StateChanged()
    }

    public func endWatchlistColumnResize(cancelled: Bool = false) async {
        let act = LoggedAct(log, "end-watchlist-column-resize", ["cancelled": cancelled]); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        guard let session = watchlistUIState.columnResize else { act.no("let session = watchlistUIState.columnResize"); return }
        watchlistUIState.columnResize = nil
        if cancelled {
            notifyT16StateChanged()
            return
        }
        let nextLayout = session.previousLayout.settingWidth(session.currentWidth, for: session.column)
        await act.attempt("update column layout") { try await watchlistStore.updateColumnLayout(nextLayout) }
        await refreshT16UndoAndWatchlists()
    }

    public func resetWatchlistColumnWidth(_ column: WatchlistColumnId) async {
        let act = LoggedAct(log, "reset-watchlist-column-width", ["column": String(describing: column)]); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        guard let snap = (await act.attempt("read the lists") { try await watchlistStore.snapshot() }) else { act.no("let snap = (await act.attempt('read the lists') { try await watchlistStore.snapshot() })"); return }
        let nextLayout = snap.columnLayout.resettingWidth(for: column)
        await act.attempt("update column layout") { try await watchlistStore.updateColumnLayout(nextLayout) }
        await refreshT16UndoAndWatchlists()
    }

    public func resetAllWatchlistColumns() async {
        let act = LoggedAct(log, "reset-all-watchlist-columns"); defer { act.end() }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        await act.attempt("update column layout") { try await watchlistStore.updateColumnLayout(WatchlistColumnLayout()) }
        await refreshT16UndoAndWatchlists()
    }

    // MARK: - Dragging & Keyboard Reordering of Symbols and Lists (`ANSWERS.md`, `chrome.js` `KA.press`)

    /// Begins pressing a symbol row in the on-screen list (`< 4 pt` selects; `>= 4 pt` lifts row, or posts refusal note on scanner/sorted lists).
    public func beginWatchlistSymbolPress(atRowIndex rowIndex: Int, startY: Double) async {
        let vm = await watchlistViewModel()
        guard let listId = vm.listId, vm.rows.indices.contains(rowIndex) else { return }
        watchlistUIState.reorderDrag = WatchlistReorderDragSession(
            kind: .symbolRow,
            listId: listId,
            orderedItemIds: vm.rows.map(\.symbol),
            fromIndex: rowIndex,
            toIndex: rowIndex,
            startY: startY,
            reduceMotion: reduceMotion
        )
        notifyT16StateChanged()
    }

    public func beginWatchlistPickerRowPress(atVisibleIndex visibleIndex: Int, startY: Double) async {
        guard let snap = (await log.attempt("read the lists") { try await watchlistStore.snapshot() }) else { return }
        let visibleIds = snap.visibleLists.map(\.id)
        guard visibleIds.indices.contains(visibleIndex) else { return }
        watchlistUIState.reorderDrag = WatchlistReorderDragSession(
            kind: .pickerListRow,
            listId: visibleIds[visibleIndex],
            orderedItemIds: visibleIds,
            fromIndex: visibleIndex,
            toIndex: visibleIndex,
            startY: startY,
            rowPitch: WatchlistPickerPopoverViewModel.rowHeightPoints,
            reduceMotion: reduceMotion
        )
        notifyT16StateChanged()
    }

    public func beginManageListsRowPress(atIndex rowIndex: Int, startY: Double) async {
        guard let snap = (await log.attempt("read the lists") { try await watchlistStore.snapshot() }) else { return }
        let allIds = snap.lists.map(\.id)
        guard allIds.indices.contains(rowIndex),
              watchlistUIState.manageRenamingListId != allIds[rowIndex] else {
            return
        }
        watchlistUIState.manageFocusedListId = allIds[rowIndex]
        watchlistUIState.reorderDrag = WatchlistReorderDragSession(
            kind: .manageSheetRow,
            listId: allIds[rowIndex],
            orderedItemIds: allIds,
            fromIndex: rowIndex,
            toIndex: rowIndex,
            startY: startY,
            rowPitch: WatchlistManageSheetViewModel.rowHeightPoints,
            reduceMotion: reduceMotion
        )
        notifyT16StateChanged()
    }

    public func updateWatchlistReorderDrag(currentY: Double) async {
        guard var drag = watchlistUIState.reorderDrag else { return }
        let dy = currentY - drag.startY
        if !drag.hasExceededThreshold && abs(dy) < WatchlistReorderDragSession.dragThresholdPoints {
            return
        }

        // Check refusal rules immediately when threshold is exceeded on a symbol row (`ANSWERS.md`).
        if drag.kind == .symbolRow, !drag.hasExceededThreshold,
           let snap = (await log.attempt("read the lists") { try await watchlistStore.snapshot() }),
           let list = snap.lists.first(where: { $0.id == drag.listId }) {
            if let scannerWarning = list.scannerRankDragRefusalNote {
                watchlistUIState.reorderDrag = nil
                watchlistUIState.sortedDragRefusal = nil
                await undoStack.postNote(in: .lists, text: scannerWarning, kind: .warning)
                await refreshT16UndoAndWatchlists()
                return
            }
            let sort = snap.sortState(forListId: list.id)
            if sort.isSorted {
                watchlistUIState.reorderDrag = nil
                let fieldName = sort.field.localizedDisplayName(
                    scannerPreset: list.scannerPreset,
                    isScannerList: list.isScanner,
                    using: localizer
                )
                let noteText = localizer.format("watchlist.sortedByNote", fieldName)
                watchlistUIState.sortedDragRefusal = WatchlistSortedRefusalNote(
                    listId: list.id,
                    text: noteText,
                    actionButtonTitle: localizer.string("watchlist.myOrder")
                )
                await undoStack.postNote(in: .lists, text: noteText, kind: .info)
                await refreshT16UndoAndWatchlists()
                return
            }
        }

        drag.hasExceededThreshold = true
        let minDelta = -Double(drag.fromIndex) * drag.rowPitch
        let maxDelta = Double(max(0, drag.orderedItemIds.count - 1 - drag.fromIndex)) * drag.rowPitch
        let clampedDelta = min(maxDelta, max(minDelta, dy))
        drag.currentDeltaY = clampedDelta
        let slotOffset = Int((clampedDelta / drag.rowPitch).rounded())
        drag.toIndex = min(max(0, drag.fromIndex + slotOffset), max(0, drag.orderedItemIds.count - 1))
        watchlistUIState.reorderDrag = drag
        notifyT16StateChanged()
    }

    /// Ends an active Watchlist press/drag (`< 4 pt` acts as a click; `Esc` cancels and restores everything; drop commits 1 Undo step).
    public func endWatchlistReorderDrag(cancelled: Bool = false) async {
        guard let drag = watchlistUIState.reorderDrag else { return }
        watchlistUIState.reorderDrag = nil

        // A press that never became a drag is a click, and says itself what it does.
        if !drag.hasExceededThreshold {
            if !cancelled {
                switch drag.kind {
                case .symbolRow:
                    if drag.orderedItemIds.indices.contains(drag.fromIndex) {
                        let sym = drag.orderedItemIds[drag.fromIndex]
                        await selectSymbol(sym)
                    }
                case .pickerListRow:
                    if drag.orderedItemIds.indices.contains(drag.fromIndex) {
                        _ = await selectWatchlist(id: drag.orderedItemIds[drag.fromIndex])
                    }
                case .manageSheetRow:
                    if drag.orderedItemIds.indices.contains(drag.fromIndex) {
                        watchlistUIState.manageFocusedListId = drag.orderedItemIds[drag.fromIndex]
                    }
                }
            }
            notifyT16StateChanged()
            return
        }

        let moved = drag.orderedItemIds.indices.contains(drag.fromIndex) ? drag.orderedItemIds[drag.fromIndex] : nil
        let act = LoggedAct(log, "end-watchlist-reorder-drag", [
            "what": String(describing: drag.kind), "list": drag.listId, "symbol": drag.kind == .symbolRow ? moved : nil,
            "from": drag.fromIndex, "to": drag.toIndex, "cancelled": cancelled
        ])
        defer { act.end() }
        guard !cancelled, drag.toIndex != drag.fromIndex else {
            notifyT16StateChanged()
            return
        }

        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        switch drag.kind {
        case .symbolRow:
            var reordered = drag.orderedItemIds
            let moved = reordered.remove(at: drag.fromIndex)
            reordered.insert(moved, at: drag.toIndex)
            await act.attempt("arrange symbols") { try await watchlistStore.arrangeSymbols(reordered, inListId: drag.listId) }
        case .pickerListRow:
            watchlistUIState.pickerHighlightedIndex = drag.toIndex
            await act.attempt("move visible list") { try await watchlistStore.moveVisibleList(
                shownIds: drag.orderedItemIds,
                from: drag.fromIndex,
                to: drag.toIndex
            ) }
        case .manageSheetRow:
            await act.attempt("reorder list") { try await watchlistStore.reorderList(id: drag.listId, toIndex: drag.toIndex) }
        }
        await refreshT16UndoAndWatchlists()
    }

    // MARK: - Keyboard Navigation (`Up`/`Down`, `Left`/`Right`, `Option-Up`/`Option-Down`, `Return`, `Delete`, Picker Type-Select)

    @discardableResult
    public func handleWatchlistKeyEvent(_ event: KeyInputEvent) async -> Bool {
        if event.key == .escape {
            if watchlistUIState.reorderDrag != nil {
                await endWatchlistReorderDrag(cancelled: true)
                return true
            }
            if watchlistUIState.columnResize != nil {
                await endWatchlistColumnResize(cancelled: true)
                return true
            }
            if watchlistUIState.columnMoveDrag != nil {
                await endWatchlistColumnMoveOrSort(cancelled: true)
                return true
            }
            if watchlistUIState.renamingTitleListId != nil {
                cancelWatchlistTitleRename()
                return true
            }
            if watchlistUIState.manageRenamingListId != nil {
                cancelManageListsRename()
                return true
            }
            if watchlistUIState.isAddFieldActive {
                closeWatchlistAddSymbolField()
                return true
            }
            return false
        }

        // Add-symbol results popover Enter
        if watchlistUIState.isAddFieldActive && event.key == .return {
            return await commitWatchlistAddSymbol()
        }

        // Popover of Lists (`watchlist.pick`) keyboard handling (`ANSWERS.md`)
        if overlays.popover?.id == WatchlistPickerPopoverViewModel.popoverId,
           !event.modifiers.contains(.command),
           !event.modifiers.contains(.control) {
            guard let snap = (await log.attempt("read the lists") { try await watchlistStore.snapshot() }) else { return false }
            let visible = snap.visibleLists
            guard !visible.isEmpty else { return false }
            let n = visible.count
            let cur = min(max(0, watchlistUIState.pickerHighlightedIndex), n - 1)

            if (event.key == .arrowUp || event.key == .arrowDown) && event.modifiers.contains(.option) {
                let delta = (event.key == .arrowUp) ? -1 : 1
                let dest = cur + delta
                changesOnTheWay.begin(); defer { changesOnTheWay.end() }
                if (0..<n).contains(dest),
                   (await log.attempt("move visible list") { try await watchlistStore.moveVisibleList(shownIds: visible.map(\.id), from: cur, to: dest) }) == true {
                    watchlistUIState.pickerHighlightedIndex = dest
                    await refreshT16UndoAndWatchlists()
                }
                return true
            }
            if event.key == .arrowUp || event.key == .arrowDown {
                let delta = (event.key == .arrowUp) ? -1 : 1
                watchlistUIState.pickerHighlightedIndex = ((cur + delta) % n + n) % n
                notifyT16StateChanged()
                return true
            }
            if event.key == .return {
                _ = await selectWatchlist(id: visible[cur].id)
                return true
            }
            if case .character(let ch) = event.key, ch.count == 1, !event.modifiers.contains(.option) {
                let prefix = ch.lowercased()
                if let matchIdx = visible.firstIndex(where: { $0.name.lowercased().hasPrefix(prefix) }) {
                    watchlistUIState.pickerHighlightedIndex = matchIdx
                    notifyT16StateChanged()
                    return true
                }
            }
            return false
        }

        // Manage Lists sheet `Option-Up` / `Option-Down`
        if overlays.sheet?.id == WatchlistManageSheetViewModel.sheetId {
            if event.modifiers.contains(.option),
               (event.key == .arrowUp || event.key == .arrowDown),
               let focusedId = watchlistUIState.manageFocusedListId {
                let delta = (event.key == .arrowUp) ? -1 : 1
                changesOnTheWay.begin(); defer { changesOnTheWay.end() }
                await log.attempt("move list") { try await watchlistStore.moveList(id: focusedId, by: delta) }
                await refreshT16UndoAndWatchlists()
                return true
            }
            return false
        }

        guard !event.isEditingText,
              overlays.popover == nil,
              overlays.sheet == nil,
              overlays.confirmationAlert == nil,
              !event.modifiers.contains(.command),
              !event.modifiers.contains(.control) else {
            return false
        }

        let vm = await watchlistViewModel()
        guard let listId = vm.listId else { return false }
        let rows = vm.rows
        let selectedSym = markedSymbol
        let curIdx = selectedSym.flatMap { sym in rows.firstIndex(where: { $0.symbol == sym }) } ?? -1

        // `Option-Up` / `Option-Down` moves the selected symbol
        if event.modifiers.contains(.option) && (event.key == .arrowUp || event.key == .arrowDown) {
            guard curIdx >= 0 else { return false }
            let delta = (event.key == .arrowUp) ? -1 : 1
            let dest = curIdx + delta
            if vm.isScannerList {
                if let snap = (await log.attempt("read the lists") { try await watchlistStore.snapshot() }),
                   let list = snap.lists.first(where: { $0.id == listId }),
                   let warning = list.scannerRankDragRefusalNote {
                    await undoStack.postNote(in: .lists, text: warning, kind: .warning)
                    await refreshT16UndoAndWatchlists()
                }
                return true
            }
            if vm.activeSort.isSorted {
                let snap = await log.attempt("read the lists") { try await watchlistStore.snapshot() }
                let list = snap?.lists.first(where: { $0.id == listId })
                let fieldName = vm.activeSort.field.localizedDisplayName(
                    scannerPreset: list?.scannerPreset,
                    isScannerList: vm.isScannerList,
                    using: localizer
                )
                let noteText = localizer.format("watchlist.sortedByNote", fieldName)
                watchlistUIState.sortedDragRefusal = WatchlistSortedRefusalNote(
                    listId: listId,
                    text: noteText,
                    actionButtonTitle: localizer.string("watchlist.myOrder")
                )
                await undoStack.postNote(in: .lists, text: noteText, kind: .info)
                await refreshT16UndoAndWatchlists()
                return true
            }
            guard rows.indices.contains(dest) else { return true }
            var reordered = rows.map(\.symbol)
            let moved = reordered.remove(at: curIdx)
            reordered.insert(moved, at: dest)
            changesOnTheWay.begin(); defer { changesOnTheWay.end() }
            await log.attempt("arrange symbols") { try await watchlistStore.arrangeSymbols(reordered, inListId: listId) }
            await refreshT16UndoAndWatchlists()
            return true
        }

        // `Up` / `Down` chooses a symbol
        if event.key == .arrowUp || event.key == .arrowDown {
            guard !rows.isEmpty else { return false }
            let nextIdx: Int
            if curIdx < 0 {
                nextIdx = 0
            } else {
                let delta = (event.key == .arrowDown) ? 1 : -1
                nextIdx = min(max(0, curIdx + delta), rows.count - 1)
            }
            if overlays.isPeekOpen {
                // The preview walks the list; the page behind it keeps its symbol (`PANEL.md` R4).
                previewWatchlistSymbolInPeek(rows[nextIdx].symbol)
            } else {
                await selectSymbol(rows[nextIdx].symbol)
            }
            return true
        }

        // `Left` / `Right` shows the previous or next list
        if (event.key == .arrowLeft || event.key == .arrowRight) && event.modifiers.isEmpty {
            return await stepVisibleWatchlist(by: event.key == .arrowLeft ? -1 : 1)
        }

        // `Return` opens selected symbol on the Trade page
        if event.key == .return, let selectedSym {
            setDisplayMode(.list, for: .trade)
            await selectSymbol(selectedSym, page: .trade, tradeSubView: .chart)
            return true
        }

        // `Delete` / `Backspace` removes the symbol (or posts fixed-list warning)
        if (event.key == .delete || event.key == .forwardDelete), curIdx >= 0 {
            await removeSymbol(rows[curIdx].symbol, fromWatchlist: listId)
            return true
        }

        return false
    }

    // MARK: - Internal Watchlist Builder Helpers

    internal func currentHeldUnderlyingSymbols() -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for pos in effectivePositions where pos.quantity != 0 {
            let sym = pos.contract.symbol
            if seen.insert(sym).inserted {
                result.append(sym)
            }
        }
        return result
    }

    internal func currentActiveAlertSymbols() -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for rule in alertEngineState.rules where rule.isEnabled {
            if let sym = rule.subject.underlyingSymbol, seen.insert(sym).inserted {
                result.append(sym)
            }
        }
        return result
    }

    /// Symbols for `rawQuery` in the order of `SymbolRanking`: those of the lists, the positions and the orders at once, and what IBKR
    /// finds among them as soon as it has answered.
    public func searchWatchlistCandidates(query rawQuery: String, limit: Int = 8) -> [SymbolSearchMatch] {
        let query = SymbolSearchMatch.normalizeQuery(rawQuery).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return [] }
        var bySymbol: [String: Contract] = [:]
        for contract in Contract.builtInIndices + contractsById.values where contract.kind != .option {
            bySymbol[contract.symbol] = contract
        }
        for symbol in Set(watchlists.flatMap(\.symbols)) where bySymbol[symbol] == nil {
            bySymbol[symbol] = market.knownContract(symbol)
        }
        let known = SymbolRanking.ranked(
            bySymbol.values.map { SymbolSearchMatch(contract: $0) }.sorted { $0.symbol < $1.symbol },
            typed: query, keepsUnmatched: false, symbol: \.symbol, name: \.name
        )
        let symbols = Set(known.map(\.symbol))
        let found = (market.searchReading(rawQuery).value ?? []).filter { !symbols.contains($0.symbol) }
        let ranked = SymbolRanking.ranked(known + found, typed: query, keepsUnmatched: true, symbol: \.symbol, name: \.name)
        return ReturnInField.firstRows(ranked, max(1, limit), typed: rawQuery, pointedAt: addFieldPointedRow, symbol: \.symbol)
    }

    /// What a list says while it has no row: how to fill it, or that the scan is on its way or refused.
    public func emptyText(of list: WatchlistSet) -> String {
        guard let code = list.scannerCode else {
            return localizer.string(list.canEditSymbols ? "watchlist.emptyUser" : "watchlist.emptyAuto")
        }
        switch market.scan(code) {
        case .waiting: return scansAwayNote ?? localizer.string("watchlist.scanWaiting")
        case .refused(let error): return MarketHub.isSilence(error) ? scansAwayNote ?? localizer.string("watchlist.scanWaiting") : refusalSentence(error)
        case .ready: return localizer.string("watchlist.scanEmpty")
        }
    }

    /// What the results of the add field say while they have no row.
    public func addSymbolEmptyText(query: String) -> String {
        guard !query.isEmpty else { return waitingAddsText ?? localizer.string("watchlist.typeSymbolPrompt") }
        switch market.searchReading(query) {
        case .waiting: return localizer.string("watchlist.searchingIB")
        case .refused(let error): return refusalSentence(error)
        case .ready: return localizer.format("watchlist.noMatchQuery", query)
        }
    }

    /// Takes the answers of the scanner lists: the rows with their figures, and the symbols as members of the list.
    internal func takeScannerRows() {
        for code in Set(watchlists.compactMap(\.scannerCode)) {
            guard let rows = market.scan(code).value, watchlistUIState.scannerRowsByCode[code] != rows else { continue }
            watchlistUIState.scannerRowsByCode[code] = rows
            market.track { [weak self] in
                guard let self else { return }
                await log.attempt("refresh scanner symbols") { try await self.watchlistStore.refreshScannerSymbols(scannerCode: code, symbols: rows.map(\.symbol)) }
                await self.refreshT16UndoAndWatchlists()
            }
        }
    }

    private func buildWatchlistViewModel(
        snapshot: WatchlistWorkspaceSnapshot,
        containerWidth: Int?
    ) -> WatchlistViewModel {
        viewModelBuildCount &+= 1
        let width = WatchlistColumnLayout.clampSidebarWidth(containerWidth ?? watchlistUIState.sidebarWidth)
        let heldSymbols = currentHeldUnderlyingSymbols()
        let alertSymbols = currentActiveAlertSymbols()
        let heldSet = Set(heldSymbols)
        let alertSet = Set(alertSymbols)

        let resolvedAll = snapshot.resolvedLists(
            heldSymbols: heldSymbols,
            activeAlertSymbols: alertSymbols
        )
        let visibleLists = resolvedAll.filter { !$0.isHidden }
        let activeList = visibleLists.first(where: { $0.id == snapshot.selectedListId })
            ?? visibleLists.first

        let isFrozen = !connectionState.isConnected && !replayEngine.isReplaying
        let frozenText = isFrozen
            ? frozenLine()
            : nil
        let replayText: String?
        if replayEngine.isReplaying {
            let m = replayEngine.moment
            if localizer.clock.isDefault {
                let dayShort = WorkspaceDayNames(language: localizer.language).translated(m.calendarDate.shortLabel)
                replayText = localizer.format("watchlist.replayAsOf", dayShort, KeelFormat.timeOfDay(minute: m.calendarMinuteET))
            } else {
                let localWall = localizer.clock.wallTime(of: m.timestamp)
                let dayShort = WorkspaceDayNames(language: localizer.language).date(localWall.date)
                replayText = localizer.format("time.watchlist.replayAsOf", dayShort, localizer.formattedTimeWithZone(of: m.timestamp))
            }
        } else {
            replayText = nil
        }

        let pickerOpen = (overlays.popover?.id == WatchlistPickerPopoverViewModel.popoverId)
        let addPopOpen = (overlays.popover?.id == WatchlistAddResultsPopoverViewModel.popoverId)
        let manageOpen = (overlays.sheet?.id == WatchlistManageSheetViewModel.sheetId)
        let animDuration = reduceMotion ? 0.0 : WatchlistReorderDragSession.standardMakeRoomDurationSeconds

        let pickerVM = buildPickerPopover(
            visibleLists: visibleLists,
            activeListId: activeList?.id,
            isOpen: pickerOpen,
            animDuration: animDuration
        )
        let manageVM = buildManageSheet(
            allLists: resolvedAll,
            isOpen: manageOpen,
            animDuration: animDuration
        )

        guard let list = activeList else {
            let resolvedCols = snapshot.columnLayout.resolved(forContainerWidth: width, activeSortField: .myOrder)
            return WatchlistViewModel(
                containerWidth: width,
                listId: nil,
                listName: localizer.string("watchlist.noLists"),
                isAutomaticList: false,
                isScannerList: false,
                showsIBScannerTag: false,
                ibScannerTagTooltip: nil,
                showsTitlePullDown: true,
                isPickerPopoverOpen: pickerOpen,
                titlePullDownTooltip: localizer.string("watchlist.showAnotherListTip"),
                titleContextMenuItems: [],
                isPlusButtonEnabled: false,
                plusButtonTooltip: "",
                plusButtonDisabledReason: localizer.string("watchlist.makeListFirst"),
                isRenamingInTitle: false,
                titleRenameText: "",
                isAddingInTitle: false,
                addPlaceholderText: "",
                addQueryText: "",
                resolvedColumnLayout: resolvedCols,
                columnHeaders: [],
                columnHeaderContextMenuItems: [],
                activeSort: WatchlistSortState(),
                rows: [],
                isEmpty: true,
                emptyText: localizer.string("watchlist.emptyAuto"),
                isFrozen: isFrozen,
                frozenText: frozenText,
                isReplaying: replayEngine.isReplaying,
                replayText: replayText,
                isOrderHeldOverlayVisible: false,
                orderHeldOverlayText: localizer.string("watchlist.orderHeldOverlay"),
                makeRoomAnimationDurationSeconds: animDuration,
                sortedDragRefusalNote: nil,
                pickerPopover: pickerVM,
                addResultsPopover: buildAddPopover(snapshot: snapshot, isOpen: false),
                manageListsSheet: manageVM
            )
        }

        let sortState = snapshot.sortState(forListId: list.id)
        let activeLayout: WatchlistColumnLayout
        if let resizeSession = watchlistUIState.columnResize {
            activeLayout = snapshot.columnLayout.settingWidth(resizeSession.currentWidth, for: resizeSession.column)
        } else {
            activeLayout = snapshot.columnLayout
        }
        let resolvedCols = activeLayout.resolved(
            forContainerWidth: width,
            activeSortField: sortState.field
        )

        let scannerPreset = list.scannerPreset
        let scannerRows: [ScannerRow]
        if let code = list.scannerCode {
            scannerRows = watchlistUIState.scannerRowsByCode[code] ?? []
        } else {
            scannerRows = []
        }
        let scannerRowBySym = Dictionary(scannerRows.map { ($0.symbol, $0) }) { first, _ in first }

        let tickNow = flashClock
        if connectionState.isConnected && !replayEngine.isReplaying {
            for sym in list.symbols {
                if let last = equityOrIndexQuote(forSymbol: sym)?.last {
                    if let prev = watchlistUIState.lastSeenPriceBySymbol[sym], abs(last - prev) >= 1e-9 {
                        watchlistUIState.flashDirectionBySymbol[sym] = (last > prev) ? 1 : -1
                        watchlistUIState.flashTickBySymbol[sym] = tickNow
                    }
                    watchlistUIState.lastSeenPriceBySymbol[sym] = last
                }
            }
        }

        // Sort or apply pointer-hover held order
        let orderedSymbols = arrangeDisplaySymbols(
            baseSymbols: list.symbols,
            listId: list.id,
            isScanner: list.isScanner,
            sortState: sortState,
            scannerRowBySymbol: scannerRowBySym
        )

        let symDrag = (watchlistUIState.reorderDrag?.kind == .symbolRow && watchlistUIState.reorderDrag?.listId == list.id)
            ? watchlistUIState.reorderDrag
            : nil
        let selectedSym = markedSymbol
        let userEditableTargets = resolvedAll.filter { $0.canEditSymbols && $0.id != list.id }

        let rowVMs: [WatchlistSymbolRowViewModel] = orderedSymbols.enumerated().map { idx, sym in
            let q = equityOrIndexQuote(forSymbol: sym)
            let contract = knownContract(forSymbol: sym)
            let dp = KeelFormat.priceDecimals(q?.shownPrice)
            let flashDir = isFlashing(since: watchlistUIState.flashTickBySymbol[sym], at: tickNow)
                ? (watchlistUIState.flashDirectionBySymbol[sym] ?? 0)
                : 0
            let isHeld = heldSet.contains(sym)
            let hasAlert = alertSet.contains(sym)
            let hasParked = parkedOrderDraftsByKey.values.contains { $0.contract.symbol == sym }

            let cells: [WatchlistRowCellViewModel] = resolvedCols.visibleColumns.dropFirst().map { col in
                if col == .change, let preset = scannerPreset, preset.usesScannerFigureColumn {
                    let figText = preset.figure(of: q, fallback: scannerRowBySym[sym]?.metricValue).flatMap { preset.formatScannerFigure($0) }
                        ?? KeelFormat.emDash
                    return WatchlistRowCellViewModel(
                        id: col,
                        text: figText,
                        isScannerFigure: true,
                        tone: .neutral,
                        colorRole: .neutral,
                        flashDirection: 0
                    )
                }
                switch col {
                case .last:
                    let txt = q?.shownPrice.map { KeelFormat.price($0) } ?? KeelFormat.emDash
                    return WatchlistRowCellViewModel(
                        id: col,
                        text: txt,
                        isScannerFigure: false,
                        tone: .neutral,
                        colorRole: .neutral,
                        flashDirection: flashDir
                    )
                case .change:
                    let chg = q?.change
                    let tone = SemanticValueTone.forSignedNumber(chg, decimals: dp)
                    return WatchlistRowCellViewModel(
                        id: col,
                        text: chg.map { KeelFormat.priceChange($0, of: q?.last) } ?? (q?.closeWithoutTrade == nil ? "" : KeelFormat.emDash),
                        isScannerFigure: false,
                        tone: tone,
                        colorRole: tone.colorRole(riseAndFall: settings.riseAndFall),
                        flashDirection: 0
                    )
                case .changePercent:
                    let pct = q?.changePercent
                    let tone = SemanticValueTone.forSignedNumber(pct)
                    return WatchlistRowCellViewModel(
                        id: col,
                        text: pct.map { KeelFormat.percent($0, decimals: 2) } ?? (q?.closeWithoutTrade == nil ? "" : KeelFormat.emDash),
                        isScannerFigure: false,
                        tone: tone,
                        colorRole: tone.colorRole(riseAndFall: settings.riseAndFall),
                        flashDirection: 0
                    )
                case .symbol:
                    return WatchlistRowCellViewModel(
                        id: col,
                        text: sym,
                        isScannerFigure: false,
                        tone: .neutral,
                        colorRole: .neutral,
                        flashDirection: 0
                    )
                }
            }

            return WatchlistSymbolRowViewModel(
                id: "wl-r-\(list.id)-\(sym)",
                symbol: sym,
                companyName: companyName(forSymbol: sym),
                refusalText: refusal(ofSymbol: sym),
                index: idx,
                isSelected: selectedSym == sym,
                isHeld: isHeld,
                heldDotTooltip: isHeld ? localizer.format("watchlist.youHoldTip", sym) : nil,
                hasActiveAlert: hasAlert,
                alertBellTooltip: hasAlert ? localizer.format("watchlist.alertSetTip", sym) : nil,
                hasParkedDraft: hasParked,
                isDelayed: q?.feedKind.isDelayed == true,
                isFrozen: isFrozen || q?.feedKind.isFrozen == true,
                isLiftedForDrag: symDrag?.hasExceededThreshold == true && symDrag?.fromIndex == idx,
                dragTranslationY: symDrag?.translationY(forRowAt: idx) ?? 0.0,
                cells: cells,
                contextMenuItems: buildSymbolRowContextMenu(
                    list: list,
                    symbol: sym,
                    contract: contract,
                    otherUserLists: userEditableTargets
                )
            )
        }

        // Column Headers (real accessible buttons reading active sort order, `ANSWERS.md`)
        let headers = buildColumnHeaders(
            list: list,
            resolvedCols: resolvedCols,
            sortState: sortState
        )
        let isCustomCols = !snapshot.columnLayout.isDefault
        let headMenu = [
            ContextMenuItemSpec(
                id: "resetColumns",
                title: localizer.string("watchlist.resetColumns"),
                isEnabled: isCustomCols,
                disabledReason: isCustomCols ? nil : localizer.string("watchlist.columnsDefaultReason")
            )
        ]

        let isRenaming = (watchlistUIState.renamingTitleListId == list.id)
        let isAdding = !isRenaming && watchlistUIState.isAddFieldActive && list.canEditSymbols
        let isFixed = !list.canEditSymbols
        let isHoldingOrder = movesByItself(sortState.field, isScanner: list.isScanner)
            && watchlistUIState.isPointerOverRows
            && (watchlistUIState.heldSymbolOrderByListId[list.id] != nil)
        let refusal = (watchlistUIState.sortedDragRefusal?.listId == list.id && sortState.isSorted)
            ? watchlistUIState.sortedDragRefusal
            : nil

        let displayListName = list.localizedDisplayName(using: localizer)
        let ibTip: String?
        if let code = list.scannerCode {
            let sName = scannerName(code: code)
            ibTip = localizer.format("watchlist.scannerTopTip", "\(phraseBook.scanner)", "\(sName)")
        } else {
            ibTip = nil
        }

        return WatchlistViewModel(
            containerWidth: width,
            listId: list.id,
            listName: displayListName,
            isAutomaticList: list.isAutomatic,
            isScannerList: list.isScanner,
            showsIBScannerTag: list.isScanner,
            ibScannerTagTooltip: ibTip,
            showsTitlePullDown: !isRenaming && !isAdding,
            isPickerPopoverOpen: pickerOpen,
            titlePullDownTooltip: pickerOpen ? "" : localizer.string("watchlist.showAnotherListTip"),
            titleContextMenuItems: buildSingleListContextMenu(list),
            isPlusButtonEnabled: !isFixed,
            plusButtonTooltip: isFixed ? "" : localizer.format("watchlist.addSymbolToTip", displayListName),
            plusButtonDisabledReason: list.fillReason.map(explained),
            isRenamingInTitle: isRenaming,
            titleRenameText: watchlistUIState.titleRenameText,
            isAddingInTitle: isAdding,
            addPlaceholderText: localizer.format("watchlist.addHint", displayListName),
            addQueryText: watchlistUIState.addQuery,
            resolvedColumnLayout: resolvedCols,
            columnHeaders: headers,
            columnHeaderContextMenuItems: headMenu,
            activeSort: sortState,
            rows: rowVMs,
            isEmpty: rowVMs.isEmpty,
            emptyText: emptyText(of: list),
            isFrozen: isFrozen,
            frozenText: frozenText,
            isReplaying: replayEngine.isReplaying,
            replayText: replayText,
            isOrderHeldOverlayVisible: isHoldingOrder,
            orderHeldOverlayText: localizer.string("watchlist.orderHeldOverlay"),
            makeRoomAnimationDurationSeconds: animDuration,
            sortedDragRefusalNote: refusal,
            pickerPopover: pickerVM,
            addResultsPopover: buildAddPopover(snapshot: snapshot, isOpen: addPopOpen),
            manageListsSheet: manageVM
        )
    }

    /// An order that changes with the market: a live number, or IBKR's ranks, which are asked for every minute.
    private func movesByItself(_ field: WatchlistSortField, isScanner: Bool) -> Bool {
        field.isLiveNumeric || (field == .myOrder && isScanner)
    }

    func arrangeDisplaySymbols(
        baseSymbols: [String],
        listId: String,
        isScanner: Bool,
        sortState: WatchlistSortState,
        scannerRowBySymbol: [String: ScannerRow]
    ) -> [String] {
        if movesByItself(sortState.field, isScanner: isScanner),
           watchlistUIState.isPointerOverRows,
           let held = watchlistUIState.heldSymbolOrderByListId[listId],
           !held.isEmpty {
            return PortfolioCalculator.keepOrder(previousIds: held, rows: baseSymbols, idOf: { $0 })
        }

        guard sortState.field != .myOrder else {
            return baseSymbols
        }

        let dir = sortState.ascending ? 1 : -1
        let preset = WatchlistScannerPreset.preset(forScannerCode: scannerRowBySymbol.values.first?.scannerCode)
        return baseSymbols.enumerated().sorted { lhs, rhs in
            if sortState.field == .symbol {
                if lhs.element != rhs.element {
                    return sortState.ascending ? (lhs.element < rhs.element) : (lhs.element > rhs.element)
                }
                return lhs.offset < rhs.offset
            }
            let lv = numericSortKey(symbol: lhs.element, field: sortState.field, scannerRowBySymbol: scannerRowBySymbol, preset: preset)
            let rv = numericSortKey(symbol: rhs.element, field: sortState.field, scannerRowBySymbol: scannerRowBySymbol, preset: preset)
            if lv != rv {
                // What is not known stands at the end, whichever way the column is sorted (`A92`).
                let missing = -Double.greatestFiniteMagnitude
                if lv == missing || rv == missing { return rv == missing }
                return dir > 0 ? (lv < rv) : (lv > rv)
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private func numericSortKey(
        symbol: String,
        field: WatchlistSortField,
        scannerRowBySymbol: [String: ScannerRow],
        preset: WatchlistScannerPreset?
    ) -> Double {
        if field == .scannerFigure {
            return preset?.figure(of: equityOrIndexQuote(forSymbol: symbol), fallback: scannerRowBySymbol[symbol]?.metricValue)
                ?? -Double.greatestFiniteMagnitude
        }
        guard let q = equityOrIndexQuote(forSymbol: symbol) else {
            return -Double.greatestFiniteMagnitude
        }
        switch field {
        case .last:
            return q.shownPrice ?? -Double.greatestFiniteMagnitude
        case .change:
            return q.change ?? -Double.greatestFiniteMagnitude
        case .changePercent:
            return q.changePercent ?? -Double.greatestFiniteMagnitude
        case .myOrder, .symbol, .scannerFigure:
            return 0.0
        }
    }

    private func buildColumnHeaders(
        list: WatchlistSet,
        resolvedCols: WatchlistResolvedColumnLayout,
        sortState: WatchlistSortState
    ) -> [WatchlistColumnHeaderViewModel] {
        let preset = list.scannerPreset
        let resize = watchlistUIState.columnResize
        let moveDrag = watchlistUIState.columnMoveDrag

        return resolvedCols.visibleColumns.enumerated().map { idx, col in
            let usesFig = (col == .change) && (preset?.usesScannerFigureColumn == true)
            let effectiveField: WatchlistSortField
            let label: String
            if usesFig, let customHead = preset?.localizedFigureHeader(using: localizer) {
                effectiveField = .scannerFigure
                label = customHead
            } else {
                label = col.localizedLabel(using: localizer)
                switch col {
                case .symbol: effectiveField = .symbol
                case .last: effectiveField = .last
                case .change: effectiveField = .change
                case .changePercent: effectiveField = .changePercent
                }
            }

            let isSorting = (sortState.field == effectiveField)
            let arrowDir: SortDirection? = isSorting ? (sortState.ascending ? .ascending : .descending) : nil
            let fieldSpokenName = effectiveField.localizedDisplayName(
                scannerPreset: preset,
                isScannerList: list.isScanner,
                using: localizer
            )
            let resetOrderName = WatchlistSortField.myOrder.localizedDisplayName(
                scannerPreset: preset,
                isScannerList: list.isScanner,
                using: localizer
            )

            let tooltip: String
            if resize != nil || (moveDrag?.hasExceededThreshold == true) {
                tooltip = ""
            } else if isSorting {
                if sortState.ascending == effectiveField.firstClickAscending {
                    tooltip = localizer.string("watchlist.turnOrderRoundTip")
                } else {
                    tooltip = localizer.format("watchlist.backToOrderTip", resetOrderName)
                }
            } else {
                tooltip = localizer.format("watchlist.sortByFieldTip", fieldSpokenName)
            }

            let a11yLabel: String
            if isSorting {
                if effectiveField == .symbol {
                    let key = sortState.ascending ? "watchlist.a11ySortAToZ" : "watchlist.a11ySortZToA"
                    a11yLabel = localizer.format(key, fieldSpokenName)
                } else {
                    let key = sortState.ascending ? "watchlist.a11ySortSmallestFirst" : "watchlist.a11ySortLargestFirst"
                    a11yLabel = localizer.format(key, fieldSpokenName)
                }
            } else {
                a11yLabel = fieldSpokenName
            }

            let isSizingThis = (resize?.column == col)
            let isMovingThis = (moveDrag?.hasExceededThreshold == true && moveDrag?.column == col)

            return WatchlistColumnHeaderViewModel(
                id: col,
                label: label,
                width: resolvedCols.widthsByColumn[col] ?? col.defaultWidth,
                effectiveSortField: effectiveField,
                isSorting: isSorting,
                isBold: isSorting,
                sortArrowDirection: arrowDir,
                isNumeric: idx > 0,
                hasLeftResizeGrip: idx > 0,
                isResizeActive: isSizingThis,
                resizeBadgeText: isSizingThis ? resize?.badgeText : nil,
                isDragMoveSource: isMovingThis,
                tooltip: tooltip,
                accessibilityLabel: a11yLabel
            )
        }
    }

    private func buildSingleListContextMenu(_ list: WatchlistSet) -> [ContextMenuItemSpec] {
        // `ANSWERS.md`: A right click on the name or on a row of the popover has that list's own commands and NO others!
        if list.isAutomatic {
            return [
                ContextMenuItemSpec(
                    id: "hideList-\(list.id)",
                    title: localizer.string("watchlist.hideList")
                )
            ]
        }
        return [
            ContextMenuItemSpec(
                id: "rename-\(list.id)",
                title: localizer.string("watchlist.rename")
            ),
            ContextMenuItemSpec(
                id: "deleteList-\(list.id)",
                title: localizer.string("watchlist.deleteList"),
                isDestructive: true
            )
        ]
    }

    private func buildSymbolRowContextMenu(
        list: WatchlistSet,
        symbol: String,
        contract: Contract?,
        otherUserLists: [WatchlistSet]
    ) -> [ContextMenuItemSpec] {
        // `ANSWERS.md`: No sort commands, no Move Up / Move Down!
        let isIndex = (contract?.kind == .index)
        let idxWhy = phraseBook.indexNotTradable
        let gate = currentTradeGate(forSymbol: symbol)
        let isFixed = !list.canEditSymbols
        let moveLabel = isFixed ? localizer.string("watchlist.addToList") : localizer.string("watchlist.moveToList")

        return [
            ContextMenuItemSpec(id: "openCharts-\(symbol)", title: localizer.string("watchlist.openInCharts")),
            ContextMenuItemSpec(
                id: "optionChain-\(symbol)",
                title: localizer.string("watchlist.optionChain"),
                isEnabled: !isIndex,
                disabledReason: isIndex ? phraseBook.indexHasNoChain(of: contract?.proxyETFSymbol) : nil
            ),
            ContextMenuItemSpec(
                id: "buy-\(symbol)",
                title: localizer.string("watchlist.buyEllipsis"),
                isEnabled: !isIndex && gate.isAllowed,
                disabledReason: isIndex ? idxWhy : (gate.isAllowed ? nil : gate.reason)
            ),
            ContextMenuItemSpec(
                id: "sell-\(symbol)",
                title: localizer.string("watchlist.sellEllipsis"),
                isEnabled: !isIndex && gate.isAllowed,
                disabledReason: isIndex ? idxWhy : (gate.isAllowed ? nil : gate.reason)
            ),
            ContextMenuItemSpec(
                id: "alert-\(symbol)",
                title: localizer.string("watchlist.addAlertEllipsis"),
                isEnabled: !isIndex || settings.alertConfiguration.allowIndexAlerts,
                disabledReason: isIndex ? phraseBook.indexNoAlerts : nil
            ),
            ContextMenuItemSpec(
                id: "moveToList-\(symbol)",
                title: moveLabel,
                isEnabled: !otherUserLists.isEmpty,
                disabledReason: otherUserLists.isEmpty ? localizer.string("watchlist.makeOwnListFirst") : nil
            ),
            ContextMenuItemSpec(
                id: "removeFromList-\(symbol)",
                title: localizer.string("watchlist.removeFromList"),
                isEnabled: !isFixed,
                disabledReason: isFixed ? list.fillReason.map(explained) : nil
            )
        ]
    }

    private func buildPickerPopover(
        visibleLists: [WatchlistSet],
        activeListId: String?,
        isOpen: Bool,
        animDuration: Double
    ) -> WatchlistPickerPopoverViewModel {
        let count = visibleLists.count
        let scrolls = count > WatchlistPickerPopoverViewModel.maxUnscrolledRows
        let slots = scrolls
            ? WatchlistPickerPopoverViewModel.scrolledVisibleRowSlots
            : Double(count)
        let viewportH = slots * WatchlistPickerPopoverViewModel.rowHeightPoints
        let pkDrag = (watchlistUIState.reorderDrag?.kind == .pickerListRow) ? watchlistUIState.reorderDrag : nil
        let hi = min(max(0, watchlistUIState.pickerHighlightedIndex), max(0, count - 1))

        let rows: [WatchlistPickerRowViewModel] = visibleLists.enumerated().map { idx, l in
            let isCur = (l.id == activeListId)
            return WatchlistPickerRowViewModel(
                id: l.id,
                name: l.localizedDisplayName(using: localizer),
                symbolCount: l.symbols.count,
                symbolCountText: String(l.symbols.count),
                isCurrent: isCur,
                showsCheckmark: isCur,
                showsIBScannerTag: l.isScanner,
                isHighlighted: pkDrag == nil && idx == hi,
                isLiftedForDrag: pkDrag?.hasExceededThreshold == true && pkDrag?.fromIndex == idx,
                dragTranslationY: pkDrag?.translationY(forRowAt: idx) ?? 0.0,
                contextMenuItems: buildSingleListContextMenu(l)
            )
        }

        let scannerPresets = WatchlistScannerPreset.allCases.map { preset in
            WatchlistScannerMenuOption(preset: preset, title: preset.localizedDisplayName(using: localizer))
        }

        return WatchlistPickerPopoverViewModel(
            isOpen: isOpen,
            widthPoints: WatchlistPickerPopoverViewModel.widthPoints,
            rowHeightPoints: WatchlistPickerPopoverViewModel.rowHeightPoints,
            visibleRowSlots: slots,
            listViewportHeightPoints: viewportH,
            scrollsVertically: scrolls,
            initialScrollTargetListId: activeListId,
            rows: rows,
            newListTitle: localizer.string("watchlist.newList"),
            newScannerListTitle: localizer.string("watchlist.newScannerList"),
            scannerPresets: scannerPresets,
            manageListsTitle: localizer.string("watchlist.manageLists"),
            makeRoomAnimationDurationSeconds: animDuration
        )
    }

    private func buildAddPopover(
        snapshot: WatchlistWorkspaceSnapshot,
        isOpen: Bool
    ) -> WatchlistAddResultsPopoverViewModel {
        let current = snapshot.lists.first(where: { $0.id == snapshot.selectedListId })
        let target = (current?.canEditSymbols == true ? current : nil)
            ?? snapshot.lists.first(where: { $0.canEditSymbols && !$0.isHidden })
        let targetName = target?.localizedDisplayName(using: localizer)
        let q = watchlistUIState.addQuery.trimmingCharacters(in: .whitespacesAndNewlines)

        guard isOpen else {
            return WatchlistAddResultsPopoverViewModel(
                isOpen: false,
                targetListId: target?.id,
                targetListName: targetName,
                query: q,
                rows: [],
                isEmpty: true,
                emptyText: localizer.string("watchlist.typeSymbolPrompt")
            )
        }

        let matches = searchWatchlistCandidates(query: q, limit: 8)
        let highlighted = highlightedAddCandidate(matches, query: q, target: target)
        let rows: [WatchlistAddCandidateRowViewModel] = matches.map { m in
            let already = (target?.symbols.contains(m.symbol) == true)
            let kindLabel: String
            switch m.kind {
            case .stock: kindLabel = localizer.string("watchlist.kind.stock")
            case .etf: kindLabel = "ETF"
            case .index: kindLabel = localizer.string("watchlist.kind.index")
            case .option: kindLabel = localizer.string("watchlist.kind.option")
            }
            return WatchlistAddCandidateRowViewModel(
                id: "wl-a-\(m.symbol)",
                symbol: m.symbol,
                displayName: already ? localizer.format("watchlist.alreadyInList", targetName ?? "") : m.name,
                assetKindLabel: kindLabel,
                isAlreadyInTargetList: already,
                isHighlighted: m.symbol == highlighted,
                tooltip: already ? nil : localizer.format("watchlist.addMatchToTip", m.symbol, targetName ?? "")
            )
        }

        let emptyText = addSymbolEmptyText(query: q)

        return WatchlistAddResultsPopoverViewModel(
            isOpen: true,
            targetListId: target?.id,
            targetListName: targetName,
            query: q,
            rows: rows,
            isEmpty: rows.isEmpty,
            emptyText: emptyText
        )
    }

    private func buildManageSheet(
        allLists: [WatchlistSet],
        isOpen: Bool,
        animDuration: Double
    ) -> WatchlistManageSheetViewModel {
        let mgDrag = (watchlistUIState.reorderDrag?.kind == .manageSheetRow) ? watchlistUIState.reorderDrag : nil
        let rows: [WatchlistManageRowViewModel] = allLists.enumerated().map { idx, l in
            let isRenaming = (watchlistUIState.manageRenamingListId == l.id)
            let display = l.localizedDisplayName(using: localizer)
            return WatchlistManageRowViewModel(
                id: l.id,
                displayName: l.localizedManageListsTitle(using: localizer),
                rawName: display,
                symbolCountText: String(l.symbols.count),
                isAutomatic: l.isAutomatic,
                isScanner: l.isScanner,
                isHidden: l.isHidden,
                visibilityStatusText: l.isHidden ? localizer.string("watchlist.hidden") : localizer.string("watchlist.shown"),
                visibilitySwitchTooltip: explained("\(l.isHidden ? "Show" : "Hide") \(display)"),
                canRename: l.canRename,
                canDelete: l.canDelete,
                isFocused: watchlistUIState.manageFocusedListId == l.id,
                isRenaming: isRenaming,
                renameText: isRenaming ? watchlistUIState.manageRenameText : l.localizedDisplayName(using: localizer),
                isLiftedForDrag: mgDrag?.hasExceededThreshold == true && mgDrag?.fromIndex == idx,
                dragTranslationY: mgDrag?.translationY(forRowAt: idx) ?? 0.0
            )
        }
        return WatchlistManageSheetViewModel(
            isOpen: isOpen,
            rows: rows,
            makeRoomAnimationDurationSeconds: animDuration
        )
    }
}

/// How the lists are sorted and which columns they show. A view that draws them compares it to see that something changed.
public struct WatchlistArrangement: Sendable, Hashable {
    public let columnLayout: WatchlistColumnLayout
    public let sortByListId: [String: WatchlistSortState]

    public init(_ snapshot: WatchlistWorkspaceSnapshot = WatchlistWorkspaceSnapshot()) {
        columnLayout = snapshot.columnLayout
        sortByListId = snapshot.sortByListId
    }
}
