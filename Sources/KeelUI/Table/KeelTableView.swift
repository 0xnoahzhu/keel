import AppKit

/// Shared programmatic AppKit table for Positions, Orders, Fills, Cancelled, Watchlists/Scanners, Option Chains, and Notifications (`A13` item 3).
///
/// Features:
/// - Column model with bounded edge resizing (`.trailing` or `.leading`, double-click reset to `defaultWidth`), column drag-reordering (`> 4 pt`, `Esc` revert, `Symbol` pinned leading), and right-click header context menu.
/// - Sticky header (`28 pt`, or `topToolbarCoverHeight + 28 pt` = `80 pt` pocket under a floating toolbar) with accessible button column heads and 3-click sort cycle.
/// - Groups with day/section banners, collapsible disclosure, and per-group subtotals.
/// - Single/multi-selection (`focused` accent fill vs `unfocused` grey fill), keyboard navigation (`↑`/`↓`/`Home`/`End`/`Return`/`Space`/`Delete`, `⌥↑`/`⌥↓` row reorder), and row drag-reorder (`> 4 pt` lift, `0.16 s` room, `Esc` revert).
/// - Trailing row action buttons revealed while pointing at a row (or when selected), pointer-hover freeze callback, optional `"Order held while you point"` floating bottom pill, and sticky totals footer.
public final class KeelTableView: KeelGroundView, KeelThemeable {
    // MARK: - Public Data & Configuration

    public var columns: [KeelTableColumn] {
        didSet {
            if !isApplyingInteractiveResize {
                hasUserResizedColumns = false
            }
            syncColumnPinnedIndices()
            relayoutTable()
        }
    }

    public var entries: [KeelTableEntry] {
        didSet {
            reconcileSelection()
            relayoutTable()
        }
    }

    public var sortState: KeelTableSortState? {
        didSet {
            headerView.needsDisplay = true
        }
    }

    public var footer: KeelTableFooter? {
        didSet {
            relayoutTable()
        }
    }

    /// Optional floating bottom pill (e.g. `"Order held while you point"`, `ANSWERS.md`, `watchlist.css` `.wl-heldl`).
    public var bottomOverlayNoticeText: String? {
        didSet {
            bodyDocumentView.needsDisplay = true
            needsDisplay = true
        }
    }

    public var emptyStateView: KeelEmptyStateView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let emptyStateView {
                emptyStateView.theme = theme
                addSubview(emptyStateView)
            }
            relayoutTable()
        }
    }

    /// Height of floating toolbar cover above the sticky header (`0` inside an already-offset pane, `52` for full-bleed `R9` scroll pocket = `80 pt`).
    public var topToolbarCoverHeight: CGFloat {
        didSet { relayoutTable() }
    }

    public var rowHeight: CGFloat {
        didSet { relayoutTable() }
    }

    public var usesAlternatingRowBackgrounds: Bool {
        didSet { bodyDocumentView.needsDisplay = true }
    }

    public var allowsColumnReordering: Bool {
        didSet { syncColumnPinnedIndices() }
    }

    public var allowsRowReordering: Bool {
        didSet { bodyDocumentView.needsDisplay = true }
    }

    public var allowsMultipleSelection: Bool = false

    public var selectedRowIds: Set<String> = [] {
        didSet { bodyDocumentView.needsDisplay = true }
    }

    public var primarySelectedRowId: String? {
        didSet { bodyDocumentView.needsDisplay = true }
    }

    /// Controls whether the table renders selection in focused (`--sel-row` accent) or unfocused (`--sel-row-dim` grey) style when windowless.
    public var isSelectionEmphasizedOverride: Bool? {
        didSet { bodyDocumentView.needsDisplay = true }
    }

    public private(set) var hoveredRowId: String? {
        didSet {
            if oldValue != hoveredRowId {
                bodyDocumentView.needsDisplay = true
            }
        }
    }

    public var theme: KeelTheme {
        didSet {
            columnReorderController.theme = theme
            rowReorderController.theme = theme
            emptyStateView?.theme = theme
            headerView.needsDisplay = true
            bodyDocumentView.needsDisplay = true
            footerView.needsDisplay = true
            needsDisplay = true
        }
    }

    // MARK: - Interaction Callbacks

    public var onSortChanged: ((KeelTableSortState?) -> Void)?
    public var onColumnWidthChanged: ((_ columnId: String, _ newWidth: CGFloat) -> Void)?
    public var onColumnsReordered: ((_ fromIndex: Int, _ toIndex: Int) -> Void)?
    public var onHeaderContextMenu: ((_ pointInTable: CGPoint) -> Void)?

    public var onSelectionChanged: ((_ selectedIds: Set<String>, _ primaryId: String?) -> Void)?
    public var onRowActivated: ((_ rowId: String) -> Void)?
    public var onQuickLookRequested: ((_ rowId: String) -> Void)?
    public var onDeleteRequested: ((_ selectedIds: Set<String>) -> Void)?
    public var onRowActionTriggered: ((_ rowId: String, _ actionId: String) -> Void)?
    public var onRowTagClicked: ((_ rowId: String, _ columnId: String) -> Void)?
    public var onRowContextMenu: ((_ rowId: String, _ pointInTable: CGPoint) -> Void)?
    public var onGroupToggleExpanded: ((_ groupId: String) -> Void)?
    public var onPointerHoverChanged: ((_ isPointerInsideRows: Bool) -> Void)?

    public var canReorderRowsProvider: (() -> Bool)? {
        get { rowReorderController.canReorderProvider }
        set { rowReorderController.canReorderProvider = newValue }
    }
    public var onRowReorderRefused: (() -> Void)? {
        get { rowReorderController.onReorderRefused }
        set { rowReorderController.onReorderRefused = newValue }
    }
    public var onRowReordered: ((_ fromRowIndex: Int, _ toRowIndex: Int) -> Void)?

    // MARK: - Controllers & Subviews

    public let columnReorderController: KeelReorderController
    public let rowReorderController: KeelReorderController

    private let headerView = TableHeaderSurfaceView()
    private let scrollView = KeelScrollView()
    private let bodyDocumentView = TableBodyDocumentView()
    private let footerView = TableFooterSurfaceView()

    fileprivate struct ActiveColumnResize {
        let columnIndex: Int
        let pressedHeadColumnId: String?
        let startPointerX: CGFloat
        let initialRects: [CGRect]
        let initialWidths: [CGFloat]
        let previousHadUserResized: Bool
        let availableWidth: CGFloat
        let initiallyOverflowed: Bool
        let edge: KeelColumnResizeEdge
        var hasExceededThreshold: Bool = false
    }
    fileprivate var activeColumnResize: ActiveColumnResize?
    fileprivate var hasUserResizedColumns = false
    fileprivate var isApplyingInteractiveResize = false
    fileprivate var hoveredActionKey: (rowId: String, actionId: String)?
    fileprivate var entryYFrames: [CGRect] = []
    fileprivate var resolvedColumnRects: [CGRect] = []

    public init(
        columns: [KeelTableColumn],
        entries: [KeelTableEntry] = [],
        sortState: KeelTableSortState? = nil,
        footer: KeelTableFooter? = nil,
        topToolbarCoverHeight: CGFloat = 0,
        rowHeight: CGFloat = KeelMetrics.tableRowHeight,
        usesAlternatingRowBackgrounds: Bool = false,
        allowsColumnReordering: Bool = true,
        allowsRowReordering: Bool = false,
        theme: KeelTheme = .default
    ) {
        self.columns = columns
        self.entries = entries
        self.sortState = sortState
        self.footer = footer
        self.topToolbarCoverHeight = topToolbarCoverHeight
        self.rowHeight = rowHeight
        self.usesAlternatingRowBackgrounds = usesAlternatingRowBackgrounds
        self.allowsColumnReordering = allowsColumnReordering
        self.allowsRowReordering = allowsRowReordering
        self.theme = theme
        self.columnReorderController = KeelReorderController(axis: .horizontal, theme: theme)
        self.rowReorderController = KeelReorderController(axis: .vertical, theme: theme)
        super.init(frame: .zero)
        setupViews()
        syncColumnPinnedIndices()
        wireReorderControllers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }
    override public var acceptsFirstResponder: Bool { true }

    private func setupViews() {
        headerView.owner = self
        bodyDocumentView.owner = self
        footerView.owner = self

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.documentView = bodyDocumentView

        addSubview(scrollView)
        addSubview(headerView)
        addSubview(footerView)

        setAccessibilityElement(true)
        setAccessibilityRole(.table)
    }

    private func syncColumnPinnedIndices() {
        var pinned = Set<Int>()
        for (idx, col) in columns.enumerated() where col.isPinnedLeading {
            pinned.insert(idx)
        }
        columnReorderController.pinnedIndices = pinned
    }

    private func wireReorderControllers() {
        columnReorderController.canReorderProvider = { [weak self] in
            self?.allowsColumnReordering ?? false
        }
        columnReorderController.onStateChanged = { [weak self] _ in
            self?.headerView.needsDisplay = true
            self?.bodyDocumentView.needsDisplay = true
        }
        columnReorderController.onCommitMove = { [weak self] from, to in
            guard let self else { return }
            self.columns = KeelReorderController.moved(self.columns, from: from, to: to)
            self.syncColumnPinnedIndices()
            self.relayoutTable()
            self.onColumnsReordered?(from, to)
        }

        rowReorderController.onStateChanged = { [weak self] _ in
            self?.bodyDocumentView.needsDisplay = true
        }
        rowReorderController.onCommitMove = { [weak self] fromEntryIdx, toEntryIdx in
            guard let self else { return }
            let rowEntryIndices = self.draggableRowEntryIndices()
            guard let fromRowOrd = rowEntryIndices.firstIndex(of: fromEntryIdx),
                  let toRowOrd = rowEntryIndices.firstIndex(of: toEntryIdx) else {
                return
            }
            self.entries = KeelReorderController.moved(self.entries, from: fromEntryIdx, to: toEntryIdx)
            self.relayoutTable()
            self.onRowReordered?(fromRowOrd, toRowOrd)
        }
    }

    private func draggableRowEntryIndices() -> [Int] {
        entries.enumerated().compactMap { idx, entry in
            if case .row = entry { return idx }
            return nil
        }
    }

    private func reconcileSelection() {
        let validIds = Set(selectableRows().map(\.row.id))
        selectedRowIds = selectedRowIds.intersection(validIds)
        if let primary = primarySelectedRowId, !validIds.contains(primary) {
            primarySelectedRowId = selectedRowIds.first
        }
    }

    fileprivate func selectableRows() -> [(entryIndex: Int, row: KeelTableRow)] {
        entries.enumerated().compactMap { idx, entry in
            if case .row(let row) = entry, row.isSelectable {
                return (idx, row)
            }
            return nil
        }
    }

    fileprivate var isSelectionFocused: Bool {
        if let overrideVal = isSelectionEmphasizedOverride {
            return overrideVal && !theme.isWindowInactive
        }
        if theme.isWindowInactive {
            return false
        }
        guard let win = window else {
            return true
        }
        return win.firstResponder === self
    }

    // MARK: - Layout & Column Width Calculation

    fileprivate static func solveProportionalWidths(
        ownWidths: [CGFloat],
        minWidths: [CGFloat],
        maxWidths: [CGFloat],
        targetTotal: CGFloat,
        allowShrinkBelowOne: Bool
    ) -> [CGFloat] {
        let n = ownWidths.count
        guard n > 0 else { return [] }
        if !allowShrinkBelowOne {
            let sumAtOne = (0..<n).reduce(CGFloat(0)) { $0 + min(maxWidths[$1], max(minWidths[$1], ownWidths[$1])) }
            if sumAtOne >= targetTotal - 0.01 {
                return (0..<n).map { min(maxWidths[$0], max(minWidths[$0], ownWidths[$0])) }
            }
        } else {
            let minSum = minWidths.reduce(CGFloat(0), +)
            if minSum >= targetTotal - 0.01 { return minWidths }
            let maxSum = maxWidths.reduce(CGFloat(0), +)
            if maxSum <= targetTotal + 0.01 { return maxWidths }
        }
        var clampedMin = [Bool](repeating: false, count: n)
        var clampedMax = [Bool](repeating: false, count: n)
        var k: CGFloat = 1
        for _ in 0..<(n * 2) {
            var clampedSum: CGFloat = 0
            var freeOwnSum: CGFloat = 0
            for i in 0..<n {
                if clampedMin[i] {
                    clampedSum += minWidths[i]
                } else if clampedMax[i] {
                    clampedSum += maxWidths[i]
                } else {
                    freeOwnSum += max(0.001, ownWidths[i])
                }
            }
            guard freeOwnSum > 0 else { break }
            k = (targetTotal - clampedSum) / freeOwnSum
            if !allowShrinkBelowOne && k < 1 { k = 1 }
            var changed = false
            for i in 0..<n where !clampedMin[i] && !clampedMax[i] {
                let candidate = ownWidths[i] * k
                if candidate < minWidths[i] - 0.0001 {
                    clampedMin[i] = true
                    changed = true
                } else if candidate > maxWidths[i] + 0.0001 {
                    clampedMax[i] = true
                    changed = true
                }
            }
            if !changed { break }
        }
        return (0..<n).map { i in
            if clampedMin[i] { return minWidths[i] }
            if clampedMax[i] { return maxWidths[i] }
            return min(maxWidths[i], max(minWidths[i], ownWidths[i] * k))
        }
    }

    public func columnFrames(forTotalWidth totalWidth: CGFloat? = nil) -> [CGRect] {
        let avail = max(1, (totalWidth ?? bounds.width) - KeelMetrics.rowHorizontalInset * 2)
        guard !columns.isEmpty else { return [] }

        var widths: [CGFloat]
        if hasUserResizedColumns {
            widths = Self.solveProportionalWidths(
                ownWidths: columns.map(\.width),
                minWidths: columns.map(\.minWidth),
                maxWidths: columns.map(\.maxWidth),
                targetTotal: avail,
                allowShrinkBelowOne: false
            )
        } else {
            let fixedSum = columns.reduce(CGFloat(0)) { $0 + $1.width }
            let flexIndices = columns.enumerated().compactMap { $0.element.isFlexible ? $0.offset : nil }

            widths = columns.map(\.width)
            if avail > fixedSum {
                let extra = avail - fixedSum
                if !flexIndices.isEmpty {
                    let share = extra / CGFloat(flexIndices.count)
                    for idx in flexIndices {
                        widths[idx] = columns[idx].clampedWidth(widths[idx] + share)
                    }
                } else if let firstIdx = columns.indices.first {
                    widths[firstIdx] = columns[firstIdx].clampedWidth(widths[firstIdx] + extra)
                }
            } else if avail < fixedSum, !flexIndices.isEmpty {
                var deficit = fixedSum - avail
                for idx in flexIndices where deficit > 0 {
                    let shrinkable = max(0, widths[idx] - columns[idx].minWidth)
                    let cut = min(deficit, shrinkable)
                    widths[idx] -= cut
                    deficit -= cut
                }
            }
        }

        var rects: [CGRect] = []
        var x = KeelMetrics.rowHorizontalInset
        let h = KeelMetrics.tableHeaderHeight
        for w in widths {
            rects.append(CGRect(x: x, y: topToolbarCoverHeight, width: w, height: h))
            x += w
        }
        return rects
    }

    fileprivate func applyInteractiveColumnWidths(_ nextWidths: [CGFloat], userResized: Bool) {
        guard nextWidths.count == columns.count else { return }
        var updated = columns
        for i in updated.indices {
            updated[i].width = updated[i].clampedWidth(nextWidths[i])
        }
        isApplyingInteractiveResize = true
        hasUserResizedColumns = userResized
        columns = updated
        isApplyingInteractiveResize = false
    }

    private func relayoutTable() {
        guard bounds.width > 0, bounds.height > 0 else {
            needsLayout = true
            return
        }
        let headerH = topToolbarCoverHeight + KeelMetrics.tableHeaderHeight
        let footerH: CGFloat = (footer != nil) ? KeelMetrics.tableFooterHeight : 0

        headerView.frame = CGRect(x: 0, y: 0, width: bounds.width, height: headerH)
        footerView.isHidden = (footer == nil)
        footerView.frame = CGRect(x: 0, y: max(headerH, bounds.height - footerH), width: bounds.width, height: footerH)

        let bodyH = max(0, bounds.height - headerH - footerH)
        scrollView.frame = CGRect(x: 0, y: headerH, width: bounds.width, height: bodyH)

        resolvedColumnRects = columnFrames(forTotalWidth: bounds.width)

        var y: CGFloat = 3
        var frames: [CGRect] = []
        frames.reserveCapacity(entries.count)
        for entry in entries {
            let h: CGFloat
            switch entry {
            case .groupHeader:
                y += 4
                h = KeelMetrics.groupBannerHeight
            case .row:
                h = rowHeight
            case .groupSubtotal:
                h = max(24, rowHeight - 2)
            }
            frames.append(CGRect(x: 0, y: y, width: bounds.width, height: h))
            y += h
        }
        y += 6
        entryYFrames = frames
        bodyDocumentView.frame = CGRect(x: 0, y: 0, width: bounds.width, height: max(bodyH, y))

        if let emptyStateView {
            let showEmpty = entries.isEmpty
            emptyStateView.isHidden = !showEmpty
            if showEmpty {
                emptyStateView.frame = scrollView.frame
            }
        }

        headerView.needsDisplay = true
        bodyDocumentView.needsDisplay = true
        footerView.needsDisplay = true
        needsDisplay = true
    }

    override public func layout() {
        super.layout()
        relayoutTable()
    }

    override public var ground: NSColor { theme.background }

    // MARK: - Programmatic & Interactive Table Operations

    /// Clicks a column head, advancing the 3-step sort cycle (`ANSWERS.md`) and notifying `onSortChanged`.
    @discardableResult
    public func clickColumnHeader(id columnId: String) -> KeelTableSortState? {
        guard let col = columns.first(where: { $0.id == columnId }), col.isSortable else {
            return sortState
        }
        let nextSort = KeelTableSortState.next(for: col, current: sortState)
        sortState = nextSort
        onSortChanged?(nextSort)
        return nextSort
    }

    /// Sets a column's width clamped strictly within `[column.minWidth, column.maxWidth]`.
    @discardableResult
    public func resizeColumn(id columnId: String, toWidth proposedWidth: CGFloat) -> CGFloat? {
        guard let idx = columns.firstIndex(where: { $0.id == columnId }),
              columns[idx].isResizable else {
            return nil
        }
        let clamped = columns[idx].clampedWidth(proposedWidth)
        columns[idx].width = clamped
        relayoutTable()
        onColumnWidthChanged?(columnId, clamped)
        return clamped
    }

    /// Resets a column back to its `defaultWidth` (double-click on resize grip, `ANSWERS.md` & `FEATURE-SPEC.md` §2).
    @discardableResult
    public func resetColumnWidthToDefault(id columnId: String) -> CGFloat? {
        guard let col = columns.first(where: { $0.id == columnId }) else { return nil }
        return resizeColumn(id: columnId, toWidth: col.defaultWidth)
    }

    /// Selects a single row by ID and notifies `onSelectionChanged`.
    @discardableResult
    public func selectRow(id rowId: String, extendSelection: Bool = false) -> Bool {
        let valid = selectableRows()
        guard valid.contains(where: { $0.row.id == rowId }) else { return false }
        if extendSelection && allowsMultipleSelection {
            selectedRowIds.insert(rowId)
        } else {
            selectedRowIds = [rowId]
        }
        primarySelectedRowId = rowId
        scrollRowToVisible(id: rowId)
        onSelectionChanged?(selectedRowIds, primarySelectedRowId)
        return true
    }

    /// Sets the currently hovered row ID (revealing trailing hover action buttons and notifying `onPointerHoverChanged`).
    public func setHoveredRow(id rowId: String?) {
        let wasHovering = (hoveredRowId != nil)
        hoveredRowId = rowId
        let isHovering = (rowId != nil)
        if wasHovering != isHovering {
            onPointerHoverChanged?(isHovering)
        }
    }

    /// Moves selection by `delta` (`+1` down, `-1` up) across selectable rows, skipping group headers & subtotals.
    @discardableResult
    public func moveSelection(delta: Int) -> String? {
        let rows = selectableRows()
        guard !rows.isEmpty else { return nil }
        let targetIdx: Int
        if let currentId = primarySelectedRowId,
           let curOrd = rows.firstIndex(where: { $0.row.id == currentId }) {
            targetIdx = min(rows.count - 1, max(0, curOrd + delta))
        } else {
            targetIdx = delta >= 0 ? 0 : (rows.count - 1)
        }
        let targetId = rows[targetIdx].row.id
        _ = selectRow(id: targetId)
        return targetId
    }

    public func scrollRowToVisible(id rowId: String) {
        guard let entryIdx = entries.firstIndex(where: {
            if case .row(let r) = $0 { return r.id == rowId }
            return false
        }), entryIdx < entryYFrames.count else {
            return
        }
        bodyDocumentView.scrollToVisible(entryYFrames[entryIdx])
    }

    // MARK: - Programmatic Drag Hooks (Used by Pointer Handlers & Unit Tests)

    public func beginColumnDrag(columnId: String, at point: CGPoint) {
        guard allowsColumnReordering,
              let idx = columns.firstIndex(where: { $0.id == columnId }) else { return }
        resolvedColumnRects = columnFrames(forTotalWidth: bounds.width)
        columnReorderController.beginPress(sourceIndex: idx, anchorPoint: point, itemFrames: resolvedColumnRects)
    }

    public func updateColumnDrag(to point: CGPoint) {
        columnReorderController.updateDrag(currentPoint: point)
    }

    @discardableResult
    public func endColumnDrag(at point: CGPoint? = nil) -> KeelReorderEndOutcome {
        columnReorderController.endPress(at: point)
    }

    public func beginRowDrag(rowId: String, at point: CGPoint) {
        guard allowsRowReordering,
              let entryIdx = entries.firstIndex(where: {
                  if case .row(let r) = $0 { return r.id == rowId && r.isDraggable }
                  return false
              }) else { return }
        var nonRowIndices = Set<Int>()
        for (idx, entry) in entries.enumerated() {
            switch entry {
            case .row(let r) where r.isDraggable:
                break
            default:
                nonRowIndices.insert(idx)
            }
        }
        rowReorderController.pinnedIndices = nonRowIndices
        rowReorderController.beginPress(
            sourceIndex: entryIdx,
            anchorPoint: point,
            itemFrames: entryYFrames,
            scrollOffset: scrollView.contentView.bounds.origin.y
        )
    }

    public func updateRowDrag(to point: CGPoint) {
        rowReorderController.updateDrag(
            currentPoint: point,
            scrollOffset: scrollView.contentView.bounds.origin.y
        )
    }

    @discardableResult
    public func endRowDrag(at point: CGPoint? = nil) -> KeelReorderEndOutcome {
        rowReorderController.endPress(
            at: point,
            scrollOffset: scrollView.contentView.bounds.origin.y
        )
    }

    /// Handles `Escape` during an active column or row drag, reverting immediately.
    @discardableResult
    public func cancelActiveDragWithEscape() -> Bool {
        if let resize = activeColumnResize {
            activeColumnResize = nil
            KeelPointer.cancelDrag = nil
            if resize.hasExceededThreshold {
                applyInteractiveColumnWidths(resize.initialWidths, userResized: resize.previousHadUserResized)
            }
            return true
        }
        if columnReorderController.cancelActiveDrag() {
            return true
        }
        if rowReorderController.cancelActiveDrag() {
            return true
        }
        return false
    }

    // MARK: - Keyboard Handling

    override public func keyDown(with event: NSEvent) {
        if handleKeyEvent(keyCode: event.keyCode, modifiers: event.modifierFlags) {
            return
        }
        super.keyDown(with: event)
    }

    /// Deterministic keyboard handler returning `true` when consumed.
    @discardableResult
    public func handleKeyEvent(keyCode: UInt16, modifiers: NSEvent.ModifierFlags = []) -> Bool {
        if keyCode == 53 { // Escape
            return cancelActiveDragWithEscape()
        }

        if modifiers.contains(.option), allowsRowReordering, let selectedId = primarySelectedRowId {
            if keyCode == 126 || keyCode == 125 {
                let delta = (keyCode == 126) ? -1 : 1
                if let entryIdx = entries.firstIndex(where: {
                    if case .row(let r) = $0 { return r.id == selectedId }
                    return false
                }) {
                    var pinned = Set<Int>()
                    for (idx, e) in entries.enumerated() {
                        if case .row(let r) = e, r.isDraggable { continue }
                        pinned.insert(idx)
                    }
                    rowReorderController.pinnedIndices = pinned
                    return rowReorderController.moveByKeyboard(from: entryIdx, delta: delta, itemCount: entries.count)
                }
            }
        }

        switch keyCode {
        case 125: // Down arrow
            return moveSelection(delta: 1) != nil
        case 126: // Up arrow
            return moveSelection(delta: -1) != nil
        case 115: // Home
            if let first = selectableRows().first?.row.id {
                return selectRow(id: first)
            }
            return false
        case 119: // End
            if let last = selectableRows().last?.row.id {
                return selectRow(id: last)
            }
            return false
        case 36, 76: // Return / Enter
            if let id = primarySelectedRowId {
                onRowActivated?(id)
                return true
            }
            return false
        case 49: // Space (Quick Look / Peek)
            if let id = primarySelectedRowId {
                onQuickLookRequested?(id)
                return true
            }
            return false
        case 51, 117: // Delete / Forward Delete
            if !selectedRowIds.isEmpty {
                onDeleteRequested?(selectedRowIds)
                return true
            }
            return false
        default:
            return false
        }
    }
}

// MARK: - Sticky Header View

private final class TableHeaderSurfaceView: NSView {
    private static let resizeThresholdPoints: CGFloat = 2.0
    weak var owner: KeelTableView?
    private var hoveredGripColumnIndex: Int?
    private var focusedColumnIndex: Int?
    private var trackingAreaRef: NSTrackingArea?
    private var pendingEdgeSortTask: Task<Void, Never>?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { !isBeingClicked }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            pendingEdgeSortTask?.cancel()
            pendingEdgeSortTask = nil
        }
    }

    private func cancelPendingEdgeSort() {
        pendingEdgeSortTask?.cancel()
        pendingEdgeSortTask = nil
    }

    private func scheduleEdgeSort(columnId: String) {
        cancelPendingEdgeSort()
        pendingEdgeSortTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(250))
            } catch {
                return
            }
            guard !Task.isCancelled, let self, let owner = self.owner else { return }
            self.pendingEdgeSortTask = nil
            _ = owner.clickColumnHeader(id: columnId)
        }
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        .group
    }

    override func accessibilityChildren() -> [Any]? {
        guard let owner else { return nil }
        return owner.columns.enumerated().compactMap { idx, col -> NSAccessibilityElement? in
            guard idx < owner.resolvedColumnRects.count else { return nil }
            let elem = HeaderColumnAccessibilityButton(columnId: col.id, owner: owner)
            elem.setAccessibilityParent(self)
            elem.setAccessibilityRole(col.isSortable ? .button : .column)
            elem.setAccessibilityLabel(col.accessibilitySortAnnouncement ?? col.title)
            let localRect = owner.resolvedColumnRects[idx]
            let winRect = convert(localRect, to: nil)
            let screenRect = window?.convertToScreen(winRect) ?? winRect
            elem.setAccessibilityFrame(screenRect)
            return elem
        }
    }

    override func keyDown(with event: NSEvent) {
        guard let owner, !owner.columns.isEmpty else {
            super.keyDown(with: event)
            return
        }
        let cur = focusedColumnIndex ?? 0
        switch event.keyCode {
        case 123: // Left
            focusedColumnIndex = (cur - 1 + owner.columns.count) % owner.columns.count
            needsDisplay = true
        case 124: // Right
            focusedColumnIndex = (cur + 1) % owner.columns.count
            needsDisplay = true
        case 49, 36: // Space / Return
            let target = min(owner.columns.count - 1, max(0, cur))
            _ = owner.clickColumnHeader(id: owner.columns[target].id)
        default:
            super.keyDown(with: event)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    private func gripColumnIndex(at point: CGPoint, owner: KeelTableView) -> Int? {
        let rects = owner.resolvedColumnRects
        let avail = max(1, owner.bounds.width - KeelMetrics.rowHorizontalInset * 2)
        let totalW = rects.reduce(CGFloat(0)) { $0 + $1.width }
        let isFilled = totalW <= avail + 0.5
        for (idx, col) in owner.columns.enumerated() where col.isResizable && idx < rects.count {
            // While filled, the last column's trailing edge is the edge of the table (`A241` P5).
            if isFilled && col.resizeEdge == .trailing && idx == owner.columns.count - 1 { continue }
            let r = rects[idx]
            guard point.y >= r.minY - 2 && point.y <= r.maxY + 2 else { continue }
            let edgeX = (col.resizeEdge == .leading) ? r.minX : r.maxX
            if abs(point.x - edgeX) <= 4.5 {
                return idx
            }
        }
        return nil
    }

    override func mouseMoved(with event: NSEvent) {
        guard let owner else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let grip = gripColumnIndex(at: pt, owner: owner)
        if grip != hoveredGripColumnIndex {
            hoveredGripColumnIndex = grip
            needsDisplay = true
        }
        if let idx = owner.resolvedColumnRects.firstIndex(where: { $0.contains(pt) }), idx < owner.columns.count {
            toolTip = owner.columns[idx].toolTip ?? owner.columns[idx].accessibilitySortAnnouncement
        } else {
            toolTip = nil
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredGripColumnIndex != nil {
            hoveredGripColumnIndex = nil
            needsDisplay = true
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let owner else { return }
        let ptInOwner = owner.convert(event.locationInWindow, from: nil)
        owner.onHeaderContextMenu?(ptInOwner)
    }

    override func mouseDown(with event: NSEvent) {
        cancelPendingEdgeSort()
        guard let owner else { return }
        let pt = convert(event.locationInWindow, from: nil)

        if let gripIdx = gripColumnIndex(at: pt, owner: owner) {
            let col = owner.columns[gripIdx]
            if event.clickCount >= 2 {
                _ = owner.resetColumnWidthToDefault(id: col.id)
                return
            }
            let rects = owner.resolvedColumnRects
            guard rects.count == owner.columns.count else { return }
            let avail = max(1, owner.bounds.width - KeelMetrics.rowHorizontalInset * 2)
            let totalShown = rects.reduce(CGFloat(0)) { $0 + $1.width }
            let pressedHeadIdx = rects.firstIndex(where: { $0.contains(pt) })
            let pressedHeadId = pressedHeadIdx.flatMap { owner.columns.indices.contains($0) ? owner.columns[$0].id : nil } ?? col.id
            KeelPointer.cancelDrag = { [weak owner] in owner?.cancelActiveDragWithEscape() ?? false }
            owner.activeColumnResize = KeelTableView.ActiveColumnResize(
                columnIndex: gripIdx,
                pressedHeadColumnId: pressedHeadId,
                startPointerX: pt.x,
                initialRects: rects,
                initialWidths: owner.columns.map(\.width),
                previousHadUserResized: owner.hasUserResizedColumns,
                availableWidth: avail,
                initiallyOverflowed: totalShown > avail + 0.5,
                edge: col.resizeEdge,
                hasExceededThreshold: false
            )
            return
        }

        guard let colIdx = owner.resolvedColumnRects.firstIndex(where: { $0.contains(pt) }),
              colIdx < owner.columns.count else {
            return
        }
        let col = owner.columns[colIdx]
        if owner.allowsColumnReordering && !col.isPinnedLeading {
            owner.columnReorderController.beginPress(
                sourceIndex: colIdx,
                anchorPoint: pt,
                itemFrames: owner.resolvedColumnRects
            )
        } else if col.isSortable {
            _ = owner.clickColumnHeader(id: col.id)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let owner else { return }
        let pt = convert(event.locationInWindow, from: nil)

        if var resize = owner.activeColumnResize, resize.columnIndex < owner.columns.count {
            let dx = pt.x - resize.startPointerX
            if !resize.hasExceededThreshold {
                guard abs(dx) > Self.resizeThresholdPoints else { return }
                resize.hasExceededThreshold = true
                owner.activeColumnResize = resize
            }
            let d = resize.columnIndex
            let n = resize.initialRects.count
            let initialShown = resize.initialRects.map(\.width)
            let minWidths = owner.columns.map(\.minWidth)
            let maxWidths = owner.columns.map(\.maxWidth)
            var nextWidths = initialShown

            if resize.edge == .trailing {
                let leftSum = initialShown[0..<d].reduce(CGFloat(0), +)
                let wD = owner.columns[d].clampedWidth(initialShown[d] + dx)
                nextWidths[d] = wD
                if d + 1 < n {
                    let rightInitial = Array(initialShown[(d + 1)..<n])
                    let rightMin = Array(minWidths[(d + 1)..<n])
                    let rightMax = Array(maxWidths[(d + 1)..<n])
                    let rightInitialSum = rightInitial.reduce(CGFloat(0), +)
                    let rightMinSum = rightMin.reduce(CGFloat(0), +)
                    let rightWidths: [CGFloat]
                    if !resize.initiallyOverflowed {
                        let targetRight = max(rightMinSum, resize.availableWidth - leftSum - wD)
                        rightWidths = KeelTableView.solveProportionalWidths(
                            ownWidths: rightInitial,
                            minWidths: rightMin,
                            maxWidths: rightMax,
                            targetTotal: targetRight,
                            allowShrinkBelowOne: true
                        )
                    } else if leftSum + wD + rightInitialSum >= resize.availableWidth - 0.01 {
                        rightWidths = rightInitial
                    } else {
                        let targetRight = max(rightMinSum, resize.availableWidth - leftSum - wD)
                        rightWidths = KeelTableView.solveProportionalWidths(
                            ownWidths: rightInitial,
                            minWidths: rightMin,
                            maxWidths: rightMax,
                            targetTotal: targetRight,
                            allowShrinkBelowOne: true
                        )
                    }
                    for offset in 0..<rightWidths.count {
                        nextWidths[d + 1 + offset] = rightWidths[offset]
                    }
                }
            } else {
                let rightSum = (d + 1 < n) ? initialShown[(d + 1)..<n].reduce(CGFloat(0), +) : 0
                let wD = owner.columns[d].clampedWidth(initialShown[d] - dx)
                nextWidths[d] = wD
                if d > 0 {
                    let leftInitial = Array(initialShown[0..<d])
                    let leftMin = Array(minWidths[0..<d])
                    let leftMax = Array(maxWidths[0..<d])
                    let leftMinSum = leftMin.reduce(CGFloat(0), +)
                    let targetLeft = max(leftMinSum, resize.availableWidth - rightSum - wD)
                    let leftWidths = KeelTableView.solveProportionalWidths(
                        ownWidths: leftInitial,
                        minWidths: leftMin,
                        maxWidths: leftMax,
                        targetTotal: targetLeft,
                        allowShrinkBelowOne: true
                    )
                    for i in 0..<d { nextWidths[i] = leftWidths[i] }
                }
            }
            owner.applyInteractiveColumnWidths(nextWidths, userResized: true)
            return
        }

        if owner.columnReorderController.hasPendingOrActivePress {
            owner.columnReorderController.updateDrag(currentPoint: pt)
        }
    }

    override func mouseUp(with event: NSEvent) {
        KeelPointer.cancelDrag = nil
        guard let owner else { return }
        let pt = convert(event.locationInWindow, from: nil)

        if let resize = owner.activeColumnResize {
            owner.activeColumnResize = nil
            if resize.hasExceededThreshold, resize.columnIndex < owner.columns.count {
                let col = owner.columns[resize.columnIndex]
                owner.onColumnWidthChanged?(col.id, col.width)
            } else if let sortId = resize.pressedHeadColumnId {
                scheduleEdgeSort(columnId: sortId)
            }
            return
        }

        if owner.columnReorderController.hasPendingOrActivePress {
            let pressedIdx = owner.columnReorderController.pressedSourceIndex
            let outcome = owner.columnReorderController.endPress(at: pt)
            if !outcome.didActivateDrag, let pressedIdx, pressedIdx < owner.columns.count {
                _ = owner.clickColumnHeader(id: owner.columns[pressedIdx].id)
            }
        }
    }

    /// Room on both sides of what stands in a cell, in the heads, the rows and the totals.
    static let cellPadding: CGFloat = 4

    override func draw(_ dirtyRect: NSRect) {
        guard let owner else { return }
        let theme = owner.theme
        let rect = bounds

        let bandColor = owner.topToolbarCoverHeight > 0 ? theme.edgeBand : theme.background
        bandColor.setFill()
        rect.fill()

        // Bottom 1 pt rule (`MACOS27-MEASURED.md` §4 `--th-line`)
        let linePath = NSBezierPath()
        linePath.lineWidth = 1.0
        linePath.move(to: CGPoint(x: 0, y: rect.maxY - 0.5))
        linePath.line(to: CGPoint(x: rect.maxX, y: rect.maxY - 0.5))
        theme.tableHeaderLine.setStroke()
        linePath.stroke()

        let colRects = owner.resolvedColumnRects
        let activeDrag = owner.columnReorderController.activeDragState

        let drawOrder = Array(owner.columns.indices).sorted { a, b in
            let aLift = (activeDrag?.sourceIndex == a)
            let bLift = (activeDrag?.sourceIndex == b)
            if aLift == bLift { return a < b }
            return !aLift
        }

        for idx in drawOrder where idx < colRects.count {
            let col = owner.columns[idx]
            let dx = owner.columnReorderController.translation(forItemAt: idx)
            let cellRect = colRects[idx].offsetBy(dx: dx, dy: 0)
            let isLifted = (activeDrag?.sourceIndex == idx)
            let isSorted = (owner.sortState?.columnId == col.id)

            if isLifted {
                let chipRect = cellRect.insetBy(dx: 1, dy: 3)
                KeelDrawing.drawLifted(chipRect, radius: 6, theme: theme)
            } else if !col.title.isEmpty {
                let sep = NSBezierPath()
                sep.lineWidth = 1.0
                sep.move(to: CGPoint(x: cellRect.minX, y: cellRect.minY + 6))
                sep.line(to: CGPoint(x: cellRect.minX, y: cellRect.maxY - 6))
                theme.tableHeaderSeparator.setStroke()
                sep.stroke()
            }

            if hoveredGripColumnIndex == idx {
                let gx = (col.resizeEdge == .leading) ? cellRect.minX : (cellRect.maxX - 1.5)
                let gripBar = CGRect(x: gx, y: cellRect.minY + 4, width: 2, height: cellRect.height - 8)
                KeelDrawing.fillRoundedRect(gripBar, radius: 1, color: theme.accent)
            }

            let font = KeelTypography.systemFont(ofSize: 11, weight: isSorted ? .semibold : .regular)
            let fg = theme.glassInk
            var textBox = cellRect.insetBy(dx: Self.cellPadding, dy: 0)

            if isSorted, let dir = owner.sortState?.direction {
                // The arrow stands at the right end of its column, and the title makes room for it.
                let arrowSize: CGFloat = 12
                let arrowX = cellRect.maxX - 6 - arrowSize
                textBox.size.width = max(0, arrowX - 2 - textBox.minX)
                let arrowRect = CGRect(x: arrowX, y: cellRect.midY - arrowSize * 0.5, width: arrowSize, height: arrowSize)
                KeelDrawing.drawIcon(
                    .pullDownArrow, box: arrowSize, in: arrowRect, color: theme.glassSecondaryInk, quarterTurns: dir == .ascending ? 2 : 0
                )
            }

            KeelTypography.drawSingleLine(col.title, in: textBox, font: font, color: fg, alignment: col.alignment)

            if window?.firstResponder === self && focusedColumnIndex == idx {
                KeelDrawing.drawInnerFocusRing(cellRect, radius: 7, color: theme.focusRing)
            }
        }
    }
}

private final class HeaderColumnAccessibilityButton: NSAccessibilityElement {
    let columnId: String
    weak var owner: KeelTableView?

    init(columnId: String, owner: KeelTableView) {
        self.columnId = columnId
        self.owner = owner
        super.init()
    }

    override func accessibilityPerformPress() -> Bool {
        let targetOwner = owner
        let targetColId = columnId
        return MainActor.assumeIsolated {
            guard let targetOwner else { return false }
            _ = targetOwner.clickColumnHeader(id: targetColId)
            return true
        }
    }
}

// MARK: - Body Document View

private final class TableBodyDocumentView: NSView {
    weak var owner: KeelTableView?
    private var trackingAreaRef: NSTrackingArea?

    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    private func entryIndex(at point: CGPoint, owner: KeelTableView) -> Int? {
        owner.entryYFrames.firstIndex(where: { point.y >= $0.minY && point.y <= $0.maxY })
    }

    fileprivate func actionRects(for row: KeelTableRow, rowRect: CGRect, theme: KeelTheme) -> [(action: KeelTableRowAction, rect: CGRect)] {
        guard !row.hoverActions.isEmpty else { return [] }
        let font = KeelTypography.systemFont(ofSize: KeelControlSize.mini.fontSize)
        var cursorX = rowRect.maxX - KeelMetrics.rowHorizontalInset - TableHeaderSurfaceView.cellPadding
        var result: [(KeelTableRowAction, CGRect)] = []
        for action in row.hoverActions.reversed() {
            let w = ceil(KeelTypography.measureSingleLine(action.title, font: font).width + 10)
            let h = min(rowRect.height - 4, KeelMetrics.controlHeightSmall)
            cursorX -= w
            let r = CGRect(x: cursorX, y: rowRect.midY - h * 0.5, width: w, height: h)
            result.append((action, r))
            cursorX -= 3
        }
        return result.reversed()
    }

    fileprivate func inlineTagRect(for cell: KeelTableCell, colRect: CGRect, isIndented: Bool) -> CGRect? {
        guard let tag = cell.inlineTag else { return nil }
        let indent: CGFloat = isIndented ? 18 : 0
        let dotPad: CGFloat = cell.leadingDotTone != nil ? 11 : 0
        let font = KeelTypography.systemFont(ofSize: 13, weight: cell.isBold ? .semibold : .regular)
        let textW = KeelTypography.measureSingleLine(cell.text, font: font).width
        let tagSize = KeelTagView.measuredSize(for: tag)
        let x = colRect.minX + TableHeaderSurfaceView.cellPadding + indent + dotPad + textW + 6
        guard x + tagSize.width <= colRect.maxX else { return nil }
        return CGRect(x: x, y: colRect.midY - tagSize.height * 0.5, width: tagSize.width, height: tagSize.height)
    }

    override func mouseMoved(with event: NSEvent) {
        guard let owner else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if let idx = entryIndex(at: pt, owner: owner),
           idx < owner.entries.count,
           case .row(let row) = owner.entries[idx] {
            owner.setHoveredRow(id: row.id)
            let rowRect = owner.entryYFrames[idx]
            let hitAct = actionRects(for: row, rowRect: rowRect, theme: owner.theme).first(where: { $0.rect.contains(pt) })
            let newKey = hitAct.map { (rowId: row.id, actionId: $0.action.id) }
            if newKey?.rowId != owner.hoveredActionKey?.rowId || newKey?.actionId != owner.hoveredActionKey?.actionId {
                owner.hoveredActionKey = newKey
                toolTip = hitAct.flatMap { !$0.action.isEnabled ? $0.action.disabledReason : nil }
                needsDisplay = true
            }
        } else {
            owner.hoveredActionKey = nil
            owner.setHoveredRow(id: nil)
        }
    }

    override func mouseExited(with event: NSEvent) {
        owner?.hoveredActionKey = nil
        owner?.setHoveredRow(id: nil)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let owner else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if let idx = entryIndex(at: pt, owner: owner),
           idx < owner.entries.count,
           case .row(let row) = owner.entries[idx] {
            if !owner.selectedRowIds.contains(row.id) {
                _ = owner.selectRow(id: row.id)
            }
            let ptInOwner = owner.convert(event.locationInWindow, from: nil)
            owner.onRowContextMenu?(row.id, ptInOwner)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let owner else { return }
        owner.takeKeyboard()
        let pt = convert(event.locationInWindow, from: nil)
        guard let idx = entryIndex(at: pt, owner: owner), idx < owner.entries.count else { return }

        switch owner.entries[idx] {
        case .groupHeader(let group):
            if group.isCollapsible {
                owner.onGroupToggleExpanded?(group.id)
            }
        case .groupSubtotal:
            break
        case .row(let row):
            let rowRect = owner.entryYFrames[idx]

            // Check hover/selected action buttons first (`Q-Peek.src.html` line 125: active on hovered row, or selected row when not hovering elsewhere)
            let activeActionRowId = owner.hoveredRowId ?? owner.primarySelectedRowId
            if activeActionRowId == row.id {
                for (action, rect) in actionRects(for: row, rowRect: rowRect, theme: owner.theme) where rect.contains(pt) {
                    if action.isEnabled {
                        owner.onRowActionTriggered?(row.id, action.id)
                    }
                    return
                }
            }

            // Check clickable inline order chips (`pf-chip`)
            for (colIdx, col) in owner.columns.enumerated() where colIdx < owner.resolvedColumnRects.count {
                if let cell = row.cells[col.id], cell.inlineTag?.tone == .orderChip {
                    let colBox = CGRect(
                        x: owner.resolvedColumnRects[colIdx].minX,
                        y: rowRect.minY,
                        width: owner.resolvedColumnRects[colIdx].width,
                        height: rowRect.height
                    )
                    if let tagBox = inlineTagRect(for: cell, colRect: colBox, isIndented: row.isIndentedChild),
                       tagBox.contains(pt) {
                        owner.onRowTagClicked?(row.id, col.id)
                        return
                    }
                }
            }

            if row.isSelectable {
                let extend = event.modifierFlags.contains(.command) || event.modifierFlags.contains(.shift)
                _ = owner.selectRow(id: row.id, extendSelection: extend)
            }
            if event.clickCount == 2 {
                owner.onRowActivated?(row.id)
                return
            }
            if owner.allowsRowReordering && row.isDraggable {
                owner.beginRowDrag(rowId: row.id, at: pt)
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let owner, owner.rowReorderController.hasPendingOrActivePress else { return }
        let pt = convert(event.locationInWindow, from: nil)
        owner.updateRowDrag(to: pt)
    }

    override func mouseUp(with event: NSEvent) {
        guard let owner, owner.rowReorderController.hasPendingOrActivePress else { return }
        let pt = convert(event.locationInWindow, from: nil)
        _ = owner.endRowDrag(at: pt)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let owner else { return }
        let theme = owner.theme
        theme.background.setFill()
        bounds.fill()

        let activeRowDrag = owner.rowReorderController.activeDragState
        let drawOrder = Array(owner.entries.indices).sorted { a, b in
            let aLift = (activeRowDrag?.sourceIndex == a)
            let bLift = (activeRowDrag?.sourceIndex == b)
            if aLift == bLift { return a < b }
            return !aLift
        }

        var visibleRowCounter = 0
        var stripeByEntry: [Int: Bool] = [:]
        for (idx, entry) in owner.entries.enumerated() {
            if case .row = entry {
                stripeByEntry[idx] = (visibleRowCounter % 2 == 1)
                visibleRowCounter += 1
            }
        }

        for idx in drawOrder where idx < owner.entryYFrames.count {
            let dy = owner.rowReorderController.translation(forItemAt: idx)
            let frame = owner.entryYFrames[idx].offsetBy(dx: 0, dy: dy)
            let isLifted = (activeRowDrag?.sourceIndex == idx)

            switch owner.entries[idx] {
            case .groupHeader(let group):
                drawGroupHeader(group, in: frame, theme: theme)
            case .groupSubtotal(let sub):
                drawSubtotalRow(sub, in: frame, owner: owner, theme: theme)
            case .row(let row):
                drawDataRow(
                    row,
                    in: frame,
                    isOddStripe: stripeByEntry[idx] ?? false,
                    isLifted: isLifted,
                    owner: owner,
                    theme: theme
                )
            }
        }

        if let notice = owner.bottomOverlayNoticeText, !notice.isEmpty {
            let vis = enclosingScrollView?.contentView.bounds ?? bounds
            let pillH = KeelMetrics.controlHeightSmall
            let pillRect = CGRect(
                x: vis.minX + 10,
                y: max(4, vis.maxY - pillH - 6),
                width: max(60, vis.width - 20),
                height: pillH
            )
            KeelDrawing.drawLifted(pillRect, radius: 6, theme: theme)
            KeelTypography.drawSingleLine(
                notice,
                in: pillRect.insetBy(dx: 8, dy: 0),
                font: KeelTypography.font(.callout),
                color: theme.text,
                alignment: .center
            )
        }
    }

    private func drawGroupHeader(_ group: KeelTableGroupHeader, in frame: CGRect, theme: KeelTheme) {
        let bannerRect = frame.insetBy(dx: KeelMetrics.rowHorizontalInset, dy: 1)
        KeelDrawing.fillRoundedRect(bannerRect, radius: KeelMetrics.rowCornerRadius, color: theme.sunk)

        var x = bannerRect.minX + 10
        if group.isCollapsible {
            let chevBox = CGRect(x: x - 2, y: bannerRect.midY - 6, width: 12, height: 12)
            KeelDrawing.drawIcon(.disclosure, box: 13, in: chevBox, color: theme.muted, quarterTurns: group.isExpanded ? 1 : 0)
            x += 14
        }

        let titleFont = KeelTypography.font(.callout, emphasized: true)
        let titleW = KeelTypography.measureSingleLine(group.title, font: titleFont).width
        KeelTypography.drawSingleLine(
            group.title,
            in: CGRect(x: x, y: bannerRect.minY, width: titleW + 4, height: bannerRect.height),
            font: titleFont,
            color: theme.text,
            alignment: .left
        )
        x += titleW + 14

        var rightLimit = bannerRect.maxX - 8
        if let tag = group.trailingTag {
            let tagSize = KeelTagView.measuredSize(for: tag)
            let tagRect = CGRect(
                x: bannerRect.maxX - tagSize.width - 8,
                y: bannerRect.midY - tagSize.height * 0.5,
                width: tagSize.width,
                height: tagSize.height
            )
            KeelTagView.draw(model: tag, in: tagRect, theme: theme)
            rightLimit = tagRect.minX - 10
        }

        for item in group.summaryItems {
            let font = KeelTypography.font(.callout, emphasized: item.isBold)
            let w = KeelTypography.measureSingleLine(item.text, font: font).width
            guard x + w <= rightLimit else { break }
            KeelTypography.drawSingleLine(
                item.text,
                in: CGRect(x: x, y: bannerRect.minY, width: w + 4, height: bannerRect.height),
                font: font,
                color: theme.color(for: item.tone),
                alignment: .left
            )
            x += w + 14
        }
    }

    private func drawSubtotalRow(
        _ subtotal: KeelTableSubtotalRow,
        in frame: CGRect,
        owner: KeelTableView,
        theme: KeelTheme
    ) {
        for (colIdx, col) in owner.columns.enumerated() where colIdx < owner.resolvedColumnRects.count {
            guard let cell = subtotal.cells[col.id] else { continue }
            let dx = owner.columnReorderController.translation(forItemAt: colIdx)
            let colHeaderRect = owner.resolvedColumnRects[colIdx].offsetBy(dx: dx, dy: 0)
            let cellRect = CGRect(
                x: colHeaderRect.minX + TableHeaderSurfaceView.cellPadding,
                y: frame.minY,
                width: max(0, colHeaderRect.width - TableHeaderSurfaceView.cellPadding * 2),
                height: frame.height
            )
            let tone = cell.tone == .primary ? .muted : cell.tone
            let font = KeelTypography.font(.callout, emphasized: cell.isBold, tabularDigits: cell.isTabularNumeric)
            KeelTypography.drawSingleLine(cell.text, in: cellRect, font: font, color: theme.color(for: tone), alignment: col.alignment)
        }
    }

    private func drawDataRow(
        _ row: KeelTableRow,
        in frame: CGRect,
        isOddStripe: Bool,
        isLifted: Bool,
        owner: KeelTableView,
        theme: KeelTheme
    ) {
        let insetRect = frame.insetBy(dx: KeelMetrics.rowHorizontalInset, dy: 0)
        let isSelected = owner.selectedRowIds.contains(row.id)
        let isFocusedSel = isSelected && owner.isSelectionFocused
        let isHovered = (owner.hoveredRowId == row.id)

        if isLifted {
            KeelDrawing.drawLifted(insetRect, radius: KeelMetrics.rowCornerRadius, theme: theme)
        } else if isSelected {
            let fill = isFocusedSel ? theme.selectedRowFocused : theme.selectedRowUnfocused
            KeelDrawing.fillRoundedRect(insetRect, radius: KeelMetrics.rowCornerRadius, color: fill)
        } else {
            if owner.usesAlternatingRowBackgrounds && isOddStripe {
                KeelDrawing.fillRoundedRect(insetRect, radius: KeelMetrics.rowCornerRadius, color: theme.alternatingRow)
            }
            if isHovered && !row.hoverActions.isEmpty {
                KeelDrawing.fillRoundedRect(insetRect, radius: KeelMetrics.rowCornerRadius, color: theme.hoverOverlay)
            }
        }

        let activeActionRowId = owner.hoveredRowId ?? owner.primarySelectedRowId
        let showsRowActions = (activeActionRowId == row.id) && !row.hoverActions.isEmpty
        let actPairs = showsRowActions ? actionRects(for: row, rowRect: frame, theme: theme) : []
        let actionsLeftLimit = actPairs.first.map { $0.rect.minX - 10 }

        for (colIdx, col) in owner.columns.enumerated() where colIdx < owner.resolvedColumnRects.count {
            guard let cell = row.cells[col.id] else { continue }
            let dx = owner.columnReorderController.translation(forItemAt: colIdx)
            let colHeaderRect = owner.resolvedColumnRects[colIdx].offsetBy(dx: dx, dy: 0)
            var rawBox = CGRect(x: colHeaderRect.minX, y: frame.minY, width: colHeaderRect.width, height: frame.height)
            if let limitX = actionsLeftLimit, rawBox.maxX > limitX {
                rawBox.size.width = max(0, limitX - rawBox.minX)
            }
            guard rawBox.width > 4 else { continue }

            if !isSelected, !theme.reduceMotion, let flash = cell.tickFlash, flash != .unchanged {
                let flashFill = (flash == .up) ? theme.riseSoft : theme.fallSoft
                KeelDrawing.fillRoundedRect(rawBox.insetBy(dx: 2, dy: 3), radius: 4, color: flashFill)
            }

            let indent: CGFloat = (colIdx == 0 && row.isIndentedChild) ? 18 : 0
            var leadOffset: CGFloat = TableHeaderSurfaceView.cellPadding + indent

            if let dotTone = cell.leadingDotTone {
                let dotColor = isFocusedSel ? theme.onTint : theme.color(for: dotTone)
                let dotRect = CGRect(x: rawBox.minX + leadOffset, y: rawBox.midY - 3, width: 6, height: 6)
                KeelDrawing.fillRoundedRect(dotRect, radius: 3, color: dotColor)
                leadOffset += 11
            }

            let font = KeelTypography.systemFont(
                ofSize: 13,
                weight: cell.isBold ? .semibold : .regular,
                tabularDigits: cell.isTabularNumeric
            )
            let baseFg = isFocusedSel ? theme.onTint : theme.color(for: cell.tone)
            let fg = cell.isFrozen ? baseFg.withAlphaComponent(0.55) : baseFg

            var availW = max(0, rawBox.width - leadOffset - TableHeaderSurfaceView.cellPadding)
            if let tag = cell.inlineTag,
               let tagRect = inlineTagRect(for: cell, colRect: rawBox, isIndented: colIdx == 0 && row.isIndentedChild) {
                KeelTagView.draw(
                    model: tag,
                    in: tagRect,
                    theme: theme,
                    isOnFocusedSelectedRow: isFocusedSel
                )
                availW = max(0, tagRect.minX - (rawBox.minX + leadOffset) - 4)
            }

            let textRect = CGRect(
                x: rawBox.minX + leadOffset,
                y: rawBox.minY,
                width: availW,
                height: rawBox.height
            )
            KeelTypography.drawSingleLine(cell.text, in: textRect, font: font, color: fg, alignment: col.alignment)
        }

        // Trailing hover/selection action buttons (`Q-Peek.src.html` line 125: only the row pointed at, or the current one)
        if showsRowActions {
            if let firstRect = actPairs.first?.rect {
                let backing = CGRect(
                    x: firstRect.minX - 8,
                    y: insetRect.minY,
                    width: insetRect.maxX - (firstRect.minX - 8),
                    height: insetRect.height
                )
                let backColor = isSelected ? (isFocusedSel ? theme.selectedRowFocused : theme.selectedRowUnfocused) : theme.background
                KeelDrawing.fillRoundedRect(backing, radius: KeelMetrics.rowCornerRadius, color: backColor)
            }
            for (action, rect) in actPairs {
                let isPointedAt = owner.hoveredActionKey?.rowId == row.id && owner.hoveredActionKey?.actionId == action.id
                KeelDrawing.drawRowButton(
                    action.title, in: rect, isOnChosenRow: isFocusedSel, isPointedAt: isPointedAt,
                    isDestructive: action.role == .destructive, isEnabled: action.isEnabled, theme: theme
                )
            }
        }
    }
}

// MARK: - Sticky Totals Footer View

private final class TableFooterSurfaceView: NSView {
    weak var owner: KeelTableView?

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let owner, let footer = owner.footer else { return }
        let theme = owner.theme
        theme.background.setFill()
        bounds.fill()

        let topRule = NSBezierPath()
        topRule.lineWidth = 1.0
        topRule.move(to: CGPoint(x: 0, y: 0.5))
        topRule.line(to: CGPoint(x: bounds.maxX, y: 0.5))
        theme.line.setStroke()
        topRule.stroke()

        for (colIdx, col) in owner.columns.enumerated() where colIdx < owner.resolvedColumnRects.count {
            guard let cell = footer.cells[col.id] else { continue }
            let colHeaderRect = owner.resolvedColumnRects[colIdx]
            let cellRect = CGRect(
                x: colHeaderRect.minX + TableHeaderSurfaceView.cellPadding,
                y: 0,
                width: max(0, colHeaderRect.width - TableHeaderSurfaceView.cellPadding * 2),
                height: bounds.height
            )
            let font = KeelTypography.systemFont(
                ofSize: 13,
                weight: .semibold,
                tabularDigits: cell.isTabularNumeric
            )
            KeelTypography.drawSingleLine(
                cell.text,
                in: cellRect,
                font: font,
                color: theme.color(for: cell.tone),
                alignment: col.alignment
            )
        }
    }
}
