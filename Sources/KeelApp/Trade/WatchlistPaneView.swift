import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

// MARK: - Rich Context-Menu Row Codec for KeelMenuView (`LIQUID-GLASS-RULES.md` §8, `MACOS27-MEASURED.md` §6)

/// Encodes section headers, checkmarks, submenu indicators, and Quick Look key hints inside `ContextMenuItemSpec`
/// so `store.overlays.contextMenu` drives `KeelMenuView` and participates natively in `KeelStore.handleEscape()`.
public enum TradeMenuSpecCodec {
    public static func separator(_ index: Int) -> ContextMenuItemSpec {
        ContextMenuItemSpec(id: "sep-\(index)", title: "-")
    }

    public static func header(id: String, title: String) -> ContextMenuItemSpec {
        ContextMenuItemSpec(id: "hdr:\(id)", title: title)
    }

    public static func checkable(
        actionId: String,
        title: String,
        isChecked: Bool,
        isEnabled: Bool = true,
        disabledReason: String? = nil
    ) -> ContextMenuItemSpec {
        let prefix = isChecked ? "chk1:" : "chk0:"
        return ContextMenuItemSpec(
            id: "\(prefix)\(actionId)",
            title: title,
            isEnabled: isEnabled,
            disabledReason: disabledReason
        )
    }

    public static func submenuParent(
        actionId: String,
        title: String,
        isEnabled: Bool = true,
        disabledReason: String? = nil,
        submenu: [ContextMenuItemSpec]? = nil
    ) -> ContextMenuItemSpec {
        var parent = ContextMenuItemSpec(
            id: "sub:\(actionId)",
            title: title,
            isEnabled: isEnabled,
            disabledReason: disabledReason
        )
        parent.submenu = submenu
        return parent
    }

    public static func withShortcut(
        actionId: String,
        title: String,
        shortcutText: String,
        commandId: CommandId? = nil,
        isEnabled: Bool = true,
        disabledReason: String? = nil
    ) -> ContextMenuItemSpec {
        ContextMenuItemSpec(
            id: "key:\(shortcutText):\(actionId)",
            title: title,
            commandId: commandId,
            isEnabled: isEnabled,
            disabledReason: disabledReason
        )
    }

    /// Strips codec prefixes (`chk1:`, `chk0:`, `sub:`, `key:<k>:`) to recover the action identifier.
    public static func actionIdentifier(from rawId: String) -> String {
        if rawId.hasPrefix("chk1:") || rawId.hasPrefix("chk0:") {
            return String(rawId.dropFirst(5))
        }
        if rawId.hasPrefix("sub:") {
            return String(rawId.dropFirst(4))
        }
        if rawId.hasPrefix("key:") {
            let rest = rawId.dropFirst(4)
            if let colon = rest.firstIndex(of: ":") {
                return String(rest[rest.index(after: colon)...])
            }
        }
        return rawId
    }

    /// Converts `[ContextMenuItemSpec]` into `[KeelMenuView.Row]` preserving headers, checkmarks, submenus, and shortcuts.
    public static func toMenuRows(_ specs: [ContextMenuItemSpec]) -> [KeelMenuView.Row] {
        specs.map { spec in
            if spec.title == "-" || spec.id == "sep" || spec.id.hasPrefix("sep-") {
                return .separator
            }
            if spec.id.hasPrefix("hdr:") {
                return .header(spec.title)
            }
            var isChecked: Bool?
            var hasSubmenu = false
            var shortcutText: String?
            if spec.id.hasPrefix("chk1:") {
                isChecked = true
            } else if spec.id.hasPrefix("chk0:") {
                isChecked = false
            } else if spec.id.hasPrefix("sub:") {
                hasSubmenu = true
            } else if spec.id.hasPrefix("key:") {
                let rest = spec.id.dropFirst(4)
                if let colon = rest.firstIndex(of: ":") {
                    shortcutText = String(rest[..<colon])
                }
            }
            return .item(
                KeelMenuView.Item(
                    id: spec.id,
                    title: spec.title,
                    shortcutText: shortcutText,
                    isChecked: isChecked,
                    isEnabled: spec.isEnabled,
                    isDestructive: spec.isDestructive,
                    hasSubmenu: hasSubmenu,
                    disabledReason: spec.disabledReason,
                    submenuRows: spec.submenu.map(toMenuRows)
                )
            )
        }
    }
}

// MARK: - Popover of Lists (`watchlist.pick`, 236 pt Wide, `ANSWERS.md`)

/// `236 pt` Liquid Glass Popover of Lists opened from the Watchlist title pull-down (`PLAN.md` A03, `ANSWERS.md`,
/// `watchlist.html` `.wl-pick`, `watchlist.css`, `sidebar-list-popover-dark.png`, `sidebar-drag-list-dark.png`,
/// `sidebar-new-scanner-list-dark.png`).
///
/// - `28 pt` rows with checkmark on the list on screen, list name, `IB` tag on scanner lists, and symbol count.
/// - Up to `14` lists render unscrolled; with `> 14` lists, `13.5` rows (`378 pt`) show and scroll vertically, scrolled to the active list on open.
/// - Whole-row press-and-drag reorders visible lists (`>= 4 pt`, `0.16 s` make-room, `Esc` revert, 1 drop = 1 Undo step).
/// - Right-click on any row opens that list's own menu (`Rename` / `Delete List…`, or `Hide List`).
/// - Footer holds `New List`, `New Scanner List ›` (opening its 6 presets right beside the row), and `Manage Lists…` (nowhere else in the window per `ANSWERS.md`).
/// Row display item for `WatchlistPickerPopover`, constructible synchronously from `KeelStore` or from `WatchlistPickerPopoverViewModel`.
public struct WatchlistPickerRowDisplayItem: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let symbolCountText: String
    public let isCurrent: Bool
    public let showsCheckmark: Bool
    public let showsIBScannerTag: Bool
    public let isHighlighted: Bool
    public let isLiftedForDrag: Bool
    public let dragTranslationY: Double
    public let contextMenuItems: [ContextMenuItemSpec]
}

@MainActor
public final class WatchlistPickerPopover: KeelFlippedView, KeelThemeable {
    public static let preferredWidth: CGFloat = 300
    public static let rowHeight: CGFloat = KeelMetrics.tableRowHeight
    public static let footerHeight: CGFloat = 13 + 3 * KeelMetrics.tableRowHeight

    public let store: KeelStore

    public private(set) var rows: [WatchlistPickerRowDisplayItem] = []
    public private(set) var listViewportHeightPoints: CGFloat = 252
    public private(set) var scrollsVertically: Bool = false
    public private(set) var initialScrollTargetListId: String?

    public var isScannerSubmenuOpen: Bool = false {
        didSet { cardView.isScannerSubmenuOpen = isScannerSubmenuOpen }
    }

    public var theme: KeelTheme {
        didSet {
            cardView.theme = theme
            needsDisplay = true
            needsLayout = true
        }
    }

    public var popoverCardFrame: CGRect { cardView.frame }

    private let surface = KeelLayerSurfaceView(kind: .popover, theme: .default)
    private let cardView: WatchlistPickerCardView
    private let gestures = OrderedWork()

    public init(
        store: KeelStore,
        theme: KeelTheme = .default
    ) {
        self.store = store
        self.theme = theme
        self.cardView = WatchlistPickerCardView(theme: theme)
        super.init(frame: .zero)
        addSubview(surface)
        addSubview(cardView)
        takesKeyboard(first: { [weak self] in self })
        setAccessibilityElement(true)
        setAccessibilityRole(.popover)

        cardView.onPressRowStart = { [weak self] visibleIndex, y in
            guard let self else { return }
            self.gestures.add {
                await self.store.beginWatchlistPickerRowPress(atVisibleIndex: visibleIndex, startY: Double(y))
            }
        }
        cardView.onPressRowDrag = { [weak self] y in
            guard let self else { return }
            self.gestures.add {
                await self.store.updateWatchlistReorderDrag(currentY: Double(y))
            }
        }
        cardView.onPressRowEnd = { [weak self] cancelled in
            guard let self else { return }
            self.gestures.add {
                await self.store.endWatchlistReorderDrag(cancelled: cancelled)
            }
        }
        cardView.onChooseRow = { [weak self] listId in
            guard let self else { return }
            self.gestures.add { _ = await self.store.selectWatchlist(id: listId) }
        }
        cardView.onContextMenuRow = { [weak self] row, ptInCard in
            guard let self else { return }
            let winPt = self.cardView.convert(ptInCard, to: self)
            self.store.presentContextMenu(
                ContextMenuOverlay(x: Double(winPt.x), y: Double(winPt.y), items: row.contextMenuItems)
            )
        }
        cardView.onNewList = { [weak self] in
            guard let self else { return }
            self.store.keyAnswers.answer { [store = self.store] in _ = await store.startNewWatchlistFlow() }
        }
        cardView.onOpenScannerSubmenu = { [weak self] rowFrameInCard in
            self?.presentScannerSubmenu(forRowFrameInCard: rowFrameInCard)
        }
        cardView.onManageLists = { [weak self] in
            self?.store.openManageWatchlistsSheet()
        }

        reloadFromStore()
    }

    public func reloadFromStore() {
        let loc = store.localizer
        let held = store.effectivePositions.filter { $0.quantity != 0 }.map { $0.contract.symbol }
        let alerts = store.alertEngineState.rules.filter { $0.isEnabled }.compactMap { $0.subject.underlyingSymbol }
        let snap = WatchlistWorkspaceSnapshot(lists: store.watchlists, selectedListId: store.selectedWatchlistId)
        let resolvedVisible = snap.resolvedLists(heldSymbols: held, activeAlertSymbols: alerts).filter { !$0.isHidden }
        let activeId = resolvedVisible.first(where: { $0.id == store.selectedWatchlistId })?.id ?? resolvedVisible.first?.id
        let pkDrag = (store.watchlistUIState.reorderDrag?.kind == .pickerListRow) ? store.watchlistUIState.reorderDrag : nil
        let hi = min(max(0, store.watchlistUIState.pickerHighlightedIndex), max(0, resolvedVisible.count - 1))

        let builtRows: [WatchlistPickerRowDisplayItem] = resolvedVisible.enumerated().map { idx, list in
            let syms = list.symbols
            let isCur = (list.id == activeId)
            let ctxItems: [ContextMenuItemSpec] = list.isAutomatic
                ? [ContextMenuItemSpec(id: "wl-hide:\(list.id)", title: loc.string("watchlist.hideList"))]
                : [
                    ContextMenuItemSpec(id: "wl-ren:\(list.id)", title: loc.string("watchlist.rename")),
                    ContextMenuItemSpec(id: "wl-del:\(list.id)", title: loc.string("watchlist.deleteList"), isDestructive: true)
                ]
            return WatchlistPickerRowDisplayItem(
                id: list.id,
                name: list.localizedDisplayName(using: loc),
                symbolCountText: "\(syms.count)",
                isCurrent: isCur,
                showsCheckmark: isCur,
                showsIBScannerTag: list.isScanner,
                isHighlighted: pkDrag == nil && idx == hi,
                isLiftedForDrag: pkDrag?.hasExceededThreshold == true && pkDrag?.fromIndex == idx,
                dragTranslationY: pkDrag?.translationY(forRowAt: idx) ?? 0.0,
                contextMenuItems: ctxItems
            )
        }

        let scrolls = resolvedVisible.count > WatchlistPickerPopoverViewModel.maxUnscrolledRows
        let slots = scrolls ? WatchlistPickerPopoverViewModel.scrolledVisibleRowSlots : Double(max(1, resolvedVisible.count))
        self.rows = builtRows
        self.scrollsVertically = scrolls
        self.listViewportHeightPoints = CGFloat(slots * WatchlistPickerPopoverViewModel.rowHeightPoints)
        self.initialScrollTargetListId = activeId

        cardView.configure(
            rows: builtRows,
            viewportHeight: listViewportHeightPoints,
            scrollsVertically: scrolls,
            initialScrollTargetId: activeId,
            spokenCount: { loc.format($0 == "1" ? "watchlist.a11y.symbol" : "watchlist.a11y.symbols", $0) },
            footerTitles: [
                loc.string("watchlist.newList"),
                loc.string("watchlist.newScannerList"),
                loc.string("watchlist.manageLists")
            ]
        )
        needsLayout = true
        needsDisplay = true
    }

    public func apply(_ vm: WatchlistPickerPopoverViewModel) {
        let loc = store.localizer
        self.rows = vm.rows.map { r in
            let ctxItems: [ContextMenuItemSpec] = r.contextMenuItems.map { item in
                if item.id.hasPrefix("hideList-") {
                    return ContextMenuItemSpec(id: "wl-hide:\(r.id)", title: loc.string("watchlist.hideList"))
                } else if item.id.hasPrefix("rename-") {
                    return ContextMenuItemSpec(id: "wl-ren:\(r.id)", title: loc.string("watchlist.rename"))
                } else if item.id.hasPrefix("deleteList-") {
                    return ContextMenuItemSpec(id: "wl-del:\(r.id)", title: loc.string("watchlist.deleteList"), isDestructive: true)
                }
                return item
            }
            return WatchlistPickerRowDisplayItem(
                id: r.id,
                name: r.name,
                symbolCountText: r.symbolCountText,
                isCurrent: r.isCurrent,
                showsCheckmark: r.showsCheckmark,
                showsIBScannerTag: r.showsIBScannerTag,
                isHighlighted: r.isHighlighted,
                isLiftedForDrag: r.isLiftedForDrag,
                dragTranslationY: r.dragTranslationY,
                contextMenuItems: ctxItems
            )
        }
        self.scrollsVertically = vm.scrollsVertically
        self.listViewportHeightPoints = CGFloat(vm.listViewportHeightPoints)
        self.initialScrollTargetListId = vm.initialScrollTargetListId
        cardView.configure(
            rows: self.rows,
            viewportHeight: listViewportHeightPoints,
            scrollsVertically: scrollsVertically,
            initialScrollTargetId: initialScrollTargetListId,
            spokenCount: { loc.format($0 == "1" ? "watchlist.a11y.symbol" : "watchlist.a11y.symbols", $0) },
            footerTitles: [vm.newListTitle, vm.newScannerListTitle, vm.manageListsTitle]
        )
        needsLayout = true
        needsDisplay = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var acceptsFirstResponder: Bool { true }

    public var preferredCardSize: CGSize {
        return CGSize(width: Self.preferredWidth, height: 12 + listViewportHeightPoints + 5 + 3 * Self.rowHeight)
    }

    public func place(at anchor: CGRect, within windowBounds: CGRect) {
        frame = windowBounds
        let placed = KeelPlacement.place(
            anchor: anchor,
            size: preferredCardSize,
            preferredSide: .bottom,
            alignment: .start,
            gap: 6,
            bounds: windowBounds.insetBy(dx: 6, dy: 8)
        )
        cardView.frame = placed.frame
        surface.place(in: bounds, card: placed.frame, radius: KeelMetrics.popoverCornerRadius, theme: theme)
        cardView.layoutSubtreeIfNeeded()
        cardView.scrollToActiveRowIfNeeded()
    }

    /// Whether a click at this point of the window is beside the popover: it closes it, on the name of the list that opened it too.
    func isBeside(_ pointInWindow: CGPoint) -> Bool {
        !cardView.frame.contains(convert(pointInWindow, from: nil))
    }

    /// Opens the 6 scanner presets right beside the `New Scanner List ›` row while keeping `WatchlistPickerPopover` open (`sidebar-new-scanner-list-dark.png`).
    public func presentScannerSubmenu(forRowFrameInCard explicitRowRect: CGRect? = nil) {
        isScannerSubmenuOpen = true
        let rowInCard = explicitRowRect ?? cardView.newScannerRowFrame
        let rowInRoot = cardView.convert(rowInCard, to: self)
        let loc = store.localizer
        let items: [ContextMenuItemSpec] = WatchlistScannerPreset.allCases.map { preset in
            ContextMenuItemSpec(
                id: "wl-scan:\(preset.rawValue)",
                title: preset.localizedDisplayName(using: loc),
                isEnabled: true
            )
        }
        store.presentContextMenu(
            ContextMenuOverlay(
                x: Double(rowInRoot.maxX - 4),
                y: Double(rowInRoot.minY - 5),
                items: items
            )
        )
    }

    override public func mouseDown(with event: NSEvent) {
        if isBeside(event.locationInWindow) {
            store.presentContextMenu(nil)
            store.closePopover()
        }
    }

    override public func keyDown(with event: NSEvent) {
        guard let keyInput = MainWindowController.convertKeyEvent(event, in: window) else {
            super.keyDown(with: event)
            return
        }
        answer(event, in: store.keyAnswers) { [store] in await store.handleWatchlistKeyEvent(keyInput) }
    }
}

@MainActor
private final class WatchlistPickerCardView: KeelFlippedView, KeelThemeable {
    private(set) var rows: [WatchlistPickerRowDisplayItem] = []
    private(set) var listViewportHeightPoints: CGFloat = 252
    private(set) var scrollsVertically: Bool = false
    private(set) var initialScrollTargetId: String?
    private(set) var footerTitles: [String] = []

    var isScannerSubmenuOpen: Bool = false {
        didSet { needsDisplay = true }
    }

    var theme: KeelTheme {
        didSet {
            scrollView.applyKeelTheme(theme)
            rowsCanvas.theme = theme
            needsDisplay = true
        }
    }

    var onPressRowStart: ((Int, CGFloat) -> Void)?
    var onPressRowDrag: ((CGFloat) -> Void)?
    var onPressRowEnd: ((Bool) -> Void)?
    var onChooseRow: ((String) -> Void)?
    var onContextMenuRow: ((WatchlistPickerRowDisplayItem, CGPoint) -> Void)?
    var onNewList: (() -> Void)?
    var onOpenScannerSubmenu: ((CGRect) -> Void)?
    var onManageLists: (() -> Void)?

    private let scrollView = KeelScrollView()
    private let rowsCanvas: WatchlistPickerRowsCanvasView
    private var hoveredFooterIndex: Int?
    private var trackingAreaRef: NSTrackingArea?
    private var didInitialScroll = false

    init(theme: KeelTheme) {
        self.theme = theme
        self.rowsCanvas = WatchlistPickerRowsCanvasView(rows: [], theme: theme)
        super.init(frame: .zero)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.documentView = rowsCanvas
        addSubview(scrollView)

        rowsCanvas.onPressStart = { [weak self] idx, y in self?.onPressRowStart?(idx, y) }
        rowsCanvas.onPressDrag = { [weak self] y in self?.onPressRowDrag?(y) }
        rowsCanvas.onPressEnd = { [weak self] cancelled in self?.onPressRowEnd?(cancelled) }
        rowsCanvas.onChoose = { [weak self] listId in self?.onChooseRow?(listId) }
        rowsCanvas.onRightClick = { [weak self] row, ptInRows in
            guard let self else { return }
            let ptInCard = self.rowsCanvas.convert(ptInRows, to: self)
            self.onContextMenuRow?(row, ptInCard)
        }
    }

    func configure(
        rows: [WatchlistPickerRowDisplayItem],
        viewportHeight: CGFloat,
        scrollsVertically: Bool,
        initialScrollTargetId: String?,
        spokenCount: @escaping (String) -> String,
        footerTitles: [String]
    ) {
        self.rows = rows
        self.listViewportHeightPoints = viewportHeight
        self.scrollsVertically = scrollsVertically
        self.initialScrollTargetId = initialScrollTargetId
        self.footerTitles = footerTitles
        rowsCanvas.spokenCount = spokenCount
        rowsCanvas.rows = rows
        needsLayout = true
        needsDisplay = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private var separatorY: CGFloat {
        6 + listViewportHeightPoints + 2.5
    }

    private func footerRowRect(at index: Int) -> CGRect {
        let startY = 6 + listViewportHeightPoints + 5
        return CGRect(
            x: 6,
            y: startY + CGFloat(index) * WatchlistPickerPopover.rowHeight,
            width: max(0, bounds.width - 12),
            height: WatchlistPickerPopover.rowHeight
        )
    }

    var newScannerRowFrame: CGRect {
        footerRowRect(at: 1)
    }

    func scrollToActiveRowIfNeeded() {
        guard !didInitialScroll, scrollsVertically else { return }
        didInitialScroll = true
        guard let activeId = initialScrollTargetId,
              let idx = rows.firstIndex(where: { $0.id == activeId }) else {
            return
        }
        let targetY = CGFloat(idx) * WatchlistPickerPopover.rowHeight
        let viewportH = scrollView.contentView.bounds.height
        if targetY + WatchlistPickerPopover.rowHeight > viewportH {
            let maxScroll = max(0, rowsCanvas.bounds.height - viewportH)
            let centered = min(maxScroll, max(0, targetY - viewportH * 0.5 + WatchlistPickerPopover.rowHeight * 0.5))
            scrollView.contentView.scroll(to: CGPoint(x: 0, y: centered))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    override func layout() {
        super.layout()
        let viewportH = listViewportHeightPoints
        scrollView.frame = CGRect(x: 0, y: 6, width: bounds.width, height: viewportH)
        scrollView.hasVerticalScroller = scrollsVertically
        scrollView.fitDocument { _ in CGFloat(rows.count) * WatchlistPickerPopover.rowHeight }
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

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        var hit: Int?
        for i in 0..<3 where footerRowRect(at: i).contains(pt) {
            hit = i
            break
        }
        if hit != hoveredFooterIndex {
            hoveredFooterIndex = hit
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredFooterIndex != nil {
            hoveredFooterIndex = nil
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let index = (0..<3).first(where: { footerRowRect(at: $0).contains(pt) }) { pressFooter(index) }
    }

    private func pressFooter(_ index: Int) {
        switch index {
        case 0: onNewList?()
        case 1: onOpenScannerSubmenu?(footerRowRect(at: 1))
        default: onManageLists?()
        }
    }

    /// The three commands at the foot are drawn.
    override func accessibilityChildren() -> [Any]? {
        (super.accessibilityChildren() ?? []) + footerTitles.enumerated().map { index, title in
            PageAccessibilityElement.make(label: title, rect: footerRowRect(at: index), in: self) { [weak self] in
                self?.pressFooter(index)
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        // Divider above footer actions (`margin: 2px 14px`)
        let sep = NSBezierPath()
        sep.lineWidth = 1.0
        sep.move(to: CGPoint(x: 14, y: separatorY))
        sep.line(to: CGPoint(x: rect.width - 14, y: separatorY))
        theme.separator.setStroke()
        sep.stroke()

        let titles = footerTitles.count == 3 ? footerTitles : ["New List", "New Scanner List", "Manage Lists…"]
        let font = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)

        for i in 0..<3 {
            let fRect = footerRowRect(at: i)
            let isHi = (hoveredFooterIndex == i) || (i == 1 && isScannerSubmenuOpen)
            if isHi {
                KeelDrawing.fillRoundedRect(fRect, radius: 8, color: theme.selectedRowOverlay)
            }
            let textRect = CGRect(x: fRect.minX + 26, y: fRect.minY, width: max(0, fRect.width - 52), height: fRect.height)
            KeelTypography.drawSingleLine(titles[i], in: textRect, font: font, color: theme.glassInk, alignment: .left)

            if i == 1 {
                let chevRect = CGRect(x: fRect.maxX - 21, y: fRect.midY - 6.5, width: 13, height: 13)
                KeelDrawing.drawIcon(.chevronRight, box: 13, in: chevRect, color: theme.glassInk)
            }
        }
    }
}

@MainActor
private final class WatchlistPickerRowsCanvasView: KeelFlippedView, KeelThemeable {
    var rows: [WatchlistPickerRowDisplayItem] {
        didSet { needsDisplay = true }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onPressStart: ((Int, CGFloat) -> Void)?
    var onPressDrag: ((CGFloat) -> Void)?
    var onPressEnd: ((Bool) -> Void)?
    var onRightClick: ((WatchlistPickerRowDisplayItem, CGPoint) -> Void)?
    var onChoose: ((String) -> Void)?
    var spokenCount: ((String) -> String)?

    private var isPressing = false
    private let scroller = ListDragScroller()

    init(rows: [WatchlistPickerRowDisplayItem], theme: KeelTheme) {
        self.rows = rows
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
    }

    override func accessibilityChildren() -> [Any]? {
        rows.enumerated().map { index, row in
            PageAccessibilityElement.make(
                label: row.name,
                value: spokenCount?(row.symbolCountText),
                rect: CGRect(x: 6, y: CGFloat(index) * WatchlistPickerPopover.rowHeight, width: max(0, bounds.width - 12), height: WatchlistPickerPopover.rowHeight),
                in: self,
                isSelected: row.isCurrent,
                onPress: { [weak self] in self?.onChoose?(row.id) }
            )
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let idx = Int(pt.y / WatchlistPickerPopover.rowHeight)
        guard rows.indices.contains(idx) else { return }
        if event.modifierFlags.contains(.control) {
            onRightClick?(rows[idx], pt)
            return
        }
        isPressing = true
        onPressStart?(idx, pt.y)
    }

    override func rightMouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let idx = Int(pt.y / WatchlistPickerPopover.rowHeight)
        guard rows.indices.contains(idx) else { return }
        onRightClick?(rows[idx], pt)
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
        let countFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)

        let anyRowLifted = rows.contains(where: \.isLiftedForDrag)

        for pass in 0...1 {
            for (idx, row) in rows.enumerated() {
                let isLifted = row.isLiftedForDrag
                if (pass == 0 && isLifted) || (pass == 1 && !isLifted) {
                    continue
                }
                let y = CGFloat(idx) * WatchlistPickerPopover.rowHeight + CGFloat(row.dragTranslationY)
                let rBox = CGRect(x: 6, y: y, width: max(0, bounds.width - 12), height: WatchlistPickerPopover.rowHeight)

                if isLifted {
                    KeelDrawing.drawLifted(rBox, radius: 8, theme: theme)
                } else if !anyRowLifted && (row.isHighlighted || row.isCurrent) {
                    KeelDrawing.fillRoundedRect(
                        rBox,
                        radius: 8,
                        color: row.isHighlighted ? theme.selectedRowOverlay : theme.hoverOverlay
                    )
                }

                if row.showsCheckmark {
                    let ckRect = CGRect(x: rBox.minX + 6, y: rBox.midY - 6.5, width: 13, height: 13)
                    KeelDrawing.drawIcon(.check, box: 13, in: ckRect, color: theme.glassInk)
                }

                let countW = ceil(KeelTypography.measureSingleLine(row.symbolCountText, font: countFont).width) + 2
                let countRect = CGRect(x: rBox.maxX - 8 - countW, y: rBox.minY, width: countW, height: rBox.height)
                KeelTypography.drawSingleLine(row.symbolCountText, in: countRect, font: countFont, color: theme.glassLabel, alignment: .right)

                let nameFont = KeelTypography.systemFont(
                    ofSize: 13,
                    weight: row.isCurrent ? .semibold : .regular,
                    tabularDigits: false
                )
                let nameX = rBox.minX + 25
                var ibReserve: CGFloat = 0
                let ibModel = KeelTagModel(text: "IB", tone: .scannerIB, isCompact: true)
                let ibSize = KeelTagView.measuredSize(for: ibModel)
                if row.showsIBScannerTag {
                    ibReserve = ibSize.width + 6
                }

                let maxNameW = max(24, countRect.minX - 8 - ibReserve - nameX)
                let measuredNameW = min(maxNameW, KeelTypography.measureSingleLine(row.name, font: nameFont).width)
                let nameRect = CGRect(x: nameX, y: rBox.minY, width: measuredNameW, height: rBox.height)
                KeelTypography.drawSingleLine(row.name, in: nameRect, font: nameFont, color: theme.glassInk, alignment: .left)

                if row.showsIBScannerTag {
                    let ibRect = CGRect(
                        x: nameRect.maxX + 6,
                        y: rBox.midY - ibSize.height * 0.5,
                        width: ibSize.width,
                        height: ibSize.height
                    )
                    KeelTagView.draw(model: ibModel, in: ibRect, theme: theme)
                }
            }
        }
    }
}
