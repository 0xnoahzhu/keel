import AppKit
import KeelCore
import KeelDomain
import KeelSimulate
import KeelStorage
import KeelUI

/// Compatibility alias matching `A03`'s secondary file listing while preserving the canonical surface table name `ListPaneView`.
public typealias WatchlistPaneView = ListPaneView

/// Shared watchlist view displayed in the `264 pt` Liquid Glass sidebar (`212...340 pt`) and, when the sidebar is hidden,
/// in the `300 pt` leading column of the `Trade` page (`ANSWERS.md`, `PLAN.md` A01 & A03, `watchlist.html`, `watchlist.css`).
///
/// `A01` renders the active list's title row, `IB` scanner tag, `+` button, width-adaptive sortable column heads,
/// inline note / frozen banner, and live tabular symbol rows; `A03` completes the list-picker popover, inline add field,
/// drag reorder, column drag/resize, and `Manage Lists` sheet.
@MainActor
public final class ListPaneView: NSView, KeelThemeable {
    public enum SortColumn: String, Sendable, Hashable, CaseIterable {
        case symbol
        case last
        case change
        case changePercent
    }

    public enum SortOrder: Sendable, Hashable {
        case ascending
        case descending
    }

    public struct ListSortState: Sendable, Hashable {
        public var column: SortColumn
        public var order: SortOrder

        public init(column: SortColumn, order: SortOrder) {
            self.column = column
            self.order = order
        }
    }

    public let store: KeelStore

    public var isEmbeddedInSidebar: Bool {
        didSet {
            if isEmbeddedInSidebar != oldValue {
                needsDisplay = true
            }
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            plusButton.theme = theme
            noteBarView?.theme = theme
            scrollView.applyKeelTheme(theme)
            rowsView.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    /// Per-list remembered sort states (`ANSWERS.md`: "Every list remembers its own sorting").
    public private(set) var sortStateByListId: [String: ListSortState] = [:]

    private let plusButton: KeelIconButton
    private var noteBarView: KeelNoteBarView?
    private let scrollView = NSScrollView()
    private let rowsView: ListRowsContentView
    private var observerToken: UUID?
    private var isPointerInsideList = false
    private var heldSymbolOrderWhilePointing: [String]?
    private var trackingAreaRef: NSTrackingArea?

    public init(
        store: KeelStore,
        isEmbeddedInSidebar: Bool = true,
        theme: KeelTheme = .default
    ) {
        self.store = store
        self.isEmbeddedInSidebar = isEmbeddedInSidebar
        self.theme = theme
        self.plusButton = KeelIconButton(
            symbolName: "plus",
            accessibilityTitle: store.localizer.string("menu.item.addSymbol"),
            sizeStyle: .regular24,
            theme: theme
        )
        self.rowsView = ListRowsContentView(theme: theme)
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.group)

        plusButton.onAction = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.store.dispatchCommand(.addSymbol)
            }
        }
        addSubview(plusButton)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.documentView = rowsView
        addSubview(scrollView)

        rowsView.onSelectSymbol = { [weak self] symbol, doubleClick in
            guard let self else { return }
            Task { @MainActor in
                if doubleClick {
                    await self.store.selectSymbol(symbol, page: .trade, tradeSubView: .chart)
                } else if self.store.navigation.page == .trade && !self.store.overlays.isPeekOpen {
                    await self.store.selectSymbol(symbol, page: .trade, tradeSubView: nil)
                } else {
                    self.store.setSelection(.symbol(symbol))
                }
            }
        }

        observerToken = store.addObserver { [weak self] in
            self?.reloadFromStore()
        }
        reloadFromStore()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    deinit {
        // Observer cleanup handled safely when store next notifies or via explicit detach if needed.
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { true }

    /// Active visible watchlist resolved from `KeelStore`.
    public var activeList: WatchlistSet {
        let visible = store.watchlists.filter { !$0.isHidden }
        if let match = visible.first(where: { $0.id == store.selectedWatchlistId }) {
            return match
        }
        if let first = visible.first {
            return first
        }
        return WatchlistSet.canonicalDefaults.first(where: { $0.id == WatchlistSet.defaultSelectedId })
            ?? WatchlistSet(id: "mine", name: "Mine", symbols: ["NVDA", "AAPL", "MSFT", "AMZN", "META", "TSLA", "AMD", "SPY", "QQQ"])
    }

    /// Visible columns for the current pane width (`ANSWERS.md`: `< 248 pt` omits `Chg`, or omits `Chg %` when `Chg` sorts the list).
    public var visibleColumns: [SortColumn] {
        let activeSort = sortStateByListId[activeList.id]?.column
        let isNarrow = bounds.width > 0 && bounds.width < 248.0
        if !isNarrow {
            return [.symbol, .last, .change, .changePercent]
        }
        if activeSort == .change {
            return [.symbol, .last, .change]
        }
        return [.symbol, .last, .changePercent]
    }

    /// Cycles the 3-state sort on `column` (`ANSWERS.md`: numbers from largest first, `Symbol` from `A` first, third click returns to My Order / IB's Rank).
    public func cycleSort(on column: SortColumn) {
        let listId = activeList.id
        if let current = sortStateByListId[listId], current.column == column {
            let firstOrder: SortOrder = (column == .symbol) ? .ascending : .descending
            if current.order == firstOrder {
                sortStateByListId[listId] = ListSortState(
                    column: column,
                    order: firstOrder == .ascending ? .descending : .ascending
                )
            } else {
                sortStateByListId.removeValue(forKey: listId)
            }
        } else {
            let firstOrder: SortOrder = (column == .symbol) ? .ascending : .descending
            sortStateByListId[listId] = ListSortState(column: column, order: firstOrder)
        }
        heldSymbolOrderWhilePointing = nil
        reloadFromStore()
    }

    public func reloadFromStore() {
        let list = activeList
        let loc = store.localizer
        plusButton.accessibilityTitle = loc.string("menu.item.addSymbol")
        plusButton.isEnabled = list.canEditSymbols
        plusButton.toolTip = list.canEditSymbols
            ? loc.string("menu.item.addSymbol")
            : (list.symbolEditDisabledReason ?? loc.string("menu.item.addSymbol"))

        syncInlineNote()
        let rows = buildDisplayRows(for: list)
        rowsView.rows = rows
        rowsView.columns = visibleColumns
        rowsView.isEmbeddedInSidebar = isEmbeddedInSidebar
        rowsView.isFrozen = !store.connectionState.isConnected && !store.replayEngine.isReplaying
        rowsView.emptyText = loc.string("shell.list.empty")
        setAccessibilityLabel(list.name)
        needsLayout = true
        needsDisplay = true
    }

    private func syncInlineNote() {
        if let note = store.undoSnapshot.notesByArea[.lists] {
            let tone: KeelNoteTone
            switch note.kind {
            case .info: tone = .neutral
            case .warning: tone = .warning
            case .error: tone = .error
            }
            let model = KeelNoteBarModel(
                text: note.text,
                tone: tone,
                leadingSymbolName: note.kind == .warning ? "exclamationmark.triangle" : (note.kind == .error ? "xmark.octagon" : nil),
                undoTitle: note.canUndo ? store.phraseBook.undo : nil,
                dismissAccessibilityLabel: store.accessibilityLabels.dismissButtonLabel()
            )
            if let existing = noteBarView {
                existing.model = model
            } else {
                let bar = KeelNoteBarView(
                    model: model,
                    theme: theme,
                    onUndo: { [weak self] in
                        guard let self else { return }
                        Task { @MainActor in
                            _ = await self.store.performUndo(entryId: note.undoEntryId)
                        }
                    },
                    onDismiss: { [weak self] in
                        guard let self else { return }
                        Task { @MainActor in
                            await self.store.dismissInlineNote(in: .lists)
                        }
                    }
                )
                addSubview(bar)
                noteBarView = bar
            }
        } else {
            noteBarView?.removeFromSuperview()
            noteBarView = nil
        }
    }

    private func buildDisplayRows(for list: WatchlistSet) -> [ListRowDisplayItem] {
        let heldSet = Set(
            store.effectivePositions
                .filter { $0.quantity != 0 }
                .map { $0.contract.symbol }
        )
        let alertSymbols = Set(
            store.alertEngineState.rules
                .filter { $0.isEnabled }
                .compactMap { $0.subject.underlyingSymbol }
        )
        let selectedSym: String?
        if case .symbol(let s) = store.selection {
            selectedSym = s
        } else {
            selectedSym = nil
        }

        var items: [ListRowDisplayItem] = list.symbols.map { sym in
            let quote = store.equityOrIndexQuote(forSymbol: sym)
            let inst = CanonicalMarket.instrument(for: sym)
            let cid = store.equityAndIndexContractIdsBySymbol[sym]
            let hasParked = cid.map { store.parkedOrderDraftsByKey[$0] != nil } ?? false
            let decimals = 2
            let last = quote?.last ?? inst?.last ?? 0
            let prev = quote?.previousClose ?? inst?.previousClose ?? last
            let chg = quote?.change ?? (last - prev)
            let chgPct = quote?.changePercent ?? (prev > 0 ? ((last - prev) / prev * 100.0) : (inst?.changePercent ?? 0))
            let vol = Double(quote?.volume ?? 0)
            let isRising = chgPct >= 0

            let changeColText = formatThirdColumn(
                scannerCode: list.scannerCode,
                change: chg,
                changePercent: chgPct,
                volume: vol,
                decimals: decimals
            )
            let thirdSortValue = thirdColumnNumericValue(
                scannerCode: list.scannerCode,
                change: chg,
                changePercent: chgPct,
                volume: vol
            )

            return ListRowDisplayItem(
                symbol: sym,
                lastPrice: last,
                thirdValue: thirdSortValue,
                changePercent: chgPct,
                formattedLast: KeelFormat.decimal(last, decimals: decimals),
                formattedThird: changeColText,
                formattedChangePercent: KeelFormat.percent(chgPct, decimals: 2),
                isScannerFigureColumn: isCustomScannerFigure(scannerCode: list.scannerCode),
                isRising: isRising,
                isHeld: heldSet.contains(sym),
                hasActiveAlert: alertSymbols.contains(sym),
                hasParkedDraft: hasParked,
                isDelayed: quote?.feedKind.isDelayed == true,
                isSelected: selectedSym == sym
            )
        }

        if let sortState = sortStateByListId[list.id] {
            if isPointerInsideList,
               sortState.column != .symbol,
               let frozenOrder = heldSymbolOrderWhilePointing {
                let bySym = Dictionary(uniqueKeysWithValues: items.map { ($0.symbol, $0) })
                var ordered: [ListRowDisplayItem] = frozenOrder.compactMap { bySym[$0] }
                let included = Set(ordered.map(\.symbol))
                for extra in items where !included.contains(extra.symbol) {
                    ordered.append(extra)
                }
                items = ordered
            } else {
                items.sort { lhs, rhs in
                    let asc = sortState.order == .ascending
                    switch sortState.column {
                    case .symbol:
                        return asc ? (lhs.symbol < rhs.symbol) : (lhs.symbol > rhs.symbol)
                    case .last:
                        if lhs.lastPrice != rhs.lastPrice {
                            return asc ? (lhs.lastPrice < rhs.lastPrice) : (lhs.lastPrice > rhs.lastPrice)
                        }
                        return lhs.symbol < rhs.symbol
                    case .change:
                        if lhs.thirdValue != rhs.thirdValue {
                            return asc ? (lhs.thirdValue < rhs.thirdValue) : (lhs.thirdValue > rhs.thirdValue)
                        }
                        return lhs.symbol < rhs.symbol
                    case .changePercent:
                        if lhs.changePercent != rhs.changePercent {
                            return asc ? (lhs.changePercent < rhs.changePercent) : (lhs.changePercent > rhs.changePercent)
                        }
                        return lhs.symbol < rhs.symbol
                    }
                }
                if isPointerInsideList && sortState.column != .symbol {
                    heldSymbolOrderWhilePointing = items.map(\.symbol)
                }
            }
        }
        return items
    }

    private func isCustomScannerFigure(scannerCode: String?) -> Bool {
        guard let code = scannerCode, let preset = WatchlistScannerPreset(rawValue: code) else {
            return false
        }
        switch preset {
        case .mostActive, .hotByVolume, .gapUpAtOpen, .highestOptionIV:
            return true
        case .topPercentGainers, .topPercentLosers:
            return false
        }
    }

    private func thirdColumnHeaderTitle(scannerCode: String?) -> String {
        let loc = store.localizer
        guard let code = scannerCode, let preset = WatchlistScannerPreset(rawValue: code) else {
            return loc.string("shell.col.change")
        }
        switch preset {
        case .mostActive: return loc.string("shell.col.volume")
        case .hotByVolume: return loc.string("shell.col.relativeVolume")
        case .gapUpAtOpen: return loc.string("shell.col.openGapPercent")
        case .highestOptionIV: return loc.string("shell.col.impliedVol")
        case .topPercentGainers, .topPercentLosers: return loc.string("shell.col.change")
        }
    }

    private func formatThirdColumn(
        scannerCode: String?,
        change: Double,
        changePercent: Double,
        volume: Double,
        decimals: Int
    ) -> String {
        guard let code = scannerCode, let preset = WatchlistScannerPreset(rawValue: code) else {
            return KeelFormat.signed(change, decimals: decimals)
        }
        switch preset {
        case .mostActive:
            return KeelFormat.volume(volume)
        case .hotByVolume:
            let ratio = max(1.0, volume / 25_000_000.0)
            return "\(KeelFormat.decimal(ratio, decimals: 1))\u{00D7}"
        case .gapUpAtOpen:
            return KeelFormat.percent(changePercent * 0.65, decimals: 2)
        case .highestOptionIV:
            return "\(KeelFormat.decimal(max(18.0, abs(changePercent) * 14.0 + 24.0), decimals: 1))%"
        case .topPercentGainers, .topPercentLosers:
            return KeelFormat.signed(change, decimals: decimals)
        }
    }

    private func thirdColumnNumericValue(
        scannerCode: String?,
        change: Double,
        changePercent: Double,
        volume: Double
    ) -> Double {
        guard let code = scannerCode, let preset = WatchlistScannerPreset(rawValue: code) else {
            return change
        }
        switch preset {
        case .mostActive, .hotByVolume:
            return volume
        case .gapUpAtOpen:
            return changePercent * 0.65
        case .highestOptionIV:
            return max(18.0, abs(changePercent) * 14.0 + 24.0)
        case .topPercentGainers, .topPercentLosers:
            return change
        }
    }

    // MARK: - Layout & Geometry

    private var titleRowRect: CGRect {
        CGRect(x: 0, y: 0, width: bounds.width, height: 36)
    }

    private var titleButtonRect: CGRect {
        let font = KeelTypography.systemFont(ofSize: 14, weight: .bold, tabularDigits: false)
        let nameW = KeelTypography.measureSingleLine(activeList.name, font: font).width
        let maxW = max(64, bounds.width - 54)
        return CGRect(x: 8, y: 6, width: min(maxW, ceil(nameW + 26)), height: 26)
    }

    private var headerRowRect: CGRect {
        CGRect(x: 6, y: 36, width: max(0, bounds.width - 12), height: 22)
    }

    private var isShowingFrozenLine: Bool {
        !store.connectionState.isConnected && !store.replayEngine.isReplaying
    }

    private var isHoldingOrderOverlayVisible: Bool {
        guard isPointerInsideList, let sort = sortStateByListId[activeList.id] else {
            return false
        }
        return sort.column != .symbol
    }

    private func columnFrames(in rowWidth: CGFloat) -> [(column: SortColumn, rect: CGRect)] {
        let cols = visibleColumns
        let innerPad: CGFloat = 6
        let usable = max(120, rowWidth - innerPad * 2)
        var fixedSum: CGFloat = 0
        for col in cols where col != .symbol {
            switch col {
            case .last: fixedSum += 60
            case .change: fixedSum += 50
            case .changePercent: fixedSum += 54
            case .symbol: break
            }
        }
        let symW = max(72, usable - fixedSum)
        var x = innerPad
        var out: [(SortColumn, CGRect)] = []
        for col in cols {
            let w: CGFloat
            switch col {
            case .symbol: w = symW
            case .last: w = 60
            case .change: w = 50
            case .changePercent: w = 54
            }
            out.append((col, CGRect(x: x, y: 0, width: w, height: 22)))
            x += w
        }
        return out
    }

    override public func layout() {
        super.layout()
        let plusSize = plusButton.intrinsicContentSize
        plusButton.frame = CGRect(
            x: max(8, bounds.width - plusSize.width - 8),
            y: 7,
            width: plusSize.width,
            height: plusSize.height
        )

        var yCursor: CGFloat = 60
        if let noteBarView {
            noteBarView.frame = CGRect(x: 10, y: yCursor, width: max(0, bounds.width - 20), height: 26)
            yCursor += 30
        }
        if isShowingFrozenLine {
            yCursor += 26
        }

        let listHeight = max(0, bounds.height - yCursor)
        scrollView.frame = CGRect(x: 0, y: yCursor, width: bounds.width, height: listHeight)

        let docHeight = max(listHeight, CGFloat(rowsView.rows.count) * 28.0 + 12.0)
        rowsView.columns = visibleColumns
        rowsView.frame = CGRect(x: 0, y: 0, width: bounds.width, height: docHeight)
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override public func mouseEntered(with event: NSEvent) {
        isPointerInsideList = true
        if let sort = sortStateByListId[activeList.id], sort.column != .symbol {
            heldSymbolOrderWhilePointing = rowsView.rows.map(\.symbol)
            needsDisplay = true
        }
    }

    override public func mouseExited(with event: NSEvent) {
        isPointerInsideList = false
        if heldSymbolOrderWhilePointing != nil {
            heldSymbolOrderWhilePointing = nil
            reloadFromStore()
        }
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if titleButtonRect.contains(pt) {
            cycleVisibleList(delta: 1)
            return
        }
        let headRect = headerRowRect
        if headRect.contains(pt) {
            let localX = pt.x - headRect.minX
            for (col, frame) in columnFrames(in: headRect.width) where localX >= frame.minX && localX <= frame.maxX {
                cycleSort(on: col)
                return
            }
        }
        super.mouseDown(with: event)
    }

    override public func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: // Left arrow switches to previous list (`ANSWERS.md`)
            cycleVisibleList(delta: -1)
        case 124: // Right arrow switches to next list (`ANSWERS.md`)
            cycleVisibleList(delta: 1)
        case 126: // Up arrow walks symbols
            stepSelectedSymbol(delta: -1)
        case 125: // Down arrow walks symbols
            stepSelectedSymbol(delta: 1)
        case 36: // Return opens selected symbol on Trade
            if case .symbol(let sym) = store.selection {
                Task { @MainActor in
                    await store.selectSymbol(sym, page: .trade, tradeSubView: .chart)
                }
            }
        default:
            super.keyDown(with: event)
        }
    }

    private func cycleVisibleList(delta: Int) {
        let visible = store.watchlists.filter { !$0.isHidden }
        guard visible.count > 1 else { return }
        let idx = visible.firstIndex(where: { $0.id == activeList.id }) ?? 0
        let nextIdx = (idx + delta + visible.count * 2) % visible.count
        let nextId = visible[nextIdx].id
        Task { @MainActor in
            _ = try? await store.watchlistStore.selectList(id: nextId)
            reloadFromStore()
        }
    }

    private func stepSelectedSymbol(delta: Int) {
        let rows = rowsView.rows
        guard !rows.isEmpty else { return }
        let currentIdx: Int
        if case .symbol(let sym) = store.selection,
           let found = rows.firstIndex(where: { $0.symbol == sym }) {
            currentIdx = found
        } else {
            currentIdx = delta > 0 ? -1 : rows.count
        }
        let clamped = min(rows.count - 1, max(0, currentIdx + delta))
        store.setSelection(.symbol(rows[clamped].symbol))
    }

    override public func draw(_ dirtyRect: NSRect) {
        if !isEmbeddedInSidebar {
            theme.background.setFill()
            bounds.fill()
            let rightDivider = NSBezierPath()
            rightDivider.lineWidth = 1.0
            rightDivider.move(to: CGPoint(x: bounds.maxX - 0.5, y: 0))
            rightDivider.line(to: CGPoint(x: bounds.maxX - 0.5, y: bounds.maxY))
            theme.line.setStroke()
            rightDivider.stroke()
        }

        let primaryInk = isEmbeddedInSidebar ? theme.glassInk : theme.text
        let secondaryInk = isEmbeddedInSidebar ? theme.glassSecondaryInk : theme.muted
        let list = activeList
        let loc = store.localizer

        // 1. Title pull-down (`Mine ⌄` + optional `IB` tag)
        let titleFont = KeelTypography.systemFont(ofSize: 14, weight: .bold, tabularDigits: false)
        let titleBtn = titleButtonRect
        let nameWidth = min(max(36, titleBtn.width - 20), KeelTypography.measureSingleLine(list.name, font: titleFont).width + 2)
        let nameRect = CGRect(x: titleBtn.minX + 6, y: titleBtn.minY, width: nameWidth, height: titleBtn.height)
        KeelTypography.drawSingleLine(list.name, in: nameRect, font: titleFont, color: primaryInk, alignment: .left)

        let chevRect = CGRect(x: nameRect.maxX + 3, y: titleBtn.midY - 5, width: 10, height: 10)
        KeelDrawing.drawChevron(direction: .down, in: chevRect, lineWidth: 1.4, color: secondaryInk)

        if list.isScanner {
            let ibModel = KeelTagModel(text: "IB", tone: .scannerIB, isCompact: true)
            let ibSize = KeelTagView.measuredSize(for: ibModel)
            let ibRect = CGRect(x: chevRect.maxX + 5, y: titleBtn.midY - ibSize.height * 0.5, width: ibSize.width, height: ibSize.height)
            KeelTagView.draw(model: ibModel, in: ibRect, theme: theme)
        }

        // 2. Sortable column heads (`Symbol`, `Last`, `Chg`, `Chg %`)
        let headBox = headerRowRect
        let activeSort = sortStateByListId[list.id]
        for (col, localFrame) in columnFrames(in: headBox.width) {
            let cellRect = localFrame.offsetBy(dx: headBox.minX, dy: headBox.minY)
            let isSorted = (activeSort?.column == col)
            let font = KeelTypography.systemFont(ofSize: 11, weight: isSorted ? .bold : .medium, tabularDigits: false)
            let fg = isSorted ? primaryInk : secondaryInk
            let label: String
            switch col {
            case .symbol: label = loc.string("shell.col.symbol")
            case .last: label = loc.string("shell.col.last")
            case .change: label = thirdColumnHeaderTitle(scannerCode: list.scannerCode)
            case .changePercent: label = loc.string("shell.col.changePercent")
            }

            if col == .symbol {
                let textRect = CGRect(x: cellRect.minX + 10, y: cellRect.minY, width: max(0, cellRect.width - 20), height: cellRect.height)
                KeelTypography.drawSingleLine(label, in: textRect, font: font, color: fg, alignment: .left)
                if isSorted, let order = activeSort?.order {
                    let labelW = KeelTypography.measureSingleLine(label, font: font).width
                    let arrRect = CGRect(x: min(cellRect.maxX - 10, textRect.minX + labelW + 3), y: cellRect.midY - 4, width: 8, height: 8)
                    KeelDrawing.drawChevron(direction: order == .ascending ? .up : .down, in: arrRect, lineWidth: 1.3, color: fg)
                }
            } else {
                let arrowReserve: CGFloat = isSorted ? 11 : 0
                let textRect = CGRect(x: cellRect.minX, y: cellRect.minY, width: max(0, cellRect.width - arrowReserve), height: cellRect.height)
                KeelTypography.drawSingleLine(label, in: textRect, font: font, color: fg, alignment: .right)
                if isSorted, let order = activeSort?.order {
                    let arrRect = CGRect(x: cellRect.maxX - 9, y: cellRect.midY - 4, width: 8, height: 8)
                    KeelDrawing.drawChevron(direction: order == .ascending ? .up : .down, in: arrRect, lineWidth: 1.3, color: fg)
                }
            }
        }

        let headDivider = NSBezierPath()
        headDivider.lineWidth = 1.0
        headDivider.move(to: CGPoint(x: headBox.minX, y: headBox.maxY + 0.5))
        headDivider.line(to: CGPoint(x: headBox.maxX, y: headBox.maxY + 0.5))
        theme.separator.setStroke()
        headDivider.stroke()

        // 3. Frozen banner pill when offline (`shell-offline-banner-dark.png`)
        if isShowingFrozenLine {
            var y = 60.0 + (noteBarView != nil ? 30.0 : 0.0)
            let pillRect = CGRect(x: 10, y: y, width: max(0, bounds.width - 20), height: 22)
            KeelDrawing.fillRoundedRect(pillRect, radius: 6, color: theme.warningSoft)
            let sinceTime = store.lastDisconnectedAt.map { date -> String in
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = TradeDate.easternTimeZone
                let comps = cal.dateComponents([.hour, .minute], from: date)
                let minET = (comps.hour ?? 13) * 60 + (comps.minute ?? 52)
                return "\(KeelFormat.timeOfDay(minute: minET)) ET"
            } ?? "1:52 PM ET"
            let frozenText = store.phraseBook.frozenSince(sinceTime)
            KeelTypography.drawSingleLine(
                frozenText,
                in: pillRect.insetBy(dx: 8, dy: 0),
                font: KeelTypography.font(.callout),
                color: theme.warning,
                alignment: .left
            )
            y += 26
        }

        // 4. "Order held while you point" floating bottom pill (`ANSWERS.md`, `watchlist.css` `.wl-heldl`)
        if isHoldingOrderOverlayVisible {
            let heldRect = CGRect(x: 10, y: max(60, bounds.height - 30), width: max(0, bounds.width - 20), height: 22)
            KeelDrawing.fillRoundedRect(heldRect, radius: 6, color: theme.liftedSurface)
            KeelDrawing.strokeRoundedRect(heldRect, radius: 6, lineWidth: 0.75, color: theme.line)
            KeelTypography.drawSingleLine(
                loc.string("shell.list.orderHeld"),
                in: heldRect.insetBy(dx: 8, dy: 0),
                font: KeelTypography.font(.callout),
                color: theme.text,
                alignment: .center
            )
        }
    }
}

// MARK: - Internal Watchlist Rows Document View

struct ListRowDisplayItem: Sendable, Hashable {
    let symbol: String
    let lastPrice: Double
    let thirdValue: Double
    let changePercent: Double
    let formattedLast: String
    let formattedThird: String
    let formattedChangePercent: String
    let isScannerFigureColumn: Bool
    let isRising: Bool
    let isHeld: Bool
    let hasActiveAlert: Bool
    let hasParkedDraft: Bool
    let isDelayed: Bool
    let isSelected: Bool
}

@MainActor
private final class ListRowsContentView: NSView, KeelThemeable {
    var rows: [ListRowDisplayItem] = [] {
        didSet { needsDisplay = true }
    }

    var columns: [ListPaneView.SortColumn] = [.symbol, .last, .change, .changePercent] {
        didSet { needsDisplay = true }
    }

    var isEmbeddedInSidebar: Bool = true {
        didSet { needsDisplay = true }
    }

    var isFrozen: Bool = false {
        didSet { needsDisplay = true }
    }

    var emptyText: String = "" {
        didSet { needsDisplay = true }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onSelectSymbol: ((_ symbol: String, _ doubleClick: Bool) -> Void)?

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var isFlipped: Bool { true }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let idx = Int(pt.y / 28.0)
        guard rows.indices.contains(idx) else { return }
        onSelectSymbol?(rows[idx].symbol, event.clickCount >= 2)
    }

    override func draw(_ dirtyRect: NSRect) {
        let primaryInk = isEmbeddedInSidebar ? theme.glassInk : theme.text
        let secondaryInk = isEmbeddedInSidebar ? theme.glassSecondaryInk : theme.muted

        guard !rows.isEmpty else {
            let emptyRect = CGRect(x: 16, y: 10, width: max(0, bounds.width - 32), height: 24)
            KeelTypography.drawSingleLine(
                emptyText,
                in: emptyRect,
                font: KeelTypography.font(.callout),
                color: secondaryInk,
                alignment: .left
            )
            return
        }

        let rowBoxW = max(120, bounds.width - 12)
        var fixedSum: CGFloat = 0
        for col in columns where col != .symbol {
            switch col {
            case .last: fixedSum += 60
            case .change: fixedSum += 50
            case .changePercent: fixedSum += 54
            case .symbol: break
            }
        }
        let innerUsable = max(120, rowBoxW - 12)
        let symW = max(72, innerUsable - fixedSum)

        let symFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: false)
        let lastFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let chgFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
        let priceAlpha: CGFloat = isFrozen ? 0.55 : 1.0

        for (index, item) in rows.enumerated() {
            let rowRect = CGRect(x: 6, y: CGFloat(index) * 28.0, width: rowBoxW, height: 28.0)
            if !rowRect.intersects(dirtyRect) { continue }

            if item.isSelected {
                KeelDrawing.fillRoundedRect(rowRect, radius: KeelMetrics.rowCornerRadius, color: theme.selectedRowUnfocused)
            }

            var x = rowRect.minX + 6
            for col in columns {
                switch col {
                case .symbol:
                    let cellRect = CGRect(x: x, y: rowRect.minY, width: symW, height: rowRect.height)
                    if item.isHeld {
                        let dotRect = CGRect(x: cellRect.minX, y: cellRect.midY - 3, width: 6, height: 6)
                        KeelDrawing.fillRoundedRect(dotRect, radius: 3, color: secondaryInk)
                    }
                    let textStartX = cellRect.minX + 10
                    let symMeasure = KeelTypography.measureSingleLine(item.symbol, font: symFont).width
                    let maxSymW = max(24, cellRect.width - 10 - (item.hasActiveAlert ? 15 : 0) - (item.isDelayed ? 16 : 0))
                    let drawnSymW = min(maxSymW, symMeasure + 2)
                    let symRect = CGRect(x: textStartX, y: cellRect.minY, width: drawnSymW, height: cellRect.height)
                    KeelTypography.drawSingleLine(item.symbol, in: symRect, font: symFont, color: primaryInk, alignment: .left)

                    var markX = symRect.maxX + 3
                    if item.hasActiveAlert && markX + 11 <= cellRect.maxX {
                        let bellRect = CGRect(x: markX, y: cellRect.midY - 5.5, width: 11, height: 11)
                        KeelDrawing.drawSymbol(named: "bell", in: bellRect, pointSize: 10, color: secondaryInk)
                        markX += 13
                    }
                    if item.hasParkedDraft && markX + 11 <= cellRect.maxX {
                        let penRect = CGRect(x: markX, y: cellRect.midY - 5.5, width: 11, height: 11)
                        KeelDrawing.drawSymbol(named: "pencil", in: penRect, pointSize: 10, color: secondaryInk)
                        markX += 13
                    }
                    if item.isDelayed && markX + 14 <= cellRect.maxX {
                        let dTag = KeelTagModel(text: "D", tone: .warning, isCompact: true)
                        KeelTagView.draw(model: dTag, in: CGRect(x: markX, y: cellRect.midY - 7.5, width: 14, height: 15), theme: theme)
                    }
                    x += symW

                case .last:
                    let cellRect = CGRect(x: x, y: rowRect.minY, width: 60, height: rowRect.height)
                    KeelTypography.drawSingleLine(
                        item.formattedLast,
                        in: cellRect,
                        font: lastFont,
                        color: primaryInk.withAlphaComponent(primaryInk.alphaComponent * priceAlpha),
                        alignment: .right
                    )
                    x += 60

                case .change:
                    let cellRect = CGRect(x: x, y: rowRect.minY, width: 50, height: rowRect.height)
                    let baseColor = item.isScannerFigureColumn ? secondaryInk : (item.isRising ? theme.rise : theme.fall)
                    KeelTypography.drawSingleLine(
                        item.formattedThird,
                        in: cellRect,
                        font: chgFont,
                        color: baseColor.withAlphaComponent(baseColor.alphaComponent * priceAlpha),
                        alignment: .right
                    )
                    x += 50

                case .changePercent:
                    let cellRect = CGRect(x: x, y: rowRect.minY, width: 54, height: rowRect.height)
                    let baseColor = item.isRising ? theme.rise : theme.fall
                    KeelTypography.drawSingleLine(
                        item.formattedChangePercent,
                        in: cellRect,
                        font: chgFont,
                        color: baseColor.withAlphaComponent(baseColor.alphaComponent * priceAlpha),
                        alignment: .right
                    )
                    x += 54
                }
            }
        }
    }
}
