import Foundation
import KeelDomain
import KeelStorage

// MARK: - Portfolio Tabs, Cell Pencil-Edit, `MODK` Modify Specs, & Workspace State

/// The tabs of the `Portfolio` page (`FEATURE-SPEC.md` §2, `portfolio.js` `TABS`).
public enum PortfolioTabId: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case positions
    case orders
    case filled
    case cancelled

    public var id: String { rawValue }

    public func localizedTitle(using localizer: Localizer) -> String {
        switch self {
        case .positions: return localizer.string("portfolio.tab.positions")
        case .orders: return localizer.string("portfolio.tab.orders")
        case .filled: return localizer.string("portfolio.tab.filled")
        case .cancelled: return localizer.string("portfolio.tab.cancelled")
        }
    }
}

/// Inline pencil-editable columns on a `Positions` row (`portfolio.js` `EDIT` + `qty`).
public enum PortfolioEditableCellColumn: String, Sendable, Hashable, Codable, CaseIterable {
    case quantity = "qty"
    case entry = "entry"
    case stop = "stop"
    case target = "target"
}

/// Focused editable cell coordinate in the `Positions` table.
public struct PortfolioSelectedCell: Sendable, Hashable, Codable {
    public let positionId: String
    public let column: PortfolioEditableCellColumn

    public init(positionId: String, column: PortfolioEditableCellColumn) {
        self.positionId = positionId
        self.column = column
    }
}

/// Active inline pencil-edit text buffer (`Return` parks a draft or stages a pending modification; never sends an order).
public struct PortfolioActiveCellEdit: Sendable, Hashable, Codable {
    public let positionId: String
    public let column: PortfolioEditableCellColumn
    public var text: String

    public init(positionId: String, column: PortfolioEditableCellColumn, text: String) {
        self.positionId = positionId
        self.column = column
        self.text = text
    }
}

/// Pending, unsent modification staged on a working order by inline cell pencil-edit or chart-line drag (`core.js` `pending`).
public struct PortfolioPendingOrderModification: Sendable, Hashable, Codable {
    public let orderId: String
    public let patch: BrokerOrderPatch
    public let displayPrice: Double?
    public let summaryChipText: String

    public init(
        orderId: String,
        patch: BrokerOrderPatch,
        displayPrice: Double?,
        summaryChipText: String
    ) {
        self.orderId = orderId
        self.patch = patch
        self.displayPrice = displayPrice
        self.summaryChipText = summaryChipText
    }

    public static func make(
        orderId: String,
        patch: BrokerOrderPatch,
        isOption: Bool = false,
        localizer: Localizer = .english
    ) -> PortfolioPendingOrderModification? {
        guard !patch.isEmpty else { return nil }
        let trailingAmt = (patch.trailing?.mode == .amount) ? patch.trailing?.value : nil
        let changedPrice = patch.limitPrice ?? patch.stopPrice ?? patch.triggerPrice ?? patch.priceCap ?? patch.initialStop
        let shownPrice = changedPrice ?? trailingAmt
        let token: String
        if let changedPrice {
            token = KeelFormat.price(changedPrice, isOption: isOption)
        } else if let trailingAmt {
            token = KeelFormat.priceDistance(trailingAmt)
        } else if let trailing = patch.trailing, trailing.mode == .percent {
            token = "\(KeelFormat.decimal(trailing.value, decimals: 2))%"
        } else if let qty = patch.quantity {
            token = "\u{00D7} \(KeelFormat.integer(qty))"
        } else if patch.removesPriceCap {
            token = localizer.string("ticket.change.none")
        } else {
            token = "changed"
        }
        return PortfolioPendingOrderModification(
            orderId: orderId,
            patch: patch,
            displayPrice: shownPrice,
            summaryChipText: localizer.format("portfolio.pendingModifyChip", token)
        )
    }
}

/// Active column-header drag session (`> 4 pt` threshold; `< 4 pt` is a sort click; `Esc` cancels; `Symbol` pinned first).
public struct PortfolioColumnDragSession: Sendable, Hashable, Codable {
    public static let dragThresholdPoints: Double = 4.0

    public let column: PortfolioColumnId
    public let startX: Double
    public var currentX: Double
    public var hasExceededThreshold: Bool
    public var destinationIndex: Int
    public var dropLineX: Double

    public init(
        column: PortfolioColumnId,
        startX: Double,
        currentX: Double,
        hasExceededThreshold: Bool = false,
        destinationIndex: Int = 1,
        dropLineX: Double = 0.0
    ) {
        self.column = column
        self.startX = startX
        self.currentX = currentX
        self.hasExceededThreshold = hasExceededThreshold
        self.destinationIndex = max(1, destinationIndex)
        self.dropLineX = dropLineX
    }
}

/// Active column-edge resize session (`[defaultWidth ... 640 pt]`; `Esc` reverts to `previousLayout`).
public struct PortfolioColumnResizeSession: Sendable, Hashable, Codable {
    public let column: PortfolioColumnId
    public let startX: Double
    public let initialWidth: Double
    public var currentWidth: Double
    public let previousLayout: PortfolioColumnLayout

    public init(
        column: PortfolioColumnId,
        startX: Double,
        initialWidth: Double,
        currentWidth: Double,
        previousLayout: PortfolioColumnLayout
    ) {
        self.column = column
        self.startX = startX
        self.initialWidth = initialWidth
        self.currentWidth = currentWidth
        self.previousLayout = previousLayout
    }
}

/// Primary price/trail field exposed by the inline `Modify…` popover for each of the 18+10 order types (`portfolio.js` `MODK`, `ORDER-WINDOW-TYPES.md` §12 M2).
public enum PortfolioModifyFieldKey: String, Sendable, Hashable, Codable, CaseIterable {
    case limitPrice
    case stopPrice
    case triggerPrice
    case priceCap
    case trailingAmount
    case trailingPercent

    /// The field of the order window that reads the same value.
    var ticketField: OrderTicketField {
        switch self {
        case .limitPrice: .limitPrice
        case .stopPrice: .stopPrice
        case .triggerPrice: .triggerPrice
        case .priceCap: .priceCap
        case .trailingAmount, .trailingPercent: .trailing
        }
    }

    public func localizedLabel(using localizer: Localizer) -> String {
        switch self {
        case .limitPrice: return localizer.string("portfolio.modifyField.limitPrice")
        case .stopPrice: return localizer.string("portfolio.modifyField.stopPrice")
        case .triggerPrice: return localizer.string("portfolio.modifyField.triggerPrice")
        case .priceCap: return localizer.string("portfolio.modifyField.priceCap")
        case .trailingAmount: return localizer.string("portfolio.modifyField.trailingAmount")
        case .trailingPercent: return localizer.string("portfolio.modifyField.trailingPercent")
        }
    }
}

/// Exact `MODK` descriptor mapping a working `Order` to the single price/trail field editable in the `Modify…` popover (`nil` when market-priced: quantity-only).
public struct PortfolioModifyFieldSpec: Sendable, Hashable, Codable {
    public let field: PortfolioModifyFieldKey?
    public let label: String
    public let currentValue: Double?
    public let isPercentage: Bool

    public init(
        field: PortfolioModifyFieldKey?,
        label: String,
        currentValue: Double?,
        isPercentage: Bool = false
    ) {
        self.field = field
        self.label = label
        self.currentValue = currentValue
        self.isPercentage = isPercentage
    }

    public var isQuantityOnly: Bool {
        field == nil
    }

    /// Evaluates `MODK` across all 18 stock/ETF and 10 option order types (`portfolio.js` line 82).
    public static func spec(for order: Order, localizer: Localizer = .english) -> PortfolioModifyFieldSpec {
        let upper = order.orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch upper {
        case "MKT", "MKT+OPG", "MTL", "MOC", "SNAP MID", "SNAP MKT":
            return PortfolioModifyFieldSpec(field: nil, label: "", currentValue: nil, isPercentage: false)
        case "MIT", "LIT":
            return PortfolioModifyFieldSpec(
                field: .triggerPrice,
                label: PortfolioModifyFieldKey.triggerPrice.localizedLabel(using: localizer),
                currentValue: order.relevantTriggerPrice,
                isPercentage: false
            )
        case "TRAIL", "TRAIL LIMIT", "TRAIL MIT":
            let usesPercent = (order.trailingPercent != nil) && !((order.auxPrice ?? 0.0) > 0.0)
            if usesPercent {
                return PortfolioModifyFieldSpec(
                    field: .trailingPercent,
                    label: PortfolioModifyFieldKey.trailingPercent.localizedLabel(using: localizer),
                    currentValue: order.trailingPercent,
                    isPercentage: true
                )
            }
            return PortfolioModifyFieldSpec(
                field: .trailingAmount,
                label: PortfolioModifyFieldKey.trailingAmount.localizedLabel(using: localizer),
                currentValue: order.auxPrice,
                isPercentage: false
            )
        case "MIDPRICE", "REL":
            return PortfolioModifyFieldSpec(
                field: .priceCap,
                label: PortfolioModifyFieldKey.priceCap.localizedLabel(using: localizer),
                currentValue: order.relevantPriceCap,
                isPercentage: false
            )
        case "STP":
            return PortfolioModifyFieldSpec(
                field: .stopPrice,
                label: PortfolioModifyFieldKey.stopPrice.localizedLabel(using: localizer),
                currentValue: order.relevantStopPrice,
                isPercentage: false
            )
        default:
            return PortfolioModifyFieldSpec(
                field: .limitPrice,
                label: PortfolioModifyFieldKey.limitPrice.localizedLabel(using: localizer),
                currentValue: order.relevantLimitPrice,
                isPercentage: false
            )
        }
    }

    /// Builds a `BrokerOrderPatch` comparing user-entered `parsedPrice` and `parsedQuantity` against `order`.
    public func buildPatch(
        for order: Order,
        parsedPrice: Double?,
        parsedQuantity: Int?
    ) -> BrokerOrderPatch {
        var patch = BrokerOrderPatch()
        if let field, let px = parsedPrice, px.isFinite, px > 0.0 {
            let changed = (currentValue == nil) || (abs(px - (currentValue ?? 0.0)) >= 1e-6)
            if changed {
                switch field {
                case .limitPrice:
                    patch.limitPrice = px
                case .stopPrice:
                    patch.stopPrice = px
                case .triggerPrice:
                    patch.triggerPrice = px
                case .trailingAmount:
                    patch.trailing = .amount(px)
                case .trailingPercent:
                    if px < 100.0 {
                        patch.trailing = .percent(px)
                    }
                case .priceCap:
                    patch.priceCap = px
                }
            }
        }
        if let qty = parsedQuantity, qty > 0, Decimal(qty) != order.totalQuantity {
            patch.quantity = qty
        }
        return patch
    }
}

/// Mutable state slice for the `Portfolio` page (`KeelStore.portfolioState`).
public struct PortfolioWorkspaceState: Sendable, Hashable, Codable {
    public var activeTab: PortfolioTabId
    public var assetFilter: PortfolioAssetFilter
    public var orderSymbolFilter: String?
    public var columnLayout: PortfolioColumnLayout
    public var sort: PortfolioSortDescriptor?
    public var isPositionsTableHovered: Bool
    public var heldGroupOrder: [String]?
    public var columnDrag: PortfolioColumnDragSession?
    public var columnResize: PortfolioColumnResizeSession?
    public var isInlineEditColumnsVisible: Bool
    public var selectedCell: PortfolioSelectedCell?
    public var activeCellEdit: PortfolioActiveCellEdit?
    public var pendingModificationsByOrderId: [String: PortfolioPendingOrderModification]
    public var modifyPopoverOrderId: String?
    public var modifyPriceText: String
    public var modifyQuantityText: String
    public var clearedRejectedOrderIds: Set<String>
    public var lastSeenPriceByPositionId: [String: Double]
    public var flashDirectionByPositionId: [String: Int]
    public var flashTickByPositionId: [String: Int]
    public var usesSentenceSubrows: Bool

    public init(
        activeTab: PortfolioTabId = .positions,
        assetFilter: PortfolioAssetFilter = .all,
        orderSymbolFilter: String? = nil,
        columnLayout: PortfolioColumnLayout = .default,
        sort: PortfolioSortDescriptor? = nil,
        isPositionsTableHovered: Bool = false,
        heldGroupOrder: [String]? = nil,
        columnDrag: PortfolioColumnDragSession? = nil,
        columnResize: PortfolioColumnResizeSession? = nil,
        isInlineEditColumnsVisible: Bool = false,
        selectedCell: PortfolioSelectedCell? = nil,
        activeCellEdit: PortfolioActiveCellEdit? = nil,
        pendingModificationsByOrderId: [String: PortfolioPendingOrderModification] = [:],
        modifyPopoverOrderId: String? = nil,
        modifyPriceText: String = "",
        modifyQuantityText: String = "",
        clearedRejectedOrderIds: Set<String> = [],
        lastSeenPriceByPositionId: [String: Double] = [:],
        flashDirectionByPositionId: [String: Int] = [:],
        flashTickByPositionId: [String: Int] = [:],
        usesSentenceSubrows: Bool = false
    ) {
        self.activeTab = activeTab
        self.assetFilter = assetFilter
        self.orderSymbolFilter = orderSymbolFilter
        self.columnLayout = columnLayout
        self.sort = sort
        self.isPositionsTableHovered = isPositionsTableHovered
        self.heldGroupOrder = heldGroupOrder
        self.columnDrag = columnDrag
        self.columnResize = columnResize
        self.isInlineEditColumnsVisible = isInlineEditColumnsVisible
        self.selectedCell = selectedCell
        self.activeCellEdit = activeCellEdit
        self.pendingModificationsByOrderId = pendingModificationsByOrderId
        self.modifyPopoverOrderId = modifyPopoverOrderId
        self.modifyPriceText = modifyPriceText
        self.modifyQuantityText = modifyQuantityText
        self.clearedRejectedOrderIds = clearedRejectedOrderIds
        self.lastSeenPriceByPositionId = lastSeenPriceByPositionId
        self.flashDirectionByPositionId = flashDirectionByPositionId
        self.flashTickByPositionId = flashTickByPositionId
        self.usesSentenceSubrows = usesSentenceSubrows
    }
}

// MARK: - Portfolio Table, Popover, & Gallery Presentation Structs

public struct PortfolioTabButtonViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: PortfolioTabId
    public let title: String
    public let count: Int
    public let countText: String
    public let isSelected: Bool
}

public struct PortfolioFilterSegmentViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let title: String
    public let isSelected: Bool
}

public struct PortfolioActionButtonViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let title: String
    public let isEnabled: Bool
    public let disabledReason: String?
    public let isDestructive: Bool

    public init(
        id: String,
        title: String,
        isEnabled: Bool = true,
        disabledReason: String? = nil,
        isDestructive: Bool = false
    ) {
        self.id = id
        self.title = title
        self.isEnabled = isEnabled
        self.disabledReason = disabledReason
        self.isDestructive = isDestructive
    }
}

/// Column header in the `Positions` table (`Symbol` pinned first, sortable, draggable > 4 pt, edge-resizable up to 640 pt).
public struct PortfolioPositionsHeaderCellViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let columnId: PortfolioColumnId?
    public let editableColumn: PortfolioEditableCellColumn?
    public let label: String
    public let width: Double
    public let hasCustomWidth: Bool
    public let isNumeric: Bool
    public let isPinnedFirst: Bool
    public let isMovable: Bool
    public let hasResizeGrip: Bool
    public let sortDirection: SortDirection?
    public let isDragSource: Bool
    public let tooltip: String

    public init(
        id: String,
        columnId: PortfolioColumnId?,
        editableColumn: PortfolioEditableCellColumn?,
        label: String,
        width: Double,
        hasCustomWidth: Bool = false,
        isNumeric: Bool,
        isPinnedFirst: Bool,
        isMovable: Bool,
        hasResizeGrip: Bool,
        sortDirection: SortDirection?,
        isDragSource: Bool,
        tooltip: String
    ) {
        self.id = id
        self.columnId = columnId
        self.editableColumn = editableColumn
        self.label = label
        self.width = width
        self.hasCustomWidth = hasCustomWidth
        self.isNumeric = isNumeric
        self.isPinnedFirst = isPinnedFirst
        self.isMovable = isMovable
        self.hasResizeGrip = hasResizeGrip
        self.sortDirection = sortDirection
        self.isDragSource = isDragSource
        self.tooltip = tooltip
    }
}

/// Individual cell in a `Positions` row (supporting live `Last` tick flash, What-If scenario values, and inline pencil-editing).
public struct PortfolioPositionCellViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let columnKey: String
    public let text: String
    public let tone: SemanticValueTone
    public let colorRole: SemanticColorRole
    public let isFrozen: Bool
    public let flashDirection: Int
    public let isEditable: Bool
    public let isCellSelected: Bool
    public let isActivelyEditing: Bool
    public let editingText: String?
    public let hasPendingChange: Bool
    public let pendingFromText: String?
    public let pendingToText: String?
    public let extraLegCountBadge: String?
    public let tooltip: String?
}

/// Single rendered row in the `Positions` table (`positionRow`, `groupSubtotalRow`, `orderSentenceSubrow`, `draftRow`, or `totalFooterRow`).
public struct PortfolioPositionsTableRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public enum Kind: String, Sendable, Hashable, Codable {
        case sectionHeader
        case draft
        case position
        case orderSentenceSubrow
        case groupSubtotal
        case loneWorkingOrder
        case totalFooter
    }

    public let id: String
    public let kind: Kind
    public let positionId: String?
    public let orderId: String?
    public let draftKey: String?
    public let underlyingSymbol: String
    public let symbolTitle: String
    public let subtitleName: String
    public let isChildOfMultiRowGroup: Bool
    public let isSelected: Bool
    public let isMultiSelected: Bool
    public let isDelayed: Bool
    public let workingOrderChipText: String?
    public let workingOrderMoreBadge: String?
    public let workingOrderChipTooltip: String?
    /// Ordered contract display forms from full to most compact (`A195` rounds 2 & 3): full, short right, short date, no date.
    public var symbolTitleForms: [String] = []
    /// True when this option shares symbol/strike/right with another row or expires in another year than the nearest expiry (`A195` round 3).
    public var optionMustKeepDate = false
    /// Short expiry text (`"12/11"` or `"1/15/27"`) placed first on line 2 if Form 2 does not fit even with slack (`A195` round 3).
    public var optionLine2DateText: String? = nil
    /// `Exercise sent`, as it is read aloud with the name of the position (A104).
    public var exerciseText: String?
    /// Working-order portion of the chip without any exercise prefix, so the view never splits `workingOrderChipText` (`A195`).
    public var workingOrderPartText: String? = nil
    /// The option stands for something else than 100 shares (A113).
    public var isAdjusted = false
    /// Trading is halted at the exchange (A129).
    public var haltedHelp: String? = nil
    public let primaryWorkingOrderId: String?
    public let cells: [PortfolioPositionCellViewModel]
    public let hoverActions: [PortfolioActionButtonViewModel]
    public let contextMenuItems: [ContextMenuItemSpec]

    /// Both rows are the same but for the figures in their columns.
    public func differsOnlyInCells(from other: Self) -> Bool {
        id == other.id && kind == other.kind && positionId == other.positionId && orderId == other.orderId && draftKey == other.draftKey
            && underlyingSymbol == other.underlyingSymbol && symbolTitle == other.symbolTitle && symbolTitleForms == other.symbolTitleForms
            && optionMustKeepDate == other.optionMustKeepDate && optionLine2DateText == other.optionLine2DateText && subtitleName == other.subtitleName
            && isChildOfMultiRowGroup == other.isChildOfMultiRowGroup && isSelected == other.isSelected
            && isMultiSelected == other.isMultiSelected && isDelayed == other.isDelayed && workingOrderChipText == other.workingOrderChipText
            && workingOrderMoreBadge == other.workingOrderMoreBadge && workingOrderChipTooltip == other.workingOrderChipTooltip
            && exerciseText == other.exerciseText && workingOrderPartText == other.workingOrderPartText && isAdjusted == other.isAdjusted && haltedHelp == other.haltedHelp
            && primaryWorkingOrderId == other.primaryWorkingOrderId
            && cells.count == other.cells.count && hoverActions == other.hoverActions && contextMenuItems == other.contextMenuItems
    }
}

/// Column Chooser popover (`popover id: "portfolio.columns"`).
/// Per `ANSWERS.md`, rows have no Move Up / Move Down menu items because their controls are in view and dragging + `⌥↑`/`⌥↓` order them.
public struct PortfolioColumnChooserRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: PortfolioColumnId
    public let label: String
    public let isPinnedFirst: Bool
    public let canHideAndMove: Bool
    public let tooltip: String?
}

public struct PortfolioColumnChooserGroupViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: PortfolioColumnGroup
    public let title: String
    public let items: [PortfolioColumnChooserAddItemViewModel]
}

public struct PortfolioColumnChooserAddItemViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: PortfolioColumnId
    public let label: String
    public let tooltip: String?
}

public struct PortfolioColumnChooserViewModel: Sendable, Hashable, Codable {
    public static let popoverId = "portfolio.columns"

    public let isOpen: Bool
    public let shownColumns: [PortfolioColumnChooserRowViewModel]
    public let addableGroups: [PortfolioColumnChooserGroupViewModel]
    public let isDefault: Bool
    public let resetButtonTitle: String

    /// The columns that `text` finds by name or help among those that can be added, and what to say when there are none.
    public func found(_ text: String, localizer: Localizer) -> (groups: [PortfolioColumnChooserGroupViewModel], message: String?) {
        let find = text.trimmingCharacters(in: .whitespacesAndNewlines)
        func fits(_ label: String, _ help: String?) -> Bool {
            find.isEmpty || label.localizedCaseInsensitiveContains(find) || help?.localizedCaseInsensitiveContains(find) == true
        }
        let groups = addableGroups.compactMap { group -> PortfolioColumnChooserGroupViewModel? in
            let items = group.items.filter { fits($0.label, $0.tooltip) }
            return items.isEmpty ? nil : PortfolioColumnChooserGroupViewModel(id: group.id, title: group.title, items: items)
        }
        guard groups.isEmpty else { return (groups, nil) }
        if find.isEmpty { return ([], localizer.string("portfolio.chooser.everyColumnShown")) }
        let shown = shownColumns.first { fits($0.label, $0.tooltip) }
        return ([], shown.map { localizer.format("portfolio.columns.already", $0.label) } ?? localizer.string("portfolio.columns.none"))
    }
}

public struct PortfolioPositionsTabViewModel: Sendable, Hashable, Codable {
    public let filters: [PortfolioFilterSegmentViewModel]
    public let headers: [PortfolioPositionsHeaderCellViewModel]
    public let rows: [PortfolioPositionsTableRowViewModel]
    public let totalFooterRow: PortfolioPositionsTableRowViewModel
    public let selectablePositionIds: [String]
    public let isEmpty: Bool
    public let emptyText: String
    public let isSortedByLiveColumn: Bool
    public let isOrderHeldWhilePointing: Bool
    public let topHintText: String?
    public let isColumnsButtonEnabled: Bool
    public let columnsButtonDisabledReason: String?
    /// Order, choice and widths of the columns are those that Keel begins with.
    public let hasDefaultColumns: Bool
    /// True when the user dragged columns narrower than the table so empty space stays at the right (`A245` P4).
    public let leavesRoom: Bool
    public let activeColumnDragLabel: String?
    public let activeColumnDragDropLineX: Double?
}

/// Working order row on the `Orders` tab (`portfolio.js` `orders`, enriched with `T23` `OrderGroup`, `OrderWaitingReason`, & `StopProtectionGapWarning`).
public struct PortfolioWorkingOrderRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let orderId: String
    public let underlyingSymbol: String
    public let instrumentDisplayLabel: String
    public let titleText: String
    public let detailText: String
    public let quantityText: String
    public let isPartiallyFilled: Bool
    public let fillProgressPercent: Double
    public let partialFillTooltip: String?
    public let priceCellText: String
    public let distanceText: String
    public let distanceTooltip: String?
    public let tifText: String
    public let hoursBadgeText: String?
    public let hoursTooltip: String?
    public let statusLabel: String
    public let statusDetailText: String
    public let isStatusWarning: Bool
    public let isPlacedInAnotherApp: Bool
    public let placedInAnotherAppNote: String?
    public let groupId: String?
    public let groupRole: OrderGroupRole?
    public let waitingReason: OrderWaitingReason?
    public let stopGapWarning: StopProtectionGapWarning?
    public let pendingModification: PortfolioPendingOrderModification?
    public let isSelected: Bool
    public var haltedHelp: String? = nil
    public var isDelayed: Bool = false
    public let actions: [PortfolioActionButtonViewModel]
    public let contextMenuItems: [ContextMenuItemSpec]
}

/// Row under `Done today` on the `Orders` tab (today's fills, today's cancelled orders, and rejected orders, newest first).
public struct PortfolioDoneTodayRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public enum EntryKind: String, Sendable, Hashable, Codable {
        case fill
        case cancelled
        case rejected
    }

    public let id: String
    public let entityId: String
    public let kind: EntryKind
    public let underlyingSymbol: String
    public let instrumentLabel: String
    public let titleText: String
    public let quantityText: String
    public let priceText: String
    public let summaryLine: String
    public let stateLabel: String
    public let stateDetail: String
    public let timeLabel: String?
    /// When it happened: `Replay This Moment` goes there. `nil` when IBKR gave no time.
    public let happenedAt: Date?
    public let isRejected: Bool
    public let isSelected: Bool
    public let contextMenuItems: [ContextMenuItemSpec]
}

public struct PortfolioOrdersTabViewModel: Sendable, Hashable, Codable {
    public let workingRows: [PortfolioWorkingOrderRowViewModel]
    public let orderGroups: [OrderGroup]
    public let doneTodayRows: [PortfolioDoneTodayRowViewModel]
    public let symbolFilter: String?
    public let isEmpty: Bool
    public let emptyText: String
    public let cancellableOrderCount: Int
    public let canCancelAll: Bool
    public let cancelAllDisabledReason: String?
    /// Above the orders: which ones they are, when that is not plain.
    public var caption: String?
}

/// Inline `Modify…` popover (`popover id: "portfolio.modify"`), driven by `PortfolioModifyFieldSpec` (`MODK`).
public struct PortfolioModifyPopoverViewModel: Sendable, Hashable, Codable {
    public static let popoverId = "portfolio.modify"

    public let isOpen: Bool
    public let orderId: String?
    public let titleText: String
    public let detailText: String
    public let fieldSpec: PortfolioModifyFieldSpec?
    public let showsPriceField: Bool
    public let priceFieldLabel: String
    public let marketPriceOnlyNote: String?
    public let priceInputText: String
    public let quantityInputText: String
    public let canReviewChange: Bool
    public let disabledReason: String?
    public let proposedPatch: BrokerOrderPatch?
    /// What is wrong with the typed price or quantity, or how it was read.
    public let fieldNote: TicketNotice?
    public let footerLine: String
}

/// Single execution row on the `Filled` tab (`portfolio.js` `filled`).
public struct PortfolioFilledRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let executionId: String
    public let underlyingSymbol: String
    public let instrumentLabel: String
    public let timeLabel: String
    public let timeTooltip: String
    public let isPriorEveningFill: Bool
    public let sideWord: String
    public let sideTone: SemanticValueTone
    public let quantityText: String
    public let priceText: String
    public let sessionAndVenueText: String
    public let commissionText: String
    public let isWaitingForCommission: Bool
    public let specialMarkText: String?
    public let specialMarkTooltip: String?
    public let realizedPnLText: String
    public let realizedTone: SemanticValueTone
    /// The moment of the fill, on whichever day it was.
    public let happenedAt: Date
    public let isSelected: Bool
    public let contextMenuItems: [ContextMenuItemSpec]
}

/// Trade-date group header + rows on the `Filled` tab (`Today (from IBKR)`).
public struct PortfolioFilledDaySectionViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let tradeDate: TradeDate
    public let dayLabel: String
    public let fillCountLabel: String
    public let commissionSubtotalText: String
    public let realizedSubtotalText: String
    public let realizedTone: SemanticValueTone
    public let provenancePillText: String
    public let provenanceTooltip: String
    public let rows: [PortfolioFilledRowViewModel]
}

public struct PortfolioFilledTabViewModel: Sendable, Hashable, Codable {
    public let daySections: [PortfolioFilledDaySectionViewModel]
    public let isEmpty: Bool
    public let emptyText: String
}

/// Single cancelled/expired order row on the `Cancelled` tab (`ANSWERS.md` & `T23`: today-only from IBKR, no day groups, no day filter).
public struct PortfolioCancelledRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let orderId: String
    public let underlyingSymbol: String
    public let instrumentLabel: String
    public let timeLabel: String
    public let orderSummaryText: String
    public let quantityText: String
    public let tifText: String
    public let reasonText: String
    /// When it happened: `Replay This Moment` goes there.
    public let happenedAt: Date?
    public let isSelected: Bool
    public let contextMenuItems: [ContextMenuItemSpec]
}

public struct PortfolioCancelledTabViewModel: Sendable, Hashable, Codable {
    public let rows: [PortfolioCancelledRowViewModel]
    public let isEmpty: Bool
    public var hasDayGroups: Bool { false }
    public var hasDayFilter: Bool { false }
    /// Verbatim sentence required by `ANSWERS.md` & `T23`: `"Cancelled orders come from IBKR and cover today only."`.
    public let provenanceSentence: String
    public let emptyText: String
}

/// Sub-line inside a 4-tab `Portfolio` Gallery tile (`Q-Peek.src.html` `PK.tile`).
public struct PortfolioGalleryTileLineViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let timePrefix: String?
    public let text: String
    public let rightValueText: String?
    public let tone: SemanticValueTone
    public let hasOrderMarker: Bool
    public let isStopMarker: Bool
    public let tooltip: String?
    /// Of a fill: where it lies in the trade date, from 0 at its start to 1.
    public var dayPlace: Double?
    /// This fill of the tile is what the preview shows.
    public var isSelected = false
}

/// What the strip of a position's tile measures: today's range, the average cost, the last price and the levels of the working orders.
public struct PortfolioGalleryLevelStrip: Sendable, Hashable, Codable {
    public struct OrderLevel: Sendable, Hashable, Codable {
        public let price: Double
        public let isStop: Bool
    }

    /// `nil` where IB has given no high and low of today: then no range is drawn.
    public let dayRange: ClosedRange<Double>?
    public let average: Double
    public let last: Double?
    public let orders: [OrderLevel]
}

/// What the help tags of a tile say, by the place under the pointer.
public struct PortfolioGalleryTileHelp: Sendable, Hashable, Codable {
    public var title: String?
    public var headerRight: String?
    public var subtitle: String?
    public var value: String?
    public var chart: String?
    public var strip: String?
    public var footer: String?
}

/// Gallery tile across all 4 `Portfolio` tabs (`Positions` grouped by underlying, `Orders` working orders, `Filled` trade-date tiles, `Cancelled` today's cancelled orders).
public struct PortfolioGalleryTileViewModel: Sendable, Hashable, Codable, Identifiable {
    public enum Kind: String, Sendable, Hashable, Codable {
        case underlyingPosition
        case workingOrder
        case fillTradeDay
        case cancelledOrder
    }

    public let id: String
    public let kind: Kind
    public let selectionTarget: WorkspaceSelection
    public let underlyingSymbol: String
    public let titleText: String
    public let headerRightText: String
    public let changeText: String?
    public let changeTone: SemanticValueTone
    public let sideBadgeText: String?
    public let sideTone: SemanticValueTone
    public let subtitleText: String
    public let statusOrPnLText: String
    public let statusOrPnLTone: SemanticValueTone
    public let sentenceText: String?
    public let sparkline: SparklineGeometry?
    public let dashedOrderLevelY: Double?
    public let hasNoProtectiveStopWarning: Bool
    public let averageCostLabel: String?
    public let lines: [PortfolioGalleryTileLineViewModel]
    public let footerLeftText: String?
    public let footerRightText: String?
    public let isFrozen: Bool
    public let isSelected: Bool
    /// When a cancelled order ended, or the newest fill of a day: `Replay This Moment` goes there.
    public let happenedAt: Date?
    public let contextMenuItems: [ContextMenuItemSpec]
    public var levels: PortfolioGalleryLevelStrip?
    /// Of a trade date: where its regular session lies, from 0 at the start of the trade date to 1.
    public var regularSpan: ClosedRange<Double>?
    /// Why there is no curve yet (`REH-P14`).
    public var chartMessage: String?
    /// Trading is halted at the exchange (A129).
    public var haltedHelp: String? = nil
    /// True when the tile's quote or candles come from a delayed feed (A231).
    public var isDelayed: Bool = false
    public var help = PortfolioGalleryTileHelp()
}

public struct PortfolioGalleryViewModel: Sendable, Hashable, Codable {
    public let isActive: Bool
    public let activeTab: PortfolioTabId
    public let tiles: [PortfolioGalleryTileViewModel]
    public let isEmpty: Bool
    public let emptyText: String
    public let footerGuidanceNote: String
}

// MARK: - PortfolioViewModel

/// Complete testable `KeelCore` presentation model for the `Portfolio` page (`PLAN.md` T16, `FEATURE-SPEC.md` §2, `portfolio.js`).
public struct PortfolioViewModel: Sendable, Hashable, Codable {
    public let displayMode: WorkspaceDisplayMode
    public let activeTab: PortfolioTabId
    public let tabs: [PortfolioTabButtonViewModel]
    public let accountHeader: AccountHeaderViewModel
    public let isFrozen: Bool
    public let frozenText: String?
    public let isReplaying: Bool
    public let replayBannerText: String?
    /// `false` in a replay of an earlier day: positions, orders and fills are not known then, and the page says so.
    public let isAccountKnown: Bool
    /// `true` before the first connection and after a reset: the page says that Keel is not connected, with a button.
    public let isNotConnectedYet: Bool
    public let positionsTab: PortfolioPositionsTabViewModel
    public let ordersTab: PortfolioOrdersTabViewModel
    public let filledTab: PortfolioFilledTabViewModel
    public let cancelledTab: PortfolioCancelledTabViewModel
    public let gallery: PortfolioGalleryViewModel
    public let columnChooser: PortfolioColumnChooserViewModel
    public let modifyPopover: PortfolioModifyPopoverViewModel

    // MARK: - Pure Cell Pencil-Edit Parsers (`portfolio.js` `parsePx` & `qtyWords`)

    /// Parses user-typed cell price strings (`"185.50"`, `"bid"`, `"ask"`, `"last"`, `"mid"`, `"+1%"`, `"−2%"`) without sending any order (`portfolio.js` `parsePx`).
    public static func parseTypedCellPrice(
        _ rawText: String,
        quote: Quote?,
        referencePrice: Double?,
        contract: Contract? = nil
    ) -> Double? {
        func snapped(_ price: Double) -> Double {
            contract.map { OrderPriceGrid.snap(price, contract: $0) } ?? ChartGeometry.snap(price, to: 0.01)
        }
        let cleaned = KeelFormat.normalizeMinus(rawText)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
            .lowercased()
        guard !cleaned.isEmpty else { return nil }

        switch cleaned {
        case "bid":
            return quote?.bid.flatMap { $0 > 0 ? snapped($0) : nil }
        case "ask":
            return quote?.ask.flatMap { $0 > 0 ? snapped($0) : nil }
        case "last":
            return quote?.last.flatMap { $0 > 0 ? snapped($0) : nil }
        case "mid":
            return quote?.midpoint.flatMap { $0 > 0 ? snapped($0) : nil }
        default:
            break
        }

        if cleaned.hasSuffix("%") {
            let numberPart = String(cleaned.dropLast())
            if (numberPart.hasPrefix("+") || numberPart.hasPrefix("-")),
               let pct = Double(numberPart),
               pct.isFinite,
               let base = referencePrice,
               base.isFinite,
               base > 0 {
                let adjusted = snapped(base * (1.0 + pct / 100.0))
                return adjusted > 0 ? adjusted : nil
            }
            return nil
        }

        guard let value = Double(cleaned), value.isFinite, value > 0 else {
            return nil
        }
        return snapped(value)
    }

    /// Evaluates a typed target position quantity in cell pencil-edit mode (`portfolio.js` `qtyWords`).
    public static func describeQuantityEdit(
        currentSignedQuantity: Decimal,
        typedText: String
    ) -> (isValid: Bool, deltaQuantity: Int, orderSide: OrderSide, hintText: String) {
        let cleaned = typedText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
        let heldAbs = abs(currentSignedQuantity)
        // An order has whole shares, so a part of one that is held stays: 15 typed over 10.0371 buys 5 and reaches 15.0371.
        guard let typed = quantity(ofText: cleaned),
              let delta = Int(exactly: NSDecimalNumber(decimal: typed - (typed.isWholeShares ? Decimal(heldAbs.wholeShares) : heldAbs))),
              delta != 0 else {
            return (false, 0, .buy, "Type the quantity you want to hold.")
        }
        let isLong = currentSignedQuantity >= 0
        let shouldBuy = isLong ? (delta > 0) : (delta < 0)
        let side: OrderSide = shouldBuy ? .buy : .sell
        let absDelta = abs(delta)
        let hint = "\(side.label) \(KeelFormat.integer(absDelta)) to reach \(KeelFormat.quantity(heldAbs + Decimal(delta))) (Return parks a draft)"
        return (true, absDelta, side, hint)
    }

    /// A typed quantity, a part of a share included; nil when it is no number.
    static func quantity(ofText text: String) -> Decimal? {
        guard text.wholeMatch(of: #/[0-9]{1,12}(\.[0-9]{0,6})?/#) != nil else { return nil }
        return Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
    }
}

// MARK: - KeelStore Portfolio & Account Extensions

extension KeelStore {
    /// Builds the live `AccountHeaderViewModel` (6 hero tiles, 7 detail figures, Margin Outlook popover, What-If stress test).
    public func accountHeaderViewModel(layout: AccountHeaderLayout = .row) -> AccountHeaderViewModel {
        buildAccountHeaderViewModel(layout: layout, precomputedPositionRows: nil)
    }

    internal func buildAccountHeaderViewModel(
        layout: AccountHeaderLayout = .row,
        precomputedPositionRows: [PositionRow]?
    ) -> AccountHeaderViewModel {
        viewModelBuildCount &+= 1
        let rows = precomputedPositionRows ?? currentPortfolioPositionRows()
        let snapshot = currentEffectiveAccountFigures(positionRows: rows)
        let replayLabel = replayEngine.isReplaying
            ? replayEngine.moment.calendarDate.label
            : nil
        let lostLabel = currentLostConnectionTimeText()
        let selectedPosId: String?
        if case .position(let pid) = selection {
            selectedPosId = pid
        } else {
            selectedPosId = nil
        }
        return AccountHeaderViewModel.build(
            snapshot: snapshot,
            hasArrived: liveAccount != nil,
            upcomingTradingDays: upcomingTradingDays(count: 4),
            livePnL: replayEngine.isReplaying ? nil : liveAccountPnL,
            positionRows: rows,
            accountState: accountState,
            isWhatIfOpen: isWhatIfOpen,
            selectedPositionId: selectedPosId,
            isMarginPopoverOpen: overlays.popover?.id == AccountHeroTileViewModel.marginOutlookPopoverId,
            isConnected: connectionState.isConnected,
            lostConnectionAtLabel: lostLabel,
            standing: connectionState.isConnected ? standingOfAll(rows) : nil,
            replayDayLabel: replayLabel,
            riseAndFall: settings.riseAndFall,
            layout: layout,
            localizer: localizer,
            dayOfRealizedProfit: dayOfRealizedProfit(liveAccountPnL?.realizedPnL ?? snapshot.realizedPnL),
            now: clock.now
        )
    }

    /// Builds the complete `PortfolioViewModel` across all tabs in `List` and `Gallery` modes. The rows of History are its own (`TradeHistory.viewModel`).
    public func portfolioViewModel() async -> PortfolioViewModel {
        buildPortfolioViewModel(onlyVisibleSurfaces: false)
    }

    // MARK: - Account & What-If Mutations

    public func setAccountDetailsExpanded(_ expanded: Bool) {
        let act = LoggedAct(log, "set-account-details-expanded", ["expanded": expanded]); defer { act.end() }
        guard accountState.isDetailsExpanded != expanded else { act.no("accountState.isDetailsExpanded != expanded"); return }
        accountState.isDetailsExpanded = expanded
        notifyT16StateChanged()
    }

    public func setWhatIfOpen(_ open: Bool) {
        let act = LoggedAct(log, "set-what-if-open", ["open": open]); defer { act.end() }
        if open && replayEngine.isReplaying {
            return
        }
        setT16WhatIfOpenFlag(open)
        if !open {
            accountState.whatIfMoveInputText = nil
        }
        notifyT16StateChanged()
    }

    public func setWhatIfMovePercent(_ rawMove: Double) {
        let act = LoggedAct(log, "set-what-if-move-percent", ["rawMove": rawMove]); defer { act.end() }
        guard !replayEngine.isReplaying else { act.no("!replayEngine.isReplaying"); return }
        accountState.whatIfMovePercent = WhatIfEngine.clampMove(rawMove)
        accountState.whatIfMoveInputText = nil
        setT16WhatIfOpenFlag(true)
        notifyT16StateChanged()
    }

    public func setWhatIfMoveInputText(_ text: String?) {
        accountState.whatIfMoveInputText = text
        notifyT16StateChanged()
    }

    @discardableResult
    public func commitWhatIfMoveInputText() -> Bool {
        let act = LoggedAct(log, "commit-what-if-move"); defer { act.end() }
        guard let text = accountState.whatIfMoveInputText else { return act.no("nothing was typed") }
        if let parsed = WhatIfEngine.parseMoveText(text) {
            setWhatIfMovePercent(parsed)
            return true
        }
        accountState.whatIfMoveInputText = nil
        notifyT16StateChanged()
        return act.no("it is not a number")
    }

    public func nudgeWhatIfMove(direction: Int, isShift: Bool = false) {
        let act = LoggedAct(log, "nudge-what-if-move", ["direction": direction, "isShift": isShift]); defer { act.end() }
        let next = WhatIfEngine.nudgeMove(
            accountState.whatIfMovePercent,
            direction: direction,
            isLargeStep: isShift
        )
        setWhatIfMovePercent(next)
    }

    public func resetWhatIfMove() {
        let act = LoggedAct(log, "reset-what-if-move"); defer { act.end() }
        setWhatIfMovePercent(0.0)
    }

    public func clearWhatIfUnderlyingFocus() {
        let act = LoggedAct(log, "clear-what-if-underlying-focus"); defer { act.end() }
        setSelection(nil)
    }

    public func toggleMarginOutlookPopover(anchor: OverlayAnchorRect? = nil) {
        let act = LoggedAct(log, "toggle-margin-outlook-popover"); defer { act.end() }
        togglePopover(AccountHeroTileViewModel.marginOutlookPopoverId, anchor: anchor)
    }

    // MARK: - Portfolio Tab, Filter, Range, & Hover Freeze Mutations

    public func selectPortfolioTab(_ tab: PortfolioTabId, symbolFilter: String? = nil) {
        let act = LoggedAct(log, "select-portfolio-tab",
            ["tab": String(describing: tab), "symbolFilter": symbolFilter]
        ); defer { act.end() }
        let tabChanged = portfolioState.activeTab != tab
        if tabChanged {
            clearRowSelectionIfNeeded()
        }
        portfolioState.activeTab = tab
        if let symbolFilter {
            portfolioState.orderSymbolFilter = symbolFilter
        }
        bellPreviewContext = nil
        settlePreviewSelection()
        notifyT16StateChanged()
    }

    public func setPortfolioAssetFilter(_ filter: PortfolioAssetFilter) {
        let act = LoggedAct(log, "set-portfolio-asset-filter", ["filter": String(describing: filter)]); defer { act.end() }
        portfolioState.assetFilter = filter
        if let sel = selection, sel.isRowSelection, isHiddenRow(sel) {
            clearRowSelectionIfNeeded()
        }
        settlePreviewSelection()
        notifyT16StateChanged()
    }

    public func setPortfolioOrderSymbolFilter(_ symbol: String?) {
        let act = LoggedAct(log, "set-portfolio-order-symbol-filter", ["symbol": symbol]); defer { act.end() }
        if let symbol, !symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            portfolioState.orderSymbolFilter = (try? Contract.normalizeUSSymbol(symbol))
                ?? symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        } else {
            portfolioState.orderSymbolFilter = nil
        }
        if let sel = selection, sel.isRowSelection, isHiddenRow(sel) {
            clearRowSelectionIfNeeded()
        }
        settlePreviewSelection()
        notifyT16StateChanged()
    }

    /// Freezes or unfreezes `Positions` row order while sorted by a live ticking column (`FEATURE-SPEC.md` §2, `portfolio.js` `enter`/`leave`).
    public func setPortfolioPositionsHovered(_ hovered: Bool) {
        portfolioState.isPositionsTableHovered = hovered
        if hovered {
            if portfolioState.sort?.column.isLive == true, portfolioState.heldGroupOrder == nil {
                let projection = PortfolioCalculator.projectPositions(
                    rows: currentPortfolioPositionRows(),
                    filter: portfolioState.assetFilter,
                    sort: portfolioState.sort,
                    heldGroupOrder: nil,
                    valueOf: columnValue
                )
                portfolioState.heldGroupOrder = projection.groups.map(\.underlyingSymbol)
            }
        } else {
            portfolioState.heldGroupOrder = nil
        }
        notifyT16StateChanged()
    }

    /// Clicks a `Positions` column header to cycle `ascending -> descending -> nil` (`portfolio.js` `sortClick`).
    public func togglePortfolioSort(column: PortfolioColumnId) {
        let act = LoggedAct(log, "toggle-portfolio-sort", ["column": String(describing: column)]); defer { act.end() }
        portfolioState.sort = PortfolioSortDescriptor.toggled(
            current: portfolioState.sort,
            clickedColumn: column
        )
        portfolioState.heldGroupOrder = nil
        if portfolioState.isPositionsTableHovered, portfolioState.sort?.column.isLive == true {
            let projection = PortfolioCalculator.projectPositions(
                rows: currentPortfolioPositionRows(),
                filter: portfolioState.assetFilter,
                sort: portfolioState.sort,
                heldGroupOrder: nil,
                valueOf: columnValue
            )
            portfolioState.heldGroupOrder = projection.groups.map(\.underlyingSymbol)
        }
        notifyT16StateChanged()
    }

    // MARK: - Portfolio Column Chooser, Header Drag (> 4 pt), Edge Resize (<= 640 pt), & Undo

    public func togglePortfolioColumnChooser(anchor: OverlayAnchorRect? = nil) {
        let act = LoggedAct(log, "toggle-portfolio-column-chooser"); defer { act.end() }
        guard !isWhatIfOpen else { act.no("!isWhatIfOpen"); return }
        togglePopover(PortfolioColumnChooserViewModel.popoverId, anchor: anchor)
    }

    public func beginPortfolioColumnDrag(column: PortfolioColumnId, startX: Double) {
        let initialIdx = portfolioState.columnLayout.visibleColumns.firstIndex(of: column) ?? 1
        portfolioState.columnDrag = PortfolioColumnDragSession(
            column: column,
            startX: startX,
            currentX: startX,
            hasExceededThreshold: false,
            destinationIndex: max(1, initialIdx),
            dropLineX: startX
        )
        notifyT16StateChanged()
    }

    /// Updates a `Positions` column drag; movement `<= 4 pt` stays a click, and `Symbol` remains pinned at index 0.
    public func updatePortfolioColumnDrag(
        currentX: Double,
        columnMidpoints: [(column: PortfolioColumnId, leftX: Double, rightX: Double)] = []
    ) {
        guard var drag = portfolioState.columnDrag else { return }
        drag.currentX = currentX
        if abs(currentX - drag.startX) > PortfolioColumnDragSession.dragThresholdPoints {
            drag.hasExceededThreshold = true
        }
        if drag.column != .symbol && drag.hasExceededThreshold {
            let others = columnMidpoints.filter { $0.column != drag.column }
            if !others.isEmpty {
                let passed = others.filter { (($0.leftX + $0.rightX) / 2.0) < currentX }.count
                let place = max(1, min(others.count, passed))
                // A column that has no room in the window keeps its place among the others.
                let all = portfolioState.columnLayout.visibleColumns.filter { $0 != drag.column }
                let dest = place < others.count ? all.firstIndex(of: others[place].column) ?? place
                    : others.last.flatMap { all.firstIndex(of: $0.column) }.map { $0 + 1 } ?? place
                drag.destinationIndex = dest
                drag.dropLineX = place < others.count ? others[place].leftX : others[others.count - 1].rightX
            }
        }
        portfolioState.columnDrag = drag
        notifyT16StateChanged()
    }

    /// Ends a `Positions` column drag (`< 4 pt` without `Esc` sorts the column; `Esc` cancels without mutating; drop pushes `"Undo Column Change"`).
    public func endPortfolioColumnDrag(cancelled: Bool = false) async {
        let act = LoggedAct(log, "end-portfolio-column-drag", ["cancelled": cancelled]); defer { act.end() }
        guard let drag = portfolioState.columnDrag else { act.no("let drag = portfolioState.columnDrag"); return }
        portfolioState.columnDrag = nil
        if !drag.hasExceededThreshold {
            if !cancelled {
                togglePortfolioSort(column: drag.column)
            } else {
                notifyT16StateChanged()
            }
            return
        }
        guard !cancelled, drag.column != .symbol else {
            notifyT16StateChanged()
            return
        }
        await applyPortfolioColumnLayout(
            portfolioState.columnLayout.moving(drag.column, to: drag.destinationIndex),
            noteText: "Moved \(drag.column.label)."
        )
    }

    public func movePortfolioColumn(_ column: PortfolioColumnId, toIndex destinationIndex: Int) async {
        let act = LoggedAct(log, "move-portfolio-column",
            ["column": String(describing: column), "destinationIndex": destinationIndex]
        ); defer { act.end() }
        guard column != .symbol else { act.no("column != .symbol"); return }
        await applyPortfolioColumnLayout(
            portfolioState.columnLayout.moving(column, to: destinationIndex),
            noteText: "Moved \(column.label)."
        )
    }

    public func movePortfolioColumnByKeyboard(_ column: PortfolioColumnId, offset: Int) async {
        let act = LoggedAct(log, "move-portfolio-column-by-keyboard",
            ["column": String(describing: column), "offset": offset]
        ); defer { act.end() }
        guard column != .symbol,
              offset != 0,
              let currentIdx = portfolioState.columnLayout.visibleColumns.firstIndex(of: column) else {
            act.no("column != .symbol, offset != 0, let currentIdx = portfolioState.columnLayout.visibleCol...")
            return
        }
        let targetIdx = max(1, min(portfolioState.columnLayout.visibleColumns.count - 1, currentIdx + offset))
        guard targetIdx != currentIdx else { act.no("targetIdx != currentIdx"); return }
        await movePortfolioColumn(column, toIndex: targetIdx)
    }

    public func setPortfolioColumnVisible(_ column: PortfolioColumnId, isVisible: Bool) async {
        let act = LoggedAct(log, "set-portfolio-column-visible",
            ["column": String(describing: column), "isVisible": isVisible]
        ); defer { act.end() }
        guard column != .symbol else { act.no("column != .symbol"); return }
        let next = isVisible
            ? portfolioState.columnLayout.showing(column)
            : portfolioState.columnLayout.hiding(column)
        let note = "\(column.label) is \(isVisible ? "shown" : "hidden")."
        await applyPortfolioColumnLayout(next, noteText: note)
    }

    public func beginPortfolioColumnResize(column: PortfolioColumnId, startX: Double, shownWidth: Double? = nil) {
        let w0 = shownWidth ?? portfolioState.columnLayout.width(for: column)
        portfolioState.columnResize = PortfolioColumnResizeSession(
            column: column,
            startX: startX,
            initialWidth: w0,
            currentWidth: w0,
            previousLayout: portfolioState.columnLayout
        )
        notifyT16StateChanged()
    }

    /// Applies a finished interactive column-edge resize immediately on the main actor (preventing any
    /// frame between mouse-up and persistence) and returns the previous layout so the caller can persist
    /// it as a single undo step (`A241` P3, P5).
    @discardableResult
    public func stagePortfolioColumnWidths(
        _ widths: [PortfolioColumnId: Double],
        leavesRoom: Bool? = nil
    ) -> (previous: PortfolioColumnLayout, next: PortfolioColumnLayout)? {
        portfolioState.columnResize = nil
        let previous = portfolioState.columnLayout
        let next = previous.settingWidths(widths, leavesRoom: leavesRoom)
        guard next != previous else { return nil }
        portfolioState.columnLayout = next
        notifyT16StateChanged()
        return (previous, next)
    }

    /// Persists a staged column layout resize as one undo step (`A241` P3, P5).
    public func persistPortfolioColumnWidths(
        column: PortfolioColumnId,
        previousLayout: PortfolioColumnLayout,
        nextLayout: PortfolioColumnLayout,
        displayedWidth: Double
    ) async {
        let act = LoggedAct(log, "commit-portfolio-column-widths", ["column": String(describing: column)]); defer { act.end() }
        guard nextLayout != previousLayout else { return }
        let widthInt = Int(displayedWidth.rounded())
        let noteText = "\(column.label) is \(widthInt) px wide."
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        if let updated = (await log.attempt("set portfolio column layout") {
            try await settingsStore.setPortfolioColumnLayout(nextLayout, noteText: noteText)
        }) {
            applyLoadedSettings(updated)
        } else {
            portfolioState.columnLayout = nextLayout
        }
        await refreshT16UndoAndWatchlists()
    }

    public func updatePortfolioColumnResize(currentX: Double) {
        let act = LoggedAct(log, "update-portfolio-column-resize", ["currentX": currentX]); defer { act.end() }
        guard var session = portfolioState.columnResize else { act.no("var session = portfolioState.columnResize"); return }
        let delta = currentX - session.startX
        let clamped = PortfolioColumnLayout.clampWidth(session.initialWidth + delta, for: session.column)
        session.currentWidth = clamped
        portfolioState.columnResize = session
        portfolioState.columnLayout = portfolioState.columnLayout.resizing(session.column, to: clamped)
        notifyT16StateChanged()
    }

    public func endPortfolioColumnResize(cancelled: Bool = false) async {
        let act = LoggedAct(log, "end-portfolio-column-resize", ["cancelled": cancelled]); defer { act.end() }
        guard let session = portfolioState.columnResize else { act.no("let session = portfolioState.columnResize"); return }
        portfolioState.columnResize = nil
        if cancelled {
            portfolioState.columnLayout = session.previousLayout
            notifyT16StateChanged()
            return
        }
        let finalLayout = portfolioState.columnLayout
        portfolioState.columnLayout = session.previousLayout
        let widthInt = Int(finalLayout.width(for: session.column).rounded())
        await applyPortfolioColumnLayout(
            finalLayout,
            noteText: "\(session.column.label) is \(widthInt) px wide."
        )
    }

    /// Double-click on a column's right edge restores its default width (`FEATURE-SPEC.md` §2).
    public func resetPortfolioColumnWidth(_ column: PortfolioColumnId) async {
        let act = LoggedAct(log, "reset-portfolio-column-width", ["column": String(describing: column)]); defer { act.end() }
        guard portfolioState.columnLayout.customWidths[column] != nil else { act.no("portfolioState.columnLayout.customWidths[column] != nil"); return }
        await applyPortfolioColumnLayout(
            portfolioState.columnLayout.resettingWidth(of: column),
            noteText: "\(column.label) is back to its default width."
        )
    }

    public func resetAllPortfolioColumns() async {
        let act = LoggedAct(log, "reset-all-portfolio-columns"); defer { act.end() }
        await applyPortfolioColumnLayout(
            .default,
            noteText: "Columns are back to the default order and widths."
        )
    }

    private func applyPortfolioColumnLayout(_ nextLayout: PortfolioColumnLayout, noteText: String) async {
        let previousLayout = portfolioState.columnLayout
        guard nextLayout != previousLayout else { return }
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        if let updated = (await log.attempt("set portfolio column layout") { try await settingsStore.setPortfolioColumnLayout(nextLayout, noteText: noteText) }) {
            applyLoadedSettings(updated)
        } else {
            portfolioState.columnLayout = nextLayout
        }
        await refreshT16UndoAndWatchlists()
    }

    // MARK: - Cell Pencil-Edit (Opens/Parks Draft or Pending Patch Without Sending)

    public func setPortfolioInlineEditMode(_ enabled: Bool) {
        let act = LoggedAct(log, "set-portfolio-inline-edit-mode", ["enabled": enabled]); defer { act.end() }
        portfolioState.isInlineEditColumnsVisible = enabled
        if !enabled {
            portfolioState.selectedCell = nil
            portfolioState.activeCellEdit = nil
        }
        notifyT16StateChanged()
    }

    public func selectPortfolioCell(positionId: String, column: PortfolioEditableCellColumn) {
        let act = LoggedAct(log, "select-portfolio-cell",
            ["positionId": positionId, "column": String(describing: column)]
        ); defer { act.end() }
        setSelection(.position(id: positionId))
        portfolioState.selectedCell = PortfolioSelectedCell(positionId: positionId, column: column)
        notifyT16StateChanged()
    }

    @discardableResult
    public func beginPortfolioCellEdit(positionId: String, column: PortfolioEditableCellColumn) -> Bool {
        let act = LoggedAct(log, "begin-portfolio-cell-edit",
            ["positionId": positionId, "column": String(describing: column)]
        ); defer { act.end() }
        let rows = currentPortfolioPositionRows()
        guard let row = rows.first(where: { $0.id == positionId }) else { return act.no("let row = rows.first(where: { $0.id == positionId })") }
        if column == .quantity {
            // Where no order can be written, and while What If shows its own figures, there is nothing to type.
            guard !row.isOption, !isWhatIfOpen, currentTradeGate(forSymbol: row.underlyingSymbol).isAllowed else { return act.no() }
        } else {
            guard currentTradeGate(forSymbol: row.underlyingSymbol).isAllowed else { return act.no() }
            let legOrders: [Order] = switch column {
            case .entry: row.workingOrderLegs.entry
            case .stop: row.workingOrderLegs.stop
            case .target: row.workingOrderLegs.target
            case .quantity: []
            }
            if let existing = legOrders.first, !canOrderBeModified(existing).allowed {
                return act.no("existing working order cannot be modified")
            }
        }
        setSelection(.position(id: positionId))
        portfolioState.selectedCell = PortfolioSelectedCell(positionId: positionId, column: column)

        let seedText: String
        switch column {
        case .quantity:
            seedText = "\(abs(row.quantity))"
        case .entry:
            seedText = firstLegDisplayPrice(orders: row.workingOrderLegs.entry)
        case .stop:
            seedText = firstLegDisplayPrice(orders: row.workingOrderLegs.stop)
        case .target:
            seedText = firstLegDisplayPrice(orders: row.workingOrderLegs.target)
        }
        portfolioState.activeCellEdit = PortfolioActiveCellEdit(
            positionId: positionId,
            column: column,
            text: seedText
        )
        setTextInputFocused(true)
        return true
    }

    public func updatePortfolioCellEditText(_ text: String) {
        guard var edit = portfolioState.activeCellEdit else { return }
        edit.text = text
        portfolioState.activeCellEdit = edit
        notifyT16StateChanged()
    }

    public func stepPortfolioCellEdit(direction: Int, isShift: Bool = false) {
        let act = LoggedAct(log, "step-portfolio-cell-edit", ["direction": direction, "isShift": isShift]); defer { act.end() }
        guard var edit = portfolioState.activeCellEdit, direction != 0 else { act.no("var edit = portfolioState.activeCellEdit, direction != 0"); return }
        let rows = currentPortfolioPositionRows()
        guard let row = rows.first(where: { $0.id == edit.positionId }) else { act.no("let row = rows.first(where: { $0.id == edit.positionId })"); return }
        let mult = (direction > 0 ? 1 : -1) * (isShift ? 10 : 1)

        if edit.column == .quantity {
            let current = PortfolioViewModel.quantity(ofText: edit.text.replacingOccurrences(of: ",", with: "")) ?? abs(row.quantity)
            edit.text = "\(max(0, current + Decimal(mult)))"
        } else {
            let q = quote(for: row.contract)
            let base = PortfolioViewModel.parseTypedCellPrice(edit.text, quote: q, referencePrice: row.lastPrice, contract: row.contract)
                ?? row.lastPrice
                ?? row.averagePrice
            let nextPx = OrderPriceGrid.step(base, direction: direction, contract: row.contract, isLargeStep: isShift)
            edit.text = Self.typedPrice(nextPx, isOption: row.isOption)
        }
        portfolioState.activeCellEdit = edit
        notifyT16StateChanged()
    }

    public func cancelPortfolioCellEdit() {
        portfolioState.activeCellEdit = nil
        setTextInputFocused(false)
    }

    /// Commits a cell pencil-edit: parks an `OrderDraft` or stages a `PortfolioPendingOrderModification`, **never** transmitting an order (`FEATURE-SPEC.md` §2, `portfolio.js` `commitEdit`).
    @discardableResult
    public func commitPortfolioCellEdit() async -> Bool {
        let act = LoggedAct(log, "commit-portfolio-cell-edit"); defer { act.end() }
        guard let edit = portfolioState.activeCellEdit else { return act.no("let edit = portfolioState.activeCellEdit") }
        portfolioState.activeCellEdit = nil
        setTextInputFocused(false)

        let rows = currentPortfolioPositionRows()
        guard let row = rows.first(where: { $0.id == edit.positionId }) else {
            notifyT16StateChanged()
            return act.no()
        }

        if edit.column == .quantity {
            let parsed = PortfolioViewModel.describeQuantityEdit(
                currentSignedQuantity: row.quantity,
                typedText: edit.text
            )
            guard parsed.isValid else {
                notifyT16StateChanged()
                return act.no()
            }
            let q = quote(for: row.contract)
            let defaultLimit = (parsed.orderSide == .buy) ? (q?.ask ?? q?.last) : (q?.bid ?? q?.last)
            let draft = OrderDraft(
                contract: row.contract,
                side: parsed.orderSide,
                orderType: "LMT",
                sizeMode: .shares,
                quantity: parsed.deltaQuantity,
                limitPrice: defaultLimit,
                tif: settings.defaultTimeInForce,
                tradingHours: OrderDraft.resolvedDefaultHours(settings.defaultTradingHours, for: row.contract, schedule: orderSchedule(of: row.contract)),
                isTouched: true,
                proposedPrices: [.limit]
            )
            guard await keepDraftOfRow(draft) else { return act.no("the trade gate") }
            await undoStack.postNote(
                in: .orders,
                text: "Parked a draft: \(parsed.orderSide.label) \(KeelFormat.integer(parsed.deltaQuantity)) \(row.underlyingSymbol). "
                    + Localizer.english.string(
                        portfolioState.isInlineEditColumnsVisible
                            ? "portfolio.fact.note.parkedMore"
                            : (parsed.orderSide == .buy) == row.isLong ? "portfolio.fact.note.parkedAdd" : "portfolio.fact.note.parkedReduce"
                    ),
                kind: .info
            )
            await refreshT16UndoAndWatchlists()
            return true
        }

        let legOrders: [Order]
        switch edit.column {
        case .entry: legOrders = row.workingOrderLegs.entry
        case .stop: legOrders = row.workingOrderLegs.stop
        case .target: legOrders = row.workingOrderLegs.target
        case .quantity: legOrders = []
        }

        let existingOrder = legOrders.first
        if existingOrder != nil, edit.text == firstLegDisplayPrice(orders: legOrders) {
            notifyT16StateChanged()
            return false
        }
        let existingPrice = existingOrder.flatMap { ord in
            ord.relevantStopPrice ?? ord.relevantTriggerPrice ?? ord.relevantLimitPrice ?? ord.relevantPriceCap
        }
        let q = quote(for: row.contract)
        guard let typedPrice = PortfolioViewModel.parseTypedCellPrice(
            edit.text,
            quote: q,
            referencePrice: existingPrice ?? row.lastPrice,
            contract: row.contract
        ) else {
            await undoStack.postNote(
                in: .orders,
                text: "Type a price, or bid, ask, last or a percentage such as +1%.",
                kind: .warning
            )
            await refreshT16UndoAndWatchlists()
            return act.no()
        }

        if let existingOrder {
            guard canOrderBeModified(existingOrder).allowed else {
                notifyT16StateChanged()
                return act.no("existing working order cannot be modified")
            }
            let spec = PortfolioModifyFieldSpec.spec(for: existingOrder, localizer: localizer)
            let patch = spec.buildPatch(for: existingOrder, parsedPrice: typedPrice, parsedQuantity: nil)
            guard let pending = PortfolioPendingOrderModification.make(orderId: existingOrder.id, patch: patch, isOption: existingOrder.contract.kind == .option, localizer: localizer) else {
                notifyT16StateChanged()
                return act.no()
            }
            portfolioState.pendingModificationsByOrderId[existingOrder.id] = pending
            notifyT16StateChanged()
            return true
        }

        let side: OrderSide
        if edit.column == .entry {
            side = row.isLong ? .buy : .sell
        } else {
            side = row.isLong ? .sell : .buy
        }
        let isStopLeg = (edit.column == .stop)
        if edit.column != .entry, let reason = OrderDescriber.lessThanOneShareText(held: row.quantity, contract: row.contract) {
            await undoStack.postNote(in: .orders, text: reason, kind: .warning)
            await refreshT16UndoAndWatchlists()
            return act.no()
        }
        let draft = OrderDraft(
            contract: row.contract,
            side: side,
            orderType: isStopLeg ? "STP" : "LMT",
            sizeMode: .shares,
            quantity: edit.column == .entry ? (row.isOption ? 1 : 100) : abs(row.quantity.wholeShares),
            limitPrice: isStopLeg ? nil : typedPrice,
            stopPrice: isStopLeg ? typedPrice : nil,
            tif: settings.defaultTimeInForce,
            tradingHours: OrderDraft.resolvedDefaultHours(settings.defaultTradingHours, for: row.contract, schedule: orderSchedule(of: row.contract)),
            isTouched: true
        )
        guard await keepDraftOfRow(draft) else { return act.no("the trade gate") }
        let kindWord = isStopLeg ? "stop" : "limit"
        await undoStack.postNote(
            in: .orders,
            text: "Parked a draft: \(side.label) \(row.underlyingSymbol) \(kindWord) \(KeelFormat.price(typedPrice)). It shows under Pending; nothing was sent.",
            kind: .info
        )
        await refreshT16UndoAndWatchlists()
        return true
    }

    /// The change is in force, was sent or has no order any more. What the person drops goes through `discardChange(ofOrder:)`.
    public func dropPendingOrderModification(orderId: String) {
        portfolioState.pendingModificationsByOrderId.removeValue(forKey: orderId)
        notifyT16StateChanged()
    }

    @discardableResult
    public func resumeParkedDraft(key: String) -> Bool {
        let act = LoggedAct(log, "resume-parked-draft", ["key": key]); defer { act.end() }
        guard let parked = parkedOrderDraftsByKey[key] else { return act.no("let parked = parkedOrderDraftsByKey[key]") }
        let gate = currentTradeGate(forSymbol: parked.contract.symbol)
        guard gate.isAllowed else {
            raiseT16GateAlert(gate)
            return act.no()
        }
        let open = activeOrderDraft
        if let open, open.contract.id != parked.contract.id { closeOrderWindowParkingDraft() }
        activateT16OrderDraft(parked, removeParkedKey: key)
        if let open, let resumed = activeOrderDraft, open.contract.id == resumed.contract.id, !open.isSameOrder(as: resumed) {
            Task { @MainActor [weak self] in await self?.recordDiscard(of: open, redo: resumed) }
        }
        return true
    }

    @discardableResult
    public func discardOrderDraft(key: String) async -> Bool {
        let act = LoggedAct(log, "discard-order-draft", ["key": key]); defer { act.end() }
        let isOpen = activeOrderDraft.map { $0.contract.id == key || $0.contract.symbol == key } ?? false
        guard let draft = isOpen
            ? activeOrderDraft
            : parkedOrderDraftsByKey[key] ?? parkedOrderDraftsByKey.values.first(where: { $0.contract.symbol == key }) else {
            return act.no("no draft of this contract")
        }
        return act.said(await discardOrderDraft(contractId: draft.contract.id))
    }

    // MARK: - `MODK` Modify Popover & Two-Step `Cancel All`

    @discardableResult
    public func openModifyOrderPopover(orderId: String, anchor: OverlayAnchorRect? = nil) -> Bool {
        let act = LoggedAct(log, "open-modify-order-popover", ["orderId": orderId]); defer { act.end() }
        guard let order = effectiveOpenOrders.first(where: { $0.id == orderId && $0.status.isWorking }) else {
            return act.no("let order = effectiveOpenOrders.first(where: { $0.id == orderId && $0.status.isWorking })")
        }
        if portfolioState.pendingModificationsByOrderId[orderId] != nil {
            return act.said(openModifyOrderReview(orderId: orderId))
        }
        let initialPx = Self.openingPriceText(of: order)
        portfolioState.modifyPopoverOrderId = orderId
        portfolioState.modifyPriceText = initialPx
        portfolioState.modifyQuantityText = String(order.totalQuantity.wholeShares)
        openT16Popover(PortfolioModifyPopoverViewModel.popoverId, anchor: anchor, argument: orderId)
        // The steps of the price come from IBKR (A111).
        Task { [weak self] in await self?.loadFacts(for: order.contract) }
        return true
    }

    public func updateModifyPopoverPriceText(_ text: String) {
        portfolioState.modifyPriceText = text
        notifyT16StateChanged()
    }

    public func updateModifyPopoverQuantityText(_ text: String) {
        portfolioState.modifyQuantityText = text
        notifyT16StateChanged()
    }

    public func nudgeModifyPopoverPrice(direction: Int, isShift: Bool = false) {
        let act = LoggedAct(log, "nudge-modify-popover-price", ["direction": direction, "isShift": isShift]); defer { act.end() }
        guard direction != 0,
              let orderId = portfolioState.modifyPopoverOrderId,
              let order = effectiveOpenOrders.first(where: { $0.id == orderId }) else {
            act.no("direction != 0, let orderId = portfolioState.modifyPopoverOrderId, let order = effectiv...")
            return
        }
        guard let field = PortfolioModifyFieldSpec.spec(for: order).field?.ticketField,
              var ticket = readModifyPopover(for: order)?.ticket else { act.no("let field = PortfolioModifyFieldSpec.spec(for: order).field?.ticketField, var ticket = ..."); return }
        ticket.step(field, direction: direction, isLarge: isShift)
        portfolioState.modifyPriceText = ticket.storedText(for: field)
        notifyT16StateChanged()
    }

    public func nudgeModifyPopoverQuantity(direction: Int, isShift: Bool = false) {
        let act = LoggedAct(log, "nudge-modify-popover-quantity", ["direction": direction, "isShift": isShift]); defer { act.end() }
        guard direction != 0,
              let orderId = portfolioState.modifyPopoverOrderId,
              let order = effectiveOpenOrders.first(where: { $0.id == orderId }) else {
            act.no("direction != 0, let orderId = portfolioState.modifyPopoverOrderId, let order = effectiv...")
            return
        }
        let step = (direction > 0 ? 1 : -1) * (isShift ? 10 : 1)
        let current = Int(portfolioState.modifyQuantityText.replacingOccurrences(of: ",", with: "")) ?? order.totalQuantity.wholeShares
        portfolioState.modifyQuantityText = String(max(1, current + step))
        notifyT16StateChanged()
    }

    /// Validates the `Modify…` popover and transitions into Order Review without transmitting anything to IBKR (`portfolio.js` `modPop`).
    @discardableResult
    public func submitModifyPopoverToReview() -> Bool {
        let act = LoggedAct(log, "submit-modify-popover-to-review"); defer { act.end() }
        guard let orderId = portfolioState.modifyPopoverOrderId,
              let order = effectiveOpenOrders.first(where: { $0.id == orderId && $0.status.isWorking }) else {
            return act.no("let orderId = portfolioState.modifyPopoverOrderId, let order = effectiveOpenOrders.firs...")
        }
        let gate = tradeGate
        guard gate.isAllowed else {
            raiseT16GateAlert(gate)
            return act.no()
        }
        guard canOrderBeModified(order).allowed else { return act.no("canOrderBeModified(order).allowed") }

        guard let typed = readModifyPopover(for: order), typed.note?.isRefusal != true,
              let pending = PortfolioPendingOrderModification.make(orderId: orderId, patch: typed.ticket.patch, isOption: typed.ticket.isOption, localizer: localizer) else {
            return act.no("let typed = readModifyPopover(for: order), typed.note?.isRefusal != true, let pending =...")
        }
        portfolioState.pendingModificationsByOrderId[orderId] = pending
        closeT16PopoverIfMatching(PortfolioModifyPopoverViewModel.popoverId)
        return act.said(openModifyOrderReview(orderId: orderId))
    }

    /// What IBKR turned down today, without the ones that were cleared. IB calls a rejected order finished; one that stays on the
    /// open list as inactive is the same to the person.
    var rejectedOrdersToday: [CompletedOrder] {
        let finished = effectiveCompletedOrders.filter { $0.outcome == .rejected }
        let inactive = effectiveOpenOrders
            .filter { order in order.status == .inactive && !finished.contains { $0.order.id == order.id } }
            .map { CompletedOrder(order: $0, outcome: .rejected, statusText: $0.rejectReason ?? "") }
        return (finished + inactive).filter { !portfolioState.clearedRejectedOrderIds.contains($0.order.id) }
    }

    public func clearRejectedOrder(id: String) {
        let act = LoggedAct(log, "clear-rejected-order", ["id": id]); defer { act.end() }
        portfolioState.clearedRejectedOrderIds.insert(id)
        if selection == .cancelledOrder(id: id) { setSelection(nil) }
        notifyT16StateChanged()
    }

    /// Walks selection across `Portfolio` Gallery tiles in Finder reading order (`Q-Peek.src.html` `PK.walk`).
    @discardableResult
    public func walkPortfolioGallery(direction: GridNavigationDirection, columnsCount: Int = 4) async -> Bool {
        let act = LoggedAct(log, "walk-portfolio-gallery", ["columnsCount": columnsCount]); defer { act.end() }
        let tiles = await portfolioViewModel().gallery.tiles
        let targets = tiles.map(\.selectionTarget), currentIndex = tiles.firstIndex(where: \.isSelected)
        guard !targets.isEmpty else { return act.no("!targets.isEmpty") }
        let cols = max(1, columnsCount)
        let n = targets.count

        let nextIndex: Int
        if let idx = currentIndex {
            switch direction {
            case .right:
                nextIndex = min(n - 1, idx + 1)
            case .left:
                nextIndex = max(0, idx - 1)
            case .down:
                if idx + cols < n {
                    nextIndex = idx + cols
                } else if (idx / cols) < ((n - 1) / cols) {
                    nextIndex = n - 1
                } else {
                    nextIndex = idx
                }
            case .up:
                nextIndex = (idx - cols >= 0) ? (idx - cols) : idx
            }
        } else {
            nextIndex = 0
        }
        setSelection(targets[nextIndex])
        return true
    }

    // MARK: - Internal Portfolio ViewModel Assembly

    internal func currentPortfolioPositionRows() -> [PositionRow] {
        let m = replayEngine.moment
        let now = clock.now
        if let cached = cachedPositionRowsEntry,
           isCurrent(version: cached.version, builtAt: cached.now, now: now),
           cached.isReplaying == replayEngine.isReplaying,
           cached.moment == m {
            return cached.rows
        }
        let positions = effectivePositions
        var relevantSymbols = Set<String>()
        relevantSymbols.reserveCapacity(positions.count + 1)
        relevantSymbols.insert(PortfolioCalculator.benchmarkSymbol)
        for pos in positions {
            relevantSymbols.insert(pos.contract.symbol)
        }
        var quotesBySym: [String: Quote] = [:]
        quotesBySym.reserveCapacity(relevantSymbols.count)
        var betas: [String: Double] = [:]
        betas.reserveCapacity(relevantSymbols.count)
        let benchmark = knownContract(forSymbol: PortfolioCalculator.benchmarkSymbol)
        for sym in relevantSymbols {
            if let q = equityOrIndexQuote(forSymbol: sym) {
                quotesBySym[sym] = q
            }
            if let contract = knownContract(forSymbol: sym), let b = market.beta(of: contract, against: benchmark) {
                betas[sym] = b
            }
        }
        var optionQuotesByCid: [String: Quote] = [:]
        for pos in positions where pos.contract.kind == .option {
            if let q = quote(for: pos.contract) {
                optionQuotesByCid[pos.contract.id] = q
            }
        }
        let refTD = currentReferenceTradeDate()
        var rows = PortfolioCalculator.positionRows(
            positions: positions,
            quotesBySymbol: quotesBySym,
            optionQuotesByContractId: optionQuotesByCid,
            account: replayEngine.isReplaying ? nil : liveAccount,
            netLiquidationOverride: replayEngine.isReplaying
                ? replayEngine.replayedAccount().netLiquidation
                : nil,
            workingOrders: effectiveOpenOrders,
            todaysFills: replayEngine.isReplaying ? nil : liveExecutions,
            betasBySymbol: betas,
            referenceTradeDate: refTD,
            now: momentOnScreen,
            usesStoredValuation: true
        )
        for place in rows.indices {
            rows[place].dilutedCost = dilutedCost(of: rows[place].position)?.cost.map { Double($0.perShare) }
        }
        cachedPositionRowsEntry = (stateVersion, now, replayEngine.isReplaying, m, rows)
        return rows
    }

    internal func currentEffectiveAccountFigures(positionRows: [PositionRow]) -> AccountFigures {
        guard let base = liveAccount else { return AccountHeaderViewModel.figuresBeforeArrival }
        if replayEngine.isReplaying {
            let rp = replayEngine.replayedAccount()
            // What the fills or the prices of the moment do not say is missing, and never the figure of now (`A108`).
            let rowsAreThere = !positionRows.isEmpty || (replayEngine.arePositionsKnown && replayEngine.replayedPositions().isEmpty)
            let stocks = positionRows.filter { !$0.isOption }, options = positionRows.filter(\.isOption)
            var unknown = base.missing.subtracting([.netLiquidation, .dayPnL, .unrealizedPnL, .realizedPnL, .stockValue, .optionValue])
            if !rp.netLiquidation.isFinite { unknown.insert(.netLiquidation) }
            if !rp.dayPnL.isFinite { unknown.insert(.dayPnL) }
            if !rp.realizedPnL.isFinite { unknown.insert(.realizedPnL) }
            if !rowsAreThere || positionRows.contains(where: { $0.unrealizedPnL == nil }) { unknown.insert(.unrealizedPnL) }
            if !rowsAreThere || stocks.contains(where: { $0.marketValue == nil }) { unknown.insert(.stockValue) }
            if !rowsAreThere || options.contains(where: { $0.marketValue == nil }) { unknown.insert(.optionValue) }
            func sum(_ rows: [PositionRow]) -> Double {
                (rows.reduce(0.0) { $0 + ($1.marketValue ?? 0.0) } * 100).rounded() / 100
            }
            let asOfMinute = EasternWallTime(date: replayEngine.moment.timestamp).minuteOfDay
            let summedUnr = positionRows.reduce(0.0) { $0 + ($1.unrealizedPnL ?? 0.0) }
            if let replayed = (log.attempt("build account figures") { try AccountFigures(
                accountId: base.accountId,
                mode: base.mode,
                currency: base.currency,
                netLiquidation: rp.netLiquidation.isFinite ? rp.netLiquidation : 0,
                dayPnL: rp.dayPnL.isFinite ? rp.dayPnL : 0,
                unrealizedPnL: summedUnr,
                realizedPnL: rp.realizedPnL.isFinite ? rp.realizedPnL : 0,
                excessLiquidity: base.excessLiquidity,
                buyingPower: base.buyingPower,
                initialMargin: base.initialMargin,
                maintenanceMargin: base.maintenanceMargin,
                cash: base.cash,
                stockMarketValue: sum(stocks),
                optionMarketValue: sum(options),
                equityWithLoan: base.equityWithLoan,
                availableFunds: base.availableFunds,
                leverage: base.leverage,
                accruedDividends: base.accruedDividends,
                accruedInterest: base.accruedInterest,
                sma: base.sma,
                cushion: base.cushion,
                dayTradesRemaining: base.dayTradesRemaining,
                dayTradesRemainingWindow: base.dayTradesRemainingWindow,
                asOfLabel: KeelFormat.timeOfDay(minute: asOfMinute),
                asOfMinuteET: asOfMinute,
                asOfTimestamp: rp.timestamp,
                lookAhead: nil,
                postExpiration: nil
            ) }) {
                return replayed.marked(missing: unknown, isAccountReady: true)
            }
            return base.marked(missing: Set(AccountFigureId.allCases), isAccountReady: true)
        }
        return AccountProjection.mergingLivePnL(
            snapshot: base,
            livePnL: liveAccountPnL,
            positionRows: positionRows
        )
    }

    internal func currentReferenceTradeDate() -> TradeDate {
        if replayEngine.isReplaying {
            return replayEngine.moment.tradeDate
        }
        return SessionSchedule.usEquities.tradeDate(at: clock.now)
    }

    /// `1:52:07 PM ET` (or chosen clock); the head of a chart and the line over a list are narrow and omit seconds/zone.
    internal func currentLostConnectionClockLabel(withSeconds: Bool = true) -> String? {
        var lost = lastDisconnectedAt
        if case .reconnecting(let lostAt, _) = connectionState { lost = lostAt }
        return lost.map {
            withSeconds
                ? localizer.formattedTimeWithZone(of: $0, seconds: true)
                : localizer.formattedTime(of: $0)
        }
    }

    private func firstLegDisplayPrice(orders: [Order]) -> String {
        guard let first = orders.first else { return "" }
        if let pendingPx = portfolioState.pendingModificationsByOrderId[first.id]?.displayPrice {
            return Self.typedPrice(pendingPx, isOption: first.contract.kind == .option)
        }
        let px = first.relevantStopPrice ?? first.relevantTriggerPrice ?? first.relevantLimitPrice ?? first.relevantPriceCap
        guard let px else { return "" }
        return Self.typedPrice(px, isOption: first.contract.kind == .option)
    }

    /// A price in a field, without the commas of a printed one: what stands there is what is sent when nobody changes it.
    private static func typedPrice(_ price: Double, isOption: Bool) -> String {
        KeelFormat.typedPrice(price, isOption: isOption)
    }

    func canOrderBeModified(_ order: Order) -> (allowed: Bool, reason: String) {
        if !tradeGate.isAllowed {
            return (false, tradeGate.reason)
        }
        if !order.status.isWorking {
            return (false, localizer.string("portfolio.orderNotWorking"))
        }
        if order.status == .pendingCancel || order.status == .preCancelled {
            return (false, phraseBook.cancelling)
        }
        if !order.isPlacedByKeel(clientId: gatewayInfo?.clientId ?? 0) {
            return (false, phraseBook.outsideKeel)
        }
        if OrderWaitingReason.hasChildHold(order.whyHeld) {
            return (false, phraseBook.heldAtIB)
        }
        if order.isUnconfirmed {
            return (false, localizer.string("sent.fact.notModifiable"))
        }
        if order.isCombo {
            return (false, localizer.string("portfolio.comboNotModifiable"))
        }
        if order.hasUnshownCondition {
            return (false, localizer.string("review.fact.errorUnshownCondition"))
        }
        if !order.transmit {
            return (false, localizer.string("review.fact.partialOrder"))
        }
        return (true, "")
    }

    func canOrderBeCancelled(_ order: Order) -> (allowed: Bool, reason: String) {
        if !tradeGate.isAllowed {
            return (false, tradeGate.reason)
        }
        if !order.status.isWorking {
            return (false, localizer.string("portfolio.orderNotWorking"))
        }
        if order.status == .pendingCancel || order.status == .preCancelled {
            return (false, phraseBook.cancelling)
        }
        if !order.isPlacedByKeel(clientId: gatewayInfo?.clientId ?? 0) {
            return (false, phraseBook.outsideKeel)
        }
        if OrderWaitingReason.hasChildHold(order.whyHeld) {
            return (false, phraseBook.heldAtIB)
        }
        return (true, "")
    }

    /// Cancel All also reaches the orders of other programs. One that is held for its entry goes with the entry.
    private func isReachedByCancelAll(_ order: Order) -> Bool {
        tradeGate.isAllowed && order.status.isWorking && order.status != .pendingCancel && order.status != .preCancelled
            && !OrderWaitingReason.hasChildHold(order.whyHeld)
    }

    /// Whether Cancel All would reach an order: one that works and that Keel can cancel.
    var canCancelAnyOrder: Bool { ordersOfCancelAll.contains(where: isReachedByCancelAll) }

    private static let emptyTotalFooterRow = PortfolioPositionsTableRowViewModel(
        id: "total-empty",
        kind: .totalFooter,
        positionId: nil,
        orderId: nil,
        draftKey: nil,
        underlyingSymbol: "",
        symbolTitle: "",
        subtitleName: "",
        isChildOfMultiRowGroup: false,
        isSelected: false,
        isMultiSelected: false,
        isDelayed: false,
        workingOrderChipText: nil,
        workingOrderMoreBadge: nil,
        workingOrderChipTooltip: nil,
        primaryWorkingOrderId: nil,
        cells: [],
        hoverActions: [],
        contextMenuItems: []
    )

    private static let emptyPositionsTab = PortfolioPositionsTabViewModel(
        filters: [],
        headers: [],
        rows: [],
        totalFooterRow: emptyTotalFooterRow,
        selectablePositionIds: [],
        isEmpty: true,
        emptyText: "",
        isSortedByLiveColumn: false,
        isOrderHeldWhilePointing: false,
        topHintText: nil,
        isColumnsButtonEnabled: true,
        columnsButtonDisabledReason: nil,
        hasDefaultColumns: true,
        leavesRoom: false,
        activeColumnDragLabel: nil,
        activeColumnDragDropLineX: nil
    )

    private static let emptyOrdersTab = PortfolioOrdersTabViewModel(
        workingRows: [],
        orderGroups: [],
        doneTodayRows: [],
        symbolFilter: nil,
        isEmpty: true,
        emptyText: "",
        cancellableOrderCount: 0,
        canCancelAll: false,
        cancelAllDisabledReason: nil
    )

    private static let emptyFilledTab = PortfolioFilledTabViewModel(
        daySections: [],
        isEmpty: true,
        emptyText: ""
    )

    private static let emptyCancelledTab = PortfolioCancelledTabViewModel(
        rows: [],
        isEmpty: true,
        provenanceSentence: "",
        emptyText: ""
    )

    private static let closedColumnChooser = PortfolioColumnChooserViewModel(
        isOpen: false,
        shownColumns: [],
        addableGroups: [],
        isDefault: true,
        resetButtonTitle: ""
    )

    private static let closedModifyPopover = PortfolioModifyPopoverViewModel(
        isOpen: false,
        orderId: nil,
        titleText: "",
        detailText: "",
        fieldSpec: nil,
        showsPriceField: false,
        priceFieldLabel: "",
        marketPriceOnlyNote: nil,
        priceInputText: "",
        quantityInputText: "",
        canReviewChange: false,
        disabledReason: nil,
        proposedPatch: nil,
        fieldNote: nil,
        footerLine: ""
    )

    private func buildPortfolioViewModel(onlyVisibleSurfaces: Bool = false) -> PortfolioViewModel {
        let currentTradeDate = currentReferenceTradeDate()
        let fillGroups = shownFillGroups
        viewModelBuildCount &+= 1
        let posRows = currentPortfolioPositionRows()
        updatePositionFlashTracking(rows: posRows)

        let acctVM = buildAccountHeaderViewModel(layout: .row, precomputedPositionRows: posRows)
        let activeScenario = acctVM.whatIf.isOpen ? acctVM.whatIf.scenario : nil

        let workingOrders = effectiveOpenOrders.filter { $0.status.isWorking }
        let rejectedOrders = rejectedOrdersToday

        let cancelledCompleted = effectiveCompletedOrders.filter {
            $0.outcome == .cancelled || $0.outcome == .expired
        }

        let counts: [PortfolioTabId: Int] = [
            .positions: posRows.count,
            .orders: workingOrders.count,
            .filled: fillGroups.reduce(0) { $0 + $1.rows.count },
            .cancelled: cancelledCompleted.count
        ]
        let isPositionsCountKnown = !replayEngine.isReplaying || replayEngine.arePositionsKnown
        let tabs: [PortfolioTabButtonViewModel] = PortfolioTabId.allCases.map { tab in
            let c = counts[tab] ?? 0
            return PortfolioTabButtonViewModel(
                id: tab,
                title: tab.localizedTitle(using: localizer),
                count: c,
                countText: isAccountUnknownWithoutConnection || (tab == .positions && isPortfolioKnown && !isPositionsCountKnown)
                    || c == 0 && isListAwaited(tab) ? KeelFormat.emDash : isPortfolioKnown ? String(c) : "",
                isSelected: portfolioState.activeTab == tab
            )
        }

        let isDisconnected = !connectionState.isConnected && !replayEngine.isReplaying
        let standing = isDisconnected ? nil : standingOfAll(posRows)
        let isFrozen = isDisconnected || standing != nil
        let frozenText = isDisconnected ? frozenLine() : standing.map { localizer.standingMark($0, now: clock.now) }
        let replayBanner: String?
        if replayEngine.isReplaying {
            let m = replayEngine.moment
            if localizer.clock.isDefault {
                let dayLbl = m.calendarDate.label
                if localizer.language == .english {
                    replayBanner = localizer.format("portfolio.replayBanner", dayLbl, KeelFormat.timeOfDay(minute: m.calendarMinuteET))
                } else {
                    let dayNames = WorkspaceDayNames(language: localizer.language)
                    replayBanner = localizer.format(
                        "charts.replayingBanner",
                        dayNames.translated(dayLbl),
                        KeelFormat.timeOfDay(minute: m.calendarMinuteET)
                    )
                }
            } else {
                let localWall = localizer.clock.wallTime(of: m.timestamp)
                let dayLbl = localizer.language == .english
                    ? localWall.date.label
                    : WorkspaceDayNames(language: localizer.language).weekdayAndDate(localWall.date)
                let timeLbl = localizer.formattedTimeWithZone(of: m.timestamp)
                replayBanner = localizer.format(
                    localizer.language == .english ? "time.portfolio.replayBanner" : "time.charts.replayingBanner",
                    dayLbl,
                    timeLbl
                )
            }
        } else {
            replayBanner = nil
        }

        let isListMode = (navigation.portfolioDisplayMode == .list)
        let activeTab = portfolioState.activeTab

        let positionsTab: PortfolioPositionsTabViewModel
        // The gallery shows the filters and the ranges of its tab too.
        if !onlyVisibleSurfaces || activeTab == .positions {
            positionsTab = buildPositionsTab(
                allRows: posRows,
                scenario: activeScenario,
                workingOrders: workingOrders,
                isFrozen: isFrozen
            )
        } else {
            positionsTab = Self.emptyPositionsTab
        }

        let ordersTab: PortfolioOrdersTabViewModel
        if !onlyVisibleSurfaces || activeTab == .orders {
            ordersTab = buildOrdersTab(
                workingOrders: workingOrders,
                rejectedOrders: rejectedOrders,
                todayFillGroups: fillGroups,
                cancelledCompleted: cancelledCompleted,
                currentTradeDate: currentTradeDate
            )
        } else {
            ordersTab = Self.emptyOrdersTab
        }

        let filledTab: PortfolioFilledTabViewModel
        if !onlyVisibleSurfaces || activeTab == .filled {
            filledTab = buildFilledTab(
                fillGroups: fillGroups,
                currentTradeDate: currentTradeDate
            )
        } else {
            filledTab = Self.emptyFilledTab
        }

        let cancelledTab: PortfolioCancelledTabViewModel
        if !onlyVisibleSurfaces || activeTab == .cancelled {
            cancelledTab = buildCancelledTab(cancelledCompleted: cancelledCompleted)
        } else {
            cancelledTab = Self.emptyCancelledTab
        }

        let gallery: PortfolioGalleryViewModel
        if !onlyVisibleSurfaces || !isListMode {
            gallery = buildPortfolioGallery(
                posRows: posRows,
                workingOrders: workingOrders,
                fillGroups: fillGroups,
                cancelledCompleted: cancelledCompleted,
                workingRows: ordersTab.workingRows,
                isFrozen: isFrozen
            )
        } else {
            gallery = PortfolioGalleryViewModel(
                isActive: false,
                activeTab: activeTab,
                tiles: [],
                isEmpty: true,
                emptyText: "",
                footerGuidanceNote: ""
            )
        }

        let columnChooser: PortfolioColumnChooserViewModel
        if !onlyVisibleSurfaces || overlays.popover?.id == PortfolioColumnChooserViewModel.popoverId {
            columnChooser = buildColumnChooser()
        } else {
            columnChooser = Self.closedColumnChooser
        }

        let modifyPopover: PortfolioModifyPopoverViewModel
        if !onlyVisibleSurfaces || overlays.popover?.id == PortfolioModifyPopoverViewModel.popoverId {
            modifyPopover = buildModifyPopover(workingOrders: workingOrders)
        } else {
            modifyPopover = Self.closedModifyPopover
        }

        return PortfolioViewModel(
            displayMode: navigation.portfolioDisplayMode,
            activeTab: portfolioState.activeTab,
            tabs: tabs,
            accountHeader: acctVM,
            isFrozen: isFrozen,
            frozenText: frozenText,
            isReplaying: replayEngine.isReplaying,
            replayBannerText: replayBanner,
            isAccountKnown: isPortfolioKnown,
            isNotConnectedYet: isAccountUnknownWithoutConnection,
            positionsTab: positionsTab,
            ordersTab: ordersTab,
            filledTab: filledTab,
            cancelledTab: cancelledTab,
            gallery: gallery,
            columnChooser: columnChooser,
            modifyPopover: modifyPopover
        )
    }

    /// Milliseconds of the clock, by which a changed price stops flashing.
    internal var flashClock: Int { Int((clock.now.timeIntervalSince1970 * 1_000).rounded()) }

    /// A price that has changed flashes for one second.
    internal func isFlashing(since changedAt: Int?, at now: Int) -> Bool {
        changedAt.map { now - $0 < 1_000 } ?? false
    }

    private func updatePositionFlashTracking(rows: [PositionRow]) {
        guard connectionState.isConnected, !replayEngine.isReplaying else { return }
        let tick = flashClock
        for row in rows {
            guard let last = row.lastPrice else { continue }
            if let q = quote(for: row.contract), q.standstill != nil || q.feedKind.isFrozen {
                portfolioState.lastSeenPriceByPositionId[row.id] = last
                continue
            }
            if let prev = portfolioState.lastSeenPriceByPositionId[row.id], abs(last - prev) >= 1e-9 {
                portfolioState.flashDirectionByPositionId[row.id] = (last > prev) ? 1 : -1
                portfolioState.flashTickByPositionId[row.id] = tick
            }
            portfolioState.lastSeenPriceByPositionId[row.id] = last
        }
    }

    private func buildPositionsTab(
        allRows: [PositionRow],
        scenario: StressScenario?,
        workingOrders: [Order],
        isFrozen: Bool
    ) -> PortfolioPositionsTabViewModel {
        let filters: [PortfolioFilterSegmentViewModel] = [
            PortfolioFilterSegmentViewModel(
                id: PortfolioAssetFilter.all.rawValue,
                title: localizer.string("portfolio.filter.all"),
                isSelected: portfolioState.assetFilter == .all
            ),
            PortfolioFilterSegmentViewModel(
                id: PortfolioAssetFilter.stocks.rawValue,
                title: localizer.string("portfolio.filter.stocks"),
                isSelected: portfolioState.assetFilter == .stocks
            ),
            PortfolioFilterSegmentViewModel(
                id: PortfolioAssetFilter.options.rawValue,
                title: localizer.string("portfolio.filter.options"),
                isSelected: portfolioState.assetFilter == .options
            )
        ]

        let heldGroups = (portfolioState.isPositionsTableHovered && portfolioState.sort?.column.isLive == true)
            ? portfolioState.heldGroupOrder
            : nil
        let projection = PortfolioCalculator.projectPositions(
            rows: allRows,
            filter: portfolioState.assetFilter,
            sort: scenario == nil ? portfolioState.sort : nil,
            heldGroupOrder: scenario == nil ? heldGroups : nil,
            valueOf: columnValue
        )

        let editMode = portfolioState.isInlineEditColumnsVisible && (scenario == nil)
        let sentenceMode = portfolioState.usesSentenceSubrows && (scenario == nil)
        let activeDrag = portfolioState.columnDrag
        let dragSourceCol = (activeDrag?.hasExceededThreshold == true) ? activeDrag?.column : nil

        // A contract reads longer in Chinese: `TSLA`, the month and the day in characters, the strike, the right.
        let contractNameRoom: Double = localizer.language == .english ? 0 : 18

        // Build Headers
        var headers: [PortfolioPositionsHeaderCellViewModel] = []
        if scenario != nil {
            let scenDefs: [(String, PortfolioColumnId?, String, Double, Bool)] = [
                ("sym", .symbol, PortfolioColumnId.symbol.localizedLabel(using: localizer), PortfolioColumnId.symbol.defaultWidth + contractNameRoom, false),
                ("qty", .quantity, PortfolioColumnId.quantity.localizedLabel(using: localizer), PortfolioColumnId.quantity.defaultWidth, true),
                ("last", .last, PortfolioColumnId.last.localizedLabel(using: localizer), PortfolioColumnId.last.defaultWidth, true),
                ("spx", nil, localizer.string("portfolio.col.scenarioPrice"), 112, true),
                ("spnl", nil, localizer.string("portfolio.col.scenarioPnL"), 112, true),
                ("share", nil, localizer.string("portfolio.col.shareOfMove"), 128, true)
            ]
            for (idx, item) in scenDefs.enumerated() {
                headers.append(
                    PortfolioPositionsHeaderCellViewModel(
                        id: "pf-th-\(item.0)",
                        columnId: item.1,
                        editableColumn: nil,
                        label: item.2,
                        width: item.3,
                        isNumeric: item.4,
                        isPinnedFirst: idx == 0,
                        isMovable: false,
                        hasResizeGrip: false,
                        sortDirection: nil,
                        isDragSource: false,
                        tooltip: ""
                    )
                )
            }
        } else {
            let visibleCols = portfolioState.columnLayout.visibleColumns
            for (idx, col) in visibleCols.enumerated() {
                let dir = (portfolioState.sort?.column == col) ? portfolioState.sort?.direction : nil
                let colLabel = col.localizedLabel(using: localizer)
                let tip = col.helpText(using: localizer) ?? localizer.format("portfolio.sortDragColTip", colLabel)
                let hasCustom = portfolioState.columnLayout.customWidths[col] != nil
                headers.append(
                    PortfolioPositionsHeaderCellViewModel(
                        id: "pf-th-\(col.rawValue)",
                        columnId: col,
                        editableColumn: col == .quantity && editMode ? .quantity : nil,
                        label: colLabel,
                        width: portfolioState.columnLayout.width(for: col) + ((col == .symbol && !hasCustom) ? contractNameRoom : 0),
                        hasCustomWidth: hasCustom,
                        isNumeric: col.isNumeric,
                        isPinnedFirst: idx == 0,
                        isMovable: !col.isPinnedFirst,
                        hasResizeGrip: true,
                        sortDirection: dir,
                        isDragSource: dragSourceCol == col,
                        tooltip: tip
                    )
                )
                if editMode && idx == 1 {
                    let editCols: [(PortfolioEditableCellColumn, String)] = [
                        (.entry, localizer.string("portfolio.col.entry")),
                        (.stop, localizer.string("portfolio.col.stop")),
                        (.target, localizer.string("portfolio.col.target"))
                    ]
                    for (eCol, eLabel) in editCols {
                        headers.append(
                            PortfolioPositionsHeaderCellViewModel(
                                id: "pf-th-\(eCol.rawValue)",
                                columnId: nil,
                                editableColumn: eCol,
                                label: eLabel,
                                width: 148,
                                isNumeric: true,
                                isPinnedFirst: false,
                                isMovable: false,
                                hasResizeGrip: false,
                                sortDirection: nil,
                                isDragSource: false,
                                tooltip: ""
                            )
                        )
                    }
                }
            }
        }

        let scenarioRowMap: [String: StressPositionRow]
        if let scenario {
            scenarioRowMap = Dictionary(uniqueKeysWithValues: scenario.rows.map { ($0.id, $0) })
        } else {
            scenarioRowMap = [:]
        }
        /// `nan` when none of the positions could be moved.
        func scenarioSum(_ rows: [PositionRow]) -> Double? {
            guard scenario != nil else { return nil }
            let known = rows.compactMap { scenarioRowMap[$0.id]?.scenarioPnL }
            return known.isEmpty && !rows.isEmpty ? .nan : known.reduce(0.0, +)
        }
        func scenarioNote(_ rows: [PositionRow]) -> String? {
            scenario?.note(for: Set(rows.map(\.id)), localizer: localizer)
        }

        var tableRows: [PortfolioPositionsTableRowViewModel] = []

        // Inline Edit Mode: Top section for open & parked drafts ("Pending: drafts not yet sent")
        if editMode {
            var allDrafts: [(key: String, draft: OrderDraft, isOpen: Bool)] = []
            if let openDraft = activeOrderDraft {
                allDrafts.append((openDraft.contract.id, openDraft, true))
            }
            for key in parkedOrderDraftsByKey.keys.sorted() {
                if let d = parkedOrderDraftsByKey[key] {
                    allDrafts.append((key, d, false))
                }
            }
            if !allDrafts.isEmpty {
                tableRows.append(
                    PortfolioPositionsTableRowViewModel(
                        id: "pf-g-pend",
                        kind: .sectionHeader,
                        positionId: nil,
                        orderId: nil,
                        draftKey: nil,
                        underlyingSymbol: "",
                        symbolTitle: localizer.string("portfolio.pendingDrafts"),
                        subtitleName: "",
                        isChildOfMultiRowGroup: false,
                        isSelected: false,
                        isMultiSelected: false,
                        isDelayed: false,
                        workingOrderChipText: nil,
                        workingOrderMoreBadge: nil,
                        workingOrderChipTooltip: nil,
                        primaryWorkingOrderId: nil,
                        cells: [],
                        hoverActions: [],
                        contextMenuItems: []
                    )
                )
                for item in allDrafts {
                    let d = item.draft
                    let isStopDraft = d.orderType.hasPrefix("STP")
                    let entryPx = d.limitPrice ?? d.stopPrice
                    let draftCells: [PortfolioPositionCellViewModel] = headers.dropFirst().enumerated().map { cIdx, h in
                        let text: String
                        if h.columnId == .quantity {
                            let sign = d.side == .buy ? "+" : KeelFormat.minusSign
                            text = "\(sign)\(KeelFormat.integer(d.quantity))"
                        } else if h.editableColumn == .entry {
                            text = (!isStopDraft && entryPx != nil) ? KeelFormat.price(entryPx ?? 0, isOption: d.isOption) : ""
                        } else if h.editableColumn == .stop {
                            if isStopDraft, let entryPx {
                                text = KeelFormat.price(entryPx, isOption: d.isOption)
                            } else if let bStop = d.bracketStopPrice {
                                text = KeelFormat.price(bStop, isOption: d.isOption)
                            } else {
                                text = ""
                            }
                        } else if h.editableColumn == .target {
                            text = d.bracketTargetPrice.map { KeelFormat.price($0, isOption: d.isOption) } ?? ""
                        } else {
                            text = ""
                        }
                        return PortfolioPositionCellViewModel(
                            id: "dr-\(item.key)-\(cIdx)",
                            columnKey: h.id,
                            text: text,
                            tone: .neutral,
                            colorRole: .neutral,
                            isFrozen: false,
                            flashDirection: 0,
                            isEditable: false,
                            isCellSelected: false,
                            isActivelyEditing: false,
                            editingText: nil,
                            hasPendingChange: false,
                            pendingFromText: nil,
                            pendingToText: nil,
                            extraLegCountBadge: nil,
                            tooltip: nil
                        )
                    }
                    tableRows.append(
                        PortfolioPositionsTableRowViewModel(
                            id: "pf-dr-\(item.key)",
                            kind: .draft,
                            positionId: nil,
                            orderId: nil,
                            draftKey: item.key,
                            underlyingSymbol: d.contract.symbol,
                            symbolTitle: engineText.contractLabel(d.contract),
                            subtitleName: item.isOpen ? localizer.string("portfolio.draft.open") : localizer.string("portfolio.draft.parked"),
                            isChildOfMultiRowGroup: false,
                            isSelected: false,
                            isMultiSelected: false,
                            isDelayed: false,
                            workingOrderChipText: localizer.string("portfolio.draft.chip"),
                            workingOrderMoreBadge: nil,
                            workingOrderChipTooltip: nil,
                            haltedHelp: !isFrozen && isTradingHalted(d.contract) ? localizer.haltedHelp(d.contract.symbol) : nil,
                            primaryWorkingOrderId: nil,
                            cells: draftCells,
                            hoverActions: [
                                PortfolioActionButtonViewModel(
                                    id: "pf-res-\(item.key)",
                                    title: localizer.string("portfolio.draft.resume"),
                                    isEnabled: !item.isOpen,
                                    disabledReason: item.isOpen ? localizer.string("portfolio.draft.alreadyOpen") : nil
                                ),
                                PortfolioActionButtonViewModel(
                                    id: "pf-dis-\(item.key)",
                                    title: localizer.string("portfolio.draft.discard"),
                                    isEnabled: true
                                )
                            ],
                            contextMenuItems: [
                                ContextMenuItemSpec(
                                    id: "resume-\(item.key)",
                                    title: localizer.string("portfolio.draft.resumeDraft"),
                                    isEnabled: !item.isOpen,
                                    disabledReason: item.isOpen ? localizer.string("portfolio.draft.alreadyOpen") : nil
                                ),
                                ContextMenuItemSpec(id: "discard-\(item.key)", title: localizer.string("portfolio.draft.discardDraft"))
                            ]
                        )
                    )
                }
            }
        }

        // Grouped Position Rows & Subtotals
        let nowRef = replayEngine.isReplaying ? replayEngine.moment.timestamp : clock.now
        let tickNow = flashClock
        let todayET = EasternWallTime(date: nowRef).calendarDate
        let localTodayEpochDay = localizer.clock.localEpochDay(of: nowRef)
        let phrases = TradingPhrases(localizer: localizer, now: nowRef)
        let todayYear = EasternWallTime(date: nowRef).calendarDate.year

        struct OptionFamilyKey: Hashable {
            let symbol: String
            let strike: String
            let right: OptionRight
        }
        struct OptionMonthDayKey: Hashable {
            let family: OptionFamilyKey
            let month: Int
            let day: Int
        }
        var familyExpiries: [OptionFamilyKey: Set<String>] = [:]
        var familyNearestYear: [OptionFamilyKey: Int] = [:]
        var monthDayYears: [OptionMonthDayKey: Set<Int>] = [:]
        for group in projection.groups {
            for row in group.rows {
                guard let opt = row.contract.option else { continue }
                let fam = OptionFamilyKey(symbol: row.contract.symbol, strike: opt.strikeLabel, right: opt.right)
                familyExpiries[fam, default: []].insert(opt.expiry)
                if let td = TradeDate(yyyymmdd: opt.expiry) {
                    if let prev = familyNearestYear[fam] {
                        familyNearestYear[fam] = min(prev, td.year)
                    } else {
                        familyNearestYear[fam] = td.year
                    }
                    monthDayYears[OptionMonthDayKey(family: fam, month: td.month, day: td.day), default: []].insert(td.year)
                }
            }
        }

        for group in projection.groups {
            let isMultiGroup = group.rows.count > 1
            for row in group.rows {
                let isSelected = (selection == .position(id: row.id))
                let isMulti = multiSelectedPositionIds.contains(row.id)
                let cells = buildPositionRowCells(
                    row: row,
                    headers: Array(headers.dropFirst()),
                    scenarioRow: scenarioRowMap[row.id],
                    isScenarioMode: scenario != nil,
                    isEditMode: editMode,
                    isFrozen: isFrozen,
                    standing: standingHelp(of: row),
                    tickNow: tickNow,
                    nowRef: nowRef,
                    todayET: todayET,
                    localTodayEpochDay: localTodayEpochDay
                )

                // The stop stands first: whether a position has one is what the eye looks for (A111).
                let rowOrders = row.workingOrders.filter(\.isProtectiveStopOrder) + row.workingOrders.filter { !$0.isProtectiveStopOrder }
                let firstWorking = rowOrders.first
                let showChip = (firstWorking != nil) && !sentenceMode && !editMode
                let chipTitle: String?
                let chipTooltip: String?
                if showChip, let firstWorking {
                    let q = equityOrIndexQuote(forSymbol: row.underlyingSymbol)
                    if localizer.language == .english {
                        let desc = OrderDescriber.describe(firstWorking, context: OrderDescriptionContext(quote: q, now: nowRef, comboName: nameOfStrategy(firstWorking)))
                        chipTitle = desc.title
                        let listWords = rowOrders.map { ord in
                            let d = OrderDescriber.describe(ord, context: OrderDescriptionContext(quote: q, now: nowRef, comboName: nameOfStrategy(ord)))
                            return "\(d.title) \u{00D7} \(KeelFormat.quantity(ord.remainingQuantity))"
                        }.joined(separator: ", ")
                        chipTooltip = localizer.format("portfolio.showWorkingOrdersTip", row.underlyingSymbol, listWords)
                    } else {
                        chipTitle = phrases.title(of: draftForRow(of: firstWorking), quote: q)
                        let listWords = localizer.list(rowOrders.map { ord in
                            let t = phrases.title(of: draftForRow(of: ord), quote: q)
                            return "\(t) \u{00D7} \(KeelFormat.quantity(ord.remainingQuantity))"
                        })
                        chipTooltip = localizer.format("portfolio.showWorkingOrdersTip", row.underlyingSymbol, listWords)
                    }
                } else {
                    chipTitle = nil
                    chipTooltip = nil
                }

                // The word about a sent exercise stands before the working order, whose badge counts orders only.
                let exercise = exerciseTag(of: row.contract, held: row.quantity)

                let gate = currentTradeGate(forSymbol: row.underlyingSymbol)
                let hoverActs: [PortfolioActionButtonViewModel]
                if scenario != nil {
                    hoverActs = []
                } else {
                    let noExit = gate.isAllowed ? partOfAShareReason(row) : gate.reason
                    hoverActs = [
                        PortfolioActionButtonViewModel(
                            id: "pf-add-\(row.id)",
                            title: localizer.string("portfolio.action.addEllipsis"),
                            isEnabled: gate.isAllowed,
                            disabledReason: gate.isAllowed ? nil : gate.reason
                        ),
                        PortfolioActionButtonViewModel(
                            id: "pf-red-\(row.id)",
                            title: localizer.string("portfolio.action.reduceEllipsis"),
                            isEnabled: noExit == nil,
                            disabledReason: noExit
                        ),
                        PortfolioActionButtonViewModel(
                            id: "pf-close-\(row.id)",
                            title: localizer.string("portfolio.action.close"),
                            isEnabled: noExit == nil,
                            disabledReason: noExit
                        ),
                        PortfolioActionButtonViewModel(
                            id: "pf-opt-\(row.id)",
                            title: localizer.string("portfolio.action.options"),
                            isEnabled: true
                        )
                    ]
                }

                let ctxMenu = buildPositionContextMenu(row: row, gate: gate)
                let optionMustKeepDate: Bool
                let optionNeedsYear: Bool
                let optionLine2DateText: String?
                if let opt = row.contract.option {
                    let fam = OptionFamilyKey(symbol: row.contract.symbol, strike: opt.strikeLabel, right: opt.right)
                    let td = TradeDate(yyyymmdd: opt.expiry)
                    let hasSameContractPeer = (familyExpiries[fam]?.count ?? 0) > 1
                    let nearestYear = familyNearestYear[fam] ?? todayYear
                    let isOtherYearThanNearest = td.map { $0.year != nearestYear || $0.year != todayYear } ?? false
                    optionMustKeepDate = hasSameContractPeer || isOtherYearThanNearest
                    optionNeedsYear = td.map { (monthDayYears[OptionMonthDayKey(family: fam, month: $0.month, day: $0.day)]?.count ?? 0) > 1 } ?? false
                    optionLine2DateText = phrases.shortOptionDate(opt.expiry, includeYear: optionNeedsYear)
                } else {
                    optionMustKeepDate = false
                    optionNeedsYear = false
                    optionLine2DateText = nil
                }
                let displaySymbolTitle: String
                if row.isOption && optionNeedsYear {
                    displaySymbolTitle = phrases.contractNameWithYear(row.contract)
                } else if localizer.language == .english || !row.isOption {
                    displaySymbolTitle = row.tableSymbolTitle
                } else {
                    displaySymbolTitle = phrases.contractName(row.contract)
                }

                tableRows.append(
                    PortfolioPositionsTableRowViewModel(
                        id: "pf-p-\(row.id)",
                        kind: .position,
                        positionId: row.id,
                        orderId: nil,
                        draftKey: nil,
                        underlyingSymbol: row.underlyingSymbol,
                        symbolTitle: displaySymbolTitle,
                        subtitleName: row.name,
                        isChildOfMultiRowGroup: isMultiGroup,
                        isSelected: isSelected,
                        isMultiSelected: isMulti,
                        isDelayed: !replayEngine.isReplaying && row.isDelayed,
                        workingOrderChipText: exercise.map { [$0.text, chipTitle].compactMap(\.self).joined(separator: " \u{00B7} ") } ?? chipTitle,
                        workingOrderMoreBadge: (showChip && row.workingOrders.count > 1) ? "+\(row.workingOrders.count - 1)" : nil,
                        workingOrderChipTooltip: exercise.map { [$0.help, chipTooltip].compactMap(\.self).joined(separator: "\n") } ?? chipTooltip,
                        symbolTitleForms: row.isOption ? phrases.contractNameForms(row.contract, includeYear: optionNeedsYear) : [displaySymbolTitle],
                        optionMustKeepDate: optionMustKeepDate,
                        optionLine2DateText: optionLine2DateText,
                        exerciseText: exercise?.text,
                        workingOrderPartText: chipTitle,
                        isAdjusted: row.contract.isAdjustedOption,
                        haltedHelp: !isFrozen && isTradingHalted(row.contract) ? localizer.haltedHelp(row.underlyingSymbol) : nil,
                        primaryWorkingOrderId: firstWorking?.id,
                        cells: cells,
                        hoverActions: hoverActs,
                        contextMenuItems: ctxMenu
                    )
                )

                if sentenceMode {
                    let q = equityOrIndexQuote(forSymbol: row.underlyingSymbol)
                    for ord in row.workingOrders {
                        let desc = OrderDescriber.describe(ord, context: OrderDescriptionContext(quote: q, now: nowRef, comboName: nameOfStrategy(ord)))
                        tableRows.append(
                            PortfolioPositionsTableRowViewModel(
                                id: "pf-s-\(ord.id)",
                                kind: .orderSentenceSubrow,
                                positionId: row.id,
                                orderId: ord.id,
                                draftKey: nil,
                                underlyingSymbol: row.underlyingSymbol,
                                symbolTitle: localizer.language == .english
                                    ? formatShortOrderSentence(ord, description: desc) : orderTitle(ord, description: desc, quote: q),
                                subtitleName: orderSentence(ord, quote: q, now: nowRef),
                                isChildOfMultiRowGroup: true,
                                isSelected: selection == .order(id: ord.id),
                                isMultiSelected: false,
                                isDelayed: false,
                                workingOrderChipText: nil,
                                workingOrderMoreBadge: nil,
                                workingOrderChipTooltip: nil,
                                primaryWorkingOrderId: ord.id,
                                cells: [],
                                hoverActions: [],
                                contextMenuItems: buildWorkingOrderContextMenu(ord)
                            )
                        )
                    }
                }
            }

            if group.showsSubtotalRow {
                let groupScenPnL = scenarioSum(group.rows)
                tableRows.append(
                    buildTotalsRow(
                        id: "pf-sub-\(group.underlyingSymbol)",
                        kind: .groupSubtotal,
                        underlyingSymbol: group.underlyingSymbol,
                        title: localizer.format("portfolio.symbolSubtotal", group.underlyingSymbol),
                        totals: group.subtotal,
                        scenarioPnL: groupScenPnL,
                        scenarioNote: scenarioNote(group.rows),
                        headers: Array(headers.dropFirst()),
                        isFrozen: isFrozen || standingOfAll(group.rows) != nil
                    )
                )
            }
        }

        // Inline Edit Mode: Bottom section for lone working orders on symbols with no position
        if editMode {
            let heldSymbols = Set(allRows.map(\.underlyingSymbol))
            let loneOrders = workingOrders.filter { !heldSymbols.contains($0.contract.symbol) }
            if !loneOrders.isEmpty {
                tableRows.append(
                    PortfolioPositionsTableRowViewModel(
                        id: "pf-g-lone",
                        kind: .sectionHeader,
                        positionId: nil,
                        orderId: nil,
                        draftKey: nil,
                        underlyingSymbol: "",
                        symbolTitle: localizer.string("portfolio.workingNoPosition"),
                        subtitleName: "",
                        isChildOfMultiRowGroup: false,
                        isSelected: false,
                        isMultiSelected: false,
                        isDelayed: false,
                        workingOrderChipText: nil,
                        workingOrderMoreBadge: nil,
                        workingOrderChipTooltip: nil,
                        primaryWorkingOrderId: nil,
                        cells: [],
                        hoverActions: [],
                        contextMenuItems: []
                    )
                )
                for ord in loneOrders {
                    let q = equityOrIndexQuote(forSymbol: ord.contract.symbol)
                    let desc = OrderDescriber.describe(ord, context: OrderDescriptionContext(quote: q, now: nowRef, comboName: nameOfStrategy(ord)))
                    let modCheck = canOrderBeModified(ord)
                    let canCheck = canOrderBeCancelled(ord)
                    let isStopOrd = ord.isProtectiveStopOrder
                    let px = ord.relevantStopPrice ?? ord.relevantTriggerPrice ?? ord.relevantLimitPrice
                    let loneCells: [PortfolioPositionCellViewModel] = headers.dropFirst().enumerated().map { idx, h in
                        let text: String
                        if h.columnId == .quantity {
                            let sign = ord.side == .buy ? "+" : KeelFormat.minusSign
                            text = "\(sign)\(KeelFormat.quantity(ord.totalQuantity))"
                        } else if h.editableColumn == .entry {
                            text = (!isStopOrd && px != nil) ? KeelFormat.price(px ?? 0, isOption: ord.contract.kind == .option) : ""
                        } else if h.editableColumn == .stop {
                            text = (isStopOrd && px != nil) ? KeelFormat.price(px ?? 0, isOption: ord.contract.kind == .option) : ""
                        } else {
                            text = ""
                        }
                        return PortfolioPositionCellViewModel(
                            id: "lone-\(ord.id)-\(idx)",
                            columnKey: h.id,
                            text: text,
                            tone: .neutral,
                            colorRole: .neutral,
                            isFrozen: false,
                            flashDirection: 0,
                            isEditable: false,
                            isCellSelected: false,
                            isActivelyEditing: false,
                            editingText: nil,
                            hasPendingChange: false,
                            pendingFromText: nil,
                            pendingToText: nil,
                            extraLegCountBadge: nil,
                            tooltip: nil
                        )
                    }
                    tableRows.append(
                        PortfolioPositionsTableRowViewModel(
                            id: "pf-w-\(ord.id)",
                            kind: .loneWorkingOrder,
                            positionId: nil,
                            orderId: ord.id,
                            draftKey: nil,
                            underlyingSymbol: ord.contract.symbol,
                            symbolTitle: ord.contract.symbol,
                            subtitleName: orderSentence(ord, quote: q, now: nowRef),
                            isChildOfMultiRowGroup: false,
                            isSelected: selection == .order(id: ord.id),
                            isMultiSelected: false,
                            isDelayed: isOrderDelayed(ord, underlying: q),
                            workingOrderChipText: orderTitle(ord, description: desc, quote: q),
                            workingOrderMoreBadge: nil,
                            workingOrderChipTooltip: nil,
                            haltedHelp: !isFrozen && isTradingHalted(ord.contract) ? localizer.haltedHelp(ord.contract.symbol) : nil,
                            primaryWorkingOrderId: ord.id,
                            cells: loneCells,
                            hoverActions: [
                                PortfolioActionButtonViewModel(
                                    id: "pf-wm-\(ord.id)",
                                    title: localizer.string("portfolio.action.modify"),
                                    isEnabled: modCheck.allowed,
                                    disabledReason: modCheck.allowed ? nil : modCheck.reason
                                ),
                                PortfolioActionButtonViewModel(
                                    id: "pf-wc-\(ord.id)",
                                    title: localizer.string("portfolio.action.cancel"),
                                    isEnabled: canCheck.allowed,
                                    disabledReason: canCheck.allowed ? nil : canCheck.reason
                                )
                            ],
                            contextMenuItems: buildWorkingOrderContextMenu(ord)
                        )
                    )
                }
            }
        }

        let totalScenPnL = scenarioSum(projection.rows)
        let totalTitle = projection.rows.count == 1
            ? localizer.string("portfolio.totalPositionsOne")
            : localizer.format("portfolio.totalPositionsMany", projection.rows.count)
        let totalRow = buildTotalsRow(
            id: "pf-total",
            kind: .totalFooter,
            underlyingSymbol: "",
            title: totalTitle,
            totals: projection.totals,
            scenarioPnL: totalScenPnL,
            scenarioNote: scenarioNote(projection.rows),
            headers: Array(headers.dropFirst()),
            isFrozen: isFrozen
        )

        let emptyText: String
        if allRows.isEmpty {
            emptyText = noPositionsText
        } else if portfolioState.assetFilter == .options {
            emptyText = localizer.string("portfolio.emptyPositionsOptions")
        } else {
            emptyText = localizer.string("portfolio.emptyPositionsStocks")
        }

        // Top Hint: Cell Pencil-Edit hint wins over pointer-hover freeze hint (`portfolio.js` lines 473-474).
        let topHint: String?
        if let activeEdit = portfolioState.activeCellEdit,
           let editedRow = allRows.first(where: { $0.id == activeEdit.positionId }) {
            if activeEdit.column == .quantity {
                topHint = explained(
                    PortfolioViewModel.describeQuantityEdit(
                        currentSignedQuantity: editedRow.quantity,
                        typedText: activeEdit.text
                    ).hintText
                )
            } else {
                topHint = localizer.string("portfolio.cellEditPriceHint")
            }
        } else if projection.isOrderHeldWhilePointing {
            topHint = localizer.string("portfolio.orderHeldHint")
        } else {
            topHint = nil
        }

        return PortfolioPositionsTabViewModel(
            filters: filters,
            headers: headers,
            rows: tableRows,
            totalFooterRow: totalRow,
            selectablePositionIds: projection.rows.map(\.id),
            isEmpty: projection.rows.isEmpty,
            emptyText: emptyText,
            isSortedByLiveColumn: projection.isSortedByLiveColumn,
            isOrderHeldWhilePointing: projection.isOrderHeldWhilePointing,
            topHintText: topHint,
            isColumnsButtonEnabled: scenario == nil,
            columnsButtonDisabledReason: scenario != nil ? localizer.string("portfolio.columnsWhatIfBlocked") : nil,
            hasDefaultColumns: portfolioState.columnLayout.hasDefaultColumns,
            leavesRoom: portfolioState.columnLayout.leavesRoom,
            activeColumnDragLabel: dragSourceCol?.localizedLabel(using: localizer),
            activeColumnDragDropLineX: dragSourceCol != nil ? activeDrag?.dropLineX : nil
        )
    }

    private func buildPositionRowCells(
        row: PositionRow,
        headers: [PortfolioPositionsHeaderCellViewModel],
        scenarioRow: StressPositionRow?,
        isScenarioMode: Bool,
        isEditMode: Bool,
        isFrozen: Bool,
        standing: String?,
        tickNow: Int,
        nowRef: Date,
        todayET: TradeDate,
        localTodayEpochDay: Int
    ) -> [PortfolioPositionCellViewModel] {
        let sources = isScenarioMode ? .none : columnSources(of: row)
        let before = writtenCells[row.id].flatMap {
            $0.localizer == localizer && $0.todayET == todayET && $0.localTodayEpochDay == localTodayEpochDay ? $0 : nil
        }
        var written = WrittenCells(localizer: localizer, todayET: todayET, localTodayEpochDay: localTodayEpochDay)
        let hasPercentColumn = headers.contains { $0.columnId == .unrealizedPercent }
        defer { if !isScenarioMode { writtenCells[row.id] = written } }
        return headers.enumerated().map { idx, header in
            if isScenarioMode {
                let text: String
                var tone: SemanticValueTone = .neutral
                switch header.id {
                case "pf-th-qty":
                    text = textOfHeld(row.quantity, isOption: row.isOption)
                case "pf-th-last":
                    text = row.lastPrice.map { KeelFormat.price($0, isOption: row.isOption) } ?? KeelFormat.emDash
                case "pf-th-spx":
                    text = scenarioRow?.scenarioPrice.map { KeelFormat.price($0, isOption: row.isOption) } ?? KeelFormat.emDash
                case "pf-th-spnl":
                    if let spnl = scenarioRow?.scenarioPnL {
                        text = KeelFormat.signed(spnl, decimals: 2)
                        tone = SemanticValueTone.forSignedNumber(spnl)
                    } else {
                        text = KeelFormat.emDash
                    }
                case "pf-th-share":
                    text = scenarioRow?.shareOfMovePercent.map { "\(KeelFormat.decimal($0, decimals: 1))%" } ?? KeelFormat.emDash
                default:
                    text = KeelFormat.emDash
                }
                return PortfolioPositionCellViewModel(
                    id: "c-\(row.id)-\(idx)",
                    columnKey: header.id,
                    text: text,
                    tone: tone,
                    colorRole: tone.colorRole(riseAndFall: settings.riseAndFall),
                    isFrozen: false,
                    flashDirection: 0,
                    isEditable: false,
                    isCellSelected: false,
                    isActivelyEditing: false,
                    editingText: nil,
                    hasPendingChange: false,
                    pendingFromText: nil,
                    pendingToText: nil,
                    extraLegCountBadge: nil,
                    tooltip: scenarioRow.flatMap { moved in
                        guard ["pf-th-spx", "pf-th-spnl", "pf-th-share"].contains(header.id) else { return nil }
                        return moved.scenarioPnL == nil ? localizer.string("portfolio.whatif.noPrice")
                            : moved.isBetaAssumed ? localizer.string("portfolio.whatif.betaAssumed") : nil
                    }
                )
            }

            if let editCol = header.editableColumn, editCol != .quantity {
                let legOrders: [Order]
                switch editCol {
                case .entry: legOrders = row.workingOrderLegs.entry
                case .stop: legOrders = row.workingOrderLegs.stop
                case .target: legOrders = row.workingOrderLegs.target
                case .quantity: legOrders = []
                }
                let firstOrd = legOrders.first
                let basePx = firstOrd.flatMap { $0.relevantStopPrice ?? $0.relevantTriggerPrice ?? $0.relevantLimitPrice ?? $0.relevantPriceCap }
                let pendPx = firstOrd.flatMap { portfolioState.pendingModificationsByOrderId[$0.id]?.displayPrice }
                let isSelectedCell = (portfolioState.selectedCell == PortfolioSelectedCell(positionId: row.id, column: editCol))
                let isEditingCell = isSelectedCell && (portfolioState.activeCellEdit?.positionId == row.id && portfolioState.activeCellEdit?.column == editCol)
                let tip: String
                if let firstOrd {
                    let q = equityOrIndexQuote(forSymbol: row.underlyingSymbol)
                    let d = OrderDescriber.describe(firstOrd, context: OrderDescriptionContext(quote: q, now: nowRef))
                    let more = legOrders.count > 1 ? localizer.format("portfolio.andMore", KeelFormat.integer(legOrders.count - 1)) : ""
                    tip = "\(orderTitle(firstOrd, description: d, quote: q)) \u{00D7} \(KeelFormat.quantity(firstOrd.remainingQuantity))\(more)"
                } else {
                    tip = localizer.string("portfolio.addOrderTip.\(editCol.rawValue)")
                }
                return PortfolioPositionCellViewModel(
                    id: "c-\(row.id)-\(idx)",
                    columnKey: header.id,
                    text: basePx.map { KeelFormat.price($0, isOption: row.isOption) } ?? "",
                    tone: .neutral,
                    colorRole: .neutral,
                    isFrozen: false,
                    flashDirection: 0,
                    isEditable: true,
                    isCellSelected: isSelectedCell,
                    isActivelyEditing: isEditingCell,
                    editingText: isEditingCell ? portfolioState.activeCellEdit?.text : nil,
                    hasPendingChange: !isEditingCell && (pendPx != nil),
                    pendingFromText: basePx.map { KeelFormat.price($0, isOption: row.isOption) },
                    pendingToText: pendPx.map { KeelFormat.price($0, isOption: row.isOption) },
                    extraLegCountBadge: legOrders.count > 1 ? "+\(legOrders.count - 1)" : nil,
                    tooltip: tip
                )
            }

            let col = header.columnId ?? .last
            var value = row.value(of: col, from: sources)
            // The percentage stands once: in its own column when that one is shown (A248).
            if case .unrealized(let amount, _) = value, hasPercentColumn { value = .unrealized(amount, percent: nil) }
            let known = before?.text(at: written.cells.count, of: col, value)
            let (text, tone) = known.map { ($0.text, $0.tone) }
                ?? columnText(value, isGain: col.isGain, isOption: row.isOption, todayET: todayET, localTodayEpochDay: localTodayEpochDay)
            written.cells.append(.init(column: col, value: value, text: text, tone: tone))
            let isQtyEditable = col == .quantity && !row.isOption && !isScenarioMode
            // Outside the columns for editing a cell is chosen only as long as something is typed into it.
            let isQtyEditing = isQtyEditable && portfolioState.activeCellEdit?.positionId == row.id && portfolioState.activeCellEdit?.column == .quantity
            let isQtySelected = isQtyEditable && (isEditMode || isQtyEditing)
                && portfolioState.selectedCell == PortfolioSelectedCell(positionId: row.id, column: .quantity)
            let flash: Int
            if col == .last, !isFrozen, standing == nil, isFlashing(since: portfolioState.flashTickByPositionId[row.id], at: tickNow) {
                flash = portfolioState.flashDirectionByPositionId[row.id] ?? 0
            } else {
                flash = 0
            }

            return PortfolioPositionCellViewModel(
                id: "c-\(row.id)-\(idx)",
                columnKey: col.rawValue,
                text: text,
                tone: tone,
                colorRole: tone.colorRole(riseAndFall: settings.riseAndFall),
                isFrozen: col.isLive && !text.isEmpty && (isFrozen || standing != nil),
                flashDirection: flash,
                isEditable: isQtyEditable && isEditMode,
                isCellSelected: isQtySelected,
                isActivelyEditing: isQtyEditing,
                editingText: isQtyEditing ? portfolioState.activeCellEdit?.text : nil,
                hasPendingChange: false,
                pendingFromText: nil,
                pendingToText: nil,
                extraLegCountBadge: nil,
                tooltip: isQtyEditable && isEditMode ? localizer.string("portfolio.changeQuantityTip")
                    : col == .dilutedCost && row.dilutedCost == nil ? dilutedCostViewModel(of: row.position)?.reason
                    : col == .earnings && value != .meaningless && value != .missing ? localizer.string("tradeDetail.tip.earnings")
                    : (col == .last && !row.isOption ? localizer.closeHelp(quote(for: row.contract), symbol: row.underlyingSymbol) : nil) ?? (col.isLive ? standing : nil)
            )
        }
    }

    /// `+3 Jan 15 192.5 C`. In Chinese the quantity has its counting word, and a dot stands before the day: `3 1` is read as 31.
    private func galleryName(quantity: String, contract: String) -> String {
        localizer.format("portfolio.gallery.contractsHeld", quantity, contract)
    }

    func buildTotalsRow(
        id: String,
        kind: PortfolioPositionsTableRowViewModel.Kind,
        underlyingSymbol: String,
        title: String,
        totals: PortfolioTotals,
        scenarioPnL: Double?,
        scenarioNote: String? = nil,
        headers: [PortfolioPositionsHeaderCellViewModel],
        isFrozen: Bool
    ) -> PortfolioPositionsTableRowViewModel {
        let words = localizer
        let cells: [PortfolioPositionCellViewModel] = headers.enumerated().map { idx, header in
            var text = ""
            var tone: SemanticValueTone = .neutral
            var freezeCell = false
            var tooltip: String?
            /// Every figure unknown: a dash. Some unknown: the sum of the others, with a mark and the words how many are not in it.
            func complete(_ sum: PortfolioTotals.Sum) {
                guard totals.isKnown(sum) else {
                    (text, tone) = (KeelFormat.emDash, .neutral)
                    return
                }
                guard let missing = totals.missing[sum] else { return }
                text = "* " + text
                tooltip = missing == 1
                    ? words.string("portfolio.sum.oneMissing")
                    : words.format("portfolio.sum.missing", String(missing))
            }
            if header.id == "pf-th-spnl", let scenarioPnL {
                text = KeelFormat.signed(scenarioPnL, decimals: 2)
                tone = scenarioPnL.isFinite ? .forSignedNumber(scenarioPnL) : .neutral
                if let scenarioNote {
                    if scenarioPnL.isFinite { text = "* " + text }
                    tooltip = scenarioNote
                }
            } else if let col = header.columnId {
                switch col {
                case .dayPnL:
                    text = KeelFormat.signed(totals.dayPnL, decimals: 2)
                    tone = .forSignedNumber(totals.dayPnL)
                    complete(.dayPnL)
                    freezeCell = isFrozen
                case .unrealized:
                    text = KeelFormat.signed(totals.unrealizedPnL, decimals: 2)
                    tone = .forSignedNumber(totals.unrealizedPnL)
                    complete(.unrealizedPnL)
                    freezeCell = isFrozen
                case .marketValue:
                    text = KeelFormat.decimal(totals.marketValue, decimals: 2)
                    complete(.marketValue)
                    freezeCell = isFrozen
                case .percentOfNetLiq:
                    text = "\(KeelFormat.decimal(totals.percentOfNetLiquidation, decimals: 1))%"
                    complete(.percentOfNetLiquidation)
                    freezeCell = isFrozen
                case .betaWeightedDelta:
                    text = "\(KeelFormat.decimal(totals.betaWeightedDelta, decimals: 0)) SPY"
                    complete(.betaWeightedDelta)
                    freezeCell = isFrozen
                default:
                    break
                }
            }
            return PortfolioPositionCellViewModel(
                id: "\(id)-c\(idx)",
                columnKey: header.id,
                text: text,
                tone: tone,
                colorRole: tone.colorRole(riseAndFall: settings.riseAndFall),
                isFrozen: freezeCell,
                flashDirection: 0,
                isEditable: false,
                isCellSelected: false,
                isActivelyEditing: false,
                editingText: nil,
                hasPendingChange: false,
                pendingFromText: nil,
                pendingToText: nil,
                extraLegCountBadge: nil,
                tooltip: tooltip
            )
        }
        return PortfolioPositionsTableRowViewModel(
            id: id,
            kind: kind,
            positionId: nil,
            orderId: nil,
            draftKey: nil,
            underlyingSymbol: underlyingSymbol,
            symbolTitle: title,
            subtitleName: "",
            isChildOfMultiRowGroup: false,
            isSelected: false,
            isMultiSelected: false,
            isDelayed: false,
            workingOrderChipText: nil,
            workingOrderMoreBadge: nil,
            workingOrderChipTooltip: nil,
            primaryWorkingOrderId: nil,
            cells: cells,
            hoverActions: [],
            contextMenuItems: []
        )
    }

    // The menus of the page. A row of the table and a tile of the gallery show the same thing with the same menu, so both take it
    // from here; `PortfolioPageViewController.handler` does what the part of the id before the first dash says.

    /// With its key beside it, as in the prototype (`TradeMenuSpecCodec.withShortcut`).
    private func quickLookItems(_ id: String) -> [ContextMenuItemSpec] {
        [ContextMenuItemSpec(id: "key:\(localizer.string("shortcuts.key.space")):ql-\(id)", title: localizer.string("portfolio.menu.quickLook")), menuSeparator(1)]
    }

    private func menuSeparator(_ number: Int) -> ContextMenuItemSpec {
        ContextMenuItemSpec(id: "sep-\(number)", title: "-")
    }

    private func menuItem(
        _ action: String,
        _ id: String,
        _ title: String,
        unless reason: String? = nil
    ) -> ContextMenuItemSpec {
        ContextMenuItemSpec(id: "\(action)-\(id)", title: title, isEnabled: reason == nil, disabledReason: reason)
    }

    /// Why nothing of a holding of less than one share can be sold from here.
    private func partOfAShareReason(_ row: PositionRow) -> String? {
        OrderDescriber.lessThanOneShareText(held: row.quantity, contract: row.contract).map(explained)
    }

    private func buildPositionContextMenu(row: PositionRow, gate: TradeActionGate) -> [ContextMenuItemSpec] {
        let sym = row.underlyingSymbol
        let noTrade = gate.isAllowed ? nil : gate.reason
        var items = quickLookItems(row.id) + [
            menuItem("add", row.id, localizer.string("portfolio.menu.addToPosition"), unless: noTrade),
            menuItem("reduce", row.id, localizer.string("portfolio.menu.reducePosition"), unless: noTrade ?? partOfAShareReason(row)),
            menuItem("close", row.id, localizer.string("portfolio.menu.closePosition"), unless: noTrade ?? partOfAShareReason(row))
        ]
        if row.isOption {
            let short = row.isLong ? nil : localizer.string("review.exercise.short")
            items.append(menuItem("exercise", row.id, localizer.string("portfolio.menu.exercise"), unless: noTrade ?? short))
            if row.isLong { items.append(menuItem("lapse", row.id, localizer.string("portfolio.menu.doNotExercise"), unless: noTrade)) }
        }
        return items + [
            menuSeparator(2),
            menuItem("alert", row.id, localizer.string("portfolio.menu.addAlert")),
            menuSeparator(3),
            menuItem("chart", row.id, localizer.format("portfolio.menu.showSymbolOnChart", sym)),
            menuItem("chain", row.id, localizer.format("portfolio.menu.openSymbolOptionChain", sym)),
            menuItem(
                "orders",
                row.id,
                localizer.format("portfolio.menu.showOrdersForSymbol", sym),
                unless: row.workingOrders.isEmpty ? ordersNotKnownText ?? localizer.format("portfolio.emptyOrdersSymbol", sym) : nil
            ),
            menuSeparator(4),
            menuItem("card", row.id, localizer.string("cards.menu"), unless: cards.refusal(ofPosition: row.id))
        ]
    }

    private func buildWorkingOrderContextMenu(_ order: Order) -> [ContextMenuItemSpec] {
        let mod = canOrderBeModified(order)
        let can = canOrderBeCancelled(order)
        return quickLookItems(order.id) + [
            menuItem("mod", order.id, localizer.string("portfolio.action.modify"), unless: mod.allowed ? nil : mod.reason),
            menuItem(
                "cancel",
                order.id,
                localizer.string("portfolio.alert.cancelOrder") + "\u{2026}",
                unless: can.allowed ? nil : can.reason
            ),
            menuSeparator(2),
            menuItem("alert", order.id, localizer.string("portfolio.menu.addAlert")),
            menuItem("chart", order.id, localizer.string("portfolio.action.showOnChart")),
            menuItem("filter", order.id, localizer.format("portfolio.menu.showOnlySymbol", order.contract.symbol))
        ]
    }

    /// Something that has happened: a fill, a day of fills, an order that ended.
    private func buildRecordContextMenu(id: String, canReplay: Bool) -> [ContextMenuItemSpec] {
        quickLookItems(id) + [
            menuItem(
                "replay",
                id,
                localizer.string("portfolio.action.replayThisMoment"),
                unless: canReplay ? nil : localizer.string("portfolio.menu.noTimeFromIBKR")
            ),
            menuItem("chart", id, localizer.string("portfolio.action.showOnChart"))
        ]
    }

    private func buildFillContextMenu(_ execution: OrderExecution) -> [ContextMenuItemSpec] {
        buildRecordContextMenu(id: execution.id, canReplay: true) + [
            menuSeparator(2),
            menuItem("card", execution.id, localizer.string("cards.menu"), unless: cards.refusal(of: execution))
        ]
    }

    private func buildCancelledOrderContextMenu(_ completed: CompletedOrder) -> [ContextMenuItemSpec] {
        let id = completed.order.id
        let noTrade = !tradeGate.isAllowed ? tradeGate.reason
            : completed.order.isUnknownCombination ? localizer.string("portfolio.menu.legsUnknown") : nil
        return buildRecordContextMenu(id: id, canReplay: completed.completedAt != nil) + [
            menuSeparator(2),
            menuItem("again", id, localizer.string("portfolio.menu.placeAgain"), unless: noTrade)
        ]
    }

    private func buildRejectedOrderContextMenu(_ order: Order) -> [ContextMenuItemSpec] {
        let noTrade = !tradeGate.isAllowed ? tradeGate.reason
            : order.isUnknownCombination ? localizer.string("portfolio.menu.legsUnknown") : nil
        return quickLookItems(order.id) + [
            menuItem(
                "replay",
                order.id,
                localizer.string("portfolio.action.replayThisMoment"),
                unless: localizer.string("portfolio.rejectedBeforeWorked")
            ),
            menuItem("chart", order.id, localizer.string("portfolio.action.showOnChart")),
            menuSeparator(2),
            menuItem("again", order.id, localizer.string("notifications.go.ticketStop"), unless: noTrade),
            menuItem("clear", order.id, localizer.string("portfolio.menu.clearRejectedOrder"))
        ]
    }

    /// The whole order in words, long or short as Settings says (`Order wording`).
    private func orderSentence(_ order: Order, quote: Quote?, now: Date) -> String {
        TradingPhrases(localizer: localizer, now: now)
            .sentence(for: order, quote: quote, schedule: orderSchedule(of: order.contract), now: now, wording: settings.orderWording)
    }

    /// The kind of an order and its price, in the language of the app.
    private func orderTitle(_ order: Order, description: OrderDescription, quote: Quote?) -> String {
        guard localizer.language != .english else { return description.title }
        return TradingPhrases(localizer: localizer, now: clock.now).title(of: draftForRow(of: order), quote: quote)
    }

    /// The order as its row names it: a strategy that only closes what is held says so (A109).
    func draftForRow(of order: Order) -> OrderDraft {
        var draft = OrderTicketViewModel.draft(for: order)
        if order.isCombo { draft.comboName = nameOfStrategy(order) }
        return draft
    }

    /// The order as the bell names it: like its row, beside what this account holds now.
    func draftToTell(of order: Order) -> OrderDraft {
        var draft = OrderTicketViewModel.draft(for: order)
        if order.isCombo, order.accountId == shownAccount { draft.comboName = order.strategyName(beside: livePositions) }
        return draft
    }

    func nameOfStrategy(_ order: Order) -> String? { order.isCombo ? order.strategyName(beside: effectivePositions) : nil }

    private func formatShortOrderSentence(_ order: Order, description: OrderDescription) -> String {
        let upper = order.orderType.uppercased()
        let word: String
        switch upper {
        case "STP": word = " stop"
        case "LMT": word = " limit"
        case "STP LMT": word = " stop limit"
        default: word = " \(PeekPositionKinds.orderTypeWord(order))"
        }
        let px = (upper == "STP LMT" ? order.relevantLimitPrice : nil)
            ?? order.relevantStopPrice ?? order.relevantTriggerPrice ?? order.relevantLimitPrice
        let atClause = px.map { "\(KeelFormat.price($0, isOption: order.contract.kind == .option))\(word)" } ?? "market"
        let distSuffix: String
        if abs(description.distancePercent) >= 0.05 {
            distSuffix = " \u{00B7} \(KeelFormat.decimal(abs(description.distancePercent), decimals: 1))% \(description.distancePercent < 0 ? "below" : "above")"
        } else {
            distSuffix = ""
        }
        return "\(order.side.label) \(KeelFormat.quantity(order.remainingQuantity)) at \(atClause), \(order.tif.rawValue)\(distSuffix)"
    }

    private func buildOrdersTab(
        workingOrders: [Order],
        rejectedOrders: [CompletedOrder],
        todayFillGroups: [TradeDayFillGroup],
        cancelledCompleted: [CompletedOrder],
        currentTradeDate: TradeDate
    ) -> PortfolioOrdersTabViewModel {
        let filterSym = portfolioState.orderSymbolFilter
        let nowRef = replayEngine.isReplaying ? replayEngine.moment.timestamp : clock.now
        let phrases = TradingPhrases(localizer: localizer, now: nowRef)
        let sentenceMode = portfolioState.usesSentenceSubrows
        let ownClientId = gatewayInfo?.clientId ?? 0

        let filteredWorking = workingOrders.filter { filterSym == nil || $0.contract.symbol == filterSym }
        let groups = OrderGroup.group(filteredWorking, now: nowRef)
        var groupRoleByOrderId: [String: (groupId: String, role: OrderGroupRole, stopGap: StopProtectionGapWarning?)] = [:]
        for g in groups where g.isLinkedGroup {
            for m in g.members {
                groupRoleByOrderId[m.order.id] = (g.id, m.role, m.stopGapWarning)
            }
        }

        let workingRows: [PortfolioWorkingOrderRowViewModel] = filteredWorking.map { ord in
            let q = equityOrIndexQuote(forSymbol: ord.contract.symbol)
            let ownQ = ownQuote(of: ord, underlying: q)
            let desc = OrderDescriber.describe(
                ord,
                context: OrderDescriptionContext(quote: ownQ, now: nowRef, schedule: orderSchedule(of: ord.contract), comboName: nameOfStrategy(ord))
            )
            let waiting = ord.waitingReason(now: nowRef)
            let grpInfo = groupRoleByOrderId[ord.id]
            let isOther = !ord.isPlacedByKeel(clientId: ownClientId)
            let modCheck = canOrderBeModified(ord)
            let canCheck = canOrderBeCancelled(ord)
            let isPartial = OrderTally(ord).isInPart
            let progressPct = ord.totalQuantity > 0 ? (Double(ord.filledQuantity) / Double(ord.totalQuantity)) * 100.0 : 0.0
            let qtyText = isPartial
                ? "\(KeelFormat.quantity(ord.filledQuantity)) / \(KeelFormat.quantity(ord.totalQuantity))"
                : KeelFormat.quantity(ord.totalQuantity)

            let titleText: String
            if localizer.language == .english {
                if sentenceMode {
                    titleText = formatShortOrderSentence(ord, description: desc)
                } else {
                    titleText = desc.title
                }
            } else {
                titleText = phrases.title(of: draftForRow(of: ord), quote: ownQ)
            }

            let rawStatusDetail: String
            let isCancelling = ord.status == .pendingCancel || ord.status == .preCancelled
            let excess = isCancelling ? nil : moreThanHeld(by: ord)
            if let stopGap = grpInfo?.stopGap {
                rawStatusDetail = stopGap.text
            } else if let cap = ord.priceCapSentence {
                rawStatusDetail = cap
            } else if let waiting, !desc.stateNote.contains("held at IB until") {
                rawStatusDetail = waiting.text
            } else {
                rawStatusDetail = desc.stateNote
            }
            let statusDetail = excess.flatMap { grpInfo?.stopGap == nil ? localizer.format("standing.moreThanHeld", KeelFormat.quantity($0)) : nil }
                ?? phrases.line(rawStatusDetail)
            let detailLine: String
            if localizer.language == .english, localizer.clock.isDefault {
                detailLine = sentenceMode ? orderSentence(ord, quote: ownQ, now: nowRef) : desc.detail
            } else {
                detailLine = sentenceMode
                    ? orderSentence(ord, quote: ownQ, now: nowRef)
                    : phrases.detail(of: ord)
            }

            return PortfolioWorkingOrderRowViewModel(
                id: "pf-o-\(ord.id)",
                orderId: ord.id,
                underlyingSymbol: ord.contract.symbol,
                instrumentDisplayLabel: localizer.language == .english ? ord.contract.displayLabel : phrases.contractLabel(ord.contract),
                titleText: titleText,
                detailText: detailLine,
                quantityText: qtyText,
                isPartiallyFilled: isPartial,
                fillProgressPercent: progressPct,
                partialFillTooltip: isPartial ? localizer.format("portfolio.partialFillTip", KeelFormat.quantity(ord.filledQuantity), KeelFormat.quantity(ord.totalQuantity)) : nil,
                priceCellText: formatOrderPriceCell(ord, quote: ownQuote(of: ord, underlying: q)),
                distanceText: formatOrderDistanceCell(ord, quote: ownQuote(of: ord, underlying: q)),
                distanceTooltip: desc.distanceText.isEmpty ? nil : phrases.text(desc.distanceText),
                tifText: ord.tif.rawValue,
                hoursBadgeText: desc.hoursMark.isEmpty ? nil : phrases.hoursMark(desc.hoursMark),
                hoursTooltip: phrases.text(desc.hoursText),
                statusLabel: phrases.text(desc.state),
                statusDetailText: statusDetail,
                isStatusWarning: isCancelling || excess != nil || grpInfo?.stopGap != nil,
                isPlacedInAnotherApp: isOther,
                placedInAnotherAppNote: isOther ? phraseBook.outsideKeel : nil,
                groupId: grpInfo?.groupId,
                groupRole: grpInfo?.role,
                waitingReason: waiting,
                stopGapWarning: grpInfo?.stopGap,
                // An order that IBKR is cancelling is not changed any more: the row says that it may still fill.
                pendingModification: isCancelling ? nil : portfolioState.pendingModificationsByOrderId[ord.id],
                isSelected: selection == .order(id: ord.id),
                haltedHelp: isTradingHalted(ord.contract) ? localizer.haltedHelp(ord.contract.symbol) : nil,
                isDelayed: isOrderDelayed(ord, underlying: q),
                actions: [
                    PortfolioActionButtonViewModel(
                        id: "pf-mod-\(ord.id)",
                        title: localizer.string("portfolio.action.modify"),
                        isEnabled: modCheck.allowed,
                        disabledReason: modCheck.allowed ? nil : modCheck.reason
                    ),
                    PortfolioActionButtonViewModel(
                        id: "pf-can-\(ord.id)",
                        title: localizer.string("portfolio.action.cancel"),
                        isEnabled: canCheck.allowed,
                        disabledReason: canCheck.allowed ? nil : canCheck.reason,
                        isDestructive: true
                    )
                ],
                contextMenuItems: buildWorkingOrderContextMenu(ord)
            )
        }

        // Done Today rows (fills + today's cancelled + rejected, newest first)
        struct SortableDoneItem {
            let sortKey: Double
            let vm: PortfolioDoneTodayRowViewModel
        }
        var doneItems: [SortableDoneItem] = []

        // The calendar day, as the tab Filled and the ended orders have it: at 8:00 PM a new trade date begins, and no new day (`A110`).
        let doneDay = TradeDate(easternCalendarDateOf: nowRef)
        for group in todayFillGroups {
            for fillRow in group.rows where TradeDate(easternCalendarDateOf: fillRow.execution.timestamp) == doneDay {
                let ex = fillRow.execution
                guard filterSym == nil || ex.contract.symbol == filterSym else { continue }
                let verb = localizer.string(ex.side == .buy ? "portfolio.bought" : "portfolio.sold")
                let pxStr = KeelFormat.price(ex.price, isOption: ex.contract.kind == .option)
                let qtyStr = KeelFormat.quantity(ex.quantity)
                let inst = localizer.language == .english ? ex.contract.displayLabel : phrases.contractLabel(ex.contract)
                let filledWord = localizer.string("portfolio.filledState")
                doneItems.append(
                    SortableDoneItem(
                        sortKey: ex.timestamp.timeIntervalSince1970,
                        vm: PortfolioDoneTodayRowViewModel(
                            id: "pf-d-\(ex.id)",
                            entityId: ex.id,
                            kind: .fill,
                            underlyingSymbol: ex.contract.symbol,
                            instrumentLabel: inst,
                            titleText: verb,
                            quantityText: qtyStr,
                            priceText: pxStr,
                            summaryLine: localizer.language == .english
                                ? "\(verb) \(qtyStr) \(inst) at \(pxStr)"
                                : "\(verb) \(qtyStr) \(inst) \u{00B7} \(pxStr)",
                            stateLabel: filledWord,
                            stateDetail: "\(filledWord) \u{00B7} \(ex.venue)",
                            timeLabel: localizer.formattedTime(of: ex.timestamp, relativeTo: currentReferenceTradeDate()),
                            happenedAt: ex.timestamp,
                            isRejected: false,
                            isSelected: selection == .fill(id: ex.id),
                            contextMenuItems: buildFillContextMenu(ex)
                        )
                    )
                )
            }
        }

        for comp in cancelledCompleted {
            let ord = comp.order
            guard filterSym == nil || ord.contract.symbol == filterSym else { continue }
            let q = equityOrIndexQuote(forSymbol: ord.contract.symbol)
            let desc = OrderDescriber.describe(ord, context: OrderDescriptionContext(quote: q, now: comp.completedAt ?? nowRef))
            let px = ord.relevantStopPrice ?? ord.relevantTriggerPrice ?? ord.relevantLimitPrice
            let pxStr = px.map { KeelFormat.price($0, isOption: ord.contract.kind == .option) } ?? KeelFormat.emDash
            let tally = OrderTally(ord)
            let qtyStr = tally.quantityText
            let atSuffix = (px == nil) ? "" : localizer.format("portfolio.atPrice", pxStr)
            let compTitle = localizer.language == .english
                ? desc.title
                : phrases.title(of: draftForRow(of: ord), quote: q)
            let compInst = localizer.language == .english ? ord.contract.displayLabel : phrases.contractLabel(ord.contract)
            let compState = localizer.language == .english
                ? comp.endLabel
                : comp.neverArrived ? localizer.string("sent.fact.didNotArrive") : (comp.outcome == .expired ? localizer.string("tradeDetail.activity.expired") : localizer.string("tradeDetail.activity.cancelled"))
            doneItems.append(
                SortableDoneItem(
                    sortKey: (comp.completedAt ?? nowRef).timeIntervalSince1970,
                    vm: PortfolioDoneTodayRowViewModel(
                        id: "pf-d-\(ord.id)",
                        entityId: ord.id,
                        kind: .cancelled,
                        underlyingSymbol: ord.contract.symbol,
                        instrumentLabel: compInst,
                        titleText: compTitle,
                        quantityText: qtyStr,
                        priceText: pxStr,
                        summaryLine: "\(compTitle) \(qtyStr) \(compInst)\(atSuffix)",
                        stateLabel: compState,
                        stateDetail: [comp.displayStatusText.isEmpty ? compState : phrases.reason(comp.displayStatusText), tally.hadFilled(localizer)]
                            .compactMap(\.self).joined(separator: " \u{00B7} "),
                        timeLabel: comp.completedAt.map { localizer.formattedTime(of: $0, relativeTo: currentReferenceTradeDate()) },
                        happenedAt: comp.completedAt,
                        isRejected: false,
                        isSelected: selection == .cancelledOrder(id: ord.id),
                        contextMenuItems: buildCancelledOrderContextMenu(comp)
                    )
                )
            )
        }

        for refused in rejectedOrders where filterSym == nil || refused.order.contract.symbol == filterSym {
            let rej = refused.order
            let q = equityOrIndexQuote(forSymbol: rej.contract.symbol)
            let ownQ = ownQuote(of: rej, underlying: q)
            let desc = OrderDescriber.describe(
                rej,
                context: OrderDescriptionContext(quote: ownQ, now: nowRef, schedule: orderSchedule(of: rej.contract), comboName: nameOfStrategy(rej))
            )
            let px = rej.relevantStopPrice ?? rej.relevantTriggerPrice ?? rej.relevantLimitPrice
            let pxStr: String
            if rej.isCombo, let net = rej.relevantLimitPrice {
                pxStr = KeelFormat.priceDistance(net)
            } else {
                pxStr = px.map { KeelFormat.price($0, isOption: rej.contract.kind == .option) } ?? KeelFormat.emDash
            }
            let qtyStr = KeelFormat.quantity(rej.totalQuantity)
            let words = rej.rejectReason ?? refused.displayStatusText
            let reason = words.isEmpty || words == "Rejected by IBKR"
                ? localizer.string("portfolio.rejectedByIBKR")
                : localizer.format("portfolio.rejectedByIBKRFor", phrases.reason(words.hasSuffix(".") ? String(words.dropLast()) : words))
            let rejTitle = localizer.language == .english
                ? desc.title
                : phrases.title(of: draftForRow(of: rej), quote: ownQ)
            let rejInst = localizer.language == .english ? rej.contract.displayLabel : phrases.contractLabel(rej.contract)
            doneItems.append(
                SortableDoneItem(
                    sortKey: (refused.completedAt ?? nowRef).timeIntervalSince1970,
                    vm: PortfolioDoneTodayRowViewModel(
                        id: "pf-d-\(rej.id)",
                        entityId: rej.id,
                        kind: .rejected,
                        underlyingSymbol: rej.contract.symbol,
                        instrumentLabel: rejInst,
                        titleText: rejTitle,
                        quantityText: qtyStr,
                        priceText: pxStr,
                        summaryLine: "\(rejTitle) \(qtyStr) \(rejInst)" + (px == nil ? "" : localizer.format("portfolio.atPrice", pxStr)),
                        stateLabel: localizer.string("portfolio.rejectedState"),
                        stateDetail: reason,
                        timeLabel: refused.completedAt.map { localizer.formattedTime(of: $0, relativeTo: currentReferenceTradeDate()) },
                        happenedAt: refused.completedAt,
                        isRejected: true,
                        isSelected: selection == .cancelledOrder(id: rej.id),
                        contextMenuItems: buildRejectedOrderContextMenu(rej)
                    )
                )
            )
        }

        let sortedDone = doneItems.sorted { $0.sortKey > $1.sortKey }.map(\.vm)
        // Cancel All acts on the whole account, whatever symbol the list is filtered by. The button and the question count the same orders.
        let allWorkingCount = ordersOfCancelAll.count
        let canCancelAll = canCancelAnyOrder
        let cancelAllReason: String?
        if !tradeGate.isAllowed {
            cancelAllReason = tradeGate.reason
        } else if !canCancelAll {
            // A list that has not come is no list without orders (A114).
            cancelAllReason = workingOrderCount == 0 ? ordersNotKnownText ?? localizer.string("portfolio.cancelAllNone")
                : localizer.string(allWorkingCount == 0 ? "review.cancelAlert.noneOfKeel" : "portfolio.cancelAllNone")
        } else {
            cancelAllReason = nil
        }

        let emptyOrdersText: String
        if let ordersNotKnownText {
            emptyOrdersText = ordersNotKnownText
        } else if let filterSym {
            emptyOrdersText = localizer.format("portfolio.emptyOrdersSymbol", filterSym)
        } else {
            emptyOrdersText = localizer.string("portfolio.emptyOrdersAll")
        }

        return PortfolioOrdersTabViewModel(
            workingRows: workingRows,
            orderGroups: groups,
            doneTodayRows: sortedDone,
            symbolFilter: filterSym,
            isEmpty: workingRows.isEmpty,
            emptyText: emptyOrdersText,
            cancellableOrderCount: allWorkingCount,
            canCancelAll: canCancelAll,
            cancelAllDisabledReason: cancelAllReason,
            caption: workingRows.isEmpty ? nil : ordersOfNowText
        )
    }

    private func formatOrderPriceCell(_ order: Order, quote: Quote?) -> String {
        // The net price of a combination is a difference of prices.
        if order.isCombo, let net = order.relevantLimitPrice { return KeelFormat.priceDistance(net) }
        let upper = order.orderType.uppercased()
        if order.contract.kind == .option, let px = order.relevantLimitPrice ?? order.relevantStopPrice ?? order.relevantTriggerPrice {
            return KeelFormat.price(px, isOption: order.contract.kind == .option)
        }
        switch upper {
        case "STP LMT":
            return order.relevantStopPrice.map { KeelFormat.price($0, isOption: order.contract.kind == .option) } ?? KeelFormat.emDash
        case "LIT", "MIT":
            return order.relevantTriggerPrice.map { KeelFormat.price($0, isOption: order.contract.kind == .option) } ?? KeelFormat.emDash
        case "STP":
            return order.relevantStopPrice.map { KeelFormat.price($0, isOption: order.contract.kind == .option) } ?? KeelFormat.emDash
        case "TRAIL", "TRAIL LIMIT", "TRAIL MIT":
            if let trailStop = order.relevantTrailStopPrice, trailStop > 0 {
                return KeelFormat.price(trailStop, isOption: order.contract.kind == .option)
            }
            if let last = quote?.last, last > 0 {
                let amt: Double
                if let aux = order.auxPrice, aux > 0 {
                    amt = aux
                } else if let pct = order.trailingPercent, pct > 0 {
                    amt = last * pct / 100.0
                } else {
                    amt = 0.0
                }
                if amt > 0 {
                    let addUp = (upper == "TRAIL MIT") ? (order.side != .buy) : (order.side == .buy)
                    let stop = last + (addUp ? amt : -amt)
                    // Below a dollar a share has steps of a hundredth of a cent, also when IB names 0.01 as the smallest step.
                    let isBelowDollar = stop < 1 && order.contract.kind != .option
                    let computed = isBelowDollar
                        ? OrderPriceGrid.snap(stop, increment: 0.0001) : OrderPriceGrid.snap(stop, contract: order.contract)
                    return KeelFormat.price(computed, isOption: order.contract.kind == .option)
                }
            }
            return localizer.string("portfolio.priceCell.trailing")
        case "SNAP MID", "SNAP MKT":
            return localizer.string("portfolio.priceCell.snap")
        case "MIDPRICE":
            if let cap = order.relevantPriceCap {
                return "\(localizer.string("portfolio.priceCell.mid")) \u{2264} \(KeelFormat.price(cap, isOption: order.contract.kind == .option))"
            }
            return localizer.string("portfolio.priceCell.mid")
        case "REL":
            if let cap = order.relevantPriceCap {
                return "\(localizer.string("portfolio.priceCell.rel")) \u{2264} \(KeelFormat.price(cap, isOption: order.contract.kind == .option))"
            }
            return localizer.string("portfolio.priceCell.relative")
        case "MOC":
            return localizer.string("portfolio.priceCell.atClose")
        case "MKT", "MTL":
            return order.tif == .opg ? localizer.string("portfolio.priceCell.atOpen") : localizer.string("portfolio.priceCell.market")
        default:
            if let lmt = order.relevantLimitPrice {
                return KeelFormat.price(lmt, isOption: order.contract.kind == .option)
            }
            return order.tif == .opg ? localizer.string("portfolio.priceCell.atOpen") : localizer.string("portfolio.priceCell.market")
        }
    }

    /// The quote of what the order trades: that of the option itself, not of its stock (`A93`).
    private func ownQuote(of order: Order, underlying: Quote?) -> Quote? {
        order.contract.kind == .option && !order.isCombo ? quote(for: order.contract) : underlying
    }

    /// True when any quote the working order uses comes from a delayed feed (`A231`).
    private func isOrderDelayed(_ order: Order, underlying: Quote?) -> Bool {
        guard !replayEngine.isReplaying else { return false }
        if ownQuote(of: order, underlying: underlying)?.feedKind.isDelayed == true { return true }
        if underlying?.feedKind.isDelayed == true { return true }
        return order.comboLegs.contains { $0.contract.flatMap(quote(for:))?.feedKind.isDelayed == true }
    }

    private func formatOrderDistanceCell(_ order: Order, quote: Quote?) -> String {
        let dash = KeelFormat.emDash
        // `quote` is that of the contract itself; the net price of a combination has none.
        guard !order.isCombo else { return dash }
        let upper = order.orderType.uppercased()
        if ["MKT", "MTL", "MIDPRICE", "REL", "SNAP MID", "SNAP MKT", "MOC"].contains(upper) || (upper == "MKT" && order.tif == .opg) {
            return dash
        }
        if upper.hasPrefix("TRAIL") {
            if let pct = order.trailingPercent, !((order.auxPrice ?? 0) > 0) {
                return localizer.format("portfolio.distTrails", "\(KeelFormat.decimal(pct, decimals: pct.rounded() == pct ? 0 : 2)) %")
            }
            if let amt = order.auxPrice, amt > 0 {
                return localizer.format("portfolio.distTrails", KeelFormat.priceDistance(amt))
            }
            return dash
        }
        let level = order.primaryTriggerLevel ?? order.relevantLimitPrice
        guard let level, let last = quote?.last, last > 0 else { return dash }
        let pct = ((level / last) - 1.0) * 100.0
        return localizer.format(
            pct < 0 ? "portfolio.distBelowLast" : "portfolio.distAboveLast",
            KeelFormat.decimal(abs(pct), decimals: 1)
        )
    }

    private func buildFilledTab(
        fillGroups: [TradeDayFillGroup],
        currentTradeDate: TradeDate
    ) -> PortfolioFilledTabViewModel {
        let nowRef = replayEngine.isReplaying ? replayEngine.moment.timestamp : clock.now
        let phrases = TradingPhrases(localizer: localizer, now: nowRef)
        let dayNames = WorkspaceDayNames(language: localizer.language)
        let sections: [PortfolioFilledDaySectionViewModel] = fillGroups.map { group in
            let rows: [PortfolioFilledRowViewModel] = group.rows.map { row in
                let ex = row.execution
                let sideWord = localizer.string(ex.side == .buy ? "portfolio.bought" : "portfolio.sold")
                let sideTone: SemanticValueTone = ex.side == .buy ? .positive : .negative
                let sessWord = phraseBook.sessionName(row.session)
                let waitingComm = (ex.commission == nil)
                let commText = waitingComm
                    ? localizer.string("portfolio.waitingForIBKR")
                    : KeelFormat.decimal(ex.commission ?? 0.0, decimals: 2)
                let mark: String?
                let markTip: String?
                if ex.isLiquidation {
                    mark = localizer.string("portfolio.liquidated")
                    markTip = localizer.string("portfolio.liquidatedTip")
                } else if ex.pendingPriceRevision {
                    mark = localizer.string("portfolio.priceRevision")
                    markTip = localizer.string("portfolio.priceRevisionTip")
                } else {
                    mark = nil
                    markTip = nil
                }
                let realText = ex.realizedPnL.map { KeelFormat.signed($0, decimals: 2) } ?? ""
                let realTone = SemanticValueTone.forSignedNumber(ex.realizedPnL)

                return PortfolioFilledRowViewModel(
                    id: "pf-f-\(ex.id)",
                    executionId: ex.id,
                    underlyingSymbol: ex.contract.symbol,
                    instrumentLabel: localizer.language == .english ? ex.contract.displayLabel : phrases.contractLabel(ex.contract),
                    timeLabel: {
                        if !localizer.clock.isDefault,
                           ChartDayBlock.of(wallTime: EasternWallTime(date: ex.timestamp), schedule: marketSchedule).isWeekend {
                            let local = localizer.clock.wallTime(of: ex.timestamp)
                            return "\(localizer.shortWeekday(local.date.weekday)) \(localizer.clock.time(minute: local.minuteOfDay))"
                        }
                        return localizer.formattedTime(of: ex.timestamp, relativeTo: group.tradeDate)
                    }(),
                    timeTooltip: row.priorEveningExplanation.map { explained($0, at: ex.timestamp) } ?? localizer.string("portfolio.replayThisMomentTip"),
                    isPriorEveningFill: row.isPriorEveningFill,
                    sideWord: sideWord,
                    sideTone: sideTone,
                    quantityText: KeelFormat.quantity(ex.quantity),
                    priceText: KeelFormat.price(ex.price, isOption: ex.contract.kind == .option),
                    sessionAndVenueText: "\(sessWord) \u{00B7} \(ex.venue)",
                    commissionText: commText,
                    isWaitingForCommission: waitingComm,
                    specialMarkText: mark,
                    specialMarkTooltip: markTip,
                    realizedPnLText: realText,
                    realizedTone: realTone,
                    happenedAt: ex.timestamp,
                    isSelected: selection == .fill(id: ex.id),
                    contextMenuItems: buildFillContextMenu(ex)
                )
            }
            let dayLbl = dayNames.weekendDayHeading(
                for: group.tradeDate,
                at: nowRef,
                schedule: marketSchedule,
                referenceYear: currentTradeDate.year
            ) ?? (localizer.language == .english
                ? group.tradeDate.label(relativeToYear: currentTradeDate.year)
                : phrases.day(group.tradeDate))
            let countLbl = group.rows.count == 1
                ? localizer.string("portfolio.fillsCountOne")
                : localizer.format("portfolio.fillsCountMany", group.rows.count)
            return PortfolioFilledDaySectionViewModel(
                id: group.id,
                tradeDate: group.tradeDate,
                dayLabel: dayLbl,
                fillCountLabel: countLbl,
                commissionSubtotalText: localizer.format("portfolio.commissionSum", KeelFormat.decimal(group.totalCommission, decimals: 2)),
                realizedSubtotalText: localizer.format("portfolio.realizedSum", KeelFormat.signed(group.totalRealizedPnL, decimals: 2)),
                realizedTone: SemanticValueTone.forSignedNumber(group.totalRealizedPnL),
                provenancePillText: phraseBook.todayFromIBKR,
                provenanceTooltip: localizer.clock.isDefault
                    ? localizer.string("portfolio.filledTip")
                    : localizer.format("time.filledTip", localizer.formattedMidnightET(on: currentTradeDate)),
                rows: rows
            )
        }

        return PortfolioFilledTabViewModel(
            daySections: sections,
            isEmpty: sections.isEmpty,
            emptyText: ordersHiddenText ?? localizer.string("portfolio.noFillsToday")
        )
    }

    private func buildCancelledTab(cancelledCompleted: [CompletedOrder]) -> PortfolioCancelledTabViewModel {
        let nowRef = replayEngine.isReplaying ? replayEngine.moment.timestamp : clock.now
        let phrases = TradingPhrases(localizer: localizer, now: nowRef)
        let currentTradeDate = currentReferenceTradeDate()
        let rows: [PortfolioCancelledRowViewModel] = cancelledCompleted.map { comp in
            let ord = comp.order
            let q = equityOrIndexQuote(forSymbol: ord.contract.symbol)
            let desc = OrderDescriber.describe(ord, context: OrderDescriptionContext(quote: q, now: comp.completedAt ?? nowRef))
            let tally = OrderTally(ord)
            let summary = localizer.language == .english
                ? desc.title
                : phrases.title(of: draftForRow(of: ord), quote: q)
            return PortfolioCancelledRowViewModel(
                id: "pf-c-\(ord.id)",
                orderId: ord.id,
                underlyingSymbol: ord.contract.symbol,
                instrumentLabel: localizer.language == .english ? ord.contract.displayLabel : phrases.contractLabel(ord.contract),
                timeLabel: comp.completedAt.map { localizer.formattedTime(of: $0, relativeTo: currentTradeDate) } ?? "",
                orderSummaryText: summary,
                quantityText: tally.quantityText,
                tifText: ord.tif.rawValue,
                reasonText: [phrases.reason(comp.displayStatusText), tally.hadFilled(localizer)].compactMap(\.self).joined(separator: " \u{00B7} "),
                happenedAt: comp.completedAt,
                isSelected: selection == .cancelledOrder(id: ord.id),
                contextMenuItems: buildCancelledOrderContextMenu(comp)
            )
        }
        return PortfolioCancelledTabViewModel(
            rows: rows,
            isEmpty: rows.isEmpty,
            provenanceSentence: phraseBook.cancelledTodayOnly,
            emptyText: ordersHiddenText ?? localizer.string("portfolio.noCancelledToday")
        )
    }

    private func buildColumnChooser() -> PortfolioColumnChooserViewModel {
        let isOpen = overlays.popover?.id == PortfolioColumnChooserViewModel.popoverId
        let visible = portfolioState.columnLayout.visibleColumns
        let shown: [PortfolioColumnChooserRowViewModel] = visible.map { col in
            PortfolioColumnChooserRowViewModel(
                id: col,
                label: col.localizedLabel(using: localizer),
                isPinnedFirst: col.isPinnedFirst,
                canHideAndMove: !col.isPinnedFirst,
                tooltip: col.helpText(using: localizer)
            )
        }
        let groups: [PortfolioColumnChooserGroupViewModel] = PortfolioColumnGroup.allCases.compactMap { group in
            let items = PortfolioColumnId.allCases
                .filter { $0.group == group && !visible.contains($0) }
                .map { PortfolioColumnChooserAddItemViewModel(id: $0, label: $0.localizedLabel(using: localizer), tooltip: $0.helpText(using: localizer)) }
            guard !items.isEmpty else { return nil }
            return PortfolioColumnChooserGroupViewModel(id: group, title: group.localizedTitle(using: localizer), items: items)
        }
        return PortfolioColumnChooserViewModel(
            isOpen: isOpen,
            shownColumns: shown,
            addableGroups: groups,
            isDefault: portfolioState.columnLayout.isDefault,
            resetButtonTitle: localizer.string("portfolio.resetColumns")
        )
    }

    private func buildModifyPopover(workingOrders: [Order]) -> PortfolioModifyPopoverViewModel {
        let isOpen = overlays.popover?.id == PortfolioModifyPopoverViewModel.popoverId
        let targetId = portfolioState.modifyPopoverOrderId ?? overlays.popover?.argument
        guard isOpen,
              let targetId,
              let order = workingOrders.first(where: { $0.id == targetId }) else {
            return PortfolioModifyPopoverViewModel(
                isOpen: false,
                orderId: nil,
                titleText: "",
                detailText: "",
                fieldSpec: nil,
                showsPriceField: false,
                priceFieldLabel: "",
                marketPriceOnlyNote: nil,
                priceInputText: "",
                quantityInputText: "",
                canReviewChange: false,
                disabledReason: nil,
                proposedPatch: nil,
                fieldNote: nil,
                footerLine: localizer.string("portfolio.modifyReviewFooter")
            )
        }

        let q = equityOrIndexQuote(forSymbol: order.contract.symbol)
        let nowRef = replayEngine.isReplaying ? replayEngine.moment.timestamp : clock.now
        let phrases = TradingPhrases(localizer: localizer, now: nowRef)
        let desc = OrderDescriber.describe(order, context: OrderDescriptionContext(quote: q, now: nowRef, comboName: nameOfStrategy(order)))
        let spec = PortfolioModifyFieldSpec.spec(for: order, localizer: localizer)
        let typed = readModifyPopover(for: order)
        let patch = typed?.ticket.patch ?? BrokerOrderPatch()
        let modCheck = canOrderBeModified(order)

        let why: String?
        if !tradeGate.isAllowed {
            why = tradeGate.reason
        } else if !modCheck.allowed {
            why = modCheck.reason
        } else if let note = typed?.note, note.isRefusal {
            why = note.text
        } else if patch.isEmpty {
            if spec.field != nil {
                why = localizer.format(
                    "portfolio.changePriceOrQuantity",
                    localizer.language == .english ? spec.label.lowercased() : spec.label
                )
            } else {
                why = localizer.string("portfolio.changeQuantityFirst")
            }
        } else {
            why = nil
        }

        let modTitle = localizer.language == .english
            ? desc.title
            : phrases.title(of: draftForRow(of: order), quote: q)
        let modDetail = localizer.language == .english && localizer.clock.isDefault
            ? desc.detail
            : phrases.detail(of: order)

        return PortfolioModifyPopoverViewModel(
            isOpen: true,
            orderId: order.id,
            titleText: localizer.format("portfolio.modifyTitle", modTitle),
            detailText: modDetail,
            fieldSpec: spec,
            showsPriceField: spec.field != nil,
            priceFieldLabel: spec.label,
            marketPriceOnlyNote: spec.isQuantityOnly ? localizer.string("portfolio.modifyMarketNote") : nil,
            priceInputText: portfolioState.modifyPriceText,
            quantityInputText: portfolioState.modifyQuantityText,
            canReviewChange: why == nil,
            disabledReason: why,
            proposedPatch: patch.isEmpty ? nil : patch,
            fieldNote: typed?.note,
            footerLine: localizer.string("portfolio.modifyReviewFooter")
        )
    }

    /// What the field says when the popover opens. A price below a dollar, and a trail in percent, can have more than two places.
    private static func openingPriceText(of order: Order) -> String {
        let spec = PortfolioModifyFieldSpec.spec(for: order)
        guard let now = spec.currentValue, spec.field != nil else { return "" }
        return KeelFormat.typedDistance(now).replacingOccurrences(of: ",", with: "")
    }

    /// Reads the popover the way the order window reads its fields: the same words for prices, the same price steps and the same
    /// checks. The note is the first thing that stands against the change, else what was made of the typed price and how far it
    /// is from the market.
    private func readModifyPopover(for order: Order) -> (ticket: OrderTicketViewModel, note: TicketNotice?)? {
        guard let environment = orderTicketEnvironment(for: order.contract) else { return nil }
        var ticket = OrderTicketViewModel(modifying: order, environment: environment)
        let priceField = PortfolioModifyFieldSpec.spec(for: order).field?.ticketField
        // The price that stands there already is IBKR's, whatever its step: only what is typed is brought onto one (`PRF-chinese-1`).
        if let priceField, portfolioState.modifyPriceText != Self.openingPriceText(of: order) {
            ticket.type(portfolioState.modifyPriceText, in: priceField)
        }
        ticket.type(portfolioState.modifyQuantityText, in: .size)
        let isReadable = ticket.commitAll()
        if !isReadable || !ticket.patch.isEmpty, let reason = ticket.reviewDisabledReason {
            return (ticket, TicketNotice(reason, isRefusal: true))
        }
        let read = [priceField, .size].compactMap { $0 }.compactMap { ticket.fieldNotes[$0] }
        let distance = ticket.patch.isEmpty ? "" : priceField.map { ticket.help(for: $0) } ?? ""
        let words = (read + [distance]).filter { !$0.isEmpty }
        if !words.isEmpty { return (ticket, TicketNotice(words.joined(separator: " \u{00B7} "))) }
        return (ticket, ticket.patch.isEmpty ? nil : ticket.footer.notices.first.map { TicketNotice($0.text) })
    }

    /// The next trading days after today, for the day trades IB counts ahead.
    private func upcomingTradingDays(count: Int) -> [TradeDate] {
        let schedule = SessionSchedule.usEquities
        var days: [TradeDate] = []
        var day = currentReferenceTradeDate()
        for _ in 0..<count {
            day = schedule.nextTradingDay(after: day)
            days.append(day)
        }
        return days
    }

    /// The trade date so far, a point for every point of the tile's width; empty until the bars are there, and the tile keeps the place
    /// of its chart. Shows all hours (`A243`).
    private func galleryChart(forSymbol symbol: String) -> [Double] {
        knownContract(forSymbol: symbol).map { smallChart(for: $0, count: 202, extendedHours: true) } ?? []
    }

    private func galleryChartMessage(forSymbol symbol: String) -> String? {
        smallChartMessage(for: knownContract(forSymbol: symbol), extendedHours: true)
    }

    /// Where a trade date begins and ends and what its regular session is, in words, and where in it a moment lies.
    private struct TradeDateSpan {
        let startText: String, endText: String, regularText: String
        let rangeWithZone: String, regularWithZone: String
        let regular: ClosedRange<Double>?
        private let start: Date, length: TimeInterval

        init?(_ tradeDate: TradeDate, phrases: TradingPhrases) {
            let segments = SessionSchedule.usEquities.segments(for: tradeDate)
            guard let first = segments.first, let last = segments.last else { return nil }
            let startDate = first.start.toDate()
            let endDate = last.end.toDate()
            start = startDate
            length = endDate.timeIntervalSince(startDate)
            guard length > 0 else { return nil }
            let loc = phrases.localizer
            let clock = loc.clock
            let startWall = clock.wallTime(of: startDate)
            let endWall = clock.wallTime(of: endDate)
            startText = "\(loc.shortWeekday(startWall.date.weekday)) \(clock.time(minute: startWall.minuteOfDay))"
            endText = endWall.date == tradeDate
                ? clock.time(minute: endWall.minuteOfDay)
                : "\(loc.shortWeekday(endWall.date.weekday)) \(clock.time(minute: endWall.minuteOfDay))"
            rangeWithZone = loc.format("time.range.toZone", startText, endText, loc.clockZoneName)
            let session = segments.first { $0.kind == .regular }
            if let session {
                let rs = session.start.toDate()
                let re = session.end.toDate()
                regularText = clock.span(fromMinute: clock.wallTime(of: rs).minuteOfDay, toMinute: clock.wallTime(of: re).minuteOfDay)
                regularWithZone = clock.spanWithZone(from: rs, to: re, isChinese: loc.isChinese)
            } else {
                regularText = ""
                regularWithZone = ""
            }
            let begin = start, whole = length
            regular = session.map {
                $0.start.toDate().timeIntervalSince(begin) / whole ... $0.end.toDate().timeIntervalSince(begin) / whole
            }
        }

        func place(of moment: Date) -> Double { min(1, max(0, moment.timeIntervalSince(start) / length)) }
    }

    private func galleryDayRange(of quote: Quote?) -> ClosedRange<Double>? {
        guard let low = quote?.low, let high = quote?.high, low.isFinite, high.isFinite, low > 0, high >= low else { return nil }
        return low ... high
    }

    private func galleryChangeText(_ percent: Double?) -> String {
        guard let percent else { return KeelFormat.emDash }
        return "\(percent >= 0 ? "\u{25B2} " : "\u{25BC} ")\(KeelFormat.percent(percent, decimals: 2))"
    }

    private func buildPortfolioGallery(
        posRows: [PositionRow],
        workingOrders: [Order],
        fillGroups: [TradeDayFillGroup],
        cancelledCompleted: [CompletedOrder],
        workingRows: [PortfolioWorkingOrderRowViewModel],
        isFrozen: Bool
    ) -> PortfolioGalleryViewModel {
        let isGallery = (navigation.portfolioDisplayMode == .gallery)
        let tab = portfolioState.activeTab
        let nowRef = replayEngine.isReplaying ? replayEngine.moment.timestamp : clock.now
        let phrases = TradingPhrases(localizer: localizer, now: nowRef)
        var tiles: [PortfolioGalleryTileViewModel] = []

        switch tab {
        case .positions:
            let projection = PortfolioCalculator.projectPositions(
                rows: posRows,
                filter: portfolioState.assetFilter,
                sort: nil,
                heldGroupOrder: nil
            )
            for group in projection.groups {
                let main = group.rows.first(where: { !$0.isOption }) ?? group.rows[0]
                let q = equityOrIndexQuote(forSymbol: group.underlyingSymbol)
                let chgPct = q?.changePercent ?? main.changePercent
                let sparkPts = galleryChart(forSymbol: group.underlyingSymbol)
                let spark = ChartGeometry.spark(values: sparkPts, width: 202, height: main.isOption ? 88 : 62, baseline: q?.previousClose)
                // A percentage says something only where the tile stands for one stock position alone.
                let percent = main.isOption || group.rows.count > 1 ? nil : main.unrealizedPercent
                let knownUnr = group.rows.compactMap(\.unrealizedPnL)
                let combinedUnr = knownUnr.isEmpty ? nil : knownUnr.reduce(0.0, +)
                let groupOrders = group.rows.flatMap(\.workingOrders)
                let hasStop = groupOrders.contains(where: \.isProtectiveStopOrder)
                let isSelected = group.rows.contains { selection == .position(id: $0.id) }
                let sub: String
                if !main.isOption {
                    if localizer.language == .english {
                        sub = "\(KeelFormat.quantity(abs(main.quantity))) \(main.quantity < 0 ? "short" : "shares")"
                    } else {
                        sub = main.quantity < 0
                            ? localizer.format("portfolio.shortQty", KeelFormat.quantity(abs(main.quantity)))
                            : "\(localizer.string("peek.word.held")) \(KeelFormat.quantity(abs(main.quantity)))"
                    }
                } else {
                    let optPart = localizer.language == .english
                        ? main.label.replacingOccurrences(of: "\(group.underlyingSymbol) ", with: "")
                        : phrases.contractLabel(main.contract).replacingOccurrences(of: "\(group.underlyingSymbol) ", with: "")
                    let sidePrefix = localizer.language == .english
                        ? (main.quantity < 0 ? localizer.string("portfolio.shortPrefix") : localizer.string("portfolio.longPrefix")) + KeelFormat.quantity(abs(main.quantity))
                        : textOfHeld(main.quantity, isOption: main.isOption)
                    sub = galleryName(quantity: sidePrefix, contract: optPart)
                }

                let levels = groupOrders.filter { $0.contract.kind != .option }.compactMap { ord in
                    (ord.primaryTriggerLevel ?? ord.relevantLimitPrice).map {
                        PortfolioGalleryLevelStrip.OrderLevel(price: $0, isStop: ord.isProtectiveStopOrder)
                    }
                }
                var lines: [PortfolioGalleryTileLineViewModel] = []
                for ord in groupOrders {
                    let desc = OrderDescriber.describe(ord, context: OrderDescriptionContext(quote: q, now: nowRef, comboName: nameOfStrategy(ord)))
                    let ordTitle = localizer.language == .english
                        ? desc.title
                        : phrases.title(of: draftForRow(of: ord), quote: q)
                    let ordSent = orderSentence(ord, quote: q, now: nowRef)
                    lines.append(
                        PortfolioGalleryTileLineViewModel(
                            id: "pk-to-\(ord.id)",
                            timePrefix: nil,
                            text: "\(ordTitle) \u{00D7} \(KeelFormat.quantity(ord.remainingQuantity))",
                            rightValueText: nil,
                            tone: .neutral,
                            hasOrderMarker: true,
                            isStopMarker: ord.isProtectiveStopOrder,
                            tooltip: "\(ordSent). \(phrases.text(desc.state))."
                        )
                    )
                }
                for extra in group.rows where extra.id != main.id {
                    let optPart = localizer.language == .english
                        ? extra.label.replacingOccurrences(of: "\(group.underlyingSymbol) ", with: "")
                        : phrases.contractName(extra.contract).replacingOccurrences(of: "\(group.underlyingSymbol) ", with: "")
                    let sidePrefix = localizer.language == .english
                        ? (extra.quantity < 0 ? localizer.string("portfolio.shortPrefix") : localizer.string("portfolio.longPrefix")) + KeelFormat.quantity(abs(extra.quantity))
                        // Below its stock a bought option needs no word for "held", and the line has little room.
                        : extra.isOption && extra.quantity > 0 ? KeelFormat.quantity(extra.quantity) : textOfHeld(extra.quantity, isOption: extra.isOption)
                    let legName = galleryName(quantity: sidePrefix, contract: optPart)
                    let unr = extra.unrealizedPnL
                    lines.append(
                        PortfolioGalleryTileLineViewModel(
                            id: "pk-tp-\(extra.id)",
                            timePrefix: nil,
                            text: legName,
                            rightValueText: KeelFormat.signed(unr, decimals: 2),
                            tone: .forSignedNumber(unr),
                            hasOrderMarker: false,
                            isStopMarker: false,
                            tooltip: localizer.format("portfolio.gallery.tipLeg", extra.name, KeelFormat.signed(unr, decimals: 2))
                        )
                    )
                }

                let tileFrozen = isFrozen || standingOfAll(group.rows) != nil
                tiles.append(
                    PortfolioGalleryTileViewModel(
                        id: "pk-t-\(main.id)",
                        kind: .underlyingPosition,
                        selectionTarget: .position(id: main.id),
                        underlyingSymbol: group.underlyingSymbol,
                        titleText: group.underlyingSymbol,
                        headerRightText: q?.shownPrice.map { KeelFormat.price($0) } ?? (main.lastPrice.map { KeelFormat.price($0, isOption: main.isOption) } ?? KeelFormat.emDash),
                        changeText: localizer.closeInPlaceOfChange(q) ?? galleryChangeText(chgPct),
                        changeTone: .forSignedNumber(chgPct),
                        sideBadgeText: nil,
                        sideTone: .neutral,
                        subtitleText: sub,
                        statusOrPnLText: KeelFormat.signed(combinedUnr, decimals: 2) + (percent.map { " \(KeelFormat.percent($0))" } ?? ""),
                        statusOrPnLTone: .forSignedNumber(combinedUnr),
                        sentenceText: nil,
                        sparkline: spark,
                        dashedOrderLevelY: nil,
                        hasNoProtectiveStopWarning: !main.isOption && !hasStop && (areOrdersKnown || replayEngine.isReplaying),
                        averageCostLabel: !main.isOption ? KeelFormat.price(main.averagePrice) : nil,
                        lines: lines,
                        footerLeftText: nil,
                        footerRightText: nil,
                        isFrozen: tileFrozen,
                        isSelected: isSelected,
                        happenedAt: nil,
                        contextMenuItems: buildPositionContextMenu(row: main, gate: currentTradeGate(forSymbol: group.underlyingSymbol)),
                        levels: main.isOption ? nil : PortfolioGalleryLevelStrip(
                            dayRange: galleryDayRange(of: q), average: main.averagePrice, last: q?.last ?? main.lastPrice, orders: levels
                        ),
                        chartMessage: sparkPts.isEmpty ? galleryChartMessage(forSymbol: group.underlyingSymbol) : nil,
                        haltedHelp: !tileFrozen && isTradingHalted(main.contract) ? localizer.haltedHelp(group.underlyingSymbol) : nil,
                        isDelayed: !replayEngine.isReplaying && (group.rows.contains(where: \.isDelayed) || q?.feedKind.isDelayed == true || market.hasLateCandles(main.contract)),
                        help: PortfolioGalleryTileHelp(
                            title: knownContract(forSymbol: group.underlyingSymbol)?.name ?? (main.isOption ? nil : main.name),
                            value: group.rows.count > 1
                                ? localizer.format("portfolio.gallery.tipUnrealizedAll", group.underlyingSymbol)
                                : localizer.string("portfolio.gallery.tipUnrealized"),
                            strip: main.isOption ? nil
                                : localizer.string(levels.isEmpty ? "portfolio.gallery.tipStrip" : "portfolio.gallery.tipStripOrders")
                        )
                    )
                )
            }

        case .orders:
            let filterSym = portfolioState.orderSymbolFilter
            for ord in workingOrders where filterSym == nil || ord.contract.symbol == filterSym {
                let q = equityOrIndexQuote(forSymbol: ord.contract.symbol)
                let desc = OrderDescriber.describe(ord, context: OrderDescriptionContext(quote: q, now: nowRef, comboName: nameOfStrategy(ord)))
                let chgPct = q?.changePercent
                let lvlPx = ord.contract.kind == .option ? nil : (ord.primaryTriggerLevel ?? ord.relevantLimitPrice)
                let sparkPts = galleryChart(forSymbol: ord.contract.symbol)
                let hasChart = !sparkPts.isEmpty
                let spark = ChartGeometry.spark(
                    values: sparkPts, width: 202, height: 60, baseline: q?.previousClose, level: hasChart ? lvlPx : nil
                )
                let dist = formatOrderDistanceCell(ord, quote: ownQuote(of: ord, underlying: q))
                let sideBadge = localizer.string(ord.side == .buy ? "trade.buy" : "trade.sell")
                let subDetail = phrases.tileDetail(of: ord, quote: q)
                let stateTxt = phrases.text(desc.state)
                let sentTip = orderSentence(ord, quote: q, now: nowRef)
                let levelWord = (localizer.language == .english && !desc.tileFootLabel.isEmpty)
                    ? desc.tileFootLabel
                    : formatOrderPriceCell(ord, quote: ownQuote(of: ord, underlying: q))
                let levelTip = dist == KeelFormat.emDash ? levelWord
                    : "\(levelWord): \(dist)\(ownQuote(of: ord, underlying: q)?.last.map { " (\(KeelFormat.price($0, isOption: ord.contract.kind == .option)))" } ?? "")"
                let workingRow = workingRows.first { $0.orderId == ord.id }

                let tileFrozen = isFrozen || !replayEngine.isReplaying && q?.standstill != nil
                tiles.append(
                    PortfolioGalleryTileViewModel(
                        id: "pk-t-\(ord.id)",
                        kind: .workingOrder,
                        selectionTarget: .order(id: ord.id),
                        underlyingSymbol: ord.contract.symbol,
                        titleText: ord.contract.symbol,
                        headerRightText: q?.shownPrice.map { KeelFormat.price($0) } ?? KeelFormat.emDash,
                        changeText: localizer.closeInPlaceOfChange(q) ?? galleryChangeText(chgPct),
                        changeTone: .forSignedNumber(chgPct),
                        sideBadgeText: sideBadge,
                        sideTone: ord.side == .buy ? .positive : .negative,
                        subtitleText: subDetail,
                        statusOrPnLText: stateTxt,
                        statusOrPnLTone: (ord.status == .pendingCancel || ord.status == .preCancelled) ? .warning : .neutral,
                        sentenceText: nil,
                        sparkline: spark,
                        dashedOrderLevelY: spark.levelY,
                        hasNoProtectiveStopWarning: false,
                        averageCostLabel: nil,
                        lines: [
                            PortfolioGalleryTileLineViewModel(
                                id: "pk-t-\(ord.id)-px",
                                timePrefix: nil,
                                text: levelWord,
                                rightValueText: dist == KeelFormat.emDash ? nil : dist,
                                tone: .neutral,
                                hasOrderMarker: lvlPx != nil,
                                isStopMarker: ord.isProtectiveStopOrder,
                                tooltip: levelTip
                            )
                        ],
                        footerLeftText: "\(phrases.timeInForceText(of: ord, schedule: ord.contract.sessionSchedule())) \u{00B7} \(phrases.text(desc.hoursText))",
                        footerRightText: nil,
                        isFrozen: tileFrozen,
                        isSelected: selection == .order(id: ord.id),
                        happenedAt: nil,
                        contextMenuItems: buildWorkingOrderContextMenu(ord),
                        chartMessage: hasChart ? nil : galleryChartMessage(forSymbol: ord.contract.symbol),
                        haltedHelp: !tileFrozen && isTradingHalted(ord.contract) ? localizer.haltedHelp(ord.contract.symbol) : nil,
                        isDelayed: isOrderDelayed(ord, underlying: q),
                        help: PortfolioGalleryTileHelp(
                            title: knownContract(forSymbol: ord.contract.symbol)?.name,
                            subtitle: sentTip,
                            value: workingRow?.statusDetailText,
                            chart: hasChart && lvlPx != nil ? localizer.format("portfolio.gallery.tipOrderLine", ord.contract.symbol, levelWord) : nil,
                            footer: workingRow?.hoursTooltip
                        )
                    )
                )
            }

        case .filled:
            let refYear = currentReferenceTradeDate().year
            for group in fillGroups where !group.rows.isEmpty {
                let dayId = "d-\(group.id)"
                let span = TradeDateSpan(group.tradeDate, phrases: phrases)
                let isSelected: Bool = {
                    if selection == .tradeDay(id: dayId) { return true }
                    if case .fill(let fid) = selection {
                        return group.rows.contains(where: { $0.id == fid })
                    }
                    return false
                }()
                var lines: [PortfolioGalleryTileLineViewModel] = group.rows.prefix(5).map { r in
                    let ex = r.execution
                    let sign = ex.side == .buy ? "+" : KeelFormat.minusSign
                    let price = KeelFormat.price(ex.price, isOption: ex.contract.kind == .option)
                    let name = localizer.language == .english ? ex.contract.displayLabel : phrases.contractLabel(ex.contract)
                    let wall = EasternWallTime(date: ex.timestamp)
                    let tip: String
                    if localizer.clock.isDefault {
                        tip = localizer.format(
                            ex.side == .buy ? "portfolio.gallery.tipBought" : "portfolio.gallery.tipSold",
                            KeelFormat.quantity(ex.quantity), name, price, localizer.language == .english
                                ? "\(phrases.shortDay(wall.calendarDate)), \(wall.timeLabel)" : phrases.term("\(wall.calendarDate.shortLabel) \(wall.timeLabel) ET")
                        )
                    } else {
                        tip = localizer.format(
                            ex.side == .buy ? "time.portfolio.gallery.tipBought" : "time.portfolio.gallery.tipSold",
                            KeelFormat.quantity(ex.quantity), name, price,
                            localizer.formattedDateAndTime(of: ex.timestamp, includeWeekday: false, includeZone: true)
                        )
                    }
                    return PortfolioGalleryTileLineViewModel(
                        id: "pk-tf-\(ex.id)",
                        timePrefix: localizer.formattedTime(of: ex.timestamp, relativeTo: group.tradeDate),
                        text: "\(sign)\(KeelFormat.quantity(ex.quantity)) \(ex.contract.symbol)",
                        rightValueText: price,
                        tone: ex.side == .buy ? .positive : .negative,
                        hasOrderMarker: false,
                        isStopMarker: false,
                        tooltip: tip,
                        dayPlace: span?.place(of: ex.timestamp),
                        isSelected: selection == .fill(id: ex.id)
                    )
                }
                if group.rows.count > 5 {
                    let rem = group.rows.count - 5
                    lines.append(
                        PortfolioGalleryTileLineViewModel(
                            id: "\(dayId)-more",
                            timePrefix: nil,
                            text: localizer.format(rem == 1 ? "portfolio.moreFillsOne" : "portfolio.moreFillsMany", KeelFormat.integer(rem)),
                            rightValueText: nil,
                            tone: .neutral,
                            hasOrderMarker: false,
                            isStopMarker: false,
                            tooltip: localizer.string("portfolio.gallery.tipMoreFills")
                        )
                    )
                }
                let dayLbl = localizer.language == .english
                    ? group.tradeDate.label(relativeToYear: refYear)
                    : phrases.day(group.tradeDate)
                let countLbl = group.rows.count == 1
                    ? localizer.string("portfolio.fillsCountOne")
                    : localizer.format("portfolio.fillsCountMany", group.rows.count)
                tiles.append(
                    PortfolioGalleryTileViewModel(
                        id: "pk-t-\(dayId)",
                        kind: .fillTradeDay,
                        selectionTarget: .tradeDay(id: dayId),
                        underlyingSymbol: group.rows[0].execution.contract.symbol,
                        titleText: dayLbl,
                        headerRightText: countLbl,
                        changeText: nil,
                        changeTone: .neutral,
                        sideBadgeText: group.hasRealizedPnL ? localizer.string("portfolio.realizedWord") : nil,
                        sideTone: .neutral,
                        subtitleText: group.hasRealizedPnL ? KeelFormat.signed(group.totalRealizedPnL, decimals: 2) : localizer.string("portfolio.noRealizedPnL"),
                        statusOrPnLText: localizer.timesInZoneNote,
                        statusOrPnLTone: .neutral,
                        sentenceText: nil,
                        sparkline: nil,
                        dashedOrderLevelY: nil,
                        hasNoProtectiveStopWarning: false,
                        averageCostLabel: nil,
                        lines: lines,
                        footerLeftText: localizer.string("phrase.ibGateway"),
                        footerRightText: localizer.format("portfolio.commissionSum", KeelFormat.decimal(group.totalCommission, decimals: 2)),
                        isFrozen: false,
                        isSelected: isSelected,
                        happenedAt: group.rows[0].execution.timestamp,
                        contextMenuItems: buildRecordContextMenu(id: dayId, canReplay: true),
                        regularSpan: span?.regular,
                        help: PortfolioGalleryTileHelp(
                            title: span.map {
                                localizer.clock.isDefault
                                    ? localizer.format("portfolio.gallery.tipTradeDate", dayLbl, $0.startText, $0.endText)
                                    : localizer.format("time.portfolio.gallery.tipTradeDate", dayLbl, $0.rangeWithZone)
                            },
                            subtitle: localizer.string(group.hasRealizedPnL ? "portfolio.gallery.tipRealized" : "portfolio.gallery.tipNoRealized"),
                            value: localizer.galleryFillTimesTip,
                            strip: span.map {
                                localizer.clock.isDefault
                                    ? localizer.format("portfolio.gallery.tipDayStrip", $0.startText, $0.endText, $0.regularText)
                                    : localizer.format("time.portfolio.gallery.tipDayStrip", $0.rangeWithZone, $0.regularWithZone)
                            },
                            footer: localizer.string("portfolio.gallery.tipSource")
                        )
                    )
                )
            }

        case .cancelled:
            for comp in cancelledCompleted {
                let ord = comp.order
                let q = equityOrIndexQuote(forSymbol: ord.contract.symbol)
                let whenText: String
                if let completedAt = comp.completedAt {
                    if localizer.clock.isDefault {
                        let wall = EasternWallTime(date: completedAt)
                        whenText = localizer.format("portfolio.dayAndTimeET", "\(phrases.shortDay(wall.calendarDate))", "\(wall.timeLabel)")
                    } else {
                        whenText = localizer.formattedDateAndTime(of: completedAt, includeWeekday: false, includeZone: true)
                    }
                } else {
                    whenText = ""
                }
                let sent = orderSentence(ord, quote: q, now: comp.completedAt ?? nowRef)
                tiles.append(
                    PortfolioGalleryTileViewModel(
                        id: "pk-t-\(ord.id)",
                        kind: .cancelledOrder,
                        selectionTarget: .cancelledOrder(id: ord.id),
                        underlyingSymbol: ord.contract.symbol,
                        titleText: ord.contract.symbol,
                        headerRightText: whenText,
                        changeText: nil,
                        changeTone: .neutral,
                        sideBadgeText: nil,
                        sideTone: .neutral,
                        subtitleText: "",
                        statusOrPnLText: "",
                        statusOrPnLTone: .neutral,
                        sentenceText: sent,
                        sparkline: nil,
                        dashedOrderLevelY: nil,
                        hasNoProtectiveStopWarning: false,
                        averageCostLabel: nil,
                        lines: [
                            PortfolioGalleryTileLineViewModel(
                                id: "pk-t-\(ord.id)-why",
                                timePrefix: nil,
                                text: comp.displayStatusText.isEmpty ? localizer.string("portfolio.noReasonFromIBKR") : phrases.reason(comp.displayStatusText),
                                rightValueText: nil,
                                tone: .neutral,
                                hasOrderMarker: false,
                                isStopMarker: false,
                                tooltip: comp.displayStatusText.isEmpty ? nil : phrases.reason(comp.displayStatusText)
                            )
                        ],
                        footerLeftText: localizer.string("phrase.ibGateway"),
                        footerRightText: nil,
                        isFrozen: false,
                        isSelected: selection == .cancelledOrder(id: ord.id),
                        happenedAt: comp.completedAt,
                        contextMenuItems: buildCancelledOrderContextMenu(comp),
                        help: PortfolioGalleryTileHelp(
                            title: knownContract(forSymbol: ord.contract.symbol)?.name,
                            headerRight: whenText.isEmpty ? nil : localizer.format("portfolio.gallery.tipEnded", whenText),
                            footer: localizer.string("portfolio.gallery.tipSource")
                        )
                    )
                )
            }

        }

        let note: String
        switch tab {
        case .positions: note = localizer.string("portfolio.galleryHintPositions")
        case .orders, .cancelled: note = localizer.string("portfolio.galleryHintOrders")
        case .filled: note = localizer.string("portfolio.galleryHintFilled")
        }

        let emptyText: String
        switch tab {
        case .positions:
            if posRows.isEmpty {
                emptyText = noPositionsText
            } else if portfolioState.assetFilter == .options {
                emptyText = localizer.string("portfolio.emptyPositionsOptions")
            } else {
                emptyText = localizer.string("portfolio.emptyPositionsStocks")
            }
        case .orders:
            emptyText = ordersNotKnownText ?? localizer.string("portfolio.emptyOrdersShort")
        case .filled:
            emptyText = ordersHiddenText ?? localizer.string("portfolio.noFillsToday")
        case .cancelled:
            emptyText = ordersHiddenText ?? localizer.string("portfolio.emptyCancelled")
        }

        return PortfolioGalleryViewModel(
            isActive: isGallery,
            activeTab: tab,
            tiles: tiles,
            isEmpty: tiles.isEmpty,
            emptyText: emptyText,
            footerGuidanceNote: note
        )
    }

    // MARK: - A02 Synchronous Portfolio Projection & Cancel Alert Presentation

    /// What of `PortfolioViewModel` can be seen now.
    public func portfolioViewModelImmediate() -> PortfolioViewModel {
        buildPortfolioViewModel(onlyVisibleSurfaces: true)
    }

    /// Presents a Portfolio confirmation alert overlay (e.g. `CancelOrderAlert` with full order sentence and zero default Return button, `LIQUID-GLASS-RULES.md` R5).
    public func presentPortfolioConfirmationAlert(_ alert: ConfirmationAlertOverlay) {
        presentT16ConfirmationAlert(alert)
    }

    /// Posts an inline feedback note in the `orders` notice area and immediately refreshes `undoSnapshot` (`portfolio-with-option`).
    public func postPortfolioOrdersNote(_ text: String, kind: InlineNoteKind = .info) async {
        await undoStack.postNote(in: .orders, text: text, kind: kind)
        await refreshT16UndoAndWatchlists()
    }

    /// `Replay This Moment` of a fill or of an order that ended: its own symbol on Trade, at its own minute.
    public func replayMoment(of symbol: String, at happenedAt: Date) async {
        _ = enterReplay(at: happenedAt)
        setDisplayMode(.list, for: .trade)
        await selectSymbol(symbol, page: .trade, tradeSubView: .chart)
    }

    /// `Add Alert…` of an order: about its stock or its option, also when the stock is held; the window offers the position beside it.
    public func openAlertWindow(forOrder id: String) {
        let act = LoggedAct(log, "open-alert-window", ["id": id]); defer { act.end() }
        guard let order = effectiveOpenOrders.first(where: { $0.id == id }) else { act.no("let order = effectiveOpenOrders.first(where: { $0.id == id })"); return }
        openAlertWindow(order.contract.kind == .option ? .option(contractId: order.contract.id) : .symbol(order.contract.symbol))
    }

    /// Opens the Order Window (`OrderDraft` sheet, never 1-click transmitting) pre-filled for any stock, ETF, or listed option `Contract` (`PLAN.md` A02, A169, A174).
    @discardableResult
    public func openPortfolioContractOrderTicket(
        contract: Contract,
        side: OrderSide,
        orderType: String = "LMT",
        quantity: Int = 1,
        draftHandling: OrderTicketDraftHandling = .keepDraft
    ) -> Bool {
        let act = LoggedAct(log, "open-portfolio-contract-order-ticket",
            ["contract": contract, "side": side, "orderType": orderType, "quantity": quantity]
        ); defer { act.end() }
        guard !isReviewBeingSent else { return act.no("!isReviewBeingSent") }
        guard contract.kind != .index else { return act.no("contract.kind != .index") }
        if contract.kind != .option {
            let menuType: OrderMenuEntryId = (orderType == "STP") ? .stop : .limit
            return openOrderTicket(
                symbol: contract.symbol,
                side: side,
                menuOrderType: menuType,
                quantity: max(1, quantity),
                draftHandling: draftHandling
            )
        }
        let gate = currentTradeGate(forSymbol: contract.symbol)
        guard gate.isAllowed else {
            raiseT16GateAlert(gate)
            return act.no()
        }
        registerT16Contract(contract)
        let isSameContractOpen = activeOrderDraft?.contract.id == contract.id
        if !isSameContractOpen, activeOrderDraft != nil {
            closeOrderWindowParkingDraft()
        }
        let openDraft = (isSameContractOpen && isActiveOrderDraftTouched) ? activeOrderDraft : nil
        let keptDraft = openDraft ?? parkedOrderDraftsByKey[contract.id]
        switch draftHandling {
        case .keepDraft, .keepDraftOrSuggest:
            if let kept = keptDraft {
                let shown = turned(kept, to: side)
                showOrderWindow(shown, isUnderReview: false, opened: openDraft == nil ? OpenedOrder(shown: shown, kept: kept) : nil)
                Task { [weak self] in await self?.loadFacts(for: contract) }
                return true
            }
        case .replaceWithOrder:
            break
        }
        let isExplicitOrder = (draftHandling == .replaceWithOrder)
        let freshQuantity: Int = switch draftHandling {
        case .keepDraft: 1
        case .keepDraftOrSuggest(let suggested): max(1, suggested)
        case .replaceWithOrder: max(1, quantity)
        }
        let menuType: OrderMenuEntryId = (orderType == "STP") ? .stop : .limit
        let draft: OrderDraft
        if let environment = orderTicketEnvironment(for: contract) {
            var fresh = OrderTicketViewModel.freshDraft(side: side, menuType: menuType, environment: environment)
            fresh.tradingHours = OrderDraft.resolvedDefaultHours(
                settings.defaultTradingHours, for: contract, schedule: orderSchedule(of: contract)
            )
            fresh.sizeMode = .shares
            fresh.quantity = freshQuantity
            if isExplicitOrder {
                fresh.isTouched = true
                fresh.proposedPrices = Set(ProposedPrice.allCases)
            }
            draft = fresh.onPriceSteps(rule: priceRule(of: contract))
        } else {
            let q = quote(for: contract)
            let defaultPx = (side == .buy) ? (q?.ask ?? q?.last) : (q?.bid ?? q?.last)
            draft = OrderDraft(
                contract: contract,
                side: side,
                orderType: orderType,
                sizeMode: .shares,
                quantity: freshQuantity,
                riskDollars: settings.riskPerTrade(in: shownAccount),
                limitPrice: orderType == "LMT" ? defaultPx : nil,
                stopPrice: orderType == "STP" ? defaultPx : nil,
                tif: settings.defaultTimeInForce,
                tradingHours: OrderDraft.resolvedDefaultHours(settings.defaultTradingHours, for: contract, schedule: orderSchedule(of: contract)),
                isTouched: isExplicitOrder,
                proposedPrices: [.limit, .stop]
            ).onPriceSteps(rule: priceRule(of: contract))
        }
        showOrderWindow(draft, isUnderReview: false, opened: isExplicitOrder ? OpenedOrder(shown: draft) : nil)
        if isExplicitOrder, let replaced = keptDraft, replaced.isTouched, replaced != draft {
            Task { @MainActor [weak self] in await self?.recordDiscard(of: replaced, redo: draft) }
        }
        Task { [weak self] in await self?.loadFacts(for: contract) }
        return true
    }
}
