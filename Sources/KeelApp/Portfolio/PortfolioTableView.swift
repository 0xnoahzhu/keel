import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// Portfolio 4-tab table container (`Positions`, `Orders`, `Filled`, `Cancelled`) backed by programmatic AppKit `NSTableView`s
/// with sticky headers, column drag-reordering (`> 4 pt`, `Symbol` pinned first, `Esc` revert), bounded right-edge resizing
/// (`[defaultWidth ... 640 pt]`, double-click reset, `Esc` revert), pointer-hover row freeze, `Last` price-tick flash,
/// inline cell pencil-editing, trade-date fill groups with subtotals & provenance pills, and sticky totals footer
/// (`PLAN.md` A02, `FEATURE-SPEC.md` §2, §9.3, `GLASS-KIT.md` R9, `portfolio.html` / `portfolio.css` / `portfolio.js`).
@MainActor
public final class PortfolioTableView: KeelGroundView, KeelThemeable {
    public static let stickyPocketHeight: CGFloat = KeelMetrics.stickyPocketHeight // 80 pt (52 toolbar + 28 header)

    public var portfolioViewModel: PortfolioViewModel {
        didSet {
            guard portfolioViewModel != oldValue else { return }
            syncFromViewModel(previous: oldValue)
        }
    }

    public var localizer: Localizer {
        didSet {
            guard localizer.language != oldValue.language else { return }
            syncLocalizedControls()
            syncFromViewModel(previous: nil)
        }
    }

    /// When `true`, extends the sticky column header to the full `80 pt` (`52 + 28`) toolbar pocket (`GLASS-KIT.md` R9).
    /// Inside `PortfolioPageViewController` (below `AccountSummaryView`), `0` cover height (`28 pt` sticky header) is used.
    public var usesFullBleedStickyPocket: Bool = false {
        didSet {
            needsLayout = true
            stickyHeaderView.needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            tabBar.theme = theme
            assetFilterSegment.theme = theme
            symbolFilterChip.theme = theme
            columnsButton.theme = theme
            cancelAllButton.theme = theme
            replayTagView.theme = theme
            inlineCellEditor.theme = theme
            stickyHeaderView.needsDisplay = true
            stickyFooterView.needsDisplay = true
            for tv in [positionsTableView, ordersTableView, filledTableView, cancelledTableView] {
                tv.syncRowActionsOverlay()
                tv.needsDisplay = true
            }
            needsDisplay = true
        }
    }

    // MARK: - Interaction Callbacks

    public var onSelectTab: ((PortfolioTabId) -> Void)?
    public var onSelectAssetFilter: ((PortfolioAssetFilter) -> Void)?
    public var onClearOrderSymbolFilter: (() -> Void)?
    public var onToggleColumnsPopover: ((_ anchorInSelf: CGRect) -> Void)?

    // Column Header Drag (> 4 pt) & Bounded Edge Resize (<= 640 pt)
    public var onBeginColumnDrag: ((_ column: PortfolioColumnId, _ startX: Double) -> Void)?
    public var onUpdateColumnDrag: ((_ currentX: Double, _ midpoints: [(column: PortfolioColumnId, leftX: Double, rightX: Double)]) -> Void)?
    public var onEndColumnDrag: ((_ cancelled: Bool) -> Void)?
    public var onBeginColumnResize: ((_ column: PortfolioColumnId, _ startX: Double) -> Void)?
    public var onUpdateColumnResize: ((_ currentX: Double) -> Void)?
    public var onEndColumnResize: ((_ cancelled: Bool) -> Void)?
    public var onResetColumnWidth: ((PortfolioColumnId) -> Void)?

    // Hover Freeze & Selection
    public var onPositionsHoverChanged: ((Bool) -> Void)?
    public var onSelectWorkspaceItem: ((_ selection: WorkspaceSelection, _ modifiers: NSEvent.ModifierFlags) -> Void)?
    public var onOpenSymbolOnTrade: ((_ symbol: String, _ openOptionChain: Bool) -> Void)?
    public var onQuickLookRequested: (() -> Void)?
    /// An arrow key has gone to this row.
    var onWalkToWorkspaceItem: ((WorkspaceSelection) -> Void)?
    /// Shift with an arrow key takes one position more into the selection, or one less.
    var onStepMultiSelection: ((_ direction: Int) -> Bool)?
    /// While the preview is open, Return belongs to it.
    var isPreviewOpen: (() -> Bool)?

    // Position & Order Row Actions
    public var onPositionRowAction: ((_ positionId: String, _ actionKind: PositionActionKind) -> Void)?
    public var onJumpToSymbolOrders: ((_ symbol: String, _ primaryOrderId: String?) -> Void)?
    public var onOpenModifyOrderPopover: ((_ orderId: String, _ anchorInSelf: CGRect) -> Void)?
    public var onAskCancelOrder: ((String) -> Void)?
    public var onAskCancelAll: (() -> Void)?
    public var onReviewPendingOrderModification: ((String) -> Void)?
    public var onDropPendingOrderModification: ((String) -> Void)?
    public var onResumeDraft: ((String) -> Void)?
    public var onDiscardDraft: ((String) -> Void)?
    public var onClearRejectedOrder: ((String) -> Void)?
    public var onReplayMoment: ((_ symbol: String, _ happenedAt: Date) -> Void)?

    // Cell Pencil-Edit
    public var onSelectEditableCell: ((_ positionId: String, _ column: PortfolioEditableCellColumn) -> Void)?
    public var onBeginCellEdit: ((_ positionId: String, _ column: PortfolioEditableCellColumn) -> Bool)?
    public var onUpdateCellEditText: ((String) -> Void)?
    public var onStepCellEdit: ((_ direction: Int, _ isShift: Bool) -> Void)?
    public var onCommitCellEdit: ((_ openOrderWindowAfterCommit: Bool) -> Void)?
    public var onCancelCellEdit: (() -> Void)?

    // Notes & Context Menus
    /// The menu of a row. The page does what is chosen, for the rows and for the tiles of the gallery alike.
    var onRowMenu: ((_ menu: PortfolioItemMenu, _ pointInSelf: CGPoint) -> Void)?

    public enum PositionActionKind: Sendable, Hashable {
        case add
        case reduce
        case close
        case options
        case exercise
        case lapse
        case addAlert
    }

    public struct PortfolioMenuActionItem: Sendable {
        public let spec: ContextMenuItemSpec
        public let handler: (@MainActor () -> Void)?

        public init(spec: ContextMenuItemSpec, handler: (@MainActor () -> Void)? = nil) {
            self.spec = spec
            self.handler = handler
        }
    }

    // MARK: - Genuine AppKit NSTableViews (`PLAN.md` A02)

    public let positionsTableView: PortfolioCanvasNSTableView
    public let ordersTableView: PortfolioCanvasNSTableView
    public let filledTableView: PortfolioCanvasNSTableView
    public let cancelledTableView: PortfolioCanvasNSTableView

    private let positionsScrollView = KeelScrollView()
    private let ordersScrollView = KeelScrollView()
    private let filledScrollView = KeelScrollView()
    private let cancelledScrollView = KeelScrollView()
    private var lastPositionsScrollX: CGFloat = 0
    private var lastLaidOutFrame: CGRect = .zero
    private static var userScrollDepth = 0
    private var programmaticScrollDepth = 0
    private var programmaticClipDidChange = false
    private var liveUserScrollViews: Set<ObjectIdentifier> = []

    /// Marks window scroll-wheel or scroller delivery as user-initiated without overriding `NSScrollView`/`NSTableView.scrollWheel`.
    static func withUserScroll(_ run: () -> Void) {
        userScrollDepth += 1
        defer { userScrollDepth = max(0, userScrollDepth - 1) }
        run()
    }

    fileprivate func withProgrammaticScroll(_ run: () -> Void) {
        let isOutermost = (programmaticScrollDepth == 0)
        if isOutermost { programmaticClipDidChange = false }
        programmaticScrollDepth += 1
        run()
        programmaticScrollDepth = max(0, programmaticScrollDepth - 1)
        if isOutermost && programmaticClipDidChange {
            programmaticClipDidChange = false
            reconcilePointerAfterSelfChange(armWhenSpotWasNil: true)
        }
    }

    /// Count of row controls (buttons and inline row controls) actually performed, for tests distinguishing button hits from row double-clicks (`A166`).
    internal private(set) var performedControlCount: Int = 0
    internal func resetPerformedControlCount() { performedControlCount = 0 }
    internal func noteControlPerformed() { performedControlCount += 1 }

    /// Clock used for the 0.6-second post-move control press guard (`A166`).
    public var clock: any KeelClock

    static let postMoveGuardInterval: TimeInterval = 0.6

    /// What the page's own buttons take at the end of the first row (A60).
    var roomForTools: CGFloat = 0 {
        didSet { if roomForTools != oldValue { needsLayout = true; needsDisplay = true } }
    }
    /// Vertical offset of the row that holds `PortfolioPageTools` (`0` on one line, `34` on the second line when wrapped, `A152`).
    public private(set) var toolsBarY: CGFloat = 0
    var onToolsBarYChanged: (() -> Void)?

    private let tabBar: KeelTabBar
    private let assetFilterSegment: KeelSegmentedControl
    private let symbolFilterChip: KeelChip
    let replayTagView: KeelTagView
    private let columnsButton: KeelButton
    private let cancelAllButton: KeelButton


    fileprivate let stickyHeaderView = PortfolioStickyHeaderView()
    fileprivate let stickyFooterView = PortfolioStickyFooterView()
    // Reusable Liquid Glass inline cell pencil-editor (positions `Qty`, `Entry`, `Stop`, `Target`)
    private let inlineCellEditor = InlineCellPencilEditorView()
    private var inlineCellEditorField: EmbeddedCellPencilTextField { inlineCellEditor.field }

    // Cached column geometries & flat row lists
    fileprivate struct ResolvedTrack: Equatable {
        let id: String
        let title: String
        let columnId: PortfolioColumnId?
        let editableColumn: PortfolioEditableCellColumn?
        let x: CGFloat
        let width: CGFloat
        let isNumeric: Bool
        let isPinnedFirst: Bool
        let isMovable: Bool
        let hasResizeGrip: Bool
        let sortDirection: SortDirection?
        let isDragSource: Bool
        let tooltip: String
        /// The decimals of its prices, when one of them has more than cents.
        var decimals = 0
    }

    fileprivate enum OrdersFlatEntry {
        case working(PortfolioWorkingOrderRowViewModel)
        case emptyWorking(String)
        case doneCaption(String)
        case done(PortfolioDoneTodayRowViewModel)
    }

    fileprivate enum FilledFlatEntry {
        case dayHeader(PortfolioFilledDaySectionViewModel)
        case fill(PortfolioFilledRowViewModel)
    }

    fileprivate var positionsTracks: [ResolvedTrack] = []
    fileprivate var positionsContentWidth: CGFloat = 0
    fileprivate var positionsFittedColumnIndices: [Int] = []
    /// Beside the docked panel (`.pk-dock`), the buttons of the current row have a column of their own: at least the prototype's.
    static let dockedActionsWidth: CGFloat = 198
    fileprivate var isDockedCompact: Bool { bounds.width - 28 < 720 }
    /// Too narrow even for that (`.pk-tight`): the buttons lie over the row while the pointer is on it.
    fileprivate var isDockedTight: Bool { bounds.width - 28 - 8 < 600 }
    /// Beside the docked preview the figures and the buttons may not fit side by side: then the
    /// buttons of the selected row have a line of their own under its figures.
    internal private(set) var positionsActionsHaveOwnLine = false
    fileprivate var positionsDropPercent = false
    fileprivate private(set) var twoLinePositionRows = IndexSet()
    fileprivate var ordersTracks: [ResolvedTrack] = []
    fileprivate var filledTracks: [ResolvedTrack] = []
    fileprivate var cancelledTracks: [ResolvedTrack] = []

    fileprivate enum RowIdentity: Hashable, Sendable {
        case position(String)
        case draft(String)
        case loneWorkingOrder(String)
        case orderSentenceSubrow(String)
        case positionsSectionHeader(String)
        case positionsGroupSubtotal(String)
        case positionsTotalFooter(String)
        case workingOrder(String)
        case doneToday(PortfolioDoneTodayRowViewModel.EntryKind, String)
        case ordersCaption(String)
        case ordersEmpty
        case fill(String)
        case filledDayHeader(String)
        case cancelledOrder(String)

        var tab: PortfolioTabId {
            switch self {
            case .position, .draft, .loneWorkingOrder, .orderSentenceSubrow,
                 .positionsSectionHeader, .positionsGroupSubtotal, .positionsTotalFooter:
                return .positions
            case .workingOrder, .doneToday, .ordersCaption, .ordersEmpty:
                return .orders
            case .fill, .filledDayHeader:
                return .filled
            case .cancelledOrder:
                return .cancelled
            }
        }

        /// Canonical identity key: tab, kind and entity id (nowhere a row index).
        var key: String {
            switch self {
            case .position(let id): return "positions:position:\(id)"
            case .draft(let key): return "positions:draft:\(key)"
            case .loneWorkingOrder(let id): return "positions:loneWorkingOrder:\(id)"
            case .orderSentenceSubrow(let id): return "positions:orderSentenceSubrow:\(id)"
            case .positionsSectionHeader(let id): return "positions:sectionHeader:\(id)"
            case .positionsGroupSubtotal(let id): return "positions:groupSubtotal:\(id)"
            case .positionsTotalFooter(let id): return "positions:totalFooter:\(id)"
            case .workingOrder(let id): return "orders:working:\(id)"
            case .doneToday(let kind, let id): return "orders:done:\(kind.rawValue):\(id)"
            case .ordersCaption(let text): return "orders:caption:\(text)"
            case .ordersEmpty: return "orders:empty"
            case .fill(let id): return "filled:fill:\(id)"
            case .filledDayHeader(let id): return "filled:dayHeader:\(id)"
            case .cancelledOrder(let id): return "cancelled:cancelled:\(id)"
            }
        }

        /// Hoverable identity key (`nil` for non-hoverable headers, subtotals, captions, and empty placeholders).
        var hoverKey: String? {
            switch self {
            case .position, .draft, .loneWorkingOrder, .orderSentenceSubrow,
                 .workingOrder, .doneToday, .fill, .cancelledOrder:
                return key
            case .positionsSectionHeader, .positionsGroupSubtotal, .positionsTotalFooter,
                 .ordersCaption, .ordersEmpty, .filledDayHeader:
                return nil
            }
        }
    }

    fileprivate struct TableRowsSnapshot: Equatable {
        struct Entry: Equatable {
            let identity: RowIdentity?
            let height: CGFloat
        }

        let tab: PortfolioTabId
        let entries: [Entry]
    }

    fileprivate struct PointerSpotSnapshot: Equatable {
        let tab: PortfolioTabId
        let windowPoint: CGPoint
        let rowIdentity: RowIdentity?
        let rowTopInWindow: CGFloat?
        let rowHeight: CGFloat?
        let controlId: String?
        let isInTableViewport: Bool
        let rowsSnapshot: TableRowsSnapshot

        func sameUnderPointer(as other: PointerSpotSnapshot) -> Bool {
            tab == other.tab
                && rowIdentity == other.rowIdentity
                && rowTopInWindow == other.rowTopInWindow
                && rowHeight == other.rowHeight
                && controlId == other.controlId
                && isInTableViewport == other.isInTableViewport
        }
    }

    fileprivate var ordersFlatEntries: [OrdersFlatEntry] = []
    fileprivate var filledFlatEntries: [FilledFlatEntry] = []
    fileprivate var emptyFilledText = ""
    fileprivate var emptyCancelledText = ""
    fileprivate var hoveredRowIdentity: RowIdentity?
    var hoveredRowKey: String? { hoveredRowIdentity?.hoverKey }
    fileprivate var lastPointerWindowPoint: CGPoint?
    fileprivate var lastPointerSpot: PointerSpotSnapshot?
    fileprivate var suppressedHoverWindowPoint: CGPoint?
    fileprivate var cachedTableRowsSnapshot: TableRowsSnapshot?
    fileprivate var lastRenderedRowsSnapshot: TableRowsSnapshot?
    fileprivate var needsPostChangeNilSpotCheck = false
    internal var controlGuardUntil: Date?
    fileprivate var userSelectedRowIdentity: RowIdentity?
    fileprivate var cancelledProvenanceFrame: CGRect = .zero
    /// What the controls leave free of each row of the bar.
    private var freeBarSpans: [CGRect] = []
    fileprivate var activeHeaderDragPointerX: CGFloat?
    fileprivate var isSyncingTableSelection = false

    public init(
        portfolioViewModel: PortfolioViewModel,
        localizer: Localizer = .english,
        theme: KeelTheme = .default,
        clock: any KeelClock = SystemClock()
    ) {
        self.portfolioViewModel = portfolioViewModel
        self.localizer = localizer
        self.theme = theme
        self.clock = clock

        self.positionsTableView = PortfolioCanvasNSTableView(tabKind: .positions)
        self.ordersTableView = PortfolioCanvasNSTableView(tabKind: .orders)
        self.filledTableView = PortfolioCanvasNSTableView(tabKind: .filled)
        self.cancelledTableView = PortfolioCanvasNSTableView(tabKind: .cancelled)

        self.tabBar = KeelTabBar(tabs: [], style: .content, theme: theme)
        self.tabBar.keepsRoomForCounts = true
        self.assetFilterSegment = KeelSegmentedControl(segments: [], visualStyle: .content, size: .largeCapsule, fitsTitles: true, theme: theme)
        self.symbolFilterChip = KeelChip(title: "", isSelected: true, showsRemoveButton: true, theme: theme)
        self.symbolFilterChip.preferredHeight = KeelMetrics.controlHeightLarge
        self.replayTagView = KeelTagView(text: "", tone: .warning, theme: theme)
        self.columnsButton = KeelButton(
            title: localizer.string("portfolio.columnsEllipsis"),
            role: .standard,
            size: .largeCapsule,
            theme: theme
        )
        self.cancelAllButton = KeelButton(
            title: localizer.string("portfolio.cancelAllEllipsis"),
            role: .destructive,
            size: .largeCapsule,
            theme: theme
        )

        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(localizer.string("portfolio.a11yTables"))

        setupScrollAndTableViews()
        setupControls()
        KeelPressEnd.watch(self) { [weak self] _ in
            guard let self else { return }
            self.lastPointerWindowPoint = nil
            self.lastPointerSpot = nil
            self.suppressedHoverWindowPoint = nil
            self.clearHoverAndControlState()
        }
        syncFromViewModel()
    }

    override public func viewDidUnhide() {
        super.viewDidUnhide()
        lastPointerSpot = nil
        lastPointerWindowPoint = nil
        needsPostChangeNilSpotCheck = true
        needsLayout = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var acceptsFirstResponder: Bool { true }

    fileprivate var activeCanvasTableView: PortfolioCanvasNSTableView {
        switch portfolioViewModel.activeTab {
        case .positions: return positionsTableView
        case .orders: return ordersTableView
        case .filled: return filledTableView
        case .cancelled: return cancelledTableView
        }
    }

    public var activeNSTableView: NSTableView { activeCanvasTableView }

    public var stickyHeaderHeight: CGFloat {
        (usesFullBleedStickyPocket ? KeelMetrics.toolbarHeight : 0) + KeelMetrics.tableHeaderHeight
    }

    public func columnsButtonAnchorRect(in targetView: NSView) -> CGRect {
        columnsButton.isHidden ? .zero : targetView.convert(columnsButton.bounds, from: columnsButton)
    }

    public func modifyAnchorRect(forOrderId orderId: String, in targetView: NSView) -> CGRect? {
        if portfolioViewModel.activeTab == .positions {
            guard let btnRect = positionsTableView.modifyButtonRect(forOrderId: orderId) else { return nil }
            let shown = btnRect.intersection(positionsScrollView.documentVisibleRect)
            guard !shown.isEmpty else { return nil }
            return targetView.convert(btnRect, from: positionsTableView)
        }
        guard let btnRect = ordersTableView.modifyButtonRect(forOrderId: orderId) else { return nil }
        let shown = btnRect.intersection(ordersScrollView.documentVisibleRect)
        guard !shown.isEmpty else { return nil }
        return targetView.convert(btnRect, from: ordersTableView)
    }

    public func positionHeaderRect(for column: PortfolioColumnId) -> CGRect? {
        guard let track = positionsTracks.first(where: { $0.columnId == column }) else { return nil }
        return CGRect(
            x: track.x - positionsScrollView.contentView.bounds.origin.x,
            y: stickyHeaderView.frame.minY,
            width: track.width,
            height: stickyHeaderView.frame.height
        )
    }

    private func setupScrollAndTableViews() {
        stickyHeaderView.owner = self
        stickyFooterView.owner = self

        let pairs: [(KeelScrollView, PortfolioCanvasNSTableView)] = [
            (positionsScrollView, positionsTableView),
            (ordersScrollView, ordersTableView),
            (filledScrollView, filledTableView),
            (cancelledScrollView, cancelledTableView)
        ]

        for (sv, tv) in pairs {
            tv.owner = self
            tv.headerView = nil // Sticky header is managed by `stickyHeaderView` (`GLASS-KIT.md` R9)
            tv.backgroundColor = .clear
            // Its own columns, which VoiceOver reads, begin at the edge: no inset of macOS.
            tv.style = .plain
            tv.intercellSpacing = .zero
            tv.rowHeight = tv.tabKind == .positions ? PortfolioCanvasNSTableView.positionsRowHeight : PortfolioCanvasNSTableView.lineHeight
            tv.selectionHighlightStyle = .none
            tv.focusRingType = .none
            tv.dataSource = tv
            tv.delegate = tv

            sv.drawsBackground = false
            sv.borderType = .noBorder
            sv.hasVerticalScroller = true
            sv.hasHorizontalScroller = (tv.tabKind == .positions)
            sv.autohidesScrollers = true
            sv.documentView = tv
            sv.contentView.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(tableClipBoundsDidChange(_:)),
                name: NSView.boundsDidChangeNotification,
                object: sv.contentView
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(tableWillStartLiveScroll(_:)),
                name: NSScrollView.willStartLiveScrollNotification,
                object: sv
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(tableDidEndLiveScroll(_:)),
                name: NSScrollView.didEndLiveScrollNotification,
                object: sv
            )
            addSubview(sv)
        }

        // What is scrolled away to the left must not be drawn beside the table.
        stickyHeaderView.clipsToBounds = true
        stickyFooterView.clipsToBounds = true
        addSubview(stickyHeaderView)
        addSubview(stickyFooterView)

        inlineCellEditor.isHidden = true
        inlineCellEditorField.onTextChanged = { [weak self] txt in
            self?.onUpdateCellEditText?(txt)
        }
        inlineCellEditorField.onCommit = { [weak self] openWindow in
            self?.onCommitCellEdit?(openWindow)
        }
        inlineCellEditorField.onCancel = { [weak self] in
            self?.onCancelCellEdit?()
        }
        inlineCellEditorField.onStep = { [weak self] dir, shift in
            self?.onStepCellEdit?(dir, shift)
        }
        inlineCellEditorField.takesKeyboardInPlace()
        positionsTableView.addSubview(inlineCellEditor)
    }

    private func setupControls() {
        addSubview(tabBar)
        addSubview(assetFilterSegment)
        addSubview(symbolFilterChip)
        addSubview(replayTagView)
        addSubview(columnsButton)
        addSubview(cancelAllButton)

        tabBar.onSelectTab = { [weak self] raw in
            if let tab = PortfolioTabId(rawValue: raw) {
                self?.onSelectTab?(tab)
            }
        }
        assetFilterSegment.onSelect = { [weak self] raw in
            if let f = PortfolioAssetFilter(rawValue: raw) {
                self?.onSelectAssetFilter?(f)
            }
        }
        symbolFilterChip.onSelect = { [weak self] in self?.onClearOrderSymbolFilter?() }
        symbolFilterChip.onRemove = { [weak self] in self?.onClearOrderSymbolFilter?() }

        columnsButton.onAction = { [weak self] in
            guard let self else { return }
            self.onToggleColumnsPopover?(self.columnsButton.frame)
        }
        cancelAllButton.onAction = { [weak self] in self?.onAskCancelAll?() }
    }

    private func syncLocalizedControls() {
        setAccessibilityLabel(localizer.string("portfolio.a11yTables"))
        columnsButton.title = localizer.string("portfolio.columnsEllipsis")
        cancelAllButton.title = localizer.string("portfolio.cancelAllEllipsis")
    }

    private func syncFromViewModel(previous: PortfolioViewModel? = nil) {
        let vm = portfolioViewModel
        let tab = vm.activeTab

        tabBar.setAccessibilityLabel(localizer.string("page.portfolio"))
        tabBar.tabs = vm.tabs.map {
            KeelTabItem(id: $0.id.rawValue, title: $0.title, countText: $0.countText)
        }
        tabBar.selectedTabId = tab.rawValue

        assetFilterSegment.isHidden = (tab != .positions)
        if tab == .positions {
            assetFilterSegment.setAccessibilityLabel(localizer.string("a11y.group.assetFilter"))
            assetFilterSegment.segments = vm.positionsTab.filters.map {
                KeelSegmentItem(id: $0.id, title: $0.title)
            }
            assetFilterSegment.selectedId = vm.positionsTab.filters.first(where: \.isSelected)?.id
        }

        if tab == .orders, let sym = vm.ordersTab.symbolFilter {
            symbolFilterChip.isHidden = false
            symbolFilterChip.title = localizer.format("portfolio.onlyFilterChip", sym)
            symbolFilterChip.toolTip = localizer.string("portfolio.showAllSymbolsOrdersTip")
        } else {
            symbolFilterChip.isHidden = true
        }

        if vm.isReplaying, let rpText = vm.replayBannerText {
            replayTagView.isHidden = false
            replayTagView.model = KeelTagModel(text: rpText, tone: .warning)
        } else {
            replayTagView.isHidden = true
        }

        columnsButton.isHidden = (tab != .positions)
        columnsButton.isEnabled = vm.positionsTab.isColumnsButtonEnabled
        columnsButton.disabledReason = vm.positionsTab.columnsButtonDisabledReason

        cancelAllButton.isHidden = (tab != .orders)
        cancelAllButton.isEnabled = vm.ordersTab.canCancelAll
        cancelAllButton.disabledReason = vm.ordersTab.cancelAllDisabledReason

        // Build flattened entries for `Orders` & `Filled`
        ordersFlatEntries.removeAll()
        if vm.ordersTab.workingRows.isEmpty {
            ordersFlatEntries.append(.emptyWorking(vm.ordersTab.emptyText))
        } else {
            if let caption = vm.ordersTab.caption { ordersFlatEntries.append(.doneCaption(caption)) }
            for r in vm.ordersTab.workingRows {
                ordersFlatEntries.append(.working(r))
            }
        }
        if !vm.ordersTab.doneTodayRows.isEmpty {
            ordersFlatEntries.append(.doneCaption(localizer.string("portfolio.doneTodayCaption")))
            for d in vm.ordersTab.doneTodayRows {
                ordersFlatEntries.append(.done(d))
            }
        }

        emptyFilledText = vm.filledTab.emptyText
        emptyCancelledText = vm.cancelledTab.emptyText
        filledFlatEntries.removeAll()
        for sec in vm.filledTab.daySections {
            filledFlatEntries.append(.dayHeader(sec))
            for r in sec.rows {
                filledFlatEntries.append(.fill(r))
            }
        }

        positionsScrollView.hide(tab != .positions)
        ordersScrollView.hide(tab != .orders)
        filledScrollView.hide(tab != .filled)
        cancelledScrollView.hide(tab != .cancelled)
        stickyFooterView.isHidden = (tab != .positions)

        let tabChanged = (previous != nil && previous?.activeTab != tab)
        if tabChanged && lastPointerSpot == nil {
            needsPostChangeNilSpotCheck = true
        }
        invalidateTableRowsSnapshot()
        let prevTracks = positionsTracks
        rebuildColumnTracks()
        let cellsOnly = reloadActiveTableData(armWhenSpotWasNil: tabChanged)
        for tv in [positionsTableView, ordersTableView, filledTableView, cancelledTableView] where tv.tabKind != tab {
            tv.clearRowActionsOverlay()
        }
        syncInlineCellEditor()

        let controlsChanged = previous == nil
            || previous?.activeTab != vm.activeTab
            || previous?.tabs != vm.tabs
            || previous?.positionsTab.filters != vm.positionsTab.filters
            || previous?.positionsTab.headers != vm.positionsTab.headers
            || previous?.positionsTab.isColumnsButtonEnabled != vm.positionsTab.isColumnsButtonEnabled
            || previous?.ordersTab.symbolFilter != vm.ordersTab.symbolFilter
            || previous?.ordersTab.canCancelAll != vm.ordersTab.canCancelAll
            || previous?.ordersTab.cancelAllDisabledReason != vm.ordersTab.cancelAllDisabledReason
            || previous?.ordersTab.workingRows.isEmpty != vm.ordersTab.workingRows.isEmpty
            || previous?.isFrozen != vm.isFrozen
            || previous?.frozenText != vm.frozenText
            || previous?.isReplaying != vm.isReplaying
            || previous?.replayBannerText != vm.replayBannerText
            || prevTracks != positionsTracks

        if !cellsOnly || controlsChanged {
            needsLayout = true
            stickyHeaderView.needsDisplay = true
            stickyFooterView.needsDisplay = true
            needsDisplay = true
        } else if previous?.positionsTab.totalFooterRow != vm.positionsTab.totalFooterRow {
            stickyFooterView.needsDisplay = true
        }
    }

    /// The width that the longest quantity with a part of a share takes; 0 when all are whole ones, which fit as they are.
    private func quantityRoom(_ texts: [String]) -> CGFloat {
        let font = KeelTypography.figures(ofSize: 13)
        return Set(texts).filter { $0.contains(".") }.map { KeelTypography.measureSingleLine($0, font: font).width + 12 }.max()?.rounded(.up) ?? 0
    }

    /// What the longest amount of the unrealized profit takes without its percentage.
    private func unrealizedAmountRoom(_ headers: [PortfolioPositionsHeaderCellViewModel]) -> CGFloat {
        guard let index = headers.firstIndex(where: { $0.columnId == .unrealized }), index > 0 else { return 0 }
        let font = KeelTypography.figures(ofSize: 13)
        return portfolioViewModel.positionsTab.rows.compactMap { row in
            row.cells.indices.contains(index - 1) ? row.cells[index - 1].text.components(separatedBy: " ").first : nil
        }.map { KeelTypography.measureSingleLine($0, font: font).width + 12 }.max()?.rounded(.up) ?? 0
    }

    /// Strike and right of a fill are read before anything else has more room than it needs (`PRF-strategies-7`, A122): the contract first gets
    /// what is free beside the button of the row, then what the time and the side do not use. `room` is there for these three and the button.
    private func roomForFilledNames(in room: CGFloat, time: CGFloat, symbol: CGFloat, side: CGFloat) -> (time: CGFloat, symbol: CGFloat, side: CGFloat, more: CGFloat) {
        let rows = portfolioViewModel.filledTab.daySections.flatMap(\.rows)
        func widest(_ texts: [String], _ head: String, _ weight: NSFont.Weight, figures: Bool = false) -> CGFloat {
            let font = figures ? KeelTypography.figures(ofSize: 13, weight: weight) : KeelTypography.systemFont(ofSize: 13, weight: weight, tabularDigits: true)
            let headFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
            let maxText = texts.map { KeelTypography.measureSingleLine($0, font: font).width }.max() ?? 0
            let headW = KeelTypography.measureSingleLine(localizer.string(head), font: headFont).width
            return max(maxText, headW).rounded(.up) + 12
        }
        let wanted = widest(rows.map(\.instrumentLabel), "portfolio.col.symbol", .semibold)
        guard wanted > symbol else { return (time, symbol, side, 0) }
        let button = ceil(KeelTypography.measureSingleLine(
            localizer.string("portfolio.action.replayThisMoment"), font: KeelTypography.systemFont(ofSize: KeelControlSize.mini.fontSize, weight: .regular, tabularDigits: false)
        ).width) + 22
        let more = min(wanted - symbol, max(0, room - button - time - symbol - side))
        let short = wanted - symbol - more
        let fromTime = min(short, max(0, time - widest(rows.map(\.timeLabel), "portfolio.col.timeET", .regular, figures: true)))
        let fromSide = min(short - fromTime, max(0, side - widest(rows.map(\.sideWord), "portfolio.col.side", .regular)))
        return (time - fromTime, symbol + more + fromTime + fromSide, side - fromSide, more)
    }

    // Prices of one column stand with their points under each other, also where one has four decimals and the others two (G05).

    /// The digits behind the point at the end of a figure: 4 of `0.4567`, 2 of `Mid \u{2264} 185.00`, none of a word.
    static func decimals(of text: String) -> Int {
        guard let point = text.utf8.lastIndex(of: UInt8(ascii: ".")) else { return 0 }
        let digits = text.utf8[text.utf8.index(after: point)...]
        return digits.allSatisfy { $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") } ? digits.count : 0
    }

    /// The decimals that a column of prices leaves room for; 0 when none of them has more than cents.
    private static func priceDecimals(_ texts: [String]) -> Int {
        let most = texts.map(decimals(of:)).max() ?? 0
        return most > 2 ? most : 0
    }

    /// How far left of the edge of its column a price ends.
    fileprivate static func pointInset(_ text: String, in track: ResolvedTrack, font: NSFont) -> CGFloat {
        let own = decimals(of: text)
        guard own > 0, own < track.decimals else { return 0 }
        return KeelTypography.measureSingleLine(String(repeating: "0", count: track.decimals - own), font: font).width
    }

    /// The width that a column of prices needs when one has more than cents; 0 when they fit as they are.
    private static func priceRoom(_ texts: [String], decimals known: Int? = nil) -> CGFloat {
        let most = known ?? priceDecimals(texts)
        guard most > 0 else { return 0 }
        let font = KeelTypography.figures(ofSize: 13)
        return Set(texts).map { text in
            let own = decimals(of: text)
            return KeelTypography.measureSingleLine(text + String(repeating: "0", count: own > 0 ? most - own : 0), font: font).width + 12
        }.max()?.rounded(.up) ?? 0
    }

    private static let priceColumns: Set<PortfolioColumnId> = [
        .averageCost, .dilutedCost, .price, .last, .change, .changeSinceOpen, .bid, .ask, .mid, .spread, .open, .high, .low, .dayRange,
        .previousClose, .vwap, .lastRegular, .high52Weeks, .low52Weeks, .high26Weeks, .low26Weeks, .high13Weeks, .low13Weeks, .auctionPrice,
        .underlyingPrice, .modelPrice, .nav, .navHigh, .navLow
    ]

    private func isPriceColumn(_ header: PortfolioPositionsHeaderCellViewModel) -> Bool {
        header.columnId.map(Self.priceColumns.contains) ?? (header.id == "pf-th-last" || header.id == "pf-th-spx" || header.editableColumn != nil)
    }

    /// Columns aligned on the right that hold word dates rather than Menlo figures.
    fileprivate static let dateColumns: Set<PortfolioColumnId> = [.earnings, .nextDividendDate, .expiry, .lastTradeDay]

    /// What the names and the texts of the columns of Positions need beyond their usual width, and the decimals of the prices, by header.
    private func positionFigureRooms() -> (widths: [String: CGFloat], decimals: [String: Int]) {
        var widths: [String: CGFloat] = [:], decimals: [String: Int] = [:]
        let tab = portfolioViewModel.positionsTab
        let numFont = KeelTypography.figures(ofSize: 13)
        let textFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let headFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
        for (index, header) in tab.headers.enumerated() where index > 0 {
            let usual = KeelTypography.columnWidth(CGFloat(header.width))
            // Reserve room for the sort arrow beside the column header so even longer Chinese labels stay whole at 11 pt (`P28`).
            let named = KeelTypography.measureSingleLine(header.label, font: headFont).width + 18
            if named > usual { widths[header.id] = named.rounded(.up) }
            // The name of a company may be cut, and a large gain is written smaller.
            guard header.columnId != .quantity, header.columnId != .name, header.columnId != .unrealized else { continue }
            let texts = tab.rows.compactMap { $0.cells.indices.contains(index - 1) ? $0.cells[index - 1].text : nil }
            var needed: CGFloat = 0
            if isPriceColumn(header), header.editableColumn != .quantity {
                let most = Self.priceDecimals(texts)
                needed = Self.priceRoom(texts, decimals: most)
                decimals[header.id] = most
            }
            let usesFigures = header.isNumeric && !(header.columnId.map(Self.dateColumns.contains) ?? false)
            let measureFont = usesFigures ? numFont : textFont
            // Every other text is there whole as well: a price of a hundred thousand, a day in Chinese, a long name of IBKR. Only what
            // could be too long is measured, for this happens with every quote. A Menlo figure takes ~8.4 points, a Chinese sign 3 bytes and 13.
            if header.columnId != nil {
                for text in texts where Double(text.utf8.count) * 8.5 > header.width - 20 {
                    needed = max(needed, min(260, KeelTypography.measureSingleLine(text, font: measureFont).width + 10))
                }
            }
            if needed > widths[header.id] ?? 0 { widths[header.id] = needed.rounded(.up) }
        }
        // A last price goes from 184.3550 to 184.36 and back within seconds. The room it once took stays while the same rows and columns
        // are there: a table whose columns move with every trade cannot be read.
        let shown = tab.rows.map(\.id) + tab.headers.map(\.id) + ["\(KeelTypography.columnWidth(100))"]
        if shown == figureRoomsSeen.shown {
            widths.merge(figureRoomsSeen.widths, uniquingKeysWith: max)
            decimals.merge(figureRoomsSeen.decimals, uniquingKeysWith: max)
        }
        figureRoomsSeen = (shown, widths, decimals)
        return (widths, decimals)
    }

    private var figureRoomsSeen: (shown: [String], widths: [String: CGFloat], decimals: [String: Int]) = ([], [:], [:])

    private func rebuildColumnTracks() {
        // What the scroll bar leaves free, where macOS always shows one.
        let availW = max(320, activeScrollView.frame.width > 0 ? activeScrollView.contentSize.width : bounds.width - 28)
        let isDockedCompact = isDockedCompact
        // The name of an option contract is longer in Chinese.
        let contractNameRoom: CGFloat = localizer.language == .english ? 0 : 14
        let vm = portfolioViewModel

        // 1. Positions column tracks (`Q-Peek.src.html` `fitPos` when docked beside 520 pt Peek, else full user widths + trailing actions space)
        let allHeaders = vm.positionsTab.headers
        let isWhatIf = vm.accountHeader.whatIf.isOpen
        var chosenIndices = Array(allHeaders.indices)

        // Beside the docked panel: the prototype's own widths, and a column of 198 pt for the buttons of the row.
        let isTight = isDockedTight
        var dockedWidths: [PortfolioColumnId?: CGFloat] = [:]
        // `10.0371` and `12,345.0371` are read whole (A48).
        let quantityKey = allHeaders.first { $0.columnId == .quantity || $0.id == "pf-th-qty" }?.id
        let positionsRoom = quantityRoom(vm.positionsTab.rows.compactMap { row in
            row.cells.first { $0.columnKey == quantityKey || $0.columnKey == PortfolioColumnId.quantity.rawValue }?.text
        })
        var figureRooms = positionFigureRooms()
        if let quantityKey { figureRooms.widths[quantityKey] = positionsRoom }
        positionsDropPercent = false
        var symbolWidth = KeelTypography.columnWidth(176 + contractNameRoom)
        if isDockedCompact && !allHeaders.isEmpty {
            let tableW = availW - 8
            let actionReserve: CGFloat = isTight ? 0 : positionsActionsWidth
            func width(_ h: PortfolioPositionsHeaderCellViewModel) -> CGFloat {
                h.id == "pf-th-sym" ? symbolWidth : max(dockedWidths[h.columnId] ?? KeelTypography.columnWidth(CGFloat(h.width)), figureRooms.widths[h.id] ?? 0)
            }
            dockedWidths = [
                .quantity: 63, .last: 63, .dayPnL: 88, .averageCost: 70, .dilutedCost: 79, .marketValue: 100, .percentOfNetLiq: 68, .unrealized: 146
            ].mapValues(KeelTypography.columnWidth)
            dockedWidths[.quantity] = max(KeelTypography.columnWidth(63), positionsRoom)
            let coreIds: Set<String> = isWhatIf
                ? ["pf-th-sym", "pf-th-qty", "pf-th-last", "pf-th-spnl"]
                : ["pf-th-sym", "pf-th-qty", "pf-th-last", "pf-th-unr"]
            var keep = Set(allHeaders.indices.filter { coreIds.contains(allHeaders[$0].id) })
            var usedW = keep.reduce(0) { $0 + width(allHeaders[$1]) }
            if !isWhatIf, usedW + actionReserve > tableW, allHeaders.contains(where: { $0.columnId == .unrealized }) {
                // Only the amount fits beside the row actions: the percentage goes first.
                positionsDropPercent = true
                let before = dockedWidths[.unrealized] ?? 0, amounts = max(KeelTypography.columnWidth(104), unrealizedAmountRoom(allHeaders))
                dockedWidths[.unrealized] = amounts
                usedW -= before - amounts
                // If that is still not enough: the name gives way (keeping room for option contract names), then the last price, and no figure is cut (A117).
                let minSymbolWidth = KeelTypography.columnWidth(146 + (localizer.language == .english ? 0 : 20))
                if usedW + actionReserve > tableW {
                    let given = min(usedW + actionReserve - tableW, max(0, symbolWidth - minSymbolWidth))
                    symbolWidth -= given
                    usedW -= given
                }
                if usedW > tableW, let last = allHeaders.firstIndex(where: { $0.id == "pf-th-last" }), keep.remove(last) != nil {
                    usedW -= width(allHeaders[last])
                }
            } else if !isWhatIf, let day = allHeaders.firstIndex(where: { $0.columnId == .dayPnL }),
                      let free = Optional(tableW - actionReserve - width(allHeaders[day])), usedW > free, usedW - KeelTypography.columnWidth(42) <= free {
                // Without the percentage the day's profit or loss has room as well.
                positionsDropPercent = true
                dockedWidths[.unrealized] = KeelTypography.columnWidth(104)
                usedW -= KeelTypography.columnWidth(42)
            }
            // Give-way order (`TEXT-SIZES.md` §6): Earnings -> % of net liq -> Value -> Diluted cost (last optional to drop).
            let byImportance: [PortfolioColumnId] = isWhatIf ? [] : [.dayPnL, .averageCost, .dilutedCost, .marketValue, .percentOfNetLiq]
            let ranked = byImportance.compactMap { id in allHeaders.firstIndex { $0.columnId == id } } + Array(allHeaders.indices)
            for idx in ranked where !keep.contains(idx) {
                let w = width(allHeaders[idx])
                if usedW + w + actionReserve <= tableW {
                    keep.insert(idx)
                    usedW += w
                }
            }
            chosenIndices = allHeaders.indices.filter { keep.contains($0) }
        } else if vm.positionsTab.hasDefaultColumns {
            // Nobody has asked for just these columns: drop Earnings -> % of net liq -> Value -> Diluted cost (`TEXT-SIZES.md` §6).
            func width(_ h: PortfolioPositionsHeaderCellViewModel) -> CGFloat {
                max(KeelTypography.columnWidth(CGFloat(h.width)), figureRooms.widths[h.id] ?? 0)
            }
            var all = allHeaders.reduce(8 + positionsActionsWidth) { $0 + width($1) }
            for leaving in PortfolioColumnId.firstToLeave where all > availW {
                guard let index = allHeaders.firstIndex(where: { $0.columnId == leaving }) else { continue }
                all -= width(allHeaders[index])
                chosenIndices.removeAll { $0 == index }
            }
        }
        positionsFittedColumnIndices = chosenIndices

        var posX: CGFloat = 4
        var pTracks: [ResolvedTrack] = []
        for idx in chosenIndices {
            let h = allHeaders[idx]
            let usual = !isDockedCompact ? KeelTypography.columnWidth(CGFloat(h.width)) : (h.id == "pf-th-sym" ? symbolWidth : dockedWidths[h.columnId] ?? KeelTypography.columnWidth(CGFloat(h.width)))
            let w = max(usual, figureRooms.widths[h.id] ?? 0)
            pTracks.append(
                ResolvedTrack(
                    id: h.id,
                    title: h.label,
                    columnId: h.columnId,
                    editableColumn: h.editableColumn,
                    x: posX,
                    width: w,
                    isNumeric: h.isNumeric,
                    isPinnedFirst: h.isPinnedFirst,
                    isMovable: h.isMovable && !isDockedCompact,
                    hasResizeGrip: h.hasResizeGrip && !isDockedCompact,
                    sortDirection: h.sortDirection,
                    isDragSource: h.isDragSource,
                    tooltip: h.tooltip,
                    decimals: figureRooms.decimals[h.id] ?? 0
                )
            )
            posX += w
        }
        positionsTracks = pTracks
        // Selected row's 4 action buttons never cover a figure: when narrow (docked or default columns) they take a row of their own.
        let roomForActions = positionsActionsWidth
        positionsActionsHaveOwnLine = (isDockedCompact || vm.positionsTab.hasDefaultColumns) && roomForActions > 0 && posX + 4 + roomForActions > availW
        let twoLineRows = IndexSet(vm.positionsTab.rows.indices.filter {
            let row = vm.positionsTab.rows[$0]
            return PortfolioCanvasNSTableView.needsTwoLines(row, column: pTracks.first?.width ?? 0, owner: self)
                || (positionsActionsHaveOwnLine && row.isSelected && !row.hoverActions.isEmpty)
        })
        if twoLineRows != twoLinePositionRows {
            let changed = twoLineRows.symmetricDifference(twoLinePositionRows).filteredIndexSet { $0 < positionsTableView.numberOfRows }
            twoLinePositionRows = twoLineRows
            invalidateTableRowsSnapshot()
            withProgrammaticScroll {
                let savedOrigin = positionsScrollView.contentView.bounds.origin
                let singleGrownRow = (changed.count == 1 && changed.first.map(twoLineRows.contains) == true) ? changed.first : nil
                let keepOrigin = singleGrownRow.map { savedOrigin.y <= positionsTableView.rect(ofRow: $0).minY + 0.5 } ?? false
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0
                    positionsTableView.noteHeightOfRows(withIndexesChanged: changed)
                }
                if keepOrigin && abs(positionsScrollView.contentView.bounds.origin.y - savedOrigin.y) > 0.25 {
                    positionsScrollView.contentView.scroll(to: savedOrigin)
                    positionsScrollView.reflectScrolledClipView(positionsScrollView.contentView)
                }
            }
        }
        let actionTailW: CGFloat = isTight ? 0 : max(isWhatIf ? 24 : 0, positionsActionsHaveOwnLine ? 0 : positionsActionsWidth)
        positionsContentWidth = max(availW, posX + 4 + actionTailW)
        positionsTableView.contentWidth = positionsContentWidth

        // 2. Orders column tracks (`Order | Symbol | Qty | Price | [Distance | TIF | Hours] | State | [Time] | Actions`)
        var oTracks: [ResolvedTrack] = []
        var ox: CGFloat = 4
        func addSimpleTrack(to list: inout [ResolvedTrack], x: inout CGFloat, id: String, title: String, width: CGFloat, numeric: Bool = false, decimals: Int = 0) {
            list.append(
                ResolvedTrack(
                    id: id,
                    title: title,
                    columnId: nil,
                    editableColumn: nil,
                    x: x,
                    width: width,
                    isNumeric: numeric,
                    isPinnedFirst: list.isEmpty,
                    isMovable: false,
                    hasResizeGrip: false,
                    sortDirection: nil,
                    isDragSource: false,
                    tooltip: "",
                    decimals: decimals
                )
            )
            x += width
        }

        // 12:10 prototype (`TEXT-SIZES.md` §5): Orders columns `124, 48, 46, 64, 100, 36, 44, >= 252 (State), 74 (Time), 172 (Actions)` (min 960 pt).
        let tifW: CGFloat = localizer.language == .english ? 36 : 48
        let hoursW: CGFloat = 44
        let timeHeadTitle = vm.ordersTab.doneTodayRows.isEmpty ? "" : localizer.string("portfolio.col.timeET")
        let timeHeadFont = KeelTypography.font(.subheadline, tabularDigits: false)
        let timeValueFont = KeelTypography.figures(ofSize: 13)
        var ordersTimeW = KeelTypography.columnWidth(74)
        if !timeHeadTitle.isEmpty {
            ordersTimeW = max(ordersTimeW, ceil(KeelTypography.measureSingleLine(timeHeadTitle, font: timeHeadFont).width) + 10)
        }
        for entry in ordersFlatEntries {
            if case .done(let row) = entry, let tm = row.timeLabel, !tm.isEmpty {
                ordersTimeW = max(ordersTimeW, ceil(KeelTypography.measureSingleLine(tm, font: timeValueFont).width) + 10)
            }
        }
        let orderPrices = ordersFlatEntries.compactMap { entry -> String? in
            switch entry {
            case .working(let row): row.priceCellText
            case .done(let row): row.priceText
            case .emptyWorking, .doneCaption: nil
            }
        }
        let orders = orderColumns(
            in: availW - 8,
            tifWidth: KeelTypography.columnWidth(tifW),
            hoursWidth: KeelTypography.columnWidth(hoursW),
            timeWidth: ordersTimeW
        )
        addSimpleTrack(to: &oTracks, x: &ox, id: "ord", title: localizer.string("portfolio.col.order"), width: orders.order)
        addSimpleTrack(to: &oTracks, x: &ox, id: "sym", title: localizer.string("portfolio.col.symbol"), width: orders.symbol)
        addSimpleTrack(to: &oTracks, x: &ox, id: "qty", title: localizer.string("portfolio.col.qty"), width: orders.quantity, numeric: true)
        if orders.price > 0 {
            addSimpleTrack(to: &oTracks, x: &ox, id: "px", title: localizer.string("portfolio.col.price"), width: orders.price, numeric: true, decimals: Self.priceDecimals(orderPrices))
        }
        if orders.showsDistance {
            addSimpleTrack(to: &oTracks, x: &ox, id: "dist", title: localizer.string("portfolio.col.distance"), width: orders.distance)
        }
        if orders.showsTimes {
            addSimpleTrack(to: &oTracks, x: &ox, id: "tif", title: localizer.string("portfolio.col.tif"), width: KeelTypography.columnWidth(tifW))
            addSimpleTrack(to: &oTracks, x: &ox, id: "hrs", title: localizer.string("portfolio.col.hours"), width: KeelTypography.columnWidth(hoursW))
        }
        addSimpleTrack(to: &oTracks, x: &ox, id: "state", title: localizer.string("portfolio.col.state"), width: orders.last)
        if !isDockedCompact {
            // T23: working orders have no placedAt; Done today rows display their finished time here.
            addSimpleTrack(to: &oTracks, x: &ox, id: "time", title: timeHeadTitle, width: ordersTimeW)
        }
        ordersTracks = oTracks

        // 3. Filled column tracks (`Time (ET) | Symbol | Side | Qty | Price | [Session and venue | Commission] | Realized P&L`, min 960 pt per 11:25 `TEXT-SIZES.md` §5)
        var fTracks: [ResolvedTrack] = []
        var fx: CGFloat = 4
        let filledRoom = quantityRoom(vm.filledTab.daySections.flatMap(\.rows).map(\.quantityText))
        let filledPrices = vm.filledTab.daySections.flatMap(\.rows).map(\.priceText)
        let filledPrice = max(KeelTypography.columnWidth(isDockedCompact ? 79 : 81), Self.priceRoom(filledPrices))
        let filledDecimals = Self.priceDecimals(filledPrices)
        let filledQuantity = max(KeelTypography.columnWidth(isDockedCompact ? 58 : 60), filledRoom)
        let filledNames = roomForFilledNames(
            in: availW - 8 - filledQuantity - filledPrice - KeelTypography.columnWidth(isDockedCompact ? 97 : 166 + 104 + 104),
            time: KeelTypography.columnWidth(isDockedCompact ? 107 : 111), symbol: KeelTypography.columnWidth((isDockedCompact ? 128 : 130) + contractNameRoom),
            side: KeelTypography.columnWidth(isDockedCompact ? 58 : 56)
        )
        if isDockedCompact {
            let fixedSum: CGFloat = 107 + 128 + contractNameRoom + 58 + 150
            let realW = max(97, availW - 8 - KeelTypography.columnWidth(fixedSum) - filledQuantity - filledPrice - filledNames.more)
            addSimpleTrack(to: &fTracks, x: &fx, id: "time", title: localizer.string("portfolio.col.timeET"), width: filledNames.time)
            addSimpleTrack(to: &fTracks, x: &fx, id: "sym", title: localizer.string("portfolio.col.symbol"), width: filledNames.symbol)
            addSimpleTrack(to: &fTracks, x: &fx, id: "side", title: localizer.string("portfolio.col.side"), width: filledNames.side)
            addSimpleTrack(to: &fTracks, x: &fx, id: "qty", title: localizer.string("portfolio.col.qty"), width: filledQuantity, numeric: true)
            addSimpleTrack(to: &fTracks, x: &fx, id: "px", title: localizer.string("portfolio.col.price"), width: filledPrice, numeric: true, decimals: filledDecimals)
            addSimpleTrack(to: &fTracks, x: &fx, id: "real", title: localizer.string("portfolio.col.realizedPnL"), width: realW, numeric: true)
        } else {
            let fixedSum: CGFloat = 111 + 130 + contractNameRoom + 56 + 104 + 104 + 148
            let venueW = max(166, availW - 8 - KeelTypography.columnWidth(fixedSum) - filledQuantity - filledPrice - filledNames.more)
            addSimpleTrack(to: &fTracks, x: &fx, id: "time", title: localizer.string("portfolio.col.timeET"), width: filledNames.time)
            addSimpleTrack(to: &fTracks, x: &fx, id: "sym", title: localizer.string("portfolio.col.symbol"), width: filledNames.symbol)
            addSimpleTrack(to: &fTracks, x: &fx, id: "side", title: localizer.string("portfolio.col.side"), width: filledNames.side)
            addSimpleTrack(to: &fTracks, x: &fx, id: "qty", title: localizer.string("portfolio.col.qty"), width: filledQuantity, numeric: true)
            addSimpleTrack(to: &fTracks, x: &fx, id: "px", title: localizer.string("portfolio.col.price"), width: filledPrice, numeric: true, decimals: filledDecimals)
            addSimpleTrack(to: &fTracks, x: &fx, id: "venue", title: localizer.string("portfolio.col.sessionAndVenue"), width: venueW)
            addSimpleTrack(to: &fTracks, x: &fx, id: "comm", title: localizer.string("portfolio.col.commission"), width: KeelTypography.columnWidth(104), numeric: true)
            addSimpleTrack(to: &fTracks, x: &fx, id: "real", title: localizer.string("portfolio.col.realizedPnL"), width: KeelTypography.columnWidth(104), numeric: true)
        }
        filledTracks = fTracks

        // 4. Cancelled column tracks (`Time (ET) | Symbol | Order | Qty | [TIF] | Reason`)
        var cTracks: [ResolvedTrack] = []
        var cx: CGFloat = 4
        let cancelled = cancelledColumns(in: availW - 8)
        addSimpleTrack(to: &cTracks, x: &cx, id: "time", title: localizer.string("portfolio.col.timeET"), width: KeelTypography.columnWidth(isDockedCompact ? 88 : 102))
        addSimpleTrack(to: &cTracks, x: &cx, id: "sym", title: localizer.string("portfolio.col.symbol"), width: cancelled.symbol)
        addSimpleTrack(to: &cTracks, x: &cx, id: "ord", title: localizer.string("portfolio.col.order"), width: cancelled.order)
        addSimpleTrack(to: &cTracks, x: &cx, id: "qty", title: localizer.string("portfolio.col.qty"), width: cancelled.quantity, numeric: true)
        if cancelled.showsTimes {
            addSimpleTrack(to: &cTracks, x: &cx, id: "tif", title: localizer.string("portfolio.col.tif"), width: KeelTypography.columnWidth(52))
        }
        addSimpleTrack(to: &cTracks, x: &cx, id: "reason", title: localizer.string("portfolio.col.reason"), width: cancelled.last)
        cancelledTracks = cTracks

        switch vm.activeTab {
        case .positions:
            syncNSTableColumns(positionsTableView, tracks: positionsTracks)
        case .orders:
            syncNSTableColumns(ordersTableView, tracks: ordersTracks)
        case .filled:
            syncNSTableColumns(filledTableView, tracks: filledTracks)
        case .cancelled:
            syncNSTableColumns(cancelledTableView, tracks: cancelledTracks)
        }
    }

    // MARK: What Names an Order

    /// The widths of what names an order, and which other columns there is room for beside them.
    private struct OrderColumns {
        var order: CGFloat
        var symbol: CGFloat
        var quantity: CGFloat
        var price: CGFloat = 0
        var showsDistance = false
        var distance: CGFloat = 0
        var showsTimes = false
        /// State or reason: it takes what is left.
        var last: CGFloat = 0

        var named: CGFloat { order + symbol + quantity + price }
    }

    /// Contract, type and price of every order are read whole: their columns are as wide as the widest of them (N46, N47, N52).
    /// Where that leaves too little, distance goes first, then time in force and hours, as beside the docked panel.
    private func orderColumns(in width: CGFloat, tifWidth: CGFloat, hoursWidth: CGFloat, timeWidth: CGFloat) -> OrderColumns {
        let bold = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: true)
        let body = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let fig = KeelTypography.figures(ofSize: 13)
        func room(_ text: String, _ font: NSFont) -> CGFloat { KeelTypography.measureSingleLine(text, font: font).width + 10 }
        let tag = KeelTagView.measuredSize(
            for: KeelTagModel(text: localizer.string("portfolio.outsideKeelTag"), tone: .neutral, isCompact: true)
        ).width + 6
        let haltedTag = KeelTagView.measuredSize(
            for: KeelTagModel(text: localizer.string("trade.halted"), tone: .danger, isCompact: true)
        ).width + 6
        var needed = OrderColumns(order: 0, symbol: 0, quantity: 0)
        var prices: [String] = [], namesPrices = true
        func take(_ words: String, _ mark: CGFloat, _ symbol: String, _ symMark: CGFloat, _ quantity: String, _ price: String) {
            needed.order = max(needed.order, room(words, bold) + mark)
            namesPrices = namesPrices && (words.contains(price) || !price.contains(where: \.isNumber))
            needed.symbol = max(needed.symbol, room(symbol, body) + symMark)
            needed.quantity = max(needed.quantity, room(quantity, fig))
            needed.price = max(needed.price, room(price, fig))
            prices.append(price)
        }
        var state: CGFloat = 0
        // An option can stand far from its last price: "43.7% below last" is read whole, too (`A93`).
        var distance = KeelTypography.columnWidth(100)
        let callout = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
        for entry in ordersFlatEntries {
            switch entry {
            case .working(let row):
                distance = max(distance, room(row.distanceText, callout))
                let stateFont = row.pendingModification != nil ? bold.withSize(11) : body.withSize(11)
                state = max(state, Self.widthInTwoLines(row.pendingModification?.summaryChipText ?? row.statusDetailText, font: stateFont))
                // Beside the docked panel the mark stands where the words leave room for it: the preview says it too.
                take(
                    row.titleText, row.isPlacedInAnotherApp && !isDockedCompact ? tag : 0,
                    row.instrumentDisplayLabel, row.haltedHelp != nil ? haltedTag : 0,
                    row.quantityText, row.priceCellText
                )
            case .done(let row):
                take(row.titleText, 0, row.instrumentLabel, 0, row.quantityText, row.priceText)
            case .emptyWorking, .doneCaption:
                break
            }
        }
        needed.price = max(needed.price, Self.priceRoom(prices))
        let usual = isDockedCompact
            ? OrderColumns(order: 126, symbol: 56, quantity: 79, price: 74)
            : OrderColumns(order: 124, symbol: 48, quantity: 46, price: 64)
        let behind = isDockedCompact ? 0 : timeWidth
        let buttons = KeelTypography.columnWidth(isDockedCompact ? 164 : Self.ordersWideActionsWidth)
        let times = tifWidth + hoursWidth
        // 12:10 prototype: State is at least 252 pt in wide mode and takes all free room left of Time (74+) + Actions (172).
        let leastLast = isDockedCompact ? max(110, state + 12 + buttons) : max(252, state + 12)
        func columns(_ needed: OrderColumns, _ usual: OrderColumns) -> OrderColumns {
            fitted(
                needed: needed, usual: usual, in: width, options: isDockedCompact ? [] : [distance, times],
                behind: behind, buttons: buttons, leastLast: leastLast, keepsTimes: true
            )
        }
        func isCut(_ columns: OrderColumns) -> Bool { columns.named + columns.last > width || columns.order < needed.order }
        let all = columns(needed, usual)
        guard isDockedCompact, isCut(all) else { return all }
        // Too tight (A89): the columns of short words give up their spare room first. Then the price goes when it stands in the words of
        // every order as well. Only after that the words break into two lines.
        let close = OrderColumns(order: usual.order, symbol: 48, quantity: 42, price: 54)
        let narrow = columns(needed, close)
        guard namesPrices, isCut(narrow) else { return narrow }
        var fewer = needed, without = close
        (fewer.price, without.price) = (0, 0)
        return columns(fewer, without)
    }

    /// The least width at which `text` stands whole in two lines.
    private static func widthInTwoLines(_ text: String, font: NSFont) -> CGFloat {
        let whole = KeelTypography.measureSingleLine(text, font: font).width
        var width = (whole / 2).rounded(.up)
        while width < whole {
            let lines = KeelTypography.inTwoLines(text, font: font, width: width)
            if lines.count == 2, lines.allSatisfy({ KeelTypography.fits($0, font: font, width: width) }) { return width }
            width += 4
        }
        return whole
    }

    private func cancelledColumns(in width: CGFloat) -> OrderColumns {
        let bold = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: false)
        let body = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let fig = KeelTypography.figures(ofSize: 13)
        var needed = OrderColumns(order: 0, symbol: 0, quantity: 0)
        for row in portfolioViewModel.cancelledTab.rows {
            needed.order = max(needed.order, KeelTypography.measureSingleLine(row.orderSummaryText, font: body).width + 10)
            needed.symbol = max(needed.symbol, KeelTypography.measureSingleLine(row.instrumentLabel, font: bold).width + 10)
            needed.quantity = max(needed.quantity, KeelTypography.measureSingleLine(row.quantityText, font: fig).width + 10)
        }
        let usual = isDockedCompact ? OrderColumns(order: 124, symbol: 60, quantity: 56) : OrderColumns(order: 150, symbol: 64, quantity: 65)
        return fitted(
            needed: needed, usual: usual, in: width,
            // No distance here: its place is empty, so that the time in force is what goes.
            options: isDockedCompact ? [] : [0, KeelTypography.columnWidth(52)],
            behind: KeelTypography.columnWidth(isDockedCompact ? 88 : 102),
            buttons: KeelTypography.columnWidth(isDockedCompact ? 156 : 168),
            leastLast: isDockedCompact ? 110 : 160
        )
    }

    /// `options` are the widths of the columns that can go, the first one first.
    private func fitted(
        needed: OrderColumns, usual: OrderColumns, in width: CGFloat, options: [CGFloat], behind: CGFloat, buttons: CGFloat, leastLast: CGFloat,
        keepsTimes: Bool = false
    ) -> OrderColumns {
        func scaled(_ usual: CGFloat, _ needed: CGFloat) -> CGFloat { max(KeelTypography.columnWidth(usual), needed) }
        var columns = OrderColumns(
            order: scaled(usual.order, needed.order),
            symbol: scaled(usual.symbol, needed.symbol),
            quantity: scaled(usual.quantity, needed.quantity),
            price: usual.price == 0 ? 0 : scaled(usual.price, needed.price)
        )
        let isWider = columns.named > KeelTypography.columnWidth(usual.named)
        var shown = options
        func left() -> CGFloat { width - behind - columns.named - shown.reduce(0, +) }
        // With the usual widths the columns stay as they are, in a narrow window too.
        // How long an order works and in which hours does not go for one long name (`REH-O6`): that breaks into two lines or is shortened
        // first. It goes only where the state could not be read even then, as in the smallest window.
        let spare = keepsTimes ? max(0, columns.order - KeelTypography.columnWidth(usual.order)) : 0
        while isWider, !shown.isEmpty, left() + (shown.count == 1 ? spare : 0) < leastLast { shown.removeFirst() }
        if left() < leastLast, isWider {
            // The words of the order break into two lines before a contract or a price is cut.
            columns.order = max(KeelTypography.columnWidth(usual.order), columns.order - (leastLast - left()))
        }
        columns.showsDistance = options.count == 2 && shown.count == 2
        columns.distance = options.first ?? 0
        columns.showsTimes = options.count == 2 && !shown.isEmpty
        columns.last = max(leastLast, left() - buttons)
        return columns
    }

    /// The room behind the columns that the widest set of buttons needs, in the language and the size in use.
    private var positionsActionsWidth: CGFloat {
        var widest: CGFloat = 0, seen: Set<[String]> = []
        for row in portfolioViewModel.positionsTab.rows where !row.hoverActions.isEmpty {
            guard seen.insert(row.hoverActions.map(\.title) + [String(row.kind == .position)]).inserted else { continue }
            widest = max(widest, positionsTableView.actionsWidth(of: row, in: self))
        }
        return widest == 0 ? 0 : max(Self.dockedActionsWidth, widest + 16)
    }

    /// The buttons show in the selected row and in the one under the pointer. Too narrow for them, only the pointer brings them; with
    /// a line of their own, only the selection does, so that no row grows under a moving pointer.
    fileprivate func showsActions(of row: PortfolioPositionsTableRowViewModel, isHovered: Bool) -> Bool {
        guard !row.hoverActions.isEmpty else { return false }
        if positionsActionsHaveOwnLine { return row.isSelected }
        // The preview of the chosen row stands beside it, with its own buttons: they do not cover the numbers of that row (`A102`).
        if row.isSelected, isDockedCompact { return positionsTableView.hasRoomForActions(of: row, in: self) }
        return row.isSelected || isHovered
    }

    /// The buttons that a row of Positions shows now, and that row, in the coordinates of the table (for tests).
    func shownActionRects(ofRow row: Int) -> (row: CGRect, buttons: [CGRect]) { positionsTableView.shownActionRects(ofRow: row, in: self) }

    /// Visible Positions columns in display order (for tests).
    var visiblePositionColumns: [PortfolioColumnId] { positionsTracks.compactMap(\.columnId) }

    /// Right edge of the rightmost visible Positions column (for tests).
    var lastPositionTrackMaxX: CGFloat { positionsTracks.last.map { $0.x + $0.width } ?? 0 }

    /// Width of the Orders `State` column (for tests).
    var ordersStateTrackWidth: CGFloat { ordersTracks.first { $0.id == "state" }?.width ?? 0 }

    /// Orders column widths in display order (for tests).
    var ordersTrackWidths: [(id: String, width: CGFloat)] { ordersTracks.map { ($0.id, $0.width) } }

    /// Trailing actions column reserved right of `Time` on wide Orders (172 pt per 12:10 `TEXT-SIZES.md` §5).
    static let ordersWideActionsWidth: CGFloat = 172

    /// Trailing actions column reserved on wide Filled (148 pt; Filled keeps its own room).
    static let filledWideActionsWidth: CGFloat = 148

    /// Right edge of the rightmost Orders column plus wide trailing actions reserve (for tests).
    var ordersTotalTrackWidth: CGFloat { (ordersTracks.last.map { $0.x + $0.width } ?? 0) + (isDockedCompact ? 0 : Self.ordersWideActionsWidth) }

    /// Right edge of the rightmost Filled column plus wide trailing actions reserve (for tests).
    var filledTotalTrackWidth: CGFloat { (filledTracks.last.map { $0.x + $0.width } ?? 0) + (isDockedCompact ? 0 : Self.filledWideActionsWidth) }

    private func syncNSTableColumns(_ tableView: NSTableView, tracks: [ResolvedTrack]) {
        while tableView.tableColumns.count > tracks.count {
            if let last = tableView.tableColumns.last {
                tableView.removeTableColumn(last)
            }
        }
        while tableView.tableColumns.count < tracks.count {
            let idx = tableView.tableColumns.count
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("col-\(idx)"))
            tableView.addTableColumn(col)
        }
        for (idx, track) in tracks.enumerated() where idx < tableView.tableColumns.count {
            let col = tableView.tableColumns[idx]
            // The time of what is done stands under no head; VoiceOver has to name it all the same.
            col.title = track.id == "time" && track.title.isEmpty ? localizer.string("portfolio.col.timeET") : track.title
            col.minWidth = 24
            col.maxWidth = 800
            col.width = track.width
        }
    }

    @discardableResult
    private func reloadActiveTableData(armWhenSpotWasNil: Bool = false) -> Bool {
        let tv: PortfolioCanvasNSTableView
        switch portfolioViewModel.activeTab {
        case .positions: tv = positionsTableView
        case .orders: tv = ordersTableView
        case .filled: tv = filledTableView
        case .cancelled: tv = cancelledTableView
        }
        isSyncingTableSelection = true
        defer { isSyncingTableSelection = false }
        var selected = tv.selectedRowIndicesInViewModel()
        let first = selected.first
        if portfolioViewModel.activeTab == .positions {
            selected.formUnion(IndexSet(portfolioViewModel.positionsTab.rows.indices.filter { portfolioViewModel.positionsTab.rows[$0].isMultiSelected }))
        }
        // Rows marked otherwise than the store has them are put right with the next quote.
        guard !redrawsChangedCells(of: tv) || tv.selectedRowIndexes != selected else {
            if tv.hasActivePress { tv.validateActivePress(in: self) }
            return true
        }
        placesDrawnAgain = nil
        invalidateTableRowsSnapshot()
        withProgrammaticScroll {
            tv.reloadData()
        }
        tv.keyboardRow = first
        if selected.isEmpty {
            if !tv.selectedRowIndexes.isEmpty {
                tv.deselectAll(nil)
            }
        } else if tv.selectedRowIndexes != selected {
            tv.selectRowIndexes(selected, byExtendingSelection: false)
        }
        let currentRows = currentTableRowsSnapshot()
        let rowsChanged = (lastRenderedRowsSnapshot != nil && lastRenderedRowsSnapshot != currentRows)
        lastRenderedRowsSnapshot = currentRows
        if rowsChanged && lastPointerSpot == nil {
            needsPostChangeNilSpotCheck = true
        }
        reconcilePointerAfterSelfChange(armWhenSpotWasNil: armWhenSpotWasNil || rowsChanged)
        tv.syncRowActionsOverlay()
        return false
    }

    fileprivate func invalidateTableRowsSnapshot() {
        cachedTableRowsSnapshot = nil
    }

    fileprivate func currentTableRowsSnapshot() -> TableRowsSnapshot {
        let tab = portfolioViewModel.activeTab
        if let cached = cachedTableRowsSnapshot, cached.tab == tab {
            return cached
        }
        let tv = activeCanvasTableView
        let count = tv.numberOfRows(in: tv)
        var entries: [TableRowsSnapshot.Entry] = []
        entries.reserveCapacity(count)
        for idx in 0..<count {
            let identity = tv.rowIdentity(at: idx, in: self)
            let h = (tv.tableView(tv, heightOfRow: idx) * 2).rounded() / 2
            entries.append(.init(identity: identity, height: h))
        }
        let snap = TableRowsSnapshot(tab: tab, entries: entries)
        cachedTableRowsSnapshot = snap
        return snap
    }

    @objc private func tableWillStartLiveScroll(_ notification: Notification) {
        guard let sv = notification.object as? NSScrollView else { return }
        liveUserScrollViews.insert(ObjectIdentifier(sv))
    }

    @objc private func tableDidEndLiveScroll(_ notification: Notification) {
        guard let sv = notification.object as? NSScrollView else { return }
        liveUserScrollViews.remove(ObjectIdentifier(sv))
        if sv === activeScrollView {
            if let beforeRows = lastPointerSpot?.rowsSnapshot, currentTableRowsSnapshot() == beforeRows {
                syncPointerAfterUserScroll()
            } else {
                reconcilePointerAfterSelfChange(armWhenSpotWasNil: true)
            }
        }
    }

    /// A scroll counts as user-initiated only when no programmatic scroll is in progress, a real user scroll mechanism
    /// (wheel, trackpad/live scroll, or scroller) is active, and the table's rows (identities, order, heights) are
    /// identical to when the spot was last taken. Never consults stale `NSApp.currentEvent` (`A166`).
    private func isUserInitiatedScroll(in scrollView: NSScrollView) -> Bool {
        guard programmaticScrollDepth == 0 else { return false }
        guard Self.userScrollDepth > 0 || liveUserScrollViews.contains(ObjectIdentifier(scrollView)) else {
            return false
        }
        guard let beforeRows = lastPointerSpot?.rowsSnapshot else { return false }
        return currentTableRowsSnapshot() == beforeRows
    }

    @objc private func tableClipBoundsDidChange(_ notification: Notification) {
        guard let clip = notification.object as? NSClipView,
              let sv = clip.enclosingScrollView else { return }
        if sv === positionsScrollView {
            let x = clip.bounds.origin.x
            if abs(x - lastPositionsScrollX) > 0.25 {
                lastPositionsScrollX = x
                positionsTableView.syncRowActionsOverlay()
            }
        }
        guard sv === activeScrollView else { return }
        if programmaticScrollDepth > 0 {
            programmaticClipDidChange = true
            return
        }
        if isUserInitiatedScroll(in: sv) {
            syncPointerAfterUserScroll()
        } else {
            reconcilePointerAfterSelfChange(armWhenSpotWasNil: true)
        }
    }

    private func syncPointerAfterUserScroll() {
        let tv = activeCanvasTableView
        if tv.hasActivePress { tv.validateActivePress(in: self) }
        guard let spot = currentPointerSpot() else { return }
        lastPointerSpot = spot
        guard suppressedHoverWindowPoint == nil, !tv.hasActivePress else { return }
        let nextHovered = spot.rowIdentity?.hoverKey != nil ? spot.rowIdentity : nil
        if hoveredRowIdentity != nextHovered {
            hoveredRowIdentity = nextHovered
            tv.clearControlUnderPointerAndTooltip()
            tv.needsDisplay = true
            tv.syncRowActionsOverlay()
        }
    }

    internal var isControlPressGuarded: Bool {
        guard let until = controlGuardUntil else { return false }
        return clock.now < until
    }

    internal func hasShownControl(atWindowPoint winPt: CGPoint) -> Bool {
        let tv = activeCanvasTableView
        guard !tv.isHiddenOrHasHiddenAncestor, tv.isExposedAt(winPt) else { return false }
        let localPt = tv.convert(winPt, from: nil)
        let rIdx = tv.row(at: localPt)
        guard rIdx >= 0 else { return false }
        return tv.shownControls(at: rIdx, in: self).contains { $0.frame.contains(localPt) }
    }

    private func effectivePointerWindowPoint(usingWindowLocationFallback: Bool) -> CGPoint? {
        if let pt = lastPointerWindowPoint { return pt }
        guard usingWindowLocationFallback, let window, let content = window.contentView else { return nil }
        let pt = window.mouseLocationOutsideOfEventStream
        let contentPt = content.convert(pt, from: nil)
        guard content.bounds.contains(contentPt) else { return nil }
        return pt
    }

    fileprivate func rowTopCoordinate(ofRow rowIndex: Int, in tv: PortfolioCanvasNSTableView) -> CGFloat {
        let rowRect = tv.rect(ofRow: rowIndex)
        let topPt = CGPoint(x: rowRect.minX, y: rowRect.minY)
        let refY = window != nil ? tv.convert(topPt, to: nil).y : convert(topPt, from: tv).y
        return (refY * 2).rounded() / 2
    }

    fileprivate func currentPointerSpot(
        usingWindowLocationFallback: Bool = false,
        knownControlId: String?? = nil
    ) -> PointerSpotSnapshot? {
        guard let winPt = effectivePointerWindowPoint(usingWindowLocationFallback: usingWindowLocationFallback) else {
            return nil
        }
        let rowsSnap = currentTableRowsSnapshot()
        let tv = activeCanvasTableView
        guard !tv.isHiddenOrHasHiddenAncestor else {
            return PointerSpotSnapshot(
                tab: portfolioViewModel.activeTab,
                windowPoint: winPt,
                rowIdentity: nil,
                rowTopInWindow: nil,
                rowHeight: nil,
                controlId: nil,
                isInTableViewport: false,
                rowsSnapshot: rowsSnap
            )
        }
        let localPt = tv.convert(winPt, from: nil)
        let visible = tv.visibleRect.intersection(tv.bounds)
        guard visible.contains(localPt), tv.isExposedAt(winPt) else {
            return PointerSpotSnapshot(
                tab: portfolioViewModel.activeTab,
                windowPoint: winPt,
                rowIdentity: nil,
                rowTopInWindow: nil,
                rowHeight: nil,
                controlId: nil,
                isInTableViewport: false,
                rowsSnapshot: rowsSnap
            )
        }
        let rIdx = tv.row(at: localPt)
        guard rIdx >= 0 else {
            return PointerSpotSnapshot(
                tab: portfolioViewModel.activeTab,
                windowPoint: winPt,
                rowIdentity: nil,
                rowTopInWindow: nil,
                rowHeight: nil,
                controlId: nil,
                isInTableViewport: true,
                rowsSnapshot: rowsSnap
            )
        }
        let identity = tv.rowIdentity(at: rIdx, in: self)
        let rowRect = tv.rect(ofRow: rIdx)
        let roundedTop = rowTopCoordinate(ofRow: rIdx, in: tv)
        let roundedH = (rowRect.height * 2).rounded() / 2
        let ctrlId: String?
        if let knownControlId {
            ctrlId = knownControlId
        } else {
            ctrlId = tv.shownControls(at: rIdx, in: self).first(where: { $0.frame.contains(localPt) && $0.isEnabled })?.id
        }
        return PointerSpotSnapshot(
            tab: portfolioViewModel.activeTab,
            windowPoint: winPt,
            rowIdentity: identity,
            rowTopInWindow: roundedTop,
            rowHeight: roundedH,
            controlId: ctrlId,
            isInTableViewport: true,
            rowsSnapshot: rowsSnap
        )
    }

    fileprivate func clearHoverAndControlState() {
        let hadHover = hoveredRowIdentity != nil
        hoveredRowIdentity = nil
        for tv in [positionsTableView, ordersTableView, filledTableView, cancelledTableView] {
            let hadCtrl = tv.clearControlUnderPointerAndTooltip()
            if hadHover || hadCtrl {
                tv.needsDisplay = true
                if tv.tabKind == portfolioViewModel.activeTab {
                    tv.syncRowActionsOverlay()
                }
            }
        }
    }

    fileprivate func armPostMoveGuard(at windowPoint: CGPoint) {
        suppressedHoverWindowPoint = windowPoint
        let guardEnd = clock.now.addingTimeInterval(Self.postMoveGuardInterval)
        if let existing = controlGuardUntil {
            controlGuardUntil = max(existing, guardEnd)
        } else {
            controlGuardUntil = guardEnd
        }
        clearHoverAndControlState()
    }

    fileprivate func reconcilePointerAfterSelfChange(
        containerFrameChanged: Bool = false,
        armWhenSpotWasNil: Bool = false,
        fromLayout: Bool = false
    ) {
        let pendingUserSelection = userSelectedRowIdentity
        let shouldArmOnNil = armWhenSpotWasNil || needsPostChangeNilSpotCheck

        for tv in [positionsTableView, ordersTableView, filledTableView, cancelledTableView] where tv.hasActivePress {
            tv.validateActivePress(in: self)
        }

        guard let after = currentPointerSpot(usingWindowLocationFallback: shouldArmOnNil) else {
            if fromLayout && !activeCanvasTableView.isHiddenOrHasHiddenAncestor {
                needsPostChangeNilSpotCheck = false
            }
            if let hovered = hoveredRowIdentity, activeCanvasTableView.rowIndex(for: hovered, in: self) == nil {
                clearHoverAndControlState()
            }
            return
        }

        guard let before = lastPointerSpot else {
            if shouldArmOnNil && after.isInTableViewport && after.rowIdentity != nil {
                lastPointerSpot = after
                lastPointerWindowPoint = after.windowPoint
                needsPostChangeNilSpotCheck = false
                userSelectedRowIdentity = nil
                armPostMoveGuard(at: after.windowPoint)
            } else if shouldArmOnNil && !fromLayout && (needsLayout || activeCanvasTableView.isHiddenOrHasHiddenAncestor) {
                // Wait for layout() to position the active tab's scrollView before recording a nil-spot fallback.
                return
            } else {
                lastPointerSpot = after
                if fromLayout && !activeCanvasTableView.isHiddenOrHasHiddenAncestor {
                    needsPostChangeNilSpotCheck = false
                }
            }
            return
        }

        needsPostChangeNilSpotCheck = false

        if before.sameUnderPointer(as: after) {
            lastPointerSpot = after
            return
        }

        guard before.isInTableViewport || after.isInTableViewport else {
            lastPointerSpot = after
            userSelectedRowIdentity = nil
            return
        }

        if !after.isInTableViewport || (containerFrameChanged && before.tab == after.tab && !shouldArmOnNil) {
            lastPointerSpot = after
            userSelectedRowIdentity = nil
            clearHoverAndControlState()
            return
        }

        // Only a row that grew without moving (top edge unchanged and no new control appearing directly under the pointer)
        // is excepted from the 0.6s post-move guard (`A166`).
        let isOwnSelectionGrowth = before.tab == after.tab
            && before.rowIdentity != nil
            && before.rowIdentity == after.rowIdentity
            && before.rowIdentity == pendingUserSelection
            && before.rowTopInWindow == after.rowTopInWindow
            && (after.controlId == nil || before.controlId == after.controlId)
        if isOwnSelectionGrowth {
            lastPointerSpot = after
            if before.rowHeight != after.rowHeight {
                userSelectedRowIdentity = nil
            }
            return
        }

        lastPointerSpot = after
        lastPointerWindowPoint = after.windowPoint
        userSelectedRowIdentity = nil
        needsPostChangeNilSpotCheck = false
        armPostMoveGuard(at: after.windowPoint)
    }

    /// The positions as the table last drew them, with everything beside the cells that says where and how they stand.
    private var drawnPositions: (rows: [PortfolioPositionsTableRowViewModel], frame: DrawnFrame)?

    /// The cells that the last change drew again; nil when it was the whole table.
    private(set) var placesDrawnAgain: [CGRect]?

    private struct DrawnFrame: Equatable {
        let tracks: [ResolvedTrack]
        let fitted: [Int]
        let twoLines: IndexSet
        let dropsPercent: Bool
        let tableRows: Int
    }

    /// While quotes come in, only the cells that say something else are drawn again (`A123`); false when more than that has changed.
    private func redrawsChangedCells(of table: PortfolioCanvasNSTableView) -> Bool {
        placesDrawnAgain = nil
        guard portfolioViewModel.activeTab == .positions else {
            drawnPositions = nil
            return false
        }
        let rows = portfolioViewModel.positionsTab.rows
        let frame = DrawnFrame(
            tracks: positionsTracks, fitted: positionsFittedColumnIndices, twoLines: twoLinePositionRows, dropsPercent: positionsDropPercent,
            tableRows: table.numberOfRows
        )
        let before = drawnPositions
        drawnPositions = (rows, frame)
        guard let before, before.frame == frame, before.rows.count == rows.count, !rows.isEmpty else { return false }
        var changed: [CGRect] = []
        for (index, (old, new)) in zip(before.rows, rows).enumerated() where old != new {
            // What stands beside the cells is another matter: then the whole table is read again.
            guard new.differsOnlyInCells(from: old) else { return false }
            let place = table.rect(ofRow: index)
            for (order, header) in positionsFittedColumnIndices.enumerated() where header > 0 && positionsTracks.indices.contains(order) {
                guard new.cells.indices.contains(header - 1), new.cells[header - 1] != old.cells[header - 1] else { continue }
                changed.append(CGRect(x: positionsTracks[order].x, y: place.minY, width: positionsTracks[order].width, height: place.height))
            }
        }
        changed.forEach { table.setNeedsDisplay($0) }
        placesDrawnAgain = changed
        return true
    }

    private func syncInlineCellEditor() {
        // Check if any visible cell in `positionsTab` is actively editing
        var foundEdit: (rowIdx: Int, trackIdx: Int, text: String, isOnSelectedRow: Bool)?
        for (rIdx, row) in portfolioViewModel.positionsTab.rows.enumerated() where row.kind == .position {
            for (fOrd, origHeaderIdx) in positionsFittedColumnIndices.enumerated() where origHeaderIdx > 0 {
                let cellIdx = origHeaderIdx - 1
                if row.cells.indices.contains(cellIdx), row.cells[cellIdx].isActivelyEditing {
                    let onSelected = (row.isSelected || row.isMultiSelected) && !theme.isWindowInactive
                    foundEdit = (rIdx, fOrd, row.cells[cellIdx].editingText ?? row.cells[cellIdx].text, onSelected)
                    let headers = portfolioViewModel.positionsTab.headers
                    let column = headers.indices.contains(origHeaderIdx) ? headers[origHeaderIdx].label : ""
                    inlineCellEditorField.setSpokenName([row.underlyingSymbol, column].spokenList())
                    break
                }
            }
            if foundEdit != nil { break }
        }

        guard let edit = foundEdit,
              portfolioViewModel.activeTab == .positions,
              positionsTracks.indices.contains(edit.trackIdx) else {
            inlineCellEditor.isHidden = true
            inlineCellEditor.fieldGlass.isFocused = false
            return
        }

        let track = positionsTracks[edit.trackIdx]
        let rowRect = positionsTableView.rect(ofRow: edit.rowIdx)
        let font = KeelTypography.figures(ofSize: 13, weight: .medium)
        let fieldH = KeelMetrics.controlHeightSmall
        let air = KeelFieldGlassView.textInset(forHeight: fieldH)
        let textFitW = ceil(KeelTypography.measureSingleLine(edit.text, font: font).width) + air * 2 + 2
        let desiredW = max(track.width - 4, textFitW)
        let minLeft: CGFloat = edit.trackIdx > 0
            ? (positionsTracks.first.map { $0.x + $0.width } ?? 6)
            : 6
        let maxRightLimit = positionsTableView.bounds.maxX - 6
        let preferredRight = min(maxRightLimit, track.x + track.width - 4)
        let boxX: CGFloat
        let boxW: CGFloat
        if preferredRight - desiredW >= minLeft {
            boxX = preferredRight - desiredW
            boxW = desiredW
        } else {
            boxX = minLeft
            boxW = max(36, min(desiredW, maxRightLimit - boxX))
        }
        let boxY = rowRect.minY + max(4, ((PortfolioCanvasNSTableView.positionsRowHeight - fieldH) * 0.5).rounded())
        let fieldRect = CGRect(x: boxX, y: boxY, width: boxW, height: fieldH)

        inlineCellEditor.theme = theme
        inlineCellEditor.fieldGlass.isOnSelectedRow = edit.isOnSelectedRow
        if inlineCellEditor.frame != fieldRect { inlineCellEditor.frame = fieldRect }
        if inlineCellEditorField.stringValue != edit.text {
            inlineCellEditorField.stringValue = edit.text
        }
        inlineCellEditorField.keepsEditing {
            inlineCellEditorField.applyLook(
                font: font,
                color: theme.glassInk,
                alignment: .right,
                placeholder: "",
                placeholderColor: theme.glassSecondaryInk
            )
        }
        inlineCellEditor.isHidden = false
    }

    override public func layout() {
        super.layout()

        let padX: CGFloat = 14
        let innerW = max(200, bounds.width - padX * 2)
        var y: CGFloat = 0

        // 1. Tab & Filter Bar (`38 pt`; when one line cannot hold all controls + page tools, the tabs take line 1 alone
        // and all remaining controls + tools stand on line 2 in their usual order, `A152`).
        let barH: CGFloat = 38
        let rowStep: CGFloat = 34
        // The row has 10 points of its own on both sides, 4 beside the docked panel (`.pf-bar`) so reserved-600 controls fit line 2 at 1000 wide (`A158`).
        let barInset: CGFloat = isDockedCompact ? 4 : 10
        let controlGap: CGFloat = isDockedCompact ? 6 : 8
        let startX = padX + barInset
        let barEnd = bounds.width - padX - barInset
        let toolsRightLimit = roomForTools > 0 ? min(barEnd, bounds.width - 24) - roomForTools : barEnd

        let middleControls: [NSView] = [assetFilterSegment, symbolFilterChip, columnsButton, cancelAllButton].filter { !$0.isHidden }
        let tabNaturalSize = tabBar.intrinsicContentSize

        // Measure whether the full bar (tabs + all middle controls + replay tag + page tools) fits on a single line.
        var oneLineX = startX + tabNaturalSize.width
        for control in middleControls {
            let extraGap: CGFloat = (!isDockedCompact && (control === columnsButton || control === cancelAllButton)) ? 16 : controlGap
            oneLineX += extraGap + control.intrinsicContentSize.width
        }
        if !replayTagView.isHidden {
            oneLineX += controlGap + replayTagView.intrinsicContentSize.width
        }
        let hasTrailingItems = !middleControls.isEmpty || !replayTagView.isHidden || roomForTools > 0
        let fitsOneLine = !hasTrailingItems || oneLineX <= toolsRightLimit

        var tabSize = tabNaturalSize
        let tabMaxWidth = fitsOneLine ? max(0, toolsRightLimit - startX) : max(0, barEnd - startX)
        tabSize.width = min(tabSize.width, tabMaxWidth)
        tabBar.frame = CGRect(x: startX, y: (barH - tabSize.height) * 0.5, width: tabSize.width, height: tabSize.height)

        let nextToolsBarY: CGFloat = fitsOneLine ? 0 : (roomForTools > 0 ? rowStep : 0)
        var rowY: CGFloat = fitsOneLine ? 0 : ((middleControls.isEmpty && replayTagView.isHidden && roomForTools == 0) ? 0 : rowStep)
        var leftX: CGFloat = fitsOneLine ? (tabBar.frame.maxX + controlGap) : startX
        var controlEnds: [CGFloat] = fitsOneLine ? [tabBar.frame.maxX] : [tabBar.frame.maxX, startX]
        frozenFrame = nil

        for control in middleControls {
            let s = control.intrinsicContentSize
            let toolsOnThisRow = (roomForTools > 0 && rowY == nextToolsBarY)
            let rowEnd = toolsOnThisRow ? toolsRightLimit : barEnd
            if leftX > startX {
                if control === cancelAllButton, !isDockedCompact { leftX += 8 }
                if control === columnsButton {
                    leftX += isDockedCompact ? 0 : 8
                    if portfolioViewModel.isFrozen, let whole = portfolioViewModel.frozenText {
                        let width = ceil(KeelTypography.measureSingleLine(whole, font: KeelTypography.font(.callout)).width) + 1
                        if leftX + width + controlGap + s.width <= rowEnd {
                            frozenFrame = CGRect(x: leftX, y: rowY + 8, width: width, height: barH - 16)
                            leftX += width + controlGap
                        }
                    }
                }
            }
            if leftX > startX, leftX + s.width > rowEnd {
                leftX = startX
                rowY += rowStep
                controlEnds.append(leftX)
            }
            control.frame = CGRect(x: leftX, y: rowY + (barH - s.height) * 0.5, width: s.width, height: s.height)
            controlEnds[controlEnds.count - 1] = control.frame.maxX
            leftX += s.width + controlGap
        }

        if !replayTagView.isHidden {
            let s = replayTagView.intrinsicContentSize
            let toolsOnThisRow = (roomForTools > 0 && rowY == nextToolsBarY)
            var x = (toolsOnThisRow ? toolsRightLimit : barEnd) - s.width
            if leftX > x {
                x = barEnd - s.width
                rowY += rowStep
                controlEnds.append(startX - 12)
            }
            replayTagView.frame = CGRect(x: max(startX, x), y: rowY + (barH - s.height) * 0.5, width: s.width, height: s.height)
        }

        let oldToolsBarY = toolsBarY
        toolsBarY = nextToolsBarY
        if toolsBarY != oldToolsBarY {
            onToolsBarYChanged?()
        }

        freeBarSpans = controlEnds.enumerated().map { row, end in
            let rowTop = CGFloat(row) * rowStep
            let tagged = !replayTagView.isHidden && row == controlEnds.count - 1
            let toolsOnThisRow = (roomForTools > 0 && rowTop == nextToolsBarY)
            let rightEdge = toolsOnThisRow ? toolsRightLimit : barEnd
            let last = tagged ? replayTagView.frame.minX - 8 : rightEdge
            return CGRect(x: end + 12, y: rowTop, width: max(0, last - end - 12), height: barH)
        }
        if isDockedCompact, portfolioViewModel.isFrozen, frozenMark == nil {
            rowY += rowStep
            freeBarSpans.append(CGRect(x: startX, y: rowY, width: max(0, bounds.width - startX * 2), height: barH))
        }
        y += rowY + barH

        // 3. Cancelled provenance line (`"Cancelled orders come from IBKR and cover today only."`)
        if portfolioViewModel.activeTab == .cancelled {
            cancelledProvenanceFrame = CGRect(x: padX + 18, y: y + 2, width: innerW - 36, height: 15)
            y += 23
        } else {
            cancelledProvenanceFrame = .zero
        }

        // 4. Sticky Header (`28 pt` or `80 pt` full-bleed pocket)
        let headH = stickyHeaderHeight
        stickyHeaderView.frame = CGRect(x: padX, y: y, width: innerW, height: headH)
        y += headH

        // 5. Sticky Bottom Footer (`Positions` tab)
        let footerH: CGFloat = (portfolioViewModel.activeTab == .positions) ? KeelMetrics.tableFooterHeight : 0
        if footerH > 0 {
            stickyFooterView.frame = CGRect(x: padX, y: max(y, bounds.height - footerH), width: innerW, height: footerH)
        }

        let scrollH = max(40, bounds.height - y - footerH)
        // The first row begins 3 pt under the head.
        let scrollFrame = CGRect(x: padX, y: y + 3, width: innerW, height: max(0, scrollH - 3))
        for scrollView in [positionsScrollView, ordersScrollView, filledScrollView, cancelledScrollView] {
            scrollView.frame = scrollFrame
        }
        // Whether a scroll bar takes room is known only when the rows are there: the columns are then fitted once more.
        withProgrammaticScroll {
            for _ in 0..<3 {
                let free = activeScrollView.contentSize
                rebuildColumnTracks()
                sizeTables()
                activeScrollView.tile()
                if activeScrollView.contentSize == free { break }
            }
            if portfolioViewModel.activeTab == .positions, let prev = drawnPositions {
                let laidOutFrame = DrawnFrame(
                    tracks: positionsTracks,
                    fitted: positionsFittedColumnIndices,
                    twoLines: twoLinePositionRows,
                    dropsPercent: positionsDropPercent,
                    tableRows: positionsTableView.numberOfRows
                )
                if prev.frame != laidOutFrame {
                    invalidateTableRowsSnapshot()
                    if prev.frame.tableRows != laidOutFrame.tableRows {
                        positionsTableView.reloadData()
                    } else if prev.frame.twoLines != laidOutFrame.twoLines {
                        positionsTableView.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<positionsTableView.numberOfRows))
                    }
                    drawnPositions = (
                        prev.rows,
                        DrawnFrame(
                            tracks: positionsTracks,
                            fitted: positionsFittedColumnIndices,
                            twoLines: twoLinePositionRows,
                            dropsPercent: positionsDropPercent,
                            tableRows: positionsTableView.numberOfRows
                        )
                    )
                    positionsTableView.needsDisplay = true
                }
            }
            keepSelectionInSight()
        }
        syncInlineCellEditor()
        let containerFrameChanged = (lastLaidOutFrame != .zero && lastLaidOutFrame != frame)
        lastLaidOutFrame = frame
        reconcilePointerAfterSelfChange(containerFrameChanged: containerFrameChanged, fromLayout: true)
        activeCanvasTableView.syncRowActionsOverlay()
    }

    private var heightOfSelection: (row: Int, height: CGFloat) = (-1, 0)

    /// The selected row grows by its buttons, or beside the docked preview: one that was in sight stays there whole (A117).
    private func keepSelectionInSight() {
        guard let table = activeScrollView.documentView as? NSTableView, table.selectedRow >= 0 else { return heightOfSelection = (-1, 0) }
        let row = table.selectedRow, rect = table.rect(ofRow: row), seen = heightOfSelection
        heightOfSelection = (row, rect.height)
        guard seen.row != row || seen.height < rect.height, table.visibleRect.intersects(rect) else { return }
        withProgrammaticScroll {
            table.scrollRowToVisible(row)
        }
    }

    private var activeScrollView: NSScrollView {
        switch portfolioViewModel.activeTab {
        case .positions: return positionsScrollView
        case .orders: return ordersScrollView
        case .filled: return filledScrollView
        case .cancelled: return cancelledScrollView
        }
    }

    private func sizeTables() {
        let posH = PortfolioCanvasNSTableView.positionsRowHeight
        let posRowsH = max(positionsScrollView.contentSize.height, CGFloat(max(1, portfolioViewModel.positionsTab.rows.count)) * posH
            + CGFloat(twoLinePositionRows.count) * (PortfolioCanvasNSTableView.twoLineHeight - posH) + 10)
        positionsTableView.frame = CGRect(x: 0, y: 0, width: positionsContentWidth, height: posRowsH)

        let rowH = PortfolioCanvasNSTableView.lineHeight
        let ordRowsH = max(ordersScrollView.contentSize.height, CGFloat(max(1, ordersFlatEntries.count)) * rowH + 10)
        ordersTableView.frame = CGRect(x: 0, y: 0, width: ordersScrollView.contentSize.width, height: ordRowsH)

        var fillH: CGFloat = 10
        for e in filledFlatEntries {
            switch e {
            case .dayHeader: fillH += PortfolioCanvasNSTableView.dayHeight
            case .fill: fillH += rowH
            }
        }
        filledTableView.frame = CGRect(
            x: 0, y: 0, width: filledScrollView.contentSize.width, height: max(filledScrollView.contentSize.height, fillH)
        )

        let canRowsH = max(cancelledScrollView.contentSize.height, CGFloat(max(1, portfolioViewModel.cancelledTab.rows.count)) * rowH + 36)
        cancelledTableView.frame = CGRect(x: 0, y: 0, width: cancelledScrollView.contentSize.width, height: canRowsH)
    }

    override public func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // Escape
            if portfolioViewModel.positionsTab.activeColumnDragLabel != nil {
                onEndColumnDrag?(true)
                return
            }
        }
        super.keyDown(with: event)
    }

    /// Its place between the filter and the button Columns, where the row has room for it.
    private var frozenFrame: CGRect?

    /// `Frozen since 1:53:48 PM` between the filter and the button Columns, or in what the controls leave free; where that is not enough
    /// for all of it, `Frozen`.
    var frozenMark: (text: String, frame: CGRect)? {
        guard portfolioViewModel.isFrozen, let whole = portfolioViewModel.frozenText else { return nil }
        if let frozenFrame { return (whole, frozenFrame) }
        for text in [whole, localizer.string("phrase.frozen")] {
            let width = KeelTypography.measureSingleLine(text, font: KeelTypography.font(.callout)).width + 6
            if let span = freeBarSpans.first(where: { $0.width >= width }) {
                return (text, CGRect(x: span.maxX - width, y: span.minY + 8, width: width, height: span.height - 16))
            }
        }
        return nil
    }

    override public var ground: NSColor { theme.background }

    /// The rows of buttons above the table, and the sentence below them.
    override public var paintedParts: [CGRect] {
        [CGRect(x: 0, y: 0, width: bounds.width, height: stickyHeaderView.frame.minY)]
    }

    override public func paint(_ dirtyRect: CGRect) {
        // Top hint text (`"Order held while you point here. Numbers keep updating."` or cell-edit hint)
        if portfolioViewModel.activeTab == .positions,
           let hint = portfolioViewModel.positionsTab.topHintText,
           !hint.isEmpty {
            let anchor = !columnsButton.isHidden ? columnsButton : assetFilterSegment
            let startX = anchor.frame.maxX + 12
            let hintRowY = toolsBarY
            let endX = frozenMark.flatMap { abs($0.frame.midY - (hintRowY + 19)) <= 16 && $0.frame.minX > startX ? $0.frame.minX - 12 : nil } ?? bounds.width - 24 - roomForTools
            if endX > startX + 40 {
                KeelTypography.drawSingleLine(
                    hint,
                    in: CGRect(x: startX, y: hintRowY, width: endX - startX, height: 38),
                    font: KeelTypography.font(.callout, tabularDigits: false),
                    color: theme.accentInk,
                    alignment: .left
                )
            }
        }

        // Frozen warning text in bar
        if let frozenMark {
            KeelTypography.drawSingleLine(
                frozenMark.text,
                in: frozenMark.frame,
                font: KeelTypography.font(.callout),
                color: theme.warning,
                alignment: .right
            )
        }

        // Cancelled provenance sentence (`ANSWERS.md` & `T23`: `"Cancelled orders come from IBKR and cover today only."`)
        if portfolioViewModel.activeTab == .cancelled, cancelledProvenanceFrame.width > 20 {
            KeelTypography.drawSingleLine(
                portfolioViewModel.cancelledTab.provenanceSentence,
                in: cancelledProvenanceFrame,
                font: KeelTypography.font(.callout, tabularDigits: false),
                color: theme.muted,
                alignment: .left
            )
        }
    }

    // MARK: - Menus of the rows

    public func contextMenu(forPositionId positionId: String) -> [ContextMenuItemSpec] {
        portfolioViewModel.positionsTab.rows.first { $0.kind == .position && $0.positionId == positionId }?.contextMenuItems ?? []
    }

    public func contextMenu(forWorkingOrderId orderId: String) -> [ContextMenuItemSpec] {
        portfolioViewModel.ordersTab.workingRows.first { $0.orderId == orderId }?.contextMenuItems ?? []
    }
}

/// The menu of one thing on the page, whether a row or a tile shows it: what it offers, and what it acts on.
struct PortfolioItemMenu {
    enum Target: Equatable, Sendable {
        case position(String)
        case draft(String)
        case workingOrder(String)
        case doneToday(PortfolioDoneTodayRowViewModel.EntryKind, String)
        case fill(String)
        case cancelledOrder(String)
    }

    let items: [ContextMenuItemSpec]
    let symbol: String
    var happenedAt: Date?
    var target: Target?
}

// MARK: - Sticky Header View (`28 pt` or `80 pt` Full-Bleed Pocket, Drag > 4 pt, Bounded Edge Resize <= 640 pt)

@MainActor
final class PortfolioStickyHeaderView: KeelFlippedView {
    weak var owner: PortfolioTableView?

    private enum DragKind {
        case none
        case columnMove(PortfolioColumnId)
        case columnResize(PortfolioColumnId)
    }
    private var activeDrag: DragKind = .none
    private var trackingAreaRef: NSTrackingArea?

    override var acceptsFirstResponder: Bool { !isBeingClicked }

    private var currentTracks: [PortfolioTableView.ResolvedTrack] {
        guard let owner else { return [] }
        switch owner.portfolioViewModel.activeTab {
        case .positions: return owner.positionsTracks
        case .orders: return owner.ordersTracks
        case .filled: return owner.filledTracks
        case .cancelled: return owner.cancelledTracks
        }
    }

    private var scrollXOffset: CGFloat {
        guard let owner, owner.portfolioViewModel.activeTab == .positions else { return 0 }
        return owner.positionsTableView.enclosingScrollView?.contentView.bounds.origin.x ?? 0
    }

    private func gripTrack(at point: CGPoint) -> PortfolioTableView.ResolvedTrack? {
        guard let owner, owner.portfolioViewModel.activeTab == .positions else { return nil }
        let sx = scrollXOffset
        for track in owner.positionsTracks where track.hasResizeGrip {
            let edgeX = (track.isPinnedFirst ? (track.x + track.width) : (track.x + track.width - sx))
            if abs(point.x - edgeX) <= 4.5 {
                return track
            }
        }
        return nil
    }

    private func track(at point: CGPoint) -> PortfolioTableView.ResolvedTrack? {
        let sx = scrollXOffset
        for track in currentTracks {
            let minX = track.isPinnedFirst ? track.x : (track.x - sx)
            if point.x >= minX && point.x <= minX + track.width {
                return track
            }
        }
        return nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if gripTrack(at: pt) != nil {
            NSCursor.resizeLeftRight.set()
            toolTip = owner?.localizer.string("portfolio.resizeColTip")
        } else if let tr = track(at: pt) {
            NSCursor.arrow.set()
            toolTip = tr.tooltip.isEmpty ? nil : tr.tooltip
        } else {
            NSCursor.arrow.set()
            toolTip = nil
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let owner, owner.portfolioViewModel.activeTab == .positions else { return }
        let pt = convert(event.locationInWindow, from: nil)
        KeelPointer.cancelDrag = { [weak self] in self?.cancelDrag() ?? false }

        if let grip = gripTrack(at: pt), let col = grip.columnId {
            if event.clickCount == 2 {
                owner.onResetColumnWidth?(col)
                return
            }
            activeDrag = .columnResize(col)
            owner.onBeginColumnResize?(col, Double(pt.x))
            return
        }

        if let tr = track(at: pt), let col = tr.columnId {
            activeDrag = .columnMove(col)
            owner.activeHeaderDragPointerX = pt.x
            owner.onBeginColumnDrag?(col, Double(pt.x + scrollXOffset))
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let owner else { return }
        let pt = convert(event.locationInWindow, from: nil)

        switch activeDrag {
        case .none:
            break
        case .columnResize:
            owner.onUpdateColumnResize?(Double(pt.x))
        case .columnMove:
            owner.activeHeaderDragPointerX = pt.x
            // Horizontal edge auto-scroll when table is wider than viewport (`FEATURE-SPEC.md` §2)
            if let sv = owner.positionsTableView.enclosingScrollView {
                var origin = sv.contentView.bounds.origin
                if pt.x > bounds.width - 32 {
                    origin.x = min(max(0, owner.positionsTableView.bounds.width - sv.contentSize.width), origin.x + 14)
                    sv.contentView.scroll(to: origin)
                    sv.reflectScrolledClipView(sv.contentView)
                } else if pt.x < 32 {
                    origin.x = max(0, origin.x - 14)
                    sv.contentView.scroll(to: origin)
                    sv.reflectScrolledClipView(sv.contentView)
                }
            }
            let midpoints: [(column: PortfolioColumnId, leftX: Double, rightX: Double)] = owner.positionsTracks.compactMap { t in
                guard let cid = t.columnId else { return nil }
                return (cid, Double(t.x), Double(t.x + t.width))
            }
            owner.onUpdateColumnDrag?(Double(pt.x + scrollXOffset), midpoints)
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        KeelPointer.cancelDrag = nil
        guard let owner else { return }
        let finished = activeDrag
        activeDrag = .none
        owner.activeHeaderDragPointerX = nil
        switch finished {
        case .none:
            break
        case .columnResize:
            owner.onEndColumnResize?(false)
        case .columnMove:
            owner.onEndColumnDrag?(false)
        }
        needsDisplay = true
    }

    /// Esc while a column head is dragged.
    private func cancelDrag() -> Bool {
        let cancelled = activeDrag
        activeDrag = .none
        owner?.activeHeaderDragPointerX = nil
        switch cancelled {
        case .columnResize: owner?.onEndColumnResize?(true)
        case .columnMove: owner?.onEndColumnDrag?(true)
        case .none: return false
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, cancelDrag() { return }
        super.keyDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let owner else { return }
        let theme = owner.theme
        theme.background.setFill()
        bounds.fill()

        theme.tableHeaderLine.setFill()
        CGRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill(using: .sourceOver)

        let topOffset: CGFloat = owner.usesFullBleedStickyPocket ? KeelMetrics.toolbarHeight : 0
        let hRectHeight = max(24, bounds.height - topOffset)
        let sx = scrollXOffset

        // Draw non-pinned columns first, then pinned `Symbol` on top so horizontal scroll passes cleanly underneath `Symbol`
        let tracks = currentTracks
        for pass in [false, true] {
            for tr in tracks where tr.isPinnedFirst == pass {
                let x = tr.isPinnedFirst ? tr.x : (tr.x - sx)
                let cellRect = CGRect(x: x, y: topOffset, width: tr.width, height: hRectHeight)
                if tr.isPinnedFirst && sx > 0 {
                    theme.background.setFill()
                    CGRect(x: 0, y: topOffset, width: tr.x + tr.width + 2, height: hRectHeight - 1).fill()
                }

                // Vertical header separator (`--th-sep`)
                theme.tableHeaderSeparator.setFill()
                CGRect(x: cellRect.minX, y: cellRect.midY - 8, width: 1, height: 16).fill(using: .sourceOver)

                let isSorted = (tr.sortDirection != nil)
                let font = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
                let baseFg = theme.glassInk
                let fg = tr.isDragSource ? baseFg.withAlphaComponent(0.35) : baseFg

                // The name begins 4 behind the line and ends 4 before the next one.
                var textRect = CGRect(x: cellRect.minX + 5, y: cellRect.minY, width: max(0, cellRect.width - 9), height: cellRect.height)
                if let dir = tr.sortDirection {
                    textRect = Self.nameRect(inSortedHead: cellRect)
                    KeelDrawing.drawChevron(
                        direction: dir == .ascending ? .up : .down,
                        in: CGRect(x: cellRect.maxX - 15, y: cellRect.midY - 6, width: 12, height: 12), lineWidth: 1, color: fg
                    )
                }

                KeelTypography.drawSingleLine(
                    tr.title,
                    in: textRect,
                    font: isSorted ? Self.sortedHeadFont(tr.title, width: textRect.width) : font,
                    color: fg,
                    alignment: tr.isNumeric ? .right : .left
                )
            }
        }

        // Trailing end separator after last column header (`portfolio-positions-dark.png`)
        if let last = tracks.last {
            let endX = (last.isPinnedFirst ? last.x : (last.x - sx)) + last.width
            if endX < bounds.width - 8 {
                theme.tableHeaderSeparator.setFill()
                CGRect(x: endX, y: topOffset + hRectHeight * 0.5 - 8, width: 1, height: 16).fill(using: .sourceOver)
            }
        }

        // Active column drag drop-line (`pf-ins`) and floating lifted header chip (`pf-float`)
        if let (lineRect, chipRect, dragLabel) = landingMarks {
            KeelDrawing.fillRoundedRect(lineRect, radius: 1, color: theme.accent)
            KeelDrawing.fillRoundedRect(chipRect, radius: 6, color: theme.panel)
            KeelDrawing.strokeRoundedRect(chipRect, radius: 6, lineWidth: 1.0, color: theme.accent)
            KeelTypography.drawSingleLine(dragLabel, in: chipRect, font: Self.floatFont, color: theme.text, alignment: .center)
        }
    }

    /// The arrow takes little room and the name the rest of the cell, so that both are there whole.
    static func nameRect(inSortedHead cell: CGRect) -> CGRect {
        CGRect(x: cell.minX + 2, y: cell.minY, width: max(0, cell.width - 17), height: cell.height)
    }

    /// Sorted column head stays at the 11 pt floor in semibold.
    static func sortedHeadFont(_ title: String, width: CGFloat) -> NSFont {
        KeelTypography.systemFont(ofSize: 11, weight: .semibold, tabularDigits: false)
    }

    private static let floatFont = KeelTypography.systemFont(ofSize: 11, weight: .semibold, tabularDigits: false)

    /// While a head is dragged: the line where the column will stand, and beside it, on the side of the pointer, the head.
    var landingMarks: (line: CGRect, chip: CGRect, label: String)? {
        guard let owner, owner.portfolioViewModel.activeTab == .positions,
              let label = owner.portfolioViewModel.positionsTab.activeColumnDragLabel,
              let dropX = owner.portfolioViewModel.positionsTab.activeColumnDragDropLineX else { return nil }
        let top: CGFloat = owner.usesFullBleedStickyPocket ? KeelMetrics.toolbarHeight : 0
        let lineX = CGFloat(dropX) - (owner.positionsTableView.enclosingScrollView?.contentView.bounds.minX ?? 0)
        let line = CGRect(x: lineX - 1, y: top + 4, width: 2, height: max(8, bounds.height - top - 8))

        let width = KeelTypography.measureSingleLine(label, font: Self.floatFont).width + 20
        let pointerX = owner.activeHeaderDragPointerX ?? lineX
        let room = 4...max(4, bounds.width - width - 4)
        let before = line.minX - 5 - width, after = line.maxX + 5
        let atPointer = min(max(room.lowerBound, pointerX - width * 0.5), room.upperBound)
        let x: CGFloat
        if atPointer <= before || atPointer >= after {
            x = atPointer
        } else if pointerX < line.midX {
            x = before >= room.lowerBound ? before : after
        } else {
            x = after <= room.upperBound ? after : before
        }
        return (line, CGRect(x: x, y: top + 4, width: width, height: 24), label)
    }
}

// MARK: - Sticky Bottom Totals Footer (`Positions` Tab, `Total · 8 positions`)

@MainActor
final class PortfolioStickyFooterView: KeelFlippedView {
    weak var owner: PortfolioTableView?

    override func draw(_ dirtyRect: NSRect) {
        guard let owner, owner.portfolioViewModel.activeTab == .positions else { return }
        let theme = owner.theme
        theme.background.setFill()
        bounds.fill()

        theme.line.setFill()
        CGRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        // The sums stand in a row of 30, 3 below the line and 3 above the edge.
        let row = CGRect(x: 0, y: 3, width: bounds.width, height: 30)

        let totalRow = owner.portfolioViewModel.positionsTab.totalFooterRow
        let sx = owner.positionsTableView.enclosingScrollView?.contentView.bounds.origin.x ?? 0
        let boldFont = KeelTypography.figures(ofSize: 13, weight: .semibold)
        let titleFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: false)

        // A sum that is wider than its column takes the empty space beside it (`A102`).
        let spots = PortfolioSumPlaces.places(
            sums.map { .init(minX: $0.track.x - sx + 4, maxX: $0.track.x - sx + $0.track.width - 4, text: $0.cell.text) },
            from: (owner.positionsTracks.first.map { $0.x + $0.width } ?? 0) + 6, to: bounds.width - 4, font: boldFont
        )
        var place = 0
        // Draw non-pinned cells first, then pinned `Total · N positions`
        for (fOrd, origIdx) in owner.positionsFittedColumnIndices.enumerated() where origIdx > 0 && fOrd < owner.positionsTracks.count {
            let cellIdx = origIdx - 1
            guard totalRow.cells.indices.contains(cellIdx) else { continue }
            let cell = totalRow.cells[cellIdx]
            guard !cell.text.isEmpty else { continue }
            guard spots.indices.contains(place) else { continue }
            let rect = CGRect(x: spots[place].minX, y: row.minY, width: spots[place].width, height: row.height)
            place += 1
            let fg: NSColor
            switch cell.tone {
            case .positive: fg = theme.rise
            case .negative: fg = theme.fall
            case .warning: fg = theme.warning
            case .critical: fg = theme.danger
            case .neutral: fg = theme.text
            }
            let alpha: CGFloat = cell.isFrozen ? 0.50 : 1.0
            // A little smaller (never below 11 pt) rather than cut, where the room beside the column is not enough either (A75, A102).
            let font = KeelTypography.measureSingleLine(cell.text, font: boldFont).width <= rect.width
                ? boldFont : PeekFittingText.font(for: cell.text, size: 13, smallest: 11, weight: .semibold, figures: true, width: rect.width)
            KeelTypography.drawSingleLine(cell.text, in: rect, font: font, color: fg.withAlphaComponent(alpha), alignment: .right)
        }

        if let symTrack = owner.positionsTracks.first {
            if sx > 0 {
                theme.background.setFill()
                CGRect(x: 0, y: 1, width: symTrack.x + symTrack.width + 2, height: bounds.height - 1).fill()
            }
            KeelTypography.drawSingleLine(
                totalRow.symbolTitle,
                in: CGRect(x: symTrack.x + 4, y: row.minY, width: symTrack.width - 8, height: row.height),
                font: titleFont,
                color: theme.text,
                alignment: .left
            )
        }
    }

    // MARK: What a sum lacks (A75)

    private var trackingAreaRef: NSTrackingArea?

    /// The columns with a sum and where they stand in this view.
    private var sums: [(track: PortfolioTableView.ResolvedTrack, cell: PortfolioPositionCellViewModel)] {
        guard let owner else { return [] }
        let cells = owner.portfolioViewModel.positionsTab.totalFooterRow.cells
        return zip(owner.positionsFittedColumnIndices, owner.positionsTracks).compactMap { index, track in
            guard index > 0, cells.indices.contains(index - 1), !cells[index - 1].text.isEmpty else { return nil }
            return (track, cells[index - 1])
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        guard let owner else { return }
        let scrolled = owner.positionsTableView.enclosingScrollView?.contentView.bounds.origin.x ?? 0
        let x = convert(event.locationInWindow, from: nil).x + scrolled
        let help = sums.first { x >= $0.track.x && x < $0.track.x + $0.track.width }?.cell.tooltip
        if toolTip != help { toolTip = help }
    }

    override func isAccessibilityElement() -> Bool { !sums.isEmpty }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { accessibilityLabel() }

    override func accessibilityLabel() -> String? {
        guard let owner else { return nil }
        let parts = sums.map { sum in "\(sum.track.title) \(sum.cell.text)" + (sum.cell.tooltip.map { ", \($0)" } ?? "") }
        return ([owner.portfolioViewModel.positionsTab.totalFooterRow.symbolTitle] + parts).spokenList()
    }
}

// MARK: - Synchronous Core Graphics `NSTableView` Subclass (`Positions`, `Orders`, `Filled`, `Cancelled`)

@MainActor
public final class PortfolioCanvasNSTableView: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    public let tabKind: PortfolioTabId
    weak var owner: PortfolioTableView?
    private var trackingAreaRef: NSTrackingArea?
    /// The row that the arrow keys go on from: one of the selected rows, where Shift has taken several.
    fileprivate var keyboardRow: Int?

    /// The columns and the room for the buttons behind them. AppKit makes a table as wide as its columns alone.
    var contentWidth: CGFloat = 0

    /// One moving glass overlay for the chosen row and the row under the pointer (`A143`).
    let rowActionsOverlay = PortfolioRowActionsOverlayView()
    /// Glass capsules for visible clickable working-order chips (`Sell stop 172.00`, etc.) on Positions (`A145`).
    let orderChipsOverlay = PortfolioOrderChipsOverlayView()

    /// Undo `NSTableView`'s click-through override so an activating click brings Keel to the front without
    /// pressing a row or control (matching plain `NSView` / `rowActionsOverlay`, `A166`).
    override public func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        rowActionsOverlay.acceptsFirstMouse(for: event)
    }

    override public func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(NSSize(width: max(newSize.width, contentWidth), height: newSize.height))
    }

    override public func accessibilityChildren() -> [Any]? {
        var children = super.accessibilityChildren()?.filter { $0 as AnyObject !== rowActionsOverlay && $0 as AnyObject !== orderChipsOverlay } ?? []
        if tabKind == .positions, !orderChipsOverlay.isHidden {
            children.append(contentsOf: orderChipsOverlay.spokenChipButtons(in: self))
        }
        return children
    }

    override public func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard let owner, owner.portfolioViewModel.activeTab == tabKind else { return nil }
        let rowIdx = keyboardRow ?? selectedRow
        guard rowIdx >= 0, rowIdx < numberOfRows else { return nil }
        let controls = shownControls(at: rowIdx, in: owner).filter(\.isEnabled)
        guard !controls.isEmpty else { return nil }
        return controls.compactMap { control -> NSAccessibilityCustomAction? in
            let name = accessibilityName(for: control, in: owner)
            guard !name.isEmpty else { return nil }
            let action = control.action
            let rowId = control.rowIdentity
            let controlId = control.id
            return NSAccessibilityCustomAction(name: name) { [weak self] in
                guard let self, let owner = self.owner,
                      let currentRow = self.rowIndex(for: rowId, in: owner),
                      let current = self.shownControls(at: currentRow, in: owner)
                        .first(where: { $0.id == controlId && $0.action == action && $0.isEnabled }) else {
                    return false
                }
                self.perform(action, anchorRect: current.frame, in: owner)
                return true
            }
        }
    }

    fileprivate func performSpokenOrderChip(for rowIdentity: PortfolioTableView.RowIdentity) {
        guard let owner,
              owner.portfolioViewModel.activeTab == tabKind,
              let currentRow = rowIndex(for: rowIdentity, in: owner),
              let current = shownControls(at: currentRow, in: owner).first(where: {
                  if case .orderChip = $0.style { return $0.isEnabled }
                  return false
              }) else {
            return
        }
        perform(current.action, anchorRect: current.frame, in: owner)
    }

    /// VoiceOver says the name of the column with what stands in it: the heads are a view of their own.
    public func tableView(_ tableView: NSTableView, dataCellFor tableColumn: NSTableColumn?, row: Int) -> NSCell? {
        guard let tableColumn, let cell = tableColumn.dataCell as? NSCell else { return nil }
        cell.setAccessibilityLabel(tableColumn.title)
        return cell
    }

    public init(tabKind: PortfolioTabId) {
        self.tabKind = tabKind
        super.init(frame: .zero)
        // `B`, `S` and `A` are commands; they never look for a row.
        allowsTypeSelect = false
        addSubview(orderChipsOverlay)
        addSubview(rowActionsOverlay)
        KeelPressEnd.watch(self) { [weak self] _ in
            guard let self else { return }
            let hadPress = self.activePress != nil || self.swallowedPress
            let hadHover = self.controlUnderPointer != nil || self.toolTip != nil
                || (self.owner?.hoveredRowIdentity?.tab == self.tabKind)
            if let oldRect = self.activePress?.currentFrame { self.setNeedsDisplay(oldRect) }
            self.activePress = nil
            self.swallowedPress = false
            self.lastRowClickIdentity = nil
            if let oldHover = self.controlUnderPointerRect { self.setNeedsDisplay(oldHover) }
            self.controlUnderPointer = nil
            self.controlUnderPointerRect = nil
            if self.toolTip != nil { self.toolTip = nil }
            if let owner = self.owner, owner.hoveredRowIdentity?.tab == self.tabKind {
                owner.hoveredRowIdentity = nil
                self.needsDisplay = true
            }
            if hadPress || hadHover { self.syncRowActionsOverlay() }
        }
    }

    /// Return never opens a cell as text: figures are changed with a double-click.
    public func tableView(_ tableView: NSTableView, shouldEdit tableColumn: NSTableColumn?, row: Int) -> Bool { false }

    // MARK: Keys

    override public func keyDown(with event: NSEvent) {
        let isPlain = event.modifierFlags.isDisjoint(with: [.command, .control, .option])
        let isShift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 126 where isPlain, 125 where isPlain:
            walk(by: event.keyCode == 126 ? -1 : 1, isShift: isShift)
        case 36 where isPlain && !isShift && owner?.isPreviewOpen?() != true, 76 where isPlain && owner?.isPreviewOpen?() != true:
            guard owner?.portfolioViewModel.activeTab == tabKind, open(row: keyboardRow ?? selectedRow) else {
                nextResponder?.keyDown(with: event)
                return
            }
        case 115, 116, 119, 121: // Home, Page Up, End, Page Down scroll
            super.keyDown(with: event)
        case 51 where isPlain, 117 where isPlain:
            guard !event.isARepeat, let orderId = cancellableOrder(at: keyboardRow ?? selectedRow) else {
                nextResponder?.keyDown(with: event)
                return
            }
            owner?.onAskCancelOrder?(orderId)
        default:
            nextResponder?.keyDown(with: event)
        }
    }

    /// To the next row that can be chosen, in the order in which the rows are drawn.
    private func walk(by step: Int, isShift: Bool) {
        guard let owner else { return }
        let extends = isShift && tabKind == .positions
        // Read before the step: it can load the table anew at once, and the row of the keyboard is the next one then.
        let current = keyboardRow ?? selectedRow
        if extends, owner.onStepMultiSelection?(step) != true { return }
        var next = current >= 0 ? current + step : (step > 0 ? 0 : numberOfRows - 1)
        while next >= 0, next < numberOfRows {
            if let selection = workspaceSelection(forRow: next) {
                var isPosition = false
                if case .position = selection { isPosition = true }
                if !extends || isPosition {
                    // Chosen here at once, so that the next press goes on from this row.
                    owner.isSyncingTableSelection = true
                    selectRowIndexes(IndexSet(integer: next), byExtendingSelection: extends)
                    keyboardRow = next
                    owner.isSyncingTableSelection = false
                    owner.withProgrammaticScroll {
                        scrollRowToVisible(next)
                    }
                    if !extends { owner.onWalkToWorkspaceItem?(selection) }
                    return
                }
            }
            next += step
        }
    }

    /// The working order of a row whose Cancel button can be pressed: Delete asks what that button asks.
    private func cancellableOrder(at row: Int) -> String? {
        guard let owner, owner.portfolioViewModel.activeTab == tabKind else { return nil }
        switch tabKind {
        case .positions:
            let rows = owner.portfolioViewModel.positionsTab.rows
            guard rows.indices.contains(row), [.loneWorkingOrder, .orderSentenceSubrow].contains(rows[row].kind),
                  rows[row].hoverActions.contains(where: { $0.id.hasPrefix("pf-wc-") && $0.isEnabled }) else { return nil }
            return rows[row].orderId
        case .orders:
            guard owner.ordersFlatEntries.indices.contains(row), case .working(let order) = owner.ordersFlatEntries[row],
                  order.actions.count >= 2, order.actions[1].isEnabled else { return nil }
            return order.orderId
        case .filled, .cancelled:
            return nil
        }
    }

    /// Return does what a double-click on the row does.
    private func open(row: Int) -> Bool {
        guard let owner else { return false }
        switch tabKind {
        case .positions:
            let rows = owner.portfolioViewModel.positionsTab.rows
            guard rows.indices.contains(row) else { return false }
            guard rows[row].kind != .position, let orderId = rows[row].orderId else {
                owner.onOpenSymbolOnTrade?(rows[row].underlyingSymbol, false)
                return true
            }
            guard let modify = genericRowActionRects(actions: rows[row].hoverActions, in: actionLine(of: rect(ofRow: row), owner: owner))
                .first(where: { $0.1.id.hasPrefix("pf-wm-") }), modify.1.isEnabled else { return false }
            owner.onOpenModifyOrderPopover?(orderId, owner.convert(modify.0, from: self))
        case .orders:
            guard owner.ordersFlatEntries.indices.contains(row) else { return false }
            switch owner.ordersFlatEntries[row] {
            case .working(let order):
                guard order.actions.first?.isEnabled == true else { return false }
                let (modify, _, _) = workingOrderActionRects(in: rect(ofRow: row), actions: order.actions)
                owner.onOpenModifyOrderPopover?(order.orderId, owner.convert(modify, from: self))
            case .done(let done):
                owner.onOpenSymbolOnTrade?(done.underlyingSymbol, false)
            case .doneCaption, .emptyWorking:
                return false
            }
        case .filled:
            guard owner.filledFlatEntries.indices.contains(row), case .fill(let fill) = owner.filledFlatEntries[row] else { return false }
            owner.onOpenSymbolOnTrade?(fill.underlyingSymbol, false)
        case .cancelled:
            let rows = owner.portfolioViewModel.cancelledTab.rows
            guard rows.indices.contains(row) else { return false }
            owner.onOpenSymbolOnTrade?(rows[row].underlyingSymbol, false)
        }
        return true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// The page behind the table paints the background. With a clear color AppKit still blends a picture of the
    /// whole table at every refresh, which took more than half of the processor time of the open page.
    override public func drawBackground(inClipRect clipRect: NSRect) {}

    @objc(numberOfRowsInTableView:)
    public func numberOfRows(in tableView: NSTableView) -> Int {
        guard let owner else { return 0 }
        switch tabKind {
        case .positions:
            return max(1, owner.portfolioViewModel.positionsTab.rows.count)
        case .orders:
            return max(1, owner.ordersFlatEntries.count)
        case .filled:
            return max(1, owner.filledFlatEntries.count)
        case .cancelled:
            return max(1, owner.portfolioViewModel.cancelledTab.rows.count)
        }
    }

    @objc(tableView:objectValueForTableColumn:row:)
    public func tableView(
        _ tableView: NSTableView,
        objectValueFor tableColumn: NSTableColumn?,
        row: Int
    ) -> Any? {
        guard let owner else { return nil }
        let colIndex = tableColumn.flatMap { tableView.tableColumns.firstIndex(of: $0) } ?? 0
        let tracks = tabKind == .orders ? owner.ordersTracks : tabKind == .filled ? owner.filledTracks : owner.cancelledTracks
        // Which columns there are depends on the width of the page.
        let track = tracks.indices.contains(colIndex) ? tracks[colIndex].id : ""
        switch tabKind {
        case .positions:
            let rows = owner.portfolioViewModel.positionsTab.rows
            guard rows.indices.contains(row) else {
                return colIndex == 0 ? owner.portfolioViewModel.positionsTab.emptyText : ""
            }
            let r = rows[row]
            if colIndex == 0 {
                return [
                    r.symbolTitle,
                    r.haltedHelp != nil ? owner.localizer.string("trade.halted") : nil,
                    r.isAdjusted ? owner.localizer.string("options.tag.adjusted") : nil,
                    r.exerciseText
                ].compactMap(\.self).spokenList()
            }
            guard owner.positionsFittedColumnIndices.indices.contains(colIndex) else { return "" }
            let cellIdx = owner.positionsFittedColumnIndices[colIndex] - 1
            guard r.cells.indices.contains(cellIdx) else { return "" }
            let cell = r.cells[cellIdx]
            // A dash is read with its reason.
            if [PortfolioColumnId.dilutedCost, .earnings].contains(where: { $0.rawValue == cell.columnKey }) || r.kind == .groupSubtotal, let reason = cell.tooltip {
                return [cell.text, reason].spokenList()
            }
            return cell.text

        case .orders:
            guard owner.ordersFlatEntries.indices.contains(row) else { return nil }
            switch owner.ordersFlatEntries[row] {
            case .working(let r):
                switch track {
                case "ord": return r.titleText
                case "sym":
                    return [r.instrumentDisplayLabel, r.haltedHelp != nil ? owner.localizer.string("trade.halted") : nil]
                        .compactMap(\.self).spokenList()
                case "qty": return r.quantityText
                case "px": return r.priceCellText
                case "dist": return r.distanceText
                case "tif": return r.tifText
                case "hrs": return r.hoursBadgeText ?? ""
                case "state": return r.statusLabel
                default: return ""
                }
            case .done(let d):
                switch track {
                case "ord": return d.titleText
                case "sym": return d.instrumentLabel
                case "qty": return d.quantityText
                case "px": return d.priceText
                case "state": return d.stateDetail
                case "time": return d.timeLabel ?? ""
                default: return ""
                }
            case .doneCaption(let text), .emptyWorking(let text):
                return colIndex == 0 ? text : ""
            }

        case .filled:
            guard owner.filledFlatEntries.indices.contains(row) else { return nil }
            switch owner.filledFlatEntries[row] {
            case .dayHeader(let sec):
                return colIndex == 0 ? sec.dayLabel : ""
            case .fill(let r):
                switch track {
                case "time": return r.timeLabel
                case "sym": return r.instrumentLabel
                case "side": return r.sideWord
                case "qty": return r.quantityText
                case "px": return r.priceText
                case "venue": return r.sessionAndVenueText
                case "comm": return r.commissionText
                default: return r.realizedPnLText
                }
            }

        case .cancelled:
            let rows = owner.portfolioViewModel.cancelledTab.rows
            guard rows.indices.contains(row) else { return nil }
            let r = rows[row]
            switch track {
            case "time": return r.timeLabel
            case "sym": return r.instrumentLabel
            case "ord": return r.orderSummaryText
            case "qty": return r.quantityText
            case "tif": return r.tifText
            default: return r.reasonText
            }
        }
    }

    public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        workspaceSelection(forRow: row) != nil
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        guard let owner, !owner.isSyncingTableSelection else { return }
        keyboardRow = nil
        let rIdx = selectedRow
        guard rIdx >= 0, let selection = workspaceSelection(forRow: rIdx) else { return }
        owner.onSelectWorkspaceItem?(selection, [])
    }

    fileprivate func workspaceSelection(forRow row: Int) -> WorkspaceSelection? {
        guard let owner else { return nil }
        switch tabKind {
        case .positions:
            let rows = owner.portfolioViewModel.positionsTab.rows
            guard rows.indices.contains(row) else { return nil }
            let r = rows[row]
            switch r.kind {
            case .position:
                return r.positionId.map { .position(id: $0) }
            case .loneWorkingOrder, .orderSentenceSubrow:
                return r.orderId.map { .order(id: $0) }
            default:
                return nil
            }
        case .orders:
            guard owner.ordersFlatEntries.indices.contains(row) else { return nil }
            switch owner.ordersFlatEntries[row] {
            case .working(let r):
                return .order(id: r.orderId)
            case .done(let d):
                switch d.kind {
                case .fill: return .fill(id: d.entityId)
                case .cancelled, .rejected: return .cancelledOrder(id: d.entityId)
                }
            case .doneCaption, .emptyWorking:
                return nil
            }
        case .filled:
            guard owner.filledFlatEntries.indices.contains(row),
                  case .fill(let r) = owner.filledFlatEntries[row] else {
                return nil
            }
            return .fill(id: r.executionId)
        case .cancelled:
            let rows = owner.portfolioViewModel.cancelledTab.rows
            guard rows.indices.contains(row) else { return nil }
            return .cancelledOrder(id: rows[row].orderId)
        }
    }

    fileprivate func selectedRowIndicesInViewModel() -> IndexSet {
        guard let owner else { return IndexSet() }
        switch tabKind {
        case .positions:
            if let idx = owner.portfolioViewModel.positionsTab.rows.firstIndex(where: \.isSelected) {
                return IndexSet(integer: idx)
            }
        case .orders:
            if let idx = owner.ordersFlatEntries.firstIndex(where: {
                switch $0 {
                case .working(let r): return r.isSelected
                case .done(let d): return d.isSelected
                case .doneCaption, .emptyWorking: return false
                }
            }) {
                return IndexSet(integer: idx)
            }
        case .filled:
            if let idx = owner.filledFlatEntries.firstIndex(where: {
                if case .fill(let r) = $0 { return r.isSelected }
                return false
            }) {
                return IndexSet(integer: idx)
            }
        case .cancelled:
            if let idx = owner.portfolioViewModel.cancelledTab.rows.firstIndex(where: \.isSelected) {
                return IndexSet(integer: idx)
            }
        }
        return IndexSet()
    }

    public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard let owner else { return baseRowHeight }
        if tabKind == .filled, owner.filledFlatEntries.indices.contains(row) {
            if case .dayHeader = owner.filledFlatEntries[row] {
                return Self.dayHeight
            }
        }
        if tabKind == .positions, owner.twoLinePositionRows.contains(row) { return Self.twoLineHeight }
        return baseRowHeight
    }

    override public func updateTrackingAreas() {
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

    override public func mouseEntered(with event: NSEvent) {
        guard let owner else { return }
        if owner.portfolioViewModel.activeTab == tabKind {
            owner.lastPointerWindowPoint = event.locationInWindow
            owner.lastPointerSpot = owner.currentPointerSpot()
        }
        if tabKind == .positions {
            owner.onPositionsHoverChanged?(true)
        }
    }

    override public func mouseMoved(with event: NSEvent) {
        guard let owner, owner.portfolioViewModel.activeTab == tabKind else { return }
        let winPt = event.locationInWindow
        let pt = convert(winPt, from: nil)
        owner.lastPointerWindowPoint = winPt

        // If rows moved under a resting pointer, do not hover the new row until the pointer actually moves (> 0.5 pt).
        if let suppressed = owner.suppressedHoverWindowPoint {
            if hypot(winPt.x - suppressed.x, winPt.y - suppressed.y) <= 0.5 {
                owner.lastPointerSpot = owner.currentPointerSpot()
                return
            }
            owner.suppressedHoverWindowPoint = nil
        }

        let rIdx = row(at: pt)
        let identity = rIdx >= 0 ? rowIdentity(at: rIdx, in: owner) : nil
        let nextHovered = identity?.hoverKey != nil ? identity : nil
        owner.needsPostChangeNilSpotCheck = false
        owner.userSelectedRowIdentity = nil
        var overlayDirty = false
        if owner.hoveredRowIdentity != nextHovered {
            if let prev = owner.hoveredRowIdentity, let prevIdx = rowIndex(for: prev, in: owner) {
                setNeedsDisplay(rect(ofRow: prevIdx))
            }
            owner.hoveredRowIdentity = nextHovered
            if rIdx >= 0, nextHovered != nil {
                setNeedsDisplay(rect(ofRow: rIdx))
            }
            overlayDirty = true
        }

        let found = rIdx >= 0 ? thing(at: pt, row: rIdx, in: owner) : nil
        owner.lastPointerSpot = owner.currentPointerSpot(knownControlId: .some(found?.control?.controlId))
        if tabKind == .positions && !owner.portfolioViewModel.positionsTab.isOrderHeldWhilePointing {
            owner.onPositionsHoverChanged?(true)
        }
        if controlUnderPointer != found?.control {
            let changed = [controlUnderPointerRect, found?.rect].compactMap(\.self)
            controlUnderPointer = found?.control
            controlUnderPointerRect = found?.rect
            changed.forEach { setNeedsDisplay($0) }
            overlayDirty = true
        }
        if overlayDirty { syncRowActionsOverlay() }
        let help = found?.help
        if toolTip != help { toolTip = help }
    }

    // MARK: - Row Identity, Single Source of Truth for Shown Controls, and Press Tracking (`A166`)

    fileprivate struct RowControlIdentity: Hashable {
        let row: PortfolioTableView.RowIdentity
        let controlId: String
    }

    fileprivate enum RowControlAction: Hashable {
        case positionAction(positionId: String, kind: PortfolioTableView.PositionActionKind)
        case positionOrderChip(symbol: String, primaryOrderId: String?)
        case positionPendingReview(orderId: String, columnKey: String)
        case positionPendingDrop(orderId: String, columnKey: String)
        case resumeDraft(draftKey: String)
        case discardDraft(draftKey: String)
        case modifyOrder(orderId: String)
        case cancelOrder(orderId: String)
        case orderChart(orderId: String, symbol: String)
        case orderPendingReview(orderId: String)
        case orderPendingDrop(orderId: String)
        case clearRejected(entityId: String)
        case replayButton(entityId: String, symbol: String, happenedAt: Date)
        case replayTime(entityId: String, symbol: String, happenedAt: Date)
    }

    fileprivate struct RowControl: Equatable {
        enum InlineKind: Equatable {
            case replayTime
            case pendingWords
            case pendingDrop
        }

        enum Style: Equatable {
            case overlayButton(
                title: String?,
                symbolName: String?,
                isDestructive: Bool,
                isOnSelectedRow: Bool
            )
            case orderChip(
                text: String,
                isOnSelectedRow: Bool
            )
            case inlineControl(InlineKind)
        }

        let id: String
        let rowIdentity: PortfolioTableView.RowIdentity
        let frame: CGRect
        let action: RowControlAction
        let isEnabled: Bool
        let tooltip: String?
        let style: Style

        var identity: RowControlIdentity { RowControlIdentity(row: rowIdentity, controlId: id) }
        var overlayKey: String { "\(rowIdentity.key)::\(id)" }
    }

    private struct ActiveControlPress {
        let rowIdentity: PortfolioTableView.RowIdentity
        let controlId: String
        let action: RowControlAction
        let pressPoint: CGPoint
        let initialRowTopInWindow: CGFloat
        var currentFrame: CGRect
        var isInside: Bool
        var isInvalidated: Bool

        var identity: RowControlIdentity { RowControlIdentity(row: rowIdentity, controlId: controlId) }
    }

    /// The button or inline row control that the pointer is currently pointing at.
    private var controlUnderPointer: RowControlIdentity?
    private var controlUnderPointerRect: CGRect?
    private var activePress: ActiveControlPress?
    private var swallowedPress = false
    private var lastRowClickIdentity: PortfolioTableView.RowIdentity?

    internal var hasActivePress: Bool { activePress != nil }

    private var activeVisualPressedControl: RowControlIdentity? {
        guard let press = activePress, !press.isInvalidated, press.isInside else { return nil }
        return press.identity
    }

    @discardableResult
    fileprivate func clearControlUnderPointerAndTooltip() -> Bool {
        let hadControl = controlUnderPointer != nil
        if let rect = controlUnderPointerRect { setNeedsDisplay(rect) }
        controlUnderPointer = nil
        controlUnderPointerRect = nil
        if toolTip != nil { toolTip = nil }
        return hadControl
    }

    fileprivate func rowIdentity(at rowIndex: Int, in owner: PortfolioTableView) -> PortfolioTableView.RowIdentity? {
        guard rowIndex >= 0 else { return nil }
        switch tabKind {
        case .positions:
            let rows = owner.portfolioViewModel.positionsTab.rows
            guard rows.indices.contains(rowIndex) else { return nil }
            let r = rows[rowIndex]
            switch r.kind {
            case .position:
                return .position(r.positionId ?? r.id)
            case .draft:
                return .draft(r.draftKey ?? r.id)
            case .loneWorkingOrder:
                return .loneWorkingOrder(r.orderId ?? r.id)
            case .orderSentenceSubrow:
                return .orderSentenceSubrow(r.orderId ?? r.id)
            case .sectionHeader:
                return .positionsSectionHeader(r.id)
            case .groupSubtotal:
                return .positionsGroupSubtotal(r.id)
            case .totalFooter:
                return .positionsTotalFooter(r.id)
            }
        case .orders:
            guard owner.ordersFlatEntries.indices.contains(rowIndex) else { return nil }
            switch owner.ordersFlatEntries[rowIndex] {
            case .working(let r): return .workingOrder(r.orderId)
            case .done(let d): return .doneToday(d.kind, d.entityId)
            case .doneCaption(let text): return .ordersCaption(text)
            case .emptyWorking: return .ordersEmpty
            }
        case .filled:
            guard owner.filledFlatEntries.indices.contains(rowIndex) else { return nil }
            switch owner.filledFlatEntries[rowIndex] {
            case .dayHeader(let sec): return .filledDayHeader(sec.id)
            case .fill(let r): return .fill(r.executionId)
            }
        case .cancelled:
            let rows = owner.portfolioViewModel.cancelledTab.rows
            guard rows.indices.contains(rowIndex) else { return nil }
            return .cancelledOrder(rows[rowIndex].orderId)
        }
    }

    fileprivate func rowIndex(for identity: PortfolioTableView.RowIdentity, in owner: PortfolioTableView) -> Int? {
        guard identity.tab == tabKind else { return nil }
        switch tabKind {
        case .positions:
            let rows = owner.portfolioViewModel.positionsTab.rows
            for idx in rows.indices where rowIdentity(at: idx, in: owner) == identity {
                return idx
            }
            return nil
        case .orders:
            for idx in owner.ordersFlatEntries.indices where rowIdentity(at: idx, in: owner) == identity {
                return idx
            }
            return nil
        case .filled:
            for idx in owner.filledFlatEntries.indices where rowIdentity(at: idx, in: owner) == identity {
                return idx
            }
            return nil
        case .cancelled:
            let rows = owner.portfolioViewModel.cancelledTab.rows
            for idx in rows.indices where rowIdentity(at: idx, in: owner) == identity {
                return idx
            }
            return nil
        }
    }

    /// Single source of truth answering "which controls does this row show right now, and where",
    /// shared by drawing, glass overlay, pointer hover/tooltips, mouse press/release, and VoiceOver (`A166`).
    fileprivate func shownControls(
        at rowIndex: Int,
        in owner: PortfolioTableView,
        includeInlineControls: Bool = true
    ) -> [RowControl] {
        guard let rowId = rowIdentity(at: rowIndex, in: owner) else { return [] }
        let wholeRow = rect(ofRow: rowIndex)
        guard wholeRow.width > 0, wholeRow.height > 0 else { return [] }
        let isHovered = (owner.hoveredRowIdentity == rowId)
        let theme = owner.theme
        let localizer = owner.localizer
        var out: [RowControl] = []

        switch tabKind {
        case .positions:
            let rows = owner.portfolioViewModel.positionsTab.rows
            guard rows.indices.contains(rowIndex) else { return [] }
            let r = rows[rowIndex]
            let isFocusedSel = (r.isSelected || r.isMultiSelected) && !theme.isWindowInactive

            // 1. Overlay action buttons (only when drawn right now: never for section headers or orderSentenceSubrow).
            if r.kind != .sectionHeader, r.kind != .orderSentenceSubrow, r.kind != .groupSubtotal, r.kind != .totalFooter,
               owner.showsActions(of: r, isHovered: isHovered) {
                let buttonLine = actionLine(of: wholeRow, owner: owner)
                switch r.kind {
                case .position:
                    if let pid = r.positionId {
                        for (btnRect, action) in positionActionButtonRects(for: r, in: buttonLine, owner: owner) {
                            let kind: PortfolioTableView.PositionActionKind?
                            if action.id.hasPrefix("pf-add-") { kind = .add }
                            else if action.id.hasPrefix("pf-red-") { kind = .reduce }
                            else if action.id.hasPrefix("pf-close-") { kind = .close }
                            else if action.id.hasPrefix("pf-opt-") { kind = .options }
                            else { kind = nil }
                            if let kind {
                                out.append(RowControl(
                                    id: action.id,
                                    rowIdentity: rowId,
                                    frame: btnRect,
                                    action: .positionAction(positionId: pid, kind: kind),
                                    isEnabled: action.isEnabled,
                                    tooltip: action.disabledReason,
                                    style: .overlayButton(
                                        title: action.title,
                                        symbolName: nil,
                                        isDestructive: action.isDestructive,
                                        isOnSelectedRow: isFocusedSel
                                    )
                                ))
                            }
                        }
                    }
                case .draft:
                    if let dKey = r.draftKey {
                        for (btnRect, action) in genericRowActionRects(actions: r.hoverActions, in: buttonLine) {
                            let act: RowControlAction?
                            if action.id.hasPrefix("pf-res-") { act = .resumeDraft(draftKey: dKey) }
                            else if action.id.hasPrefix("pf-dis-") { act = .discardDraft(draftKey: dKey) }
                            else { act = nil }
                            if let act {
                                out.append(RowControl(
                                    id: action.id,
                                    rowIdentity: rowId,
                                    frame: btnRect,
                                    action: act,
                                    isEnabled: action.isEnabled,
                                    tooltip: action.disabledReason,
                                    style: .overlayButton(
                                        title: action.title,
                                        symbolName: nil,
                                        isDestructive: action.isDestructive,
                                        isOnSelectedRow: isFocusedSel
                                    )
                                ))
                            }
                        }
                    }
                case .loneWorkingOrder:
                    if let oid = r.orderId {
                        for (btnRect, action) in genericRowActionRects(actions: r.hoverActions, in: buttonLine) {
                            let act: RowControlAction?
                            if action.id.hasPrefix("pf-wm-") { act = .modifyOrder(orderId: oid) }
                            else if action.id.hasPrefix("pf-wc-") { act = .cancelOrder(orderId: oid) }
                            else { act = nil }
                            if let act {
                                out.append(RowControl(
                                    id: action.id,
                                    rowIdentity: rowId,
                                    frame: btnRect,
                                    action: act,
                                    isEnabled: action.isEnabled,
                                    tooltip: action.disabledReason,
                                    style: .overlayButton(
                                        title: action.title,
                                        symbolName: nil,
                                        isDestructive: action.isDestructive,
                                        isOnSelectedRow: isFocusedSel
                                    )
                                ))
                            }
                        }
                    }
                default:
                    break
                }
            }

            // 2. Order chip and inline controls on `.position` rows (always drawn when present).
            if includeInlineControls, r.kind == .position {
                if Self.leadsToOrders(r),
                   let primaryOrderId = r.primaryWorkingOrderId,
                   let chip = Self.orderChip(of: r),
                   let chipRect = positionOrderChipRect(for: r, in: wholeRow, owner: owner) {
                    out.append(RowControl(
                        id: "order-chip:\(primaryOrderId)",
                        rowIdentity: rowId,
                        frame: chipRect,
                        action: .positionOrderChip(symbol: r.underlyingSymbol, primaryOrderId: primaryOrderId),
                        isEnabled: true,
                        tooltip: r.workingOrderChipTooltip,
                        style: .orderChip(text: chip.text, isOnSelectedRow: isFocusedSel)
                    ))
                }
                if let oid = r.primaryWorkingOrderId {
                    let rowRect = firstLine(of: wholeRow)
                    for (fOrd, origIdx) in owner.positionsFittedColumnIndices.enumerated() where origIdx > 0 && fOrd < owner.positionsTracks.count {
                        let cellIdx = origIdx - 1
                        guard r.cells.indices.contains(cellIdx), r.cells[cellIdx].hasPendingChange else { continue }
                        let tr = owner.positionsTracks[fOrd]
                        let cellRect = CGRect(x: tr.x, y: rowRect.minY, width: tr.width, height: rowRect.height)
                        let parts = cellRect.divided(atDistance: Self.dropWidth, from: .maxXEdge)
                        let colKey = r.cells[cellIdx].columnKey
                        out.append(RowControl(
                            id: "pending-review:\(colKey)",
                            rowIdentity: rowId,
                            frame: parts.remainder,
                            action: .positionPendingReview(orderId: oid, columnKey: colKey),
                            isEnabled: true,
                            tooltip: r.cells[cellIdx].tooltip,
                            style: .inlineControl(.pendingWords)
                        ))
                        out.append(RowControl(
                            id: "pending-drop:\(colKey)",
                            rowIdentity: rowId,
                            frame: parts.slice,
                            action: .positionPendingDrop(orderId: oid, columnKey: colKey),
                            isEnabled: true,
                            tooltip: r.cells[cellIdx].tooltip,
                            style: .inlineControl(.pendingDrop)
                        ))
                    }
                }
            }

        case .orders:
            guard owner.ordersFlatEntries.indices.contains(rowIndex) else { return [] }
            switch owner.ordersFlatEntries[rowIndex] {
            case .working(let r):
                let showActs = r.isSelected || isHovered
                let isFocusedSel = r.isSelected && !theme.isWindowInactive
                if showActs {
                    let (modRect, canRect, chartRect) = workingOrderActionRects(in: wholeRow, actions: r.actions)
                    if let modAct = r.actions.first {
                        out.append(RowControl(
                            id: "mod:\(r.orderId)",
                            rowIdentity: rowId,
                            frame: modRect,
                            action: .modifyOrder(orderId: r.orderId),
                            isEnabled: modAct.isEnabled,
                            tooltip: modAct.disabledReason,
                            style: .overlayButton(
                                title: modAct.title,
                                symbolName: nil,
                                isDestructive: false,
                                isOnSelectedRow: isFocusedSel
                            )
                        ))
                    }
                    if r.actions.count >= 2 {
                        let canAct = r.actions[1]
                        out.append(RowControl(
                            id: "can:\(r.orderId)",
                            rowIdentity: rowId,
                            frame: canRect,
                            action: .cancelOrder(orderId: r.orderId),
                            isEnabled: canAct.isEnabled,
                            tooltip: canAct.disabledReason,
                            style: .overlayButton(
                                title: canAct.title,
                                symbolName: nil,
                                isDestructive: canAct.isDestructive,
                                isOnSelectedRow: isFocusedSel
                            )
                        ))
                    }
                    out.append(RowControl(
                        id: "chart:\(r.orderId)",
                        rowIdentity: rowId,
                        frame: chartRect,
                        action: .orderChart(orderId: r.orderId, symbol: r.underlyingSymbol),
                        isEnabled: true,
                        tooltip: localizer.string("portfolio.action.showOnChart"),
                        style: .overlayButton(
                            title: nil,
                            symbolName: "chart.xyaxis.line",
                            isDestructive: false,
                            isOnSelectedRow: isFocusedSel
                        )
                    ))
                }
                if includeInlineControls, let pend = r.pendingModification, let track = owner.ordersTracks.first(where: { $0.id == "state" }) {
                    let parts = pendingChangeRects(pend.summaryChipText, in: stateRect(of: r, track: track, in: wholeRow, hasButtons: showActs))
                    out.append(RowControl(
                        id: "pending-review:\(r.orderId)",
                        rowIdentity: rowId,
                        frame: parts.words,
                        action: .orderPendingReview(orderId: r.orderId),
                        isEnabled: true,
                        tooltip: pend.summaryChipText,
                        style: .inlineControl(.pendingWords)
                    ))
                    out.append(RowControl(
                        id: "pending-drop:\(r.orderId)",
                        rowIdentity: rowId,
                        frame: parts.drop,
                        action: .orderPendingDrop(orderId: r.orderId),
                        isEnabled: true,
                        tooltip: pend.summaryChipText,
                        style: .inlineControl(.pendingDrop)
                    ))
                }

            case .done(let d):
                let showActs = d.isSelected || isHovered
                let isFocusedSel = d.isSelected && !theme.isWindowInactive
                if showActs {
                    if d.isRejected {
                        let cRect = doneActionRect(isRejected: true, in: wholeRow)
                        out.append(RowControl(
                            id: "clear:\(d.entityId)",
                            rowIdentity: rowId,
                            frame: cRect,
                            action: .clearRejected(entityId: d.entityId),
                            isEnabled: true,
                            tooltip: nil,
                            style: .overlayButton(
                                title: localizer.string("portfolio.action.clear"),
                                symbolName: nil,
                                isDestructive: false,
                                isOnSelectedRow: isFocusedSel
                            )
                        ))
                    } else if let moment = d.happenedAt {
                        let rRect = doneActionRect(isRejected: false, in: wholeRow)
                        out.append(RowControl(
                            id: "replay:\(d.entityId)",
                            rowIdentity: rowId,
                            frame: rRect,
                            action: .replayButton(entityId: d.entityId, symbol: d.underlyingSymbol, happenedAt: moment),
                            isEnabled: true,
                            tooltip: localizer.string("portfolio.action.replayThisMoment"),
                            style: .overlayButton(
                                title: nil,
                                symbolName: "clock.arrow.circlepath",
                                isDestructive: false,
                                isOnSelectedRow: isFocusedSel
                            )
                        ))
                    }
                }
                if includeInlineControls,
                   let timeTrack = owner.ordersTracks.first(where: { $0.id == "time" }),
                   d.timeLabel != nil, let moment = d.happenedAt, !d.isRejected {
                    let tRect = CGRect(x: timeTrack.x, y: wholeRow.minY, width: timeTrack.width, height: wholeRow.height)
                    out.append(RowControl(
                        id: "time:\(d.entityId)",
                        rowIdentity: rowId,
                        frame: tRect,
                        action: .replayTime(entityId: d.entityId, symbol: d.underlyingSymbol, happenedAt: moment),
                        isEnabled: true,
                        tooltip: localizer.string("portfolio.replayThisMomentTip"),
                        style: .inlineControl(.replayTime)
                    ))
                }

            case .doneCaption, .emptyWorking:
                break
            }

        case .filled:
            guard owner.filledFlatEntries.indices.contains(rowIndex),
                  case .fill(let r) = owner.filledFlatEntries[rowIndex] else { return [] }
            let showActs = r.isSelected || isHovered
            let isFocusedSel = r.isSelected && !theme.isWindowInactive
            if showActs {
                let repRect = doneActionRect(isRejected: false, in: wholeRow)
                out.append(RowControl(
                    id: "replay:\(r.executionId)",
                    rowIdentity: rowId,
                    frame: repRect,
                    action: .replayButton(entityId: r.executionId, symbol: r.underlyingSymbol, happenedAt: r.happenedAt),
                    isEnabled: true,
                    tooltip: nil,
                    style: .overlayButton(
                        title: localizer.string("portfolio.action.replayThisMoment"),
                        symbolName: nil,
                        isDestructive: false,
                        isOnSelectedRow: isFocusedSel
                    )
                ))
            }
            if includeInlineControls, let timeTrack = owner.filledTracks.first(where: { $0.id == "time" }) {
                let tRect = CGRect(x: timeTrack.x, y: wholeRow.minY, width: timeTrack.width, height: wholeRow.height)
                out.append(RowControl(
                    id: "time:\(r.executionId)",
                    rowIdentity: rowId,
                    frame: tRect,
                    action: .replayTime(entityId: r.executionId, symbol: r.underlyingSymbol, happenedAt: r.happenedAt),
                    isEnabled: true,
                    tooltip: r.timeTooltip,
                    style: .inlineControl(.replayTime)
                ))
            }

        case .cancelled:
            let rows = owner.portfolioViewModel.cancelledTab.rows
            guard rows.indices.contains(rowIndex) else { return [] }
            let r = rows[rowIndex]
            guard let moment = r.happenedAt else { return [] }
            let showActs = r.isSelected || isHovered
            let isFocusedSel = r.isSelected && !theme.isWindowInactive
            if showActs {
                let repRect = doneActionRect(isRejected: false, in: wholeRow)
                out.append(RowControl(
                    id: "replay:\(r.orderId)",
                    rowIdentity: rowId,
                    frame: repRect,
                    action: .replayButton(entityId: r.orderId, symbol: r.underlyingSymbol, happenedAt: moment),
                    isEnabled: true,
                    tooltip: nil,
                    style: .overlayButton(
                        title: localizer.string("portfolio.action.replayThisMoment"),
                        symbolName: nil,
                        isDestructive: false,
                        isOnSelectedRow: isFocusedSel
                    )
                ))
            }
            if includeInlineControls, let timeTrack = owner.cancelledTracks.first(where: { $0.id == "time" }) {
                let tRect = CGRect(x: timeTrack.x, y: wholeRow.minY, width: timeTrack.width, height: wholeRow.height)
                out.append(RowControl(
                    id: "time:\(r.orderId)",
                    rowIdentity: rowId,
                    frame: tRect,
                    action: .replayTime(entityId: r.orderId, symbol: r.underlyingSymbol, happenedAt: moment),
                    isEnabled: true,
                    tooltip: localizer.string("portfolio.replayThisMomentTip"),
                    style: .inlineControl(.replayTime)
                ))
            }
        }

        return out
    }

    private func accessibilityName(for control: RowControl, in owner: PortfolioTableView) -> String {
        switch control.style {
        case .overlayButton(let title, _, _, _):
            if let title, !title.isEmpty { return title }
            return control.tooltip ?? ""
        case .orderChip(let text, _):
            return control.tooltip ?? text
        case .inlineControl(.replayTime):
            return owner.localizer.string("portfolio.action.replayThisMoment")
        case .inlineControl(.pendingWords):
            return control.tooltip ?? ""
        case .inlineControl(.pendingDrop):
            return owner.localizer.string("portfolio.action.clear")
        }
    }

    /// Executes a row control using ONLY the remembered entity ids carried in `action` (never a row number).
    private func perform(_ action: RowControlAction, anchorRect: CGRect, in owner: PortfolioTableView) {
        owner.noteControlPerformed()
        switch action {
        case .positionAction(let positionId, let kind):
            owner.onSelectWorkspaceItem?(.position(id: positionId), [])
            owner.onPositionRowAction?(positionId, kind)
        case .positionOrderChip(let symbol, let primaryOrderId):
            owner.onJumpToSymbolOrders?(symbol, primaryOrderId)
        case .positionPendingReview(let orderId, _), .orderPendingReview(let orderId):
            owner.onReviewPendingOrderModification?(orderId)
        case .positionPendingDrop(let orderId, _), .orderPendingDrop(let orderId):
            owner.onDropPendingOrderModification?(orderId)
        case .resumeDraft(let draftKey):
            owner.onResumeDraft?(draftKey)
        case .discardDraft(let draftKey):
            owner.onDiscardDraft?(draftKey)
        case .modifyOrder(let orderId):
            if tabKind == .orders {
                owner.onSelectWorkspaceItem?(.order(id: orderId), [])
            }
            owner.onOpenModifyOrderPopover?(orderId, owner.convert(anchorRect, from: self))
        case .cancelOrder(let orderId):
            if tabKind == .orders {
                owner.onSelectWorkspaceItem?(.order(id: orderId), [])
            }
            owner.onAskCancelOrder?(orderId)
        case .orderChart(_, let symbol):
            owner.onOpenSymbolOnTrade?(symbol, false)
        case .clearRejected(let entityId):
            owner.onClearRejectedOrder?(entityId)
        case .replayButton(_, let symbol, let happenedAt), .replayTime(_, let symbol, let happenedAt):
            owner.onReplayMoment?(symbol, happenedAt)
        }
    }

    fileprivate func validateActivePress(in owner: PortfolioTableView) {
        guard var press = activePress, !press.isInvalidated else { return }
        guard owner.portfolioViewModel.activeTab == tabKind,
              let rIdx = rowIndex(for: press.rowIdentity, in: owner) else {
            invalidateActivePress()
            return
        }
        let currentTop = owner.rowTopCoordinate(ofRow: rIdx, in: self)
        guard abs(currentTop - press.initialRowTopInWindow) <= 0.5 else {
            invalidateActivePress()
            return
        }
        guard let matching = shownControls(at: rIdx, in: owner).first(where: {
            $0.id == press.controlId && $0.action == press.action && $0.isEnabled
        }), matching.frame.contains(press.pressPoint) else {
            invalidateActivePress()
            return
        }
        press.currentFrame = matching.frame
        activePress = press
    }

    private func invalidateActivePress() {
        guard var press = activePress else { return }
        let oldRect = press.currentFrame
        press.isInvalidated = true
        press.isInside = false
        activePress = press
        setNeedsDisplay(oldRect)
        syncRowActionsOverlay()
    }

    private func updateActivePressInside(_ isInside: Bool) {
        guard var press = activePress, !press.isInvalidated, press.isInside != isInside else { return }
        press.isInside = isInside
        activePress = press
        setNeedsDisplay(press.currentFrame)
        syncRowActionsOverlay()
    }

    fileprivate func isExposedAt(_ windowPoint: NSPoint) -> Bool {
        guard !isHiddenOrHasHiddenAncestor else { return false }
        guard let window, let contentView = window.contentView else { return true }
        let hitPoint = contentView.superview.map { $0.convert(windowPoint, from: nil) }
            ?? contentView.convert(windowPoint, from: nil)
        guard let hit = contentView.hitTest(hitPoint) else { return false }
        return hit === self || hit.isDescendant(of: self)
    }

    /// What the pointer is on inside a row: a shown control (which looks pointed at) and what its help tag says (`A71`, `A166`).
    private func thing(at point: CGPoint, row: Int, in owner: PortfolioTableView) -> (control: RowControlIdentity?, rect: CGRect?, help: String?) {
        let place = rect(ofRow: row), localizer = owner.localizer
        func isIn(_ id: String, _ tracks: [PortfolioTableView.ResolvedTrack]) -> Bool {
            tracks.contains { $0.id == id && point.x >= $0.x && point.x < $0.x + $0.width }
        }

        // First ask the single source of truth for controls that are actually shown right now.
        if let control = shownControls(at: row, in: owner).first(where: { $0.frame.contains(point) }) {
            let highlighted = control.isEnabled ? control.identity : nil
            let rect: CGRect? = control.isEnabled ? control.frame : nil
            return (highlighted, rect, control.tooltip)
        }

        switch tabKind {
        case .positions:
            let rows = owner.portfolioViewModel.positionsTab.rows
            guard rows.indices.contains(row) else { return (nil, nil, nil) }
            let item = rows[row]
            if let chip = positionOrderChipRect(for: item, in: place, owner: owner), chip.contains(point) {
                return (nil, nil, item.workingOrderChipTooltip)
            }
            let column = column(at: point), fitted = owner.positionsFittedColumnIndices
            if column == 0 {
                if let halted = item.haltedHelp, let tagRect = positionHaltedTagRect(for: item, in: place, owner: owner), tagRect.contains(point) {
                    return (nil, nil, halted)
                }
                return (nil, nil, item.subtitleName.isEmpty || item.subtitleName == item.symbolTitle ? nil : item.subtitleName)
            }
            guard fitted.indices.contains(column), item.cells.indices.contains(fitted[column] - 1) else { return (nil, nil, nil) }
            return (nil, nil, item.cells[fitted[column] - 1].tooltip)
        case .orders:
            guard owner.ordersFlatEntries.indices.contains(row) else { return (nil, nil, nil) }
            switch owner.ordersFlatEntries[row] {
            case .working(let order):
                if let track = owner.ordersTracks.first(where: { $0.id == "ord" }), isIn("ord", owner.ordersTracks) {
                    let note = order.placedInAnotherAppNote ?? order.detailText
                    // A name that is shortened or broken stands whole here.
                    let font = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: true)
                    let isWhole = KeelTypography.fits(order.titleText, font: font, width: track.width - 8)
                    return (nil, nil, isWhole || note.contains(order.titleText) ? note : "\(order.titleText)\n\(note)")
                }
                if isIn("sym", owner.ordersTracks), let halted = order.haltedHelp { return (nil, nil, halted) }
                if isIn("qty", owner.ordersTracks) { return (nil, nil, order.partialFillTooltip) }
                if isIn("dist", owner.ordersTracks) { return (nil, nil, order.distanceTooltip) }
                if isIn("hrs", owner.ordersTracks) { return (nil, nil, order.hoursBadgeText == nil ? nil : order.hoursTooltip) }
                if isIn("state", owner.ordersTracks) { return (nil, nil, order.pendingModification?.summaryChipText ?? order.statusDetailText) }
                return (nil, nil, nil)
            case .done(let order):
                if isIn("ord", owner.ordersTracks) { return (nil, nil, order.summaryLine) }
                if isIn("state", owner.ordersTracks) { return (nil, nil, order.stateDetail) }
                return (nil, nil, nil)
            case .doneCaption, .emptyWorking:
                return (nil, nil, nil)
            }
        case .filled:
            guard owner.filledFlatEntries.indices.contains(row) else { return (nil, nil, nil) }
            switch owner.filledFlatEntries[row] {
            case .dayHeader(let day):
                let tag = KeelTagView.measuredSize(for: Self.provenanceTag(of: day))
                return (nil, nil, point.x >= bounds.width - 18 - tag.width ? day.provenanceTooltip : nil)
            case .fill(let fill):
                if isIn("time", owner.filledTracks) { return (nil, nil, fill.timeTooltip) }
                return (nil, nil, isIn("venue", owner.filledTracks) ? fill.specialMarkTooltip : nil)
            }
        case .cancelled:
            let rows = owner.portfolioViewModel.cancelledTab.rows
            guard rows.indices.contains(row), rows[row].happenedAt != nil else { return (nil, nil, nil) }
            return (nil, nil, isIn("time", owner.cancelledTracks) ? localizer.string("portfolio.replayThisMomentTip") : nil)
        }
    }

    private static func provenanceTag(of day: PortfolioFilledDaySectionViewModel) -> KeelTagModel {
        KeelTagModel(text: day.provenancePillText, tone: .neutral)
    }

    override public func mouseExited(with event: NSEvent) {
        guard let owner else { return }
        let hadHoverControl = clearControlUnderPointerAndTooltip()
        if activePress != nil {
            // Keep the press tracked while dragging outside the table so pulling back restores it;
            // only draw unpressed until the pointer returns or releases.
            updateActivePressInside(false)
            if hadHoverControl { needsDisplay = true }
            return
        }
        let activeTV = owner.activeCanvasTableView
        let exitLocalInActive = activeTV.convert(event.locationInWindow, from: nil)
        let pointerLeftActiveTable = activeTV.isHiddenOrHasHiddenAncestor
            || !activeTV.visibleRect.intersection(activeTV.bounds).contains(exitLocalInActive)
        if (owner.portfolioViewModel.activeTab == tabKind && !isHiddenOrHasHiddenAncestor) || pointerLeftActiveTable {
            owner.lastPointerWindowPoint = nil
            owner.lastPointerSpot = nil
            owner.suppressedHoverWindowPoint = nil
            if owner.hoveredRowIdentity != nil {
                owner.hoveredRowIdentity = nil
                activeTV.needsDisplay = true
            }
        }
        if hadHoverControl { needsDisplay = true }
        syncRowActionsOverlay()
        if tabKind == .positions {
            owner.onPositionsHoverChanged?(false)
        }
    }

    // MARK: - Pointer Click, Double-Click, & Context Menu Dispatch

    override public func mouseDown(with event: NSEvent) {
        guard let owner, owner.portfolioViewModel.activeTab == tabKind else { return }
        if let prev = activePress { setNeedsDisplay(prev.currentFrame) }
        activePress = nil
        swallowedPress = false

        let winPt = event.locationInWindow
        let pt = convert(winPt, from: nil)
        if owner.needsPostChangeNilSpotCheck && owner.lastPointerSpot == nil {
            owner.lastPointerWindowPoint = winPt
            owner.reconcilePointerAfterSelfChange(armWhenSpotWasNil: true)
        } else {
            owner.needsPostChangeNilSpotCheck = false
            owner.lastPointerWindowPoint = winPt
            owner.lastPointerSpot = owner.currentPointerSpot()
        }
        let rIdx = row(at: pt)
        guard rIdx >= 0 else {
            lastRowClickIdentity = nil
            return
        }

        // 1. Controls in a row act on mouseUp only, never on mouseDown, and only if shown and unguarded (`A166`).
        if let control = shownControls(at: rIdx, in: owner).first(where: { $0.frame.contains(pt) }) {
            lastRowClickIdentity = nil
            if owner.isControlPressGuarded || !control.isEnabled {
                swallowedPress = true
                return
            }
            let topY = owner.rowTopCoordinate(ofRow: rIdx, in: self)
            activePress = ActiveControlPress(
                rowIdentity: control.rowIdentity,
                controlId: control.id,
                action: control.action,
                pressPoint: pt,
                initialRowTopInWindow: topY,
                currentFrame: control.frame,
                isInside: true,
                isInvalidated: false
            )
            setNeedsDisplay(control.frame)
            syncRowActionsOverlay()
            return
        }

        // 2. Row body click: double-click only counts when the second click lands on the same row identity.
        let currentIdentity = rowIdentity(at: rIdx, in: owner)
        let effectiveClickCount = (event.clickCount >= 2 && currentIdentity != nil && currentIdentity == lastRowClickIdentity)
            ? event.clickCount
            : 1
        lastRowClickIdentity = currentIdentity
        owner.userSelectedRowIdentity = currentIdentity

        switch tabKind {
        case .positions:
            handlePositionsRowBodyClick(rowIndex: rIdx, point: pt, clickCount: effectiveClickCount, modifiers: event.modifierFlags, owner: owner)
        case .orders:
            handleOrdersRowBodyClick(rowIndex: rIdx, clickCount: effectiveClickCount, owner: owner)
        case .filled:
            handleFilledRowBodyClick(rowIndex: rIdx, clickCount: effectiveClickCount, owner: owner)
        case .cancelled:
            handleCancelledRowBodyClick(rowIndex: rIdx, clickCount: effectiveClickCount, owner: owner)
        }
    }

    override public func mouseDragged(with event: NSEvent) {
        if swallowedPress { return }
        guard let owner, let press = activePress else {
            super.mouseDragged(with: event)
            return
        }
        validateActivePress(in: owner)
        guard let currentPress = activePress, !currentPress.isInvalidated else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let rIdx = row(at: pt)
        let isStillOnSameControl: Bool
        if rIdx >= 0,
           rowIdentity(at: rIdx, in: owner) == currentPress.rowIdentity,
           let matched = shownControls(at: rIdx, in: owner).first(where: {
               $0.id == currentPress.controlId && $0.action == currentPress.action && $0.isEnabled && $0.frame.contains(pt)
           }) {
            activePress?.currentFrame = matched.frame
            isStillOnSameControl = true
        } else {
            isStillOnSameControl = false
        }
        _ = press
        updateActivePressInside(isStillOnSameControl)
    }

    override public func mouseUp(with event: NSEvent) {
        if swallowedPress {
            swallowedPress = false
            return
        }
        guard let owner, let press = activePress else {
            super.mouseUp(with: event)
            return
        }
        validateActivePress(in: owner)
        let validated = activePress
        activePress = nil
        setNeedsDisplay(press.currentFrame)
        syncRowActionsOverlay()

        let winPt = event.locationInWindow
        let pt = convert(winPt, from: nil)

        if let validated,
           !validated.isInvalidated,
           !owner.isControlPressGuarded,
           !isHiddenOrHasHiddenAncestor,
           owner.portfolioViewModel.activeTab == tabKind,
           isExposedAt(winPt) {
            let rIdx = row(at: pt)
            if rIdx >= 0,
               rowIdentity(at: rIdx, in: owner) == validated.rowIdentity,
               let matched = shownControls(at: rIdx, in: owner).first(where: {
                   $0.id == validated.controlId && $0.action == validated.action && $0.isEnabled && $0.frame.contains(pt)
               }) {
                perform(validated.action, anchorRect: matched.frame, in: owner)
            }
        }

        // Refresh pointer hover state after release (e.g., if the user released outside the table).
        let visible = visibleRect.intersection(bounds)
        if !visible.contains(pt) {
            owner.lastPointerWindowPoint = nil
            owner.lastPointerSpot = nil
            owner.suppressedHoverWindowPoint = nil
            if owner.hoveredRowIdentity != nil {
                owner.hoveredRowIdentity = nil
                needsDisplay = true
            }
            _ = clearControlUnderPointerAndTooltip()
            syncRowActionsOverlay()
            if tabKind == .positions {
                owner.onPositionsHoverChanged?(false)
            }
        } else if owner.portfolioViewModel.activeTab == tabKind {
            owner.lastPointerWindowPoint = winPt
            let rIdx = row(at: pt)
            let identity = rIdx >= 0 ? rowIdentity(at: rIdx, in: owner) : nil
            let nextHovered = owner.suppressedHoverWindowPoint == nil ? (identity?.hoverKey != nil ? identity : nil) : nil
            if owner.hoveredRowIdentity != nextHovered {
                owner.hoveredRowIdentity = nextHovered
                needsDisplay = true
            }
            let found = rIdx >= 0 ? thing(at: pt, row: rIdx, in: owner) : nil
            controlUnderPointer = found?.control
            controlUnderPointerRect = found?.rect
            if toolTip != found?.help { toolTip = found?.help }
            owner.lastPointerSpot = owner.currentPointerSpot()
            syncRowActionsOverlay()
        }
    }

    override public func rightMouseDown(with event: NSEvent) {
        guard let owner else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let rIdx = row(at: pt)
        guard rIdx >= 0 else { return }
        guard let menu = menu(ofRow: rIdx, in: owner), !menu.items.isEmpty else { return }
        if let selection = workspaceSelection(forRow: rIdx) { owner.onSelectWorkspaceItem?(selection, []) }
        owner.onRowMenu?(menu, owner.convert(event.locationInWindow, from: nil))
    }

    func menu(ofRow row: Int, in owner: PortfolioTableView) -> PortfolioItemMenu? {
        switch tabKind {
        case .positions:
            let rows = owner.portfolioViewModel.positionsTab.rows
            guard rows.indices.contains(row) else { return nil }
            let r = rows[row]
            let target: PortfolioItemMenu.Target?
            switch r.kind {
            case .position: target = r.positionId.map { .position($0) }
            case .draft: target = r.draftKey.map { .draft($0) }
            case .loneWorkingOrder, .orderSentenceSubrow: target = r.orderId.map { .workingOrder($0) }
            default: target = nil
            }
            return PortfolioItemMenu(items: r.contextMenuItems, symbol: r.underlyingSymbol, target: target)
        case .orders:
            guard owner.ordersFlatEntries.indices.contains(row) else { return nil }
            switch owner.ordersFlatEntries[row] {
            case .working(let r):
                return PortfolioItemMenu(items: r.contextMenuItems, symbol: r.underlyingSymbol, target: .workingOrder(r.orderId))
            case .done(let d):
                return PortfolioItemMenu(items: d.contextMenuItems, symbol: d.underlyingSymbol, happenedAt: d.happenedAt, target: .doneToday(d.kind, d.entityId))
            case .doneCaption, .emptyWorking:
                return nil
            }
        case .filled:
            guard owner.filledFlatEntries.indices.contains(row), case .fill(let r) = owner.filledFlatEntries[row] else { return nil }
            return PortfolioItemMenu(items: r.contextMenuItems, symbol: r.underlyingSymbol, happenedAt: r.happenedAt, target: .fill(r.executionId))
        case .cancelled:
            let rows = owner.portfolioViewModel.cancelledTab.rows
            guard rows.indices.contains(row) else { return nil }
            let r = rows[row]
            return PortfolioItemMenu(items: r.contextMenuItems, symbol: r.underlyingSymbol, happenedAt: r.happenedAt, target: .cancelledOrder(r.orderId))
        }
    }

    private func handlePositionsRowBodyClick(
        rowIndex: Int,
        point: CGPoint,
        clickCount: Int,
        modifiers: NSEvent.ModifierFlags,
        owner: PortfolioTableView
    ) {
        let rows = owner.portfolioViewModel.positionsTab.rows
        guard rows.indices.contains(rowIndex) else { return }
        let r = rows[rowIndex]
        let wholeRow = rect(ofRow: rowIndex)
        let rowRect = firstLine(of: wholeRow)
        let buttonLine = actionLine(of: wholeRow, owner: owner)

        switch r.kind {
        case .position:
            guard let pid = r.positionId else { return }

            // Editable cell click / double-click (`Qty`, `Entry`, `Stop`, `Target`)
            for (fOrd, origIdx) in owner.positionsFittedColumnIndices.enumerated() where origIdx > 0 && fOrd < owner.positionsTracks.count {
                let tr = owner.positionsTracks[fOrd]
                let cellRect = CGRect(x: tr.x, y: rowRect.minY, width: tr.width, height: rowRect.height)
                guard cellRect.contains(point) else { continue }
                let editCol = tr.editableColumn ?? (tr.columnId == .quantity ? .quantity : nil)
                if let editCol {
                    if clickCount == 2 {
                        if owner.onBeginCellEdit?(pid, editCol) == true {
                            return
                        }
                    } else if tr.editableColumn != nil {
                        owner.onSelectEditableCell?(pid, editCol)
                        return
                    }
                }
            }

            owner.onSelectWorkspaceItem?(.position(id: pid), modifiers)
            if clickCount == 2 {
                owner.onOpenSymbolOnTrade?(r.underlyingSymbol, false)
            }

        case .draft:
            guard let dKey = r.draftKey else { return }
            if clickCount == 2 {
                owner.onResumeDraft?(dKey)
            }

        case .loneWorkingOrder, .orderSentenceSubrow:
            guard let oid = r.orderId else { return }
            owner.onSelectWorkspaceItem?(.order(id: oid), [])
            if clickCount == 2 {
                let targetRect = genericRowActionRects(actions: r.hoverActions, in: buttonLine)
                    .first(where: { $0.1.id.hasPrefix("pf-wm-") })?.0 ?? rowRect
                owner.onOpenModifyOrderPopover?(oid, owner.convert(targetRect, from: self))
            }

        default:
            break
        }
    }

    private func handleOrdersRowBodyClick(rowIndex: Int, clickCount: Int, owner: PortfolioTableView) {
        guard owner.ordersFlatEntries.indices.contains(rowIndex) else { return }
        let rowRect = rect(ofRow: rowIndex)

        switch owner.ordersFlatEntries[rowIndex] {
        case .working(let r):
            owner.onSelectWorkspaceItem?(.order(id: r.orderId), [])
            if clickCount == 2, r.actions.first?.isEnabled == true {
                let (modRect, _, _) = workingOrderActionRects(in: rowRect, actions: r.actions)
                owner.onOpenModifyOrderPopover?(r.orderId, owner.convert(modRect, from: self))
            }

        case .done(let d):
            let sel: WorkspaceSelection = d.kind == .fill ? .fill(id: d.entityId) : .cancelledOrder(id: d.entityId)
            owner.onSelectWorkspaceItem?(sel, [])
            if clickCount == 2 {
                owner.onOpenSymbolOnTrade?(d.underlyingSymbol, false)
            }

        default:
            break
        }
    }

    private func handleFilledRowBodyClick(rowIndex: Int, clickCount: Int, owner: PortfolioTableView) {
        guard owner.filledFlatEntries.indices.contains(rowIndex),
              case .fill(let r) = owner.filledFlatEntries[rowIndex] else { return }
        owner.onSelectWorkspaceItem?(.fill(id: r.executionId), [])
        if clickCount == 2 {
            owner.onOpenSymbolOnTrade?(r.underlyingSymbol, false)
        }
    }

    private func handleCancelledRowBodyClick(rowIndex: Int, clickCount: Int, owner: PortfolioTableView) {
        let rows = owner.portfolioViewModel.cancelledTab.rows
        guard rows.indices.contains(rowIndex) else { return }
        let r = rows[rowIndex]
        owner.onSelectWorkspaceItem?(.cancelledOrder(id: r.orderId), [])
        if clickCount == 2 {
            owner.onOpenSymbolOnTrade?(r.underlyingSymbol, false)
        }
    }

    // MARK: - Synchronous Core Graphics Row Rendering (`drawRow(_:clipRect:)`)

    override public func drawRow(_ row: Int, clipRect: NSRect) {
        guard let owner else { return }
        let rowRect = rect(ofRow: row)
        guard rowRect.intersects(clipRect) else { return }

        switch tabKind {
        case .positions:
            drawPositionsRow(index: row, in: rowRect, clip: clipRect, owner: owner)
        case .orders:
            drawOrdersRow(index: row, in: rowRect, owner: owner)
        case .filled:
            drawFilledRow(index: row, in: rowRect, owner: owner)
        case .cancelled:
            drawCancelledRow(index: row, in: rowRect, owner: owner)
        }
    }

    private func drawPositionsRow(index: Int, in wholeRow: CGRect, clip: CGRect, owner: PortfolioTableView) {
        let rowRect = firstLine(of: wholeRow)
        let posTab = owner.portfolioViewModel.positionsTab
        let theme = owner.theme
        if posTab.rows.isEmpty {
            if index == 0 {
                KeelTypography.drawSingleLine(
                    posTab.emptyText,
                    in: Self.emptyTextRect(in: bounds),
                    font: KeelTypography.font(.body, tabularDigits: false),
                    color: theme.muted,
                    alignment: .left
                )
            }
            return
        }
        guard posTab.rows.indices.contains(index) else { return }
        let r = posTab.rows[index]

        if r.kind == .sectionHeader {
            KeelTypography.drawSingleLine(
                r.symbolTitle,
                in: CGRect(x: 18, y: rowRect.minY + 10, width: max(120, bounds.width - 36), height: 14),
                font: KeelTypography.font(.subheadline, tabularDigits: false),
                color: theme.muted,
                alignment: .left
            )
            return
        }

        let rowId = rowIdentity(at: index, in: owner)
        let isHovered = (rowId != nil && owner.hoveredRowIdentity == rowId)
        let isFocusedSel = (r.isSelected || r.isMultiSelected) && !theme.isWindowInactive
        let pillRect = wholeRow.insetBy(dx: 4, dy: 0)

        if r.isSelected || r.isMultiSelected {
            let selFill = theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused
            KeelDrawing.fillRoundedRect(pillRect, radius: 7, color: selFill)
        } else if isHovered && r.kind != .groupSubtotal {
            KeelDrawing.fillRoundedRect(pillRect, radius: 7, color: theme.hoverOverlay)
        }

        if r.kind == .orderSentenceSubrow {
            let fg = isFocusedSel ? theme.onTint : theme.muted
            KeelTypography.drawSingleLine(
                r.symbolTitle,
                in: CGRect(x: 28, y: rowRect.minY, width: max(80, bounds.width - 40), height: rowRect.height),
                font: KeelTypography.font(.callout, tabularDigits: true),
                color: fg,
                alignment: .left
            )
            return
        }

        let bodyNumFont = KeelTypography.figures(ofSize: 13)
        let subNumFont = KeelTypography.figures(ofSize: 12)
        let bodyTextFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)
        let subTextFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
        let numCellFont = (r.kind == .groupSubtotal) ? subNumFont : bodyNumFont
        let textCellFont = (r.kind == .groupSubtotal) ? subTextFont : bodyTextFont

        // Data cells (columns 1..N)
        for (fOrd, origIdx) in owner.positionsFittedColumnIndices.enumerated() where origIdx > 0 && fOrd < owner.positionsTracks.count {
            let cellIdx = origIdx - 1
            guard r.cells.indices.contains(cellIdx) else { continue }
            let cell = r.cells[cellIdx]
            let tr = owner.positionsTracks[fOrd]
            let cellRect = CGRect(x: tr.x, y: rowRect.minY, width: tr.width, height: rowRect.height)

            // Of a hundred columns only those in sight cost anything, and of a quote only the cells it changed.
            if cell.isActivelyEditing || cell.text.isEmpty && !cell.isCellSelected && !cell.hasPendingChange || !cellRect.intersects(clip) || !needsToDraw(cellRect) {
                continue
            }

            // `Last` tick flash pill (`FEATURE-SPEC.md` §2)
            if cell.flashDirection != 0 && !theme.reduceMotion && !isFocusedSel {
                let flashFill = cell.flashDirection > 0 ? theme.riseSoft : theme.fallSoft
                KeelDrawing.fillRoundedRect(cellRect.insetBy(dx: 2, dy: 4), radius: 4, color: flashFill)
            }

            if cell.isCellSelected {
                KeelDrawing.strokeRoundedRect(cellRect.insetBy(dx: 1, dy: 3), radius: 5, lineWidth: 1.5, color: theme.tint)
            }

            if cell.hasPendingChange, let from = cell.pendingFromText, let to = cell.pendingToText {
                let font = KeelTypography.figures(ofSize: 12, weight: .medium)
                let color = isFocusedSel ? theme.onTint : theme.accentInk
                let parts = cellRect.divided(atDistance: Self.dropWidth, from: .maxXEdge)
                if let rowId {
                    let revId = RowControlIdentity(row: rowId, controlId: "pending-review:\(cell.columnKey)")
                    let dropId = RowControlIdentity(row: rowId, controlId: "pending-drop:\(cell.columnKey)")
                    if activeVisualPressedControl == revId {
                        KeelDrawing.fillRoundedRect(parts.remainder.insetBy(dx: 1, dy: 4), radius: 5, color: theme.pressOverlay)
                    }
                    if activeVisualPressedControl == dropId {
                        KeelDrawing.fillRoundedRect(parts.slice.insetBy(dx: 1, dy: 4), radius: 5, color: theme.pressOverlay)
                    }
                }
                KeelTypography.drawSingleLine(
                    "\u{270E} \(from) \u{2192} \(to)", in: parts.remainder.insetBy(dx: 2, dy: 0), font: font, color: color, alignment: .right
                )
                KeelTypography.drawSingleLine("\u{00D7}", in: parts.slice, font: font, color: color, alignment: .center)
                continue
            }

            let baseFg: NSColor
            if isFocusedSel {
                baseFg = theme.onTint
            } else {
                switch cell.tone {
                case .positive: baseFg = theme.rise
                case .negative: baseFg = theme.fall
                case .warning: baseFg = theme.warning
                case .critical: baseFg = theme.danger
                case .neutral: baseFg = r.kind == .groupSubtotal || cell.text == KeelFormat.emDash ? theme.muted : theme.text
                }
            }
            let alpha: CGFloat = (cell.isFrozen ? 0.50 : 1.0) * (tr.isDragSource ? 0.35 : 1.0)
            let isUnrealized = cell.columnKey == PortfolioColumnId.unrealized.rawValue
            // A sum has no percentage, but may have a mark before it.
            let cellText = isUnrealized && owner.positionsDropPercent && r.kind != .groupSubtotal
                ? cell.text.components(separatedBy: " ")[0]
                : cell.text
            let display = cell.text == KeelFormat.emDash ? "\u{2013}" : cell.extraLegCountBadge.map { "\(cellText) \($0)" } ?? cellText
            var figureRect = cellRect.insetBy(dx: 4, dy: 0)
            let usesFigures = tr.isNumeric && !(tr.columnId.map(PortfolioTableView.dateColumns.contains) ?? false)
            let baseCellFont = usesFigures ? numCellFont : textCellFont
            // Amount and percent of a large gain are a little smaller (never below 11 pt) rather than cut.
            let resolvedCellFont = isUnrealized || (r.kind == .groupSubtotal && cell.tooltip != nil)
                ? PeekFittingText.font(for: display, size: r.kind == .groupSubtotal ? 12 : 13, smallest: 11, weight: .regular, figures: usesFigures, width: figureRect.width)
                : baseCellFont
            figureRect.size.width -= PortfolioTableView.pointInset(cellText, in: tr, font: resolvedCellFont)
            KeelTypography.drawSingleLine(
                display,
                in: figureRect,
                font: resolvedCellFont,
                color: baseFg.withAlphaComponent(alpha),
                alignment: tr.isNumeric ? .right : .left
            )
        }

        let rowControls = shownControls(at: index, in: owner)
        let chipControl = rowControls.first {
            if case .orderChip = $0.style { return true }
            return false
        }

        // Pinned leading `Symbol` column + Working Order Chip (`Sell stop 172.00`)
        if let symTrack = owner.positionsTracks.first {
            let sx = enclosingScrollView?.contentView.bounds.origin.x ?? 0
            let symX = symTrack.x + sx
            if sx > 0 {
                theme.background.setFill()
                CGRect(x: sx, y: wholeRow.minY, width: symTrack.x + symTrack.width - 4, height: wholeRow.height).fill()
                if r.isSelected || r.isMultiSelected {
                    KeelDrawing.fillRoundedRect(
                        CGRect(x: sx + 4, y: wholeRow.minY, width: symTrack.width, height: wholeRow.height),
                        radius: 7,
                        color: theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused
                    )
                }
                if isHovered, !r.isSelected, !r.isMultiSelected, r.kind != .groupSubtotal {
                    // The row under the pointer is grey from its first letter on, not only behind the name (A123).
                    NSGraphicsContext.saveGraphicsState()
                    NSBezierPath(rect: CGRect(x: sx, y: wholeRow.minY, width: symTrack.x + symTrack.width - 4, height: wholeRow.height)).addClip()
                    KeelDrawing.fillRoundedRect(
                        CGRect(x: sx + 4, y: wholeRow.minY, width: symTrack.width + 20, height: wholeRow.height), radius: 7, color: theme.hoverOverlay
                    )
                    NSGraphicsContext.restoreGraphicsState()
                }
            }

            let symFont = Self.nameFont(of: r, isDocked: owner.isDockedCompact)
            let nameX = symX + 4
            let nameRoom = max(20, symX + symTrack.width - 4 - nameX)
            // Beside a preview the column can have no room for `Adj`: the name has its color then, as in the chain.
            let isMarkedByColor = r.isAdjusted && !Self.hasRoomForAdjustedTag(r, room: nameRoom, owner: owner)
            let symColor = isFocusedSel ? theme.onTint : isMarkedByColor ? theme.warning : (r.kind == .groupSubtotal ? theme.muted : theme.text)
            let tags = Self.nameTags(of: r, owner: owner)
            let rawSymW = ceil(KeelTypography.measureSingleLine(r.symbolTitle, font: symFont).width)
            let symDrawW: CGFloat
            if r.haltedHelp != nil, let haltedTag = tags.first {
                let haltedW = KeelTagView.measuredSize(for: haltedTag).width
                symDrawW = rawSymW + 6 + haltedW <= nameRoom ? nameRoom : max(24, nameRoom - haltedW - 6)
            } else {
                symDrawW = nameRoom
            }
            KeelTypography.drawSingleLine(
                r.symbolTitle,
                in: CGRect(x: nameX, y: rowRect.minY, width: symDrawW, height: rowRect.height),
                font: symFont,
                color: symColor,
                alignment: .left
            )
            var x = nameX + min(rawSymW, symDrawW) + 6
            for (tagIndex, tag) in tags.enumerated() {
                let size = KeelTagView.measuredSize(for: tag)
                if tagIndex == 0 && r.haltedHelp != nil {
                    let tagX = min(x, nameX + nameRoom - size.width)
                    KeelTagView.draw(
                        model: tag,
                        in: CGRect(x: tagX, y: rowRect.midY - size.height * 0.5, width: size.width, height: size.height),
                        theme: theme,
                        isOnFocusedSelectedRow: isFocusedSel
                    )
                    x = tagX + size.width + 4
                } else {
                    defer { x += size.width + 4 }
                    if x + size.width <= nameX + nameRoom {
                        KeelTagView.draw(
                            model: tag,
                            in: CGRect(x: x, y: rowRect.midY - size.height * 0.5, width: size.width, height: size.height),
                            theme: theme,
                            isOnFocusedSelectedRow: isFocusedSel
                        )
                    }
                }
            }
            if (!orderChipsOverlay.isOverlayEnabled || chipControl == nil),
               let chip = Self.orderChip(of: r),
               let place = chipControl?.frame ?? positionOrderChipRect(for: r, in: wholeRow, owner: owner) {
                KeelTagView.draw(model: chip, in: place, theme: theme, isOnFocusedSelectedRow: isFocusedSel)
                if let chipControlId = chipControl?.identity {
                    if activeVisualPressedControl == chipControlId {
                        KeelDrawing.fillRoundedRect(place, radius: 5, color: theme.pressOverlay)
                        KeelDrawing.strokeRoundedRect(
                            place, radius: 5, lineWidth: 1, color: isFocusedSel ? NSColor.white.withAlphaComponent(0.7) : theme.accent
                        )
                    } else if controlUnderPointer == chipControlId {
                        KeelDrawing.strokeRoundedRect(
                            place, radius: 5, lineWidth: 1, color: isFocusedSel ? NSColor.white.withAlphaComponent(0.7) : theme.accent
                        )
                    }
                }
            }
        }

        // Trailing Hover / Selected Row Action Buttons (`Add` / `Reduce` / `Close…` / `Options`)
        let overlayControls = rowControls.filter {
            if case .overlayButton = $0.style { return true }
            return false
        }
        if !overlayControls.isEmpty {
            if !owner.positionsActionsHaveOwnLine, let first = overlayControls.first?.frame, let lastTrack = owner.positionsTracks.last, first.minX - 5 < lastTrack.x + lastTrack.width {
                // Scrolled to the side the buttons stand over other columns, which give way as a whole: no half figure
                // looks out beside them.
                let edge = first.minX - 5
                let start = owner.positionsTracks.last { $0.x <= edge }.map { $0.isPinnedFirst ? edge : $0.x } ?? edge
                let end = min(pillRect.maxX, enclosingScrollView?.contentView.bounds.maxX ?? pillRect.maxX)
                let ground = CGRect(x: start, y: pillRect.minY, width: max(0, end - start), height: pillRect.height)
                theme.background.setFill()
                ground.fill()
                let isChosen = r.isSelected || r.isMultiSelected
                (isChosen ? (theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused) : theme.hoverOverlay).setFill()
                NSBezierPath(rect: ground).fill()
            }
            if !rowActionsOverlay.isOverlayEnabled {
                drawInlineControls(overlayControls, theme: theme)
            }
        }
    }

    static let positionsRowHeight: CGFloat = KeelMetrics.sidebarRowHeight // 36 pt
    /// Portfolio rows are 36 pt across all four tabs (`TEXT-SIZES.md` §4); `KeelMetrics.tableRowHeight` stays 30 for other tables.
    fileprivate static let lineHeight: CGFloat = 36
    private var baseRowHeight: CGFloat { tabKind == .positions ? Self.positionsRowHeight : Self.lineHeight }
    /// The band of a trade date: 32, with 6 above and 6 below.
    fileprivate static let dayHeight: CGFloat = 44

    /// What a tab says that has no rows: 24 from the top and 18 from the edge.
    private static func emptyTextRect(in bounds: CGRect) -> CGRect {
        CGRect(x: 18, y: 21, width: max(120, bounds.width - 36), height: 18)
    }

    /// A position whose contract and working order (or selected row's actions) do not fit side by side: 36 + 24.
    fileprivate static let twoLineHeight: CGFloat = 60

    private static func nameFont(of row: PortfolioPositionsTableRowViewModel, isDocked: Bool) -> NSFont {
        row.kind == .groupSubtotal
            ? KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
            : KeelTypography.systemFont(ofSize: isDocked ? 13 : 14, weight: row.isChildOfMultiRowGroup ? .medium : .semibold, tabularDigits: false)
    }

    private static func orderChip(of row: PortfolioPositionsTableRowViewModel) -> KeelTagModel? {
        row.workingOrderChipText.map { text in
            KeelTagModel(
                text: row.workingOrderMoreBadge.map { "\(text) \($0)" } ?? text,
                tone: row.kind == .draft ? .info : .orderChip,
                isCompact: false
            )
        }
    }

    /// Only a position row with a working order opens Orders from its chip; exercise, draft, and lone-order marks do not (`A104`, `A166`).
    private static func leadsToOrders(_ row: PortfolioPositionsTableRowViewModel) -> Bool {
        row.kind == .position && row.primaryWorkingOrderId != nil
    }

    /// What stands behind the name: that trading is halted, that the contract is adjusted, that its price is delayed.
    private static func nameTags(of row: PortfolioPositionsTableRowViewModel, owner: PortfolioTableView) -> [KeelTagModel] {
        var tags: [KeelTagModel] = []
        if row.haltedHelp != nil {
            tags.append(KeelTagModel(text: owner.localizer.string("trade.halted"), tone: .danger, isCompact: true))
        }
        if row.isAdjusted {
            tags.append(KeelTagModel(text: owner.localizer.string("options.tag.adjusted"), tone: .warning, isCompact: true))
        }
        if row.isDelayed {
            tags.append(KeelTagModel(text: owner.localizer.string("phrase.delayed"), tone: .warning, isCompact: true))
        }
        return tags
    }

    private static func hasRoomForAdjustedTag(_ row: PortfolioPositionsTableRowViewModel, room: CGFloat, owner: PortfolioTableView) -> Bool {
        guard row.isAdjusted else { return true }
        let adjustedText = owner.localizer.string("options.tag.adjusted")
        var x = ceil(KeelTypography.measureSingleLine(row.symbolTitle, font: nameFont(of: row, isDocked: owner.isDockedCompact)).width) + 6
        for tag in nameTags(of: row, owner: owner) {
            let size = KeelTagView.measuredSize(for: tag)
            if tag.text == adjustedText {
                return x + size.width <= room
            }
            x += size.width + 4
        }
        return true
    }

    private func positionHaltedTagRect(
        for row: PortfolioPositionsTableRowViewModel,
        in rowRect: CGRect,
        owner: PortfolioTableView
    ) -> CGRect? {
        guard row.haltedHelp != nil, let symTrack = owner.positionsTracks.first else { return nil }
        let tag = KeelTagModel(text: owner.localizer.string("trade.halted"), tone: .danger, isCompact: true)
        let size = KeelTagView.measuredSize(for: tag)
        let symX = symTrack.x + (enclosingScrollView?.contentView.bounds.origin.x ?? 0)
        let nameX = symX + 4
        let nameRoom = max(20, symX + symTrack.width - 4 - nameX)
        let rawSymW = ceil(KeelTypography.measureSingleLine(row.symbolTitle, font: Self.nameFont(of: row, isDocked: owner.isDockedCompact)).width)
        let symDrawW = rawSymW + 6 + size.width <= nameRoom ? nameRoom : max(24, nameRoom - size.width - 6)
        let tagX = min(nameX + min(rawSymW, symDrawW) + 6, nameX + nameRoom - size.width)
        let line = firstLine(of: rowRect)
        return CGRect(x: tagX, y: line.midY - size.height * 0.5, width: size.width, height: size.height)
    }

    /// So much narrower a label still shows all of its text.
    private static let chipGive: CGFloat = 6

    /// Name, mark and order of a row need this much of the Symbol column when they stand side by side.
    fileprivate static func needsTwoLines(_ row: PortfolioPositionsTableRowViewModel, column: CGFloat, owner: PortfolioTableView) -> Bool {
        guard let chip = orderChip(of: row) else { return false }
        var width = 4 + KeelTypography.measureSingleLine(row.symbolTitle, font: nameFont(of: row, isDocked: owner.isDockedCompact)).width + 6
        for tag in nameTags(of: row, owner: owner) { width += KeelTagView.measuredSize(for: tag).width + 4 }
        return width + KeelTagView.measuredSize(for: chip).width - chipGive > column - 4
    }

    /// The \u{00D7} of a parked change at the end of its cell.
    private static let dropWidth: CGFloat = 20

    /// The line with the name, the figures and the buttons.
    private func firstLine(of rowRect: CGRect) -> CGRect {
        CGRect(x: rowRect.minX, y: rowRect.minY, width: rowRect.width, height: min(rowRect.height, baseRowHeight))
    }

    /// The line the buttons of a row of Positions stand in: that of its figures, or the one below where they have one of their own.
    private func actionLine(of rowRect: CGRect, owner: PortfolioTableView) -> CGRect {
        guard owner.positionsActionsHaveOwnLine, rowRect.height > baseRowHeight else { return firstLine(of: rowRect) }
        return CGRect(x: rowRect.minX, y: rowRect.minY + baseRowHeight - 2, width: rowRect.width, height: Self.twoLineHeight - baseRowHeight)
    }

    /// Where the label of the working order stands, for drawing it and for clicking it.
    private func positionOrderChipRect(
        for row: PortfolioPositionsTableRowViewModel,
        in rowRect: CGRect,
        owner: PortfolioTableView
    ) -> CGRect? {
        guard let chip = Self.orderChip(of: row), let symTrack = owner.positionsTracks.first else { return nil }
        let symX = symTrack.x + (enclosingScrollView?.contentView.bounds.origin.x ?? 0)
        let size = KeelTagView.measuredSize(for: chip)
        if rowRect.height > baseRowHeight, Self.needsTwoLines(row, column: symTrack.width, owner: owner) {
            return CGRect(x: symX + 4, y: rowRect.minY + baseRowHeight - 2, width: size.width, height: size.height)
        }
        var chipX = symX + 4 + KeelTypography.measureSingleLine(row.symbolTitle, font: Self.nameFont(of: row, isDocked: owner.isDockedCompact)).width + 6
        for tag in Self.nameTags(of: row, owner: owner) { chipX += KeelTagView.measuredSize(for: tag).width + 4 }
        let width = min(size.width, max(size.width - Self.chipGive, symX + symTrack.width - 4 - chipX))
        return CGRect(x: chipX, y: firstLine(of: rowRect).midY - size.height * 0.5, width: width, height: size.height)
    }

    fileprivate func shownActionRects(ofRow index: Int, in owner: PortfolioTableView) -> (row: CGRect, buttons: [CGRect]) {
        let place = rect(ofRow: index)
        let buttons = shownControls(at: index, in: owner, includeInlineControls: false).map(\.frame)
        return (place, buttons)
    }

    /// Whether the buttons stand behind the last column, as wide as the table is now.
    fileprivate func hasRoomForActions(of row: PortfolioPositionsTableRowViewModel, in owner: PortfolioTableView) -> Bool {
        let end = owner.positionsTracks.last.map { $0.x + $0.width } ?? 0
        let edge = (enclosingScrollView?.contentView.bounds.maxX ?? bounds.maxX) - 8
        return edge - actionsWidth(of: row, in: owner) - 5 >= end
    }

    fileprivate func actionsWidth(of row: PortfolioPositionsTableRowViewModel, in owner: PortfolioTableView) -> CGFloat {
        let rects = row.kind == .position
            ? positionActionButtonRects(for: row, in: .zero, owner: owner, isMeasuring: true)
            : genericRowActionRects(actions: row.hoverActions, in: .zero)
        return (rects.last?.0.maxX ?? 0) - (rects.first?.0.minX ?? 0)
    }

    private static let actionButtonHeight: CGFloat = 22

    private func positionActionButtonRects(
        for row: PortfolioPositionsTableRowViewModel,
        in rowRect: CGRect,
        owner: PortfolioTableView,
        isMeasuring: Bool = false
    ) -> [(CGRect, PortfolioActionButtonViewModel)] {
        let visMaxX = (enclosingScrollView.map { $0.contentView.bounds.maxX } ?? rowRect.maxX) - 8
        // Row buttons of Portfolio stand 6 pt apart (`A143`).
        let isDocked = owner.isDockedCompact
        let font = Self.actionFont
        let btnH = Self.actionButtonHeight
        var cursorX = visMaxX
        var out: [(CGRect, PortfolioActionButtonViewModel)] = []
        for action in row.hoverActions.reversed() {
            let w = ceil(KeelTypography.measureSingleLine(action.title, font: font).width + (isDocked ? 8 : 10))
            cursorX -= w
            out.append((CGRect(x: cursorX, y: (rowRect.midY - btnH * 0.5).rounded(), width: w, height: btnH), action))
            cursorX -= KeelMetrics.tableRowButtonGap
        }
        // Where hardly more than the symbols is left beside the preview, the buttons would hide what the row is about.
        let visible = enclosingScrollView?.contentView.bounds ?? rowRect
        let symbols = owner.positionsTracks.first.map { $0.x + $0.width } ?? 0
        if !isMeasuring, !owner.positionsActionsHaveOwnLine, let first = out.last?.0, first.minX < visible.minX + symbols { return [] }
        return out.reversed()
    }

    private func genericRowActionRects(
        actions: [PortfolioActionButtonViewModel],
        in rowRect: CGRect
    ) -> [(CGRect, PortfolioActionButtonViewModel)] {
        let font = Self.actionFont
        let btnH = Self.actionButtonHeight
        var cursorX = min(rowRect.maxX, enclosingScrollView?.contentView.bounds.maxX ?? rowRect.maxX) - 8
        var out: [(CGRect, PortfolioActionButtonViewModel)] = []
        for action in actions.reversed() {
            let w = ceil(KeelTypography.measureSingleLine(action.title, font: font).width + 10)
            cursorX -= w
            out.append((CGRect(x: cursorX, y: (rowRect.midY - btnH * 0.5).rounded(), width: w, height: btnH), action))
            cursorX -= KeelMetrics.tableRowButtonGap
        }
        return out.reversed()
    }

    /// Where the buttons of a row end. Beside the docked panel that is the part that can be seen, also in a table that is wider than its
    /// room; elsewhere the end of the row, so that they never lie over the state.
    private func end(of rowRect: CGRect) -> CGFloat {
        guard owner?.isDockedCompact == true, let seen = enclosingScrollView?.contentView.bounds else { return rowRect.maxX }
        return min(rowRect.maxX, seen.maxX)
    }

    /// The one button behind a row of what is done: `Clear` for a rejected order, `Replay This Moment` for the others.
    private func doneActionRect(isRejected: Bool, in rowRect: CGRect) -> CGRect {
        let btnH = Self.actionButtonHeight
        // On Orders the time of a fill stands there: a symbol leaves it free, as beside the buttons of a working order.
        if tabKind == .orders, !isRejected {
            return CGRect(x: end(of: rowRect) - 8 - btnH, y: (rowRect.midY - btnH * 0.5).rounded(), width: btnH, height: btnH)
        }
        let title = owner?.localizer.string(isRejected ? "portfolio.action.clear" : "portfolio.action.replayThisMoment") ?? ""
        let width = ceil(KeelTypography.measureSingleLine(title, font: Self.actionFont).width + 10)
        return CGRect(x: end(of: rowRect) - 8 - width, y: (rowRect.midY - btnH * 0.5).rounded(), width: width, height: btnH)
    }

    private static let actionFont = KeelTypography.systemFont(ofSize: KeelControlSize.mini.fontSize, weight: .regular, tabularDigits: false)

    func modifyButtonRect(forOrderId orderId: String) -> CGRect? {
        guard let owner else { return nil }
        switch tabKind {
        case .positions:
            let rows = owner.portfolioViewModel.positionsTab.rows
            guard let rowIdx = rows.firstIndex(where: {
                $0.orderId == orderId && ($0.kind == .loneWorkingOrder || $0.kind == .orderSentenceSubrow)
            }) else { return nil }
            let buttonLine = actionLine(of: rect(ofRow: rowIdx), owner: owner)
            return genericRowActionRects(actions: rows[rowIdx].hoverActions, in: buttonLine)
                .first(where: { $0.1.id.hasPrefix("pf-wm-") })?.0
        case .orders:
            guard let rowIdx = owner.ordersFlatEntries.firstIndex(where: {
                if case .working(let r) = $0 { return r.orderId == orderId }
                return false
            }), case .working(let order) = owner.ordersFlatEntries[rowIdx] else { return nil }
            return workingOrderActionRects(in: rect(ofRow: rowIdx), actions: order.actions).mod
        case .filled, .cancelled:
            return nil
        }
    }

    private func workingOrderActionRects(
        in rowRect: CGRect,
        actions: [PortfolioActionButtonViewModel]
    ) -> (mod: CGRect, cancel: CGRect, chart: CGRect) {
        let font = Self.actionFont
        let btnH = Self.actionButtonHeight
        let btnY = (rowRect.midY - btnH * 0.5).rounded()
        let chartRect = CGRect(x: end(of: rowRect) - 8 - btnH, y: btnY, width: btnH, height: btnH)
        let canTitle = actions.count >= 2 ? actions[1].title : (owner?.localizer.string("portfolio.action.cancel") ?? "")
        let modTitle = actions.first?.title ?? (owner?.localizer.string("portfolio.action.modify") ?? "")
        let canW = ceil(KeelTypography.measureSingleLine(canTitle, font: font).width + 10)
        let modW = ceil(KeelTypography.measureSingleLine(modTitle, font: font).width + 10)
        let canRect = CGRect(x: chartRect.minX - KeelMetrics.tableRowButtonGap - canW, y: btnY, width: canW, height: btnH)
        let modRect = CGRect(x: canRect.minX - KeelMetrics.tableRowButtonGap - modW, y: btnY, width: modW, height: btnH)
        return (modRect, canRect, chartRect)
    }

    /// The words of an order, a state or a reason in one line, or in two 11 pt lines before anything is cut.
    private func drawWhole(_ text: String, in rect: CGRect, font: NSFont, color: NSColor) {
        let small = font.withSize(11)
        guard !KeelTypography.fits(text, font: font, width: rect.width), rect.height >= 28 else {
            KeelTypography.drawSingleLine(text, in: rect, font: font, color: color, alignment: .left)
            return
        }
        let lines = KeelTypography.inTwoLines(text, font: small, width: rect.width)
        let height: CGFloat = 14
        var y = rect.midY - height * CGFloat(lines.count) * 0.5
        for line in lines {
            KeelTypography.drawSingleLine(line, in: CGRect(x: rect.minX, y: y, width: rect.width, height: height), font: small, color: color, alignment: .left)
            y += height
        }
    }

    /// Where the last text of a row ends: at the edge of the page, not of a table that is wider than the page. Else it is cut in the middle
    /// of a letter instead of ending with three dots (A111).
    private func endOfText(in rowRect: CGRect) -> CGFloat {
        min(rowRect.maxX, enclosingScrollView?.contentView.bounds.maxX ?? rowRect.maxX) - 8
    }

    /// The columns under the buttons of an order give way as a whole: no half figure looks out between the buttons (A111).
    private func clearGround(behind rects: [CGRect], tracks: [PortfolioTableView.ResolvedTrack], in row: CGRect, theme: KeelTheme, fill: NSColor) {
        guard let first = rects.map(\.minX).min(), let track = tracks.last(where: { $0.x <= first - 5 }), !track.isPinnedFirst,
              track.id != "state" else { return }
        let ground = CGRect(x: track.x, y: row.minY, width: max(0, endOfText(in: row) + 8 - track.x), height: row.height)
        for color in [theme.background, fill] {
            color.setFill()
            ground.fill()
        }
    }

    /// Where the state of a working order stands: nothing is beside it but the buttons of the row under the pointer or selected.
    private func stateRect(of row: PortfolioWorkingOrderRowViewModel, track: PortfolioTableView.ResolvedTrack, in rowRect: CGRect, hasButtons: Bool) -> CGRect {
        let end = hasButtons ? workingOrderActionRects(in: rowRect, actions: row.actions).mod.minX - 4 : endOfText(in: rowRect)
        return CGRect(x: track.x + 4, y: rowRect.minY, width: max(24, end - track.x - 4), height: rowRect.height)
    }

    /// The words of a parked change, which open its review, and the \u{00D7} right behind them, which drops it. The \u{00D7} is always there.
    private func pendingChangeRects(_ words: String, in rect: CGRect) -> (words: CGRect, drop: CGRect) {
        let font = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: true)
        let dropWidth: CGFloat = 20
        let width = min(KeelTypography.measureSingleLine(words, font: font).width + 2, max(24, rect.width - dropWidth))
        let drop = CGRect(x: rect.minX + width, y: rect.minY, width: dropWidth, height: rect.height)
        return (CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height), drop)
    }

    private static func fitsInTwoLines(_ text: String, font: NSFont, width: CGFloat) -> Bool {
        guard width > 0 else { return false }
        if KeelTypography.fits(text, font: font, width: width) { return true }
        let lines = KeelTypography.inTwoLines(text, font: font, width: width)
        return lines.count <= 2 && lines.allSatisfy { KeelTypography.fits($0, font: font, width: width) }
    }

    private func drawOrdersRow(index: Int, in rowRect: CGRect, owner: PortfolioTableView) {
        guard owner.ordersFlatEntries.indices.contains(index) else { return }
        let theme = owner.theme
        let tracks = Dictionary(uniqueKeysWithValues: owner.ordersTracks.map { ($0.id, $0) })
        let rowId = rowIdentity(at: index, in: owner)
        let isHovered = (rowId != nil && owner.hoveredRowIdentity == rowId)

        // `b` is bold; only the symbols of Positions are semibold.
        let boldFont = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: true)
        let bodyFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let numFont = KeelTypography.figures(ofSize: 13)
        let calloutFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)

        switch owner.ordersFlatEntries[index] {
        case .emptyWorking(let emptyText):
            KeelTypography.drawSingleLine(
                emptyText,
                in: CGRect(x: 18, y: rowRect.minY, width: max(120, bounds.width - 36), height: rowRect.height),
                font: KeelTypography.font(.body, tabularDigits: false),
                color: theme.muted,
                alignment: .left
            )

        case .doneCaption(let cap):
            KeelTypography.drawSingleLine(
                cap,
                in: CGRect(x: 18, y: rowRect.minY + ((rowRect.height - 14) * 0.5).rounded() + 2, width: max(120, bounds.width - 36), height: 14),
                font: KeelTypography.font(.subheadline, tabularDigits: false),
                color: theme.muted,
                alignment: .left
            )

        case .working(let r):
            let isFocusedSel = r.isSelected && !theme.isWindowInactive
            let pill = rowRect.insetBy(dx: 4, dy: 0)
            if r.isSelected {
                KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused)
            } else if isHovered {
                KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.hoverOverlay)
            }

            let fg = isFocusedSel ? theme.onTint : theme.text
            let mutedFg = isFocusedSel ? theme.onTint : theme.muted

            if let t = tracks["ord"] {
                let cRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height)
                let tag = KeelTagModel(text: owner.localizer.string("portfolio.outsideKeelTag"), tone: .neutral, isCompact: true)
                let ts = r.isPlacedInAnotherApp ? KeelTagView.measuredSize(for: tag) : .zero
                if r.isPlacedInAnotherApp, !owner.isDockedCompact || KeelTypography.fits(r.titleText, font: boldFont, width: cRect.width - ts.width - 6) {
                    let titleW = max(24, cRect.width - ts.width - 6)
                    drawWhole(r.titleText, in: CGRect(x: cRect.minX, y: cRect.minY, width: titleW, height: cRect.height), font: boldFont, color: fg)
                    KeelTagView.draw(model: tag, in: CGRect(x: cRect.maxX - ts.width, y: rowRect.midY - ts.height * 0.5, width: ts.width, height: ts.height), theme: theme, isOnFocusedSelectedRow: isFocusedSel)
                } else {
                    drawWhole(r.titleText, in: cRect, font: boldFont, color: fg)
                }
            }
            if let t = tracks["sym"] {
                let cRect = CGRect(x: t.x + 4, y: rowRect.minY, width: max(0, t.width - 8), height: rowRect.height)
                if r.haltedHelp != nil {
                    let tag = KeelTagModel(text: owner.localizer.string("trade.halted"), tone: .danger, isCompact: true)
                    let ts = KeelTagView.measuredSize(for: tag)
                    let symW = ceil(KeelTypography.measureSingleLine(r.instrumentDisplayLabel, font: bodyFont).width)
                    let drawSymW = min(symW, max(18, cRect.width - ts.width - 6))
                    KeelTypography.drawSingleLine(
                        r.instrumentDisplayLabel,
                        in: CGRect(x: cRect.minX, y: cRect.minY, width: drawSymW, height: cRect.height),
                        font: bodyFont,
                        color: fg,
                        alignment: .left
                    )
                    let tagX = min(cRect.minX + drawSymW + 6, cRect.maxX - ts.width)
                    KeelTagView.draw(
                        model: tag,
                        in: CGRect(x: tagX, y: rowRect.midY - ts.height * 0.5, width: ts.width, height: ts.height),
                        theme: theme,
                        isOnFocusedSelectedRow: isFocusedSel
                    )
                } else {
                    KeelTypography.drawSingleLine(r.instrumentDisplayLabel, in: cRect, font: bodyFont, color: fg, alignment: .left)
                }
            }
            if let t = tracks["qty"] {
                let qRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: r.isPartiallyFilled ? (rowRect.height - 8) : rowRect.height)
                KeelTypography.drawSingleLine(r.quantityText, in: qRect, font: numFont, color: fg, alignment: .right)
                if r.isPartiallyFilled {
                    let barW = min(60, max(24, t.width - 8))
                    let barRect = CGRect(x: t.x + t.width - 4 - barW, y: rowRect.maxY - 7, width: barW, height: 3)
                    KeelDrawing.fillRoundedRect(barRect, radius: 1.5, color: theme.sunk)
                    let fillW = barRect.width * CGFloat(min(100, max(0, r.fillProgressPercent)) / 100.0)
                    KeelDrawing.fillRoundedRect(CGRect(x: barRect.minX, y: barRect.minY, width: fillW, height: 3), radius: 1.5, color: isFocusedSel ? theme.onTint : theme.accent)
                }
            }
            // In the narrowest window the buttons reach over the price: it is not left there in half, the words of the order say it.
            let buttons = r.isSelected || isHovered ? workingOrderActionRects(in: rowRect, actions: r.actions).mod.minX : .infinity
            if let t = tracks["px"], t.x + t.width - 4 <= buttons || !r.titleText.contains(r.priceCellText) {
                KeelTypography.drawSingleLine(r.priceCellText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8 - PortfolioTableView.pointInset(r.priceCellText, in: t, font: numFont), height: rowRect.height), font: numFont, color: fg, alignment: .right)
            }
            if let t = tracks["dist"] {
                KeelTypography.drawSingleLine(r.distanceText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: calloutFont, color: mutedFg, alignment: .left)
            }
            if let t = tracks["tif"] {
                KeelTypography.drawSingleLine(r.tifText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: bodyFont, color: fg, alignment: .left)
            }
            if let t = tracks["hrs"], let hrs = r.hoursBadgeText, !hrs.isEmpty {
                let tag = KeelTagModel(text: hrs, tone: .info)
                let ts = KeelTagView.measuredSize(for: tag)
                KeelTagView.draw(
                    model: tag,
                    in: CGRect(x: t.x + 4, y: rowRect.midY - ts.height * 0.5, width: min(ts.width, t.width - 6), height: ts.height),
                    theme: theme,
                    isOnFocusedSelectedRow: isFocusedSel
                )
            }
            if let t = tracks["state"] {
                let sRect = stateRect(of: r, track: t, in: rowRect, hasButtons: r.isSelected || isHovered)
                if let pend = r.pendingModification {
                    let pendColor = isFocusedSel ? theme.onTint : theme.accentInk
                    let parts = pendingChangeRects(pend.summaryChipText, in: sRect)
                    if let rowId {
                        if activeVisualPressedControl == RowControlIdentity(row: rowId, controlId: "pending-review:\(r.orderId)") {
                            KeelDrawing.fillRoundedRect(parts.words.insetBy(dx: -2, dy: 4), radius: 5, color: theme.pressOverlay)
                        }
                        if activeVisualPressedControl == RowControlIdentity(row: rowId, controlId: "pending-drop:\(r.orderId)") {
                            KeelDrawing.fillRoundedRect(parts.drop.insetBy(dx: 1, dy: 4), radius: 5, color: theme.pressOverlay)
                        }
                    }
                    drawWhole(pend.summaryChipText, in: parts.words, font: boldFont, color: pendColor)
                    KeelTypography.drawSingleLine("\u{00D7}", in: parts.drop, font: boldFont, color: pendColor, alignment: .center)
                } else {
                    let stColor = isFocusedSel ? theme.onTint : (r.isStatusWarning ? theme.warning : theme.text)
                    // In a very narrow window the buttons take the room of the state while they are there; the preview says it too.
                    let hasButtons = r.isSelected || isHovered
                    let fitsState = !hasButtons || Self.fitsInTwoLines(r.statusDetailText, font: bodyFont.withSize(11), width: sRect.width)
                    if sRect.width >= 48, fitsState { drawWhole(r.statusDetailText, in: sRect, font: bodyFont, color: stColor) }
                }
            }

            let overlayControls = shownControls(at: index, in: owner, includeInlineControls: false)
            if !overlayControls.isEmpty {
                clearGround(
                    behind: overlayControls.map(\.frame), tracks: owner.ordersTracks, in: rowRect, theme: theme,
                    fill: r.isSelected ? (theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused) : theme.hoverOverlay
                )
                if !rowActionsOverlay.isOverlayEnabled {
                    drawInlineControls(overlayControls, theme: theme)
                }
            }

        case .done(let d):
            let isFocusedSel = d.isSelected && !theme.isWindowInactive
            let pill = rowRect.insetBy(dx: 4, dy: 0)
            if d.isSelected {
                KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused)
            } else if isHovered {
                KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.hoverOverlay)
            }
            let fg = isFocusedSel ? theme.onTint : theme.muted
            if let t = tracks["ord"] {
                drawWhole(d.titleText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: boldFont, color: fg)
            }
            if let t = tracks["sym"] {
                KeelTypography.drawSingleLine(d.instrumentLabel, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: bodyFont, color: fg, alignment: .left)
            }
            if let t = tracks["qty"] {
                KeelTypography.drawSingleLine(d.quantityText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: numFont, color: fg, alignment: .right)
            }
            if let t = tracks["px"] {
                KeelTypography.drawSingleLine(d.priceText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8 - PortfolioTableView.pointInset(d.priceText, in: t, font: numFont), height: rowRect.height), font: numFont, color: fg, alignment: .right)
            }
            if let t = tracks["state"] {
                let stColor = isFocusedSel ? theme.onTint : (d.isRejected ? theme.danger : theme.muted)
                // Up to the time, or to the end of the row where no time stands; the button of the row comes before that.
                let hasButton = d.isSelected || isHovered
                let button = hasButton && (d.isRejected || d.happenedAt != nil) ? doneActionRect(isRejected: d.isRejected, in: rowRect).minX - 4 : endOfText(in: rowRect)
                let end = min(button, tracks["time"]?.x ?? button)
                drawWhole(d.stateDetail, in: CGRect(x: t.x + 4, y: rowRect.minY, width: max(24, end - t.x - 5), height: rowRect.height), font: bodyFont, color: stColor)
            }
            if let t = tracks["time"], let tm = d.timeLabel {
                let tRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height)
                if let rowId, !d.isRejected, d.happenedAt != nil,
                   activeVisualPressedControl == RowControlIdentity(row: rowId, controlId: "time:\(d.entityId)") {
                    KeelDrawing.fillRoundedRect(CGRect(x: t.x + 1, y: rowRect.minY + 4, width: max(0, t.width - 2), height: rowRect.height - 8), radius: 5, color: theme.pressOverlay)
                }
                KeelTypography.drawSingleLine(tm, in: tRect, font: numFont, color: isFocusedSel ? theme.onTint : (d.isRejected ? theme.muted : theme.accentInk), alignment: .left)
            }
            if !rowActionsOverlay.isOverlayEnabled {
                let overlayControls = shownControls(at: index, in: owner, includeInlineControls: false)
                drawInlineControls(overlayControls, theme: theme)
            }
        }
    }

    private func drawFilledRow(index: Int, in rowRect: CGRect, owner: PortfolioTableView) {
        let theme = owner.theme
        if owner.filledFlatEntries.isEmpty {
            if index == 0 {
                KeelTypography.drawSingleLine(
                    owner.emptyFilledText,
                    in: Self.emptyTextRect(in: bounds),
                    font: KeelTypography.font(.body, tabularDigits: false),
                    color: theme.muted,
                    alignment: .left
                )
            }
            return
        }
        guard owner.filledFlatEntries.indices.contains(index) else { return }

        switch owner.filledFlatEntries[index] {
        case .dayHeader(let sec):
            let banner = CGRect(x: 10, y: rowRect.minY + 6, width: max(80, bounds.width - 20), height: 32)
            KeelDrawing.fillRoundedRect(banner, radius: 7, color: theme.sunk)

            let availW = max(60, banner.width - 16)
            var fontSize: CGFloat = 12
            var dayBoldFont = KeelTypography.systemFont(ofSize: fontSize, weight: .bold, tabularDigits: false)
            var daySubFont = KeelTypography.systemFont(ofSize: fontSize, weight: .regular, tabularDigits: true)
            func measureParts() -> (CGFloat, CGFloat, CGFloat, CGFloat) {
                (
                    KeelTypography.measureSingleLine(sec.dayLabel, font: dayBoldFont).width,
                    KeelTypography.measureSingleLine(sec.fillCountLabel, font: daySubFont).width,
                    KeelTypography.measureSingleLine(sec.commissionSubtotalText, font: daySubFont).width,
                    KeelTypography.measureSingleLine(sec.realizedSubtotalText, font: daySubFont).width
                )
            }
            var (dayW, cntW, comW, rlW) = measureParts()
            var itemGap: CGFloat = 14
            if dayW + cntW + comW + rlW + itemGap * 3 > availW {
                itemGap = max(6, floor((availW - (dayW + cntW + comW + rlW)) / 3))
                while dayW + cntW + comW + rlW + itemGap * 3 > availW, fontSize > 11 {
                    fontSize -= 0.5
                    dayBoldFont = KeelTypography.systemFont(ofSize: fontSize, weight: .bold, tabularDigits: false)
                    daySubFont = KeelTypography.systemFont(ofSize: fontSize, weight: .regular, tabularDigits: true)
                    (dayW, cntW, comW, rlW) = measureParts()
                    itemGap = 6
                }
            }

            var cx = banner.minX + 8
            KeelTypography.drawSingleLine(sec.dayLabel, in: CGRect(x: cx, y: banner.minY, width: dayW + 4, height: banner.height), font: dayBoldFont, color: theme.text, alignment: .left)
            cx += dayW + itemGap

            KeelTypography.drawSingleLine(sec.fillCountLabel, in: CGRect(x: cx, y: banner.minY, width: cntW + 4, height: banner.height), font: daySubFont, color: theme.muted, alignment: .left)
            cx += cntW + itemGap

            KeelTypography.drawSingleLine(sec.commissionSubtotalText, in: CGRect(x: cx, y: banner.minY, width: comW + 4, height: banner.height), font: daySubFont, color: theme.muted, alignment: .left)
            cx += comW + itemGap

            let rlColor: NSColor = (sec.realizedTone == .negative) ? theme.fall : theme.rise
            let rlDrawW = min(rlW + 4, max(0, banner.maxX - 4 - cx))
            KeelTypography.drawSingleLine(sec.realizedSubtotalText, in: CGRect(x: cx, y: banner.minY, width: rlDrawW, height: banner.height), font: daySubFont, color: rlColor, alignment: .left)

            // In a narrow window the sums have the room: the tag says of every day the same, and its help still does.
            let pillModel = Self.provenanceTag(of: sec)
            let ps = KeelTagView.measuredSize(for: pillModel)
            let place = CGRect(x: banner.maxX - 8 - ps.width, y: banner.midY - ps.height * 0.5, width: ps.width, height: ps.height)
            if place.minX >= cx + rlW + 14 { KeelTagView.draw(model: pillModel, in: place, theme: theme) }

        case .fill(let r):
            let tracks = Dictionary(uniqueKeysWithValues: owner.filledTracks.map { ($0.id, $0) })
            let rowId = rowIdentity(at: index, in: owner)
            let isHovered = (rowId != nil && owner.hoveredRowIdentity == rowId)
            let isFocusedSel = r.isSelected && !theme.isWindowInactive
            let pill = rowRect.insetBy(dx: 4, dy: 0)
            if r.isSelected {
                KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused)
            } else if isHovered {
                KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.hoverOverlay)
            }

            let boldFont = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: false)
            let bodyFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
            let numFont = KeelTypography.figures(ofSize: 13)
            let calloutFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
            let fg = isFocusedSel ? theme.onTint : theme.text

            if let t = tracks["time"] {
                if let rowId, activeVisualPressedControl == RowControlIdentity(row: rowId, controlId: "time:\(r.executionId)") {
                    KeelDrawing.fillRoundedRect(CGRect(x: t.x + 1, y: rowRect.minY + 4, width: max(0, t.width - 2), height: rowRect.height - 8), radius: 5, color: theme.pressOverlay)
                }
                KeelTypography.drawSingleLine(
                    r.timeLabel,
                    in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height),
                    font: numFont,
                    color: isFocusedSel ? theme.onTint : theme.accentInk,
                    alignment: .left
                )
            }
            if let t = tracks["sym"] {
                KeelTypography.drawSingleLine(
                    r.instrumentLabel,
                    in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height),
                    font: boldFont,
                    color: fg,
                    alignment: .left
                )
            }
            if let t = tracks["side"] {
                let sideColor = isFocusedSel ? theme.onTint : (r.sideTone == .positive ? theme.rise : theme.fall)
                KeelTypography.drawSingleLine(
                    r.sideWord,
                    in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 6, height: rowRect.height),
                    font: bodyFont,
                    color: sideColor,
                    alignment: .left
                )
            }
            if let t = tracks["qty"] {
                KeelTypography.drawSingleLine(r.quantityText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: numFont, color: fg, alignment: .right)
            }
            if let t = tracks["px"] {
                KeelTypography.drawSingleLine(r.priceText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8 - PortfolioTableView.pointInset(r.priceText, in: t, font: numFont), height: rowRect.height), font: numFont, color: fg, alignment: .right)
            }
            if let t = tracks["venue"] {
                var vx = t.x + 4
                if let mk = r.specialMarkText, !mk.isEmpty {
                    let tag = KeelTagModel(text: mk, tone: .warning, isCompact: true)
                    let ts = KeelTagView.measuredSize(for: tag)
                    KeelTagView.draw(model: tag, in: CGRect(x: vx, y: rowRect.midY - ts.height * 0.5, width: ts.width, height: ts.height), theme: theme, isOnFocusedSelectedRow: isFocusedSel)
                    vx += ts.width + 6
                }
                KeelTypography.drawSingleLine(
                    r.sessionAndVenueText,
                    in: CGRect(x: vx, y: rowRect.minY, width: max(0, t.x + t.width - 6 - vx), height: rowRect.height),
                    font: bodyFont,
                    color: isFocusedSel ? theme.onTint : theme.muted,
                    alignment: .left
                )
            }
            if let t = tracks["comm"] {
                let cFont = r.isWaitingForCommission ? calloutFont : numFont
                let cColor = isFocusedSel ? theme.onTint : (r.isWaitingForCommission ? theme.muted : theme.text)
                KeelTypography.drawSingleLine(r.commissionText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: cFont, color: cColor, alignment: .right)
            }
            if let t = tracks["real"], !r.realizedPnLText.isEmpty {
                let rlColor = isFocusedSel ? theme.onTint : (r.realizedTone == .negative ? theme.fall : theme.rise)
                KeelTypography.drawSingleLine(r.realizedPnLText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: numFont, color: rlColor, alignment: .right)
            }

            if !rowActionsOverlay.isOverlayEnabled {
                let overlayControls = shownControls(at: index, in: owner, includeInlineControls: false)
                drawInlineControls(overlayControls, theme: theme)
            }
        }
    }

    private func drawCancelledRow(index: Int, in rowRect: CGRect, owner: PortfolioTableView) {
        let canTab = owner.portfolioViewModel.cancelledTab
        let theme = owner.theme
        if canTab.rows.isEmpty {
            if index == 0 {
                KeelTypography.drawSingleLine(
                    owner.emptyCancelledText,
                    in: Self.emptyTextRect(in: bounds),
                    font: KeelTypography.font(.body, tabularDigits: false),
                    color: theme.muted,
                    alignment: .left
                )
            }
            return
        }
        guard canTab.rows.indices.contains(index) else { return }
        let r = canTab.rows[index]
        let tracks = Dictionary(uniqueKeysWithValues: owner.cancelledTracks.map { ($0.id, $0) })
        let rowId = rowIdentity(at: index, in: owner)
        let isHovered = (rowId != nil && owner.hoveredRowIdentity == rowId)
        let isFocusedSel = r.isSelected && !theme.isWindowInactive

        let pill = rowRect.insetBy(dx: 4, dy: 0)
        if r.isSelected {
            KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused)
        } else if isHovered {
            KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.hoverOverlay)
        }

        let boldFont = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: false)
        let bodyFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let numFont = KeelTypography.figures(ofSize: 13)
        let fg = isFocusedSel ? theme.onTint : theme.text

        if let t = tracks["time"] {
            if let rowId, r.happenedAt != nil, activeVisualPressedControl == RowControlIdentity(row: rowId, controlId: "time:\(r.orderId)") {
                KeelDrawing.fillRoundedRect(CGRect(x: t.x + 1, y: rowRect.minY + 4, width: max(0, t.width - 2), height: rowRect.height - 8), radius: 5, color: theme.pressOverlay)
            }
            KeelTypography.drawSingleLine(
                r.timeLabel,
                in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height),
                font: numFont,
                color: isFocusedSel ? theme.onTint : theme.accentInk,
                alignment: .left
            )
        }
        if let t = tracks["sym"] {
            KeelTypography.drawSingleLine(r.instrumentLabel, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: boldFont, color: fg, alignment: .left)
        }
        if let t = tracks["ord"] {
            drawWhole(r.orderSummaryText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: bodyFont, color: fg)
        }
        if let t = tracks["qty"] {
            KeelTypography.drawSingleLine(r.quantityText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: numFont, color: fg, alignment: .right)
        }
        if let t = tracks["tif"] {
            KeelTypography.drawSingleLine(r.tifText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: bodyFont, color: fg, alignment: .left)
        }
        if let t = tracks["reason"] {
            let end = (r.isSelected || isHovered) && r.happenedAt != nil ? doneActionRect(isRejected: false, in: rowRect).minX - 4 : rowRect.maxX - 8
            drawWhole(
                r.reasonText,
                in: CGRect(x: t.x + 4, y: rowRect.minY, width: max(24, end - t.x - 5), height: rowRect.height),
                font: bodyFont,
                color: isFocusedSel ? theme.onTint : theme.muted
            )
        }

        if !rowActionsOverlay.isOverlayEnabled {
            let overlayControls = shownControls(at: index, in: owner, includeInlineControls: false)
            drawInlineControls(overlayControls, theme: theme)
        }
    }

    func clearRowActionsOverlay() {
        let theme = owner?.theme ?? .default
        rowActionsOverlay.sync(specs: [], theme: theme)
        orderChipsOverlay.sync(specs: [], theme: theme)
    }

    /// Updates the row-action and order-chip glass overlays from `shownControls` without touching unchanged bodies.
    func syncRowActionsOverlay() {
        guard let owner else {
            rowActionsOverlay.sync(specs: [], theme: .default)
            orderChipsOverlay.sync(specs: [], theme: .default)
            return
        }
        guard owner.portfolioViewModel.activeTab == tabKind else {
            rowActionsOverlay.sync(specs: [], theme: owner.theme)
            orderChipsOverlay.sync(specs: [], theme: owner.theme)
            return
        }
        let theme = owner.theme
        var candidateRows: [Int] = []
        func appendCandidate(_ row: Int) {
            if row >= 0, row < numberOfRows, !candidateRows.contains(row) {
                candidateRows.append(row)
            }
        }
        for idx in selectedRowIndicesInViewModel() { appendCandidate(idx) }
        if let hovered = owner.hoveredRowIdentity, let hoveredIdx = rowIndex(for: hovered, in: owner) {
            appendCandidate(hoveredIdx)
        }
        if let press = activePress, !press.isInvalidated, let pressIdx = rowIndex(for: press.rowIdentity, in: owner) {
            appendCandidate(pressIdx)
        }

        let visualPressed = activeVisualPressedControl
        var buttonSpecs: [PortfolioRowActionsOverlayView.ButtonSpec] = []
        buttonSpecs.reserveCapacity(8)
        var chipSpecs: [PortfolioOrderChipsOverlayView.ChipSpec] = []

        if tabKind == .positions {
            let rows = owner.portfolioViewModel.positionsTab.rows
            let count = min(rows.count, numberOfRows)
            let candidateSet = Set(candidateRows)
            for rowIndex in 0..<count {
                let isCandidate = candidateSet.contains(rowIndex)
                let mayHaveChip = Self.leadsToOrders(rows[rowIndex])
                guard isCandidate || mayHaveChip else { continue }
                for control in shownControls(at: rowIndex, in: owner, includeInlineControls: mayHaveChip) {
                    let isPressed = control.isEnabled && visualPressed == control.identity
                    let isHovered = control.isEnabled && (
                        activePress == nil
                            ? controlUnderPointer == control.identity
                            : isPressed
                    )
                    switch control.style {
                    case .overlayButton(let title, let symbolName, let isDestructive, let isOnSelectedRow):
                        guard isCandidate else { continue }
                        buttonSpecs.append(.init(
                            id: control.overlayKey,
                            frame: control.frame,
                            title: title,
                            symbolName: symbolName,
                            isEnabled: control.isEnabled,
                            isDestructive: isDestructive,
                            isOnSelectedRow: isOnSelectedRow,
                            isHovered: isHovered,
                            isPressed: isPressed
                        ))
                    case .orderChip(let text, let isOnSelectedRow):
                        chipSpecs.append(.init(
                            id: "\(control.rowIdentity.key)::order-chip",
                            rowIdentity: control.rowIdentity,
                            controlId: control.id,
                            action: control.action,
                            frame: control.frame,
                            text: text,
                            tooltip: control.tooltip,
                            isOnSelectedRow: isOnSelectedRow,
                            isHovered: isHovered,
                            isPressed: isPressed
                        ))
                    case .inlineControl:
                        break
                    }
                }
            }
        } else {
            for rowIndex in candidateRows {
                for control in shownControls(at: rowIndex, in: owner, includeInlineControls: false) {
                    guard case .overlayButton(let title, let symbolName, let isDestructive, let isOnSelectedRow) = control.style else {
                        continue
                    }
                    let isPressed = control.isEnabled && visualPressed == control.identity
                    let isHovered = control.isEnabled && (
                        activePress == nil
                            ? controlUnderPointer == control.identity
                            : isPressed
                    )
                    buttonSpecs.append(.init(
                        id: control.overlayKey,
                        frame: control.frame,
                        title: title,
                        symbolName: symbolName,
                        isEnabled: control.isEnabled,
                        isDestructive: isDestructive,
                        isOnSelectedRow: isOnSelectedRow,
                        isHovered: isHovered,
                        isPressed: isPressed
                    ))
                }
            }
        }

        orderChipsOverlay.sync(specs: chipSpecs, theme: theme)
        rowActionsOverlay.sync(specs: buttonSpecs, theme: theme)
    }

    private func drawInlineControls(_ controls: [RowControl], theme: KeelTheme) {
        let visualPressed = activeVisualPressedControl
        for control in controls {
            guard case .overlayButton(let title, let symbolName, let isDestructive, let isOnSelectedRow) = control.style else {
                continue
            }
            let isPressed = control.isEnabled && visualPressed == control.identity
            let isPointedAt = control.isEnabled && (activePress == nil ? controlUnderPointer == control.identity : isPressed)
            if let symbolName {
                drawInlineIconButton(
                    symbolName: symbolName,
                    in: control.frame,
                    isOnSelectedRow: isOnSelectedRow,
                    isPointedAt: isPointedAt,
                    isPressed: isPressed,
                    theme: theme
                )
            } else if let title {
                drawInlineActionButton(
                    title: title,
                    in: control.frame,
                    isEnabled: control.isEnabled,
                    isDestructive: isDestructive,
                    isOnSelectedRow: isOnSelectedRow,
                    isPointedAt: isPointedAt,
                    isPressed: isPressed,
                    theme: theme
                )
            }
        }
    }

    private func drawInlineActionButton(
        title: String,
        in rect: CGRect,
        isEnabled: Bool,
        isDestructive: Bool,
        isOnSelectedRow: Bool,
        isPointedAt: Bool,
        isPressed: Bool,
        theme: KeelTheme
    ) {
        KeelDrawing.drawRowButton(
            title, in: rect, isOnChosenRow: isOnSelectedRow, isPointedAt: isPointedAt, isPressed: isPressed,
            isDestructive: isDestructive, isEnabled: isEnabled, theme: theme
        )
    }

    private func drawInlineIconButton(
        symbolName: String,
        in rect: CGRect,
        isOnSelectedRow: Bool,
        isPointedAt: Bool,
        isPressed: Bool,
        theme: KeelTheme
    ) {
        KeelDrawing.drawRowButton("", in: rect, isOnChosenRow: isOnSelectedRow, isPointedAt: isPointedAt, isPressed: isPressed, theme: theme)
        KeelDrawing.drawSymbol(named: symbolName, in: rect.insetBy(dx: 3, dy: 3), pointSize: 11.5, color: theme.text)
    }
}

// MARK: - Inline Cell Pencil-Edit Text Field (`Qty`, `Entry`, `Stop`, `Target`)

/// Reusable single Liquid Glass wrapper for inline table-cell editing (`KeelFieldGlassView` + borderless `EmbeddedCellPencilTextField`).
@MainActor
private final class InlineCellPencilEditorView: KeelFlippedView, KeelThemeable {
    let fieldGlass: KeelFieldGlassView
    let field = EmbeddedCellPencilTextField()

    var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            fieldGlass.theme = theme
        }
    }

    override var mouseDownCanMoveWindow: Bool { false }

    init(theme: KeelTheme = .default) {
        self.theme = theme
        self.fieldGlass = KeelFieldGlassView(cornerRadius: nil, isInteractive: false, isEnabled: true, theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        addSubview(fieldGlass)
        field.onFocusChanged = { [weak self] focused in
            self?.fieldGlass.isFocused = focused
        }
        addSubview(field)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { fieldGlass.isFocused = false }
    }

    override func accessibilityChildren() -> [Any]? {
        NSAccessibility.unignoredChildren(from: [field])
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let hit = super.hitTest(point) else { return nil }
        let local = convert(point, from: superview)
        let isBackgroundHit = hit === self || hit.isDescendant(of: fieldGlass)
        return isBackgroundHit && bounds.contains(local) ? field : hit
    }

    override func layout() {
        super.layout()
        let glassFrame = (!bounds.isNull && bounds.width > 0 && bounds.height > 0) ? bounds : .zero
        if fieldGlass.frame != glassFrame { fieldGlass.frame = glassFrame }
        let inset = KeelFieldGlassView.textFieldFrameInset(forHeight: bounds.height)
        let textH = ceil((field.font?.pointSize ?? 12) + 4)
        let nextFieldFrame = CGRect(
            x: inset,
            y: ((bounds.height - textH) * 0.5).rounded(),
            width: max(0, bounds.width - inset * 2),
            height: textH
        )
        if field.frame != nextFieldFrame { field.frame = nextFieldFrame }
    }
}

@MainActor
private final class EmbeddedCellPencilTextField: NSTextField, NSTextFieldDelegate {
    var onTextChanged: ((String) -> Void)?
    var onCommit: ((_ openOrderWindowAfterCommit: Bool) -> Void)?
    var onCancel: (() -> Void)?
    var onStep: ((_ direction: Int, _ isShift: Bool) -> Void)?
    var onFocusChanged: ((Bool) -> Void)?

    private(set) var isBegunAnew = false

    override var mouseDownCanMoveWindow: Bool { false }

    init() {
        super.init(frame: .zero)
        isBordered = false
        drawsBackground = false
        focusRingType = .none
        alignment = .right
        usesSingleLineMode = true
        delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func keepsEditing(during change: () -> Void) {
        guard let editor = currentEditor(), !isBegunAnew else {
            change()
            return
        }
        let selection = editor.selectedRange
        isBegunAnew = true
        change()
        currentEditor()?.selectedRange = selection
        isBegunAnew = false
    }

    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        keepsEditing { super.setFrameSize(newSize) }
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocusChanged?(true) }
        return ok
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        if !isBegunAnew { onFocusChanged?(false) }
    }

    public func controlTextDidChange(_ obj: Notification) {
        onTextChanged?(stringValue)
    }

    /// Return takes the number over; who goes elsewhere leaves the cell as it was.
    public func controlTextDidEndEditing(_ obj: Notification) {
        guard !isBegunAnew else { return }
        onFocusChanged?(false)
        if let window, KeelKeyboard.of(window).wasLeft(self) {
            Task { @MainActor in onCancel?() }
        }
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onCancel?()
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let cmdPressed = NSApp.currentEvent?.modifierFlags.contains(.command) == true
            onCommit?(cmdPressed)
            return true
        }
        if commandSelector == #selector(NSResponder.moveUp(_:)) {
            let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
            onStep?(1, shift)
            return true
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            let shift = NSApp.currentEvent?.modifierFlags.contains(.shift) == true
            onStep?(-1, shift)
            return true
        }
        return false
    }
}

/// One lightweight glass overlay per `PortfolioCanvasNSTableView` carrying only the buttons of the chosen row and the row under
/// the pointer (`A143`). Never creates per-row glass views and skips all work when prices tick or the table scrolls vertically.
@MainActor
final class PortfolioRowActionsOverlayView: KeelFlippedView, KeelAccessibilityHitContainer {
    struct ButtonSpec: Equatable {
        let id: String
        let frame: CGRect
        let title: String?
        let symbolName: String?
        let isEnabled: Bool
        let isDestructive: Bool
        let isOnSelectedRow: Bool
        let isHovered: Bool
        let isPressed: Bool
    }

    /// Always `true` in production; tests may toggle it to measure scrolling before and after in the same run.
    var isOverlayEnabled = true {
        didSet {
            guard isOverlayEnabled != oldValue else { return }
            if !isOverlayEnabled {
                removeAllBodies()
                lastSpecs = []
                specsById = [:]
            }
        }
    }

    private(set) var bodiesById: [String: KeelGlassBody] = [:]
    private(set) var layoutOrMoveCount: Int = 0
    private(set) var drawScheduleCount: Int = 0

    private var specsById: [String: ButtonSpec] = [:]
    private var lastSpecs: [ButtonSpec] = []
    private var lastTheme: KeelTheme = .default
    private var overlayOrigin: CGPoint = .zero

    private static let actionFont = KeelTypography.systemFont(ofSize: KeelControlSize.mini.fontSize, weight: .regular, tabularDigits: false)

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        clipsToBounds = false
        isHidden = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { [] }

    func keelAccessibilityChild(at screenPoint: NSPoint) -> Any? {
        superview
    }

    func containsButton(at pointInTable: CGPoint) -> Bool {
        guard isOverlayEnabled else { return false }
        return lastSpecs.contains { $0.frame.contains(pointInTable) }
    }

    func resetCounters() {
        layoutOrMoveCount = 0
        drawScheduleCount = 0
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isOverlayEnabled, !isHidden, !bodiesById.isEmpty else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        for body in bodiesById.values where !body.isHidden && body.frame.contains(local) {
            if let hit = body.hitTest(local) { return hit }
        }
        return nil
    }

    func sync(specs: [ButtonSpec], theme: KeelTheme) {
        guard isOverlayEnabled else {
            if !bodiesById.isEmpty { removeAllBodies() }
            return
        }
        guard specs != lastSpecs || theme != lastTheme else { return }

        if specs.isEmpty {
            if !bodiesById.isEmpty { removeAllBodies() }
            isHidden = true
            frame = .zero
            overlayOrigin = .zero
            lastSpecs = []
            specsById = [:]
            lastTheme = theme
            return
        }

        // Frame tightly around active buttons only (with 16 pt room for glass shadow, clamped >= 0 so row 0 stays inside table bounds).
        var unionRect = specs[0].frame
        for spec in specs.dropFirst() { unionRect = unionRect.union(spec.frame) }
        let padded = unionRect.insetBy(dx: -16, dy: -16)
        let nextOrigin = CGPoint(x: max(0, floor(padded.minX)), y: max(0, floor(padded.minY)))
        let nextFrame = CGRect(
            x: nextOrigin.x,
            y: nextOrigin.y,
            width: ceil(padded.maxX - nextOrigin.x),
            height: ceil(padded.maxY - nextOrigin.y)
        )
        let originChanged = nextOrigin != overlayOrigin
        overlayOrigin = nextOrigin

        let themeChanged = theme != lastTheme
        let wantedIds = Set(specs.map(\.id))
        for (id, body) in bodiesById where !wantedIds.contains(id) {
            body.removeFromSuperview()
            bodiesById[id] = nil
            specsById[id] = nil
        }

        for spec in specs {
            let localFrame = spec.frame.offsetBy(dx: -overlayOrigin.x, dy: -overlayOrigin.y)
            let body: KeelGlassBody
            let isNew: Bool
            if let existing = bodiesById[spec.id] {
                body = existing
                isNew = false
            } else {
                let created = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
                let buttonId = spec.id
                created.frame = localFrame
                created.onDraw = { [weak self] rect in self?.drawButton(id: buttonId, in: rect) }
                addSubview(created)
                bodiesById[spec.id] = created
                body = created
                isNew = true
            }

            let oldSpec = specsById[spec.id]
            specsById[spec.id] = spec

            if isNew || originChanged || body.frame != localFrame {
                body.frame = localFrame
                layoutOrMoveCount += 1
            }

            if isNew || themeChanged || oldSpec != spec {
                body.theme = theme
                body.isUsable = spec.isEnabled
                if !spec.isEnabled {
                    body.tint = nil
                    body.plainFill = spec.isOnSelectedRow
                        ? theme.disabledSelectedRowGlassFill
                        : theme.disabledGlassFill
                    body.tintsPlainFill = false
                } else if spec.isOnSelectedRow && !theme.isWindowInactive {
                    let rowFill = spec.isDestructive ? theme.glassRowDanger : theme.glassRowBody
                    body.tint = rowFill
                    body.plainFill = rowFill
                    body.tintsPlainFill = false
                } else {
                    body.tint = (spec.isDestructive && !theme.isWindowInactive) ? theme.glassDanger : nil
                    body.plainFill = nil
                    body.tintsPlainFill = true
                }
                if isNew { body.layoutSubtreeIfNeeded() }
                body.needsDisplay = true
                drawScheduleCount += 1
            }
        }

        // Place and reveal the overlay after its bodies exist so a freshly chosen or hovered row shows at once.
        if frame != nextFrame {
            frame = nextFrame
            layoutOrMoveCount += 1
        }
        if isHidden { isHidden = false }

        lastSpecs = specs
        lastTheme = theme
    }

    private func removeAllBodies() {
        for body in bodiesById.values { body.removeFromSuperview() }
        bodiesById.removeAll()
        isHidden = true
        frame = .zero
        overlayOrigin = .zero
    }

    private func drawButton(id: String, in rect: CGRect) {
        guard rect.width > 0, rect.height > 0, let spec = specsById[id] else { return }
        let theme = lastTheme
        let radius = rect.height * 0.5
        if spec.isEnabled, !theme.isWindowInactive, spec.isPressed || spec.isHovered {
            let plain = bodiesById[id]?.isPlain == true
            let glow = theme.glassPointerOverlay(isPressed: spec.isPressed, isPlain: plain)
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: glow)
        }

        let ink: NSColor
        if !spec.isEnabled {
            ink = theme.disabledInk
        } else if spec.isDestructive {
            ink = theme.isWindowInactive ? theme.muted : theme.destructiveInk
        } else {
            ink = theme.glassInk
        }

        if let symbolName = spec.symbolName {
            KeelDrawing.drawSymbol(named: symbolName, in: rect.insetBy(dx: 3, dy: 3), pointSize: 11.5, color: ink)
        } else if let title = spec.title {
            KeelTypography.drawSingleLine(title, in: rect.insetBy(dx: 3, dy: 0), font: Self.actionFont, color: ink, alignment: .center)
        }
    }
}

/// Liquid Glass capsules for clickable working-order chips (`Sell stop 172.00`, etc.) in the Positions table (`A145`, `.pf-chip`).
/// Holds only the clickable order chips from `shownControls` and updates only when identity, action, frames, labels, selection, or theme change (`churn = 0`).
@MainActor
final class PortfolioOrderChipsOverlayView: KeelFlippedView {
    fileprivate struct ChipSpec: Equatable {
        let id: String
        let rowIdentity: PortfolioTableView.RowIdentity
        let controlId: String
        let action: PortfolioCanvasNSTableView.RowControlAction
        let frame: CGRect
        let text: String
        let tooltip: String?
        let isOnSelectedRow: Bool
        let isHovered: Bool
        let isPressed: Bool
    }

    var isOverlayEnabled: Bool = true {
        didSet {
            guard isOverlayEnabled != oldValue else { return }
            if !isOverlayEnabled {
                removeAllBodies()
                lastSpecs = []
                specsById = [:]
            }
        }
    }

    private(set) var bodiesById: [String: KeelGlassBody] = [:]
    private var specsById: [String: ChipSpec] = [:]
    private var lastSpecs: [ChipSpec] = []
    private var lastTheme: KeelTheme = .default
    private var overlayOrigin: CGPoint = .zero

    private static let chipFont = KeelTypography.systemFont(ofSize: KeelControlSize.mini.fontSize, weight: .medium)

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        clipsToBounds = false
        isHidden = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { [] }

    func containsChip(at pointInTable: CGPoint) -> Bool {
        guard isOverlayEnabled else { return false }
        return lastSpecs.contains { $0.frame.contains(pointInTable) }
    }

    fileprivate func spokenChipButtons(in table: PortfolioCanvasNSTableView) -> [KeelChoiceElement] {
        lastSpecs.map { spec in
            let rowId = spec.rowIdentity
            return KeelChoiceElement.make(
                label: spec.text,
                help: spec.tooltip,
                role: .button,
                rect: spec.frame,
                in: table,
                isSelected: nil,
                isEnabled: true
            ) { [weak table] in
                table?.performSpokenOrderChip(for: rowId)
            }
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isOverlayEnabled, !isHidden, !bodiesById.isEmpty else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        for body in bodiesById.values where !body.isHidden && body.frame.contains(local) {
            if let hit = body.hitTest(local) { return hit }
        }
        return nil
    }

    fileprivate func sync(specs: [ChipSpec], theme: KeelTheme) {
        guard isOverlayEnabled else {
            if !bodiesById.isEmpty { removeAllBodies() }
            return
        }
        guard specs != lastSpecs || theme != lastTheme else { return }

        if specs.isEmpty {
            if !bodiesById.isEmpty { removeAllBodies() }
            isHidden = true
            frame = .zero
            overlayOrigin = .zero
            lastSpecs = []
            specsById = [:]
            lastTheme = theme
            return
        }

        var unionRect = specs[0].frame
        for spec in specs.dropFirst() { unionRect = unionRect.union(spec.frame) }
        let padded = unionRect.insetBy(dx: -16, dy: -16)
        let nextOrigin = CGPoint(x: max(0, floor(padded.minX)), y: max(0, floor(padded.minY)))
        let nextFrame = CGRect(
            x: nextOrigin.x,
            y: nextOrigin.y,
            width: ceil(padded.maxX - nextOrigin.x),
            height: ceil(padded.maxY - nextOrigin.y)
        )
        let originChanged = nextOrigin != overlayOrigin
        overlayOrigin = nextOrigin

        let themeChanged = theme != lastTheme
        let wantedIds = Set(specs.map(\.id))
        for (id, body) in bodiesById where !wantedIds.contains(id) {
            body.removeFromSuperview()
            bodiesById[id] = nil
            specsById[id] = nil
        }

        for spec in specs {
            let localFrame = spec.frame.offsetBy(dx: -overlayOrigin.x, dy: -overlayOrigin.y)
            let body: KeelGlassBody
            let isNew: Bool
            if let existing = bodiesById[spec.id] {
                body = existing
                isNew = false
            } else {
                let created = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
                let chipId = spec.id
                created.frame = localFrame
                created.onDraw = { [weak self] rect in self?.drawChip(id: chipId, in: rect) }
                addSubview(created)
                bodiesById[spec.id] = created
                body = created
                isNew = true
            }

            let oldSpec = specsById[spec.id]
            specsById[spec.id] = spec

            if isNew || originChanged || body.frame != localFrame {
                body.frame = localFrame
            }

            if isNew || themeChanged || oldSpec != spec {
                body.theme = theme
                body.isInteractive = true
                body.isUsable = true
                if spec.isOnSelectedRow && !theme.isWindowInactive {
                    body.tint = theme.glassRowBody
                    body.plainFill = theme.glassRowBody
                    body.tintsPlainFill = false
                } else {
                    body.tint = nil
                    body.plainFill = nil
                    body.tintsPlainFill = true
                }
                if isNew { body.layoutSubtreeIfNeeded() }
                body.needsDisplay = true
            }
        }

        if frame != nextFrame { frame = nextFrame }
        if isHidden { isHidden = false }

        lastSpecs = specs
        lastTheme = theme
    }

    private func removeAllBodies() {
        for body in bodiesById.values { body.removeFromSuperview() }
        bodiesById.removeAll()
        isHidden = true
        frame = .zero
        overlayOrigin = .zero
    }

    private func drawChip(id: String, in rect: CGRect) {
        guard rect.width > 0, rect.height > 0, let spec = specsById[id] else { return }
        let theme = lastTheme
        let radius = rect.height * 0.5
        if !theme.isWindowInactive, spec.isHovered || spec.isPressed {
            let plain = bodiesById[id]?.isPlain == true
            let glow = theme.glassPointerOverlay(isPressed: spec.isPressed, isPlain: plain)
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: glow)
        }
        KeelTypography.drawSingleLine(
            spec.text,
            in: rect.insetBy(dx: 8, dy: 0),
            font: Self.chipFont,
            color: theme.glassInk,
            alignment: .center
        )
    }
}
