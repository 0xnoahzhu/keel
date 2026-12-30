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
            guard localizer != oldValue else { return }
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
    public var onCommitColumnWidths: ((_ column: PortfolioColumnId, _ widths: [PortfolioColumnId: Double], _ displayedWidth: Double, _ leavesRoom: Bool) -> Void)?
    public var onSortColumn: ((PortfolioColumnId) -> Void)?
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

    let positionsScrollView = KeelScrollView()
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
            activeCanvasTableView.syncRowActionsOverlay()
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
    /// Rendered width of `PortfolioPageTools` without its leading gap (`0` when hidden, `A165`).
    var toolsWidth: CGFloat = 0 {
        didSet { if toolsWidth != oldValue { needsLayout = true; needsDisplay = true } }
    }
    /// True while a menu or popover is open over the workspace: hides the row buttons and brings back the figures under them (`ROW-BUTTONS.md` §5).
    var isOverlayMenuOrPopoverOpen: Bool = false {
        didSet {
            guard isOverlayMenuOrPopoverOpen != oldValue else { return }
            activeCanvasTableView.syncRowActionsOverlay()
        }
    }
    /// Vertical offset of the row that holds `PortfolioPageTools` (`0` on one line, `34` on the second line when wrapped, `A152`).
    public private(set) var toolsBarY: CGFloat = 0
    /// Distance from `bounds.maxX` to the right edge of `PortfolioPageTools` (`24` when wide; shrinks to `18`/`14` as bar padding gives way, `A165`).
    public private(set) var toolsRightInset: CGFloat = 24
    var onToolsBarYChanged: (() -> Void)?

    let tabBar: KeelTabBar
    private let assetFilterSegment: KeelSegmentedControl
    private let symbolFilterChip: KeelChip
    let replayTagView: KeelTagView
    private let columnsButton: KeelButton
    private let cancelAllButton: KeelButton


    let stickyHeaderView = PortfolioStickyHeaderView()
    let stickyFooterView = PortfolioStickyFooterView()
    // Reusable Liquid Glass inline cell pencil-editor (positions `Qty`, `Entry`, `Stop`, `Target`)
    private let inlineCellEditor = InlineCellPencilEditorView()
    private var inlineCellEditorField: EmbeddedCellPencilTextField { inlineCellEditor.field }

    // Cached column geometries & flat row lists
    fileprivate struct ResolvedTrack: Equatable {
        let id: String
        let title: String
        let columnId: PortfolioColumnId?
        let editableColumn: PortfolioEditableCellColumn?
        var x: CGFloat
        var width: CGFloat
        let isNumeric: Bool
        var isPinnedFirst: Bool
        var isMovable: Bool
        var hasResizeGrip: Bool
        var sortDirection: SortDirection?
        var isDragSource: Bool
        var tooltip: String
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
    /// Wide Positions layout: used only for narrow-window option mark wrapping (`A195`), never for preview or buttons (`A225`).
    var isPositionsWide: Bool { bounds.width - 28 >= 720 }
    /// Two-line row height on Positions for option marks: `60 pt` when wide, `66 pt` in a narrow window (`A195`).
    fileprivate var positionsTwoLineHeight: CGFloat {
        isPositionsWide ? PortfolioCanvasNSTableView.wideTwoLineHeight : PortfolioCanvasNSTableView.twoLineHeight
    }
    /// Cached minimum widths (`need_i`, head + figures) for the current `positionsTracks` (`A241` P2).
    fileprivate var positionsMinWidths: [CGFloat] = []
    /// Cached available table width used when laying out `positionsTracks`.
    fileprivate var positionsTableWidth: CGFloat = 0
    /// Live interactive column-edge resize state (`A241` P1–P3): updates tracks directly without ViewModel rebuilds.
    fileprivate struct InteractiveColumnResize {
        let column: PortfolioColumnId
        let trackIndex: Int
        let columnIds: [PortfolioColumnId]
        let pressedHeadColumn: PortfolioColumnId?
        let startPointerX: CGFloat
        let startScrollX: CGFloat
        let initialWidths: [CGFloat]
        let minWidths: [CGFloat]
        let tableWidth: CGFloat
        let initiallyOverflowed: Bool
        var hasExceededThreshold: Bool = false
        var currentWidths: [CGFloat]
    }
    fileprivate var activeColumnResize: InteractiveColumnResize?
    /// Remembers the window table width at which an intentional overflow drag (`sum > tableWidth`) was committed
    /// so release / Undo / Redo at that width do not snap back, while narrowing the window triggers P5 shrink (`A245`).
    fileprivate struct PinnedOverflowKey: Hashable {
        let columns: [PortfolioColumnId]
        let widthsCentiPt: [Int]

        init(columns: [PortfolioColumnId], widths: [Double]) {
            self.columns = columns
            self.widthsCentiPt = widths.map { Int(($0 * 100).rounded()) }
        }
    }
    fileprivate var pinnedOverflowTableWidths: [PinnedOverflowKey: CGFloat] = [:]
    /// True while the row buttons must be hidden (open menu/popover or active column drag/resize, `ROW-BUTTONS.md` §5).
    fileprivate var areRowButtonsSuppressed: Bool {
        isOverlayMenuOrPopoverOpen || stickyHeaderView.isDraggingOrResizing
    }
    fileprivate var positionsDropPercent = false
    /// Shared option short-name form index (`0` = full, `1` = short right, `2` = short date) for all rows that fit Form 2 (`A195` round 3).
    fileprivate private(set) var positionsOptionNameForm: Int = 0
    /// Per-row override to Form 3 (without date) only for rows that do not fit even Form 2 (`A195` round 3).
    fileprivate private(set) var positionsRowNameForms: [Int: Int] = [:]
    /// Row indices whose short expiry date (`12/11` or `1/15/27`) stands first on line 2 before any mark (`A195` round 3).
    fileprivate private(set) var positionsRowDateOnLine2: Set<Int> = []
    /// Overflow required tags (`Halted` / `Adj`) moved to line 2 only when zero slack remains on line 1 (`A195` round 3).
    fileprivate private(set) var positionsRowTagsOnLine2: [Int: [KeelTagModel]] = [:]
    /// Row heights differing from the 36 pt default (`60` wide or `66` narrow option-mark line 2; never for buttons, `A225`).
    fileprivate private(set) var positionRowHeights: [Int: CGFloat] = [:]
    fileprivate var ordersTracks: [ResolvedTrack] = []
    fileprivate var filledTracks: [ResolvedTrack] = []
    fileprivate var cancelledTracks: [ResolvedTrack] = []

    /// Structural inputs that decide column widths; excludes live prices, selection, and Orders distance so
    /// price ticks and selection changes never alter columns or heights (`A165`, `A225`).
    private struct ColumnLayoutKey: Equatable {
        struct PositionHeaderKey: Equatable {
            let id: String
            let label: String
            let width: Double
            let hasCustomWidth: Bool
            let isNumeric: Bool
            let isPinnedFirst: Bool
            let isMovable: Bool
            let hasResizeGrip: Bool
        }
        struct PositionRowKey: Equatable {
            let id: String
            let kind: PortfolioPositionsTableRowViewModel.Kind
            let symbolTitle: String
            let optionMustKeepDate: Bool
            let optionLine2DateText: String?
            let isAdjusted: Bool
            let isHalted: Bool
            let isDelayed: Bool
            let isChildOfMultiRowGroup: Bool
            let workingOrderChipText: String?
            let workingOrderMoreBadge: String?
            let exerciseText: String?
            let quantityText: String
        }
        struct OrderWorkingKey: Equatable {
            let orderId: String
            let titleText: String
            let symbolText: String
            let quantityText: String
            let priceText: String
            let tifText: String
            let hoursText: String?
            let isOutside: Bool
            let isHalted: Bool
            let isDelayed: Bool
            let statusDetail: String
            let pendingText: String?
        }
        struct OrderDoneKey: Equatable {
            let entityId: String
            let titleText: String
            let symbolText: String
            let quantityText: String
            let priceText: String
            let timeLabel: String?
            let stateDetail: String
        }
        struct FilledRowKey: Equatable {
            let executionId: String
            let timeLabel: String
            let symbolText: String
            let sideWord: String
            let quantityText: String
            let priceText: String
            let realizedPnLText: String
        }
        struct CancelledRowKey: Equatable {
            let orderId: String
            let timeLabel: String
            let symbolText: String
            let orderSummary: String
            let quantityText: String
            let tifText: String
            let reasonText: String
        }

        let availW: Int
        let innerW: Int
        let activeTab: PortfolioTabId
        let language: SupportedLanguage
        let clockIdentity: UInt64
        let isWhatIfOpen: Bool
        let hasDefaultColumns: Bool
        let leavesRoom: Bool
        let fontScale: Int
        let positionHeaders: [PositionHeaderKey]
        let positionRows: [PositionRowKey]
        let orderWorking: [OrderWorkingKey]
        let orderDone: [OrderDoneKey]
        let filledRows: [FilledRowKey]
        let cancelledRows: [CancelledRowKey]
    }
    private var lastColumnLayoutKey: ColumnLayoutKey?

    /// Monotonic high-water column sizing grown by live prices (`A195` round 4).
    /// Resets ONLY when `ColumnLayoutKey` changes (rows, columns/widths, window size, language, font scale, What-If).
    private struct PriceHighWaterState {
        var columnWidths: [String: CGFloat] = [:]
        var columnDecimals: [String: Int] = [:]
        var unrWidthWithPercent: CGFloat = 0
        var unrWidthWithoutPercent: CGFloat = 0
        var dropPercent: Bool = false
        var ordersDistanceWidth: CGFloat = 0
    }
    private var priceHighWater = PriceHighWaterState()

    /// Precomputed integer character capacities per visible Positions column so incoming prices never measure text on the fast path (`A195` round 4).
    private struct PositionsTrackCapacity {
        let cellIndex: Int
        let isPrice: Bool
        let isUnrealized: Bool
        let dropsPercent: Bool
        let decimals: Int
        let maxChars: Int
        let maxSubtotalChars: Int
        let maxFooterChars: Int
    }
    private var positionsTrackCapacities: [PositionsTrackCapacity] = []
    private var ordersDistanceTrackAvailW: CGFloat = 0
    private var ordersDistanceMaxUtf8Count: Int = 0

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
    /// Tests only: `row` of the shown tab is the row under the pointer, as a pointer resting there would leave it, also where no
    /// pointer can be moved (a window of an application that is not in front).
    func showHoverForTests(row: Int) {
        let tv = activeCanvasTableView
        guard let id = tv.rowIdentity(at: row, in: self) else { return }
        hoveredRowIdentity = id
        tv.needsDisplay = true
        tv.syncRowActionsOverlay()
    }
    fileprivate var lastPointerWindowPoint: CGPoint?
    fileprivate var lastPointerSpot: PointerSpotSnapshot?
    fileprivate var suppressedHoverWindowPoint: CGPoint?
    fileprivate var cachedTableRowsSnapshot: TableRowsSnapshot?
    fileprivate var lastRenderedRowsSnapshot: TableRowsSnapshot?
    fileprivate var needsPostChangeNilSpotCheck = false
    internal var controlGuardUntil: Date?
    /// Until then no pointer presses a `Cancel…`: what lay over it has just closed (`A171`).
    var cancelHeldUntil: Date?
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
        let sx = track.isPinnedFirst ? 0 : positionsScrollView.contentView.bounds.origin.x
        return CGRect(
            x: track.x - sx,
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
            if tv.tabKind == .positions {
                tv.columnAutoresizingStyle = .noColumnAutoresizing
            }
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
        var priceTriggeredRelayout = false
        let isPositionsCellsOnlyTick: Bool
        if let prev = previous,
           let lastKey = lastColumnLayoutKey,
           tab == .positions,
           prev.activeTab == .positions,
           !positionsTracks.isEmpty,
           lastKey.activeTab == .positions,
           lastKey.isWhatIfOpen == vm.accountHeader.whatIf.isOpen,
           lastKey.hasDefaultColumns == vm.positionsTab.hasDefaultColumns,
           lastKey.leavesRoom == vm.positionsTab.leavesRoom,
           lastKey.language == localizer.language,
           lastKey.fontScale == Int((KeelTypography.columnWidth(100) * 10).rounded()),
           lastKey.innerW == Int((max(200, bounds.width - 28) * 2).rounded()),
           lastKey.availW == Int((max(320, activeScrollView.frame.width > 0 ? activeScrollView.contentSize.width : max(200, bounds.width - 28)) * 2).rounded()),
           prev.positionsTab.headers == vm.positionsTab.headers,
           prev.positionsTab.rows.count == vm.positionsTab.rows.count {
            let qtyCellIdx = vm.positionsTab.headers.firstIndex { $0.columnId == .quantity || $0.id == "pf-th-qty" }.flatMap { $0 > 0 ? $0 - 1 : nil }
            var cellsOnlyMatch = true
            var cellsOverflow = false
            for (old, new) in zip(prev.positionsTab.rows, vm.positionsTab.rows) where old != new {
                guard new.differsOnlyInCells(from: old) else { cellsOnlyMatch = false; break }
                if let q = qtyCellIdx, old.cells.indices.contains(q), new.cells.indices.contains(q),
                   old.cells[q].text != new.cells[q].text {
                    cellsOnlyMatch = false
                    break
                }
                if !cellsOverflow && changedRowCellsExceedCapacity(old: old, new: new) {
                    cellsOverflow = true
                }
            }
            if cellsOnlyMatch && !cellsOverflow
                && prev.positionsTab.totalFooterRow != vm.positionsTab.totalFooterRow
                && changedFooterCellsExceedCapacity(old: prev.positionsTab.totalFooterRow, new: vm.positionsTab.totalFooterRow) {
                cellsOverflow = true
            }
            if cellsOnlyMatch && cellsOverflow {
                priceTriggeredRelayout = true
                isPositionsCellsOnlyTick = false
            } else {
                isPositionsCellsOnlyTick = cellsOnlyMatch
            }
        } else {
            isPositionsCellsOnlyTick = false
            if let prev = previous,
               tab == .orders,
               prev.activeTab == .orders,
               ordersDistanceTrackAvailW > 0,
               ordersDistanceNeedsRelayout(vm.ordersTab.workingRows) {
                priceTriggeredRelayout = true
            }
        }

        let prevPositionsTracks = positionsTracks
        let prevOrdersTracks = ordersTracks
        let prevFilledTracks = filledTracks
        let prevCancelledTracks = cancelledTracks
        let heightsChanged: Bool
        if isPositionsCellsOnlyTick {
            heightsChanged = false
        } else {
            if priceTriggeredRelayout {
                // Any height/position/control move from a price-driven relayout counts as other content under A166.
                userSelectedRowIdentity = nil
            }
            invalidateTableRowsSnapshot()
            rebuildColumnTracksIfNeeded(force: priceTriggeredRelayout, isPriceTriggered: priceTriggeredRelayout)
            heightsChanged = syncTwoLineRowHeights()
        }
        let cellsOnly = reloadActiveTableData(armWhenSpotWasNil: tabChanged || priceTriggeredRelayout)
        if heightsChanged && bounds.width > 0 && bounds.height > 0 {
            sizeTables()
            keepSelectionInSight()
        }
        for tv in [positionsTableView, ordersTableView, filledTableView, cancelledTableView] where tv.tabKind != tab {
            tv.clearRowActionsOverlay()
        }
        syncInlineCellEditor()

        let tracksChanged = prevPositionsTracks != positionsTracks
            || prevOrdersTracks != ordersTracks
            || prevFilledTracks != filledTracks
            || prevCancelledTracks != cancelledTracks
        if tracksChanged && bounds.width > 0 && bounds.height > 0 {
            if prevPositionsTracks != positionsTracks { syncNSTableColumns(positionsTableView, tracks: positionsTracks) }
            if prevOrdersTracks != ordersTracks { syncNSTableColumns(ordersTableView, tracks: ordersTracks) }
            if prevFilledTracks != filledTracks { syncNSTableColumns(filledTableView, tracks: filledTracks) }
            if prevCancelledTracks != cancelledTracks { syncNSTableColumns(cancelledTableView, tracks: cancelledTracks) }
            if !heightsChanged { sizeTables() }
        }
        if priceTriggeredRelayout && (tracksChanged || heightsChanged) {
            reconcilePointerAfterSelfChange(armWhenSpotWasNil: true)
            activeCanvasTableView.syncRowActionsOverlay()
            activeCanvasTableView.needsDisplay = true
        }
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
            || tracksChanged

        if !cellsOnly || controlsChanged {
            needsLayout = true
            stickyHeaderView.needsDisplay = true
            stickyFooterView.needsDisplay = true
            needsDisplay = true
            if bounds.width > 0 && bounds.height > 0 && (
                priceTriggeredRelayout
                    || previous?.isReplaying != vm.isReplaying
                    || previous?.ordersTab.symbolFilter != vm.ordersTab.symbolFilter
                    || previous?.activeTab != vm.activeTab
                    || previous?.isFrozen != vm.isFrozen
            ) {
                layoutSubtreeIfNeeded()
            }
        } else if previous?.positionsTab.totalFooterRow != vm.positionsTab.totalFooterRow {
            stickyFooterView.needsDisplay = true
        }
    }

    /// The width that the longest fractional (or, when narrow/docked, wide whole like `Short 100`) quantity takes; 0 when all fit as they are.
    private func quantityRoom(_ texts: [String], includeLongWhole: Bool = true) -> CGFloat {
        let font = KeelTypography.figures(ofSize: 13)
        var widest: CGFloat = 0
        for text in Set(texts) {
            if text.contains(".") {
                widest = max(widest, ceil(KeelTypography.measureSingleLine(text, font: font).width + 12))
            } else if includeLongWhole && text.count > 6 {
                widest = max(widest, ceil(KeelTypography.measureSingleLine(text, font: font).width + 10))
            }
        }
        return widest
    }

    /// What the longest unrealized P&L text takes at `fontSize` (amount-only when `dropPercent` is true), including the sticky total footer.
    private func unrealizedRoom(_ headers: [PortfolioPositionsHeaderCellViewModel], dropPercent: Bool, fontSize: CGFloat = 13) -> CGFloat {
        guard let index = headers.firstIndex(where: { $0.columnId == .unrealized }), index > 0 else { return 0 }
        let font = KeelTypography.figures(ofSize: fontSize)
        var candidates: [String] = portfolioViewModel.positionsTab.rows.compactMap { row in
            guard row.cells.indices.contains(index - 1) else { return nil }
            let raw = row.cells[index - 1].text
            return dropPercent && row.kind != .groupSubtotal ? raw.components(separatedBy: " ").first : raw
        }
        let totalCells = portfolioViewModel.positionsTab.totalFooterRow.cells
        if totalCells.indices.contains(index - 1) {
            candidates.append(totalCells[index - 1].text)
        }
        return candidates.map { ceil(KeelTypography.measureSingleLine($0, font: font).width) + 10 }.max() ?? 0
    }

    /// What the longest day P&L text takes at `fontSize` (including the sticky total footer).
    private func dayPnLRoom(_ headers: [PortfolioPositionsHeaderCellViewModel], fontSize: CGFloat = 11) -> CGFloat {
        columnRoom(headers, for: .dayPnL, fontSize: fontSize)
    }

    /// What the longest market value text takes at `fontSize` (including the sticky total footer).
    private func marketValueRoom(_ headers: [PortfolioPositionsHeaderCellViewModel], fontSize: CGFloat = 11) -> CGFloat {
        columnRoom(headers, for: .marketValue, fontSize: fontSize)
    }

    private func columnRoom(_ headers: [PortfolioPositionsHeaderCellViewModel], for column: PortfolioColumnId, fontSize: CGFloat) -> CGFloat {
        guard let index = headers.firstIndex(where: { $0.columnId == column }), index > 0 else { return 0 }
        let font = KeelTypography.figures(ofSize: fontSize)
        var candidates: [String] = portfolioViewModel.positionsTab.rows.compactMap { row in
            row.cells.indices.contains(index - 1) ? row.cells[index - 1].text : nil
        }
        let totalCells = portfolioViewModel.positionsTab.totalFooterRow.cells
        if totalCells.indices.contains(index - 1), !totalCells[index - 1].text.isEmpty {
            candidates.append(totalCells[index - 1].text)
        }
        return candidates.map { ceil(KeelTypography.measureSingleLine($0, font: font).width) + 10 }.max() ?? 0
    }

    @inline(__always)
    private static func displayedCharCount(of cell: PortfolioPositionCellViewModel, dropPercent: Bool) -> Int {
        let text = cell.text
        let baseCount: Int
        if dropPercent, let sp = text.firstIndex(of: " ") {
            baseCount = text.distance(from: text.startIndex, to: sp)
        } else {
            baseCount = text.count
        }
        if let badge = cell.extraLegCountBadge {
            return baseCount + 1 + badge.count
        }
        return baseCount
    }

    /// Fast O(1) character-count overflow check on only the changed cells of a row — zero text measurement (`A195` round 4).
    private func changedRowCellsExceedCapacity(
        old: PortfolioPositionsTableRowViewModel,
        new: PortfolioPositionsTableRowViewModel
    ) -> Bool {
        let isSubtotal = (new.kind == .groupSubtotal)
        for cap in positionsTrackCapacities {
            let idx = cap.cellIndex
            guard new.cells.indices.contains(idx) else { continue }
            let newCell = new.cells[idx]
            if old.cells.indices.contains(idx),
               old.cells[idx].text == newCell.text,
               old.cells[idx].extraLegCountBadge == newCell.extraLegCountBadge {
                continue
            }
            guard !newCell.text.isEmpty else { continue }
            let limit = isSubtotal ? cap.maxSubtotalChars : cap.maxChars
            let chars = Self.displayedCharCount(of: newCell, dropPercent: cap.dropsPercent && !isSubtotal)
            if cap.isPrice {
                let dec = Self.decimals(of: newCell.text)
                if dec > 2 && dec > cap.decimals { return true }
                let eff = chars + (dec > 0 && dec < cap.decimals ? (cap.decimals - dec) : 0)
                if eff > limit { return true }
            } else if chars > limit {
                return true
            }
        }
        return false
    }

    private func changedFooterCellsExceedCapacity(
        old: PortfolioPositionsTableRowViewModel,
        new: PortfolioPositionsTableRowViewModel
    ) -> Bool {
        for cap in positionsTrackCapacities {
            let idx = cap.cellIndex
            guard new.cells.indices.contains(idx) else { continue }
            let text = new.cells[idx].text
            guard !text.isEmpty else { continue }
            if old.cells.indices.contains(idx), old.cells[idx].text == text { continue }
            if text.count > cap.maxFooterChars { return true }
        }
        return false
    }

    /// Checks whether any Orders `Distance` string grew longer than previously seen and exceeds the current Distance column.
    private func ordersDistanceNeedsRelayout(_ workingRows: [PortfolioWorkingOrderRowViewModel]) -> Bool {
        guard ordersDistanceTrackAvailW > 0 else { return false }
        var needs = false
        let callout = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
        for row in workingRows {
            let bytes = row.distanceText.utf8.count
            guard bytes > ordersDistanceMaxUtf8Count else { continue }
            ordersDistanceMaxUtf8Count = bytes
            let w = ceil(KeelTypography.measureSingleLine(row.distanceText, font: callout).width)
            if w > ordersDistanceTrackAvailW {
                priceHighWater.ordersDistanceWidth = max(priceHighWater.ordersDistanceWidth, w + 10)
                needs = true
            }
        }
        return needs
    }

    /// Recomputes integer character capacities once per layout for the O(1) live-price fast path (`A195` round 4).
    private func rebuildPositionsTrackCapacities() {
        let headers = portfolioViewModel.positionsTab.headers
        let totalCells = portfolioViewModel.positionsTab.totalFooterRow.cells
        let isWide = isPositionsWide
        let fig13W = max(1, KeelTypography.measureSingleLine("0", font: KeelTypography.figures(ofSize: 13)).width)
        let fig12W = max(1, KeelTypography.measureSingleLine("0", font: KeelTypography.figures(ofSize: 12)).width)
        let fig11W = max(1, KeelTypography.measureSingleLine("0", font: KeelTypography.figures(ofSize: 11)).width)
        let foot11W = max(1, KeelTypography.measureSingleLine("0", font: KeelTypography.figures(ofSize: 11, weight: .semibold)).width)
        let txt13W = max(1, KeelTypography.measureSingleLine("W", font: KeelTypography.systemFont(ofSize: 13, weight: .regular)).width)
        let txt12W = max(1, KeelTypography.measureSingleLine("W", font: KeelTypography.systemFont(ofSize: 12, weight: .regular)).width)

        var caps: [PositionsTrackCapacity] = []
        caps.reserveCapacity(max(0, positionsTracks.count - 1))
        var prevFooterRightX: CGFloat = (positionsTracks.first.map { $0.x + $0.width } ?? 0) + 6

        for (fOrd, origIdx) in positionsFittedColumnIndices.enumerated() where origIdx > 0 && fOrd < positionsTracks.count && origIdx < headers.count {
            let h = headers[origIdx]
            let tr = positionsTracks[fOrd]
            let cellIdx = origIdx - 1
            let isUnr = (tr.columnId == .unrealized)
            let isShrinkableBody = isWide
                ? isUnr
                : (isUnr || tr.columnId == .dayPnL || tr.columnId == .marketValue)
            let isShrinkableSub = isWide ? isUnr : isShrinkableBody
            let usesFigures = tr.isNumeric && !(tr.columnId.map(Self.dateColumns.contains) ?? false)
            let bodyCharW = usesFigures ? (isShrinkableBody ? fig11W : fig13W) : txt13W
            let subCharW = usesFigures ? (isShrinkableSub ? fig11W : fig12W) : txt12W
            let avail = max(0, tr.width - 8)
            let maxChars = Int(floor(avail / bodyCharW))
            let maxSubChars = Int(floor(avail / subCharW))

            let hasFooterSum = totalCells.indices.contains(cellIdx) && !totalCells[cellIdx].text.isEmpty
            let footerAvail = max(avail, (tr.x + tr.width - 4) - prevFooterRightX - 4)
            let maxFooterChars = Int(floor(max(0, footerAvail) / foot11W))
            if hasFooterSum {
                prevFooterRightX = tr.x + tr.width
            }

            caps.append(PositionsTrackCapacity(
                cellIndex: cellIdx,
                isPrice: isPriceColumn(h) && h.editableColumn != .quantity,
                isUnrealized: isUnr,
                dropsPercent: isUnr && positionsDropPercent,
                decimals: tr.decimals,
                maxChars: maxChars,
                maxSubtotalChars: maxSubChars,
                maxFooterChars: maxFooterChars
            ))
        }
        positionsTrackCapacities = caps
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
    private func positionFigureRooms(isWideLayout: Bool) -> (widths: [String: CGFloat], decimals: [String: Int]) {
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
            // Wide mode matches pre-A165 (measuring Day P&L & Value at 13 pt); narrow/docked shrinks Unrealized, Day P&L & Value down to 11 pt.
            guard header.columnId != .quantity, header.columnId != .name else { continue }
            if header.columnId == .unrealized {
                let unrNeed = unrealizedRoom(tab.headers, dropPercent: false, fontSize: 11)
                if unrNeed > usual, unrNeed > (widths[header.id] ?? 0) {
                    widths[header.id] = unrNeed.rounded(.up)
                }
                continue
            }
            if !isWideLayout, header.columnId == .dayPnL || header.columnId == .marketValue {
                let shrinkNeed = columnRoom(tab.headers, for: header.columnId ?? .dayPnL, fontSize: 11)
                if shrinkNeed > usual, shrinkNeed > (widths[header.id] ?? 0) {
                    widths[header.id] = shrinkNeed.rounded(.up)
                }
                continue
            }
            var texts = tab.rows.compactMap { $0.cells.indices.contains(index - 1) ? $0.cells[index - 1].text : nil }
            if header.columnId == .dayPnL || header.columnId == .marketValue,
               tab.totalFooterRow.cells.indices.contains(index - 1),
               !tab.totalFooterRow.cells[index - 1].text.isEmpty {
                texts.append(tab.totalFooterRow.cells[index - 1].text)
            }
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
                let pad: CGFloat = usesFigures ? 12 : 10
                for text in texts where Double(text.utf8.count) * 8.5 > header.width - 20 {
                    needed = max(needed, min(260, KeelTypography.measureSingleLine(text, font: measureFont).width + pad))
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
        widths.merge(priceHighWater.columnWidths, uniquingKeysWith: max)
        decimals.merge(priceHighWater.columnDecimals, uniquingKeysWith: max)
        if let unrH = tab.headers.first(where: { $0.columnId == .unrealized }), priceHighWater.unrWidthWithPercent > 0 {
            widths[unrH.id] = max(widths[unrH.id] ?? 0, priceHighWater.unrWidthWithPercent)
        }
        figureRoomsSeen = (shown, widths, decimals)
        return (widths, decimals)
    }

    private var figureRoomsSeen: (shown: [String], widths: [String: CGFloat], decimals: [String: Int]) = ([], [:], [:])

    private func currentColumnLayoutKey() -> ColumnLayoutKey {
        let innerW = max(200, bounds.width - 28)
        let availW = max(320, activeScrollView.frame.width > 0 ? activeScrollView.contentSize.width : innerW)
        let vm = portfolioViewModel
        let posHeaders = vm.positionsTab.headers
        let qtyIdx = posHeaders.firstIndex { $0.columnId == .quantity || $0.id == "pf-th-qty" }
        return ColumnLayoutKey(
            availW: Int((availW * 2).rounded()),
            innerW: Int((innerW * 2).rounded()),
            activeTab: vm.activeTab,
            language: localizer.language,
            clockIdentity: localizer.clock.identity,
            isWhatIfOpen: vm.accountHeader.whatIf.isOpen,
            hasDefaultColumns: vm.positionsTab.hasDefaultColumns,
            leavesRoom: vm.positionsTab.leavesRoom,
            fontScale: Int((KeelTypography.columnWidth(100) * 10).rounded()),
            positionHeaders: vm.activeTab == .positions ? posHeaders.map {
                .init(
                    id: $0.id, label: $0.label, width: $0.width, hasCustomWidth: $0.hasCustomWidth,
                    isNumeric: $0.isNumeric, isPinnedFirst: $0.isPinnedFirst, isMovable: $0.isMovable,
                    hasResizeGrip: $0.hasResizeGrip
                )
            } : [],
            positionRows: vm.activeTab == .positions ? vm.positionsTab.rows.map { row in
                let qtyText: String
                if let qtyIdx, qtyIdx > 0, row.cells.indices.contains(qtyIdx - 1) {
                    qtyText = row.cells[qtyIdx - 1].text
                } else {
                    qtyText = ""
                }
                return .init(
                    id: row.id, kind: row.kind, symbolTitle: row.symbolTitle,
                    optionMustKeepDate: row.optionMustKeepDate, optionLine2DateText: row.optionLine2DateText,
                    isAdjusted: row.isAdjusted, isHalted: row.haltedHelp != nil, isDelayed: row.isDelayed,
                    isChildOfMultiRowGroup: row.isChildOfMultiRowGroup,
                    workingOrderChipText: row.workingOrderChipText,
                    workingOrderMoreBadge: row.workingOrderMoreBadge,
                    exerciseText: row.exerciseText,
                    quantityText: qtyText
                )
            }.sorted { $0.id < $1.id } : [],
            orderWorking: vm.activeTab == .orders ? vm.ordersTab.workingRows.map {
                .init(
                    orderId: $0.orderId, titleText: $0.titleText, symbolText: $0.instrumentDisplayLabel,
                    quantityText: $0.quantityText, priceText: $0.priceCellText, tifText: $0.tifText,
                    hoursText: $0.hoursBadgeText, isOutside: $0.isPlacedInAnotherApp, isHalted: $0.haltedHelp != nil, isDelayed: $0.isDelayed,
                    statusDetail: $0.statusDetailText, pendingText: $0.pendingModification?.summaryChipText
                )
            } : [],
            orderDone: vm.activeTab == .orders ? vm.ordersTab.doneTodayRows.map {
                .init(
                    entityId: $0.entityId, titleText: $0.titleText, symbolText: $0.instrumentLabel,
                    quantityText: $0.quantityText, priceText: $0.priceText,
                    timeLabel: $0.timeLabel, stateDetail: $0.stateDetail
                )
            } : [],
            filledRows: vm.activeTab == .filled ? vm.filledTab.daySections.flatMap(\.rows).map {
                .init(
                    executionId: $0.executionId, timeLabel: $0.timeLabel, symbolText: $0.instrumentLabel,
                    sideWord: $0.sideWord, quantityText: $0.quantityText, priceText: $0.priceText,
                    realizedPnLText: $0.realizedPnLText
                )
            } : [],
            cancelledRows: vm.activeTab == .cancelled ? vm.cancelledTab.rows.map {
                .init(
                    orderId: $0.orderId, timeLabel: $0.timeLabel, symbolText: $0.instrumentLabel,
                    orderSummary: $0.orderSummaryText, quantityText: $0.quantityText,
                    tifText: $0.tifText, reasonText: $0.reasonText
                )
            } : []
        )
    }

    private func rebuildColumnTracksIfNeeded(force: Bool = false, isPriceTriggered: Bool = false) {
        let key = currentColumnLayoutKey()
        let structuralChanged = (key != lastColumnLayoutKey)
        if !force && !structuralChanged {
            // Keep header sort arrows, drag source dimming, tooltips, and row-indexed option forms current without moving any column (`A241` P4).
            if portfolioViewModel.activeTab == .positions {
                syncPositionTrackMetadataAndOptionForms()
            }
            return
        }
        if structuralChanged {
            lastColumnLayoutKey = key
            priceHighWater = PriceHighWaterState()
            figureRoomsSeen = ([], [:], [:])
        }
        rebuildColumnTracks(isPriceTriggered: isPriceTriggered && !structuralChanged)
    }

    private func syncPositionTrackMetadataAndOptionForms() {
        let headers = portfolioViewModel.positionsTab.headers
        for (fOrd, origIdx) in positionsFittedColumnIndices.enumerated()
            where fOrd < positionsTracks.count && origIdx < headers.count {
            let h = headers[origIdx]
            positionsTracks[fOrd].sortDirection = h.sortDirection
            positionsTracks[fOrd].isDragSource = h.isDragSource
            positionsTracks[fOrd].tooltip = h.tooltip
        }
        classifyPositionOptionFormsAndOverflowTags()
    }

    /// Updates multi-line option-mark row heights on Positions (`36 / 60 / 66 pt`) without ever growing rows for buttons (`A225`).
    @discardableResult
    private func syncTwoLineRowHeights() -> Bool {
        let vm = portfolioViewModel
        let symColW = positionsTracks.first?.width ?? 0
        let widePos = isPositionsWide
        let basePosH = PortfolioCanvasNSTableView.positionsRowHeight

        var nextPosHeights: [Int: CGFloat] = [:]
        for idx in vm.positionsTab.rows.indices {
            let row = vm.positionsTab.rows[idx]
            let h = positionsTableView.resolvedPositionRowHeight(for: row, rowIndex: idx, symColW: symColW, isWide: widePos, owner: self)
            if abs(h - basePosH) > 0.5 {
                nextPosHeights[idx] = h
            }
        }

        if nextPosHeights != positionRowHeights {
            let allKeys = Set(nextPosHeights.keys).union(positionRowHeights.keys)
            var changed = IndexSet()
            var grown = IndexSet()
            for idx in allKeys {
                let oldH = positionRowHeights[idx] ?? basePosH
                let newH = nextPosHeights[idx] ?? basePosH
                if abs(oldH - newH) > 0.5 {
                    changed.insert(idx)
                    if newH > oldH { grown.insert(idx) }
                }
            }
            positionRowHeights = nextPosHeights
            notifyTwoLineHeightChanges(changed: changed, newRows: grown, tableView: positionsTableView, scrollView: positionsScrollView)
            return true
        }
        return false
    }

    private func notifyTwoLineHeightChanges(
        changed rawChanged: IndexSet,
        newRows: IndexSet,
        tableView: PortfolioCanvasNSTableView,
        scrollView: KeelScrollView
    ) {
        let changed = rawChanged.filteredIndexSet { $0 < tableView.numberOfRows }
        invalidateTableRowsSnapshot()
        guard !changed.isEmpty else { return }
        withProgrammaticScroll {
            let savedOrigin = scrollView.contentView.bounds.origin
            let singleGrownRow = (changed.count == 1 && changed.first.map(newRows.contains) == true) ? changed.first : nil
            let keepOrigin = singleGrownRow.map { savedOrigin.y <= tableView.rect(ofRow: $0).minY + 0.5 } ?? false
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                tableView.noteHeightOfRows(withIndexesChanged: changed)
            }
            if keepOrigin && abs(scrollView.contentView.bounds.origin.y - savedOrigin.y) > 0.25 {
                scrollView.contentView.scroll(to: savedOrigin)
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
        }
    }

    /// Solves `width_i = max(minWidths[i], ownWidths[i] * k)` so that `sum(width_i) == targetTotal` (`A241` P2–P3).
    /// When `allowShrinkBelowOne == false`, enforces `k >= 1` (if `sum(max(min, own)) >= targetTotal`, returns `max(min, own)`).
    fileprivate static func solveProportionalWidths(
        ownWidths: [CGFloat],
        minWidths: [CGFloat],
        targetTotal: CGFloat,
        allowShrinkBelowOne: Bool = false
    ) -> [CGFloat] {
        let n = ownWidths.count
        guard n > 0 else { return [] }
        if !allowShrinkBelowOne {
            let sumAtOne = (0..<n).reduce(CGFloat(0)) { $0 + max(minWidths[$1], ownWidths[$1]) }
            if sumAtOne >= targetTotal - 0.01 {
                return (0..<n).map { max(minWidths[$0], ownWidths[$0]) }
            }
        } else {
            let minSum = minWidths.reduce(CGFloat(0), +)
            if minSum >= targetTotal - 0.01 {
                return minWidths
            }
        }
        var clamped = [Bool](repeating: false, count: n)
        var k: CGFloat = 1
        for _ in 0..<n {
            var clampedSum: CGFloat = 0
            var freeOwnSum: CGFloat = 0
            for i in 0..<n {
                if clamped[i] {
                    clampedSum += minWidths[i]
                } else {
                    freeOwnSum += max(0.001, ownWidths[i])
                }
            }
            guard freeOwnSum > 0 else { break }
            k = (targetTotal - clampedSum) / freeOwnSum
            if !allowShrinkBelowOne && k < 1 { k = 1 }
            var newlyClamped = false
            for i in 0..<n where !clamped[i] {
                if minWidths[i] > ownWidths[i] * k + 0.0001 {
                    clamped[i] = true
                    newlyClamped = true
                }
            }
            if !newlyClamped { break }
        }
        return (0..<n).map { i in clamped[i] ? minWidths[i] : max(minWidths[i], ownWidths[i] * k) }
    }

    /// Shrinks columns that exceed `tableWidth` (`A245` P5): the last column gives up its air first,
    /// then the other columns give up air in proportion down to their minimums, and only then does the table scroll.
    fileprivate static func shrinkToFitWindow(
        baseWidths: [CGFloat],
        minWidths: [CGFloat],
        tableWidth: CGFloat
    ) -> [CGFloat] {
        let n = baseWidths.count
        guard n > 0 else { return [] }
        var widths = (0..<n).map { max(minWidths[$0], baseWidths[$0]) }
        let total = widths.reduce(CGFloat(0), +)
        guard total > tableWidth + 0.01 else { return widths }

        let excess = total - tableWidth
        let lastIdx = n - 1
        let lastAir = max(0, widths[lastIdx] - minWidths[lastIdx])
        let lastGive = min(excess, lastAir)
        widths[lastIdx] -= lastGive
        let remainingExcess = excess - lastGive
        guard remainingExcess > 0.01, n > 1 else { return widths }

        let otherOwn = Array(widths[0..<lastIdx])
        let otherMin = Array(minWidths[0..<lastIdx])
        let targetOther = max(otherMin.reduce(CGFloat(0), +), tableWidth - widths[lastIdx])
        let shrunkOther = solveProportionalWidths(
            ownWidths: otherOwn,
            minWidths: otherMin,
            targetTotal: targetOther,
            allowShrinkBelowOne: true
        )
        for i in 0..<lastIdx {
            widths[i] = shrunkOther[i]
        }
        return widths
    }

    /// Minimum width of the Symbol column (`A245` P1): widest row's name, tags (`Halted`, `Adj`, `Delayed`, date),
    /// and whole order/exercise mark using `symbolLine1Width`. Any single row needing > 60 % of `tableWidth` is excluded
    /// so it may wrap to line 2 without starving the rest of the table.
    private func positionSymbolMinimumWidth(
        header: PortfolioPositionsHeaderCellViewModel,
        tableWidth: CGFloat
    ) -> CGFloat {
        let sortedHeadFont = PortfolioStickyHeaderView.sortedHeadFont("", width: 0)
        let headerMin = ceil(KeelTypography.measureSingleLine(header.label, font: sortedHeadFont).width) + 18
        let maxAllowed = tableWidth * 0.60
        var rowMin: CGFloat = 64
        for row in portfolioViewModel.positionsTab.rows {
            switch row.kind {
            case .position, .draft, .loneWorkingOrder, .groupSubtotal:
                break
            case .sectionHeader, .orderSentenceSubrow, .totalFooter:
                continue
            }
            let title = row.symbolTitleForms.first ?? row.symbolTitle
            let tags = PortfolioCanvasNSTableView.allLine1Tags(of: row, owner: self)
            let chip = PortfolioCanvasNSTableView.orderChip(of: row)
            let need = PortfolioCanvasNSTableView.symbolLine1Width(for: row, title: title, tags: tags, chip: chip)
            if need <= maxAllowed {
                rowMin = max(rowMin, need)
            } else {
                let shortest = row.symbolTitleForms.last ?? row.symbolTitle
                let shortNeed = PortfolioCanvasNSTableView.symbolLine1Width(for: row, title: shortest, tags: [], chip: nil)
                if shortNeed <= maxAllowed {
                    rowMin = max(rowMin, shortNeed)
                }
            }
        }
        return max(headerMin, rowMin)
    }

    /// True minimum width (`need_i`, head including sort arrow + figures; Symbol includes name, tags, and whole mark)
    /// for each visible Positions column (`A241` P2, `A245` P1, `A198`).
    private func positionColumnMinimumWidths(
        allHeaders: [PortfolioPositionsHeaderCellViewModel],
        chosenIndices: [Int],
        figureRooms: (widths: [String: CGFloat], decimals: [String: Int]),
        isWideLayout: Bool,
        tableWidth: CGFloat
    ) -> [CGFloat] {
        let vm = portfolioViewModel
        let sortedHeadFont = PortfolioStickyHeaderView.sortedHeadFont("", width: 0)
        let numFont = KeelTypography.figures(ofSize: 13)
        let textFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        var mins: [CGFloat] = []
        mins.reserveCapacity(chosenIndices.count)

        for origIdx in chosenIndices {
            let h = allHeaders[origIdx]
            if origIdx == 0 {
                mins.append(positionSymbolMinimumWidth(header: h, tableWidth: tableWidth))
                continue
            }
            let headerMin = ceil(KeelTypography.measureSingleLine(h.label, font: sortedHeadFont).width) + 18
            if h.columnId == .name {
                mins.append(max(64, headerMin))
                continue
            }
            let cellIdx = origIdx - 1
            var cellMin: CGFloat = (h.columnId == .unrealized) ? 0 : (figureRooms.widths[h.id] ?? 0)
            if h.columnId == .unrealized {
                let unr = unrealizedRoom(allHeaders, dropPercent: positionsDropPercent, fontSize: 11)
                let hw = positionsDropPercent ? priceHighWater.unrWidthWithoutPercent : priceHighWater.unrWidthWithPercent
                cellMin = max(unr, hw)
            } else if !isWideLayout, h.columnId == .dayPnL || h.columnId == .marketValue {
                let colRoom = columnRoom(allHeaders, for: h.columnId ?? .dayPnL, fontSize: 11)
                cellMin = max(cellMin, colRoom)
            } else {
                var texts: [String] = []
                texts.reserveCapacity(vm.positionsTab.rows.count + 1)
                for row in vm.positionsTab.rows where row.cells.indices.contains(cellIdx) {
                    let cell = row.cells[cellIdx]
                    guard !cell.text.isEmpty else { continue }
                    let display = cell.text == KeelFormat.emDash ? "\u{2013}" : cell.extraLegCountBadge.map { "\(cell.text) \($0)" } ?? cell.text
                    texts.append(display)
                }
                if h.columnId == .dayPnL || h.columnId == .marketValue,
                   vm.positionsTab.totalFooterRow.cells.indices.contains(cellIdx),
                   !vm.positionsTab.totalFooterRow.cells[cellIdx].text.isEmpty {
                    texts.append(vm.positionsTab.totalFooterRow.cells[cellIdx].text)
                }
                let usesFigures = h.isNumeric && !(h.columnId.map(Self.dateColumns.contains) ?? false)
                let measureFont = usesFigures ? numFont : textFont
                if isPriceColumn(h), h.editableColumn != .quantity {
                    let most = figureRooms.decimals[h.id] ?? Self.priceDecimals(texts)
                    if most > 0 {
                        cellMin = max(cellMin, Self.priceRoom(texts, decimals: most))
                    }
                }
                let pad: CGFloat = usesFigures ? 12 : 10
                for text in Set(texts) {
                    let measured = ceil(KeelTypography.measureSingleLine(text, font: measureFont).width) + pad
                    cellMin = max(cellMin, usesFigures ? measured : min(260, measured))
                }
            }
            mins.append(max(headerMin, cellMin))
        }
        return mins
    }

    /// Reclassifies per-row option short-name forms and line-2 required tags for the current `positionsTracks[0].width`.
    fileprivate func classifyPositionOptionFormsAndOverflowTags() {
        positionsOptionNameForm = 0
        positionsRowNameForms = [:]
        positionsRowDateOnLine2 = []
        positionsRowTagsOnLine2 = [:]
        let vm = portfolioViewModel
        guard let symTrack = positionsTracks.first, !vm.positionsTab.rows.isEmpty else { return }

        func requiredNameLineWidth(_ row: PortfolioPositionsTableRowViewModel, form: Int) -> CGFloat {
            let title = row.symbolTitleForms.indices.contains(form) ? row.symbolTitleForms[form] : row.symbolTitle
            let font = PortfolioCanvasNSTableView.nameFont(of: row)
            var w = ceil(KeelTypography.measureSingleLine(title, font: font).width)
            let reqTags = PortfolioCanvasNSTableView.requiredLine1Tags(of: row, owner: self)
            if !reqTags.isEmpty {
                w += 6
                for (i, tag) in reqTags.enumerated() {
                    w += KeelTagView.measuredSize(for: tag).width + (i > 0 ? 4 : 0)
                }
            }
            return w
        }

        let room = max(20, symTrack.width - 8)
        let indexedOptionRows: [(Int, PortfolioPositionsTableRowViewModel)] = vm.positionsTab.rows.enumerated().compactMap { idx, row in
            (row.kind == .position && row.symbolTitleForms.count > 1) ? (idx, row) : nil
        }
        let allFitForm0 = vm.positionsTab.rows.allSatisfy { row in
            row.kind != .position || requiredNameLineWidth(row, form: 0) <= room
        }
        guard !allFitForm0 else { return }

        var fittingForm2: [PortfolioPositionsTableRowViewModel] = []
        var form3Overrides: [Int: Int] = [:]
        var line2Dates: Set<Int> = []
        for (idx, row) in indexedOptionRows {
            if requiredNameLineWidth(row, form: 2) <= room {
                fittingForm2.append(row)
            } else {
                form3Overrides[idx] = 3
                if row.optionMustKeepDate {
                    line2Dates.insert(idx)
                }
            }
        }
        var chosenForm = 2
        if !fittingForm2.isEmpty {
            for candidate in 0...2 {
                if fittingForm2.allSatisfy({ requiredNameLineWidth($0, form: candidate) <= room }) {
                    chosenForm = candidate
                    break
                }
            }
        }
        positionsOptionNameForm = chosenForm
        positionsRowNameForms = form3Overrides
        positionsRowDateOnLine2 = line2Dates

        for (idx, row) in vm.positionsTab.rows.enumerated() where row.kind == .position {
            let reqTags = PortfolioCanvasNSTableView.requiredLine1Tags(of: row, owner: self)
            guard !reqTags.isEmpty else { continue }
            let form = positionsRowNameForms[idx] ?? (row.symbolTitleForms.count > 1 ? positionsOptionNameForm : 0)
            let title = row.symbolTitleForms.indices.contains(form) ? row.symbolTitleForms[form] : row.symbolTitle
            let font = PortfolioCanvasNSTableView.nameFont(of: row)
            var x = ceil(KeelTypography.measureSingleLine(title, font: font).width) + 6
            var overflow: [KeelTagModel] = []
            for tag in reqTags {
                let tw = KeelTagView.measuredSize(for: tag).width
                if overflow.isEmpty && x + tw <= room {
                    x += tw + 4
                } else {
                    overflow.append(tag)
                }
            }
            if !overflow.isEmpty {
                positionsRowTagsOnLine2[idx] = overflow
            }
        }
    }

    /// Fast O(n) in-place track update during an interactive column-edge resize drag (`A241` P2, `A245` P2–P3).
    fileprivate func applyInteractiveColumnResizeWidths(_ widths: [CGFloat], changedSymbolWidth: Bool) {
        guard widths.count == positionsTracks.count else { return }
        let availW = max(320, positionsScrollView.frame.width > 0 ? positionsScrollView.contentSize.width : max(200, bounds.width - 28))
        var x: CGFloat = 4
        for i in positionsTracks.indices {
            positionsTracks[i].x = x
            positionsTracks[i].width = widths[i]
            x += widths[i]
            if i < positionsTableView.tableColumns.count {
                positionsTableView.tableColumns[i].width = widths[i]
            }
        }
        let headers = portfolioViewModel.positionsTab.headers
        for i in positionsTracks.indices where i < positionsFittedColumnIndices.count {
            let origIdx = positionsFittedColumnIndices[i]
            if origIdx < headers.count {
                positionsTracks[i].hasResizeGrip = headers[origIdx].hasResizeGrip
            }
        }
        // Keep scroll origin steady during an interactive drag on a horizontally scrolled table.
        let minContentW: CGFloat = (activeColumnResize?.startScrollX ?? 0) > 0
            ? max(availW, (activeColumnResize?.startScrollX ?? 0) + availW)
            : availW
        let nextContentW = max(minContentW, x + 4)
        let contentChanged = abs(nextContentW - positionsContentWidth) > 0.1
        positionsContentWidth = nextContentW
        positionsTableView.contentWidth = nextContentW
        if changedSymbolWidth {
            classifyPositionOptionFormsAndOverflowTags()
            if syncTwoLineRowHeights() && bounds.width > 0 && bounds.height > 0 {
                sizeTables()
            } else if contentChanged && bounds.width > 0 && bounds.height > 0 {
                positionsTableView.frame.size.width = nextContentW
            }
        } else if contentChanged && bounds.width > 0 && bounds.height > 0 {
            positionsTableView.frame.size.width = nextContentW
        }
        rebuildPositionsTrackCapacities()
        stickyHeaderView.needsDisplay = true
        positionsTableView.needsDisplay = true
        stickyFooterView.needsDisplay = true
    }

    /// Converts displayed widths at the end of a drag into own-width units (`A241` P3, `A245` P4).
    /// When `leavesRoom` is true (or overflowing), stores exact displayed widths; when filled (`leavesRoom == false`),
    /// divides by `k0 >= 1` so `width = max(need, own * k)` reproduces them identically and grows proportionally in wider windows.
    fileprivate func storedOwnWidthsForCommit(
        columnIds: [PortfolioColumnId],
        displayedWidths: [CGFloat],
        tableWidth: CGFloat,
        leavesRoom: Bool
    ) -> [PortfolioColumnId: Double] {
        guard columnIds.count == displayedWidths.count, !columnIds.isEmpty else { return [:] }
        if leavesRoom {
            var out: [PortfolioColumnId: Double] = [:]
            out.reserveCapacity(columnIds.count)
            for (cid, w) in zip(columnIds, displayedWidths) {
                out[cid] = Double(w)
            }
            return out
        }
        let sumDisplayed = displayedWidths.reduce(CGFloat(0), +)
        let symRoom: CGFloat = localizer.language == .english ? 0 : 18
        let sumDefault = columnIds.reduce(CGFloat(0)) { acc, cid in
            acc + KeelTypography.columnWidth(CGFloat(cid.defaultWidth) + (cid == .symbol ? symRoom : 0))
        }
        let maxSafeK0 = displayedWidths.map { $0 / CGFloat(PortfolioColumnId.minColumnWidth) }.min() ?? 1.0
        let k0: CGFloat = (sumDisplayed <= tableWidth + 0.5)
            ? min(maxSafeK0, max(1.0, tableWidth / max(1, sumDefault)))
            : 1.0
        var out: [PortfolioColumnId: Double] = [:]
        out.reserveCapacity(columnIds.count)
        for (cid, w) in zip(columnIds, displayedWidths) {
            out[cid] = Double(w / k0)
        }
        return out
    }

    /// Shares `spare = tableWidth - sum(widths)` proportionally across eligible columns (Orders, Filled, Cancelled).
    private static func distributeSpareWidth(
        tracks: inout [ResolvedTrack],
        tableWidth: CGFloat,
        fixedIndices: Set<Int>,
        allCustom: Bool
    ) {
        let total = tracks.reduce(CGFloat(0)) { $0 + $1.width }
        let spare = tableWidth - total
        guard spare > 0.01, !tracks.isEmpty else { return }
        let eligible: [Int]
        if fixedIndices.isEmpty || (allCustom && fixedIndices.count == tracks.count) {
            eligible = Array(tracks.indices)
        } else {
            eligible = tracks.indices.filter { !fixedIndices.contains($0) }
        }
        guard !eligible.isEmpty else { return }
        let baseSum = eligible.reduce(CGFloat(0)) { $0 + tracks[$1].width }
        guard baseSum > 0 else { return }
        for idx in eligible {
            tracks[idx].width += spare * (tracks[idx].width / baseSum)
        }
        var x: CGFloat = 4
        for idx in tracks.indices {
            tracks[idx].x = x
            x += tracks[idx].width
        }
    }

    private func rebuildColumnTracks(isPriceTriggered: Bool = false) {
        let innerW = max(200, bounds.width - 28)
        // What the scroll bar leaves free, where macOS always shows one.
        let availW = max(320, activeScrollView.frame.width > 0 ? activeScrollView.contentSize.width : innerW)
        let tableW = availW - 8
        // The name of an option contract is longer in Chinese.
        let contractNameRoom: CGFloat = localizer.language == .english ? 0 : 14
        let vm = portfolioViewModel

        // 1. Positions column tracks (`A225`, `ROW-BUTTONS.md` §6):
        // - Zero room reserved for row buttons: the buttons of the row under the pointer stand over its last columns.
        // - Optional columns drop in `PortfolioColumnId.firstToLeave` order based on columns alone.
        // - Spare width is shared proportionally across non-custom columns (or all columns if every column is custom).
        let allHeaders = vm.positionsTab.headers
        let isWhatIf = vm.accountHeader.whatIf.isOpen
        let isWidePositions = isPositionsWide
        var chosenIndices = Array(allHeaders.indices)
        let quantityKey = allHeaders.first { $0.columnId == .quantity || $0.id == "pf-th-qty" }?.id
        let positionsRoom = quantityRoom(vm.positionsTab.rows.compactMap { row in
            row.cells.first { $0.columnKey == quantityKey || $0.columnKey == PortfolioColumnId.quantity.rawValue }?.text
        }, includeLongWhole: !isWidePositions)
        var figureRooms = positionFigureRooms(isWideLayout: isWidePositions)
        if let quantityKey {
            figureRooms.widths[quantityKey] = isWidePositions
                ? positionsRoom
                : max(figureRooms.widths[quantityKey] ?? 0, positionsRoom)
        }
        positionsDropPercent = false

        var widthOverrides: [String: CGFloat] = [:]
        let headFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
        let hasAnyCustomWidth = allHeaders.contains(where: \.hasCustomWidth)
        let symbolNeed: CGFloat = allHeaders.first.map {
            positionSymbolMinimumWidth(header: $0, tableWidth: tableW)
        } ?? 64

        if !allHeaders.isEmpty && (vm.positionsTab.hasDefaultColumns || isWhatIf) {
            let unrH = allHeaders.first(where: { $0.columnId == .unrealized })
            let unrNeedFull = max(unrealizedRoom(allHeaders, dropPercent: false, fontSize: 11), priceHighWater.unrWidthWithPercent)
            let dayNeed = dayPnLRoom(allHeaders, fontSize: 11)
            if !isWhatIf, priceHighWater.dropPercent, let unrH, !unrH.hasCustomWidth {
                positionsDropPercent = true
                widthOverrides[unrH.id] = max(
                    KeelTypography.columnWidth(92),
                    unrealizedRoom(allHeaders, dropPercent: true, fontSize: 11),
                    priceHighWater.unrWidthWithoutPercent
                )
            } else if let unrH, !unrH.hasCustomWidth, unrNeedFull > KeelTypography.columnWidth(CGFloat(unrH.width)) {
                figureRooms.widths[unrH.id] = max(figureRooms.widths[unrH.id] ?? 0, unrNeedFull)
            }
            if let dayH = allHeaders.first(where: { $0.columnId == .dayPnL }), !dayH.hasCustomWidth,
               dayNeed > KeelTypography.columnWidth(CGFloat(dayH.width)) {
                figureRooms.widths[dayH.id] = max(figureRooms.widths[dayH.id] ?? 0, dayNeed)
            }
            // Decide which default columns fit in `tableW` using default widths + Symbol's mark need (`A241`, `A245` P1),
            // so dragging a column wider at 1440/1280 neither pops dropped columns back in nor drops user-sized columns.
            func defaultColWidth(_ h: PortfolioPositionsHeaderCellViewModel) -> CGFloat {
                if let ov = widthOverrides[h.id] { return ov }
                let baseW: CGFloat
                if let cid = h.columnId {
                    let symExtra: CGFloat = (cid == .symbol && localizer.language != .english) ? 18 : 0
                    baseW = KeelTypography.columnWidth(CGFloat(cid.defaultWidth) + symExtra)
                } else {
                    baseW = KeelTypography.columnWidth(CGFloat(h.width))
                }
                if h.isPinnedFirst {
                    return max(baseW, symbolNeed)
                }
                return max(baseW, figureRooms.widths[h.id] ?? 0)
            }
            func colsSum() -> CGFloat { chosenIndices.reduce(0) { $0 + defaultColWidth(allHeaders[$1]) } }

            // Step 1: Drop optional columns in `PortfolioColumnId.firstToLeave` order based on columns alone (`A225`, `A245` P1).
            // A column with a width of its own gives up its air first (P5) and leaves only where even the least widths do not fit (step 1b).
            var anyLeftByDefault = false
            if !isWhatIf {
                for leaving in PortfolioColumnId.firstToLeave where colsSum() > tableW {
                    guard let index = allHeaders.firstIndex(where: { $0.columnId == leaving }),
                          !allHeaders[index].hasCustomWidth else { continue }
                    chosenIndices.removeAll { $0 == index }
                    anyLeftByDefault = true
                }
            }

            // Step 1b: the same order for columns with widths of their own, by what they need at least. That does not change while an edge is
            // dragged, so no column comes or goes with a drag; the table scrolls only when the core columns alone do not fit.
            if !isWhatIf, hasAnyCustomWidth {
                func leastWidths() -> [Int: CGFloat] {
                    let least = positionColumnMinimumWidths(
                        allHeaders: allHeaders, chosenIndices: chosenIndices, figureRooms: figureRooms,
                        isWideLayout: isWidePositions, tableWidth: tableW
                    )
                    return Dictionary(uniqueKeysWithValues: zip(chosenIndices, least))
                }
                var least = leastWidths()
                func leastSum() -> CGFloat { chosenIndices.reduce(0) { $0 + (least[$1] ?? 0) } }
                func leave(_ column: PortfolioColumnId) {
                    guard let index = allHeaders.firstIndex(where: { $0.columnId == column }), allHeaders[index].hasCustomWidth else { return }
                    chosenIndices.removeAll { $0 == index }
                }
                for leaving in PortfolioColumnId.firstToLeave where leastSum() > tableW { leave(leaving) }
                if leastSum() > tableW, !positionsDropPercent {
                    positionsDropPercent = true
                    least = leastWidths()
                }
                for leaving in [PortfolioColumnId.averageCost, .dayPnL] where leastSum() > tableW { leave(leaving) }
            }
            // After a drag in a window where columns had left by their default widths, the percent stays away as before the drag.
            let percentFollowsDefaults = !(unrH?.hasCustomWidth ?? false) || anyLeftByDefault

            // Step 2: Only if remaining core columns ALONE exceed `tableW` (narrow window, large text, or What-If):
            // drop `%` on Unrl. P&L if expanded, then Avg cost / Day P&L, before trimming Symbol (never below `symbolNeed`).
            if !isWhatIf, !positionsDropPercent, colsSum() > tableW,
               let unrH, percentFollowsDefaults, unrNeedFull > KeelTypography.columnWidth(CGFloat(unrH.columnId?.defaultWidth ?? unrH.width)) {
                positionsDropPercent = true
                widthOverrides[unrH.id] = max(
                    KeelTypography.columnWidth(92),
                    unrealizedRoom(allHeaders, dropPercent: true, fontSize: 11),
                    priceHighWater.unrWidthWithoutPercent
                )
            }
            // The extra room of a Chinese contract name gives way before a column does, but never below `symbolNeed`.
            if colsSum() > tableW, let symH = allHeaders.first, !symH.hasCustomWidth {
                let curSym = defaultColWidth(symH)
                let softMinSym = max(symbolNeed, KeelTypography.columnWidth(localizer.language == .english ? 162 : 152))
                if curSym > softMinSym {
                    widthOverrides[symH.id] = max(softMinSym, curSym - (colsSum() - tableW))
                }
            }
            let coreDropOrder: [String] = isWhatIf
                ? ["pf-th-share", "pf-th-spx"]
                : [PortfolioColumnId.averageCost.rawValue, PortfolioColumnId.dayPnL.rawValue]
            for leavingKey in coreDropOrder where colsSum() > tableW {
                if let idx = chosenIndices.first(where: {
                    let h = allHeaders[$0]
                    return (isWhatIf || !h.hasCustomWidth) && (h.id == leavingKey || h.columnId?.rawValue == leavingKey)
                }) {
                    chosenIndices.removeAll { $0 == idx }
                }
            }
            if colsSum() > tableW, let symH = allHeaders.first, !symH.hasCustomWidth {
                let curSym = defaultColWidth(symH)
                let minSym = max(symbolNeed, KeelTypography.columnWidth(130))
                if curSym > minSym {
                    widthOverrides[symH.id] = max(minSym, curSym - (colsSum() - tableW))
                }
            }
            if !isWhatIf, !positionsDropPercent, colsSum() > tableW, let unrH, percentFollowsDefaults {
                positionsDropPercent = true
                widthOverrides[unrH.id] = max(
                    KeelTypography.columnWidth(92),
                    unrealizedRoom(allHeaders, dropPercent: true, fontSize: 11),
                    priceHighWater.unrWidthWithoutPercent
                )
            }
            if colsSum() > tableW, let symH = allHeaders.first, !symH.hasCustomWidth {
                let curSym = defaultColWidth(symH)
                let floorSym = max(symbolNeed, 64)
                if curSym > floorSym {
                    widthOverrides[symH.id] = max(floorSym, curSym - (colsSum() - tableW))
                }
            }
        }
        positionsFittedColumnIndices = chosenIndices

        let computedMinWidths = positionColumnMinimumWidths(
            allHeaders: allHeaders,
            chosenIndices: chosenIndices,
            figureRooms: figureRooms,
            isWideLayout: isWidePositions,
            tableWidth: tableW
        )
        var ownWidths: [CGFloat] = []
        ownWidths.reserveCapacity(chosenIndices.count)
        for idx in chosenIndices {
            let h = allHeaders[idx]
            if h.hasCustomWidth {
                ownWidths.append(CGFloat(h.width))
            } else if let ov = widthOverrides[h.id] {
                ownWidths.append(ov)
            } else {
                ownWidths.append(KeelTypography.columnWidth(CGFloat(h.width)))
            }
        }

        // Width resolution (`A241` P3, `A245` P4–P5):
        // - Active resize drag uses `active.currentWidths` directly.
        // - When `sum(max(need, own)) <= tableW`: keep exact `max(need, own)` if `leavesRoom` (leaving empty room at right),
        //   else fill `tableW` proportionally via `solveProportionalWidths`.
        // - When `sum(max(need, own)) > tableW`: unless pinned by an intentional overflow drag at this width or narrower,
        //   shrink the last column's air first, then others proportionally down to `need`, and only then scroll (`A245` P5).
        let solvedWidths: [CGFloat]
        if let active = activeColumnResize,
           active.hasExceededThreshold,
           chosenIndices.compactMap({ allHeaders[$0].columnId }) == active.columnIds,
           active.currentWidths.count == chosenIndices.count {
            solvedWidths = active.currentWidths
        } else {
            let baseWidths = zip(ownWidths, computedMinWidths).map(max)
            let baseSum = baseWidths.reduce(CGFloat(0), +)
            if baseSum <= tableW + 0.01 {
                if vm.positionsTab.leavesRoom && !isWhatIf {
                    solvedWidths = baseWidths
                } else {
                    solvedWidths = Self.solveProportionalWidths(
                        ownWidths: ownWidths,
                        minWidths: computedMinWidths,
                        targetTotal: tableW,
                        allowShrinkBelowOne: false
                    )
                }
            } else {
                let chosenCols = chosenIndices.compactMap { allHeaders[$0].columnId }
                let overflowKey = chosenCols.count == chosenIndices.count
                    ? PinnedOverflowKey(columns: chosenCols, widths: chosenIndices.map { allHeaders[$0].width })
                    : nil
                if let overflowKey, let commitW = pinnedOverflowTableWidths[overflowKey], tableW >= commitW - 0.5 {
                    solvedWidths = baseWidths
                } else {
                    solvedWidths = Self.shrinkToFitWindow(
                        baseWidths: baseWidths,
                        minWidths: computedMinWidths,
                        tableWidth: tableW
                    )
                }
            }
        }

        var posX: CGFloat = 4
        var pTracks: [ResolvedTrack] = []
        pTracks.reserveCapacity(chosenIndices.count)
        for (i, idx) in chosenIndices.enumerated() {
            let h = allHeaders[idx]
            let w = solvedWidths[i]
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
                    isMovable: h.isMovable,
                    hasResizeGrip: h.hasResizeGrip,
                    sortDirection: h.sortDirection,
                    isDragSource: h.isDragSource,
                    tooltip: h.tooltip,
                    decimals: figureRooms.decimals[h.id] ?? 0
                )
            )
            posX += w
        }

        // Option short-name ladder & right-edge preservation (`A195` rounds 2 & 3):
        // Widening Symbol from slack runs ONLY on untouched default layouts (`!hasAnyCustomWidth`) so user-sized
        // columns never move by themselves (`A241` P3–P4). Form shortening & line-2 tags always run.
        positionsOptionNameForm = 0
        positionsRowNameForms = [:]
        positionsRowDateOnLine2 = []
        positionsRowTagsOnLine2 = [:]
        if !pTracks.isEmpty, !vm.positionsTab.rows.isEmpty {
            func requiredNameLineWidth(_ row: PortfolioPositionsTableRowViewModel, form: Int) -> CGFloat {
                let title = row.symbolTitleForms.indices.contains(form) ? row.symbolTitleForms[form] : row.symbolTitle
                let font = PortfolioCanvasNSTableView.nameFont(of: row)
                var w = ceil(KeelTypography.measureSingleLine(title, font: font).width)
                let reqTags = PortfolioCanvasNSTableView.requiredLine1Tags(of: row, owner: self)
                if !reqTags.isEmpty {
                    w += 6
                    for (i, tag) in reqTags.enumerated() {
                        w += KeelTagView.measuredSize(for: tag).width + (i > 0 ? 4 : 0)
                    }
                }
                return w
            }

            let initialRoom = max(20, pTracks[0].width - 8)
            let indexedOptionRows: [(Int, PortfolioPositionsTableRowViewModel)] = vm.positionsTab.rows.enumerated().compactMap { idx, row in
                (row.kind == .position && row.symbolTitleForms.count > 1) ? (idx, row) : nil
            }
            let allFitForm0Initially = vm.positionsTab.rows.allSatisfy { row in
                row.kind != .position || requiredNameLineWidth(row, form: 0) <= initialRoom
            }

            if !allFitForm0Initially {
                let canWidenSymbol = !hasAnyCustomWidth && activeColumnResize == nil
                if canWidenSymbol {
                    let bodyNum = KeelTypography.figures(ofSize: 13)
                    let bodyTxt = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)
                    let smallNum = KeelTypography.figures(ofSize: 11)
                    let sortedHeadFont = PortfolioStickyHeaderView.sortedHeadFont("", width: 0)
                    var slackMins = pTracks.map(\.width)
                    for j in 1..<pTracks.count {
                        let tr = pTracks[j]
                        let origIdx = chosenIndices[j]
                        // Always reserve sort-arrow room so clicking a head to sort never alters column widths (`A241` P4).
                        var minW = ceil(KeelTypography.measureSingleLine(tr.title, font: sortedHeadFont).width) + 19
                        let usesShrink = tr.columnId == .unrealized || tr.columnId == .dayPnL || tr.columnId == .marketValue
                        let usesFigures = tr.isNumeric && !(tr.columnId.map(PortfolioTableView.dateColumns.contains) ?? false)
                        let cellFont = usesShrink ? smallNum : (usesFigures ? bodyNum : bodyTxt)
                        if origIdx > 0 {
                            let cellIdx = origIdx - 1
                            for row in vm.positionsTab.rows where row.cells.indices.contains(cellIdx) {
                                let cell = row.cells[cellIdx]
                                guard !cell.text.isEmpty else { continue }
                                let isUnr = cell.columnKey == PortfolioColumnId.unrealized.rawValue
                                let cellText = isUnr && positionsDropPercent && row.kind != .groupSubtotal
                                    ? cell.text.components(separatedBy: " ")[0]
                                    : cell.text
                                let display = cell.text == KeelFormat.emDash ? "\u{2013}" : cell.extraLegCountBadge.map { "\(cellText) \($0)" } ?? cellText
                                let inset = Self.pointInset(cellText, in: tr, font: cellFont)
                                minW = max(minW, ceil(KeelTypography.measureSingleLine(display, font: cellFont).width) + inset + 8)
                            }
                        }
                        let hwMin: CGFloat
                        if tr.columnId == .unrealized {
                            hwMin = positionsDropPercent ? priceHighWater.unrWidthWithoutPercent : priceHighWater.unrWidthWithPercent
                        } else if tr.columnId != .quantity {
                            hwMin = priceHighWater.columnWidths[tr.id] ?? 0
                        } else {
                            hwMin = 0
                        }
                        slackMins[j] = min(tr.width, max(ceil(minW), max(hwMin, computedMinWidths[j])))
                    }

                    func remainingSlack() -> CGFloat {
                        var total: CGFloat = 0
                        for j in 1..<pTracks.count { total += max(0, pTracks[j].width - slackMins[j]) }
                        return total
                    }

                    @discardableResult
                    func widenSymbolFromSlack(to targetWidth: CGFloat) -> Bool {
                        var need = ceil(targetWidth - pTracks[0].width)
                        guard need > 0 else { return false }
                        var widened = false
                        while need > 0 {
                            var bestIdx = -1
                            var bestSlack: CGFloat = 0
                            for j in 1..<pTracks.count {
                                let slack = pTracks[j].width - slackMins[j]
                                if slack > bestSlack + 0.25 {
                                    bestSlack = slack
                                    bestIdx = j
                                }
                            }
                            guard bestIdx >= 1 else { break }
                            let step = min(need, 1)
                            pTracks[bestIdx].width -= step
                            pTracks[0].width += step
                            need -= step
                            widened = true
                        }
                        return widened
                    }

                    let maxPossibleRoom = max(20, pTracks[0].width + remainingSlack() - 8)
                    var dateTargetSymW = pTracks[0].width
                    for (_, row) in indexedOptionRows where row.optionMustKeepDate {
                        let req2 = requiredNameLineWidth(row, form: 2)
                        if req2 > pTracks[0].width - 8 && req2 <= maxPossibleRoom {
                            dateTargetSymW = max(dateTargetSymW, req2 + 8)
                        }
                    }
                    _ = widenSymbolFromSlack(to: dateTargetSymW)

                    positionsTracks = pTracks
                    classifyPositionOptionFormsAndOverflowTags()

                    var maxReq: CGFloat = 0
                    for (idx, row) in vm.positionsTab.rows.enumerated() where row.kind == .position {
                        let form = positionsRowNameForms[idx] ?? (row.symbolTitleForms.count > 1 ? positionsOptionNameForm : 0)
                        maxReq = max(maxReq, requiredNameLineWidth(row, form: form))
                    }
                    if widenSymbolFromSlack(to: maxReq + 8) {
                        positionsTracks = pTracks
                        classifyPositionOptionFormsAndOverflowTags()
                    }
                } else {
                    positionsTracks = pTracks
                    classifyPositionOptionFormsAndOverflowTags()
                }

                posX = 4
                for k in pTracks.indices {
                    pTracks[k].x = posX
                    posX += pTracks[k].width
                }
            }
        }

        // Every Positions column (including the last) has a resize grip (`A245` P3).
        for i in pTracks.indices {
            pTracks[i].hasResizeGrip = allHeaders[chosenIndices[i]].hasResizeGrip
        }

        positionsTracks = pTracks
        positionsMinWidths = computedMinWidths
        positionsTableWidth = tableW
        if isPriceTriggered {
            for tr in pTracks.dropFirst() where tr.columnId != .quantity {
                if tr.columnId == .unrealized {
                    if positionsDropPercent {
                        priceHighWater.unrWidthWithoutPercent = max(priceHighWater.unrWidthWithoutPercent, tr.width)
                    } else {
                        priceHighWater.unrWidthWithPercent = max(priceHighWater.unrWidthWithPercent, tr.width)
                    }
                } else {
                    priceHighWater.columnWidths[tr.id] = max(priceHighWater.columnWidths[tr.id] ?? 0, tr.width)
                }
                if tr.decimals > 0 {
                    priceHighWater.columnDecimals[tr.id] = max(priceHighWater.columnDecimals[tr.id] ?? 0, tr.decimals)
                }
            }
            if positionsDropPercent {
                priceHighWater.dropPercent = true
            }
        }
        positionsContentWidth = max(availW, posX + 4)
        positionsTableView.contentWidth = positionsContentWidth
        rebuildPositionsTrackCapacities()

        // 2. Orders column tracks (`ROW-BUTTONS.md` §6: 124, 48, 46, 64, 100, 36, 44, 252, 74; zero button reserve)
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

        let tifW: CGFloat = localizer.language == .english ? 36 : 48
        let hoursW: CGFloat = 44
        let timeHeadTitle = vm.ordersTab.doneTodayRows.isEmpty ? "" : localizer.timeColumnHeaderInParens
        let timeHeadFont = KeelTypography.font(.subheadline, tabularDigits: false)
        let timeValueFont = KeelTypography.figures(ofSize: 13)
        let ordersTimeBase: CGFloat = switch localizer.clock.widthTier {
        case .newYork: 74
        case .wide: 96
        case .long: 112
        }
        var ordersTimeW = KeelTypography.columnWidth(ordersTimeBase)
        if !timeHeadTitle.isEmpty {
            ordersTimeW = max(ordersTimeW, ceil(KeelTypography.measureSingleLine(timeHeadTitle, font: timeHeadFont).width) + 10)
        }
        if !localizer.clock.isNewYork {
            let ordersTimeSample = localizer.widest12HourTimeSample(withSeconds: false, withWeekday: true)
            ordersTimeW = max(ordersTimeW, ceil(KeelTypography.measureSingleLine(ordersTimeSample, font: timeValueFont).width) + 10)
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
        let ordersLayout = orderColumnsLayout(
            in: tableW,
            tifWidth: KeelTypography.columnWidth(tifW),
            hoursWidth: KeelTypography.columnWidth(hoursW),
            timeWidth: ordersTimeW
        )
        addSimpleTrack(to: &oTracks, x: &ox, id: "ord", title: localizer.string("portfolio.col.order"), width: ordersLayout.columns.order)
        addSimpleTrack(to: &oTracks, x: &ox, id: "sym", title: localizer.string("portfolio.col.symbol"), width: ordersLayout.columns.symbol)
        addSimpleTrack(to: &oTracks, x: &ox, id: "qty", title: localizer.string("portfolio.col.qty"), width: ordersLayout.columns.quantity, numeric: true)
        if ordersLayout.columns.price > 0 {
            addSimpleTrack(to: &oTracks, x: &ox, id: "px", title: localizer.string("portfolio.col.price"), width: ordersLayout.columns.price, numeric: true, decimals: Self.priceDecimals(orderPrices))
        }
        if ordersLayout.columns.showsDistance {
            addSimpleTrack(to: &oTracks, x: &ox, id: "dist", title: localizer.string("portfolio.col.distance"), width: ordersLayout.columns.distance)
        }
        if ordersLayout.columns.showsTimes {
            addSimpleTrack(to: &oTracks, x: &ox, id: "tif", title: localizer.string("portfolio.col.tif"), width: KeelTypography.columnWidth(tifW))
            addSimpleTrack(to: &oTracks, x: &ox, id: "hrs", title: localizer.string("portfolio.col.hours"), width: KeelTypography.columnWidth(hoursW))
        }
        addSimpleTrack(to: &oTracks, x: &ox, id: "state", title: localizer.string("portfolio.col.state"), width: ordersLayout.columns.last)
        if ordersLayout.showsTime {
            // T23: working orders have no placedAt; Done today rows display their finished time here.
            addSimpleTrack(to: &oTracks, x: &ox, id: "time", title: timeHeadTitle, width: ordersTimeW)
        }
        Self.distributeSpareWidth(tracks: &oTracks, tableWidth: tableW, fixedIndices: [], allCustom: false)
        ordersTracks = oTracks
        if let distTrack = oTracks.first(where: { $0.id == "dist" }) {
            ordersDistanceTrackAvailW = max(0, distTrack.width - 8)
            ordersDistanceMaxUtf8Count = vm.ordersTab.workingRows.map(\.distanceText.utf8.count).max() ?? 0
            if isPriceTriggered {
                priceHighWater.ordersDistanceWidth = max(priceHighWater.ordersDistanceWidth, distTrack.width)
            }
        } else {
            ordersDistanceTrackAvailW = 0
            ordersDistanceMaxUtf8Count = 0
        }

        // 3. Filled column tracks (`ROW-BUTTONS.md` §6: 90, 156, 60, 54, 76, 118, 92, 96; zero button reserve)
        var fTracks: [ResolvedTrack] = []
        var fx: CGFloat = 4
        let filledRows = vm.filledTab.daySections.flatMap(\.rows)
        let filledRoom = quantityRoom(filledRows.map(\.quantityText), includeLongWhole: !isWidePositions)
        let filledPrices = filledRows.map(\.priceText)
        let filledDecimals = Self.priceDecimals(filledPrices)
        let filledTimeHeadTitle = localizer.timeColumnHeaderInParens

        let numFont = KeelTypography.figures(ofSize: 13)
        let num11 = KeelTypography.figures(ofSize: 11)
        let boldFont = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: false)
        let bodyFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        func minFilledCol(_ texts: [String], headTitle: String, font: NSFont, textPad: CGFloat = 8, headPad: CGFloat = 9) -> CGFloat {
            let hW = KeelTypography.measureSingleLine(headTitle, font: headFont).width + headPad
            let tW = (texts.map { KeelTypography.measureSingleLine($0, font: font).width }.max() ?? 0) + textPad
            return ceil(max(hW, tW))
        }

        let filledTimeBase: CGFloat = switch localizer.clock.widthTier {
        case .newYork: 90
        case .wide: 118
        case .long: 128
        }
        let nonNYFilledSampleW: CGFloat = localizer.clock.isNewYork
            ? 0
            : max(
                ceil(KeelTypography.measureSingleLine(filledTimeHeadTitle, font: timeHeadFont).width) + 12,
                ceil(KeelTypography.measureSingleLine(localizer.widest12HourTimeSample(withSeconds: false, withWeekday: true), font: timeValueFont).width) + 12
            )

        let minTime = max(minFilledCol(filledRows.map(\.timeLabel), headTitle: filledTimeHeadTitle, font: numFont), nonNYFilledSampleW)
        let minSym = minFilledCol(filledRows.map(\.instrumentLabel), headTitle: localizer.string("portfolio.col.symbol"), font: boldFont)
        let minSide = minFilledCol(filledRows.map(\.sideWord), headTitle: localizer.string("portfolio.col.side"), font: bodyFont, textPad: 6, headPad: 8)
        let minQty = max(minFilledCol(filledRows.map(\.quantityText), headTitle: localizer.string("portfolio.col.qty"), font: numFont), filledRoom)
        let minPx = max(minFilledCol(filledPrices, headTitle: localizer.string("portfolio.col.price"), font: numFont), Self.priceRoom(filledPrices))
        let minVenue = minFilledCol(filledRows.map(\.sessionAndVenueText), headTitle: localizer.string("portfolio.col.sessionAndVenue"), font: bodyFont)
        let minComm = minFilledCol(filledRows.map(\.commissionText), headTitle: localizer.string("portfolio.col.commission"), font: numFont)
        let minReal = max(minFilledCol(filledRows.map(\.realizedPnLText), headTitle: localizer.string("portfolio.col.realizedPnL"), font: num11), KeelTypography.columnWidth(70))

        let baseTime = max(KeelTypography.columnWidth(filledTimeBase), minTime)
        let baseSym = max(KeelTypography.columnWidth(156 + contractNameRoom), minSym)
        let baseSide = max(KeelTypography.columnWidth(60), minSide)
        let baseQty = max(KeelTypography.columnWidth(54), minQty)
        let basePx = max(KeelTypography.columnWidth(76), minPx)
        let baseVenue = max(KeelTypography.columnWidth(118), minVenue)
        let baseComm = max(KeelTypography.columnWidth(92), minComm)
        let baseReal = max(KeelTypography.columnWidth(96), minReal)
        let all8FilledSum = baseTime + baseSym + baseSide + baseQty + basePx + baseVenue + baseComm + baseReal

        if all8FilledSum <= tableW {
            addSimpleTrack(to: &fTracks, x: &fx, id: "time", title: filledTimeHeadTitle, width: baseTime)
            addSimpleTrack(to: &fTracks, x: &fx, id: "sym", title: localizer.string("portfolio.col.symbol"), width: baseSym)
            addSimpleTrack(to: &fTracks, x: &fx, id: "side", title: localizer.string("portfolio.col.side"), width: baseSide)
            addSimpleTrack(to: &fTracks, x: &fx, id: "qty", title: localizer.string("portfolio.col.qty"), width: baseQty, numeric: true)
            addSimpleTrack(to: &fTracks, x: &fx, id: "px", title: localizer.string("portfolio.col.price"), width: basePx, numeric: true, decimals: filledDecimals)
            addSimpleTrack(to: &fTracks, x: &fx, id: "venue", title: localizer.string("portfolio.col.sessionAndVenue"), width: baseVenue)
            addSimpleTrack(to: &fTracks, x: &fx, id: "comm", title: localizer.string("portfolio.col.commission"), width: baseComm, numeric: true)
            addSimpleTrack(to: &fTracks, x: &fx, id: "real", title: localizer.string("portfolio.col.realizedPnL"), width: baseReal, numeric: true)
        } else {
            // Drop `Session and venue` and `Commission`, keeping 6 core columns (`Time | Symbol | Side | Qty | Price | Realized P&L`).
            var fTime = baseTime
            var fSym = baseSym
            var fSide = baseSide
            var fQty = baseQty
            var fPx = basePx
            var fReal = baseReal
            var excess = (fTime + fSym + fSide + fQty + fPx + fReal) - tableW
            if excess > 0 {
                func trim(_ value: inout CGFloat, floor: CGFloat) {
                    guard excess > 0, value > floor else { return }
                    let cut = min(excess, value - floor)
                    value -= cut
                    excess -= cut
                }
                trim(&fSym, floor: minSym)
                trim(&fTime, floor: minTime)
                trim(&fPx, floor: minPx)
                trim(&fQty, floor: minQty)
                trim(&fSide, floor: minSide)
                trim(&fReal, floor: minReal)
                let symFloor = min(minSym, max(46, ceil(KeelTypography.measureSingleLine(localizer.string("portfolio.col.symbol"), font: headFont).width + 9)))
                trim(&fSym, floor: symFloor)
                if excess > 0 {
                    let timeFloor = ceil(KeelTypography.measureSingleLine(filledTimeHeadTitle, font: headFont).width + 8)
                    trim(&fTime, floor: min(fTime, max(54, timeFloor)))
                    trim(&fPx, floor: min(fPx, 48))
                    trim(&fQty, floor: min(fQty, 48))
                }
            }
            addSimpleTrack(to: &fTracks, x: &fx, id: "time", title: filledTimeHeadTitle, width: fTime)
            addSimpleTrack(to: &fTracks, x: &fx, id: "sym", title: localizer.string("portfolio.col.symbol"), width: fSym)
            addSimpleTrack(to: &fTracks, x: &fx, id: "side", title: localizer.string("portfolio.col.side"), width: fSide)
            addSimpleTrack(to: &fTracks, x: &fx, id: "qty", title: localizer.string("portfolio.col.qty"), width: fQty, numeric: true)
            addSimpleTrack(to: &fTracks, x: &fx, id: "px", title: localizer.string("portfolio.col.price"), width: fPx, numeric: true, decimals: filledDecimals)
            addSimpleTrack(to: &fTracks, x: &fx, id: "real", title: localizer.string("portfolio.col.realizedPnL"), width: fReal, numeric: true)
        }
        Self.distributeSpareWidth(tracks: &fTracks, tableWidth: tableW, fixedIndices: [], allCustom: false)
        filledTracks = fTracks

        // 4. Cancelled column tracks (`ROW-BUTTONS.md` §6: 102, 74, 174, 65, 60.5, 185.5; zero button reserve)
        var cTracks: [ResolvedTrack] = []
        var cx: CGFloat = 4
        let cancelledLayout = cancelledColumnsLayout(in: tableW)
        addSimpleTrack(to: &cTracks, x: &cx, id: "time", title: localizer.timeColumnHeaderInParens, width: cancelledLayout.timeWidth)
        addSimpleTrack(to: &cTracks, x: &cx, id: "sym", title: localizer.string("portfolio.col.symbol"), width: cancelledLayout.columns.symbol)
        addSimpleTrack(to: &cTracks, x: &cx, id: "ord", title: localizer.string("portfolio.col.order"), width: cancelledLayout.columns.order)
        addSimpleTrack(to: &cTracks, x: &cx, id: "qty", title: localizer.string("portfolio.col.qty"), width: cancelledLayout.columns.quantity, numeric: true)
        if cancelledLayout.columns.showsTimes {
            addSimpleTrack(to: &cTracks, x: &cx, id: "tif", title: localizer.string("portfolio.col.tif"), width: cancelledLayout.tifWidth)
        }
        addSimpleTrack(to: &cTracks, x: &cx, id: "reason", title: localizer.string("portfolio.col.reason"), width: cancelledLayout.columns.last)
        Self.distributeSpareWidth(tracks: &cTracks, tableWidth: tableW, fixedIndices: [], allCustom: false)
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
        /// State or reason base width.
        var last: CGFloat = 0

        var named: CGFloat { order + symbol + quantity + price }
    }

    private struct OrdersLayoutResult {
        var columns: OrderColumns
        var showsTime: Bool
    }

    /// Computes Orders base column widths and narrow-window drop order based on columns alone (zero button reserve, `A225`).
    /// Give-way order: Distance -> wrap long Order title -> TIF+Hours -> Time -> tighten spare air -> drop redundant Price -> wrap Order.
    private func orderColumnsLayout(in width: CGFloat, tifWidth: CGFloat, hoursWidth: CGFloat, timeWidth: CGFloat) -> OrdersLayoutResult {
        let bold = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: true)
        let body = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let fig = KeelTypography.figures(ofSize: 13)
        let headFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
        func room(_ text: String, _ font: NSFont) -> CGFloat { ceil(KeelTypography.measureSingleLine(text, font: font).width) + 10 }
        let tag = KeelTagView.measuredSize(
            for: KeelTagModel(text: localizer.string("portfolio.outsideKeelTag"), tone: .neutral, isCompact: true)
        ).width + 6
        let haltedTag = KeelTagView.measuredSize(
            for: KeelTagModel(text: localizer.string("trade.halted"), tone: .danger, isCompact: true)
        ).width + 6
        let delayedTag = KeelTagView.measuredSize(
            for: KeelTagModel(text: localizer.string("phrase.delayed"), tone: .warning, isCompact: true)
        ).width + 6
        var needed = OrderColumns(
            order: room(localizer.string("portfolio.col.order"), headFont),
            symbol: room(localizer.string("portfolio.col.symbol"), headFont),
            quantity: room(localizer.string("portfolio.col.qty"), headFont),
            price: room(localizer.string("portfolio.col.price"), headFont)
        )
        var prices: [String] = []
        var workingNamesPrices = true
        var workingCount = 0
        var stateTwoLines: CGFloat = 0
        var minOrderTwoLineWithTag: CGFloat = 84
        let body11 = body.withSize(11)
        let bold11 = bold.withSize(11)
        var distance = max(KeelTypography.columnWidth(100), priceHighWater.ordersDistanceWidth)
        let callout = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
        for entry in ordersFlatEntries {
            switch entry {
            case .working(let row):
                workingCount += 1
                distance = max(distance, room(row.distanceText, callout))
                let stText = row.pendingModification?.summaryChipText ?? row.statusDetailText
                let state11Font = (row.pendingModification != nil ? bold : body).withSize(11)
                stateTwoLines = max(stateTwoLines, Self.widthInTwoLines(stText, font: state11Font))
                let rowTagW: CGFloat = row.isPlacedInAnotherApp ? tag : 0
                needed.order = max(needed.order, room(row.titleText, bold) + rowTagW)
                minOrderTwoLineWithTag = max(minOrderTwoLineWithTag, Self.widthInTwoLines(row.titleText, font: bold11) + rowTagW + 14)
                needed.symbol = max(needed.symbol, room(row.instrumentDisplayLabel, body) + (row.haltedHelp != nil ? haltedTag : 0) + (row.isDelayed ? delayedTag : 0))
                needed.quantity = max(needed.quantity, room(row.quantityText, fig))
                needed.price = max(needed.price, room(row.priceCellText, fig))
                workingNamesPrices = workingNamesPrices && (row.titleText.contains(row.priceCellText) || !row.priceCellText.contains(where: \.isNumber))
                prices.append(row.priceCellText)
            case .done(let row):
                needed.order = max(needed.order, room(row.titleText, bold))
                minOrderTwoLineWithTag = max(minOrderTwoLineWithTag, Self.widthInTwoLines(row.titleText, font: bold11) + 14)
                needed.symbol = max(needed.symbol, room(row.instrumentLabel, body))
                needed.quantity = max(needed.quantity, room(row.quantityText, fig))
                needed.price = max(needed.price, room(row.priceText, fig))
                stateTwoLines = max(stateTwoLines, Self.widthInTwoLines(row.stateDetail, font: body11))
                prices.append(row.priceText)
            case .emptyWorking, .doneCaption:
                break
            }
        }
        needed.price = max(needed.price, Self.priceRoom(prices))

        let usual = OrderColumns(
            order: KeelTypography.columnWidth(124),
            symbol: KeelTypography.columnWidth(48),
            quantity: KeelTypography.columnWidth(46),
            price: KeelTypography.columnWidth(64)
        )
        let timesW = tifWidth + hoursWidth
        let baseState = max(KeelTypography.columnWidth(252), stateTwoLines + 12)
        let minStateWithTime: CGFloat = max(width >= 760 ? baseState : 136, stateTwoLines + 12)
        let orderFloor = max(usual.order, minOrderTwoLineWithTag)
        var cols = OrderColumns(
            order: max(usual.order, needed.order),
            symbol: max(usual.symbol, needed.symbol),
            quantity: max(usual.quantity, needed.quantity),
            price: max(usual.price, needed.price),
            showsDistance: true,
            distance: distance,
            showsTimes: true,
            last: baseState
        )
        var showsTime = true
        func freeForState() -> CGFloat {
            width - cols.named - (cols.showsDistance ? cols.distance : 0) - (cols.showsTimes ? timesW : 0) - (showsTime ? timeWidth : 0)
        }
        if freeForState() < minStateWithTime { cols.showsDistance = false }
        if freeForState() < minStateWithTime, cols.order > orderFloor {
            // Wrap a long order title onto two lines before dropping `TIF` and `Hours` (`REH-O6`),
            // keeping enough room for any `Outside Keel` badge plus the wrapped title.
            let need = minStateWithTime - freeForState()
            cols.order = max(orderFloor, cols.order - need)
        }
        // `State` may come down to what its words need in two lines before `TIF` and `Hours` leave.
        if freeForState() < max(136, stateTwoLines + 12) { cols.showsTimes = false }
        let minStateNoTime: CGFloat = max(110, stateTwoLines + 12)
        // Narrower figures and a two-line order title come before a column leaves: `Time` goes only when they are not enough.
        if freeForState() < minStateNoTime {
            cols.symbol = max(min(cols.symbol, KeelTypography.columnWidth(44)), needed.symbol)
            cols.quantity = max(min(cols.quantity, KeelTypography.columnWidth(36)), needed.quantity)
            cols.price = max(min(cols.price, KeelTypography.columnWidth(54)), needed.price)
        }
        if freeForState() < minStateNoTime {
            cols.order = max(minOrderTwoLineWithTag, cols.order - (minStateNoTime - freeForState()))
        }
        // A price that every order title already says leaves before the time of the orders done today.
        if freeForState() < minStateNoTime, workingCount > 0, workingNamesPrices {
            cols.price = 0
        }
        if freeForState() < minStateNoTime { showsTime = false }
        if freeForState() < minStateNoTime {
            let short = minStateNoTime - freeForState()
            cols.order = max(minOrderTwoLineWithTag, cols.order - short)
        }
        cols.last = min(baseState, max(48, freeForState()))
        return OrdersLayoutResult(columns: cols, showsTime: showsTime)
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

    private struct CancelledLayoutResult {
        var columns: OrderColumns
        var timeWidth: CGFloat
        var tifWidth: CGFloat
    }

    /// Computes Cancelled base column widths (`ROW-BUTTONS.md` §6: 102, 74, 174, 65, 60.5, 185.5; zero button reserve).
    private func cancelledColumnsLayout(in width: CGFloat) -> CancelledLayoutResult {
        let bold = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: false)
        let body = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let fig = KeelTypography.figures(ofSize: 13)
        let headFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
        func room(_ text: String, _ font: NSFont) -> CGFloat { ceil(KeelTypography.measureSingleLine(text, font: font).width) + 10 }

        var needTime = room(localizer.timeColumnHeaderInParens, headFont)
        var needSym = room(localizer.string("portfolio.col.symbol"), headFont)
        var needOrd = room(localizer.string("portfolio.col.order"), headFont)
        var needQty = room(localizer.string("portfolio.col.qty"), headFont)
        var needTif = room(localizer.string("portfolio.col.tif"), headFont)
        var reasonTwoLines: CGFloat = 0
        for row in portfolioViewModel.cancelledTab.rows {
            needTime = max(needTime, room(row.timeLabel, fig))
            needSym = max(needSym, room(row.instrumentLabel, bold))
            needOrd = max(needOrd, room(row.orderSummaryText, body))
            needQty = max(needQty, room(row.quantityText, fig))
            needTif = max(needTif, room(row.tifText, body))
            reasonTwoLines = max(reasonTwoLines, Self.widthInTwoLines(row.reasonText, font: body.withSize(11)))
        }
        let nonNYCancelledTimeFloor: CGFloat = localizer.clock.isNewYork
            ? 0
            : max(
                KeelTypography.columnWidth(localizer.clock.widthTier == .long ? 126 : 112),
                needTime,
                room(localizer.widest12HourTimeSample(withSeconds: false, withWeekday: true), fig)
            )

        var timeW = localizer.clock.isNewYork
            ? max(KeelTypography.columnWidth(102), needTime)
            : nonNYCancelledTimeFloor
        var symW = max(KeelTypography.columnWidth(74), needSym)
        var ordW = max(KeelTypography.columnWidth(174), needOrd)
        var qtyW = max(KeelTypography.columnWidth(65), needQty)
        let tifW = max(KeelTypography.columnWidth(60.5), needTif)
        let baseReason = max(KeelTypography.columnWidth(185.5), reasonTwoLines + 12)
        var showsTif = true
        let minReason = max(84, reasonTwoLines + 12)
        func freeReason() -> CGFloat { width - timeW - symW - ordW - qtyW - (showsTif ? tifW : 0) }

        if freeReason() < baseReason {
            // Trim spare whitespace before dropping TIF.
            timeW = max(needTime, min(timeW, KeelTypography.columnWidth(88)))
            symW = max(needSym, min(symW, KeelTypography.columnWidth(60)))
            ordW = max(needOrd, min(ordW, KeelTypography.columnWidth(124)))
            qtyW = max(needQty, min(qtyW, KeelTypography.columnWidth(56)))
        }
        if freeReason() < minReason { showsTif = false }
        if freeReason() < minReason {
            timeW = needTime
            symW = needSym
            qtyW = needQty
        }
        if freeReason() < minReason {
            let short = minReason - freeReason()
            ordW = max(84, ordW - short)
        }
        let cols = OrderColumns(
            order: ordW, symbol: symW, quantity: qtyW,
            showsTimes: showsTif, last: min(baseReason, max(48, freeReason()))
        )
        return CancelledLayoutResult(columns: cols, timeWidth: timeW, tifWidth: tifW)
    }

    /// Buttons show ONLY in the row under the pointer (`A225`, `ROW-BUTTONS.md` §5).
    fileprivate func showsActions(of row: PortfolioPositionsTableRowViewModel, isHovered: Bool) -> Bool {
        guard !row.hoverActions.isEmpty else { return false }
        return isHovered
    }

    /// The buttons that a row of Positions shows now, and that row, in the coordinates of the table (for tests).
    func shownActionRects(ofRow row: Int) -> (row: CGRect, buttons: [CGRect]) { positionsTableView.shownActionRects(ofRow: row, in: self) }

    /// The buttons that a row of the active tab shows now, and that row, in the coordinates of the table (for tests).
    func activeShownActionRects(ofRow row: Int) -> (row: CGRect, buttons: [CGRect]) { activeCanvasTableView.shownActionRects(ofRow: row, in: self) }

    /// Active hover button placement in the current table, if any (for tests).
    func activeHoverButtonsInfo() -> (row: Int, cutX: CGFloat, buttons: [CGRect])? {
        guard let p = activeCanvasTableView.hoverActionsPlacement(in: self) else { return nil }
        return (p.rowIndex, p.cutX, p.controls.map(\.frame))
    }

    /// Visible right edge where the last column ends (`availW - 4`, for tests).
    var visibleTableRightEdge: CGFloat {
        let innerW = max(200, bounds.width - 28)
        let availW = max(320, activeScrollView.frame.width > 0 ? activeScrollView.contentSize.width : innerW)
        return availW - 4
    }

    /// Visible Positions columns in display order (for tests).
    var visiblePositionColumns: [PortfolioColumnId] { positionsTracks.compactMap(\.columnId) }

    /// Right edge of the rightmost visible Positions column (for tests).
    var lastPositionTrackMaxX: CGFloat { positionsTracks.last.map { $0.x + $0.width } ?? 0 }

    /// Width of the Orders `State` column (for tests).
    var ordersStateTrackWidth: CGFloat { ordersTracks.first { $0.id == "state" }?.width ?? 0 }

    /// Orders column widths in display order (for tests).
    var ordersTrackWidths: [(id: String, width: CGFloat)] { ordersTracks.map { ($0.id, $0.width) } }

    /// Positions column widths in display order (for tests).
    var positionsTrackWidths: [(id: String, width: CGFloat)] { positionsTracks.map { ($0.id, $0.width) } }

    /// Right edge of the rightmost Orders column (for tests; zero button reserve).
    var ordersTotalTrackWidth: CGFloat { ordersTracks.last.map { $0.x + $0.width } ?? 0 }

    /// Right edge of the rightmost Filled column (for tests; zero button reserve).
    var filledTotalTrackWidth: CGFloat { filledTracks.last.map { $0.x + $0.width } ?? 0 }

    /// Right edge of the rightmost Cancelled column (for tests; zero button reserve).
    var cancelledTotalTrackWidth: CGFloat { cancelledTracks.last.map { $0.x + $0.width } ?? 0 }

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
            col.title = track.id == "time" && track.title.isEmpty ? localizer.timeColumnHeaderInParens : track.title
            col.minWidth = 16
            col.maxWidth = 2000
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
                // Heads and sums are drawn beside the table, by how far it is scrolled: they go along, or the figures stand under wrong names.
                stickyHeaderView.needsDisplay = true
                stickyFooterView.needsDisplay = true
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
        activeCanvasTableView.syncRowActionsOverlay()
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
            if let pending = pendingUserSelection,
               let idx = activeCanvasTableView.rowIndex(for: pending, in: self),
               activeCanvasTableView.selectedRowIndicesInViewModel().contains(idx) {
                userSelectedRowIdentity = nil
            }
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
        // is excepted from the 0.6s post-move guard (`A166`, `A195`). Shrinking never bypasses the guard.
        let isOwnSelectionGrowth = before.tab == after.tab
            && before.rowIdentity != nil
            && before.rowIdentity == after.rowIdentity
            && before.rowIdentity == pendingUserSelection
            && before.rowTopInWindow == after.rowTopInWindow
            && (after.rowHeight ?? 0) >= (before.rowHeight ?? 0)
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
        let rowHeights: [Int: CGFloat]
        let optionNameForm: Int
        let rowNameForms: [Int: Int]
        let rowDateOnLine2: Set<Int>
        let rowTagsOnLine2: [Int: [KeelTagModel]]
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
            tracks: positionsTracks, fitted: positionsFittedColumnIndices, rowHeights: positionRowHeights,
            optionNameForm: positionsOptionNameForm, rowNameForms: positionsRowNameForms,
            rowDateOnLine2: positionsRowDateOnLine2, rowTagsOnLine2: positionsRowTagsOnLine2,
            dropsPercent: positionsDropPercent, tableRows: table.numberOfRows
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
        // and all remaining controls + tools stand on line 2, 34 pt lower, `A152` / `A165`).
        // Tabs keep their own width on line 1. Never a third line.
        let barH: CGFloat = 38
        let rowStep: CGFloat = 34
        let effectiveToolsW: CGFloat = toolsWidth > 0 ? toolsWidth : max(0, roomForTools - 10)
        let hasTools = effectiveToolsW > 0

        let wideBarInset: CGFloat = 10
        let wideGap: CGFloat = 8
        let wideStartX = padX + wideBarInset
        let wideBarEnd = bounds.width - padX - wideBarInset
        let wideToolsRightLimit = hasTools ? min(wideBarEnd, bounds.width - 24) - roomForTools : wideBarEnd

        // Always measure wide 1-line fit with equal-width natural tabs so wide layout does not change by a point.
        let middleControls: [NSView] = [assetFilterSegment, symbolFilterChip, columnsButton, cancelAllButton].filter { !$0.isHidden }
        let hasTrailingItems = !middleControls.isEmpty || !replayTagView.isHidden || hasTools
        if !tabBar.equalWidths { tabBar.equalWidths = true }
        let tabNaturalSize = tabBar.intrinsicContentSize
        var oneLineX = wideStartX + tabNaturalSize.width
        for control in middleControls {
            let extraGap: CGFloat = (control === columnsButton || control === cancelAllButton) ? 16 : wideGap
            oneLineX += extraGap + control.intrinsicContentSize.width
        }
        if !replayTagView.isHidden {
            oneLineX += wideGap + replayTagView.intrinsicContentSize.width
        }
        let fitsOneLine = !hasTrailingItems || oneLineX <= wideToolsRightLimit

        var nextToolsBarY: CGFloat = 0
        var nextToolsRightInset: CGFloat = padX + wideBarInset
        var rowY: CGFloat = 0
        var controlEnds: [CGFloat] = []
        frozenFrame = nil

        if fitsOneLine {
            let tabMaxWidth = max(0, wideToolsRightLimit - wideStartX)
            let tabW = min(tabNaturalSize.width, tabMaxWidth)
            tabBar.frame = CGRect(x: wideStartX, y: (barH - tabNaturalSize.height) * 0.5, width: tabW, height: tabNaturalSize.height)
            var leftX = tabBar.frame.maxX + wideGap
            controlEnds = [tabBar.frame.maxX]

            for control in middleControls {
                let s = control.intrinsicContentSize
                if leftX > wideStartX {
                    if control === cancelAllButton { leftX += 8 }
                    if control === columnsButton {
                        leftX += 8
                        if portfolioViewModel.isFrozen, let whole = portfolioViewModel.frozenText {
                            let width = ceil(KeelTypography.measureSingleLine(whole, font: KeelTypography.font(.callout)).width) + 1
                            if leftX + width + wideGap + s.width <= wideToolsRightLimit {
                                frozenFrame = CGRect(x: leftX, y: 8, width: width, height: barH - 16)
                                leftX += width + wideGap
                            }
                        }
                    }
                }
                control.frame = CGRect(x: leftX, y: (barH - s.height) * 0.5, width: s.width, height: s.height)
                controlEnds[0] = control.frame.maxX
                leftX += s.width + wideGap
            }

            if !replayTagView.isHidden {
                let s = replayTagView.intrinsicContentSize
                let x = max(leftX, wideToolsRightLimit - s.width)
                replayTagView.frame = CGRect(x: x, y: (barH - s.height) * 0.5, width: s.width, height: s.height)
            }
            nextToolsBarY = 0
            nextToolsRightInset = padX + wideBarInset
            freeBarSpans = [
                CGRect(
                    x: controlEnds[0] + 12,
                    y: 0,
                    width: max(0, (!replayTagView.isHidden ? replayTagView.frame.minX - 8 : wideToolsRightLimit) - controlEnds[0] - 12),
                    height: barH
                )
            ]
        } else {
            // Wrapped 2-line bar in a narrow window:
            // - Line 1: tabs at their natural equal-width size.
            // - Line 2 (34 pt lower): tools at the right; on Orders `Cancel All…` stands at the right beside tools;
            //   on Positions filter + `Columns…` stand on the left. In the narrowest case, outer padding and gaps
            //   give way before any control's internal padding does, and never a third line.
            var barInset: CGFloat = 10
            var controlGap: CGFloat = 8
            var toolsGap: CGFloat = 8

            let leftControls: [NSView] = [assetFilterSegment, symbolFilterChip, columnsButton].filter { !$0.isHidden }
            let rightControls: [NSView] = [cancelAllButton].filter { !$0.isHidden }

            // Measure minimum safe width for `assetFilterSegment` (>= 6 pt air on each side of every segment title).
            let filterMinW: CGFloat = {
                guard !assetFilterSegment.isHidden else { return 0 }
                let segFont = KeelTypography.systemFont(ofSize: KeelControlSize.largeCapsule.fontSize, weight: .semibold, tabularDigits: false)
                let sum = assetFilterSegment.segments.reduce(CGFloat(0)) {
                    $0 + ceil(KeelTypography.measureSingleLine($1.title, font: segFont).width) + 12
                }
                return ceil(sum + 6 + CGFloat(max(0, assetFilterSegment.segments.count - 1)) * 2)
            }()
            func buttonMinW(_ button: KeelButton) -> CGFloat {
                let btnFont = KeelTypography.systemFont(ofSize: KeelControlSize.largeCapsule.fontSize, weight: .regular, tabularDigits: false)
                return ceil(KeelTypography.measureSingleLine(button.title, font: btnFont).width) + 28
            }

            var widths: [ObjectIdentifier: CGFloat] = [:]
            for c in leftControls + rightControls {
                widths[ObjectIdentifier(c)] = c.intrinsicContentSize.width
            }
            let frozenReserve: CGFloat = (portfolioViewModel.isFrozen && columnsButton.isHidden)
                ? ceil(KeelTypography.measureSingleLine(localizer.string("phrase.frozen"), font: KeelTypography.font(.callout)).width) + 14
                : 0
            func line2Needed() -> CGFloat {
                let all = leftControls + rightControls
                let controlsSum = all.reduce(CGFloat(0)) { $0 + (widths[ObjectIdentifier($1)] ?? $1.intrinsicContentSize.width) }
                let internalGaps = CGFloat(max(0, all.count - 1)) * controlGap
                let tail = hasTools ? ((all.isEmpty ? 0 : toolsGap) + effectiveToolsW) : 0
                return controlsSum + internalGaps + tail + frozenReserve
            }
            func line2Available() -> CGFloat {
                max(120, bounds.width - (padX + barInset) * 2)
            }

            // Giving-way order: outer bar inset (10 -> 4 -> 0) -> gaps (8 -> 6) -> filter internal padding -> button padding -> gaps (6 -> 4).
            if line2Needed() > line2Available() && barInset > 4 { barInset = 4 }
            if line2Needed() > line2Available() && barInset > 0 { barInset = 0 }
            if line2Needed() > line2Available() {
                controlGap = 6
                toolsGap = 6
            }
            if line2Needed() > line2Available(), !assetFilterSegment.isHidden {
                let cur = widths[ObjectIdentifier(assetFilterSegment)] ?? assetFilterSegment.intrinsicContentSize.width
                let deficit = line2Needed() - line2Available()
                widths[ObjectIdentifier(assetFilterSegment)] = max(filterMinW, cur - deficit)
            }
            if line2Needed() > line2Available() {
                for btn in [columnsButton, cancelAllButton] where !btn.isHidden {
                    let cur = widths[ObjectIdentifier(btn)] ?? btn.intrinsicContentSize.width
                    let deficit = line2Needed() - line2Available()
                    if deficit > 0 {
                        widths[ObjectIdentifier(btn)] = max(buttonMinW(btn), cur - deficit)
                    }
                }
            }
            if line2Needed() > line2Available() {
                controlGap = 4
                toolsGap = 4
            }

            let startX = padX + barInset
            let barEnd = bounds.width - padX - barInset
            let toolsLeftX = hasTools ? (barEnd - effectiveToolsW) : barEnd
            nextToolsBarY = hasTools ? rowStep : 0
            nextToolsRightInset = padX + barInset

            // Line 1: Tab bar at its natural width.
            tabBar.equalWidths = true
            let nat = tabBar.intrinsicContentSize
            tabBar.frame = CGRect(x: startX, y: (barH - nat.height) * 0.5, width: min(nat.width, max(60, barEnd - startX)), height: nat.height)

            rowY = rowStep
            var leftX = startX
            // Place right-aligned Line-2 controls (`Cancel All…`) immediately left of `tools`.
            var rightEdge = hasTools ? (toolsLeftX - toolsGap) : barEnd
            for control in rightControls.reversed() {
                let w = widths[ObjectIdentifier(control)] ?? control.intrinsicContentSize.width
                let h = control.intrinsicContentSize.height
                rightEdge -= w
                control.frame = CGRect(x: max(startX, rightEdge), y: rowY + (barH - h) * 0.5, width: w, height: h)
                rightEdge -= controlGap
            }

            // Place left-aligned Line-2 controls (`All | Stocks | Options`, `Only SYM`, `Columns…`).
            for control in leftControls {
                let w = widths[ObjectIdentifier(control)] ?? control.intrinsicContentSize.width
                let h = control.intrinsicContentSize.height
                if control === columnsButton, leftX > startX, portfolioViewModel.isFrozen, let whole = portfolioViewModel.frozenText {
                    let fW = ceil(KeelTypography.measureSingleLine(whole, font: KeelTypography.font(.callout)).width) + 1
                    if leftX + fW + controlGap + w <= rightEdge {
                        frozenFrame = CGRect(x: leftX, y: rowY + 8, width: fW, height: barH - 16)
                        leftX += fW + controlGap
                    }
                }
                control.frame = CGRect(x: leftX, y: rowY + (barH - h) * 0.5, width: w, height: h)
                leftX = control.frame.maxX + controlGap
            }

            let line2LeftEnd = leftControls.last?.frame.maxX ?? startX
            let line2LeftMargin: CGFloat = leftControls.isEmpty ? 0 : 10
            let line2RightLimit = rightControls.first.map { $0.frame.minX - 8 } ?? (hasTools ? toolsLeftX - toolsGap : barEnd)

            // Replay banner tag (only visible during replay): try Line 1 right of tabs, then Line 2 middle.
            var replayOnLine1 = false
            var replayOnLine2 = false
            if !replayTagView.isHidden {
                let s = replayTagView.intrinsicContentSize
                if tabBar.frame.maxX + 8 + s.width <= barEnd {
                    replayTagView.frame = CGRect(x: barEnd - s.width, y: (barH - s.height) * 0.5, width: s.width, height: s.height)
                    replayOnLine1 = true
                } else if line2LeftEnd + (leftControls.isEmpty ? 0 : 8) + s.width <= line2RightLimit {
                    replayTagView.frame = CGRect(x: line2RightLimit - s.width, y: rowY + (barH - s.height) * 0.5, width: s.width, height: s.height)
                    replayOnLine2 = true
                } else {
                    rowY += rowStep
                    replayTagView.frame = CGRect(x: max(startX, barEnd - s.width), y: rowY + (barH - s.height) * 0.5, width: s.width, height: s.height)
                }
            }

            let line1Right = replayOnLine1 ? (replayTagView.frame.minX - 8) : barEnd
            let line2FreeRight = replayOnLine2 ? (replayTagView.frame.minX - 6) : line2RightLimit
            freeBarSpans = [
                CGRect(x: tabBar.frame.maxX + 12, y: 0, width: max(0, line1Right - tabBar.frame.maxX - 12), height: barH),
                CGRect(x: line2LeftEnd + line2LeftMargin, y: rowStep, width: max(0, line2FreeRight - line2LeftEnd - line2LeftMargin), height: barH)
            ]
        }

        let oldToolsBarY = toolsBarY
        let oldToolsRightInset = toolsRightInset
        toolsBarY = nextToolsBarY
        toolsRightInset = nextToolsRightInset
        if toolsBarY != oldToolsBarY || abs(toolsRightInset - oldToolsRightInset) > 0.25 {
            onToolsBarYChanged?()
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
        let footerH: CGFloat = (portfolioViewModel.activeTab == .positions) ? PortfolioStickyFooterView.height : 0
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
                rebuildColumnTracksIfNeeded()
                syncTwoLineRowHeights()
                sizeTables()
                activeScrollView.tile()
                if activeScrollView.contentSize == free { break }
            }
            if portfolioViewModel.activeTab == .positions, let prev = drawnPositions {
                let laidOutFrame = DrawnFrame(
                    tracks: positionsTracks,
                    fitted: positionsFittedColumnIndices,
                    rowHeights: positionRowHeights,
                    optionNameForm: positionsOptionNameForm,
                    rowNameForms: positionsRowNameForms,
                    rowDateOnLine2: positionsRowDateOnLine2,
                    rowTagsOnLine2: positionsRowTagsOnLine2,
                    dropsPercent: positionsDropPercent,
                    tableRows: positionsTableView.numberOfRows
                )
                if prev.frame != laidOutFrame {
                    invalidateTableRowsSnapshot()
                    if prev.frame.tableRows != laidOutFrame.tableRows {
                        positionsTableView.reloadData()
                    } else if prev.frame.rowHeights != laidOutFrame.rowHeights {
                        let allKeys = Set(prev.frame.rowHeights.keys).union(laidOutFrame.rowHeights.keys)
                        let rawDiff = IndexSet(allKeys.filter { prev.frame.rowHeights[$0] != laidOutFrame.rowHeights[$0] })
                        let diff = rawDiff.filteredIndexSet { $0 < positionsTableView.numberOfRows }
                        if !diff.isEmpty {
                            NSAnimationContext.runAnimationGroup { context in
                                context.duration = 0
                                positionsTableView.noteHeightOfRows(withIndexesChanged: diff)
                            }
                        }
                    }
                    drawnPositions = (
                        prev.rows,
                        DrawnFrame(
                            tracks: positionsTracks,
                            fitted: positionsFittedColumnIndices,
                            rowHeights: positionRowHeights,
                            optionNameForm: positionsOptionNameForm,
                            rowNameForms: positionsRowNameForms,
                            rowDateOnLine2: positionsRowDateOnLine2,
                            rowTagsOnLine2: positionsRowTagsOnLine2,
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

    private var heightOfSelection: (tab: PortfolioTabId, row: Int, height: CGFloat, room: CGFloat)?

    /// When the lines of the account above take room of the list, a selected row that was in sight stays there whole (A117, A209).
    private func keepSelectionInSight() {
        let tab = portfolioViewModel.activeTab
        guard let table = activeScrollView.documentView as? NSTableView, table.selectedRow >= 0 else {
            heightOfSelection = nil
            return
        }
        let row = table.selectedRow, rect = table.rect(ofRow: row), seen = heightOfSelection
        let sight = table.visibleRect
        heightOfSelection = (tab, row, rect.height, sight.height)
        // Less room, and the row stood whole in the room of before: the one the person has scrolled halfway out stays as it is.
        let lostRoom = seen.map { sight.height < $0.room && rect.minY >= sight.minY && rect.maxY <= sight.minY + $0.room } ?? false
        let changed = seen == nil || seen?.tab != tab || seen?.row != row || (seen?.height ?? 0) < rect.height || lostRoom
        guard changed, lostRoom || sight.intersects(rect) else { return }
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
        let posExtra = positionRowHeights.values.reduce(CGFloat(0)) { $0 + max(0, $1 - posH) }
        let posRowsH = max(positionsScrollView.contentSize.height, CGFloat(max(1, portfolioViewModel.positionsTab.rows.count)) * posH + posExtra + 10)
        positionsTableView.frame = CGRect(x: 0, y: 0, width: positionsContentWidth, height: posRowsH)

        let rowH = PortfolioCanvasNSTableView.lineHeight
        let ordRowsH = max(
            ordersScrollView.contentSize.height,
            CGFloat(max(1, ordersFlatEntries.count)) * rowH + 10
        )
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

        let canRowsH = max(
            cancelledScrollView.contentSize.height,
            CGFloat(max(1, portfolioViewModel.cancelledTab.rows.count)) * rowH + 36
        )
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
            let width = ceil(KeelTypography.measureSingleLine(text, font: KeelTypography.font(.callout)).width) + (isPositionsWide ? 6 : 2)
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
    /// Whether its Cancel Order… keeps to `Do not ask again today`: a menu names no order, so it must have been opened on rows at rest.
    var mayCancelUnasked = false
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
    private static let resizeThresholdPoints: CGFloat = 2.0
    private var activeDrag: DragKind = .none
    private var trackingAreaRef: NSTrackingArea?
    private var pendingEdgeSortTask: Task<Void, Never>?

    /// True while a column header is actively being moved or resized (`ROW-BUTTONS.md` §2).
    var isDraggingOrResizing: Bool {
        switch activeDrag {
        case .none:
            return false
        case .columnMove:
            return true
        case .columnResize:
            return owner?.activeColumnResize?.hasExceededThreshold == true
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            pendingEdgeSortTask?.cancel()
            pendingEdgeSortTask = nil
        }
    }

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

    private func pinnedRightEdge(in tracks: [PortfolioTableView.ResolvedTrack]) -> CGFloat {
        tracks.first(where: \.isPinnedFirst).map { $0.x + $0.width } ?? 0
    }

    private func gripTrack(at point: CGPoint) -> PortfolioTableView.ResolvedTrack? {
        guard let owner, owner.portfolioViewModel.activeTab == .positions else { return nil }
        let sx = scrollXOffset
        let tracks = owner.positionsTracks
        if let pinned = tracks.first(where: \.isPinnedFirst), pinned.hasResizeGrip {
            let edgeX = pinned.x + pinned.width
            let leftReach: CGFloat = tracks.count == 1 ? 6.0 : 4.5
            if point.x >= edgeX - leftReach && point.x <= edgeX + 4.5 { return pinned }
            if sx > 0 && point.x < edgeX { return nil }
        }
        let pinnedMax = pinnedRightEdge(in: tracks)
        let lastIndex = tracks.count - 1
        for (idx, track) in tracks.enumerated() where track.hasResizeGrip && !track.isPinnedFirst {
            let edgeX = track.x + track.width - sx
            if sx > 0 && edgeX <= pinnedMax { continue }
            if idx == lastIndex {
                // P3: Last column grip stays reachable inside its last points even at the window edge.
                if point.x >= edgeX - 6.0 && point.x <= edgeX + 4.5 {
                    return track
                }
            } else if abs(point.x - edgeX) <= 4.5 {
                return track
            }
        }
        return nil
    }

    private func track(at point: CGPoint) -> PortfolioTableView.ResolvedTrack? {
        let sx = scrollXOffset
        let tracks = currentTracks
        if let pinned = tracks.first(where: \.isPinnedFirst) {
            if point.x >= pinned.x && point.x <= pinned.x + pinned.width { return pinned }
        }
        let pinnedMax = pinnedRightEdge(in: tracks)
        for track in tracks where !track.isPinnedFirst {
            let minX = track.x - sx
            let maxX = minX + track.width
            if sx > 0 && maxX <= pinnedMax { continue }
            if point.x >= minX && point.x <= maxX {
                return track
            }
        }
        return nil
    }

    private func cancelPendingEdgeSort() {
        pendingEdgeSortTask?.cancel()
        pendingEdgeSortTask = nil
    }

    private func scheduleEdgeSort(column: PortfolioColumnId) {
        cancelPendingEdgeSort()
        guard let owner else { return }
        let clock = owner.clock
        pendingEdgeSortTask = Task { @MainActor [weak self] in
            do {
                try await clock.sleep(for: .milliseconds(250))
            } catch {
                return
            }
            guard !Task.isCancelled, let self, let owner = self.owner,
                  owner.portfolioViewModel.activeTab == .positions else { return }
            self.pendingEdgeSortTask = nil
            owner.onSortColumn?(column)
        }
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
        cancelPendingEdgeSort()
        guard let owner, owner.portfolioViewModel.activeTab == .positions else { return }
        let pt = convert(event.locationInWindow, from: nil)
        KeelPointer.cancelDrag = { [weak self] in self?.cancelDrag() ?? false }

        if let grip = gripTrack(at: pt), let col = grip.columnId {
            if event.clickCount >= 2 {
                owner.onResetColumnWidth?(col)
                return
            }
            guard let dragIdx = owner.positionsTracks.firstIndex(where: { $0.columnId == col }) else { return }
            let tracks = owner.positionsTracks
            let colIds = tracks.compactMap(\.columnId)
            guard colIds.count == tracks.count else { return }
            let initialWidths = tracks.map(\.width)
            let minWidths = owner.positionsMinWidths.count == tracks.count
                ? owner.positionsMinWidths
                : initialWidths
            let tableW = owner.positionsTableWidth > 0 ? owner.positionsTableWidth : max(320, bounds.width - 8)
            let initiallyOverflowed = initialWidths.reduce(CGFloat(0), +) > tableW + 0.5
            let pressedHead = track(at: pt)?.columnId

            activeDrag = .columnResize(col)
            // Press moves nothing (`A241` P1): capture shown geometry and wait for > 2 pt movement.
            owner.activeColumnResize = PortfolioTableView.InteractiveColumnResize(
                column: col,
                trackIndex: dragIdx,
                columnIds: colIds,
                pressedHeadColumn: pressedHead,
                startPointerX: pt.x,
                startScrollX: scrollXOffset,
                initialWidths: initialWidths,
                minWidths: minWidths,
                tableWidth: tableW,
                initiallyOverflowed: initiallyOverflowed,
                hasExceededThreshold: false,
                currentWidths: initialWidths
            )
            return
        }

        if let tr = track(at: pt), let col = tr.columnId {
            activeDrag = .columnMove(col)
            owner.activeHeaderDragPointerX = pt.x
            owner.activeCanvasTableView.syncRowActionsOverlay()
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
            guard var resize = owner.activeColumnResize else { return }
            let dx = pt.x - resize.startPointerX
            if !resize.hasExceededThreshold {
                guard abs(dx) > Self.resizeThresholdPoints else { return }
                resize.hasExceededThreshold = true
                owner.activeColumnResize = resize
                owner.activeCanvasTableView.syncRowActionsOverlay()
            }
            let d = resize.trackIndex
            let n = resize.initialWidths.count
            let leftSum = resize.initialWidths[0..<d].reduce(CGFloat(0), +)
            let maxW = max(CGFloat(PortfolioColumnId.maxColumnWidth), resize.minWidths[d])
            let wD: CGFloat
            if d == n - 1 {
                // P3: Last column drags left down to its minimum, right up to the window edge (or 640 when already wider).
                let maxLast = resize.initiallyOverflowed
                    ? maxW
                    : max(resize.minWidths[d], resize.tableWidth - leftSum)
                wD = min(maxLast, max(resize.minWidths[d], resize.initialWidths[d] + dx))
            } else {
                wD = min(maxW, max(resize.minWidths[d], resize.initialWidths[d] + dx))
            }
            var nextWidths = resize.initialWidths
            nextWidths[d] = wD
            if d + 1 < n {
                let rightInitial = Array(resize.initialWidths[(d + 1)..<n])
                let rightMin = Array(resize.minWidths[(d + 1)..<n])
                let rightInitialSum = rightInitial.reduce(CGFloat(0), +)
                let rightMinSum = rightMin.reduce(CGFloat(0), +)
                let rightWidths: [CGFloat]
                if resize.initiallyOverflowed || leftSum + wD + rightInitialSum <= resize.tableWidth + 0.01 {
                    // P2: Dragging left leaves empty room at the right (columns right of edge keep their widths);
                    // dragging right uses up empty room first without shrinking right columns.
                    rightWidths = rightInitial
                } else {
                    // Empty room is used up: right columns give way proportionally down to their minimum, then scroll.
                    let targetRight = max(rightMinSum, resize.tableWidth - leftSum - wD)
                    rightWidths = PortfolioTableView.solveProportionalWidths(
                        ownWidths: rightInitial,
                        minWidths: rightMin,
                        targetTotal: targetRight,
                        allowShrinkBelowOne: true
                    )
                }
                for offset in 0..<rightWidths.count {
                    nextWidths[d + 1 + offset] = rightWidths[offset]
                }
            }
            resize.currentWidths = nextWidths
            owner.activeColumnResize = resize
            owner.applyInteractiveColumnResizeWidths(nextWidths, changedSymbolWidth: d == 0)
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
            guard let resize = owner.activeColumnResize else { break }
            owner.activeColumnResize = nil
            if !resize.hasExceededThreshold {
                if let sortCol = resize.pressedHeadColumn {
                    scheduleEdgeSort(column: sortCol)
                }
            } else {
                let changed = zip(resize.currentWidths, resize.initialWidths).contains { abs($0 - $1) >= 0.05 }
                if changed {
                    let sumDisplayed = resize.currentWidths.reduce(CGFloat(0), +)
                    let leavesRoom = sumDisplayed < resize.tableWidth - 0.5
                    let ownWidths = owner.storedOwnWidthsForCommit(
                        columnIds: resize.columnIds,
                        displayedWidths: resize.currentWidths,
                        tableWidth: resize.tableWidth,
                        leavesRoom: leavesRoom
                    )
                    if sumDisplayed > resize.tableWidth + 0.5 {
                        let clamped = zip(resize.columnIds, resize.currentWidths).map {
                            PortfolioColumnLayout.clampWidth(Double($1), for: $0)
                        }
                        let key = PortfolioTableView.PinnedOverflowKey(columns: resize.columnIds, widths: clamped)
                        owner.pinnedOverflowTableWidths[key] = resize.tableWidth
                    }
                    owner.onCommitColumnWidths?(resize.column, ownWidths, Double(resize.currentWidths[resize.trackIndex]), leavesRoom)
                }
            }
        case .columnMove:
            owner.onEndColumnDrag?(false)
        }
        owner.activeCanvasTableView.syncRowActionsOverlay()
        needsDisplay = true
    }

    /// Esc while a column head is dragged.
    private func cancelDrag() -> Bool {
        cancelPendingEdgeSort()
        let cancelled = activeDrag
        activeDrag = .none
        owner?.activeHeaderDragPointerX = nil
        switch cancelled {
        case .columnResize:
            if let owner, let resize = owner.activeColumnResize {
                owner.activeColumnResize = nil
                if resize.hasExceededThreshold {
                    owner.applyInteractiveColumnResizeWidths(resize.initialWidths, changedSymbolWidth: resize.trackIndex == 0)
                }
            }
        case .columnMove:
            owner?.onEndColumnDrag?(true)
        case .none:
            return false
        }
        owner?.activeCanvasTableView.syncRowActionsOverlay()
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
                CGRect(x: cellRect.minX, y: cellRect.midY - 8, width: 1, height: 17).fill(using: .sourceOver)

                let isSorted = (tr.sortDirection != nil)
                let font = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
                let baseFg = theme.glassInk
                let fg = tr.isDragSource ? baseFg.withAlphaComponent(0.35) : baseFg

                // The name begins 4 behind the line and ends 4 before the next one, and stands 1 below the middle.
                var textRect = CGRect(x: cellRect.minX + 5, y: cellRect.minY + 1, width: max(0, cellRect.width - 9), height: cellRect.height)
                if let dir = tr.sortDirection {
                    textRect = Self.nameRect(inSortedHead: cellRect).offsetBy(dx: 0, dy: 1)
                    KeelDrawing.drawIcon(
                        .pullDownArrow, box: 12, in: CGRect(x: cellRect.maxX - 15, y: cellRect.midY - 5, width: 12, height: 12), color: fg,
                        quarterTurns: dir == .ascending ? 2 : 0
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

        // Trailing end separator after last column header (`portfolio-positions-dark.png`, `A245` P6)
        if let last = tracks.last {
            let endX = (last.isPinnedFirst ? last.x : (last.x - sx)) + last.width
            if endX < bounds.width - 5 {
                theme.tableHeaderSeparator.setFill()
                CGRect(x: endX, y: topOffset + hRectHeight * 0.5 - 8, width: 1, height: 17).fill(using: .sourceOver)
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
    static let height: CGFloat = 42

    weak var owner: PortfolioTableView?

    override func draw(_ dirtyRect: NSRect) {
        guard let owner, owner.portfolioViewModel.activeTab == .positions else { return }
        let theme = owner.theme
        theme.background.setFill()
        bounds.fill()

        theme.line.setFill()
        CGRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        // The sums stand in a row as high as those above it, 2 below the line and 4 above the edge.
        // Total lines are not selectable rows and have no hover ground (`ROW-BUTTONS.md` §5).
        let ground = CGRect(x: 4, y: 2, width: max(0, bounds.width - 8), height: 36)
        let row = CGRect(x: 0, y: ground.minY - 0.5, width: bounds.width, height: ground.height)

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
                let pinned = CGRect(x: 0, y: 1, width: symTrack.x + symTrack.width + 2, height: bounds.height - 1)
                pinned.fill()
            }
            let titleX = symTrack.x + 4
            let titleW: CGFloat
            if sx > 0 {
                titleW = max(0, symTrack.width - 8)
            } else {
                let firstSumInkedMinX: CGFloat
                if let firstSpot = spots.first, let firstSumText = sums.first?.cell.text {
                    let firstFont = KeelTypography.measureSingleLine(firstSumText, font: boldFont).width <= firstSpot.width
                        ? boldFont
                        : PeekFittingText.font(for: firstSumText, size: 13, smallest: 11, weight: .semibold, figures: true, width: firstSpot.width)
                    let inkedW = min(firstSpot.width, ceil(KeelTypography.measureSingleLine(firstSumText, font: firstFont).width))
                    firstSumInkedMinX = firstSpot.minX + firstSpot.width - inkedW
                } else {
                    firstSumInkedMinX = bounds.width - 4
                }
                titleW = max(symTrack.width - 8, firstSumInkedMinX - titleX - 8)
            }
            let resolvedTitleFont = KeelTypography.measureSingleLine(totalRow.symbolTitle, font: titleFont).width <= titleW
                ? titleFont
                : PeekFittingText.font(for: totalRow.symbolTitle, size: 13, smallest: 11, weight: .semibold, figures: false, width: titleW)
            KeelTypography.drawSingleLine(
                totalRow.symbolTitle,
                in: CGRect(x: titleX, y: row.minY, width: titleW, height: row.height),
                font: resolvedTitleFont,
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

    override func mouseExited(with event: NSEvent) {
        if toolTip != nil { toolTip = nil }
    }

    override func mouseMoved(with event: NSEvent) {
        guard let owner else { return }
        let localX = convert(event.locationInWindow, from: nil).x
        let scrolled = owner.positionsTableView.enclosingScrollView?.contentView.bounds.origin.x ?? 0
        let x = localX + scrolled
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

    /// Free room below the last row.
    var roomUnderRows: CGFloat { tabKind == .cancelled ? 36 : 10 }

    override public func setFrameSize(_ newSize: NSSize) {
        // AppKit makes the table as high as its rows, whenever it reads them again. Without the room below them, a list that is scrolled to
        // its end jumped by that much, and the buttons under the pointer were shut for 0.6 s (A166).
        let rows = numberOfRows > 0 ? rect(ofRow: numberOfRows - 1).maxY + roomUnderRows : 0
        super.setFrameSize(NSSize(width: max(newSize.width, contentWidth), height: max(newSize.height, rows)))
    }

    override public func accessibilityChildren() -> [Any]? {
        var children = super.accessibilityChildren()?.filter { $0 as AnyObject !== rowActionsOverlay && $0 as AnyObject !== orderChipsOverlay } ?? []
        if tabKind == .positions, !orderChipsOverlay.isHidden {
            children.append(contentsOf: orderChipsOverlay.spokenChipButtons(in: self))
        }
        return children
    }

    /// What VoiceOver offers on a row: what is shown there, and the buttons of the row although the pointer is elsewhere (A225).
    private func spokenControls(at rowIndex: Int, in owner: PortfolioTableView) -> [RowControl] {
        var controls = shownControls(at: rowIndex, in: owner)
        if let rowId = rowIdentity(at: rowIndex, in: owner),
           let placement = hoverActionsPlacement(in: owner, spokenRow: rowId) {
            let shownIds = Set(controls.map(\.id))
            controls.append(contentsOf: placement.controls.filter { !shownIds.contains($0.id) })
        }
        return controls
    }

    override public func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard let owner, owner.portfolioViewModel.activeTab == tabKind else { return nil }
        let rowIdx = keyboardRow ?? selectedRow
        guard rowIdx >= 0, rowIdx < numberOfRows else { return nil }
        let controls = spokenControls(at: rowIdx, in: owner).filter(\.isEnabled)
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
                      let current = self.spokenControls(at: currentRow, in: owner)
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
            guard let modify = inRowGenericActionRects(actions: rows[row].hoverActions, in: firstLine(of: rect(ofRow: row)))
                .first(where: { $0.1.id.hasPrefix("pf-wm-") }), modify.1.isEnabled else { return false }
            owner.onOpenModifyOrderPopover?(orderId, owner.convert(modify.0, from: self))
        case .orders:
            guard owner.ordersFlatEntries.indices.contains(row) else { return false }
            switch owner.ordersFlatEntries[row] {
            case .working(let order):
                guard order.actions.first?.isEnabled == true else { return false }
                let (modify, _, _) = workingOrderActionRects(in: firstLine(of: rect(ofRow: row)), actions: order.actions)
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
                let omittedOrderText: String?
                if !owner.isPositionsWide, let chip = Self.orderChip(of: r) {
                    let placement = positionOrderChipPlacement(for: r, rowIndex: row, in: rect(ofRow: row), owner: owner)
                    if placement == nil {
                        omittedOrderText = r.workingOrderChipTooltip ?? chip.text
                    } else if placement?.isOrderPartOmitted == true {
                        omittedOrderText = r.workingOrderPartText.map { part in
                            r.workingOrderMoreBadge.map { "\(part) \($0)" } ?? part
                        } ?? r.workingOrderChipTooltip
                    } else {
                        omittedOrderText = nil
                    }
                } else {
                    omittedOrderText = nil
                }
                return [
                    r.symbolTitle,
                    r.haltedHelp != nil ? owner.localizer.string("trade.halted") : nil,
                    r.isAdjusted ? owner.localizer.string("options.tag.adjusted") : nil,
                    r.isDelayed ? owner.localizer.string("phrase.delayed") : nil,
                    r.exerciseText,
                    omittedOrderText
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
                    return [
                        r.instrumentDisplayLabel,
                        r.haltedHelp != nil ? owner.localizer.string("trade.halted") : nil,
                        r.isDelayed ? owner.localizer.string("phrase.delayed") : nil
                    ].compactMap(\.self).spokenList()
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
        switch tabKind {
        case .positions:
            return owner.positionRowHeights[row] ?? baseRowHeight
        case .orders:
            return baseRowHeight
        case .filled:
            if owner.filledFlatEntries.indices.contains(row), case .dayHeader = owner.filledFlatEntries[row] {
                return Self.dayHeight
            }
            return baseRowHeight
        case .cancelled:
            return baseRowHeight
        }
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
        // A row covered by the preview panel (or any overlay above the table) never counts as hovered (`ROW-BUTTONS.md` §8).
        guard isExposedAt(winPt) else {
            let hadHover = owner.hoveredRowIdentity != nil
            if let prev = owner.hoveredRowIdentity, let prevIdx = rowIndex(for: prev, in: owner) {
                setNeedsDisplay(rect(ofRow: prevIdx))
            }
            owner.hoveredRowIdentity = nil
            let hadCtrl = clearControlUnderPointerAndTooltip()
            if hadHover || hadCtrl { syncRowActionsOverlay() }
            owner.lastPointerSpot = owner.currentPointerSpot()
            return
        }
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

        let found = thing(at: pt, row: rIdx, in: owner)
        owner.lastPointerSpot = owner.currentPointerSpot(knownControlId: .some(found.control?.controlId))
        if tabKind == .positions && !owner.portfolioViewModel.positionsTab.isOrderHeldWhilePointing {
            owner.onPositionsHoverChanged?(true)
        }
        if controlUnderPointer != found.control {
            let changed = [controlUnderPointerRect, found.rect].compactMap(\.self)
            controlUnderPointer = found.control
            controlUnderPointerRect = found.rect
            changed.forEach { setNeedsDisplay($0) }
            overlayDirty = true
        }
        if overlayDirty { syncRowActionsOverlay() }
        let help = found.help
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
                sign: PortfolioRowButtonSign?,
                isDestructive: Bool,
                isOnSelectedRow: Bool
            )
            case orderChip(
                text: String,
                spokenText: String,
                alignsLeftWhenShort: Bool,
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
    /// shared by drawing, glass overlay, pointer hover/tooltips, mouse press/release, and VoiceOver (`A166`, `A225`).
    fileprivate struct HoverActionsPlacement: Equatable {
        let rowIndex: Int
        let rowIdentity: PortfolioTableView.RowIdentity
        let controls: [RowControl]
        let cutX: CGFloat
    }

    private struct HoverButtonsRedrawSignature: Equatable {
        let row: Int
        let cutX: Int
    }
    private var lastHoverButtonsSignature: HoverButtonsRedrawSignature?

    /// Computes the active Variant C in-row buttons for the hovered row (or active press row), if not suppressed (`ROW-BUTTONS.md` §§1–5).
    /// Buttons stand INSIDE the hovered row, vertically centred (`6 pt` above & below in `36 pt`), ending `4 pt` inside the row pill.
    /// `spokenRow` asks for the buttons of that row as they would stand under the pointer, for VoiceOver, which has no pointer.
    fileprivate func hoverActionsPlacement(
        in owner: PortfolioTableView,
        spokenRow: PortfolioTableView.RowIdentity? = nil
    ) -> HoverActionsPlacement? {
        guard owner.portfolioViewModel.activeTab == tabKind,
              spokenRow != nil || !owner.areRowButtonsSuppressed else {
            return nil
        }
        let targetIdentity: PortfolioTableView.RowIdentity?
        if let spokenRow {
            targetIdentity = spokenRow
        } else if let hovered = owner.hoveredRowIdentity, hovered.tab == tabKind {
            targetIdentity = hovered
        } else if let press = activePress, !press.isInvalidated, press.rowIdentity.tab == tabKind {
            targetIdentity = press.rowIdentity
        } else {
            targetIdentity = nil
        }
        guard let rowId = targetIdentity,
              let rowIndex = rowIndex(for: rowId, in: owner),
              rowIndex >= 0, rowIndex < numberOfRows else {
            return nil
        }
        let wholeRow = rect(ofRow: rowIndex)
        guard wholeRow.width > 0, wholeRow.height > 0 else { return nil }
        let line1 = firstLine(of: wholeRow)
        let theme = owner.theme
        let localizer = owner.localizer
        var controls: [RowControl] = []

        switch tabKind {
        case .positions:
            let rows = owner.portfolioViewModel.positionsTab.rows
            guard rows.indices.contains(rowIndex) else { return nil }
            let r = rows[rowIndex]
            guard r.kind != .sectionHeader, r.kind != .orderSentenceSubrow, r.kind != .groupSubtotal, r.kind != .totalFooter,
                  owner.showsActions(of: r, isHovered: true) else { return nil }
            let isFocusedSel = (r.isSelected || r.isMultiSelected) && !theme.isWindowInactive
            switch r.kind {
            case .position:
                if let pid = r.positionId {
                    for (btnRect, action) in positionActionButtonRects(for: r, in: line1) {
                        let kind: PortfolioTableView.PositionActionKind?
                        if action.id.hasPrefix("pf-add-") { kind = .add }
                        else if action.id.hasPrefix("pf-red-") { kind = .reduce }
                        else if action.id.hasPrefix("pf-close-") { kind = .close }
                        else if action.id.hasPrefix("pf-opt-") { kind = .options }
                        else { kind = nil }
                        if let kind {
                            controls.append(RowControl(
                                id: action.id,
                                rowIdentity: rowId,
                                frame: btnRect,
                                action: .positionAction(positionId: pid, kind: kind),
                                isEnabled: action.isEnabled,
                                tooltip: action.disabledReason,
                                style: .overlayButton(
                                    title: action.title,
                                    sign: nil,
                                    isDestructive: action.isDestructive,
                                    isOnSelectedRow: isFocusedSel
                                )
                            ))
                        }
                    }
                }
            case .draft:
                if let dKey = r.draftKey {
                    for (btnRect, action) in inRowGenericActionRects(actions: r.hoverActions, in: line1) {
                        let act: RowControlAction?
                        if action.id.hasPrefix("pf-res-") { act = .resumeDraft(draftKey: dKey) }
                        else if action.id.hasPrefix("pf-dis-") { act = .discardDraft(draftKey: dKey) }
                        else { act = nil }
                        if let act {
                            controls.append(RowControl(
                                id: action.id,
                                rowIdentity: rowId,
                                frame: btnRect,
                                action: act,
                                isEnabled: action.isEnabled,
                                tooltip: action.disabledReason,
                                style: .overlayButton(
                                    title: action.title,
                                    sign: nil,
                                    isDestructive: action.isDestructive,
                                    isOnSelectedRow: isFocusedSel
                                )
                            ))
                        }
                    }
                }
            case .loneWorkingOrder:
                if let oid = r.orderId {
                    for (btnRect, action) in inRowGenericActionRects(actions: r.hoverActions, in: line1) {
                        let act: RowControlAction?
                        if action.id.hasPrefix("pf-wm-") { act = .modifyOrder(orderId: oid) }
                        else if action.id.hasPrefix("pf-wc-") { act = .cancelOrder(orderId: oid) }
                        else { act = nil }
                        if let act {
                            controls.append(RowControl(
                                id: action.id,
                                rowIdentity: rowId,
                                frame: btnRect,
                                action: act,
                                isEnabled: action.isEnabled,
                                tooltip: action.disabledReason,
                                style: .overlayButton(
                                    title: action.title,
                                    sign: nil,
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

        case .orders:
            guard owner.ordersFlatEntries.indices.contains(rowIndex) else { return nil }
            switch owner.ordersFlatEntries[rowIndex] {
            case .working(let r):
                let isFocusedSel = r.isSelected && !theme.isWindowInactive
                let (modRect, canRect, chartRect) = workingOrderActionRects(in: line1, actions: r.actions)
                if let modAct = r.actions.first {
                    controls.append(RowControl(
                        id: "mod:\(r.orderId)",
                        rowIdentity: rowId,
                        frame: modRect,
                        action: .modifyOrder(orderId: r.orderId),
                        isEnabled: modAct.isEnabled,
                        tooltip: modAct.disabledReason,
                        style: .overlayButton(title: modAct.title, sign: nil, isDestructive: false, isOnSelectedRow: isFocusedSel)
                    ))
                }
                if r.actions.count >= 2 {
                    let canAct = r.actions[1]
                    controls.append(RowControl(
                        id: "can:\(r.orderId)",
                        rowIdentity: rowId,
                        frame: canRect,
                        action: .cancelOrder(orderId: r.orderId),
                        isEnabled: canAct.isEnabled,
                        tooltip: canAct.disabledReason,
                        style: .overlayButton(title: canAct.title, sign: nil, isDestructive: canAct.isDestructive, isOnSelectedRow: isFocusedSel)
                    ))
                }
                controls.append(RowControl(
                    id: "chart:\(r.orderId)",
                    rowIdentity: rowId,
                    frame: chartRect,
                    action: .orderChart(orderId: r.orderId, symbol: r.underlyingSymbol),
                    isEnabled: true,
                    tooltip: localizer.string("portfolio.action.showOnChart"),
                    style: .overlayButton(title: nil, sign: .icon(.chartLine), isDestructive: false, isOnSelectedRow: isFocusedSel)
                ))

            case .done(let d):
                let isFocusedSel = d.isSelected && !theme.isWindowInactive
                if d.isRejected {
                    let cRect = inRowDoneActionRect(isRejected: true, in: line1)
                    controls.append(RowControl(
                        id: "clear:\(d.entityId)",
                        rowIdentity: rowId,
                        frame: cRect,
                        action: .clearRejected(entityId: d.entityId),
                        isEnabled: true,
                        tooltip: nil,
                        style: .overlayButton(title: localizer.string("portfolio.action.clear"), sign: nil, isDestructive: false, isOnSelectedRow: isFocusedSel)
                    ))
                } else if let moment = d.happenedAt {
                    let rRect = inRowDoneActionRect(isRejected: false, in: line1)
                    controls.append(RowControl(
                        id: "replay:\(d.entityId)",
                        rowIdentity: rowId,
                        frame: rRect,
                        action: .replayButton(entityId: d.entityId, symbol: d.underlyingSymbol, happenedAt: moment),
                        isEnabled: true,
                        tooltip: nil,
                        style: .overlayButton(title: localizer.string("portfolio.action.replayThisMoment"), sign: nil, isDestructive: false, isOnSelectedRow: isFocusedSel)
                    ))
                }
            case .doneCaption, .emptyWorking:
                break
            }

        case .filled:
            guard owner.filledFlatEntries.indices.contains(rowIndex),
                  case .fill(let r) = owner.filledFlatEntries[rowIndex] else { return nil }
            let isFocusedSel = r.isSelected && !theme.isWindowInactive
            let repRect = inRowDoneActionRect(isRejected: false, in: line1)
            controls.append(RowControl(
                id: "replay:\(r.executionId)",
                rowIdentity: rowId,
                frame: repRect,
                action: .replayButton(entityId: r.executionId, symbol: r.underlyingSymbol, happenedAt: r.happenedAt),
                isEnabled: true,
                tooltip: nil,
                style: .overlayButton(title: localizer.string("portfolio.action.replayThisMoment"), sign: nil, isDestructive: false, isOnSelectedRow: isFocusedSel)
            ))

        case .cancelled:
            let rows = owner.portfolioViewModel.cancelledTab.rows
            guard rows.indices.contains(rowIndex) else { return nil }
            let r = rows[rowIndex]
            guard let moment = r.happenedAt else { return nil }
            let isFocusedSel = r.isSelected && !theme.isWindowInactive
            let repRect = inRowDoneActionRect(isRejected: false, in: line1)
            controls.append(RowControl(
                id: "replay:\(r.orderId)",
                rowIdentity: rowId,
                frame: repRect,
                action: .replayButton(entityId: r.orderId, symbol: r.underlyingSymbol, happenedAt: moment),
                isEnabled: true,
                tooltip: nil,
                style: .overlayButton(title: localizer.string("portfolio.action.replayThisMoment"), sign: nil, isDestructive: false, isOnSelectedRow: isFocusedSel)
            ))
        }

        guard let firstMinX = controls.map(\.frame.minX).min() else { return nil }
        return HoverActionsPlacement(
            rowIndex: rowIndex,
            rowIdentity: rowId,
            controls: controls,
            cutX: firstMinX - Self.buttonCutMargin
        )
    }

    /// If `rowIndex` currently shows hover row buttons, returns `firstButton.minX - 4` so drawn figures of THIS row
    /// reaching past that line go to opacity 0 (`ROW-BUTTONS.md` §3).
    private func rowButtonsCutX(forRow rowIndex: Int, in owner: PortfolioTableView) -> CGFloat? {
        guard let placement = hoverActionsPlacement(in: owner),
              placement.rowIndex == rowIndex else { return nil }
        return placement.cutX
    }

    /// Single source of truth for controls currently shown for `rowIndex` (its hover action buttons plus any inline row controls).
    fileprivate func shownControls(
        at rowIndex: Int,
        in owner: PortfolioTableView,
        includeInlineControls: Bool = true
    ) -> [RowControl] {
        guard let rowId = rowIdentity(at: rowIndex, in: owner) else { return [] }
        let wholeRow = rect(ofRow: rowIndex)
        guard wholeRow.width > 0, wholeRow.height > 0 else { return [] }
        let theme = owner.theme
        let localizer = owner.localizer
        var out: [RowControl] = []

        if let hoverPlacement = hoverActionsPlacement(in: owner), hoverPlacement.rowIndex == rowIndex {
            out.append(contentsOf: hoverPlacement.controls)
        }

        guard includeInlineControls else { return out }
        let cutX = rowButtonsCutX(forRow: rowIndex, in: owner)

        switch tabKind {
        case .positions:
            let rows = owner.portfolioViewModel.positionsTab.rows
            guard rows.indices.contains(rowIndex) else { return out }
            let r = rows[rowIndex]
            let isFocusedSel = (r.isSelected || r.isMultiSelected) && !theme.isWindowInactive

            if r.kind == .position {
                if Self.leadsToOrders(r),
                   let primaryOrderId = r.primaryWorkingOrderId,
                   let placement = positionOrderChipPlacement(for: r, rowIndex: rowIndex, in: wholeRow, owner: owner, maxRightX: cutX) {
                    out.append(RowControl(
                        id: "order-chip:\(primaryOrderId)",
                        rowIdentity: rowId,
                        frame: placement.frame,
                        action: .positionOrderChip(symbol: r.underlyingSymbol, primaryOrderId: primaryOrderId),
                        isEnabled: true,
                        tooltip: r.workingOrderChipTooltip,
                        style: .orderChip(
                            text: placement.drawnText,
                            spokenText: placement.fullText,
                            alignsLeftWhenShort: placement.alignsLeftWhenShort,
                            isOnSelectedRow: isFocusedSel
                        )
                    ))
                }
                if let oid = r.primaryWorkingOrderId {
                    let rowRect = firstLine(of: wholeRow)
                    for (fOrd, origIdx) in owner.positionsFittedColumnIndices.enumerated() where origIdx > 0 && fOrd < owner.positionsTracks.count {
                        let cellIdx = origIdx - 1
                        guard r.cells.indices.contains(cellIdx), r.cells[cellIdx].hasPendingChange else { continue }
                        let tr = owner.positionsTracks[fOrd]
                        let cellRect = CGRect(x: tr.x, y: rowRect.minY, width: tr.width, height: rowRect.height)
                        if let cutX, cellRect.maxX > cutX { continue }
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
            guard owner.ordersFlatEntries.indices.contains(rowIndex) else { return out }
            let lineRect = firstLine(of: wholeRow)
            switch owner.ordersFlatEntries[rowIndex] {
            case .working(let r):
                if let pend = r.pendingModification, let track = owner.ordersTracks.first(where: { $0.id == "state" }) {
                    let parts = pendingChangeRects(pend.summaryChipText, in: stateRect(of: r, track: track, in: lineRect), cutX: cutX)
                    if cutX.map({ parts.drop.maxX <= $0 }) ?? true {
                        if parts.words.width > 0 {
                            out.append(RowControl(
                                id: "pending-review:\(r.orderId)",
                                rowIdentity: rowId,
                                frame: parts.words,
                                action: .orderPendingReview(orderId: r.orderId),
                                isEnabled: true,
                                tooltip: pend.summaryChipText,
                                style: .inlineControl(.pendingWords)
                            ))
                        }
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
                }
            case .done(let d):
                if let timeTrack = owner.ordersTracks.first(where: { $0.id == "time" }),
                   let tm = d.timeLabel, let moment = d.happenedAt, !d.isRejected {
                    let tRect = CGRect(x: timeTrack.x, y: lineRect.minY, width: timeTrack.width, height: lineRect.height)
                    let drawnMaxX = tRect.minX + 4 + min(tRect.width - 8, ceil(KeelTypography.measureSingleLine(tm, font: KeelTypography.figures(ofSize: 13)).width))
                    if cutX.map({ drawnMaxX <= $0 }) ?? true {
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
                }
            case .doneCaption, .emptyWorking:
                break
            }

        case .filled:
            guard owner.filledFlatEntries.indices.contains(rowIndex),
                  case .fill(let r) = owner.filledFlatEntries[rowIndex],
                  let timeTrack = owner.filledTracks.first(where: { $0.id == "time" }) else { return out }
            let lineRect = firstLine(of: wholeRow)
            let tRect = CGRect(x: timeTrack.x, y: lineRect.minY, width: timeTrack.width, height: lineRect.height)
            out.append(RowControl(
                id: "time:\(r.executionId)",
                rowIdentity: rowId,
                frame: tRect,
                action: .replayTime(entityId: r.executionId, symbol: r.underlyingSymbol, happenedAt: r.happenedAt),
                isEnabled: true,
                tooltip: r.timeTooltip,
                style: .inlineControl(.replayTime)
            ))

        case .cancelled:
            let rows = owner.portfolioViewModel.cancelledTab.rows
            guard rows.indices.contains(rowIndex) else { return out }
            let r = rows[rowIndex]
            guard let moment = r.happenedAt, let timeTrack = owner.cancelledTracks.first(where: { $0.id == "time" }) else { return out }
            let lineRect = firstLine(of: wholeRow)
            let tRect = CGRect(x: timeTrack.x, y: lineRect.minY, width: timeTrack.width, height: lineRect.height)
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

        return out
    }

    private func accessibilityName(for control: RowControl, in owner: PortfolioTableView) -> String {
        switch control.style {
        case .overlayButton(let title, _, _, _):
            if let title, !title.isEmpty { return title }
            return control.tooltip ?? ""
        case .orderChip(_, let spokenText, _, _):
            return control.tooltip ?? spokenText
        case .inlineControl(.replayTime):
            return owner.localizer.string("portfolio.action.replayThisMoment")
        case .inlineControl(.pendingWords):
            return control.tooltip ?? ""
        case .inlineControl(.pendingDrop):
            return owner.localizer.string("portfolio.action.clear")
        }
    }

    /// Executes a row control using ONLY the remembered entity ids carried in `action` (never a row number).
    /// `Add…`, `Reduce…`, and `Close…` also select their row; `Modify…` and `Replay This Moment` leave the selection as it is (`ROW-BUTTONS.md` §2).
    private func perform(_ action: RowControlAction, anchorRect: CGRect, in owner: PortfolioTableView) {
        owner.noteControlPerformed()
        switch action {
        case .positionAction(let positionId, let kind):
            if kind == .add || kind == .reduce || kind == .close {
                owner.onSelectWorkspaceItem?(.position(id: positionId), [])
            }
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
            owner.onOpenModifyOrderPopover?(orderId, owner.convert(anchorRect, from: self))
        case .cancelOrder(let orderId):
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

    /// What the pointer is on inside `row`: hover row buttons, inline row controls, and cell tooltips (`A71`, `A166`, `A225`).
    private func thing(at point: CGPoint, row: Int, in owner: PortfolioTableView) -> (control: RowControlIdentity?, rect: CGRect?, help: String?) {
        guard row >= 0 else { return (nil, nil, nil) }
        let place = rect(ofRow: row), localizer = owner.localizer
        func isIn(_ id: String, _ tracks: [PortfolioTableView.ResolvedTrack]) -> Bool {
            tracks.contains { $0.id == id && point.x >= $0.x && point.x < $0.x + $0.width }
        }

        // 1. Check shown row controls (hover overlay buttons, order chip, pending edits, replay time) on `row`.
        if let control = shownControls(at: row, in: owner).first(where: { $0.frame.contains(point) }) {
            let highlighted = control.isEnabled ? control.identity : nil
            let rect: CGRect? = control.isEnabled ? control.frame : nil
            return (highlighted, rect, control.tooltip)
        }

        let cutX = rowButtonsCutX(forRow: row, in: owner)

        switch tabKind {
        case .positions:
            let rows = owner.portfolioViewModel.positionsTab.rows
            guard rows.indices.contains(row) else { return (nil, nil, nil) }
            let item = rows[row]
            let placement = positionOrderChipPlacement(for: item, rowIndex: row, in: place, owner: owner, maxRightX: cutX)
            if let placement, placement.frame.contains(point) {
                return (nil, nil, owner.isPositionsWide ? item.workingOrderChipTooltip : (item.workingOrderChipTooltip ?? placement.fullText))
            }
            let omittedOrderHelp: String?
            if !owner.isPositionsWide, let chip = Self.orderChip(of: item) {
                if placement == nil || placement?.isOrderPartOmitted == true {
                    omittedOrderHelp = item.workingOrderChipTooltip ?? chip.text
                } else {
                    omittedOrderHelp = nil
                }
            } else {
                omittedOrderHelp = nil
            }
            let column = column(at: point), fitted = owner.positionsFittedColumnIndices
            if column == 0 {
                if let halted = item.haltedHelp, let tagRect = positionHaltedTagRect(for: item, rowIndex: row, in: place, owner: owner), tagRect.contains(point) {
                    return (nil, nil, halted)
                }
                let shownTitle = Self.displayedSymbolTitle(of: item, rowIndex: row, owner: owner)
                if owner.isPositionsWide && shownTitle == item.symbolTitle {
                    return (nil, nil, item.subtitleName.isEmpty || item.subtitleName == item.symbolTitle ? nil : item.subtitleName)
                }
                var parts: [String] = []
                if shownTitle != item.symbolTitle {
                    parts.append(item.symbolTitle)
                } else if let symTrack = owner.positionsTracks.first {
                    let symFont = Self.nameFont(of: item)
                    let rawNameRoom = max(20, symTrack.width - 8)
                    if ceil(KeelTypography.measureSingleLine(shownTitle, font: symFont).width) > rawNameRoom {
                        parts.append(item.symbolTitle)
                    }
                }
                if !item.subtitleName.isEmpty, item.subtitleName != item.symbolTitle, !parts.contains(item.subtitleName) {
                    parts.append(item.subtitleName)
                }
                if let omittedOrderHelp {
                    parts.append(omittedOrderHelp)
                }
                return (nil, nil, parts.isEmpty ? nil : parts.joined(separator: "\n"))
            }
            if let cutX, point.x >= cutX { return (nil, nil, nil) }
            guard fitted.indices.contains(column), item.cells.indices.contains(fitted[column] - 1) else {
                return (nil, nil, omittedOrderHelp)
            }
            let cellTip = item.cells[fitted[column] - 1].tooltip
            if let cellTip, let omittedOrderHelp {
                return (nil, nil, "\(cellTip)\n\(omittedOrderHelp)")
            }
            return (nil, nil, cellTip ?? omittedOrderHelp)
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
                if isIn("sym", owner.ordersTracks) {
                    let parts = [order.haltedHelp, order.isDelayed ? localizer.string("tradeDetail.tip.delayed") : nil].compactMap(\.self)
                    return (nil, nil, parts.isEmpty ? nil : parts.joined(separator: "\n"))
                }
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
            guard rows.indices.contains(row) else { return (nil, nil, nil) }
            if isIn("reason", owner.cancelledTracks) { return (nil, nil, rows[row].reasonText) }
            if let track = owner.cancelledTracks.first(where: { $0.id == "ord" }), isIn("ord", owner.cancelledTracks) {
                let body = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
                if !KeelTypography.fits(rows[row].orderSummaryText, font: body, width: track.width - 8) {
                    return (nil, nil, rows[row].orderSummaryText)
                }
            }
            guard rows[row].happenedAt != nil else { return (nil, nil, nil) }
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

        // 1. Controls in the row (hover action buttons, order chip, pending edit, replay time) act on mouseUp only (`A166`).
        // A click in the 5 pt gap between two buttons misses every button frame and falls through to select the row (`ROW-BUTTONS.md` §2).
        if let control = shownControls(at: rIdx, in: owner).first(where: { $0.frame.contains(pt) }) {
            lastRowClickIdentity = nil
            var isCancelHeld = false
            if case .cancelOrder = control.action {
                isCancelHeld = event.clickCount > 1 || owner.cancelHeldUntil.map { owner.clock.now < $0 } == true
            }
            if owner.isControlPressGuarded || !control.isEnabled || isCancelHeld {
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
        if !visible.contains(pt) || !isExposedAt(winPt) {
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
            let found = thing(at: pt, row: rIdx, in: owner)
            controlUnderPointer = found.control
            controlUnderPointerRect = found.rect
            if toolTip != found.help { toolTip = found.help }
            owner.lastPointerSpot = owner.currentPointerSpot()
            syncRowActionsOverlay()
        }
    }

    override public func rightMouseDown(with event: NSEvent) {
        guard let owner else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let rIdx = row(at: pt)
        guard rIdx >= 0 else { return }
        guard var menu = menu(ofRow: rIdx, in: owner), !menu.items.isEmpty else { return }
        menu.mayCancelUnasked = !owner.isControlPressGuarded && !(owner.needsPostChangeNilSpotCheck && owner.lastPointerSpot == nil)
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

        switch r.kind {
        case .position:
            guard let pid = r.positionId else { return }

            // Editable cell click / double-click (`Qty`, `Entry`, `Stop`, `Target`).
            for (fOrd, origIdx) in owner.positionsFittedColumnIndices.enumerated() where origIdx > 0 && fOrd < owner.positionsTracks.count {
                let tr = owner.positionsTracks[fOrd]
                let cellRect = CGRect(x: tr.x, y: wholeRow.minY, width: tr.width, height: wholeRow.height)
                guard cellRect.contains(point) else { continue }
                // Only the columns made for editing take a figure: the quantity of a position is not one of them (`A244`).
                if let editCol = tr.editableColumn {
                    if clickCount == 2 {
                        if owner.onBeginCellEdit?(pid, editCol) == true {
                            return
                        }
                    } else {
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
                let targetRect = inRowGenericActionRects(actions: r.hoverActions, in: rowRect)
                    .first(where: { $0.1.id.hasPrefix("pf-wm-") })?.0 ?? rowRect
                owner.onOpenModifyOrderPopover?(oid, owner.convert(targetRect, from: self))
            }

        default:
            break
        }
    }

    private func handleOrdersRowBodyClick(rowIndex: Int, clickCount: Int, owner: PortfolioTableView) {
        guard owner.ordersFlatEntries.indices.contains(rowIndex) else { return }

        switch owner.ordersFlatEntries[rowIndex] {
        case .working(let r):
            owner.onSelectWorkspaceItem?(.order(id: r.orderId), [])
            if clickCount == 2, r.actions.first?.isEnabled == true {
                let (modRect, _, _) = workingOrderActionRects(in: firstLine(of: rect(ofRow: rowIndex)), actions: r.actions)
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

        let rowId = rowIdentity(at: index, in: owner)
        let isHovered = (rowId != nil && owner.hoveredRowIdentity == rowId)
        let isFocusedSel = (r.isSelected || r.isMultiSelected) && !theme.isWindowInactive
        let pillRect = wholeRow.insetBy(dx: 4, dy: 0)
        let cutX = rowButtonsCutX(forRow: index, in: owner)

        if r.kind == .sectionHeader {
            let maxW = cutX.map { max(20, $0 - 18) } ?? max(120, bounds.width - 36)
            KeelTypography.drawSingleLine(
                r.symbolTitle,
                in: CGRect(x: 18, y: rowRect.minY + 10, width: min(max(120, bounds.width - 36), maxW), height: 14),
                font: KeelTypography.font(.subheadline, tabularDigits: false),
                color: theme.muted,
                alignment: .left
            )
            return
        }

        if r.isSelected || r.isMultiSelected {
            let selFill = theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused
            KeelDrawing.fillRoundedRect(pillRect, radius: 7, color: selFill)
            // Under the pointer a blue row also takes its hover ground over the blue (`ROW-BUTTONS.md` §5.3).
            if isHovered && r.kind != .groupSubtotal && r.kind != .totalFooter {
                KeelDrawing.fillRoundedRect(pillRect, radius: 7, color: theme.hoverOverlay)
            }
        } else if isHovered && r.kind != .groupSubtotal && r.kind != .totalFooter {
            KeelDrawing.fillRoundedRect(pillRect, radius: 7, color: theme.hoverOverlay)
        }

        if r.kind == .orderSentenceSubrow {
            let fg = isFocusedSel ? theme.onTint : theme.muted
            let maxW = cutX.map { max(20, $0 - 28) } ?? max(80, bounds.width - 40)
            KeelTypography.drawSingleLine(
                r.symbolTitle,
                in: CGRect(x: 28, y: rowRect.minY, width: min(max(80, bounds.width - 40), maxW), height: rowRect.height),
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

            if cell.hasPendingChange, let from = cell.pendingFromText, let to = cell.pendingToText {
                if let cutX, cellRect.maxX > cutX { continue }
                if cell.isCellSelected {
                    KeelDrawing.strokeRoundedRect(cellRect.insetBy(dx: 1, dy: 3), radius: 5, lineWidth: 1.5, color: theme.tint)
                }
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
                // The pencil stands in front of the words, which end where they always end; in a narrow column they give way to it.
                let change = "\(from) \u{2192} \(to)", room = parts.remainder.insetBy(dx: 2, dy: 0)
                let start = max(room.minX, room.maxX - KeelTypography.measureSingleLine(change, font: font).width - Self.pencilRoom)
                KeelDrawing.drawIcon(.pencil, box: 13, in: CGRect(x: start, y: room.midY - 6.5, width: 13, height: 13), color: color)
                let words = CGRect(x: start + Self.pencilRoom, y: room.minY, width: max(0, room.maxX - start - Self.pencilRoom), height: room.height)
                KeelTypography.drawSingleLine(change, in: words, font: font, color: color, alignment: .right)
                KeelDrawing.drawIcon(.xmark, box: 13, in: parts.slice, color: color)
                continue
            }

            let isUnrealized = cell.columnKey == PortfolioColumnId.unrealized.rawValue
            // A sum has no percentage, but may have a mark before it.
            let cellText = isUnrealized && owner.positionsDropPercent && r.kind != .groupSubtotal
                ? cell.text.components(separatedBy: " ")[0]
                : cell.text
            let display = cell.text == KeelFormat.emDash ? "\u{2013}" : cell.extraLegCountBadge.map { "\(cellText) \($0)" } ?? cellText
            var figureRect = cellRect.insetBy(dx: 4, dy: 0)
            let usesFigures = tr.isNumeric && !(tr.columnId.map(PortfolioTableView.dateColumns.contains) ?? false)
            let baseCellFont = usesFigures ? numCellFont : textCellFont
            let fitsWithShrink = owner.isPositionsWide
                ? (isUnrealized || (r.kind == .groupSubtotal && cell.tooltip != nil))
                : (isUnrealized || tr.columnId == .unrealized || tr.columnId == .dayPnL || tr.columnId == .marketValue || (r.kind == .groupSubtotal && cell.tooltip != nil))
            let resolvedCellFont = fitsWithShrink
                ? PeekFittingText.font(for: display, size: r.kind == .groupSubtotal ? 12 : 13, smallest: 11, weight: .regular, figures: usesFigures, width: figureRect.width)
                : baseCellFont
            figureRect.size.width -= PortfolioTableView.pointInset(cellText, in: tr, font: resolvedCellFont)

            // Row under the pointer: any cell whose drawn text reaches past `cutX` (left of its buttons) disappears whole (`ROW-BUTTONS.md` §3).
            if let cutX, !display.isEmpty {
                let drawnMaxX: CGFloat
                if tr.isNumeric {
                    drawnMaxX = figureRect.maxX
                } else {
                    drawnMaxX = figureRect.minX + min(figureRect.width, ceil(KeelTypography.measureSingleLine(display, font: resolvedCellFont).width))
                }
                if drawnMaxX > cutX { continue }
                // A left-aligned text that stays is given no room past the line either.
                if !tr.isNumeric, figureRect.maxX > cutX { figureRect.size.width = max(0, cutX - figureRect.minX) }
            }

            // `Last` tick flash pill (`FEATURE-SPEC.md` §2)
            if cell.flashDirection != 0 && !theme.reduceMotion && !isFocusedSel {
                let flashFill = cell.flashDirection > 0 ? theme.riseSoft : theme.fallSoft
                KeelDrawing.fillRoundedRect(cellRect.insetBy(dx: 2, dy: 4), radius: 4, color: flashFill)
            }

            if cell.isCellSelected {
                KeelDrawing.strokeRoundedRect(cellRect.insetBy(dx: 1, dy: 3), radius: 5, lineWidth: 1.5, color: theme.tint)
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
                let isChosen = r.isSelected || r.isMultiSelected
                if isChosen || isHovered && r.kind != .groupSubtotal && r.kind != .totalFooter {
                    // The row under the pointer is grey from its first letter on, not only behind the name (A123). Only the left end is
                    // round: a round end on the right leaves gaps where the other columns go on (A190).
                    NSGraphicsContext.saveGraphicsState()
                    NSBezierPath(rect: CGRect(x: sx, y: wholeRow.minY, width: symTrack.x + symTrack.width - 4, height: wholeRow.height)).addClip()
                    let pinnedPill = CGRect(x: sx + 4, y: wholeRow.minY, width: symTrack.width + 20, height: wholeRow.height)
                    if isChosen {
                        KeelDrawing.fillRoundedRect(pinnedPill, radius: 7, color: theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused)
                        if isHovered && r.kind != .groupSubtotal && r.kind != .totalFooter {
                            KeelDrawing.fillRoundedRect(pinnedPill, radius: 7, color: theme.hoverOverlay)
                        }
                    } else {
                        KeelDrawing.fillRoundedRect(pinnedPill, radius: 7, color: theme.hoverOverlay)
                    }
                    NSGraphicsContext.restoreGraphicsState()
                }
            }

            let shownTitle = Self.displayedSymbolTitle(of: r, rowIndex: index, owner: owner)
            let symFont = Self.nameFont(of: r)
            let nameX = symX + 4
            let colRight = min(symX + symTrack.width - 4, cutX ?? .infinity)
            let nameRoom = max(18, colRight - nameX)
            let chipPlacement = positionOrderChipPlacement(for: r, rowIndex: index, in: wholeRow, owner: owner, maxRightX: cutX)
            let delayedOnLine2 = !owner.isPositionsWide && Self.delayedTagOnLine2(r, rowIndex: index, column: symTrack.width, owner: owner)
            let isMarkedByColor = owner.isPositionsWide && r.isAdjusted && !Self.hasRoomForAdjustedTag(r, rowIndex: index, room: nameRoom, owner: owner)
            let symColor = isFocusedSel ? theme.onTint : isMarkedByColor ? theme.warning : (r.kind == .groupSubtotal ? theme.muted : theme.text)
            let tags = Self.line1NameTags(of: r, rowIndex: index, includeDelayed: !delayedOnLine2, owner: owner)
            let haltedWord = owner.localizer.string("trade.halted")
            let hasLine1Halted = (r.haltedHelp != nil) && (tags.first?.text == haltedWord)
            let rawSymW = ceil(KeelTypography.measureSingleLine(shownTitle, font: symFont).width)
            let symDrawW: CGFloat
            if hasLine1Halted, let haltedTag = tags.first {
                let haltedW = KeelTagView.measuredSize(for: haltedTag).width
                if nameRoom >= haltedW + 24 {
                    symDrawW = rawSymW + 6 + haltedW <= nameRoom ? nameRoom : max(18, nameRoom - haltedW - 6)
                } else {
                    symDrawW = nameRoom
                }
            } else {
                symDrawW = nameRoom
            }
            KeelTypography.drawSingleLine(
                shownTitle,
                in: CGRect(x: nameX, y: rowRect.minY, width: symDrawW, height: rowRect.height),
                font: symFont,
                color: symColor,
                alignment: .left
            )
            var x = nameX + min(rawSymW, symDrawW) + 6
            for (tagIndex, tag) in tags.enumerated() {
                let size = KeelTagView.measuredSize(for: tag)
                if tagIndex == 0 && hasLine1Halted {
                    if nameRoom >= size.width + 24 {
                        let tagX = min(x, nameX + nameRoom - size.width)
                        KeelTagView.draw(
                            model: tag,
                            in: CGRect(x: tagX, y: rowRect.midY - size.height * 0.5, width: size.width, height: size.height),
                            theme: theme,
                            isOnFocusedSelectedRow: isFocusedSel
                        )
                        x = tagX + size.width + 4
                    }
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
            if !owner.isPositionsWide, wholeRow.height > baseRowHeight + 0.5 {
                let leadingTags = Self.line2LeadingTags(forRow: index, row: r, symColW: symTrack.width, owner: owner)
                if !leadingTags.isEmpty {
                    let line2 = CGRect(x: wholeRow.minX, y: wholeRow.minY + baseRowHeight, width: wholeRow.width, height: Self.twoLineHeight - baseRowHeight)
                    var l2x = symX + 4
                    for tag in leadingTags {
                        let ts = KeelTagView.measuredSize(for: tag)
                        if let cutX, l2x + ts.width > cutX { break }
                        KeelTagView.draw(
                            model: tag,
                            in: CGRect(x: l2x, y: (line2.midY - ts.height * 0.5).rounded(), width: ts.width, height: ts.height),
                            theme: theme,
                            isOnFocusedSelectedRow: isFocusedSel
                        )
                        l2x += ts.width + 4
                    }
                }
            }
            if (!orderChipsOverlay.isOverlayEnabled || chipControl == nil),
               let chip = Self.orderChip(of: r),
               let place = chipControl?.frame ?? chipPlacement?.frame {
                let drawModel = chipPlacement.map {
                    KeelTagModel(text: $0.drawnText, tone: chip.tone, isCompact: chip.isCompact)
                } ?? chip
                KeelTagView.draw(model: drawModel, in: place, theme: theme, isOnFocusedSelectedRow: isFocusedSel)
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

        // Inline fallback when `rowActionsOverlay.isOverlayEnabled == false` (tests only).
        if !rowActionsOverlay.isOverlayEnabled {
            let overlayControls = rowControls.filter {
                if case .overlayButton = $0.style { return true }
                return false
            }
            if !overlayControls.isEmpty {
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

    /// Pre-A165 wide two-line row height for an option whose contract and mark do not fit side by side: 36 + 24 (`A195`).
    fileprivate static let wideTwoLineHeight: CGFloat = 60
    /// Narrow two-line row height (36 pt line 1 + 30 pt line 2 for marks/tags when narrow, `A195`).
    fileprivate static let twoLineHeight: CGFloat = 66

    /// Displayed contract title using the table's shared form (`0..2`) or per-row Form 3 override (`A195` rounds 2 & 3).
    fileprivate static func displayedSymbolTitle(
        of row: PortfolioPositionsTableRowViewModel,
        rowIndex: Int,
        owner: PortfolioTableView
    ) -> String {
        guard row.kind == .position else { return row.symbolTitle }
        let form = owner.positionsRowNameForms[rowIndex] ?? owner.positionsOptionNameForm
        guard row.symbolTitleForms.indices.contains(form) else { return row.symbolTitle }
        return row.symbolTitleForms[form]
    }

    fileprivate static func nameFont(of row: PortfolioPositionsTableRowViewModel) -> NSFont {
        row.kind == .groupSubtotal
            ? KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
            : KeelTypography.systemFont(ofSize: 14, weight: row.isChildOfMultiRowGroup ? .medium : .semibold, tabularDigits: false)
    }

    fileprivate static func orderChip(of row: PortfolioPositionsTableRowViewModel) -> KeelTagModel? {
        row.workingOrderChipText.map { text in
            KeelTagModel(
                text: row.workingOrderMoreBadge.map { "\(text) \($0)" } ?? text,
                tone: row.kind == .draft ? .info : .orderChip,
                isCompact: false
            )
        }
    }

    /// All tags standing behind a row's name when everything fits on line 1 (`Halted`, `Adj`, `Delayed`, `A245` P1).
    fileprivate static func allLine1Tags(
        of row: PortfolioPositionsTableRowViewModel,
        owner: PortfolioTableView
    ) -> [KeelTagModel] {
        var tags = requiredLine1Tags(of: row, owner: owner)
        if row.isDelayed, row.kind == .position || row.kind == .loneWorkingOrder {
            tags.append(KeelTagModel(text: owner.localizer.string("phrase.delayed"), tone: .warning, isCompact: true))
        }
        return tags
    }

    /// Leading X of the order/exercise chip on line 1 behind `title` and `tags` (`A245` P1).
    fileprivate static func symbolLine1ChipX(
        symX: CGFloat,
        for row: PortfolioPositionsTableRowViewModel,
        title: String,
        tags: [KeelTagModel]
    ) -> CGFloat {
        var x = symX + 4 + ceil(KeelTypography.measureSingleLine(title, font: nameFont(of: row)).width) + 6
        for tag in tags {
            x += KeelTagView.measuredSize(for: tag).width + 4
        }
        return x
    }

    /// Single source of truth for the width inside the Symbol column required to draw `title`, `tags`, and `chip`
    /// WHOLE on line 1 with the exact insets (4 pt left/right) and gaps (6 pt after name, 4 pt between tags/chip)
    /// used by drawing (`A245` P1).
    fileprivate static func symbolLine1Width(
        for row: PortfolioPositionsTableRowViewModel,
        title: String,
        tags: [KeelTagModel],
        chip: KeelTagModel?
    ) -> CGFloat {
        var x: CGFloat = 4 + ceil(KeelTypography.measureSingleLine(title, font: nameFont(of: row)).width)
        if !tags.isEmpty || chip != nil {
            x += 6
            for (i, tag) in tags.enumerated() {
                x += KeelTagView.measuredSize(for: tag).width
                if i + 1 < tags.count || chip != nil {
                    x += 4
                }
            }
            if let chip {
                x += KeelTagView.measuredSize(for: chip).width
            }
        }
        return ceil(x + 4)
    }

    /// Only a position row with a working order opens Orders from its chip; exercise, draft, and lone-order marks do not (`A104`, `A166`).
    private static func leadsToOrders(_ row: PortfolioPositionsTableRowViewModel) -> Bool {
        row.kind == .position && row.primaryWorkingOrderId != nil
    }

    /// Tags that MUST fit beside the contract name (`Halted` and `Adj`, `A195` round 2).
    fileprivate static func requiredLine1Tags(of row: PortfolioPositionsTableRowViewModel, owner: PortfolioTableView) -> [KeelTagModel] {
        var tags: [KeelTagModel] = []
        if row.haltedHelp != nil {
            tags.append(KeelTagModel(text: owner.localizer.string("trade.halted"), tone: .danger, isCompact: true))
        }
        if row.isAdjusted {
            tags.append(KeelTagModel(text: owner.localizer.string("options.tag.adjusted"), tone: .warning, isCompact: true))
        }
        return tags
    }

    /// What stands behind the name on line 1 (`Halted`, `Adj` that fit on line 1, and `Delayed` when it fits on line 1).
    private static func line1NameTags(
        of row: PortfolioPositionsTableRowViewModel,
        rowIndex: Int,
        includeDelayed: Bool,
        owner: PortfolioTableView
    ) -> [KeelTagModel] {
        let moved = owner.positionsRowTagsOnLine2[rowIndex] ?? []
        var tags = requiredLine1Tags(of: row, owner: owner).filter { tag in
            !moved.contains(tag)
        }
        if includeDelayed && row.isDelayed {
            tags.append(KeelTagModel(text: owner.localizer.string("phrase.delayed"), tone: .warning, isCompact: true))
        }
        return tags
    }

    /// What stands behind the name: that trading is halted, that the contract is adjusted, that its price is delayed.
    private static func nameTags(of row: PortfolioPositionsTableRowViewModel, rowIndex: Int, owner: PortfolioTableView) -> [KeelTagModel] {
        line1NameTags(of: row, rowIndex: rowIndex, includeDelayed: true, owner: owner)
    }

    private static func hasRoomForAdjustedTag(
        _ row: PortfolioPositionsTableRowViewModel,
        rowIndex: Int,
        room: CGFloat,
        owner: PortfolioTableView
    ) -> Bool {
        guard row.isAdjusted else { return true }
        let adjustedText = owner.localizer.string("options.tag.adjusted")
        let title = displayedSymbolTitle(of: row, rowIndex: rowIndex, owner: owner)
        var x = ceil(KeelTypography.measureSingleLine(title, font: nameFont(of: row)).width) + 6
        for tag in nameTags(of: row, rowIndex: rowIndex, owner: owner) {
            let size = KeelTagView.measuredSize(for: tag)
            if tag.text == adjustedText {
                return x + size.width <= room
            }
            x += size.width + 4
        }
        return true
    }

    /// True when `Delayed` cannot fit whole on line 1 in narrow mode and moves to line 2 (`A195` round 2, `A245` P1).
    private static func delayedTagOnLine2(
        _ row: PortfolioPositionsTableRowViewModel,
        rowIndex: Int,
        column: CGFloat,
        owner: PortfolioTableView
    ) -> Bool {
        guard row.isDelayed, row.kind == .position || row.kind == .loneWorkingOrder else { return false }
        if owner.positionsRowTagsOnLine2[rowIndex]?.isEmpty == false { return true }
        let title = displayedSymbolTitle(of: row, rowIndex: rowIndex, owner: owner)
        let tags = line1NameTags(of: row, rowIndex: rowIndex, includeDelayed: true, owner: owner)
        return symbolLine1Width(for: row, title: title, tags: tags, chip: nil) > column
    }

    /// Leading tags placed on line 2 before any order/exercise mark in narrow mode (`A195` round 3):
    /// short expiry date first (quiet neutral tag), then any overflow `Halted`/`Adj`, then `Delayed`.
    private static func line2LeadingTags(
        forRow rowIndex: Int,
        row: PortfolioPositionsTableRowViewModel,
        symColW: CGFloat,
        owner: PortfolioTableView
    ) -> [KeelTagModel] {
        guard !owner.isPositionsWide, row.kind == .position || row.kind == .loneWorkingOrder else { return [] }
        var tags: [KeelTagModel] = []
        if owner.positionsRowDateOnLine2.contains(rowIndex), let dateText = row.optionLine2DateText {
            tags.append(KeelTagModel(text: dateText, tone: .neutral, isCompact: true))
        }
        if let overflow = owner.positionsRowTagsOnLine2[rowIndex] {
            tags.append(contentsOf: overflow)
        }
        if delayedTagOnLine2(row, rowIndex: rowIndex, column: symColW, owner: owner) {
            tags.append(KeelTagModel(text: owner.localizer.string("phrase.delayed"), tone: .warning, isCompact: true))
        }
        return tags
    }

    private func positionHaltedTagRect(
        for row: PortfolioPositionsTableRowViewModel,
        rowIndex: Int,
        in rowRect: CGRect,
        owner: PortfolioTableView
    ) -> CGRect? {
        guard row.haltedHelp != nil, let symTrack = owner.positionsTracks.first else { return nil }
        let haltedText = owner.localizer.string("trade.halted")
        let tag = KeelTagModel(text: haltedText, tone: .danger, isCompact: true)
        let size = KeelTagView.measuredSize(for: tag)
        let symX = symTrack.x + (enclosingScrollView?.contentView.bounds.origin.x ?? 0)
        if !owner.isPositionsWide {
            let leading = Self.line2LeadingTags(forRow: rowIndex, row: row, symColW: symTrack.width, owner: owner)
            if leading.contains(where: { $0.text == haltedText }) {
                let line2 = CGRect(x: rowRect.minX, y: rowRect.minY + baseRowHeight, width: rowRect.width, height: Self.twoLineHeight - baseRowHeight)
                var l2x = symX + 4
                for t in leading {
                    let ts = KeelTagView.measuredSize(for: t)
                    if t.text == haltedText {
                        return CGRect(x: l2x, y: (line2.midY - ts.height * 0.5).rounded(), width: ts.width, height: ts.height)
                    }
                    l2x += ts.width + 4
                }
            }
        }
        let nameX = symX + 4
        let nameRoom = max(20, symX + symTrack.width - 4 - nameX)
        let shownTitle = Self.displayedSymbolTitle(of: row, rowIndex: rowIndex, owner: owner)
        let rawSymW = ceil(KeelTypography.measureSingleLine(shownTitle, font: Self.nameFont(of: row)).width)
        let symDrawW = rawSymW + 6 + size.width <= nameRoom ? nameRoom : max(18, nameRoom - size.width - 6)
        let tagX = min(nameX + min(rawSymW, symDrawW) + 6, nameX + nameRoom - size.width)
        let line = firstLine(of: rowRect)
        return CGRect(x: tagX, y: line.midY - size.height * 0.5, width: size.width, height: size.height)
    }

    /// Wide rule (`A245` P1): uses the single `symbolLine1Width` measure; a whole mark wraps to line 2 only if it exceeds `column`.
    fileprivate static func needsTwoLines(
        _ row: PortfolioPositionsTableRowViewModel,
        rowIndex: Int,
        column: CGFloat,
        owner: PortfolioTableView
    ) -> Bool {
        guard let chip = orderChip(of: row) else { return false }
        let title = displayedSymbolTitle(of: row, rowIndex: rowIndex, owner: owner)
        let tags = nameTags(of: row, rowIndex: rowIndex, owner: owner)
        return symbolLine1Width(for: row, title: title, tags: tags, chip: chip) > column
    }

    /// Narrow rule (`A195` rounds 2 & 3, `A245` P1): uses the single `symbolLine1Width` measure; any mark that does not fit
    /// whole behind the displayed name + tags on line 1 (or when leading tags stand on line 2) moves whole onto line 2 (`66 pt`).
    private static func narrowChipOnLine2(
        _ row: PortfolioPositionsTableRowViewModel,
        rowIndex: Int,
        column: CGFloat,
        hasLeadingLine2: Bool,
        owner: PortfolioTableView
    ) -> Bool {
        guard let chip = orderChip(of: row) else { return false }
        if hasLeadingLine2 { return true }
        let title = displayedSymbolTitle(of: row, rowIndex: rowIndex, owner: owner)
        let tags = line1NameTags(of: row, rowIndex: rowIndex, includeDelayed: true, owner: owner)
        return symbolLine1Width(for: row, title: title, tags: tags, chip: chip) > column
    }

    /// Exact row height for a Positions row: `36 / 60` when wide, or `36 / 66` when narrow (`A195`, `A225`).
    /// Rows never grow taller for action buttons because the buttons stand inside the row under the pointer.
    fileprivate func resolvedPositionRowHeight(
        for row: PortfolioPositionsTableRowViewModel,
        rowIndex: Int,
        symColW: CGFloat,
        isWide: Bool,
        owner: PortfolioTableView
    ) -> CGFloat {
        let leadingLine2 = Self.line2LeadingTags(forRow: rowIndex, row: row, symColW: symColW, owner: owner)
        let chipOnLine2 = isWide
            ? Self.needsTwoLines(row, rowIndex: rowIndex, column: symColW, owner: owner)
            : Self.narrowChipOnLine2(row, rowIndex: rowIndex, column: symColW, hasLeadingLine2: !leadingLine2.isEmpty, owner: owner)
        let hasLine2Mark = !leadingLine2.isEmpty || chipOnLine2
        guard hasLine2Mark else { return Self.positionsRowHeight }
        return isWide ? Self.wideTwoLineHeight : Self.twoLineHeight
    }

    fileprivate struct PositionChipPlacement: Equatable {
        enum Line: Equatable {
            case line1AfterName
            case line2
        }

        let frame: CGRect
        let drawnText: String
        let fullText: String
        let isOrderPartOmitted: Bool
        let alignsLeftWhenShort: Bool
        let line: Line
    }

    private static func minimumShortOrderSample(for text: String) -> String {
        let firstToken = text.firstIndex(where: \.isWhitespace).map { String(text[..<$0]) } ?? text
        if firstToken.contains(where: { !$0.isASCII }) && firstToken.count > 2 {
            // CJK verbs join side and order type without a space; two characters represent one word.
            return String(firstToken.prefix(2)) + "\u{2026}"
        } else if firstToken.count < text.count {
            return firstToken + "\u{2026}"
        } else if firstToken.count > 2 {
            return String(firstToken.prefix(2)) + "\u{2026}"
        } else {
            return text
        }
    }

    private static func fitExerciseMark(
        exerciseText: String,
        orderPart: String?,
        in available: CGFloat,
        tone: KeelTagTone
    ) -> (drawnText: String, width: CGFloat, height: CGFloat, isOrderPartOmitted: Bool) {
        let minSize = KeelTagView.measuredSize(for: KeelTagModel(text: exerciseText, tone: tone, isCompact: false))
        guard let orderPart, !orderPart.isEmpty else {
            return (exerciseText, minSize.width, minSize.height, false)
        }
        let combined = "\(exerciseText) \u{00B7} \(orderPart)"
        let fullSize = KeelTagView.measuredSize(for: KeelTagModel(text: combined, tone: tone, isCompact: false))
        if fullSize.width <= available + 0.5 {
            return (combined, fullSize.width, fullSize.height, false)
        }
        let sampleOrder = minimumShortOrderSample(for: orderPart)
        let minCombinedW = KeelTagView.measuredSize(
            for: KeelTagModel(text: "\(exerciseText) \u{00B7} \(sampleOrder)", tone: tone, isCompact: false)
        ).width
        if minCombinedW <= available {
            return (combined, min(fullSize.width, floor(available)), fullSize.height, false)
        }
        return (exerciseText, minSize.width, minSize.height, true)
    }

    /// The \u{00D7} of a parked change at the end of its cell.
    private static let dropWidth: CGFloat = 20
    /// The pencil before the words of a change that waits, with the gap behind it: as wide as the pencil was as a letter, so that the words
    /// stand where they stood.
    static let pencilRoom: CGFloat = 14

    /// The line with the name and the figures.
    private func firstLine(of rowRect: CGRect) -> CGRect {
        CGRect(x: rowRect.minX, y: rowRect.minY, width: rowRect.width, height: min(rowRect.height, baseRowHeight))
    }

    /// Single source of truth for where and how a Positions mark (working order and/or sent exercise) stands (`A195`, `A225`).
    /// When `maxRightX` is set (the row under the pointer, whose buttons cover its right end, in a narrow window), the chip narrows with an ellipsis
    /// first, and drops only if less than 24 pt remain before `maxRightX` (`ROW-BUTTONS.md` §3).
    private func positionOrderChipPlacement(
        for row: PortfolioPositionsTableRowViewModel,
        rowIndex: Int,
        in rowRect: CGRect,
        owner: PortfolioTableView,
        maxRightX: CGFloat? = nil
    ) -> PositionChipPlacement? {
        guard let chip = Self.orderChip(of: row), let symTrack = owner.positionsTracks.first else { return nil }
        let symX = symTrack.x + (enclosingScrollView?.contentView.bounds.origin.x ?? 0)
        let size = KeelTagView.measuredSize(for: chip)
        let shownTitle = Self.displayedSymbolTitle(of: row, rowIndex: rowIndex, owner: owner)

        func clampedToCut(_ placement: PositionChipPlacement) -> PositionChipPlacement? {
            guard let maxRightX else { return placement }
            guard placement.frame.maxX > maxRightX else { return placement }
            let room = floor(maxRightX - placement.frame.minX)
            guard room >= 24 else { return nil }
            var clampedFrame = placement.frame
            clampedFrame.size.width = room
            return PositionChipPlacement(
                frame: clampedFrame,
                drawnText: placement.drawnText,
                fullText: placement.fullText,
                isOrderPartOmitted: placement.isOrderPartOmitted,
                alignsLeftWhenShort: true,
                line: placement.line
            )
        }

        // 1. Wide window: uses single `symbolLine1Width` / `symbolLine1ChipX` measure (mark stands WHOLE, no shortening, `A245` P1).
        if owner.isPositionsWide {
            if rowRect.height > baseRowHeight, Self.needsTwoLines(row, rowIndex: rowIndex, column: symTrack.width, owner: owner) {
                let frame = CGRect(x: symX + 4, y: rowRect.minY + baseRowHeight - 2, width: size.width, height: size.height)
                return clampedToCut(PositionChipPlacement(
                    frame: frame, drawnText: chip.text, fullText: chip.text,
                    isOrderPartOmitted: false, alignsLeftWhenShort: false, line: .line2
                ))
            }
            let tags = Self.nameTags(of: row, rowIndex: rowIndex, owner: owner)
            let chipX = Self.symbolLine1ChipX(symX: symX, for: row, title: shownTitle, tags: tags)
            let frame = CGRect(x: chipX, y: firstLine(of: rowRect).midY - size.height * 0.5, width: size.width, height: size.height)
            return clampedToCut(PositionChipPlacement(
                frame: frame, drawnText: chip.text, fullText: chip.text,
                isOrderPartOmitted: false, alignsLeftWhenShort: false, line: .line1AfterName
            ))
        }

        // 2. Narrow window (`A195` rounds 2 & 3, `A245` P1): every mark stands WHOLE behind the name when it fits, else WHOLE on line 2 (`36..<66`).
        let leadingLine2 = Self.line2LeadingTags(forRow: rowIndex, row: row, symColW: symTrack.width, owner: owner)
        if !Self.narrowChipOnLine2(row, rowIndex: rowIndex, column: symTrack.width, hasLeadingLine2: !leadingLine2.isEmpty, owner: owner) {
            let tags = Self.line1NameTags(of: row, rowIndex: rowIndex, includeDelayed: true, owner: owner)
            let chipX = Self.symbolLine1ChipX(symX: symX, for: row, title: shownTitle, tags: tags)
            let frame = CGRect(x: chipX, y: firstLine(of: rowRect).midY - size.height * 0.5, width: size.width, height: size.height)
            return clampedToCut(PositionChipPlacement(
                frame: frame, drawnText: chip.text, fullText: chip.text,
                isOrderPartOmitted: false, alignsLeftWhenShort: false, line: .line1AfterName
            ))
        }

        // Line 2 (`36..<66`)
        let line2 = CGRect(x: rowRect.minX, y: rowRect.minY + baseRowHeight, width: rowRect.width, height: Self.twoLineHeight - baseRowHeight)
        var line2ChipX = symX + 4
        if !leadingLine2.isEmpty {
            for (i, tag) in leadingLine2.enumerated() {
                line2ChipX += KeelTagView.measuredSize(for: tag).width + (i + 1 < leadingLine2.count ? 4 : 0)
            }
            line2ChipX += 6
        }
        let visibleMaxX = min(rowRect.maxX, enclosingScrollView?.contentView.bounds.maxX ?? rowRect.maxX)
        let effectiveMaxX = min(visibleMaxX - 8, maxRightX ?? .infinity)
        let line2FullAvail = max(0, effectiveMaxX - line2ChipX)
        if maxRightX != nil && line2FullAvail < 24 { return nil }
        let usableAvail = max(40, line2FullAvail)

        if size.width <= usableAvail + 0.5 {
            let frame = CGRect(x: line2ChipX, y: (line2.midY - size.height * 0.5).rounded(), width: size.width, height: size.height)
            return clampedToCut(PositionChipPlacement(
                frame: frame, drawnText: chip.text, fullText: chip.text,
                isOrderPartOmitted: false, alignsLeftWhenShort: false, line: .line2
            ))
        }

        if let exerciseText = row.exerciseText, !exerciseText.isEmpty {
            let orderPart: String? = row.workingOrderPartText.map { part in
                row.workingOrderMoreBadge.map { "\(part) \($0)" } ?? part
            }
            let fit = Self.fitExerciseMark(exerciseText: exerciseText, orderPart: orderPart, in: usableAvail, tone: chip.tone)
            let frame = CGRect(x: line2ChipX, y: (line2.midY - fit.height * 0.5).rounded(), width: fit.width, height: fit.height)
            return clampedToCut(PositionChipPlacement(
                frame: frame, drawnText: fit.drawnText, fullText: chip.text,
                isOrderPartOmitted: fit.isOrderPartOmitted, alignsLeftWhenShort: true, line: .line2
            ))
        }

        let clampedW = min(size.width, floor(usableAvail))
        let frame = CGRect(x: line2ChipX, y: (line2.midY - size.height * 0.5).rounded(), width: clampedW, height: size.height)
        return clampedToCut(PositionChipPlacement(
            frame: frame, drawnText: chip.text, fullText: chip.text,
            isOrderPartOmitted: false, alignsLeftWhenShort: true, line: .line2
        ))
    }

    private func positionOrderChipRect(
        for row: PortfolioPositionsTableRowViewModel,
        rowIndex: Int,
        in rowRect: CGRect,
        owner: PortfolioTableView
    ) -> CGRect? {
        positionOrderChipPlacement(for: row, rowIndex: rowIndex, in: rowRect, owner: owner)?.frame
    }

    fileprivate func shownActionRects(ofRow index: Int, in owner: PortfolioTableView) -> (row: CGRect, buttons: [CGRect]) {
        let place = rect(ofRow: index)
        let buttons = shownControls(at: index, in: owner, includeInlineControls: false).map(\.frame)
        return (place, buttons)
    }

    // MARK: - Variant C In-Row Hover Action Button Geometry (`ROW-BUTTONS.md` §§1–2)

    static let actionButtonHeight: CGFloat = 24
    static let actionButtonGap: CGFloat = 5
    static let buttonCutMargin: CGFloat = 4
    private static let actionButtonHorizontalPadding: CGFloat = 14
    private static let actionFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)

    /// Right edge of the last button: 4 pt inside the row pill's right edge (`availW - 8`, aligning with last-column figures,
    /// staying anchored to the visible right edge when scrolled sideways, `ROW-BUTTONS.md` §2).
    private var visibleTableRightEdge: CGFloat {
        min(bounds.maxX, enclosingScrollView?.contentView.bounds.maxX ?? bounds.maxX) - 8
    }

    private func positionActionButtonRects(
        for row: PortfolioPositionsTableRowViewModel,
        in lineRect: CGRect
    ) -> [(CGRect, PortfolioActionButtonViewModel)] {
        let font = Self.actionFont
        let btnH = Self.actionButtonHeight
        let btnY = (lineRect.midY - btnH * 0.5).rounded()
        var cursorX = visibleTableRightEdge
        var out: [(CGRect, PortfolioActionButtonViewModel)] = []
        for action in row.hoverActions.reversed() {
            let w = ceil(KeelTypography.measureSingleLine(action.title, font: font).width + Self.actionButtonHorizontalPadding)
            cursorX -= w
            out.append((CGRect(x: cursorX, y: btnY, width: w, height: btnH), action))
            cursorX -= Self.actionButtonGap
        }
        return out.reversed()
    }

    private func inRowGenericActionRects(
        actions: [PortfolioActionButtonViewModel],
        in lineRect: CGRect
    ) -> [(CGRect, PortfolioActionButtonViewModel)] {
        let font = Self.actionFont
        let btnH = Self.actionButtonHeight
        let btnY = (lineRect.midY - btnH * 0.5).rounded()
        var cursorX = visibleTableRightEdge
        var out: [(CGRect, PortfolioActionButtonViewModel)] = []
        for action in actions.reversed() {
            let w = ceil(KeelTypography.measureSingleLine(action.title, font: font).width + Self.actionButtonHorizontalPadding)
            cursorX -= w
            out.append((CGRect(x: cursorX, y: btnY, width: w, height: btnH), action))
            cursorX -= Self.actionButtonGap
        }
        return out.reversed()
    }

    /// The one hover button for a done/filled/cancelled row: `Clear` for rejected, `Replay This Moment` otherwise.
    private func inRowDoneActionRect(isRejected: Bool, in lineRect: CGRect) -> CGRect {
        let btnH = Self.actionButtonHeight
        let btnY = (lineRect.midY - btnH * 0.5).rounded()
        let title = owner?.localizer.string(isRejected ? "portfolio.action.clear" : "portfolio.action.replayThisMoment") ?? ""
        let width = ceil(KeelTypography.measureSingleLine(title, font: Self.actionFont).width + Self.actionButtonHorizontalPadding)
        return CGRect(x: visibleTableRightEdge - width, y: btnY, width: width, height: btnH)
    }

    /// Tests only: the parked change of a working order on Orders as it is shown now: its words (nil when only the \u{00D7}
    /// is left), its \u{00D7}, and the frames of the row's buttons, all in this table's coordinates (A225).
    func shownParkedChange(forOrderId orderId: String) -> (words: CGRect?, drop: CGRect, buttons: [CGRect])? {
        guard let owner, tabKind == .orders,
              let rowIdx = owner.ordersFlatEntries.firstIndex(where: {
                  if case .working(let r) = $0 { return r.orderId == orderId }
                  return false
              }) else { return nil }
        let controls = shownControls(at: rowIdx, in: owner)
        guard let drop = controls.first(where: { $0.id == "pending-drop:\(orderId)" }) else { return nil }
        let words = controls.first(where: { $0.id == "pending-review:\(orderId)" })?.frame
        let buttons = hoverActionsPlacement(in: owner).flatMap { $0.rowIndex == rowIdx ? $0.controls.map(\.frame) : nil } ?? []
        return (words, drop.frame, buttons)
    }

    func modifyButtonRect(forOrderId orderId: String) -> CGRect? {
        guard let owner else { return nil }
        switch tabKind {
        case .positions:
            let rows = owner.portfolioViewModel.positionsTab.rows
            guard let rowIdx = rows.firstIndex(where: {
                $0.orderId == orderId && ($0.kind == .loneWorkingOrder || $0.kind == .orderSentenceSubrow)
            }) else { return nil }
            return inRowGenericActionRects(actions: rows[rowIdx].hoverActions, in: firstLine(of: rect(ofRow: rowIdx)))
                .first(where: { $0.1.id.hasPrefix("pf-wm-") })?.0
        case .orders:
            guard let rowIdx = owner.ordersFlatEntries.firstIndex(where: {
                if case .working(let r) = $0 { return r.orderId == orderId }
                return false
            }), case .working(let order) = owner.ordersFlatEntries[rowIdx] else { return nil }
            return workingOrderActionRects(in: firstLine(of: rect(ofRow: rowIdx)), actions: order.actions).mod
        case .filled, .cancelled:
            return nil
        }
    }

    private func workingOrderActionRects(
        in lineRect: CGRect,
        actions: [PortfolioActionButtonViewModel]
    ) -> (mod: CGRect, cancel: CGRect, chart: CGRect) {
        let font = Self.actionFont
        let btnH = Self.actionButtonHeight
        let btnY = (lineRect.midY - btnH * 0.5).rounded()
        let rightEdge = visibleTableRightEdge
        let chartRect = CGRect(x: rightEdge - btnH, y: btnY, width: btnH, height: btnH)
        let canTitle = actions.count >= 2 ? actions[1].title : (owner?.localizer.string("portfolio.action.cancel") ?? "")
        let modTitle = actions.first?.title ?? (owner?.localizer.string("portfolio.action.modify") ?? "")
        let canW = ceil(KeelTypography.measureSingleLine(canTitle, font: font).width + Self.actionButtonHorizontalPadding)
        let modW = ceil(KeelTypography.measureSingleLine(modTitle, font: font).width + Self.actionButtonHorizontalPadding)
        let canRect = CGRect(x: chartRect.minX - Self.actionButtonGap - canW, y: btnY, width: canW, height: btnH)
        let modRect = CGRect(x: canRect.minX - Self.actionButtonGap - modW, y: btnY, width: modW, height: btnH)
        return (modRect, canRect, chartRect)
    }

    /// The room of a left-aligned text of the row under the pointer, ending at the line left of its buttons (`ROW-BUTTONS.md` §3).
    /// Only texts that end before the line are drawn, so this changes nothing that is seen; the room says it too.
    fileprivate static func clipped(_ rect: CGRect, to cutX: CGFloat?) -> CGRect {
        guard let cutX, rect.maxX > cutX else { return rect }
        return CGRect(x: rect.minX, y: rect.minY, width: max(0, cutX - rect.minX), height: rect.height)
    }

    /// Exact drawn horizontal extent of `drawWhole(_:in:font:color:)` so neighbour-row cut checks measure actual drawn text.
    private func measuredDrawnWholeWidth(_ text: String, in rect: CGRect, font: NSFont) -> CGFloat {
        guard !text.isEmpty, rect.width > 0 else { return 0 }
        let small = font.withSize(11)
        guard !KeelTypography.fits(text, font: font, width: rect.width), rect.height >= 28 else {
            return min(rect.width, ceil(KeelTypography.measureSingleLine(text, font: font).width))
        }
        let lines = KeelTypography.inTwoLines(text, font: small, width: rect.width)
        let widest = lines.map { ceil(KeelTypography.measureSingleLine($0, font: small).width) }.max() ?? 0
        return min(rect.width, widest)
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

    /// Where the state of a working order stands: fills its track; no room is kept for row buttons (`A225`).
    private func stateRect(of row: PortfolioWorkingOrderRowViewModel, track: PortfolioTableView.ResolvedTrack, in rowRect: CGRect) -> CGRect {
        let end = min(track.x + track.width - 4, endOfText(in: rowRect))
        return CGRect(x: track.x + 4, y: rowRect.minY, width: max(24, end - track.x - 4), height: rowRect.height)
    }

    /// The words of a parked change, which open its review, and the \u{00D7} right behind them, which drops it. The \u{00D7} is always there.
    /// In the row under the pointer (`cutX` set) the change ends left of its buttons (A225): the words are cut with "…" as
    /// Symbol is, and the \u{00D7} stands right behind them, never under a button. Without room even for a few words the
    /// \u{00D7} stays alone (`words` is empty); without room for the \u{00D7} the change is not shown (`drop.maxX > cutX`).
    private func pendingChangeRects(
        _ words: String,
        in rect: CGRect,
        cutX: CGFloat? = nil
    ) -> (words: CGRect, drop: CGRect, isShortened: Bool) {
        let font = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: true)
        let dropWidth: CGFloat = 20
        let leastWords: CGFloat = 24
        let whole = KeelTypography.measureSingleLine(words, font: font).width + 2
        guard let cutX, rect.minX + min(whole, max(leastWords, rect.width - dropWidth)) + dropWidth > cutX else {
            let width = min(whole, max(leastWords, rect.width - dropWidth))
            let drop = CGRect(x: rect.minX, y: rect.minY, width: dropWidth, height: rect.height).offsetBy(dx: width, dy: 0)
            return (CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height), drop, false)
        }
        let room = cutX - rect.minX - dropWidth
        let width = room >= leastWords ? min(whole, room) : 0
        let drop = CGRect(x: rect.minX + width, y: rect.minY, width: dropWidth, height: rect.height)
        return (CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height), drop, true)
    }

    private static func fitsInTwoLines(_ text: String, font: NSFont, width: CGFloat) -> Bool {
        guard width > 0 else { return false }
        if KeelTypography.fits(text, font: font, width: width) { return true }
        let lines = KeelTypography.inTwoLines(text, font: font, width: width)
        return lines.count <= 2 && lines.allSatisfy { KeelTypography.fits($0, font: font, width: width) }
    }

    private func drawOrdersRow(index: Int, in wholeRow: CGRect, owner: PortfolioTableView) {
        guard owner.ordersFlatEntries.indices.contains(index) else { return }
        let rowRect = firstLine(of: wholeRow)
        let theme = owner.theme
        let tracks = Dictionary(uniqueKeysWithValues: owner.ordersTracks.map { ($0.id, $0) })
        let rowId = rowIdentity(at: index, in: owner)
        let isHovered = (rowId != nil && owner.hoveredRowIdentity == rowId)
        let cutX = rowButtonsCutX(forRow: index, in: owner)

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
            let maxW = cutX.map { max(20, $0 - 18) } ?? max(120, bounds.width - 36)
            KeelTypography.drawSingleLine(
                cap,
                in: CGRect(x: 18, y: rowRect.minY + ((rowRect.height - 14) * 0.5).rounded() + 2, width: min(max(120, bounds.width - 36), maxW), height: 14),
                font: KeelTypography.font(.subheadline, tabularDigits: false),
                color: theme.muted,
                alignment: .left
            )

        case .working(let r):
            let isFocusedSel = r.isSelected && !theme.isWindowInactive
            let pill = wholeRow.insetBy(dx: 4, dy: 0)
            if r.isSelected {
                KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused)
                if isHovered {
                    KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.hoverOverlay)
                }
            } else if isHovered {
                KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.hoverOverlay)
            }

            let fg = isFocusedSel ? theme.onTint : theme.text
            let mutedFg = isFocusedSel ? theme.onTint : theme.muted

            // Column 0 (`Order`) never disappears; in a narrow window it clamps to `cutX` (`ROW-BUTTONS.md` §3).
            if let t = tracks["ord"] {
                let colRight = min(t.x + t.width - 4, cutX ?? .infinity)
                let cRect = CGRect(x: t.x + 4, y: rowRect.minY, width: max(18, colRight - (t.x + 4)), height: rowRect.height)
                let tag = KeelTagModel(text: owner.localizer.string("portfolio.outsideKeelTag"), tone: .neutral, isCompact: true)
                let ts = r.isPlacedInAnotherApp ? KeelTagView.measuredSize(for: tag) : .zero
                if r.isPlacedInAnotherApp && cRect.width >= ts.width + 30 {
                    let titleW = max(24, cRect.width - ts.width - 6)
                    drawWhole(r.titleText, in: CGRect(x: cRect.minX, y: cRect.minY, width: titleW, height: cRect.height), font: boldFont, color: fg)
                    KeelTagView.draw(model: tag, in: CGRect(x: cRect.maxX - ts.width, y: rowRect.midY - ts.height * 0.5, width: ts.width, height: ts.height), theme: theme, isOnFocusedSelectedRow: isFocusedSel)
                } else {
                    drawWhole(r.titleText, in: cRect, font: boldFont, color: fg)
                }
            }
            if let t = tracks["sym"] {
                let cRect = CGRect(x: t.x + 4, y: rowRect.minY, width: max(0, t.width - 8), height: rowRect.height)
                var symTags: [KeelTagModel] = []
                if r.haltedHelp != nil {
                    symTags.append(KeelTagModel(text: owner.localizer.string("trade.halted"), tone: .danger, isCompact: true))
                }
                if r.isDelayed {
                    symTags.append(KeelTagModel(text: owner.localizer.string("phrase.delayed"), tone: .warning, isCompact: true))
                }
                if !symTags.isEmpty {
                    let measured = symTags.map { ($0, KeelTagView.measuredSize(for: $0)) }
                    let tagsW = measured.reduce(CGFloat(0)) { $0 + $1.1.width } + CGFloat(max(0, measured.count - 1)) * 4
                    let symW = ceil(KeelTypography.measureSingleLine(r.instrumentDisplayLabel, font: bodyFont).width)
                    let drawSymW = min(symW, max(18, cRect.width - tagsW - 6))
                    let firstTagX = min(cRect.minX + drawSymW + 6, max(cRect.minX + drawSymW + 2, cRect.maxX - tagsW))
                    let drawnMaxX = min(cRect.maxX, firstTagX + tagsW)
                    if cutX.map({ drawnMaxX <= $0 }) ?? true {
                        KeelTypography.drawSingleLine(
                            r.instrumentDisplayLabel,
                            in: CGRect(x: cRect.minX, y: cRect.minY, width: drawSymW, height: cRect.height),
                            font: bodyFont,
                            color: fg,
                            alignment: .left
                        )
                        var tagX = firstTagX
                        for (tag, ts) in measured {
                            guard tagX + ts.width <= cRect.maxX + 0.5 else { break }
                            KeelTagView.draw(
                                model: tag,
                                in: CGRect(x: tagX, y: rowRect.midY - ts.height * 0.5, width: ts.width, height: ts.height),
                                theme: theme,
                                isOnFocusedSelectedRow: isFocusedSel
                            )
                            tagX += ts.width + 4
                        }
                    }
                } else {
                    let drawnMaxX = cRect.minX + min(cRect.width, ceil(KeelTypography.measureSingleLine(r.instrumentDisplayLabel, font: bodyFont).width))
                    if cutX.map({ drawnMaxX <= $0 }) ?? true {
                        KeelTypography.drawSingleLine(r.instrumentDisplayLabel, in: Self.clipped(cRect, to: cutX), font: bodyFont, color: fg, alignment: .left)
                    }
                }
            }
            if let t = tracks["qty"] {
                let qRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: r.isPartiallyFilled ? (rowRect.height - 8) : rowRect.height)
                if cutX.map({ qRect.maxX <= $0 }) ?? true {
                    KeelTypography.drawSingleLine(r.quantityText, in: qRect, font: numFont, color: fg, alignment: .right)
                    if r.isPartiallyFilled {
                        let barW = min(60, max(24, t.width - 8))
                        let barRect = CGRect(x: t.x + t.width - 4 - barW, y: rowRect.maxY - 7, width: barW, height: 3)
                        KeelDrawing.fillRoundedRect(barRect, radius: 1.5, color: theme.sunk)
                        let fillW = barRect.width * CGFloat(min(100, max(0, r.fillProgressPercent)) / 100.0)
                        KeelDrawing.fillRoundedRect(CGRect(x: barRect.minX, y: barRect.minY, width: fillW, height: 3), radius: 1.5, color: isFocusedSel ? theme.onTint : theme.accent)
                    }
                }
            }
            if let t = tracks["px"] {
                let pxRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8 - PortfolioTableView.pointInset(r.priceCellText, in: t, font: numFont), height: rowRect.height)
                if cutX.map({ pxRect.maxX <= $0 }) ?? true {
                    KeelTypography.drawSingleLine(r.priceCellText, in: pxRect, font: numFont, color: fg, alignment: .right)
                }
            }
            if let t = tracks["dist"] {
                let dRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height)
                let drawnMaxX = dRect.minX + min(dRect.width, ceil(KeelTypography.measureSingleLine(r.distanceText, font: calloutFont).width))
                if cutX.map({ drawnMaxX <= $0 }) ?? true {
                    KeelTypography.drawSingleLine(r.distanceText, in: Self.clipped(dRect, to: cutX), font: calloutFont, color: mutedFg, alignment: .left)
                }
            }
            if let t = tracks["tif"] {
                let tifRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height)
                let drawnMaxX = tifRect.minX + min(tifRect.width, ceil(KeelTypography.measureSingleLine(r.tifText, font: bodyFont).width))
                if cutX.map({ drawnMaxX <= $0 }) ?? true {
                    KeelTypography.drawSingleLine(r.tifText, in: Self.clipped(tifRect, to: cutX), font: bodyFont, color: fg, alignment: .left)
                }
            }
            if let t = tracks["hrs"], let hrs = r.hoursBadgeText, !hrs.isEmpty {
                let tag = KeelTagModel(text: hrs, tone: .info)
                let ts = KeelTagView.measuredSize(for: tag)
                let tagW = min(ts.width, t.width - 6)
                if cutX.map({ t.x + 4 + tagW <= $0 }) ?? true {
                    KeelTagView.draw(
                        model: tag,
                        in: CGRect(x: t.x + 4, y: rowRect.midY - ts.height * 0.5, width: tagW, height: ts.height),
                        theme: theme,
                        isOnFocusedSelectedRow: isFocusedSel
                    )
                }
            }
            if let t = tracks["state"] {
                let sRect = stateRect(of: r, track: t, in: rowRect)
                if let pend = r.pendingModification {
                    let pendColor = isFocusedSel ? theme.onTint : theme.accentInk
                    let parts = pendingChangeRects(pend.summaryChipText, in: sRect, cutX: cutX)
                    if cutX.map({ parts.drop.maxX <= $0 }) ?? true {
                        if let rowId {
                            if activeVisualPressedControl == RowControlIdentity(row: rowId, controlId: "pending-review:\(r.orderId)") {
                                KeelDrawing.fillRoundedRect(parts.words.insetBy(dx: -2, dy: 4), radius: 5, color: theme.pressOverlay)
                            }
                            if activeVisualPressedControl == RowControlIdentity(row: rowId, controlId: "pending-drop:\(r.orderId)") {
                                KeelDrawing.fillRoundedRect(parts.drop.insetBy(dx: 1, dy: 4), radius: 5, color: theme.pressOverlay)
                            }
                        }
                        if parts.isShortened {
                            if parts.words.width > 0 {
                                KeelTypography.drawSingleLine(pend.summaryChipText, in: parts.words, font: boldFont, color: pendColor, alignment: .left)
                            }
                        } else {
                            drawWhole(pend.summaryChipText, in: parts.words, font: boldFont, color: pendColor)
                        }
                        KeelDrawing.drawIcon(.xmark, box: 13, in: parts.drop, color: pendColor)
                    }
                } else {
                    let stColor = isFocusedSel ? theme.onTint : (r.isStatusWarning ? theme.warning : theme.text)
                    let drawnMaxX = sRect.minX + measuredDrawnWholeWidth(r.statusDetailText, in: sRect, font: bodyFont)
                    if sRect.width >= 48, cutX.map({ drawnMaxX <= $0 }) ?? true {
                        drawWhole(r.statusDetailText, in: Self.clipped(sRect, to: cutX), font: bodyFont, color: stColor)
                    }
                }
            }

            if !rowActionsOverlay.isOverlayEnabled {
                let overlayControls = shownControls(at: index, in: owner, includeInlineControls: false)
                drawInlineControls(overlayControls, theme: theme)
            }

        case .done(let d):
            let isFocusedSel = d.isSelected && !theme.isWindowInactive
            let pill = wholeRow.insetBy(dx: 4, dy: 0)
            if d.isSelected {
                KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused)
                if isHovered {
                    KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.hoverOverlay)
                }
            } else if isHovered {
                KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.hoverOverlay)
            }
            let fg = isFocusedSel ? theme.onTint : theme.muted
            if let t = tracks["ord"] {
                let colRight = min(t.x + t.width - 4, cutX ?? .infinity)
                drawWhole(d.titleText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: max(18, colRight - (t.x + 4)), height: rowRect.height), font: boldFont, color: fg)
            }
            if let t = tracks["sym"] {
                let sRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height)
                let drawnMaxX = sRect.minX + min(sRect.width, ceil(KeelTypography.measureSingleLine(d.instrumentLabel, font: bodyFont).width))
                if cutX.map({ drawnMaxX <= $0 }) ?? true {
                    KeelTypography.drawSingleLine(d.instrumentLabel, in: Self.clipped(sRect, to: cutX), font: bodyFont, color: fg, alignment: .left)
                }
            }
            if let t = tracks["qty"] {
                let qRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height)
                if cutX.map({ qRect.maxX <= $0 }) ?? true {
                    KeelTypography.drawSingleLine(d.quantityText, in: qRect, font: numFont, color: fg, alignment: .right)
                }
            }
            if let t = tracks["px"] {
                let pxRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8 - PortfolioTableView.pointInset(d.priceText, in: t, font: numFont), height: rowRect.height)
                if cutX.map({ pxRect.maxX <= $0 }) ?? true {
                    KeelTypography.drawSingleLine(d.priceText, in: pxRect, font: numFont, color: fg, alignment: .right)
                }
            }
            if let t = tracks["state"] {
                let stColor = isFocusedSel ? theme.onTint : (d.isRejected ? theme.danger : theme.muted)
                let trackEnd = min(t.x + t.width - 4, tracks["time"]?.x ?? endOfText(in: rowRect))
                let availW = trackEnd - t.x - 5
                if availW >= 24 {
                    let sRect = CGRect(x: t.x + 4, y: rowRect.minY, width: availW, height: rowRect.height)
                    let drawnMaxX = sRect.minX + measuredDrawnWholeWidth(d.stateDetail, in: sRect, font: bodyFont)
                    if cutX.map({ drawnMaxX <= $0 }) ?? true {
                        drawWhole(d.stateDetail, in: Self.clipped(sRect, to: cutX), font: bodyFont, color: stColor)
                    }
                }
            }
            if let t = tracks["time"], let tm = d.timeLabel {
                let tRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height)
                let drawnMaxX = tRect.minX + min(tRect.width, ceil(KeelTypography.measureSingleLine(tm, font: numFont).width))
                if cutX.map({ drawnMaxX <= $0 }) ?? true {
                    if let rowId, !d.isRejected, d.happenedAt != nil,
                       activeVisualPressedControl == RowControlIdentity(row: rowId, controlId: "time:\(d.entityId)") {
                        KeelDrawing.fillRoundedRect(CGRect(x: t.x + 1, y: rowRect.minY + 4, width: max(0, t.width - 2), height: rowRect.height - 8), radius: 5, color: theme.pressOverlay)
                    }
                    KeelTypography.drawSingleLine(tm, in: Self.clipped(tRect, to: cutX), font: numFont, color: isFocusedSel ? theme.onTint : (d.isRejected ? theme.muted : theme.accentInk), alignment: .left)
                }
            }
            if !rowActionsOverlay.isOverlayEnabled {
                let overlayControls = shownControls(at: index, in: owner, includeInlineControls: false)
                drawInlineControls(overlayControls, theme: theme)
            }
        }
    }

    private func drawFilledRow(index: Int, in wholeRow: CGRect, owner: PortfolioTableView) {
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
        let cutX = rowButtonsCutX(forRow: index, in: owner)

        switch owner.filledFlatEntries[index] {
        case .dayHeader(let sec):
            let banner = CGRect(x: 10, y: wholeRow.minY + 6, width: max(80, bounds.width - 20), height: 32)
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
                itemGap = max(4, floor((availW - (dayW + cntW + comW + rlW)) / 3))
                while dayW + cntW + comW + rlW + itemGap * 3 > availW, fontSize > 11 {
                    fontSize -= 0.5
                    dayBoldFont = KeelTypography.systemFont(ofSize: fontSize, weight: .bold, tabularDigits: false)
                    daySubFont = KeelTypography.systemFont(ofSize: fontSize, weight: .regular, tabularDigits: true)
                    (dayW, cntW, comW, rlW) = measureParts()
                    itemGap = max(4, min(6, floor((availW - (dayW + cntW + comW + rlW)) / 3)))
                }
            }

            var cx = banner.minX + 8
            let clampedDayW = cutX.map { min(dayW + 4, max(18, $0 - cx)) } ?? (dayW + 4)
            KeelTypography.drawSingleLine(sec.dayLabel, in: CGRect(x: cx, y: banner.minY, width: clampedDayW, height: banner.height), font: dayBoldFont, color: theme.text, alignment: .left)
            cx += dayW + itemGap

            if cutX.map({ cx + ceil(cntW) <= $0 }) ?? true {
                KeelTypography.drawSingleLine(sec.fillCountLabel, in: CGRect(x: cx, y: banner.minY, width: cntW + 4, height: banner.height), font: daySubFont, color: theme.muted, alignment: .left)
            }
            cx += cntW + itemGap

            if cutX.map({ cx + ceil(comW) <= $0 }) ?? true {
                KeelTypography.drawSingleLine(sec.commissionSubtotalText, in: CGRect(x: cx, y: banner.minY, width: comW + 4, height: banner.height), font: daySubFont, color: theme.muted, alignment: .left)
            }
            cx += comW + itemGap

            let rlColor: NSColor = (sec.realizedTone == .negative) ? theme.fall : theme.rise
            let rlDrawW = min(rlW + 4, max(0, banner.maxX - 4 - cx))
            if cutX.map({ cx + min(rlDrawW, ceil(rlW)) <= $0 }) ?? true {
                KeelTypography.drawSingleLine(sec.realizedSubtotalText, in: CGRect(x: cx, y: banner.minY, width: rlDrawW, height: banner.height), font: daySubFont, color: rlColor, alignment: .left)
            }

            // In a narrow window the sums have the room: the tag says of every day the same, and its help still does.
            let pillModel = Self.provenanceTag(of: sec)
            let ps = KeelTagView.measuredSize(for: pillModel)
            let place = CGRect(x: banner.maxX - 8 - ps.width, y: banner.midY - ps.height * 0.5, width: ps.width, height: ps.height)
            if place.minX >= cx + rlW + 14, cutX.map({ place.maxX <= $0 }) ?? true {
                KeelTagView.draw(model: pillModel, in: place, theme: theme)
            }

        case .fill(let r):
            let rowRect = firstLine(of: wholeRow)
            let tracks = Dictionary(uniqueKeysWithValues: owner.filledTracks.map { ($0.id, $0) })
            let rowId = rowIdentity(at: index, in: owner)
            let isHovered = (rowId != nil && owner.hoveredRowIdentity == rowId)
            let isFocusedSel = r.isSelected && !theme.isWindowInactive
            let pill = wholeRow.insetBy(dx: 4, dy: 0)
            if r.isSelected {
                KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused)
                if isHovered {
                    KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.hoverOverlay)
                }
            } else if isHovered {
                KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.hoverOverlay)
            }

            let boldFont = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: false)
            let bodyFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
            let numFont = KeelTypography.figures(ofSize: 13)
            let calloutFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
            let fg = isFocusedSel ? theme.onTint : theme.text

            // Column 0 (`Time`) never disappears; in a narrow window it clamps to `cutX` (`ROW-BUTTONS.md` §3).
            if let t = tracks["time"] {
                if let rowId, activeVisualPressedControl == RowControlIdentity(row: rowId, controlId: "time:\(r.executionId)") {
                    KeelDrawing.fillRoundedRect(CGRect(x: t.x + 1, y: rowRect.minY + 4, width: max(0, t.width - 2), height: rowRect.height - 8), radius: 5, color: theme.pressOverlay)
                }
                let colRight = min(t.x + t.width - 4, cutX ?? .infinity)
                let timeRect = CGRect(x: t.x + 4, y: rowRect.minY, width: max(18, colRight - (t.x + 4)), height: rowRect.height)
                let timeFont = PeekFittingText.font(for: r.timeLabel, size: 13, smallest: 11, weight: .regular, figures: true, width: timeRect.width)
                KeelTypography.drawSingleLine(
                    r.timeLabel,
                    in: timeRect,
                    font: timeFont,
                    color: isFocusedSel ? theme.onTint : theme.accentInk,
                    alignment: .left
                )
            }
            if let t = tracks["sym"] {
                let sRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height)
                let drawnMaxX = sRect.minX + min(sRect.width, ceil(KeelTypography.measureSingleLine(r.instrumentLabel, font: boldFont).width))
                if cutX.map({ drawnMaxX <= $0 }) ?? true {
                    KeelTypography.drawSingleLine(r.instrumentLabel, in: Self.clipped(sRect, to: cutX), font: boldFont, color: fg, alignment: .left)
                }
            }
            if let t = tracks["side"] {
                let sRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 6, height: rowRect.height)
                let drawnMaxX = sRect.minX + min(sRect.width, ceil(KeelTypography.measureSingleLine(r.sideWord, font: bodyFont).width))
                if cutX.map({ drawnMaxX <= $0 }) ?? true {
                    let sideColor = isFocusedSel ? theme.onTint : (r.sideTone == .positive ? theme.rise : theme.fall)
                    KeelTypography.drawSingleLine(r.sideWord, in: Self.clipped(sRect, to: cutX), font: bodyFont, color: sideColor, alignment: .left)
                }
            }
            if let t = tracks["qty"] {
                let qRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height)
                if cutX.map({ qRect.maxX <= $0 }) ?? true {
                    let qFont = PeekFittingText.font(for: r.quantityText, size: 13, smallest: 11, weight: .regular, figures: true, width: qRect.width)
                    KeelTypography.drawSingleLine(r.quantityText, in: qRect, font: qFont, color: fg, alignment: .right)
                }
            }
            if let t = tracks["px"] {
                let pxW = t.width - 8 - PortfolioTableView.pointInset(r.priceText, in: t, font: numFont)
                let pxRect = CGRect(x: t.x + 4, y: rowRect.minY, width: pxW, height: rowRect.height)
                if cutX.map({ pxRect.maxX <= $0 }) ?? true {
                    let pxFont = PeekFittingText.font(for: r.priceText, size: 13, smallest: 11, weight: .regular, figures: true, width: pxRect.width)
                    KeelTypography.drawSingleLine(r.priceText, in: pxRect, font: pxFont, color: fg, alignment: .right)
                }
            }
            if let t = tracks["venue"] {
                var vx = t.x + 4
                let markTag: (KeelTagModel, CGSize)? = r.specialMarkText.flatMap { mk in
                    guard !mk.isEmpty else { return nil }
                    let tag = KeelTagModel(text: mk, tone: .warning, isCompact: true)
                    return (tag, KeelTagView.measuredSize(for: tag))
                }
                let textStart = vx + (markTag.map { $0.1.width + 6 } ?? 0)
                let textAvail = max(0, t.x + t.width - 6 - textStart)
                let drawnTextW = min(textAvail, ceil(KeelTypography.measureSingleLine(r.sessionAndVenueText, font: bodyFont).width))
                let drawnMaxX = r.sessionAndVenueText.isEmpty ? (markTag.map { vx + $0.1.width } ?? vx) : (textStart + drawnTextW)
                if cutX.map({ drawnMaxX <= $0 }) ?? true {
                    if let (tag, ts) = markTag {
                        KeelTagView.draw(model: tag, in: CGRect(x: vx, y: rowRect.midY - ts.height * 0.5, width: ts.width, height: ts.height), theme: theme, isOnFocusedSelectedRow: isFocusedSel)
                        vx += ts.width + 6
                    }
                    KeelTypography.drawSingleLine(
                        r.sessionAndVenueText,
                        in: Self.clipped(CGRect(x: vx, y: rowRect.minY, width: max(0, t.x + t.width - 6 - vx), height: rowRect.height), to: cutX),
                        font: bodyFont,
                        color: isFocusedSel ? theme.onTint : theme.muted,
                        alignment: .left
                    )
                }
            }
            if let t = tracks["comm"] {
                let cRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height)
                if cutX.map({ cRect.maxX <= $0 }) ?? true {
                    let cFont = r.isWaitingForCommission ? calloutFont : numFont
                    let cColor = isFocusedSel ? theme.onTint : (r.isWaitingForCommission ? theme.muted : theme.text)
                    KeelTypography.drawSingleLine(r.commissionText, in: cRect, font: cFont, color: cColor, alignment: .right)
                }
            }
            if let t = tracks["real"], !r.realizedPnLText.isEmpty {
                let rlRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height)
                if cutX.map({ rlRect.maxX <= $0 }) ?? true {
                    let rlColor = isFocusedSel ? theme.onTint : (r.realizedTone == .negative ? theme.fall : theme.rise)
                    let rlFont = PeekFittingText.font(for: r.realizedPnLText, size: 13, smallest: 11, weight: .regular, figures: true, width: rlRect.width)
                    KeelTypography.drawSingleLine(r.realizedPnLText, in: rlRect, font: rlFont, color: rlColor, alignment: .right)
                }
            }

            if !rowActionsOverlay.isOverlayEnabled {
                let overlayControls = shownControls(at: index, in: owner, includeInlineControls: false)
                drawInlineControls(overlayControls, theme: theme)
            }
        }
    }

    private func drawCancelledRow(index: Int, in wholeRow: CGRect, owner: PortfolioTableView) {
        let rowRect = firstLine(of: wholeRow)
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
        let cutX = rowButtonsCutX(forRow: index, in: owner)

        let pill = wholeRow.insetBy(dx: 4, dy: 0)
        if r.isSelected {
            KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused)
            if isHovered {
                KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.hoverOverlay)
            }
        } else if isHovered {
            KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.hoverOverlay)
        }

        let boldFont = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: false)
        let bodyFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let numFont = KeelTypography.figures(ofSize: 13)
        let fg = isFocusedSel ? theme.onTint : theme.text

        // Column 0 (`Time`) never disappears; in a narrow window it clamps to `cutX` (`ROW-BUTTONS.md` §3).
        if let t = tracks["time"] {
            if let rowId, r.happenedAt != nil, activeVisualPressedControl == RowControlIdentity(row: rowId, controlId: "time:\(r.orderId)") {
                KeelDrawing.fillRoundedRect(CGRect(x: t.x + 1, y: rowRect.minY + 4, width: max(0, t.width - 2), height: rowRect.height - 8), radius: 5, color: theme.pressOverlay)
            }
            let colRight = min(t.x + t.width - 4, cutX ?? .infinity)
            KeelTypography.drawSingleLine(
                r.timeLabel,
                in: CGRect(x: t.x + 4, y: rowRect.minY, width: max(18, colRight - (t.x + 4)), height: rowRect.height),
                font: numFont,
                color: isFocusedSel ? theme.onTint : theme.accentInk,
                alignment: .left
            )
        }
        if let t = tracks["sym"] {
            let sRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height)
            let drawnMaxX = sRect.minX + min(sRect.width, ceil(KeelTypography.measureSingleLine(r.instrumentLabel, font: boldFont).width))
            if cutX.map({ drawnMaxX <= $0 }) ?? true {
                KeelTypography.drawSingleLine(r.instrumentLabel, in: Self.clipped(sRect, to: cutX), font: boldFont, color: fg, alignment: .left)
            }
        }
        if let t = tracks["ord"] {
            let oRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height)
            let drawnMaxX = oRect.minX + measuredDrawnWholeWidth(r.orderSummaryText, in: oRect, font: bodyFont)
            if cutX.map({ drawnMaxX <= $0 }) ?? true {
                drawWhole(r.orderSummaryText, in: Self.clipped(oRect, to: cutX), font: bodyFont, color: fg)
            }
        }
        if let t = tracks["qty"] {
            let qRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height)
            if cutX.map({ qRect.maxX <= $0 }) ?? true {
                KeelTypography.drawSingleLine(r.quantityText, in: qRect, font: numFont, color: fg, alignment: .right)
            }
        }
        if let t = tracks["tif"] {
            let tifRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height)
            let drawnMaxX = tifRect.minX + min(tifRect.width, ceil(KeelTypography.measureSingleLine(r.tifText, font: bodyFont).width))
            if cutX.map({ drawnMaxX <= $0 }) ?? true {
                KeelTypography.drawSingleLine(r.tifText, in: Self.clipped(tifRect, to: cutX), font: bodyFont, color: fg, alignment: .left)
            }
        }
        if let t = tracks["reason"] {
            let rRect = CGRect(x: t.x + 4, y: rowRect.minY, width: max(24, min(t.x + t.width - 4, endOfText(in: rowRect)) - t.x - 4), height: rowRect.height)
            let drawnMaxX = rRect.minX + measuredDrawnWholeWidth(r.reasonText, in: rRect, font: bodyFont)
            if cutX.map({ drawnMaxX <= $0 }) ?? true {
                drawWhole(
                    r.reasonText,
                    in: Self.clipped(rRect, to: cutX),
                    font: bodyFont,
                    color: isFocusedSel ? theme.onTint : theme.muted
                )
            }
        }

        if !rowActionsOverlay.isOverlayEnabled {
            let overlayControls = shownControls(at: index, in: owner, includeInlineControls: false)
            drawInlineControls(overlayControls, theme: theme)
        }
    }

    func clearRowActionsOverlay() {
        let theme = owner?.theme ?? .default
        if let oldSig = lastHoverButtonsSignature {
            lastHoverButtonsSignature = nil
            if oldSig.row >= 0, oldSig.row < numberOfRows {
                setNeedsDisplay(rect(ofRow: oldSig.row))
            }
        }
        rowActionsOverlay.sync(specs: [], theme: theme)
        orderChipsOverlay.sync(specs: [], theme: theme)
    }

    /// Updates the in-row hover-action and order-chip glass overlays from `hoverActionsPlacement` / `shownControls`,
    /// redrawing affected rows whenever button visibility or cut position changes.
    func syncRowActionsOverlay() {
        guard let owner else {
            rowActionsOverlay.sync(specs: [], theme: .default)
            orderChipsOverlay.sync(specs: [], theme: .default)
            return
        }
        guard owner.portfolioViewModel.activeTab == tabKind else {
            clearRowActionsOverlay()
            return
        }
        let theme = owner.theme
        let placement = hoverActionsPlacement(in: owner)
        let nextSig: HoverButtonsRedrawSignature? = placement.map {
            HoverButtonsRedrawSignature(row: $0.rowIndex, cutX: Int($0.cutX.rounded()))
        }
        if nextSig != lastHoverButtonsSignature {
            let oldSig = lastHoverButtonsSignature
            lastHoverButtonsSignature = nextSig
            if let oldR = oldSig?.row, oldR >= 0, oldR < numberOfRows {
                setNeedsDisplay(rect(ofRow: oldR))
            }
            if let newR = nextSig?.row, newR >= 0, newR < numberOfRows {
                setNeedsDisplay(rect(ofRow: newR))
            }
        }

        let visualPressed = activeVisualPressedControl
        var buttonSpecs: [PortfolioRowActionsOverlayView.ButtonSpec] = []
        if let placement {
            buttonSpecs.reserveCapacity(placement.controls.count)
            for control in placement.controls {
                guard case .overlayButton(let title, let sign, let isDestructive, let isOnSelectedRow) = control.style else {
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
                    sign: sign,
                    isEnabled: control.isEnabled,
                    isDestructive: isDestructive,
                    isOnSelectedRow: isOnSelectedRow,
                    isHovered: isHovered,
                    isPressed: isPressed
                ))
            }
        }

        var chipSpecs: [PortfolioOrderChipsOverlayView.ChipSpec] = []
        if tabKind == .positions {
            let rows = owner.portfolioViewModel.positionsTab.rows
            let count = min(rows.count, numberOfRows)
            for rowIndex in 0..<count where Self.leadsToOrders(rows[rowIndex]) {
                for control in shownControls(at: rowIndex, in: owner, includeInlineControls: true) {
                    guard case .orderChip(let text, let spokenText, let alignsLeftWhenShort, let isOnSelectedRow) = control.style else {
                        continue
                    }
                    let isPressed = control.isEnabled && visualPressed == control.identity
                    let isHovered = control.isEnabled && (
                        activePress == nil
                            ? controlUnderPointer == control.identity
                            : isPressed
                    )
                    chipSpecs.append(.init(
                        id: "\(control.rowIdentity.key)::order-chip",
                        rowIdentity: control.rowIdentity,
                        controlId: control.id,
                        action: control.action,
                        frame: control.frame,
                        text: text,
                        spokenText: spokenText,
                        alignsLeftWhenShort: alignsLeftWhenShort,
                        tooltip: control.tooltip,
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
            guard case .overlayButton(let title, let sign, let isDestructive, let isOnSelectedRow) = control.style else {
                continue
            }
            let isPressed = control.isEnabled && visualPressed == control.identity
            let isPointedAt = control.isEnabled && (activePress == nil ? controlUnderPointer == control.identity : isPressed)
            if let sign {
                drawInlineIconButton(
                    sign: sign,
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
        let radius = rect.height * 0.5
        let fill: NSColor
        if !isEnabled {
            fill = isOnSelectedRow ? theme.disabledSelectedRowGlassFill : theme.disabledGlassFill
        } else if isOnSelectedRow && !theme.isWindowInactive {
            fill = isDestructive ? theme.glassRowDanger : theme.glassRowBody
        } else {
            fill = theme.glassWell
        }
        KeelDrawing.fillRoundedRect(rect, radius: radius, color: fill)
        if isEnabled, !isOnSelectedRow, isDestructive, !theme.isWindowInactive {
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.glassDanger)
        }
        if isEnabled, isPressed || isPointedAt {
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.glassPointerOverlay(isPressed: isPressed, isPlain: true))
        }
        let ink = !isEnabled ? theme.disabledInk : (isDestructive && !theme.isWindowInactive ? theme.destructiveInk : theme.glassInk)
        KeelTypography.drawSingleLine(title, in: rect.insetBy(dx: 3, dy: 0), font: Self.actionFont, color: ink, alignment: .center)
    }

    private func drawInlineIconButton(
        sign: PortfolioRowButtonSign,
        in rect: CGRect,
        isOnSelectedRow: Bool,
        isPointedAt: Bool,
        isPressed: Bool,
        theme: KeelTheme
    ) {
        let radius = rect.height * 0.5
        let fill = (isOnSelectedRow && !theme.isWindowInactive) ? theme.glassRowBody : theme.glassWell
        KeelDrawing.fillRoundedRect(rect, radius: radius, color: fill)
        if isPressed || isPointedAt {
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.glassPointerOverlay(isPressed: isPressed, isPlain: true))
        }
        sign.draw(in: rect, color: theme.glassInk)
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

/// What a button at the end of a row shows in place of a word.
enum PortfolioRowButtonSign: Equatable {
    case icon(KeelIcon)

    @MainActor
    func draw(in rect: CGRect, color: NSColor) {
        switch self {
        case .icon(let icon): KeelDrawing.drawIcon(icon, box: 13, in: rect, color: color)
        }
    }
}

/// One lightweight glass overlay per `PortfolioCanvasNSTableView` carrying only the hovered row's action buttons
/// (`ROW-BUTTONS.md` §§1–2). Never creates per-row glass views and skips all work when prices tick or the table scrolls vertically.
@MainActor
final class PortfolioRowActionsOverlayView: KeelFlippedView, KeelAccessibilityHitContainer {
    struct ButtonSpec: Equatable {
        let id: String
        let frame: CGRect
        let title: String?
        let sign: PortfolioRowButtonSign?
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

    private static let actionFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)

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
        // Gaps between buttons pass through to the row underneath so clicking a gap selects the row (`ROW-BUTTONS.md` §2).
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
                    // On a selected (blue) row, buttons take the frosted body (`ROW-BUTTONS.md` §1).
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

        if let sign = spec.sign {
            sign.draw(in: rect, color: ink)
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
        let spokenText: String
        let alignsLeftWhenShort: Bool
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

    private static let chipFont = KeelTagView.orderChipFont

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
                label: spec.spokenText,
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
        let textRect = rect.insetBy(dx: 8, dy: 0)
        let fits = !spec.alignsLeftWhenShort || KeelTypography.measureSingleLine(spec.text, font: Self.chipFont).width <= textRect.width + 0.5
        KeelTypography.drawSingleLine(
            spec.text,
            in: textRect,
            font: Self.chipFont,
            color: theme.glassInk,
            alignment: fits ? .center : .left
        )
    }
}
