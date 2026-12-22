import AppKit

/// Edge of a table column header used for interactive drag-resizing (`portfolio.css` `.pf-grip` vs `ANSWERS.md` Watchlist left edge).
public enum KeelColumnResizeEdge: String, Sendable, Hashable, Codable {
    case trailing
    case leading
}

/// Sort direction of a `KeelTableView` column.
public enum KeelTableSortDirection: String, Sendable, Hashable, Codable {
    case ascending
    case descending
}

/// Active sort column and direction for `KeelTableView`, implementing the 3-click cycle of `ANSWERS.md`.
public struct KeelTableSortState: Sendable, Hashable, Codable {
    public let columnId: String
    public let direction: KeelTableSortDirection

    public init(columnId: String, direction: KeelTableSortDirection) {
        self.columnId = columnId
        self.direction = direction
    }

    /// Computes the next sort state when clicking `column` (`ANSWERS.md`: 1st click sorts in column's preferred first direction,
    /// 2nd click reverses direction, 3rd click returns to `nil` for natural / My Order / IB Rank).
    public static func next(for column: KeelTableColumn, current: KeelTableSortState?) -> KeelTableSortState? {
        guard column.isSortable else { return current }
        let firstDir = column.preferredFirstSortDirection
        guard let current, current.columnId == column.id else {
            return KeelTableSortState(columnId: column.id, direction: firstDir)
        }
        if current.direction == firstDir {
            let reversed: KeelTableSortDirection = (firstDir == .descending) ? .ascending : .descending
            return KeelTableSortState(columnId: column.id, direction: reversed)
        }
        return nil
    }
}

/// Column definition for `KeelTableView` (`A13` item 3, `ANSWERS.md`, `MACOS27-MEASURED.md` §4).
public struct KeelTableColumn: Sendable, Hashable, Identifiable {
    public let id: String
    public var title: String
    public var alignment: NSTextAlignment
    public var width: CGFloat
    public var minWidth: CGFloat
    public var maxWidth: CGFloat
    public var defaultWidth: CGFloat
    public var isFlexible: Bool
    public var isSortable: Bool
    public var preferredFirstSortDirection: KeelTableSortDirection
    public var isResizable: Bool
    public var resizeEdge: KeelColumnResizeEdge
    public var isPinnedLeading: Bool
    public var toolTip: String?
    /// Localized VoiceOver announcement for this column head (e.g. `"Change %, sorted, largest first"`, `ANSWERS.md`).
    public var accessibilitySortAnnouncement: String?

    public init(
        id: String,
        title: String,
        alignment: NSTextAlignment = .left,
        width: CGFloat = 96,
        minWidth: CGFloat = 44,
        maxWidth: CGFloat = 640,
        defaultWidth: CGFloat? = nil,
        isFlexible: Bool = false,
        isSortable: Bool = true,
        preferredFirstSortDirection: KeelTableSortDirection? = nil,
        isResizable: Bool = true,
        resizeEdge: KeelColumnResizeEdge = .trailing,
        isPinnedLeading: Bool = false,
        toolTip: String? = nil,
        accessibilitySortAnnouncement: String? = nil
    ) {
        let clampedMin = max(24, minWidth)
        let clampedMax = max(clampedMin, maxWidth)
        let clampedW = min(clampedMax, max(clampedMin, width))
        self.id = id
        self.title = title
        self.alignment = alignment
        self.width = clampedW
        self.minWidth = clampedMin
        self.maxWidth = clampedMax
        self.defaultWidth = min(clampedMax, max(clampedMin, defaultWidth ?? clampedW))
        self.isFlexible = isFlexible
        self.isSortable = isSortable
        self.preferredFirstSortDirection = preferredFirstSortDirection ?? (alignment == .right ? .descending : .ascending)
        self.isResizable = isResizable
        self.resizeEdge = resizeEdge
        self.isPinnedLeading = isPinnedLeading
        self.toolTip = toolTip
        self.accessibilitySortAnnouncement = accessibilitySortAnnouncement
    }

    public func clampedWidth(_ proposed: CGFloat) -> CGFloat {
        min(maxWidth, max(minWidth, proposed))
    }
}

/// Hover/selection action button revealed at the trailing edge of a `KeelTableView` row (`portfolio.css` `.pf-acts`, `A13` item 3).
public struct KeelTableRowAction: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let role: KeelButtonRole
    public let isEnabled: Bool
    public let disabledReason: String?

    public init(
        id: String,
        title: String,
        role: KeelButtonRole = .standard,
        isEnabled: Bool = true,
        disabledReason: String? = nil
    ) {
        self.id = id
        self.title = title
        self.role = role
        self.isEnabled = isEnabled
        self.disabledReason = disabledReason
    }
}

/// Single cell presentation value keyed by `KeelTableColumn.id`.
public struct KeelTableCell: Sendable, Hashable {
    public let text: String
    public let secondaryText: String?
    public let tone: KeelTextTone
    public let isBold: Bool
    public let isTabularNumeric: Bool
    public let leadingDotTone: KeelTextTone?
    public let inlineTag: KeelTagModel?
    public let tickFlash: KeelTickDirection?
    public let isFrozen: Bool

    public init(
        text: String,
        secondaryText: String? = nil,
        tone: KeelTextTone = .primary,
        isBold: Bool = false,
        isTabularNumeric: Bool = true,
        leadingDotTone: KeelTextTone? = nil,
        inlineTag: KeelTagModel? = nil,
        tickFlash: KeelTickDirection? = nil,
        isFrozen: Bool = false
    ) {
        self.text = text
        self.secondaryText = secondaryText
        self.tone = tone
        self.isBold = isBold
        self.isTabularNumeric = isTabularNumeric
        self.leadingDotTone = leadingDotTone
        self.inlineTag = inlineTag
        self.tickFlash = tickFlash
        self.isFrozen = isFrozen
    }
}

/// Summary figure inside a `KeelTableGroupHeader` (e.g. `"3 fills"`, `"Commission 3.25"`, `"Realized +412.60"`).
public struct KeelTableSummaryItem: Sendable, Hashable {
    public let text: String
    public let tone: KeelTextTone
    public let isBold: Bool

    public init(text: String, tone: KeelTextTone = .muted, isBold: Bool = false) {
        self.text = text
        self.tone = tone
        self.isBold = isBold
    }
}

/// Section/day group header banner (`portfolio-filled-dark.png` `.pf-day`).
public struct KeelTableGroupHeader: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let summaryItems: [KeelTableSummaryItem]
    public let trailingTag: KeelTagModel?
    public let isCollapsible: Bool
    public let isExpanded: Bool

    public init(
        id: String,
        title: String,
        summaryItems: [KeelTableSummaryItem] = [],
        trailingTag: KeelTagModel? = nil,
        isCollapsible: Bool = false,
        isExpanded: Bool = true
    ) {
        self.id = id
        self.title = title
        self.summaryItems = summaryItems
        self.trailingTag = trailingTag
        self.isCollapsible = isCollapsible
        self.isExpanded = isExpanded
    }
}

/// Selectable data row inside `KeelTableView`.
public struct KeelTableRow: Sendable, Hashable, Identifiable {
    public let id: String
    public let cells: [String: KeelTableCell]
    public let isIndentedChild: Bool
    public let isSelectable: Bool
    public let isDraggable: Bool
    public let hoverActions: [KeelTableRowAction]

    public init(
        id: String,
        cells: [String: KeelTableCell],
        isIndentedChild: Bool = false,
        isSelectable: Bool = true,
        isDraggable: Bool = false,
        hoverActions: [KeelTableRowAction] = []
    ) {
        self.id = id
        self.cells = cells
        self.isIndentedChild = isIndentedChild
        self.isSelectable = isSelectable
        self.isDraggable = isDraggable
        self.hoverActions = hoverActions
    }
}

/// Underlying or section subtotal row (`portfolio-with-option-dark.png` `NVDA subtotal`).
public struct KeelTableSubtotalRow: Sendable, Hashable, Identifiable {
    public let id: String
    public let cells: [String: KeelTableCell]

    public init(id: String, cells: [String: KeelTableCell]) {
        self.id = id
        self.cells = cells
    }
}

/// Entry inside `KeelTableView` supporting flat rows, grouped headers, and per-group subtotals (`A13` item 3).
public enum KeelTableEntry: Sendable, Hashable, Identifiable {
    case groupHeader(KeelTableGroupHeader)
    case row(KeelTableRow)
    case groupSubtotal(KeelTableSubtotalRow)

    public var id: String {
        switch self {
        case .groupHeader(let g): return "group:\(g.id)"
        case .row(let r): return r.id
        case .groupSubtotal(let s): return "subtotal:\(s.id)"
        }
    }
}

/// Sticky bottom totals bar aligned directly with `KeelTableView` columns (`shell-portfolio-dark.png` `.pf-foot`).
public struct KeelTableFooter: Sendable, Hashable {
    public let cells: [String: KeelTableCell]

    public init(cells: [String: KeelTableCell]) {
        self.cells = cells
    }
}
