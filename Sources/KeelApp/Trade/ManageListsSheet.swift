import AppKit
import KeelCore
import KeelStorage
import KeelUI

/// `480 pt` centered opaque Graphite `Manage Lists` sheet over dimmed scrim
/// (`PLAN.md` A03, `ANSWERS.md`, `watchlist.html` `.wl-sheet`, `watchlist.css`, `trade-manage-lists-dark.png`).
///
/// Orders lists by dragging the whole row (`>= 4 pt`, `0.16 s` make-room, `Esc` revert, `⌥↑`/`⌥↓`, 1 drop = 1 Undo step),
/// renames user/scanner lists inline, deletes with exclusive-symbol count confirmation, and shows/hides automatic lists.
/// Per `ANSWERS.md`, has **no** `New List` button.
/// Row display item for `ManageListsSheet`, constructible synchronously from `KeelStore` or from `WatchlistManageRowViewModel`.
public struct ManageListsRowDisplayItem: Sendable, Hashable, Identifiable {
    public let id: String
    public let displayName: String
    public let rawName: String
    public let symbolCountText: String
    public let isAutomatic: Bool
    public let isScanner: Bool
    public let isHidden: Bool
    public let visibilitySwitchTooltip: String
    public let canRename: Bool
    public let canDelete: Bool
    public let isFocused: Bool
    public let isRenaming: Bool
    public let renameText: String
    public let isLiftedForDrag: Bool
    public let dragTranslationY: Double
}

@MainActor
public final class ManageListsSheet: KeelGroundView, KeelThemeable {
    public static let cardWidth: CGFloat = 480
    public static let rowHeight = CGFloat(WatchlistManageSheetViewModel.rowHeightPoints)

    public let store: KeelStore

    public private(set) var rows: [ManageListsRowDisplayItem] = []

    public var theme: KeelTheme {
        didSet {
            doneButton.theme = theme
            quietLine?.theme = theme
            scrollView.applyKeelTheme(theme)
            rowsContainerView.theme = theme
            renameField?.theme = theme
            for sw in switchViewsByListId.values { sw.theme = theme }
            for btn in renameButtonsByListId.values { btn.theme = theme }
            for btn in deleteButtonsByListId.values { btn.theme = theme }
            needsLayout = true
            needsDisplay = true
        }
    }

    public var onDone: (() -> Void)?

    public var hasNewListButton: Bool { false }

    private let scrollView = KeelScrollView()
    private let rowsContainerView: ManageListsRowsCanvasView
    private let gestures = OrderedWork()
    private let doneButton: KeelButton
    /// Why something could not be done here (A124).
    private var quietLine: KeelQuietLineView?
    private var renameField: KeelTextField?
    private var pooledRenameField: KeelTextField?
    private var activeRenameListId: String?
    private var switchViewsByListId: [String: KeelSwitch] = [:]
    private var renameButtonsByListId: [String: KeelIconButton] = [:]
    private var deleteButtonsByListId: [String: KeelIconButton] = [:]

    public init(
        store: KeelStore,
        theme: KeelTheme = .default
    ) {
        self.store = store
        self.theme = theme
        self.rowsContainerView = ManageListsRowsCanvasView(theme: theme)
        self.doneButton = KeelButton(
            title: store.localizer.string("watchlist.done"),
            role: .primary,
            size: .medium,
            theme: theme
        )
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.sheet)
        setAccessibilityLabel(store.localizer.string("watchlist.manageTitle"))

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.documentView = rowsContainerView
        addSubview(scrollView)
        addSubview(doneButton)
        takesKeyboard(first: { [weak self] in self })

        doneButton.onAction = { [weak self] in
            self?.closeSheet()
        }

        rowsContainerView.onPressStart = { [weak self] rowIndex, y in
            guard let self else { return }
            self.gestures.add {
                await self.store.beginManageListsRowPress(atIndex: rowIndex, startY: Double(y))
            }
        }
        rowsContainerView.onPressDrag = { [weak self] y in
            guard let self else { return }
            self.gestures.add {
                await self.store.updateWatchlistReorderDrag(currentY: Double(y))
            }
        }
        rowsContainerView.onPressEnd = { [weak self] cancelled in
            guard let self else { return }
            self.gestures.add {
                await self.store.endWatchlistReorderDrag(cancelled: cancelled)
            }
        }
        rowsContainerView.onDoubleClickRow = { [weak self] listId in
            guard let self else { return }
            Task { @MainActor in
                await self.store.beginManageListsRename(listId: listId)
            }
        }

        reloadFromStore()
    }

    public func reloadFromStore() {
        let loc = store.localizer
        let held = store.effectivePositions.filter { $0.quantity != 0 }.map { $0.contract.symbol }
        let alerts = store.alertEngineState.rules.filter { $0.isEnabled }.compactMap { $0.subject.underlyingSymbol }
        let snap = WatchlistWorkspaceSnapshot(lists: store.watchlists, selectedListId: store.selectedWatchlistId)
        let resolvedAll = snap.resolvedLists(heldSymbols: held, activeAlertSymbols: alerts)
        let mgDrag = (store.watchlistUIState.reorderDrag?.kind == .manageSheetRow) ? store.watchlistUIState.reorderDrag : nil
        self.rows = resolvedAll.enumerated().map { idx, list in
            let syms = list.symbols
            let isRen = (store.watchlistUIState.manageRenamingListId == list.id)
            let display = list.localizedDisplayName(using: loc)
            return ManageListsRowDisplayItem(
                id: list.id,
                displayName: list.localizedManageListsTitle(using: loc),
                rawName: display,
                symbolCountText: "\(syms.count)",
                isAutomatic: list.isAutomatic,
                isScanner: list.isScanner,
                isHidden: list.isHidden,
                visibilitySwitchTooltip: store.explained("\(list.isHidden ? "Show" : "Hide") \(display)"),
                canRename: list.canRename,
                canDelete: list.canDelete,
                isFocused: store.watchlistUIState.manageFocusedListId == list.id,
                isRenaming: isRen,
                renameText: isRen ? store.watchlistUIState.manageRenameText : list.localizedDisplayName(using: store.localizer),
                isLiftedForDrag: mgDrag?.hasExceededThreshold == true && mgDrag?.fromIndex == idx,
                dragTranslationY: mgDrag?.translationY(forRowAt: idx) ?? 0.0
            )
        }
        rebuildFromRows(inlineNote: store.line(for: .lists))
    }

    public func apply(_ vm: WatchlistManageSheetViewModel) {
        self.rows = vm.rows.map { r in
            ManageListsRowDisplayItem(
                id: r.id,
                displayName: r.displayName,
                rawName: r.rawName,
                symbolCountText: r.symbolCountText,
                isAutomatic: r.isAutomatic,
                isScanner: r.isScanner,
                isHidden: r.isHidden,
                visibilitySwitchTooltip: r.visibilitySwitchTooltip,
                canRename: r.canRename,
                canDelete: r.canDelete,
                isFocused: r.isFocused,
                isRenaming: r.isRenaming,
                renameText: r.renameText,
                isLiftedForDrag: r.isLiftedForDrag,
                dragTranslationY: r.dragTranslationY
            )
        }
        rebuildFromRows(inlineNote: store.line(for: .lists))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var acceptsFirstResponder: Bool { true }

    private func closeSheet() {
        if store.watchlistUIState.manageRenamingListId != nil {
            Task { @MainActor in
                await store.commitManageListsRename()
                store.closeSheet(WatchlistManageSheetViewModel.sheetId)
                onDone?()
            }
        } else {
            store.closeSheet(WatchlistManageSheetViewModel.sheetId)
            onDone?()
        }
    }

    /// Programmatic drag entry point for unit testing Manage Lists row reordering & `Esc` cancellation without live `NSEvent` tracking loops.
    public func simulateReorderRow(fromIndex: Int, toIndex: Int, cancelWithEscape: Bool = false) async {
        let startY = Double(fromIndex) * Double(Self.rowHeight) + Double(Self.rowHeight) * 0.5
        let endY = Double(toIndex) * Double(Self.rowHeight) + Double(Self.rowHeight) * 0.5
        await store.beginManageListsRowPress(atIndex: fromIndex, startY: startY)
        await store.updateWatchlistReorderDrag(currentY: endY)
        await store.endWatchlistReorderDrag(cancelled: cancelWithEscape)
        reloadFromStore()
    }

    private func rebuildFromRows(inlineNote: InlineNote?) {
        let loc = store.localizer
        doneButton.title = loc.string("watchlist.done")
        setAccessibilityLabel(loc.string("watchlist.manageTitle"))
        rowsContainerView.rows = rows
        rowsContainerView.spokenValue = { row in
            let count = loc.format(row.symbolCountText == "1" ? "watchlist.a11y.symbol" : "watchlist.a11y.symbols", row.symbolCountText)
            return row.isAutomatic ? [count, loc.string(row.isHidden ? "watchlist.hidden" : "watchlist.shown")].spokenList() : count
        }
        rowsContainerView.shownLabel = loc.string("watchlist.shown")
        rowsContainerView.hiddenLabel = loc.string("watchlist.hidden")

        let validIds = Set(rows.map(\.id))
        for (id, v) in switchViewsByListId where !validIds.contains(id) {
            v.removeFromSuperview()
            switchViewsByListId.removeValue(forKey: id)
        }
        for (id, v) in renameButtonsByListId where !validIds.contains(id) {
            v.removeFromSuperview()
            renameButtonsByListId.removeValue(forKey: id)
        }
        for (id, v) in deleteButtonsByListId where !validIds.contains(id) {
            v.removeFromSuperview()
            deleteButtonsByListId.removeValue(forKey: id)
        }

        var renamingRow: ManageListsRowDisplayItem?
        for row in rows {
            if row.isRenaming {
                renamingRow = row
            }
            if row.isAutomatic {
                renameButtonsByListId[row.id]?.removeFromSuperview()
                renameButtonsByListId.removeValue(forKey: row.id)
                deleteButtonsByListId[row.id]?.removeFromSuperview()
                deleteButtonsByListId.removeValue(forKey: row.id)

                let sw: KeelSwitch
                if let existing = switchViewsByListId[row.id] {
                    sw = existing
                } else {
                    let listId = row.id
                    let created = KeelSwitch(
                        isOn: !row.isHidden,
                        accessibilityLabel: row.visibilitySwitchTooltip,
                        theme: theme,
                        onToggle: { [weak self] isShown in
                            guard let self else { return }
                            Task { @MainActor in
                                await self.store.setWatchlistHidden(id: listId, isHidden: !isShown)
                            }
                        }
                    )
                    rowsContainerView.addSubview(created)
                    switchViewsByListId[row.id] = created
                    sw = created
                }
                if sw.isOn != !row.isHidden {
                    sw.isOn = !row.isHidden
                }
                sw.toolTip = row.visibilitySwitchTooltip
            } else {
                switchViewsByListId[row.id]?.removeFromSuperview()
                switchViewsByListId.removeValue(forKey: row.id)

                let listId = row.id
                if renameButtonsByListId[listId] == nil {
                    let rBtn = KeelIconButton(
                        symbolName: KeelDrawing.pencilSymbolName,
                        accessibilityTitle: loc.string("watchlist.renameListTip"),
                        sizeStyle: .compact20,
                        theme: theme,
                        onAction: { [weak self] in
                            guard let self else { return }
                            Task { @MainActor in
                                await self.store.beginManageListsRename(listId: listId)
                            }
                        }
                    )
                    rBtn.toolTip = loc.string("watchlist.renameListTip")
                    rowsContainerView.addSubview(rBtn)
                    renameButtonsByListId[listId] = rBtn
                }
                if deleteButtonsByListId[listId] == nil {
                    let dBtn = KeelIconButton(
                        symbolName: "trash",
                        accessibilityTitle: loc.string("watchlist.deleteListTip"),
                        sizeStyle: .compact20,
                        theme: theme,
                        onAction: { [weak self] in
                            guard let self else { return }
                            Task { @MainActor in
                                _ = await self.store.requestDeleteWatchlist(id: listId)
                            }
                        }
                    )
                    dBtn.isDestructive = true
                    dBtn.toolTip = loc.string("watchlist.deleteListTip")
                    rowsContainerView.addSubview(dBtn)
                    deleteButtonsByListId[listId] = dBtn
                }
                // VoiceOver reads the buttons one by one: each says which list it is for.
                renameButtonsByListId[listId]?.accessibilityTitle = loc.format("watchlist.a11y.renameList", row.displayName)
                deleteButtonsByListId[listId]?.accessibilityTitle = loc.format("watchlist.a11y.deleteList", row.displayName)
            }
        }

        if let ren = renamingRow {
            if activeRenameListId != ren.id || renameField == nil {
                renameField?.removeFromSuperview()
                let field: KeelTextField
                if let reused = pooledRenameField {
                    reused.theme = theme
                    reused.text = ren.renameText
                    reused.setAccessibilityLabel(loc.string("watchlist.listNameA11y"))
                    field = reused
                } else {
                    let created = KeelTextField(
                        text: ren.renameText,
                        accessibilityLabel: loc.string("watchlist.listNameA11y"),
                        size: .small,
                        theme: theme,
                        onTextChanged: { [weak self] txt in
                            self?.store.updateManageListsRenameText(txt)
                        },
                        onCommit: { [weak self] _ in
                            guard let self else { return }
                            Task { @MainActor in
                                await self.store.commitManageListsRename()
                            }
                        },
                        onCancel: { [weak self] in
                            self?.store.cancelManageListsRename()
                        }
                    )
                    created.onLeave = { [weak self] _ in
                        Task { @MainActor in await self?.store.commitManageListsRename() }
                    }
                    created.takesKeyboardInPlace()
                    pooledRenameField = created
                    field = created
                }
                rowsContainerView.addSubview(field)
                renameField = field
                activeRenameListId = ren.id
            } else if let renameField, renameField.text != ren.renameText {
                renameField.text = ren.renameText
            }
        } else {
            renameField?.removeFromSuperview()
            renameField = nil
            activeRenameListId = nil
        }

        KeelQuietLineView.sync(
            &quietLine, text: inlineNote?.text, tone: inlineNote?.kind == .warning ? .warning : inlineNote?.kind == .error ? .error : .neutral, in: self, theme: theme
        )

        needsLayout = true
        needsDisplay = true
    }

    /// The title and the sentence stand above the box of the lists, the button below it.
    private static let boxTop: CGFloat = 77
    private static let footHeight: CGFloat = 20 + KeelMetrics.controlHeightMedium + 20

    private var heightOfLine: CGFloat { quietLine.map { $0.preferredHeight(forWidth: Self.cardWidth - 40) + 8 } ?? 0 }

    public var sheetCardFrame: CGRect {
        let w = min(max(280, bounds.width - 32), Self.cardWidth)
        let rowsContentH = CGFloat(max(1, rows.count)) * Self.rowHeight + 8
        let noteH = heightOfLine
        let around = Self.boxTop + noteH + Self.footHeight
        let totalH = around + min(rowsContentH, max(160, bounds.height - 32 - around))
        return CGRect(
            x: ((bounds.width - w) * 0.5).rounded(),
            y: ((bounds.height - totalH) * 0.5).rounded(),
            width: w,
            height: totalH
        )
    }

    private var sunkBoxFrame: CGRect {
        let card = sheetCardFrame
        let noteH = heightOfLine
        return CGRect(
            x: card.minX + 20,
            y: card.minY + Self.boxTop,
            width: max(0, card.width - 40),
            height: max(40, card.height - Self.boxTop - Self.footHeight - noteH)
        )
    }

    override public func layout() {
        super.layout()
        let card = sheetCardFrame
        let box = sunkBoxFrame

        scrollView.frame = (box.width > 8 && box.height > 8) ? box.insetBy(dx: 4, dy: 4) : .zero
        scrollView.fitDocument { _ in CGFloat(rows.count) * Self.rowHeight }
        let docW = scrollView.contentSize.width

        for (idx, row) in rows.enumerated() {
            let baseY = CGFloat(idx) * Self.rowHeight + CGFloat(row.dragTranslationY)
            let rowRect = CGRect(x: 0, y: baseY, width: docW, height: Self.rowHeight)

            if row.isAutomatic, let sw = switchViewsByListId[row.id] {
                let swSize = KeelMetrics.switchSize
                sw.frame = CGRect(
                    x: rowRect.maxX - 6 - swSize.width,
                    y: rowRect.midY - swSize.height * 0.5,
                    width: swSize.width,
                    height: swSize.height
                )
            } else {
                if let dBtn = deleteButtonsByListId[row.id] {
                    let s = dBtn.intrinsicContentSize
                    dBtn.frame = CGRect(x: rowRect.maxX - 6 - s.width, y: rowRect.midY - s.height * 0.5, width: s.width, height: s.height)
                }
                if let rBtn = renameButtonsByListId[row.id] {
                    let s = rBtn.intrinsicContentSize
                    rBtn.frame = CGRect(x: rowRect.maxX - 6 - s.width * 2 - KeelMetrics.tableRowButtonGap, y: rowRect.midY - s.height * 0.5, width: s.width, height: s.height)
                }
            }

            if row.isRenaming, let renameField {
                let trailingReserve: CGFloat = row.isAutomatic ? 124 : 96
                let nameX: CGFloat = 34
                let fieldH = renameField.intrinsicContentSize.height
                renameField.frame = CGRect(
                    x: nameX,
                    y: rowRect.midY - fieldH * 0.5,
                    width: max(60, rowRect.width - nameX - trailingReserve),
                    height: fieldH
                )
            }
        }

        if let quietLine {
            quietLine.frame = CGRect(
                x: box.minX,
                y: box.maxY + 8,
                width: box.width,
                height: heightOfLine - 8
            )
        }

        let doneSize = doneButton.intrinsicContentSize
        doneButton.frame = CGRect(
            x: card.maxX - 20 - doneSize.width,
            y: card.maxY - 20 - doneSize.height,
            width: doneSize.width,
            height: doneSize.height
        )
    }

    override public func mouseDown(with event: NSEvent) {
        // Modal scrim swallows outside clicks (`APP-KIT.md` §8).
    }

    override public func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command),
           event.charactersIgnoringModifiers?.lowercased() == "z" {
            let isRedo = event.modifierFlags.contains(.shift)
            store.keyAnswers.answer { [weak self] in
                guard let self else { return }
                if isRedo {
                    _ = await self.store.performRedo()
                } else {
                    _ = await self.store.performUndo()
                }
                self.reloadFromStore()
            }
            return
        }
        if event.keyCode == 53 {
            if store.watchlistUIState.reorderDrag != nil {
                Task { @MainActor in
                    await store.endWatchlistReorderDrag(cancelled: true)
                }
                return
            }
            // The window has asked the store first; what is closed by then stays closed, and nothing else closes.
            Task { @MainActor in
                if store.watchlistUIState.manageRenamingListId != nil {
                    store.cancelManageListsRename()
                } else if superview != nil {
                    closeSheet()
                }
            }
            return
        }
        if event.modifierFlags.contains(.option) && (event.keyCode == 126 || event.keyCode == 125) {
            let key: ShortcutKey = event.keyCode == 126 ? .arrowUp : .arrowDown
            let input = KeyInputEvent(key: key, modifiers: [.option], isEditingText: false)
            store.keyAnswers.answer { [store] in _ = await store.handleWatchlistKeyEvent(input) }
            return
        }
        if event.keyCode == 36 || event.keyCode == 76 {
            closeSheet()
            return
        }
        super.keyDown(with: event)
    }

    override public var ground: NSColor { theme.scrim }
    override public var paintedParts: [CGRect] { [KeelLayerCard.reach(of: sheetCardFrame)] }

    override public func paint(_ dirtyRect: CGRect) {
        let card = sheetCardFrame
        KeelLayerCard.draw(card, radius: KeelMetrics.sheetCornerRadius, theme: theme)

        let loc = store.localizer
        // Centered vertically in the 52 pt head (middle line at y = 26, per `TEXT-SIZES.md` §3).
        let titleH = KeelTextStyle.title2.lineHeight
        let titleRect = CGRect(
            x: card.minX + 20,
            y: card.minY + ((KeelMetrics.toolbarHeight - titleH) * 0.5).rounded(),
            width: max(0, card.width - 40),
            height: titleH
        )
        KeelTypography.drawSingleLine(
            loc.string("watchlist.manageTitle"),
            in: titleRect,
            font: KeelTypography.font(.title2, tabularDigits: false),
            color: theme.text,
            alignment: .left
        )

        let capRect = CGRect(x: card.minX + 20, y: card.minY + 52, width: max(0, card.width - 40), height: KeelTextStyle.callout.lineHeight)
        KeelTypography.drawSingleLine(
            loc.string("watchlist.manageCaption"),
            in: capRect,
            font: KeelTypography.font(.callout, tabularDigits: false),
            color: theme.muted,
            alignment: .left
        )

        let box = sunkBoxFrame
        KeelDrawing.fillRoundedRect(box, radius: 8, color: theme.sunk)
    }
}

@MainActor
private final class ManageListsRowsCanvasView: KeelFlippedView, KeelThemeable {
    var rows: [ManageListsRowDisplayItem] = [] {
        didSet { needsDisplay = true }
    }

    var shownLabel: String = ""
    var hiddenLabel: String = ""

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onPressStart: ((Int, CGFloat) -> Void)?
    var onPressDrag: ((CGFloat) -> Void)?
    var onPressEnd: ((Bool) -> Void)?
    var onDoubleClickRow: ((String) -> Void)?
    /// `4 symbols`, and `4 symbols, Hidden` for an automatic list.
    var spokenValue: ((ManageListsRowDisplayItem) -> String)?

    private var isPressing = false
    private let scroller = ListDragScroller()

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
    }

    /// The rows are drawn; their buttons and switches are views of their own.
    override func accessibilityChildren() -> [Any]? {
        let drawn = rows.enumerated().filter { !$0.element.isRenaming }.map { index, row in
            PageAccessibilityElement.make(
                label: row.displayName,
                value: spokenValue?(row),
                rect: CGRect(x: 0, y: CGFloat(index) * ManageListsSheet.rowHeight, width: bounds.width, height: ManageListsSheet.rowHeight),
                in: self,
                isSelected: row.isFocused
            )
        }
        return drawn + (super.accessibilityChildren() ?? [])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let idx = Int(pt.y / ManageListsSheet.rowHeight)
        guard rows.indices.contains(idx) else { return }
        if event.clickCount >= 2 && rows[idx].canRename {
            onDoubleClickRow?(rows[idx].id)
            return
        }
        isPressing = true
        onPressStart?(idx, pt.y)
    }

    override func mouseDragged(with event: NSEvent) {
        guard isPressing else { return }
        let pt = convert(event.locationInWindow, from: nil)
        onPressDrag?(pt.y)
        scroller.pointerMoved(
            to: event.locationInWindow, over: self, isLifted: { [weak self] in self?.rows.contains(where: \.isLiftedForDrag) ?? false },
            onMove: { [weak self] in self?.onPressDrag?($0) }
        )
    }

    override func mouseUp(with event: NSEvent) {
        scroller.stop()
        guard isPressing else { return }
        isPressing = false
        onPressEnd?(false)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !rows.isEmpty else { return }

        // Draw non-lifted rows first, then the lifted row on top with card elevation.
        for pass in 0...1 {
            for (idx, row) in rows.enumerated() {
                let isLifted = row.isLiftedForDrag
                if (pass == 0 && isLifted) || (pass == 1 && !isLifted) {
                    continue
                }
                let y = CGFloat(idx) * ManageListsSheet.rowHeight + CGFloat(row.dragTranslationY)
                let rowRect = CGRect(x: 0, y: y, width: bounds.width, height: ManageListsSheet.rowHeight)
                drawManageRow(row, in: rowRect, isLifted: isLifted)
            }
        }
    }

    private func drawManageRow(_ row: ManageListsRowDisplayItem, in rowRect: CGRect, isLifted: Bool) {
        if isLifted {
            KeelDrawing.drawLifted(rowRect, radius: 6, theme: theme)
        } else if row.isFocused {
            KeelDrawing.fillRoundedRect(rowRect, radius: 6, color: theme.selectedRowOverlay)
        }

        // 6-dot drag grip (`2 × 3` dots in `20 × 24` box)
        for column in [14.4, 17.65] {
            for step in [-3.25, 0, 3.25] {
                let dot = CGRect(x: rowRect.minX + column - 0.95, y: rowRect.midY + step - 0.95, width: 1.9, height: 1.9)
                KeelDrawing.fillRoundedRect(dot, radius: 0.95, color: theme.muted)
            }
        }

        let countFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let trailingEnd: CGFloat
        if row.isAutomatic {
            let swW = KeelMetrics.switchSize.width
            let statusText = row.isHidden ? hiddenLabel : shownLabel
            let statusFont = KeelTypography.font(.callout, tabularDigits: false)
            let statusW = ceil(KeelTypography.measureSingleLine(statusText, font: statusFont).width)
            let statusX = rowRect.maxX - 6 - swW - 8 - statusW
            let statusRect = CGRect(x: statusX, y: rowRect.minY, width: statusW, height: rowRect.height)
            KeelTypography.drawSingleLine(statusText, in: statusRect, font: statusFont, color: theme.muted, alignment: .right)

            let countRect = CGRect(x: statusX - 36, y: rowRect.minY, width: 28, height: rowRect.height)
            KeelTypography.drawSingleLine(row.symbolCountText, in: countRect, font: countFont, color: theme.muted, alignment: .right)
            trailingEnd = countRect.minX - 8
        } else {
            let btnsReserve: CGFloat = 6 + 20 + 8 + 20 + 8
            let countRect = CGRect(x: rowRect.maxX - btnsReserve - 28, y: rowRect.minY, width: 28, height: rowRect.height)
            KeelTypography.drawSingleLine(row.symbolCountText, in: countRect, font: countFont, color: theme.muted, alignment: .right)
            trailingEnd = countRect.minX - 8
        }

        if !row.isRenaming {
            let nameX: CGFloat = 34
            let nameRect = CGRect(x: nameX, y: rowRect.minY, width: max(0, trailingEnd - nameX), height: rowRect.height)
            KeelTypography.drawSingleLine(
                row.displayName,
                in: nameRect,
                font: KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false),
                color: theme.text,
                alignment: .left
            )
        }
    }
}
