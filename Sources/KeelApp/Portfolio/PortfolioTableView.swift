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
public final class PortfolioTableView: KeelFlippedView, KeelThemeable {
    public static let stickyPocketHeight: CGFloat = KeelMetrics.stickyPocketHeight // 80 pt (52 toolbar + 28 header)

    public var portfolioViewModel: PortfolioViewModel {
        didSet {
            syncFromViewModel()
        }
    }

    public var localizer: Localizer {
        didSet {
            syncLocalizedControls()
            syncFromViewModel()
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

    /// When `false` (e.g. when `BannerAndNoteBarView` is already mounted above the page in `MainWindowController`),
    /// suppresses duplicating store-level `.orders` / `.columns` Undo bars inside the table (`ColumnChooserPopover` still shows its own inline bar).
    public var showsStoreInlineNotes: Bool = true {
        didSet {
            syncFromViewModel()
        }
    }

    /// Optional table-scoped feedback note rendered directly beneath the `Positions / Orders / Filled / Cancelled` bar (`portfolio-with-option-dark.png`).
    public var localFeedbackNote: InlineNote? {
        didSet {
            syncFromViewModel()
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            tabBar.theme = theme
            assetFilterSegment.theme = theme
            fillRangeSegment.theme = theme
            symbolFilterChip.theme = theme
            columnsButton.theme = theme
            cancelAllButton.theme = theme
            keepOrdersButton.theme = theme
            confirmCancelAllButton.theme = theme
            replayTagView.theme = theme
            ordersNoteBarView?.theme = theme
            columnsNoteBarView?.theme = theme
            statementSettingsButton.theme = theme
            stickyHeaderView.needsDisplay = true
            stickyFooterView.needsDisplay = true
            for tv in [positionsTableView, ordersTableView, filledTableView, cancelledTableView] {
                tv.needsDisplay = true
            }
            needsDisplay = true
        }
    }

    // MARK: - Interaction Callbacks

    public var onSelectTab: ((PortfolioTabId) -> Void)?
    public var onSelectAssetFilter: ((PortfolioAssetFilter) -> Void)?
    public var onSelectFillRange: ((FillHistoryRange) -> Void)?
    public var onClearOrderSymbolFilter: (() -> Void)?
    public var onToggleColumnsPopover: ((_ anchorInSelf: CGRect) -> Void)?
    public var onResetAllColumns: (() -> Void)?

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
    public var onArmCancelAll: (() -> Void)?
    public var onDisarmCancelAll: (() -> Void)?
    public var onConfirmArmedCancelAll: (() -> Void)?
    public var onReviewPendingOrderModification: ((String) -> Void)?
    public var onDropPendingOrderModification: ((String) -> Void)?
    public var onResumeDraft: ((String) -> Void)?
    public var onDiscardDraft: ((String) -> Void)?
    public var onClearRejectedOrder: ((String) -> Void)?
    public var onReplayMoment: ((_ dayOffset: Int, _ minuteET: Int) -> Void)?
    public var onOpenStatementSettings: (() -> Void)?

    // Cell Pencil-Edit
    public var onSelectEditableCell: ((_ positionId: String, _ column: PortfolioEditableCellColumn) -> Void)?
    public var onBeginCellEdit: ((_ positionId: String, _ column: PortfolioEditableCellColumn) -> Bool)?
    public var onUpdateCellEditText: ((String) -> Void)?
    public var onStepCellEdit: ((_ direction: Int, _ isShift: Bool) -> Void)?
    public var onCommitCellEdit: ((_ openOrderWindowAfterCommit: Bool) -> Void)?
    public var onCancelCellEdit: (() -> Void)?

    // Notes & Context Menus
    public var onUndoInlineNote: ((UndoArea) -> Void)?
    public var onDismissInlineNote: ((UndoArea) -> Void)?
    public var onPresentContextMenu: ((_ items: [PortfolioMenuActionItem], _ pointInSelf: CGPoint) -> Void)?

    public enum PositionActionKind: Sendable, Hashable {
        case add
        case reduce
        case close
        case options
        case exercise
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

    private let positionsScrollView = NSScrollView()
    private let ordersScrollView = NSScrollView()
    private let filledScrollView = NSScrollView()
    private let cancelledScrollView = NSScrollView()

    private let tabBar: KeelTabBar
    private let assetFilterSegment: KeelSegmentedControl
    private let fillRangeSegment: KeelSegmentedControl
    private let symbolFilterChip: KeelChip
    private let replayTagView: KeelTagView
    private let columnsButton: KeelButton
    private let cancelAllButton: KeelButton
    private let keepOrdersButton: KeelButton
    private let confirmCancelAllButton: KeelButton
    private let statementSettingsButton: KeelButton

    private var ordersNoteBarView: KeelNoteBarView?
    private var columnsNoteBarView: KeelNoteBarView?

    fileprivate let stickyHeaderView = PortfolioStickyHeaderView()
    fileprivate let stickyFooterView = PortfolioStickyFooterView()
    private let inlineCellEditorField = EmbeddedCellPencilTextField()

    // Cached column geometries & flat row lists
    fileprivate struct ResolvedTrack {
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
    /// Beside the docked panel (`.pk-dock`), the buttons of the current row have a column of their own.
    static let dockedActionsWidth: CGFloat = 198
    fileprivate var isDockedCompact: Bool { bounds.width - 28 < 720 }
    /// Too narrow even for that (`.pk-tight`): the buttons lie over the row while the pointer is on it.
    fileprivate var isDockedTight: Bool { bounds.width - 28 - 8 < 600 }
    fileprivate var positionsDropPercent = false
    fileprivate var ordersTracks: [ResolvedTrack] = []
    fileprivate var filledTracks: [ResolvedTrack] = []
    fileprivate var cancelledTracks: [ResolvedTrack] = []

    fileprivate var ordersFlatEntries: [OrdersFlatEntry] = []
    fileprivate var filledFlatEntries: [FilledFlatEntry] = []
    fileprivate(set) var hoveredRowKey: String?
    fileprivate var statementHintBarFrame: CGRect = .zero
    fileprivate var cancelledProvenanceFrame: CGRect = .zero
    fileprivate var activeHeaderDragPointerX: CGFloat?
    fileprivate var isSyncingTableSelection = false

    public init(
        portfolioViewModel: PortfolioViewModel,
        localizer: Localizer = .english,
        theme: KeelTheme = .default
    ) {
        self.portfolioViewModel = portfolioViewModel
        self.localizer = localizer
        self.theme = theme

        self.positionsTableView = PortfolioCanvasNSTableView(tabKind: .positions)
        self.ordersTableView = PortfolioCanvasNSTableView(tabKind: .orders)
        self.filledTableView = PortfolioCanvasNSTableView(tabKind: .filled)
        self.cancelledTableView = PortfolioCanvasNSTableView(tabKind: .cancelled)

        self.tabBar = KeelTabBar(tabs: [], style: .content, theme: theme)
        self.assetFilterSegment = KeelSegmentedControl(segments: [], visualStyle: .content, size: .small, fitsTitles: true, theme: theme)
        self.fillRangeSegment = KeelSegmentedControl(segments: [], visualStyle: .content, size: .small, theme: theme)
        self.symbolFilterChip = KeelChip(title: "", isSelected: true, showsRemoveButton: true, theme: theme)
        self.replayTagView = KeelTagView(text: "", tone: .warning, theme: theme)
        self.columnsButton = KeelButton(
            title: localizer.string("portfolio.columnsEllipsis"),
            role: .standard,
            size: .small,
            theme: theme
        )
        self.cancelAllButton = KeelButton(
            title: localizer.string("portfolio.cancelAllEllipsis"),
            role: .standard,
            size: .small,
            theme: theme
        )
        self.keepOrdersButton = KeelButton(
            title: localizer.string("portfolio.keep"),
            role: .standard,
            size: .small,
            theme: theme
        )
        self.confirmCancelAllButton = KeelButton(
            title: "",
            role: .destructive,
            size: .small,
            theme: theme
        )
        self.statementSettingsButton = KeelButton(
            title: localizer.string("portfolio.action.settingsEllipsis"),
            role: .standard,
            size: .small,
            theme: theme
        )

        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(localizer.string("portfolio.a11yTables"))

        setupScrollAndTableViews()
        setupControls()
        syncFromViewModel()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var acceptsFirstResponder: Bool { true }

    public var activeNSTableView: NSTableView {
        switch portfolioViewModel.activeTab {
        case .positions: return positionsTableView
        case .orders: return ordersTableView
        case .filled: return filledTableView
        case .cancelled: return cancelledTableView
        }
    }

    public var stickyHeaderHeight: CGFloat {
        (usesFullBleedStickyPocket ? KeelMetrics.toolbarHeight : 0) + KeelMetrics.tableHeaderHeight
    }

    public func columnsButtonAnchorRect(in targetView: NSView) -> CGRect {
        targetView.convert(columnsButton.bounds, from: columnsButton)
    }

    public func modifyAnchorRect(forOrderId orderId: String, in targetView: NSView) -> CGRect? {
        guard let rowIdx = ordersFlatEntries.firstIndex(where: {
            if case .working(let r) = $0 { return r.orderId == orderId }
            return false
        }) else {
            return nil
        }
        let rowRect = ordersTableView.rect(ofRow: rowIdx)
        let actionsRect = CGRect(
            x: max(0, rowRect.maxX - 154),
            y: rowRect.minY + 3,
            width: 62,
            height: 22
        )
        return targetView.convert(actionsRect, from: ordersTableView)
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

        let pairs: [(NSScrollView, PortfolioCanvasNSTableView)] = [
            (positionsScrollView, positionsTableView),
            (ordersScrollView, ordersTableView),
            (filledScrollView, filledTableView),
            (cancelledScrollView, cancelledTableView)
        ]

        for (sv, tv) in pairs {
            tv.owner = self
            tv.headerView = nil // Sticky header is managed by `stickyHeaderView` (`GLASS-KIT.md` R9)
            tv.backgroundColor = .clear
            tv.intercellSpacing = .zero
            tv.rowHeight = KeelMetrics.tableRowHeight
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
            addSubview(sv)
        }

        addSubview(stickyHeaderView)
        addSubview(stickyFooterView)
        addSubview(statementSettingsButton)

        inlineCellEditorField.isHidden = true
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
        positionsTableView.addSubview(inlineCellEditorField)
    }

    private func setupControls() {
        addSubview(tabBar)
        addSubview(assetFilterSegment)
        addSubview(fillRangeSegment)
        addSubview(symbolFilterChip)
        addSubview(replayTagView)
        addSubview(columnsButton)
        addSubview(cancelAllButton)
        addSubview(keepOrdersButton)
        addSubview(confirmCancelAllButton)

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
        fillRangeSegment.onSelect = { [weak self] raw in
            if let r = FillHistoryRange(rawValue: raw) {
                self?.onSelectFillRange?(r)
            }
        }
        symbolFilterChip.onSelect = { [weak self] in self?.onClearOrderSymbolFilter?() }
        symbolFilterChip.onRemove = { [weak self] in self?.onClearOrderSymbolFilter?() }

        columnsButton.onAction = { [weak self] in
            guard let self else { return }
            self.onToggleColumnsPopover?(self.columnsButton.frame)
        }
        cancelAllButton.onAction = { [weak self] in self?.onArmCancelAll?() }
        keepOrdersButton.onAction = { [weak self] in self?.onDisarmCancelAll?() }
        confirmCancelAllButton.onAction = { [weak self] in self?.onConfirmArmedCancelAll?() }
        statementSettingsButton.onAction = { [weak self] in self?.onOpenStatementSettings?() }
    }

    private func syncLocalizedControls() {
        setAccessibilityLabel(localizer.string("portfolio.a11yTables"))
        columnsButton.title = localizer.string("portfolio.columnsEllipsis")
        cancelAllButton.title = localizer.string("portfolio.cancelAllEllipsis")
        keepOrdersButton.title = localizer.string("portfolio.keep")
        statementSettingsButton.title = localizer.string("portfolio.action.settingsEllipsis")
    }

    private func syncFromViewModel() {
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

        fillRangeSegment.isHidden = (tab != .filled)
        if tab == .filled {
            fillRangeSegment.setAccessibilityLabel(localizer.string("a11y.group.fillRange"))
            fillRangeSegment.segments = vm.filledTab.rangeSegments.map {
                KeelSegmentItem(id: $0.id, title: $0.title)
            }
            fillRangeSegment.selectedId = vm.filledTab.activeRange.rawValue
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

        let showArmedCancelAll = (tab == .orders && vm.ordersTab.isCancelAllArmed)
        cancelAllButton.isHidden = (tab != .orders || showArmedCancelAll)
        cancelAllButton.isEnabled = vm.ordersTab.canCancelAll
        cancelAllButton.disabledReason = vm.ordersTab.cancelAllDisabledReason
        keepOrdersButton.isHidden = !showArmedCancelAll
        confirmCancelAllButton.isHidden = !showArmedCancelAll
        confirmCancelAllButton.title = vm.ordersTab.cancelAllArmedPromptText

        // Sync inline feedback / Undo note bars (`orders` and `columns`)
        let effectiveOrdersNote = localFeedbackNote ?? (showsStoreInlineNotes ? vm.ordersInlineNote : nil)
        let effectiveColumnsNote = showsStoreInlineNotes ? vm.columnsInlineNote : nil
        syncNoteBars(ordersNote: effectiveOrdersNote, columnsNote: effectiveColumnsNote)

        // Build flattened entries for `Orders` & `Filled`
        ordersFlatEntries.removeAll()
        if vm.ordersTab.workingRows.isEmpty {
            ordersFlatEntries.append(.emptyWorking(vm.ordersTab.emptyText))
        } else {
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
        statementSettingsButton.isHidden = !(tab == .filled && vm.filledTab.showsStatementSetupHint)

        rebuildColumnTracks()
        reloadActiveTableData()
        syncInlineCellEditor()

        needsLayout = true
        stickyHeaderView.needsDisplay = true
        stickyFooterView.needsDisplay = true
        needsDisplay = true
    }

    private func syncNoteBars(ordersNote: InlineNote?, columnsNote: InlineNote?) {
        ordersNoteBarView = noteBar(for: ordersNote, area: .orders, reusing: ordersNoteBarView)
        let shownColumnsNote = portfolioViewModel.columnChooser.isOpen ? nil : columnsNote
        columnsNoteBarView = noteBar(for: shownColumnsNote, area: .columns, reusing: columnsNoteBarView)
    }

    private func noteBar(for note: InlineNote?, area: UndoArea, reusing former: KeelNoteBarView?) -> KeelNoteBarView? {
        guard let note else {
            former?.removeFromSuperview()
            return nil
        }
        let tone: KeelNoteTone
        switch note.kind {
        case .info: tone = .neutral
        case .warning: tone = .warning
        case .error: tone = .error
        }
        let model = KeelNoteBarModel(
            text: note.text,
            tone: tone,
            undoTitle: note.undoLabel != nil ? localizer.string("phrase.undo") : nil,
            dismissAccessibilityLabel: localizer.string("a11y.dismiss"),
            showsDismissButton: true
        )
        if let former {
            former.model = model
            former.theme = theme
            return former
        }
        let bar = KeelNoteBarView(
            model: model,
            theme: theme,
            onUndo: { [weak self] in self?.onUndoInlineNote?(area) },
            onDismiss: { [weak self] in
                guard let self else { return }
                if area == .orders, self.localFeedbackNote != nil {
                    self.localFeedbackNote = nil
                } else {
                    self.onDismissInlineNote?(area)
                }
            }
        )
        addSubview(bar)
        return bar
    }

    private func rebuildColumnTracks() {
        let padX: CGFloat = 14
        let availW = max(320, bounds.width - padX * 2)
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
        positionsDropPercent = false
        if isDockedCompact && !allHeaders.isEmpty {
            let tableW = availW - 8
            let actionReserve: CGFloat = (isTight || isWhatIf) ? 0 : Self.dockedActionsWidth
            func width(_ h: PortfolioPositionsHeaderCellViewModel) -> CGFloat {
                h.id == "pf-th-sym" ? KeelTypography.columnWidth(150 + contractNameRoom) : dockedWidths[h.columnId] ?? KeelTypography.columnWidth(CGFloat(h.width))
            }
            dockedWidths = [
                .quantity: 54, .last: 54, .dayPnL: 76, .averageCost: 60, .marketValue: 86, .percentOfNetLiq: 58, .unrealized: 126
            ].mapValues(KeelTypography.columnWidth)
            let coreIds: Set<String> = isWhatIf
                ? ["pf-th-sym", "pf-th-qty", "pf-th-last", "pf-th-spnl"]
                : ["pf-th-sym", "pf-th-qty", "pf-th-last", "pf-th-unr"]
            var keep = Set(allHeaders.indices.filter { coreIds.contains(allHeaders[$0].id) })
            var usedW = keep.reduce(0) { $0 + width(allHeaders[$1]) }
            if !isWhatIf, usedW > tableW, allHeaders.contains(where: { $0.columnId == .unrealized }) {
                // Only the amount fits: the percentage goes first.
                positionsDropPercent = true
                dockedWidths[.unrealized] = KeelTypography.columnWidth(90)
                usedW -= KeelTypography.columnWidth(36)
            }
            let byImportance: [PortfolioColumnId] = isWhatIf ? [] : [.dayPnL, .averageCost, .marketValue, .percentOfNetLiq]
            let ranked = byImportance.compactMap { id in allHeaders.firstIndex { $0.columnId == id } } + Array(allHeaders.indices)
            for idx in ranked where !keep.contains(idx) {
                let w = width(allHeaders[idx])
                if usedW + w + actionReserve <= tableW {
                    keep.insert(idx)
                    usedW += w
                }
            }
            chosenIndices = allHeaders.indices.filter { keep.contains($0) }
        }
        positionsFittedColumnIndices = chosenIndices

        var posX: CGFloat = 8
        var pTracks: [ResolvedTrack] = []
        for idx in chosenIndices {
            let h = allHeaders[idx]
            let w = !isDockedCompact ? KeelTypography.columnWidth(CGFloat(h.width)) : (h.id == "pf-th-sym" ? KeelTypography.columnWidth(150 + contractNameRoom) : dockedWidths[h.columnId] ?? KeelTypography.columnWidth(CGFloat(h.width)))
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
                    tooltip: h.tooltip
                )
            )
            posX += w
        }
        positionsTracks = pTracks
        let actionTailW: CGFloat = isTight ? 0 : (isWhatIf ? 24 : 204)
        positionsContentWidth = max(availW, posX + actionTailW)

        // 2. Orders column tracks (`Order | Symbol | Qty | Price | [Distance | TIF | Hours] | State | [Time] | Actions`)
        var oTracks: [ResolvedTrack] = []
        var ox: CGFloat = 8
        func addSimpleTrack(to list: inout [ResolvedTrack], x: inout CGFloat, id: String, title: String, width: CGFloat, numeric: Bool = false) {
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
                    tooltip: ""
                )
            )
            x += width
        }

        if isDockedCompact {
            let fixedSum: CGFloat = 126 + 56 + 68 + 64 + 148
            let stateW = max(110, availW - 16 - KeelTypography.columnWidth(fixedSum))
            addSimpleTrack(to: &oTracks, x: &ox, id: "ord", title: localizer.string("portfolio.col.order"), width: KeelTypography.columnWidth(126))
            addSimpleTrack(to: &oTracks, x: &ox, id: "sym", title: localizer.string("portfolio.col.symbol"), width: KeelTypography.columnWidth(56))
            addSimpleTrack(to: &oTracks, x: &ox, id: "qty", title: localizer.string("portfolio.col.qty"), width: KeelTypography.columnWidth(68), numeric: true)
            addSimpleTrack(to: &oTracks, x: &ox, id: "px", title: localizer.string("portfolio.col.price"), width: KeelTypography.columnWidth(64), numeric: true)
            addSimpleTrack(to: &oTracks, x: &ox, id: "state", title: localizer.string("portfolio.col.state"), width: stateW)
        } else {
            let tifW: CGFloat = localizer.language == .english ? 44 : 48
            let fixedSum: CGFloat = 136 + 62 + 74 + 66 + 104 + tifW + 52 + 96 + 156
            let stateW = max(130, availW - 16 - KeelTypography.columnWidth(fixedSum))
            addSimpleTrack(to: &oTracks, x: &ox, id: "ord", title: localizer.string("portfolio.col.order"), width: KeelTypography.columnWidth(136))
            addSimpleTrack(to: &oTracks, x: &ox, id: "sym", title: localizer.string("portfolio.col.symbol"), width: KeelTypography.columnWidth(62))
            addSimpleTrack(to: &oTracks, x: &ox, id: "qty", title: localizer.string("portfolio.col.qty"), width: KeelTypography.columnWidth(74), numeric: true)
            addSimpleTrack(to: &oTracks, x: &ox, id: "px", title: localizer.string("portfolio.col.price"), width: KeelTypography.columnWidth(66), numeric: true)
            addSimpleTrack(to: &oTracks, x: &ox, id: "dist", title: localizer.string("portfolio.col.distance"), width: KeelTypography.columnWidth(104))
            addSimpleTrack(to: &oTracks, x: &ox, id: "tif", title: localizer.string("portfolio.col.tif"), width: KeelTypography.columnWidth(tifW))
            addSimpleTrack(to: &oTracks, x: &ox, id: "hrs", title: localizer.string("portfolio.col.hours"), width: KeelTypography.columnWidth(52))
            addSimpleTrack(to: &oTracks, x: &ox, id: "state", title: localizer.string("portfolio.col.state"), width: stateW)
            // T23: working orders have no placedAt; Done today rows display their finished time here.
            addSimpleTrack(to: &oTracks, x: &ox, id: "time", title: "", width: KeelTypography.columnWidth(96))
        }
        ordersTracks = oTracks

        // 3. Filled column tracks (`Time (ET) | Symbol | Side | Qty | Price | [Session and venue | Commission] | Realized P&L`)
        var fTracks: [ResolvedTrack] = []
        var fx: CGFloat = 8
        if isDockedCompact {
            let fixedSum: CGFloat = 92 + 128 + contractNameRoom + 58 + 50 + 68 + 136
            let realW = max(84, availW - 16 - KeelTypography.columnWidth(fixedSum))
            addSimpleTrack(to: &fTracks, x: &fx, id: "time", title: localizer.string("portfolio.col.timeET"), width: KeelTypography.columnWidth(92))
            addSimpleTrack(to: &fTracks, x: &fx, id: "sym", title: localizer.string("portfolio.col.symbol"), width: KeelTypography.columnWidth(128 + contractNameRoom))
            addSimpleTrack(to: &fTracks, x: &fx, id: "side", title: localizer.string("portfolio.col.side"), width: KeelTypography.columnWidth(58))
            addSimpleTrack(to: &fTracks, x: &fx, id: "qty", title: localizer.string("portfolio.col.qty"), width: KeelTypography.columnWidth(50), numeric: true)
            addSimpleTrack(to: &fTracks, x: &fx, id: "px", title: localizer.string("portfolio.col.price"), width: KeelTypography.columnWidth(68), numeric: true)
            addSimpleTrack(to: &fTracks, x: &fx, id: "real", title: localizer.string("portfolio.col.realizedPnL"), width: realW, numeric: true)
        } else {
            let fixedSum: CGFloat = 96 + 138 + contractNameRoom + 64 + 52 + 70 + 104 + 92 + 148
            let venueW = max(110, availW - 16 - KeelTypography.columnWidth(fixedSum))
            addSimpleTrack(to: &fTracks, x: &fx, id: "time", title: localizer.string("portfolio.col.timeET"), width: KeelTypography.columnWidth(96))
            addSimpleTrack(to: &fTracks, x: &fx, id: "sym", title: localizer.string("portfolio.col.symbol"), width: KeelTypography.columnWidth(138 + contractNameRoom))
            addSimpleTrack(to: &fTracks, x: &fx, id: "side", title: localizer.string("portfolio.col.side"), width: KeelTypography.columnWidth(64))
            addSimpleTrack(to: &fTracks, x: &fx, id: "qty", title: localizer.string("portfolio.col.qty"), width: KeelTypography.columnWidth(52), numeric: true)
            addSimpleTrack(to: &fTracks, x: &fx, id: "px", title: localizer.string("portfolio.col.price"), width: KeelTypography.columnWidth(70), numeric: true)
            addSimpleTrack(to: &fTracks, x: &fx, id: "venue", title: localizer.string("portfolio.col.sessionAndVenue"), width: venueW)
            addSimpleTrack(to: &fTracks, x: &fx, id: "comm", title: localizer.string("portfolio.col.commission"), width: KeelTypography.columnWidth(104), numeric: true)
            addSimpleTrack(to: &fTracks, x: &fx, id: "real", title: localizer.string("portfolio.col.realizedPnL"), width: KeelTypography.columnWidth(92), numeric: true)
        }
        filledTracks = fTracks

        // 4. Cancelled column tracks (`Time (ET) | Symbol | Order | Qty | [TIF] | Reason`)
        var cTracks: [ResolvedTrack] = []
        var cx: CGFloat = 8
        if isDockedCompact {
            let fixedSum: CGFloat = 76 + 60 + 124 + 48 + 136
            let reasonW = max(110, availW - 16 - KeelTypography.columnWidth(fixedSum))
            addSimpleTrack(to: &cTracks, x: &cx, id: "time", title: localizer.string("portfolio.col.timeET"), width: KeelTypography.columnWidth(76))
            addSimpleTrack(to: &cTracks, x: &cx, id: "sym", title: localizer.string("portfolio.col.symbol"), width: KeelTypography.columnWidth(60))
            addSimpleTrack(to: &cTracks, x: &cx, id: "ord", title: localizer.string("portfolio.col.order"), width: KeelTypography.columnWidth(124))
            addSimpleTrack(to: &cTracks, x: &cx, id: "qty", title: localizer.string("portfolio.col.qty"), width: KeelTypography.columnWidth(48), numeric: true)
            addSimpleTrack(to: &cTracks, x: &cx, id: "reason", title: localizer.string("portfolio.col.reason"), width: reasonW)
        } else {
            let fixedSum: CGFloat = 88 + 68 + 154 + 56 + 52 + 148
            let reasonW = max(160, availW - 16 - KeelTypography.columnWidth(fixedSum))
            addSimpleTrack(to: &cTracks, x: &cx, id: "time", title: localizer.string("portfolio.col.timeET"), width: KeelTypography.columnWidth(88))
            addSimpleTrack(to: &cTracks, x: &cx, id: "sym", title: localizer.string("portfolio.col.symbol"), width: KeelTypography.columnWidth(68))
            addSimpleTrack(to: &cTracks, x: &cx, id: "ord", title: localizer.string("portfolio.col.order"), width: KeelTypography.columnWidth(154))
            addSimpleTrack(to: &cTracks, x: &cx, id: "qty", title: localizer.string("portfolio.col.qty"), width: KeelTypography.columnWidth(56), numeric: true)
            addSimpleTrack(to: &cTracks, x: &cx, id: "tif", title: localizer.string("portfolio.col.tif"), width: KeelTypography.columnWidth(52))
            addSimpleTrack(to: &cTracks, x: &cx, id: "reason", title: localizer.string("portfolio.col.reason"), width: reasonW)
        }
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
            col.title = track.title
            col.minWidth = 24
            col.maxWidth = 800
            col.width = track.width
        }
    }

    private func reloadActiveTableData() {
        let tv: PortfolioCanvasNSTableView
        switch portfolioViewModel.activeTab {
        case .positions: tv = positionsTableView
        case .orders: tv = ordersTableView
        case .filled: tv = filledTableView
        case .cancelled: tv = cancelledTableView
        }
        isSyncingTableSelection = true
        defer { isSyncingTableSelection = false }
        tv.reloadData()
        var selected = tv.selectedRowIndicesInViewModel()
        tv.keyboardRow = selected.first
        if portfolioViewModel.activeTab == .positions {
            selected.formUnion(IndexSet(portfolioViewModel.positionsTab.rows.indices.filter { portfolioViewModel.positionsTab.rows[$0].isMultiSelected }))
        }
        if selected.isEmpty {
            if !tv.selectedRowIndexes.isEmpty {
                tv.deselectAll(nil)
            }
        } else if tv.selectedRowIndexes != selected {
            tv.selectRowIndexes(selected, byExtendingSelection: false)
        }
    }

    private func syncInlineCellEditor() {
        // Check if any visible cell in `positionsTab` is actively editing
        var foundEdit: (rowIdx: Int, trackIdx: Int, text: String)?
        for (rIdx, row) in portfolioViewModel.positionsTab.rows.enumerated() where row.kind == .position {
            for (fOrd, origHeaderIdx) in positionsFittedColumnIndices.enumerated() where origHeaderIdx > 0 {
                let cellIdx = origHeaderIdx - 1
                if row.cells.indices.contains(cellIdx), row.cells[cellIdx].isActivelyEditing {
                    foundEdit = (rIdx, fOrd, row.cells[cellIdx].editingText ?? row.cells[cellIdx].text)
                    let headers = portfolioViewModel.positionsTab.headers
                    let column = headers.indices.contains(origHeaderIdx) ? headers[origHeaderIdx].label : ""
                    inlineCellEditorField.setSpokenName("\(row.underlyingSymbol), \(column)")
                    break
                }
            }
            if foundEdit != nil { break }
        }

        guard let edit = foundEdit,
              portfolioViewModel.activeTab == .positions,
              positionsTracks.indices.contains(edit.trackIdx) else {
            inlineCellEditorField.isHidden = true
            return
        }

        let track = positionsTracks[edit.trackIdx]
        let rowY = CGFloat(edit.rowIdx) * KeelMetrics.tableRowHeight + 3
        let fieldRect = CGRect(x: track.x + 2, y: rowY + 3, width: max(36, track.width - 6), height: 22)
        inlineCellEditorField.frame = fieldRect
        if inlineCellEditorField.stringValue != edit.text {
            inlineCellEditorField.stringValue = edit.text
        }
        inlineCellEditorField.applyLook(
            font: KeelTypography.systemFont(ofSize: 12, weight: .medium, tabularDigits: true),
            color: theme.text,
            alignment: .right,
            placeholder: "",
            placeholderColor: theme.muted
        )
        inlineCellEditorField.backgroundColor = theme.sunk
        inlineCellEditorField.drawsBackground = true
        inlineCellEditorField.isHidden = false
    }

    override public func layout() {
        super.layout()
        rebuildColumnTracks()

        let padX: CGFloat = 14
        let innerW = max(200, bounds.width - padX * 2)
        var y: CGFloat = 0

        // 1. Tab & Filter Bar (`36 pt`)
        let barH: CGFloat = 36
        var leftX = padX + 4
        let tabSize = tabBar.intrinsicContentSize
        tabBar.frame = CGRect(x: leftX, y: (barH - tabSize.height) * 0.5, width: tabSize.width, height: tabSize.height)
        leftX += tabSize.width + 8

        // Beside the docked panel, what does not fit goes into the next row (`.pk-dock .pf-bar`).
        var rowY: CGFloat = 0
        for (control, gap) in [
            (assetFilterSegment, 8), (fillRangeSegment, 8), (symbolFilterChip, 8), (columnsButton, 8),
            (cancelAllButton, 8), (keepOrdersButton, 6), (confirmCancelAllButton, 8)
        ] as [(NSView, CGFloat)] where !control.isHidden {
            let s = control.intrinsicContentSize
            if isDockedCompact, leftX > padX + 4, leftX + s.width > bounds.width - padX {
                leftX = padX + 4
                rowY += barH - 6
            }
            control.frame = CGRect(x: leftX, y: rowY + (barH - s.height) * 0.5, width: s.width, height: s.height)
            leftX += s.width + gap
        }

        var rightX = bounds.width - padX - 4
        if !replayTagView.isHidden {
            let s = replayTagView.intrinsicContentSize
            rightX -= s.width
            replayTagView.frame = CGRect(x: rightX, y: (barH - s.height) * 0.5, width: s.width, height: s.height)
            rightX -= 8
        }
        y += rowY + barH

        // 2. Inline feedback / Undo note bars (`orders` & `columns`)
        if let ordersNoteBarView {
            ordersNoteBarView.frame = CGRect(x: padX + 4, y: y, width: innerW - 8, height: 28)
            y += 34
        }
        if let columnsNoteBarView {
            columnsNoteBarView.frame = CGRect(x: padX + 4, y: y, width: innerW - 8, height: 28)
            y += 34
        }

        // 3. Cancelled provenance line (`"Cancelled orders come from IBKR and cover today only."`)
        if portfolioViewModel.activeTab == .cancelled {
            cancelledProvenanceFrame = CGRect(x: padX + 8, y: y + 2, width: innerW - 16, height: 18)
            y += 24
        } else {
            cancelledProvenanceFrame = .zero
        }

        // 4. Sticky Header (`28 pt` or `80 pt` full-bleed pocket)
        let headH = stickyHeaderHeight
        stickyHeaderView.frame = CGRect(x: padX, y: y, width: innerW, height: headH)
        y += headH

        // 5. Sticky Bottom Footer (`Positions` tab) or Statement Setup Hint (`Filled` 7d tab)
        let footerH: CGFloat = (portfolioViewModel.activeTab == .positions) ? 30 : 0
        if footerH > 0 {
            stickyFooterView.frame = CGRect(x: padX, y: max(y, bounds.height - footerH), width: innerW, height: footerH)
        }

        var bottomReserve = footerH
        if portfolioViewModel.activeTab == .filled && portfolioViewModel.filledTab.showsStatementSetupHint {
            let hintH: CGFloat = 38
            let hintY = max(y + 60, bounds.height - hintH - 10)
            statementHintBarFrame = CGRect(x: padX + 6, y: hintY, width: innerW - 12, height: hintH)
            let btnS = statementSettingsButton.intrinsicContentSize
            statementSettingsButton.frame = CGRect(
                x: statementHintBarFrame.maxX - 10 - btnS.width,
                y: statementHintBarFrame.midY - btnS.height * 0.5,
                width: btnS.width,
                height: btnS.height
            )
            bottomReserve = (bounds.height - hintY) + 4
        } else {
            statementHintBarFrame = .zero
        }

        let scrollH = max(40, bounds.height - y - bottomReserve)
        let scrollFrame = CGRect(x: padX, y: y, width: innerW, height: scrollH)
        positionsScrollView.frame = scrollFrame
        ordersScrollView.frame = scrollFrame
        filledScrollView.frame = scrollFrame
        cancelledScrollView.frame = scrollFrame

        let posRowsH = max(scrollH, CGFloat(max(1, portfolioViewModel.positionsTab.rows.count)) * 28 + 10)
        positionsTableView.frame = CGRect(x: 0, y: 0, width: max(innerW, positionsContentWidth), height: posRowsH)

        let ordRowsH = max(scrollH, CGFloat(max(1, ordersFlatEntries.count)) * 28 + 10)
        ordersTableView.frame = CGRect(x: 0, y: 0, width: innerW, height: ordRowsH)

        var fillH: CGFloat = 10
        for e in filledFlatEntries {
            switch e {
            case .dayHeader: fillH += 36
            case .fill: fillH += 28
            }
        }
        filledTableView.frame = CGRect(x: 0, y: 0, width: innerW, height: max(scrollH, fillH))

        let canRowsH = max(scrollH, CGFloat(max(1, portfolioViewModel.cancelledTab.rows.count)) * 28 + 36)
        cancelledTableView.frame = CGRect(x: 0, y: 0, width: innerW, height: canRowsH)

        syncInlineCellEditor()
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

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()

        // Top hairline (`hair-t`)
        let topLine = NSBezierPath()
        topLine.lineWidth = 0.75
        topLine.move(to: CGPoint(x: 14, y: 0.5))
        topLine.line(to: CGPoint(x: max(14, bounds.width - 14), y: 0.5))
        theme.line.setStroke()
        topLine.stroke()

        // Top hint text (`"Order held while you point here. Numbers keep updating."` or cell-edit hint)
        if portfolioViewModel.activeTab == .positions,
           let hint = portfolioViewModel.positionsTab.topHintText,
           !hint.isEmpty {
            let startX = (!columnsButton.isHidden ? columnsButton.frame.maxX : assetFilterSegment.frame.maxX) + 12
            let endX = bounds.width - 18
            if endX > startX + 40 {
                KeelTypography.drawSingleLine(
                    hint,
                    in: CGRect(x: startX, y: 0, width: endX - startX, height: 36),
                    font: KeelTypography.font(.callout, tabularDigits: false),
                    color: theme.accent,
                    alignment: .left
                )
            }
        }

        // Frozen warning text in bar
        if portfolioViewModel.isFrozen, let frozenText = portfolioViewModel.frozenText {
            let rightAnchor = bounds.width - 18
            let w = KeelTypography.measureSingleLine(frozenText, font: KeelTypography.font(.callout)).width + 6
            KeelTypography.drawSingleLine(
                frozenText,
                in: CGRect(x: max(200, rightAnchor - w), y: 0, width: w, height: 36),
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

        // Filled 7-day statement setup hint bar (`portfolio-filled-dark.png`)
        if portfolioViewModel.activeTab == .filled,
           portfolioViewModel.filledTab.showsStatementSetupHint,
           statementHintBarFrame.width > 40 {
            KeelDrawing.fillRoundedRect(statementHintBarFrame, radius: 8, color: theme.sunk)
            KeelDrawing.strokeRoundedRect(statementHintBarFrame, radius: 8, lineWidth: 0.75, color: theme.line)
            KeelDrawing.drawSymbol(
                named: "info.circle",
                in: CGRect(x: statementHintBarFrame.minX + 10, y: statementHintBarFrame.midY - 6.5, width: 13, height: 13),
                pointSize: 12,
                color: theme.muted
            )
            let maxX = statementSettingsButton.frame.minX - 10
            KeelTypography.drawSingleLine(
                portfolioViewModel.filledTab.statementSetupHintText,
                in: CGRect(
                    x: statementHintBarFrame.minX + 28,
                    y: statementHintBarFrame.minY,
                    width: max(0, maxX - (statementHintBarFrame.minX + 28)),
                    height: statementHintBarFrame.height
                ),
                font: KeelTypography.font(.callout, tabularDigits: false),
                color: theme.text,
                alignment: .left
            )
        }
    }

    // MARK: - Context Menu Item Construction (`portfolio-position-menu`, `portfolio-option-menu`, `portfolio-order-menu`)

    fileprivate func buildRichPositionContextMenu(for row: PortfolioPositionsTableRowViewModel) -> [PortfolioMenuActionItem] {
        guard let pid = row.positionId else { return [] }
        let sym = row.underlyingSymbol
        var items: [PortfolioMenuActionItem] = [
            PortfolioMenuActionItem(
                spec: ContextMenuItemSpec(id: "ql-\(pid)", title: localizer.string("portfolio.menu.quickLook")),
                handler: { [weak self] in self?.onQuickLookRequested?() }
            ),
            PortfolioMenuActionItem(spec: ContextMenuItemSpec(id: "sep-1", title: "-"))
        ]

        let addSpec = row.contextMenuItems.first(where: { $0.id.hasPrefix("add-") })
        let redSpec = row.contextMenuItems.first(where: { $0.id.hasPrefix("reduce-") })
        let clsSpec = row.contextMenuItems.first(where: { $0.id.hasPrefix("close-") })
        let exSpec = row.contextMenuItems.first(where: { $0.id.hasPrefix("exercise-") })
        let ordSpec = row.contextMenuItems.first(where: { $0.id.hasPrefix("orders-") })

        items.append(
            PortfolioMenuActionItem(
                spec: ContextMenuItemSpec(
                    id: "add-\(pid)",
                    title: localizer.string("portfolio.menu.addToPosition"),
                    isEnabled: addSpec?.isEnabled ?? true,
                    disabledReason: addSpec?.disabledReason
                ),
                handler: { [weak self] in self?.onPositionRowAction?(pid, .add) }
            )
        )
        items.append(
            PortfolioMenuActionItem(
                spec: ContextMenuItemSpec(
                    id: "reduce-\(pid)",
                    title: localizer.string("portfolio.menu.reducePosition"),
                    isEnabled: redSpec?.isEnabled ?? true,
                    disabledReason: redSpec?.disabledReason
                ),
                handler: { [weak self] in self?.onPositionRowAction?(pid, .reduce) }
            )
        )
        items.append(
            PortfolioMenuActionItem(
                spec: ContextMenuItemSpec(
                    id: "close-\(pid)",
                    title: localizer.string("portfolio.menu.closePosition"),
                    isEnabled: clsSpec?.isEnabled ?? true,
                    disabledReason: clsSpec?.disabledReason
                ),
                handler: { [weak self] in self?.onPositionRowAction?(pid, .close) }
            )
        )
        if let exSpec {
            items.append(
                PortfolioMenuActionItem(
                    spec: ContextMenuItemSpec(
                        id: "exercise-\(pid)",
                        title: localizer.string("portfolio.menu.exercise"),
                        isEnabled: exSpec.isEnabled,
                        disabledReason: exSpec.disabledReason
                    ),
                    handler: { [weak self] in self?.onPositionRowAction?(pid, .exercise) }
                )
            )
        }
        items.append(PortfolioMenuActionItem(spec: ContextMenuItemSpec(id: "sep-2", title: "-")))
        items.append(
            PortfolioMenuActionItem(
                spec: ContextMenuItemSpec(id: "alert-\(pid)", title: localizer.string("portfolio.menu.addAlert")),
                handler: { [weak self] in self?.onPositionRowAction?(pid, .addAlert) }
            )
        )
        items.append(PortfolioMenuActionItem(spec: ContextMenuItemSpec(id: "sep-3", title: "-")))
        items.append(
            PortfolioMenuActionItem(
                spec: ContextMenuItemSpec(id: "chart-\(pid)", title: localizer.format("portfolio.menu.showSymbolOnChart", sym)),
                handler: { [weak self] in self?.onOpenSymbolOnTrade?(sym, false) }
            )
        )
        items.append(
            PortfolioMenuActionItem(
                spec: ContextMenuItemSpec(id: "chain-\(pid)", title: localizer.format("portfolio.menu.openSymbolOptionChain", sym)),
                handler: { [weak self] in self?.onPositionRowAction?(pid, .options) }
            )
        )
        items.append(
            PortfolioMenuActionItem(
                spec: ContextMenuItemSpec(
                    id: "orders-\(pid)",
                    title: localizer.format("portfolio.menu.showOrdersForSymbol", sym),
                    isEnabled: ordSpec?.isEnabled ?? (row.primaryWorkingOrderId != nil),
                    disabledReason: ordSpec?.disabledReason
                ),
                handler: { [weak self] in self?.onJumpToSymbolOrders?(sym, row.primaryWorkingOrderId) }
            )
        )
        return items
    }

    fileprivate func buildRichWorkingOrderContextMenu(for row: PortfolioWorkingOrderRowViewModel) -> [PortfolioMenuActionItem] {
        let oid = row.orderId
        let sym = row.underlyingSymbol
        let modSpec = row.contextMenuItems.first(where: { $0.id.hasPrefix("mod-") })
        let canSpec = row.contextMenuItems.first(where: { $0.id.hasPrefix("cancel-") })

        return [
            PortfolioMenuActionItem(
                spec: ContextMenuItemSpec(id: "ql-\(oid)", title: localizer.string("portfolio.menu.quickLook")),
                handler: { [weak self] in self?.onQuickLookRequested?() }
            ),
            PortfolioMenuActionItem(spec: ContextMenuItemSpec(id: "sep-1", title: "-")),
            PortfolioMenuActionItem(
                spec: ContextMenuItemSpec(
                    id: "mod-\(oid)",
                    title: localizer.string("portfolio.action.modify"),
                    isEnabled: modSpec?.isEnabled ?? true,
                    disabledReason: modSpec?.disabledReason
                ),
                handler: { [weak self] in
                    guard let self else { return }
                    let anchor = self.modifyAnchorRect(forOrderId: oid, in: self) ?? CGRect(x: self.bounds.midX, y: 120, width: 60, height: 22)
                    self.onOpenModifyOrderPopover?(oid, anchor)
                }
            ),
            PortfolioMenuActionItem(
                spec: ContextMenuItemSpec(
                    id: "cancel-\(oid)",
                    title: localizer.string("portfolio.alert.cancelOrder") + "\u{2026}",
                    isEnabled: canSpec?.isEnabled ?? true,
                    isDestructive: false,
                    disabledReason: canSpec?.disabledReason
                ),
                handler: { [weak self] in self?.onAskCancelOrder?(oid) }
            ),
            PortfolioMenuActionItem(spec: ContextMenuItemSpec(id: "sep-2", title: "-")),
            PortfolioMenuActionItem(
                spec: ContextMenuItemSpec(id: "alert-\(oid)", title: localizer.string("portfolio.menu.addAlert")),
                handler: nil
            ),
            PortfolioMenuActionItem(
                spec: ContextMenuItemSpec(id: "chart-\(oid)", title: localizer.string("portfolio.action.showOnChart")),
                handler: { [weak self] in self?.onOpenSymbolOnTrade?(sym, false) }
            ),
            PortfolioMenuActionItem(
                spec: ContextMenuItemSpec(id: "filter-\(oid)", title: localizer.format("portfolio.menu.showOnlySymbol", sym)),
                handler: { [weak self] in self?.onJumpToSymbolOrders?(sym, oid) }
            )
        ]
    }

    public func contextMenuActionItems(forPositionId positionId: String) -> [PortfolioMenuActionItem] {
        guard let row = portfolioViewModel.positionsTab.rows.first(where: {
            $0.kind == .position && $0.positionId == positionId
        }) else {
            return []
        }
        return buildRichPositionContextMenu(for: row)
    }

    public func contextMenuActionItems(forWorkingOrderId orderId: String) -> [PortfolioMenuActionItem] {
        guard let row = portfolioViewModel.ordersTab.workingRows.first(where: { $0.orderId == orderId }) else {
            return []
        }
        return buildRichWorkingOrderContextMenu(for: row)
    }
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
            owner.onBeginColumnResize?(col, Double(pt.x / KeelTypography.columnScale))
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
            owner.onUpdateColumnResize?(Double(pt.x / KeelTypography.columnScale))
        case .columnMove:
            owner.activeHeaderDragPointerX = pt.x
            // Horizontal edge auto-scroll when table is wider than viewport (`FEATURE-SPEC.md` §2)
            if let sv = owner.positionsTableView.enclosingScrollView {
                var origin = sv.contentView.bounds.origin
                if pt.x > bounds.width - 32 {
                    origin.x = min(max(0, owner.positionsTableView.bounds.width - sv.bounds.width), origin.x + 14)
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

    override func rightMouseDown(with event: NSEvent) {
        guard let owner, owner.portfolioViewModel.activeTab == .positions else { return }
        let ptInOwner = owner.convert(event.locationInWindow, from: nil)
        let loc = owner.localizer
        let items: [PortfolioTableView.PortfolioMenuActionItem] = [
            PortfolioTableView.PortfolioMenuActionItem(
                spec: ContextMenuItemSpec(
                    id: "hdr-cols",
                    title: loc.string("portfolio.columnsEllipsis"),
                    isEnabled: owner.portfolioViewModel.positionsTab.isColumnsButtonEnabled,
                    disabledReason: owner.portfolioViewModel.positionsTab.columnsButtonDisabledReason
                ),
                handler: { [weak owner] in
                    guard let owner else { return }
                    owner.onToggleColumnsPopover?(owner.columnsButtonAnchorRect(in: owner))
                }
            ),
            PortfolioTableView.PortfolioMenuActionItem(
                spec: ContextMenuItemSpec(
                    id: "hdr-reset",
                    title: loc.string("portfolio.chooser.resetToDefault"),
                    isEnabled: !owner.portfolioViewModel.columnChooser.isDefault
                ),
                handler: { [weak owner] in owner?.onResetAllColumns?() }
            )
        ]
        owner.onPresentContextMenu?(items, ptInOwner)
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

        let bottomRule = NSBezierPath()
        bottomRule.lineWidth = 0.75
        bottomRule.move(to: CGPoint(x: 0, y: bounds.height - 0.5))
        bottomRule.line(to: CGPoint(x: bounds.width, y: bounds.height - 0.5))
        theme.line.setStroke()
        bottomRule.stroke()

        let topOffset: CGFloat = owner.usesFullBleedStickyPocket ? KeelMetrics.toolbarHeight : 0
        let hRectHeight = max(24, bounds.height - topOffset)
        let sx = scrollXOffset

        // Draw non-pinned columns first, then pinned `Symbol` on top so horizontal scroll passes cleanly underneath `Symbol`
        let tracks = currentTracks
        for pass in [false, true] {
            for (idx, tr) in tracks.enumerated() where tr.isPinnedFirst == pass {
                let x = tr.isPinnedFirst ? tr.x : (tr.x - sx)
                let cellRect = CGRect(x: x, y: topOffset, width: tr.width, height: hRectHeight)
                if tr.isPinnedFirst && sx > 0 {
                    theme.background.setFill()
                    CGRect(x: 0, y: topOffset, width: tr.x + tr.width + 2, height: hRectHeight - 1).fill()
                }

                // Vertical header separator (`--th-sep`)
                if idx > 0 {
                    let sep = NSBezierPath()
                    sep.lineWidth = 1.0
                    sep.move(to: CGPoint(x: cellRect.minX, y: cellRect.minY + 7))
                    sep.line(to: CGPoint(x: cellRect.minX, y: cellRect.maxY - 7))
                    theme.tableHeaderSeparator.setStroke()
                    sep.stroke()
                }

                let isSorted = (tr.sortDirection != nil)
                let font = KeelTypography.systemFont(
                    ofSize: 11.5,
                    weight: isSorted ? .bold : .medium,
                    tabularDigits: false
                )
                let baseFg = isSorted ? theme.text : theme.muted
                let fg = tr.isDragSource ? baseFg.withAlphaComponent(0.35) : baseFg

                var textRect = cellRect.insetBy(dx: 5, dy: 0)
                if let dir = tr.sortDirection {
                    textRect.size.width = max(0, textRect.width - 12)
                    let arrowCenter = CGPoint(x: cellRect.maxX - 8, y: cellRect.midY)
                    let tri = NSBezierPath()
                    if dir == .ascending {
                        tri.move(to: CGPoint(x: arrowCenter.x, y: arrowCenter.y - 3))
                        tri.line(to: CGPoint(x: arrowCenter.x + 3.5, y: arrowCenter.y + 2.5))
                        tri.line(to: CGPoint(x: arrowCenter.x - 3.5, y: arrowCenter.y + 2.5))
                    } else {
                        tri.move(to: CGPoint(x: arrowCenter.x - 3.5, y: arrowCenter.y - 2.5))
                        tri.line(to: CGPoint(x: arrowCenter.x + 3.5, y: arrowCenter.y - 2.5))
                        tri.line(to: CGPoint(x: arrowCenter.x, y: arrowCenter.y + 3))
                    }
                    tri.close()
                    fg.setFill()
                    tri.fill()
                }

                KeelTypography.drawSingleLine(
                    tr.title,
                    in: textRect,
                    font: font,
                    color: fg,
                    alignment: tr.isNumeric ? .right : .left
                )
            }
        }

        // Trailing end separator after last column header (`portfolio-positions-dark.png`)
        if let last = tracks.last {
            let endX = (last.isPinnedFirst ? last.x : (last.x - sx)) + last.width
            if endX < bounds.width - 8 {
                let sep = NSBezierPath()
                sep.lineWidth = 1.0
                sep.move(to: CGPoint(x: endX, y: topOffset + 7))
                sep.line(to: CGPoint(x: endX, y: topOffset + hRectHeight - 7))
                theme.tableHeaderSeparator.setStroke()
                sep.stroke()
            }
        }

        // Active column drag drop-line (`pf-ins`) and floating lifted header chip (`pf-float`)
        if owner.portfolioViewModel.activeTab == .positions,
           let dragLabel = owner.portfolioViewModel.positionsTab.activeColumnDragLabel,
           let dropX = owner.portfolioViewModel.positionsTab.activeColumnDragDropLineX {
            let localDropX = CGFloat(dropX) - sx
            let lineRect = CGRect(x: localDropX - 1, y: topOffset + 4, width: 2, height: max(8, hRectHeight - 8))
            KeelDrawing.fillRoundedRect(lineRect, radius: 1, color: theme.accent)

            let floatFont = KeelTypography.systemFont(ofSize: 11, weight: .semibold, tabularDigits: false)
            let chipW = KeelTypography.measureSingleLine(dragLabel, font: floatFont).width + 20
            let ptrX = owner.activeHeaderDragPointerX ?? localDropX
            let chipX = min(max(4, ptrX - chipW * 0.5), max(4, bounds.width - chipW - 4))
            let chipRect = CGRect(x: chipX, y: topOffset + 3, width: chipW, height: 22)
            KeelDrawing.fillRoundedRect(chipRect, radius: 6, color: theme.panel)
            KeelDrawing.strokeRoundedRect(chipRect, radius: 6, lineWidth: 1.0, color: theme.accent)
            KeelTypography.drawSingleLine(dragLabel, in: chipRect, font: floatFont, color: theme.text, alignment: .center)
        }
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

        let topRule = NSBezierPath()
        topRule.lineWidth = 0.75
        topRule.move(to: CGPoint(x: 0, y: 0.5))
        topRule.line(to: CGPoint(x: bounds.width, y: 0.5))
        theme.line.setStroke()
        topRule.stroke()

        let totalRow = owner.portfolioViewModel.positionsTab.totalFooterRow
        let sx = owner.positionsTableView.enclosingScrollView?.contentView.bounds.origin.x ?? 0
        let boldFont = KeelTypography.systemFont(ofSize: 12.5, weight: .semibold, tabularDigits: true)
        let titleFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: false)

        // Draw non-pinned cells first, then pinned `Total · N positions`
        for (fOrd, origIdx) in owner.positionsFittedColumnIndices.enumerated() where origIdx > 0 && fOrd < owner.positionsTracks.count {
            let cellIdx = origIdx - 1
            guard totalRow.cells.indices.contains(cellIdx) else { continue }
            let cell = totalRow.cells[cellIdx]
            guard !cell.text.isEmpty else { continue }
            let tr = owner.positionsTracks[fOrd]
            let rect = CGRect(x: tr.x - sx, y: 0, width: tr.width, height: bounds.height).insetBy(dx: 2, dy: 0)
            let fg: NSColor
            switch cell.tone {
            case .positive: fg = theme.rise
            case .negative: fg = theme.fall
            case .warning: fg = theme.warning
            case .critical: fg = theme.danger
            case .neutral: fg = theme.text
            }
            let alpha: CGFloat = cell.isFrozen ? 0.50 : 1.0
            KeelTypography.drawSingleLine(cell.text, in: rect, font: boldFont, color: fg.withAlphaComponent(alpha), alignment: .right)
        }

        if let symTrack = owner.positionsTracks.first {
            if sx > 0 {
                theme.background.setFill()
                CGRect(x: 0, y: 1, width: symTrack.x + symTrack.width + 2, height: bounds.height - 1).fill()
            }
            KeelTypography.drawSingleLine(
                totalRow.symbolTitle,
                in: CGRect(x: symTrack.x + 5, y: 0, width: symTrack.width - 10, height: bounds.height),
                font: titleFont,
                color: theme.text,
                alignment: .left
            )
        }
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

    public init(tabKind: PortfolioTabId) {
        self.tabKind = tabKind
        super.init(frame: .zero)
        // `B`, `S` and `A` are commands; they never look for a row.
        allowsTypeSelect = false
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
        default:
            nextResponder?.keyDown(with: event)
        }
    }

    /// To the next row that can be chosen, in the order in which the rows are drawn.
    private func walk(by step: Int, isShift: Bool) {
        guard let owner else { return }
        let extends = isShift && tabKind == .positions
        if extends, owner.onStepMultiSelection?(step) != true { return }
        let current = keyboardRow ?? selectedRow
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
                    scrollRowToVisible(next)
                    if !extends { owner.onWalkToWorkspaceItem?(selection) }
                    return
                }
            }
            next += step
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
            guard let modify = genericRowActionRects(actions: rows[row].hoverActions, in: rect(ofRow: row))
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
        switch tabKind {
        case .positions:
            let rows = owner.portfolioViewModel.positionsTab.rows
            guard rows.indices.contains(row) else {
                return colIndex == 0 ? owner.portfolioViewModel.positionsTab.emptyText : ""
            }
            let r = rows[row]
            if colIndex == 0 {
                return r.symbolTitle
            }
            guard owner.positionsFittedColumnIndices.indices.contains(colIndex) else { return "" }
            let cellIdx = owner.positionsFittedColumnIndices[colIndex] - 1
            return r.cells.indices.contains(cellIdx) ? r.cells[cellIdx].text : ""

        case .orders:
            guard owner.ordersFlatEntries.indices.contains(row) else { return nil }
            switch owner.ordersFlatEntries[row] {
            case .working(let r):
                switch colIndex {
                case 0: return r.instrumentDisplayLabel
                case 1: return r.titleText
                case 2: return r.quantityText
                case 3: return r.priceCellText
                default: return r.statusLabel
                }
            case .done(let d):
                switch colIndex {
                case 0: return d.instrumentLabel
                case 1: return d.titleText
                case 2: return d.quantityText
                case 3: return d.priceText
                default: return d.stateLabel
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
                switch colIndex {
                case 0: return r.timeLabel
                case 1: return r.instrumentLabel
                case 2: return r.sideWord
                case 3: return r.quantityText
                case 4: return r.priceText
                default: return r.realizedPnLText
                }
            }

        case .cancelled:
            let rows = owner.portfolioViewModel.cancelledTab.rows
            guard rows.indices.contains(row) else { return nil }
            let r = rows[row]
            switch colIndex {
            case 0: return r.timeLabel
            case 1: return r.instrumentLabel
            case 2: return r.orderSummaryText
            case 3: return r.quantityText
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
                case .cancelled: return .cancelledOrder(id: d.entityId)
                case .rejected: return .order(id: d.entityId)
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
        guard let owner else { return 28 }
        if tabKind == .filled, owner.filledFlatEntries.indices.contains(row) {
            if case .dayHeader = owner.filledFlatEntries[row] {
                return 36
            }
        }
        return 28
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
        if tabKind == .positions {
            owner?.onPositionsHoverChanged?(true)
        }
    }

    override public func mouseMoved(with event: NSEvent) {
        guard let owner else { return }
        if tabKind == .positions && !owner.portfolioViewModel.positionsTab.isOrderHeldWhilePointing {
            owner.onPositionsHoverChanged?(true)
        }
        let pt = convert(event.locationInWindow, from: nil)
        let rIdx = row(at: pt)
        let key = rIdx >= 0 ? "\(tabKind.rawValue):\(rIdx)" : nil
        if owner.hoveredRowKey != key {
            owner.hoveredRowKey = key
            needsDisplay = true
        }
    }

    override public func mouseExited(with event: NSEvent) {
        guard let owner else { return }
        if owner.hoveredRowKey != nil {
            owner.hoveredRowKey = nil
            needsDisplay = true
        }
        if tabKind == .positions {
            owner.onPositionsHoverChanged?(false)
        }
    }

    // MARK: - Pointer Click, Double-Click, & Context Menu Dispatch

    override public func mouseDown(with event: NSEvent) {
        guard let owner else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let rIdx = row(at: pt)
        guard rIdx >= 0 else { return }

        switch tabKind {
        case .positions:
            handlePositionsClick(rowIndex: rIdx, point: pt, clickCount: event.clickCount, modifiers: event.modifierFlags, owner: owner)
        case .orders:
            handleOrdersClick(rowIndex: rIdx, point: pt, clickCount: event.clickCount, owner: owner)
        case .filled:
            handleFilledClick(rowIndex: rIdx, point: pt, clickCount: event.clickCount, owner: owner)
        case .cancelled:
            handleCancelledClick(rowIndex: rIdx, point: pt, clickCount: event.clickCount, owner: owner)
        }
    }

    override public func rightMouseDown(with event: NSEvent) {
        guard let owner else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let rIdx = row(at: pt)
        guard rIdx >= 0 else { return }
        let ptInOwner = owner.convert(event.locationInWindow, from: nil)

        switch tabKind {
        case .positions:
            guard owner.portfolioViewModel.positionsTab.rows.indices.contains(rIdx) else { return }
            let row = owner.portfolioViewModel.positionsTab.rows[rIdx]
            if row.kind == .position, let pid = row.positionId {
                owner.onSelectWorkspaceItem?(.position(id: pid), [])
                owner.onPresentContextMenu?(owner.buildRichPositionContextMenu(for: row), ptInOwner)
            }
        case .orders:
            guard owner.ordersFlatEntries.indices.contains(rIdx) else { return }
            switch owner.ordersFlatEntries[rIdx] {
            case .working(let r):
                owner.onSelectWorkspaceItem?(.order(id: r.orderId), [])
                owner.onPresentContextMenu?(owner.buildRichWorkingOrderContextMenu(for: r), ptInOwner)
            case .done(let d):
                let sel: WorkspaceSelection = (d.kind == .fill) ? .fill(id: d.entityId) : (d.kind == .cancelled ? .cancelledOrder(id: d.entityId) : .order(id: d.entityId))
                owner.onSelectWorkspaceItem?(sel, [])
                var items: [PortfolioTableView.PortfolioMenuActionItem] = [
                    PortfolioTableView.PortfolioMenuActionItem(
                        spec: ContextMenuItemSpec(
                            id: "replay-\(d.entityId)",
                            title: owner.localizer.string("portfolio.action.replayThisMoment"),
                            isEnabled: d.replayMinuteET != nil,
                            disabledReason: d.replayMinuteET == nil ? owner.localizer.string("portfolio.rejectedBeforeWorked") : nil
                        ),
                        handler: { [weak owner] in
                            if let min = d.replayMinuteET {
                                owner?.onReplayMoment?(0, min)
                            }
                        }
                    ),
                    PortfolioTableView.PortfolioMenuActionItem(
                        spec: ContextMenuItemSpec(id: "chart-\(d.entityId)", title: owner.localizer.string("portfolio.action.showOnChart")),
                        handler: { [weak owner] in owner?.onOpenSymbolOnTrade?(d.underlyingSymbol, false) }
                    )
                ]
                if d.isRejected {
                    items.append(PortfolioTableView.PortfolioMenuActionItem(spec: ContextMenuItemSpec(id: "sep-r", title: "-")))
                    items.append(
                        PortfolioTableView.PortfolioMenuActionItem(
                            spec: ContextMenuItemSpec(id: "clear-\(d.entityId)", title: owner.localizer.string("portfolio.menu.clearRejectedOrder")),
                            handler: { [weak owner] in owner?.onClearRejectedOrder?(d.entityId) }
                        )
                    )
                }
                owner.onPresentContextMenu?(items, ptInOwner)
            default:
                break
            }
        case .filled:
            guard owner.filledFlatEntries.indices.contains(rIdx),
                  case .fill(let r) = owner.filledFlatEntries[rIdx] else { return }
            owner.onSelectWorkspaceItem?(.fill(id: r.executionId), [])
            let items: [PortfolioTableView.PortfolioMenuActionItem] = [
                PortfolioTableView.PortfolioMenuActionItem(
                    spec: ContextMenuItemSpec(id: "ql-\(r.executionId)", title: owner.localizer.string("portfolio.menu.quickLook")),
                    handler: { [weak owner] in owner?.onQuickLookRequested?() }
                ),
                PortfolioTableView.PortfolioMenuActionItem(spec: ContextMenuItemSpec(id: "sep-1", title: "-")),
                PortfolioTableView.PortfolioMenuActionItem(
                    spec: ContextMenuItemSpec(id: "replay-\(r.executionId)", title: owner.localizer.string("portfolio.action.replayThisMoment")),
                    handler: { [weak owner] in owner?.onReplayMoment?(r.replayDayOffset, r.replayMinuteET) }
                ),
                PortfolioTableView.PortfolioMenuActionItem(
                    spec: ContextMenuItemSpec(id: "chart-\(r.executionId)", title: owner.localizer.string("portfolio.action.showOnChart")),
                    handler: { [weak owner] in owner?.onOpenSymbolOnTrade?(r.underlyingSymbol, false) }
                )
            ]
            owner.onPresentContextMenu?(items, ptInOwner)
        case .cancelled:
            guard owner.portfolioViewModel.cancelledTab.rows.indices.contains(rIdx) else { return }
            let r = owner.portfolioViewModel.cancelledTab.rows[rIdx]
            owner.onSelectWorkspaceItem?(.cancelledOrder(id: r.orderId), [])
            let items: [PortfolioTableView.PortfolioMenuActionItem] = [
                PortfolioTableView.PortfolioMenuActionItem(
                    spec: ContextMenuItemSpec(id: "ql-\(r.orderId)", title: owner.localizer.string("portfolio.menu.quickLook")),
                    handler: { [weak owner] in owner?.onQuickLookRequested?() }
                ),
                PortfolioTableView.PortfolioMenuActionItem(spec: ContextMenuItemSpec(id: "sep-1", title: "-")),
                PortfolioTableView.PortfolioMenuActionItem(
                    spec: ContextMenuItemSpec(id: "replay-\(r.orderId)", title: owner.localizer.string("portfolio.action.replayThisMoment")),
                    handler: { [weak owner] in
                        if let min = r.replayMinuteET {
                            owner?.onReplayMoment?(0, min)
                        }
                    }
                ),
                PortfolioTableView.PortfolioMenuActionItem(
                    spec: ContextMenuItemSpec(id: "chart-\(r.orderId)", title: owner.localizer.string("portfolio.action.showOnChart")),
                    handler: { [weak owner] in owner?.onOpenSymbolOnTrade?(r.underlyingSymbol, false) }
                )
            ]
            owner.onPresentContextMenu?(items, ptInOwner)
        }
    }

    private func handlePositionsClick(
        rowIndex: Int,
        point: CGPoint,
        clickCount: Int,
        modifiers: NSEvent.ModifierFlags,
        owner: PortfolioTableView
    ) {
        let rows = owner.portfolioViewModel.positionsTab.rows
        guard rows.indices.contains(rowIndex) else { return }
        let r = rows[rowIndex]
        let rowRect = rect(ofRow: rowIndex)

        switch r.kind {
        case .position:
            guard let pid = r.positionId else { return }
            let isRowVisibleActions = (r.isSelected && !owner.isDockedTight) || (owner.hoveredRowKey == "positions:\(rowIndex)")
            if isRowVisibleActions, !r.hoverActions.isEmpty {
                for (btnRect, action) in positionActionButtonRects(for: r, in: rowRect, owner: owner) where btnRect.contains(point) {
                    guard action.isEnabled else { return }
                    owner.onSelectWorkspaceItem?(.position(id: pid), [])
                    if action.id.hasPrefix("pf-add-") {
                        owner.onPositionRowAction?(pid, .add)
                    } else if action.id.hasPrefix("pf-red-") {
                        owner.onPositionRowAction?(pid, .reduce)
                    } else if action.id.hasPrefix("pf-close-") {
                        owner.onPositionRowAction?(pid, .close)
                    } else if action.id.hasPrefix("pf-opt-") {
                        owner.onPositionRowAction?(pid, .options)
                    }
                    return
                }
            }

            // Working-order chip click (`Sell stop 172.00`) -> switches to `Orders` filtered to that symbol!
            if let chipRect = positionOrderChipRect(for: r, in: rowRect, owner: owner), chipRect.contains(point) {
                owner.onJumpToSymbolOrders?(r.underlyingSymbol, r.primaryWorkingOrderId)
                return
            }

            // Editable cell click / double-click (`Qty`, `Entry`, `Stop`, `Target`)
            for (fOrd, origIdx) in owner.positionsFittedColumnIndices.enumerated() where origIdx > 0 && fOrd < owner.positionsTracks.count {
                let tr = owner.positionsTracks[fOrd]
                let cellRect = CGRect(x: tr.x, y: rowRect.minY, width: tr.width, height: rowRect.height)
                guard cellRect.contains(point) else { continue }
                let editCol = tr.editableColumn ?? (tr.columnId == .quantity ? .quantity : nil)
                let cellIdx = origIdx - 1
                if r.cells.indices.contains(cellIdx), r.cells[cellIdx].hasPendingChange {
                    if let oid = r.primaryWorkingOrderId {
                        if point.x >= cellRect.maxX - 22 {
                            owner.onDropPendingOrderModification?(oid)
                        } else {
                            owner.onReviewPendingOrderModification?(oid)
                        }
                        return
                    }
                }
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
            for (btnRect, action) in genericRowActionRects(actions: r.hoverActions, in: rowRect) where btnRect.contains(point) {
                guard action.isEnabled else { return }
                if action.id.hasPrefix("pf-res-") {
                    owner.onResumeDraft?(dKey)
                } else if action.id.hasPrefix("pf-dis-") {
                    owner.onDiscardDraft?(dKey)
                }
                return
            }
            if clickCount == 2 {
                owner.onResumeDraft?(dKey)
            }

        case .loneWorkingOrder, .orderSentenceSubrow:
            guard let oid = r.orderId else { return }
            for (btnRect, action) in genericRowActionRects(actions: r.hoverActions, in: rowRect) where btnRect.contains(point) {
                guard action.isEnabled else { return }
                if action.id.hasPrefix("pf-wm-") {
                    owner.onOpenModifyOrderPopover?(oid, owner.convert(btnRect, from: self))
                } else if action.id.hasPrefix("pf-wc-") {
                    owner.onAskCancelOrder?(oid)
                }
                return
            }
            owner.onSelectWorkspaceItem?(.order(id: oid), [])
            if clickCount == 2 {
                owner.onOpenModifyOrderPopover?(oid, owner.convert(rowRect, from: self))
            }

        default:
            break
        }
    }

    private func handleOrdersClick(rowIndex: Int, point: CGPoint, clickCount: Int, owner: PortfolioTableView) {
        guard owner.ordersFlatEntries.indices.contains(rowIndex) else { return }
        let rowRect = rect(ofRow: rowIndex)

        switch owner.ordersFlatEntries[rowIndex] {
        case .working(let r):
            let showActs = r.isSelected || (owner.hoveredRowKey == "orders:\(rowIndex)")
            if showActs {
                let (modRect, canRect, chartRect) = workingOrderActionRects(in: rowRect, actions: r.actions)
                if chartRect.contains(point) {
                    owner.onOpenSymbolOnTrade?(r.underlyingSymbol, false)
                    return
                }
                if canRect.contains(point), r.actions.count >= 2, r.actions[1].isEnabled {
                    owner.onSelectWorkspaceItem?(.order(id: r.orderId), [])
                    owner.onAskCancelOrder?(r.orderId)
                    return
                }
                if modRect.contains(point), let modAct = r.actions.first, modAct.isEnabled {
                    owner.onSelectWorkspaceItem?(.order(id: r.orderId), [])
                    owner.onOpenModifyOrderPopover?(r.orderId, owner.convert(modRect, from: self))
                    return
                }
            }
            if r.pendingModification != nil,
               let stateTrack = owner.ordersTracks.first(where: { $0.id == "state" }) {
                let stRect = CGRect(x: stateTrack.x, y: rowRect.minY, width: stateTrack.width, height: rowRect.height)
                if stRect.contains(point) {
                    if point.x >= stRect.minX + min(stRect.width - 20, 140) {
                        owner.onDropPendingOrderModification?(r.orderId)
                    } else {
                        owner.onReviewPendingOrderModification?(r.orderId)
                    }
                    return
                }
            }
            owner.onSelectWorkspaceItem?(.order(id: r.orderId), [])
            if clickCount == 2, r.actions.first?.isEnabled == true {
                let (modRect, _, _) = workingOrderActionRects(in: rowRect, actions: r.actions)
                owner.onOpenModifyOrderPopover?(r.orderId, owner.convert(modRect, from: self))
            }

        case .done(let d):
            if let timeTrack = owner.ordersTracks.first(where: { $0.id == "time" }),
               let min = d.replayMinuteET {
                let tRect = CGRect(x: timeTrack.x, y: rowRect.minY, width: timeTrack.width, height: rowRect.height)
                if tRect.contains(point) {
                    owner.onReplayMoment?(0, min)
                    return
                }
            }
            let showActs = d.isSelected || (owner.hoveredRowKey == "orders:\(rowIndex)")
            if showActs {
                if d.isRejected {
                    let clearRect = CGRect(x: rowRect.maxX - 58, y: rowRect.minY + 3, width: 50, height: 22)
                    if clearRect.contains(point) {
                        owner.onClearRejectedOrder?(d.entityId)
                        return
                    }
                } else if let min = d.replayMinuteET {
                    let repRect = CGRect(x: rowRect.maxX - 142, y: rowRect.minY + 3, width: 134, height: 22)
                    if repRect.contains(point) {
                        owner.onReplayMoment?(0, min)
                        return
                    }
                }
            }
            let sel: WorkspaceSelection = (d.kind == .fill) ? .fill(id: d.entityId) : (d.kind == .cancelled ? .cancelledOrder(id: d.entityId) : .order(id: d.entityId))
            owner.onSelectWorkspaceItem?(sel, [])
            if clickCount == 2 {
                owner.onOpenSymbolOnTrade?(d.underlyingSymbol, false)
            }

        default:
            break
        }
    }

    private func handleFilledClick(rowIndex: Int, point: CGPoint, clickCount: Int, owner: PortfolioTableView) {
        guard owner.filledFlatEntries.indices.contains(rowIndex),
              case .fill(let r) = owner.filledFlatEntries[rowIndex] else { return }
        let rowRect = rect(ofRow: rowIndex)

        if let timeTrack = owner.filledTracks.first, timeTrack.x <= point.x, point.x <= timeTrack.x + timeTrack.width {
            owner.onReplayMoment?(r.replayDayOffset, r.replayMinuteET)
            return
        }
        let showActs = r.isSelected || (owner.hoveredRowKey == "filled:\(rowIndex)")
        if showActs {
            let repRect = CGRect(x: rowRect.maxX - 142, y: rowRect.minY + 3, width: 134, height: 22)
            if repRect.contains(point) {
                owner.onReplayMoment?(r.replayDayOffset, r.replayMinuteET)
                return
            }
        }
        owner.onSelectWorkspaceItem?(.fill(id: r.executionId), [])
        if clickCount == 2 {
            owner.onOpenSymbolOnTrade?(r.underlyingSymbol, false)
        }
    }

    private func handleCancelledClick(rowIndex: Int, point: CGPoint, clickCount: Int, owner: PortfolioTableView) {
        let rows = owner.portfolioViewModel.cancelledTab.rows
        guard rows.indices.contains(rowIndex) else { return }
        let r = rows[rowIndex]
        let rowRect = rect(ofRow: rowIndex)

        if let timeTrack = owner.cancelledTracks.first,
           let min = r.replayMinuteET,
           timeTrack.x <= point.x, point.x <= timeTrack.x + timeTrack.width {
            owner.onReplayMoment?(0, min)
            return
        }
        let showActs = r.isSelected || (owner.hoveredRowKey == "cancelled:\(rowIndex)")
        if showActs, let min = r.replayMinuteET {
            let repRect = CGRect(x: rowRect.maxX - 142, y: rowRect.minY + 3, width: 134, height: 22)
            if repRect.contains(point) {
                owner.onReplayMoment?(0, min)
                return
            }
        }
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
            drawPositionsRow(index: row, in: rowRect, owner: owner)
        case .orders:
            drawOrdersRow(index: row, in: rowRect, owner: owner)
        case .filled:
            drawFilledRow(index: row, in: rowRect, owner: owner)
        case .cancelled:
            drawCancelledRow(index: row, in: rowRect, owner: owner)
        }
    }

    private func drawPositionsRow(index: Int, in rowRect: CGRect, owner: PortfolioTableView) {
        let posTab = owner.portfolioViewModel.positionsTab
        let theme = owner.theme
        if posTab.rows.isEmpty {
            if index == 0 {
                KeelTypography.drawSingleLine(
                    posTab.emptyText,
                    in: CGRect(x: 16, y: rowRect.minY + 4, width: max(120, bounds.width - 32), height: 22),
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
                in: CGRect(x: 14, y: rowRect.minY + 6, width: max(120, bounds.width - 28), height: 18),
                font: KeelTypography.font(.subheadline, tabularDigits: false),
                color: theme.muted,
                alignment: .left
            )
            return
        }

        let isHovered = (owner.hoveredRowKey == "positions:\(index)")
        let isFocusedSel = (r.isSelected || r.isMultiSelected) && !theme.isWindowInactive
        let pillRect = rowRect.insetBy(dx: 4, dy: 0.5)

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

        let bodyNumFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let subNumFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
        let cellFont = (r.kind == .groupSubtotal) ? subNumFont : bodyNumFont

        // Data cells (columns 1..N)
        for (fOrd, origIdx) in owner.positionsFittedColumnIndices.enumerated() where origIdx > 0 && fOrd < owner.positionsTracks.count {
            let cellIdx = origIdx - 1
            guard r.cells.indices.contains(cellIdx) else { continue }
            let cell = r.cells[cellIdx]
            let tr = owner.positionsTracks[fOrd]
            let cellRect = CGRect(x: tr.x, y: rowRect.minY, width: tr.width, height: rowRect.height)

            if cell.isActivelyEditing {
                continue
            }

            // `Last` tick flash pill (`FEATURE-SPEC.md` §2)
            if cell.flashDirection != 0 && !theme.reduceMotion && !isFocusedSel {
                let flashFill = cell.flashDirection > 0 ? theme.riseSoft : theme.fallSoft
                KeelDrawing.fillRoundedRect(cellRect.insetBy(dx: 2, dy: 3), radius: 4, color: flashFill)
            }

            if cell.isCellSelected {
                KeelDrawing.strokeRoundedRect(cellRect.insetBy(dx: 1, dy: 2), radius: 5, lineWidth: 1.5, color: theme.tint)
            }

            if cell.hasPendingChange, let from = cell.pendingFromText, let to = cell.pendingToText {
                let pendText = "\u{270E} \(from) \u{2192} \(to) \u{00D7}"
                KeelTypography.drawSingleLine(
                    pendText,
                    in: cellRect.insetBy(dx: 4, dy: 0),
                    font: KeelTypography.systemFont(ofSize: 12, weight: .medium, tabularDigits: true),
                    color: isFocusedSel ? theme.onTint : theme.accent,
                    alignment: .right
                )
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
                case .neutral: baseFg = (r.kind == .groupSubtotal) ? theme.muted : theme.text
                }
            }
            let alpha: CGFloat = (cell.isFrozen ? 0.50 : 1.0) * (tr.isDragSource ? 0.35 : 1.0)
            let isUnrealized = cell.columnKey == PortfolioColumnId.unrealized.rawValue
            let cellText = isUnrealized && owner.positionsDropPercent
                ? cell.text.components(separatedBy: "  ")[0]
                : cell.text
            let display = cell.extraLegCountBadge.map { "\(cellText) \($0)" } ?? cellText
            let resolvedCellFont = isUnrealized
                ? KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
                : cellFont
            KeelTypography.drawSingleLine(
                display,
                in: cellRect.insetBy(dx: 3, dy: 0),
                font: resolvedCellFont,
                color: baseFg.withAlphaComponent(alpha),
                alignment: .right
            )
        }

        // Pinned leading `Symbol` column + Working Order Chip (`Sell stop 172.00`)
        if let symTrack = owner.positionsTracks.first {
            let sx = enclosingScrollView?.contentView.bounds.origin.x ?? 0
            let symX = symTrack.x + sx
            if sx > 0 {
                let maskFill = (r.isSelected || r.isMultiSelected)
                    ? (theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused)
                    : theme.background
                KeelDrawing.fillRoundedRect(
                    CGRect(x: sx + 4, y: rowRect.minY + 0.5, width: symTrack.width, height: rowRect.height - 1),
                    radius: 7,
                    color: maskFill
                )
            }

            let symFont: NSFont
            let symColor: NSColor
            if r.kind == .groupSubtotal {
                symFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
                symColor = theme.muted
            } else {
                let weight: NSFont.Weight = r.isChildOfMultiRowGroup ? .semibold : .bold
                symFont = KeelTypography.systemFont(ofSize: 13, weight: weight, tabularDigits: false)
                symColor = isFocusedSel ? theme.onTint : theme.text
            }

            let measuredSymW = KeelTypography.measureSingleLine(r.symbolTitle, font: symFont).width
            var cursorX = symX + 5
            let maxSymX = symX + symTrack.width - 4
            let availForSym: CGFloat
            if r.workingOrderChipText != nil {
                availForSym = min(measuredSymW + 2, max(40, symTrack.width * 0.45))
            } else {
                availForSym = max(20, maxSymX - cursorX)
            }
            KeelTypography.drawSingleLine(
                r.symbolTitle,
                in: CGRect(x: cursorX, y: rowRect.minY, width: availForSym, height: rowRect.height),
                font: symFont,
                color: symColor,
                alignment: .left
            )
            cursorX += min(measuredSymW, availForSym) + 6

            if r.isDelayed && cursorX + 44 <= maxSymX {
                let dlTag = KeelTagModel(text: owner.localizer.string("phrase.delayed"), tone: .warning, isCompact: true)
                let ts = KeelTagView.measuredSize(for: dlTag)
                KeelTagView.draw(
                    model: dlTag,
                    in: CGRect(x: cursorX, y: rowRect.midY - ts.height * 0.5, width: ts.width, height: ts.height),
                    theme: theme,
                    isOnFocusedSelectedRow: isFocusedSel
                )
                cursorX += ts.width + 4
            }

            if let chipText = r.workingOrderChipText, cursorX + 36 <= maxSymX {
                let fullChip = r.workingOrderMoreBadge.map { "\(chipText) \($0)" } ?? chipText
                let chipTone: KeelTagTone = (r.kind == .draft) ? .info : .orderChip
                let tagModel = KeelTagModel(text: fullChip, tone: chipTone, isCompact: false)
                let ts = KeelTagView.measuredSize(for: tagModel)
                let clampedW = min(ts.width, maxSymX - cursorX)
                KeelTagView.draw(
                    model: tagModel,
                    in: CGRect(x: cursorX, y: rowRect.midY - 10, width: clampedW, height: 20),
                    theme: theme,
                    isOnFocusedSelectedRow: isFocusedSel
                )
            }
        }

        // Trailing Hover / Selected Row Action Buttons (`Add…` / `Reduce…` / `Close…` / `Options`)
        let showActions = !r.hoverActions.isEmpty && ((r.isSelected && !owner.isDockedTight) || isHovered)
        if showActions {
            let pairs = (r.kind == .position)
                ? positionActionButtonRects(for: r, in: rowRect, owner: owner)
                : genericRowActionRects(actions: r.hoverActions, in: rowRect)
            for (btnRect, action) in pairs {
                drawInlineActionButton(
                    title: resolvedPositionButtonTitle(for: r, action: action, owner: owner),
                    in: btnRect,
                    isEnabled: action.isEnabled,
                    isDestructive: action.isDestructive,
                    isOnSelectedRow: isFocusedSel,
                    theme: theme,
                    fontSize: r.kind == .position && owner.isDockedCompact ? 11 : 12
                )
            }
        }
    }

    private func resolvedPositionButtonTitle(
        for row: PortfolioPositionsTableRowViewModel,
        action: PortfolioActionButtonViewModel,
        owner: PortfolioTableView
    ) -> String {
        // `Q-Peek.src.html` line 1291 (`actSel`): stock/ETF rows show `Add…` and `Reduce…`; option rows show `Add` and `Reduce`.
        let isOptionRow = row.symbolTitle.hasSuffix(" Put")
            || row.symbolTitle.hasSuffix(" Call")
            || row.contextMenuItems.contains(where: { $0.id.hasPrefix("exercise-") })
        if !isOptionRow && row.kind == .position {
            if action.id.hasPrefix("pf-add-") {
                return owner.localizer.string("portfolio.action.addEllipsis")
            }
            if action.id.hasPrefix("pf-red-") {
                return owner.localizer.string("portfolio.action.reduceEllipsis")
            }
        }
        return action.title
    }

    private func positionOrderChipRect(
        for row: PortfolioPositionsTableRowViewModel,
        in rowRect: CGRect,
        owner: PortfolioTableView
    ) -> CGRect? {
        guard let chipText = row.workingOrderChipText,
              let symTrack = owner.positionsTracks.first else { return nil }
        let sx = enclosingScrollView?.contentView.bounds.origin.x ?? 0
        let symX = symTrack.x + sx
        let symFont = KeelTypography.systemFont(ofSize: 13, weight: row.isChildOfMultiRowGroup ? .semibold : .bold, tabularDigits: false)
        let symW = min(KeelTypography.measureSingleLine(row.symbolTitle, font: symFont).width, symTrack.width * 0.45)
        let chipX = symX + 5 + symW + 6
        let maxSymX = symX + symTrack.width - 4
        guard chipX + 32 <= maxSymX else { return nil }
        let fullChip = row.workingOrderMoreBadge.map { "\(chipText) \($0)" } ?? chipText
        let ts = KeelTagView.measuredSize(for: KeelTagModel(text: fullChip, tone: .orderChip))
        return CGRect(x: chipX, y: rowRect.midY - 10, width: min(ts.width, maxSymX - chipX), height: 20)
    }

    private func positionActionButtonRects(
        for row: PortfolioPositionsTableRowViewModel,
        in rowRect: CGRect,
        owner: PortfolioTableView
    ) -> [(CGRect, PortfolioActionButtonViewModel)] {
        let visMaxX = (enclosingScrollView.map { $0.contentView.bounds.maxX } ?? rowRect.maxX) - 8
        // `.pk-dock .pf-acts`: 2 pt between the buttons and 4 pt inside, so that four of them stay within their 198 pt.
        let isDocked = owner.isDockedCompact
        let font = KeelTypography.systemFont(ofSize: isDocked ? 11 : 12, weight: .medium, tabularDigits: false)
        var cursorX = visMaxX
        var out: [(CGRect, PortfolioActionButtonViewModel)] = []
        for action in row.hoverActions.reversed() {
            let label = resolvedPositionButtonTitle(for: row, action: action, owner: owner)
            let w = ceil(KeelTypography.measureSingleLine(label, font: font).width + (isDocked ? 8 : 12))
            cursorX -= w
            out.append((CGRect(x: cursorX, y: rowRect.midY - 10.5, width: w, height: 21), action))
            cursorX -= isDocked ? 2 : 3
        }
        return out.reversed()
    }

    private func genericRowActionRects(
        actions: [PortfolioActionButtonViewModel],
        in rowRect: CGRect
    ) -> [(CGRect, PortfolioActionButtonViewModel)] {
        let font = KeelTypography.systemFont(ofSize: 12, weight: .medium, tabularDigits: false)
        var cursorX = rowRect.maxX - 8
        var out: [(CGRect, PortfolioActionButtonViewModel)] = []
        for action in actions.reversed() {
            let w = ceil(KeelTypography.measureSingleLine(action.title, font: font).width + 12)
            cursorX -= w
            out.append((CGRect(x: cursorX, y: rowRect.midY - 10.5, width: w, height: 21), action))
            cursorX -= 3
        }
        return out.reversed()
    }

    private func workingOrderActionRects(
        in rowRect: CGRect,
        actions: [PortfolioActionButtonViewModel]
    ) -> (mod: CGRect, cancel: CGRect, chart: CGRect) {
        let font = KeelTypography.systemFont(ofSize: 12, weight: .medium, tabularDigits: false)
        let chartRect = CGRect(x: rowRect.maxX - 30, y: rowRect.midY - 10.5, width: 22, height: 21)
        let canTitle = actions.count >= 2 ? actions[1].title : (owner?.localizer.string("portfolio.action.cancel") ?? "")
        let modTitle = actions.first?.title ?? (owner?.localizer.string("portfolio.action.modify") ?? "")
        let canW = ceil(KeelTypography.measureSingleLine(canTitle, font: font).width + 12)
        let modW = ceil(KeelTypography.measureSingleLine(modTitle, font: font).width + 12)
        let canRect = CGRect(x: chartRect.minX - 3 - canW, y: rowRect.midY - 10.5, width: canW, height: 21)
        let modRect = CGRect(x: canRect.minX - 3 - modW, y: rowRect.midY - 10.5, width: modW, height: 21)
        return (modRect, canRect, chartRect)
    }

    private func drawOrdersRow(index: Int, in rowRect: CGRect, owner: PortfolioTableView) {
        guard owner.ordersFlatEntries.indices.contains(index) else { return }
        let theme = owner.theme
        let tracks = Dictionary(uniqueKeysWithValues: owner.ordersTracks.map { ($0.id, $0) })
        let isHovered = (owner.hoveredRowKey == "orders:\(index)")

        let boldFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: true)
        let bodyFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let calloutFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)

        switch owner.ordersFlatEntries[index] {
        case .emptyWorking(let emptyText):
            KeelTypography.drawSingleLine(
                emptyText,
                in: CGRect(x: 16, y: rowRect.minY + 3, width: max(120, bounds.width - 32), height: 22),
                font: KeelTypography.font(.body, tabularDigits: false),
                color: theme.muted,
                alignment: .left
            )

        case .doneCaption(let cap):
            KeelTypography.drawSingleLine(
                cap,
                in: CGRect(x: 16, y: rowRect.minY + 6, width: max(120, bounds.width - 32), height: 18),
                font: KeelTypography.font(.subheadline, tabularDigits: false),
                color: theme.muted,
                alignment: .left
            )

        case .working(let r):
            let isFocusedSel = r.isSelected && !theme.isWindowInactive
            let pill = rowRect.insetBy(dx: 4, dy: 0.5)
            if r.isSelected {
                KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused)
            } else if isHovered {
                KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.hoverOverlay)
            }

            let fg = isFocusedSel ? theme.onTint : theme.text
            let mutedFg = isFocusedSel ? theme.onTint.withAlphaComponent(0.88) : theme.muted

            if let t = tracks["ord"] {
                let cRect = CGRect(x: t.x + 5, y: rowRect.minY, width: t.width - 8, height: rowRect.height)
                if r.isPlacedInAnotherApp {
                    let tag = KeelTagModel(text: owner.localizer.string("portfolio.outsideKeelTag"), tone: .neutral, isCompact: true)
                    let ts = KeelTagView.measuredSize(for: tag)
                    let titleW = max(24, cRect.width - ts.width - 6)
                    KeelTypography.drawSingleLine(r.titleText, in: CGRect(x: cRect.minX, y: cRect.minY, width: titleW, height: cRect.height), font: boldFont, color: fg, alignment: .left)
                    KeelTagView.draw(model: tag, in: CGRect(x: cRect.maxX - ts.width, y: rowRect.midY - ts.height * 0.5, width: ts.width, height: ts.height), theme: theme, isOnFocusedSelectedRow: isFocusedSel)
                } else {
                    KeelTypography.drawSingleLine(r.titleText, in: cRect, font: boldFont, color: fg, alignment: .left)
                }
            }
            if let t = tracks["sym"] {
                KeelTypography.drawSingleLine(r.instrumentDisplayLabel, in: CGRect(x: t.x + 5, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: bodyFont, color: fg, alignment: .left)
            }
            if let t = tracks["qty"] {
                let qRect = CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: r.isPartiallyFilled ? (rowRect.height - 5) : rowRect.height)
                KeelTypography.drawSingleLine(r.quantityText, in: qRect, font: bodyFont, color: fg, alignment: .right)
                if r.isPartiallyFilled {
                    let barRect = CGRect(x: t.x + t.width - 64, y: rowRect.maxY - 6, width: 60, height: 3)
                    KeelDrawing.fillRoundedRect(barRect, radius: 1.5, color: theme.sunk)
                    let fillW = barRect.width * CGFloat(min(100, max(0, r.fillProgressPercent)) / 100.0)
                    KeelDrawing.fillRoundedRect(CGRect(x: barRect.minX, y: barRect.minY, width: fillW, height: 3), radius: 1.5, color: isFocusedSel ? theme.onTint : theme.accent)
                }
            }
            if let t = tracks["px"] {
                KeelTypography.drawSingleLine(r.priceCellText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: bodyFont, color: fg, alignment: .right)
            }
            if let t = tracks["dist"] {
                KeelTypography.drawSingleLine(r.distanceText, in: CGRect(x: t.x + 5, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: calloutFont, color: mutedFg, alignment: .left)
            }
            if let t = tracks["tif"] {
                KeelTypography.drawSingleLine(r.tifText, in: CGRect(x: t.x + 5, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: bodyFont, color: fg, alignment: .left)
            }
            if let t = tracks["hrs"], let hrs = r.hoursBadgeText, !hrs.isEmpty {
                let tag = KeelTagModel(text: hrs, tone: .info, isCompact: true)
                let ts = KeelTagView.measuredSize(for: tag)
                KeelTagView.draw(
                    model: tag,
                    in: CGRect(x: t.x + 5, y: rowRect.midY - ts.height * 0.5, width: min(ts.width, t.width - 6), height: ts.height),
                    theme: theme,
                    isOnFocusedSelectedRow: isFocusedSel
                )
            }
            if let t = tracks["state"] {
                // Nothing stands beside the state of a working order but the buttons of the row under the pointer or selected.
                let stateEnd = r.isSelected || isHovered
                    ? workingOrderActionRects(in: rowRect, actions: r.actions).mod.minX - 4
                    : rowRect.maxX - 8
                let sRect = CGRect(x: t.x + 5, y: rowRect.minY, width: max(t.width - 8, stateEnd - t.x - 5), height: rowRect.height)
                if let pend = r.pendingModification {
                    let pendColor = isFocusedSel ? theme.onTint : theme.accent
                    KeelTypography.drawSingleLine("\(pend.summaryChipText)  \u{00D7}", in: sRect, font: boldFont, color: pendColor, alignment: .left)
                } else {
                    let stColor = isFocusedSel ? theme.onTint : (r.isStatusWarning ? theme.warning : theme.text)
                    KeelTypography.drawSingleLine(r.statusDetailText, in: sRect, font: boldFont, color: stColor, alignment: .left)
                }
            }

            if r.isSelected || isHovered {
                let (modRect, canRect, chartRect) = workingOrderActionRects(in: rowRect, actions: r.actions)
                if let modAct = r.actions.first {
                    drawInlineActionButton(
                        title: modAct.title,
                        in: modRect,
                        isEnabled: modAct.isEnabled,
                        isDestructive: false,
                        isOnSelectedRow: isFocusedSel,
                        theme: theme
                    )
                }
                if r.actions.count >= 2 {
                    let canAct = r.actions[1]
                    drawInlineActionButton(
                        title: canAct.title,
                        in: canRect,
                        isEnabled: canAct.isEnabled,
                        isDestructive: false,
                        isOnSelectedRow: isFocusedSel,
                        theme: theme
                    )
                }
                drawInlineIconButton(symbolName: "chart.xyaxis.line", in: chartRect, isOnSelectedRow: isFocusedSel, theme: theme)
            }

        case .done(let d):
            let isFocusedSel = d.isSelected && !theme.isWindowInactive
            let pill = rowRect.insetBy(dx: 4, dy: 0.5)
            if d.isSelected {
                KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused)
            } else if isHovered {
                KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.hoverOverlay)
            }
            let fg = isFocusedSel ? theme.onTint : theme.muted
            if let t = tracks["ord"] {
                KeelTypography.drawSingleLine(d.titleText, in: CGRect(x: t.x + 5, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: boldFont, color: fg, alignment: .left)
            }
            if let t = tracks["sym"] {
                KeelTypography.drawSingleLine(d.instrumentLabel, in: CGRect(x: t.x + 5, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: bodyFont, color: fg, alignment: .left)
            }
            if let t = tracks["qty"] {
                KeelTypography.drawSingleLine(d.quantityText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: bodyFont, color: fg, alignment: .right)
            }
            if let t = tracks["px"] {
                KeelTypography.drawSingleLine(d.priceText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: bodyFont, color: fg, alignment: .right)
            }
            if let t = tracks["state"] {
                let stColor = isFocusedSel ? theme.onTint : (d.isRejected ? theme.danger : theme.muted)
                KeelTypography.drawSingleLine(d.stateDetail, in: CGRect(x: t.x + 5, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: bodyFont, color: stColor, alignment: .left)
            }
            if let t = tracks["time"], let tm = d.timeLabel {
                KeelTypography.drawSingleLine(tm, in: CGRect(x: t.x + 5, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: bodyFont, color: isFocusedSel ? theme.onTint : theme.accent, alignment: .left)
            }
            if d.isSelected || isHovered {
                if d.isRejected {
                    let cRect = CGRect(x: rowRect.maxX - 58, y: rowRect.midY - 10.5, width: 50, height: 21)
                    drawInlineActionButton(title: owner.localizer.string("portfolio.action.clear"), in: cRect, isEnabled: true, isDestructive: false, isOnSelectedRow: isFocusedSel, theme: theme)
                } else if d.replayMinuteET != nil {
                    let rRect = CGRect(x: rowRect.maxX - 142, y: rowRect.midY - 10.5, width: 134, height: 21)
                    drawInlineActionButton(title: owner.localizer.string("portfolio.action.replayThisMoment"), in: rRect, isEnabled: true, isDestructive: false, isOnSelectedRow: isFocusedSel, theme: theme)
                }
            }
        }
    }

    private func drawFilledRow(index: Int, in rowRect: CGRect, owner: PortfolioTableView) {
        let theme = owner.theme
        if owner.filledFlatEntries.isEmpty {
            if index == 0 {
                KeelTypography.drawSingleLine(
                    owner.localizer.string("portfolio.emptyFillsRange"),
                    in: CGRect(x: 16, y: rowRect.minY + 3, width: max(120, bounds.width - 32), height: 22),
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
            let banner = CGRect(x: 6, y: rowRect.minY + 4, width: max(80, bounds.width - 12), height: 30)
            KeelDrawing.fillRoundedRect(banner, radius: 7, color: theme.sunk)

            let dayBoldFont = KeelTypography.systemFont(ofSize: 12, weight: .bold, tabularDigits: false)
            let daySubFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
            var cx = banner.minX + 10

            let dayW = KeelTypography.measureSingleLine(sec.dayLabel, font: dayBoldFont).width
            KeelTypography.drawSingleLine(sec.dayLabel, in: CGRect(x: cx, y: banner.minY, width: dayW + 4, height: banner.height), font: dayBoldFont, color: theme.text, alignment: .left)
            cx += dayW + 14

            let cntW = KeelTypography.measureSingleLine(sec.fillCountLabel, font: daySubFont).width
            KeelTypography.drawSingleLine(sec.fillCountLabel, in: CGRect(x: cx, y: banner.minY, width: cntW + 4, height: banner.height), font: daySubFont, color: theme.muted, alignment: .left)
            cx += cntW + 14

            let comW = KeelTypography.measureSingleLine(sec.commissionSubtotalText, font: daySubFont).width
            KeelTypography.drawSingleLine(sec.commissionSubtotalText, in: CGRect(x: cx, y: banner.minY, width: comW + 4, height: banner.height), font: daySubFont, color: theme.muted, alignment: .left)
            cx += comW + 14

            let rlColor: NSColor = (sec.realizedTone == .negative) ? theme.fall : theme.rise
            let rlW = KeelTypography.measureSingleLine(sec.realizedSubtotalText, font: daySubFont).width
            KeelTypography.drawSingleLine(sec.realizedSubtotalText, in: CGRect(x: cx, y: banner.minY, width: rlW + 4, height: banner.height), font: daySubFont, color: rlColor, alignment: .left)

            let pillModel = KeelTagModel(text: sec.provenancePillText, tone: .neutral, isCompact: false)
            let ps = KeelTagView.measuredSize(for: pillModel)
            KeelTagView.draw(
                model: pillModel,
                in: CGRect(x: banner.maxX - 8 - ps.width, y: banner.midY - ps.height * 0.5, width: ps.width, height: ps.height),
                theme: theme
            )

        case .fill(let r):
            let tracks = Dictionary(uniqueKeysWithValues: owner.filledTracks.map { ($0.id, $0) })
            let isHovered = (owner.hoveredRowKey == "filled:\(index)")
            let isFocusedSel = r.isSelected && !theme.isWindowInactive
            let pill = rowRect.insetBy(dx: 4, dy: 0.5)
            if r.isSelected {
                KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused)
            } else if isHovered {
                KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.hoverOverlay)
            }

            let boldFont = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: false)
            let bodyFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
            let calloutFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
            let fg = isFocusedSel ? theme.onTint : theme.text

            if let t = tracks["time"] {
                KeelTypography.drawSingleLine(
                    r.timeLabel,
                    in: CGRect(x: t.x + 5, y: rowRect.minY, width: t.width - 8, height: rowRect.height),
                    font: bodyFont,
                    color: isFocusedSel ? theme.onTint : theme.accent,
                    alignment: .left
                )
            }
            if let t = tracks["sym"] {
                KeelTypography.drawSingleLine(
                    r.instrumentLabel,
                    in: CGRect(x: t.x + 5, y: rowRect.minY, width: t.width - 8, height: rowRect.height),
                    font: boldFont,
                    color: fg,
                    alignment: .left
                )
            }
            if let t = tracks["side"] {
                let sideColor = isFocusedSel ? theme.onTint : (r.sideTone == .positive ? theme.rise : theme.fall)
                KeelTypography.drawSingleLine(
                    r.sideWord,
                    in: CGRect(x: t.x + 5, y: rowRect.minY, width: t.width - 6, height: rowRect.height),
                    font: bodyFont,
                    color: sideColor,
                    alignment: .left
                )
            }
            if let t = tracks["qty"] {
                KeelTypography.drawSingleLine(r.quantityText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: bodyFont, color: fg, alignment: .right)
            }
            if let t = tracks["px"] {
                KeelTypography.drawSingleLine(r.priceText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: bodyFont, color: fg, alignment: .right)
            }
            if let t = tracks["venue"] {
                var vx = t.x + 5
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
                    color: isFocusedSel ? theme.onTint.withAlphaComponent(0.88) : theme.muted,
                    alignment: .left
                )
            }
            if let t = tracks["comm"] {
                let cFont = r.isWaitingForCommission ? calloutFont : bodyFont
                let cColor = isFocusedSel ? theme.onTint : (r.isWaitingForCommission ? theme.muted : theme.text)
                KeelTypography.drawSingleLine(r.commissionText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: cFont, color: cColor, alignment: .right)
            }
            if let t = tracks["real"], !r.realizedPnLText.isEmpty {
                let rlColor = isFocusedSel ? theme.onTint : (r.realizedTone == .negative ? theme.fall : theme.rise)
                KeelTypography.drawSingleLine(r.realizedPnLText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: bodyFont, color: rlColor, alignment: .right)
            }

            if r.isSelected || isHovered {
                let repRect = CGRect(x: rowRect.maxX - 142, y: rowRect.midY - 10.5, width: 134, height: 21)
                drawInlineActionButton(
                    title: owner.localizer.string("portfolio.action.replayThisMoment"),
                    in: repRect,
                    isEnabled: true,
                    isDestructive: false,
                    isOnSelectedRow: isFocusedSel,
                    theme: theme
                )
            }
        }
    }

    private func drawCancelledRow(index: Int, in rowRect: CGRect, owner: PortfolioTableView) {
        let canTab = owner.portfolioViewModel.cancelledTab
        let theme = owner.theme
        if canTab.rows.isEmpty {
            if index == 0 {
                KeelTypography.drawSingleLine(
                    owner.localizer.string("portfolio.noCancelledToday"),
                    in: CGRect(x: 16, y: rowRect.minY + 3, width: max(120, bounds.width - 32), height: 22),
                    font: KeelTypography.font(.callout, tabularDigits: false),
                    color: theme.muted,
                    alignment: .left
                )
            }
            return
        }
        guard canTab.rows.indices.contains(index) else { return }
        let r = canTab.rows[index]
        let tracks = Dictionary(uniqueKeysWithValues: owner.cancelledTracks.map { ($0.id, $0) })
        let isHovered = (owner.hoveredRowKey == "cancelled:\(index)")
        let isFocusedSel = r.isSelected && !theme.isWindowInactive

        let pill = rowRect.insetBy(dx: 4, dy: 0.5)
        if r.isSelected {
            KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused)
        } else if isHovered {
            KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.hoverOverlay)
        }

        let boldFont = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: false)
        let bodyFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let fg = isFocusedSel ? theme.onTint : theme.text

        if let t = tracks["time"] {
            KeelTypography.drawSingleLine(
                r.timeLabel,
                in: CGRect(x: t.x + 5, y: rowRect.minY, width: t.width - 8, height: rowRect.height),
                font: bodyFont,
                color: isFocusedSel ? theme.onTint : theme.accent,
                alignment: .left
            )
        }
        if let t = tracks["sym"] {
            KeelTypography.drawSingleLine(r.instrumentLabel, in: CGRect(x: t.x + 5, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: boldFont, color: fg, alignment: .left)
        }
        if let t = tracks["ord"] {
            KeelTypography.drawSingleLine(r.orderSummaryText, in: CGRect(x: t.x + 5, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: bodyFont, color: fg, alignment: .left)
        }
        if let t = tracks["qty"] {
            KeelTypography.drawSingleLine(r.quantityText, in: CGRect(x: t.x + 4, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: bodyFont, color: fg, alignment: .right)
        }
        if let t = tracks["tif"] {
            KeelTypography.drawSingleLine(r.tifText, in: CGRect(x: t.x + 5, y: rowRect.minY, width: t.width - 8, height: rowRect.height), font: bodyFont, color: fg, alignment: .left)
        }
        if let t = tracks["reason"] {
            KeelTypography.drawSingleLine(
                r.reasonText,
                in: CGRect(x: t.x + 5, y: rowRect.minY, width: t.width - 8, height: rowRect.height),
                font: bodyFont,
                color: isFocusedSel ? theme.onTint.withAlphaComponent(0.88) : theme.muted,
                alignment: .left
            )
        }

        if (r.isSelected || isHovered) && r.replayMinuteET != nil {
            let repRect = CGRect(x: rowRect.maxX - 142, y: rowRect.midY - 10.5, width: 134, height: 21)
            drawInlineActionButton(
                title: owner.localizer.string("portfolio.action.replayThisMoment"),
                in: repRect,
                isEnabled: true,
                isDestructive: false,
                isOnSelectedRow: isFocusedSel,
                theme: theme
            )
        }
    }

    private func drawInlineActionButton(
        title: String,
        in rect: CGRect,
        isEnabled: Bool,
        isDestructive: Bool,
        isOnSelectedRow: Bool,
        theme: KeelTheme,
        fontSize: CGFloat = 12
    ) {
        let fill: NSColor
        let border: NSColor
        let fg: NSColor

        if isOnSelectedRow {
            fill = theme.panel
            border = theme.line
            fg = isEnabled ? theme.text : theme.muted.withAlphaComponent(0.55)
        } else if isDestructive && isEnabled {
            fill = theme.dangerSoft
            border = theme.danger.withAlphaComponent(0.55)
            fg = theme.danger
        } else {
            fill = isEnabled ? theme.controlFill : theme.controlSubtleFill
            border = theme.line
            fg = isEnabled ? theme.text : theme.muted.withAlphaComponent(0.50)
        }

        KeelDrawing.fillRoundedRect(rect, radius: 5, color: fill)
        KeelDrawing.strokeRoundedRect(rect, radius: 5, lineWidth: 0.75, color: border)
        KeelTypography.drawSingleLine(
            title,
            in: rect.insetBy(dx: 4, dy: 0),
            font: KeelTypography.systemFont(ofSize: fontSize, weight: .medium, tabularDigits: false),
            color: fg,
            alignment: .center
        )
    }

    private func drawInlineIconButton(
        symbolName: String,
        in rect: CGRect,
        isOnSelectedRow: Bool,
        theme: KeelTheme
    ) {
        let fill = isOnSelectedRow ? theme.panel : theme.controlFill
        KeelDrawing.fillRoundedRect(rect, radius: 5, color: fill)
        KeelDrawing.strokeRoundedRect(rect, radius: 5, lineWidth: 0.75, color: theme.line)
        KeelDrawing.drawSymbol(
            named: symbolName,
            in: rect.insetBy(dx: 4, dy: 4),
            pointSize: 11.5,
            color: theme.text
        )
    }
}

// MARK: - Inline Cell Pencil-Edit Text Field (`Qty`, `Entry`, `Stop`, `Target`)

@MainActor
private final class EmbeddedCellPencilTextField: NSTextField, NSTextFieldDelegate {
    var onTextChanged: ((String) -> Void)?
    var onCommit: ((_ openOrderWindowAfterCommit: Bool) -> Void)?
    var onCancel: (() -> Void)?
    var onStep: ((_ direction: Int, _ isShift: Bool) -> Void)?

    init() {
        super.init(frame: .zero)
        isBordered = true
        focusRingType = .default
        alignment = .right
        usesSingleLineMode = true
        delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public func controlTextDidChange(_ obj: Notification) {
        onTextChanged?(stringValue)
    }

    /// Return takes the number over; who goes elsewhere leaves the cell as it was.
    public func controlTextDidEndEditing(_ obj: Notification) {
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
