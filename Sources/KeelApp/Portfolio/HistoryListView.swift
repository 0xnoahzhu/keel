import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// The columns of History, as wide as the page is, and never so narrow that a figure would not fit.
@MainActor
struct HistoryColumns {
    enum Kind: CaseIterable {
        case date, symbol, side, quantity, price, amount, commission, realized, actions

        /// The smallest width, and the share of what is left.
        var measure: (smallest: CGFloat, share: CGFloat) {
            switch self {
            case .date: (136, 1.1)
            case .symbol: (128, 1.2)
            case .side: (66, 0.6)
            case .quantity: (56, 0.5)
            case .price: (74, 0.7)
            case .amount: (92, 0.9)
            case .commission: (88, 0.8)
            case .realized: (98, 0.9)
            case .actions: (150, 0)
            }
        }

        var isNumber: Bool {
            switch self {
            case .quantity, .price, .amount, .commission, .realized: true
            case .date, .symbol, .side, .actions: false
            }
        }

        var title: String? {
            switch self {
            case .date: "history.col.date"
            case .symbol: "history.col.symbol"
            case .side: "history.col.side"
            case .quantity: "history.col.quantity"
            case .price: "history.col.price"
            case .amount: "history.col.amount"
            case .commission: "history.col.commission"
            case .realized: "history.col.realized"
            case .actions: nil
            }
        }
    }

    let frames: [(kind: Kind, x: CGFloat, width: CGFloat)]
    let width: CGFloat

    init(availableWidth: CGFloat) {
        let smallest = Kind.allCases.map { KeelTypography.columnWidth($0.measure.smallest) }
        let free = max(0, availableWidth - 8 - smallest.reduce(0, +))
        let shares = Kind.allCases.map(\.measure.share).reduce(0, +)
        var x: CGFloat = 4
        var frames: [(Kind, CGFloat, CGFloat)] = []
        for (kind, least) in zip(Kind.allCases, smallest) {
            let width = least + free * kind.measure.share / shares
            frames.append((kind, x, width))
            x += width
        }
        self.frames = frames
        width = x + 4
    }
}

/// The trades by month. The words of a row are made when it comes into sight, so that ten thousand trades cost no more than twenty.
@MainActor
final class HistoryTableView: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    enum Entry: Equatable {
        case missing
        case month(Int)
        case trade(Int)
    }

    var theme: KeelTheme = .default { didSet { needsDisplay = true } }
    var isPreviewOpen: () -> Bool = { false }
    /// Why a trade cannot be replayed, as far as IB has said it.
    var refusal: (RecordedTrade.ID) -> String? = { _ in nil }
    var onSelect: ((RecordedTrade.ID) -> Void)?
    var onWalk: ((RecordedTrade.ID) -> Void)?
    var onOpen: ((RecordedTrade.ID) -> Void)?
    var onReplay: ((RecordedTrade.ID) -> Void)?
    var onMenu: ((RecordedTrade.ID, CGPoint) -> Void)?
    var onHover: ((RecordedTrade.ID?) -> Void)?

    private(set) var model: HistoryViewModel?
    private(set) var entries: [Entry] = []
    private(set) var columns = HistoryColumns(availableWidth: 900)
    private(set) var selectedId: RecordedTrade.ID?
    private var words: [Int: HistoryViewModel.Row] = [:]
    private var hoveredRow = -1
    var hoveredTrade: RecordedTrade.ID? { trade(at: hoveredRow) }
    private var isPlacingSelection = false

    static let monthHeight: CGFloat = 44
    static let missingHeight: CGFloat = 32

    init() {
        super.init(frame: .zero)
        headerView = nil
        backgroundColor = .clear
        intercellSpacing = .zero
        rowHeight = KeelMetrics.tableRowHeight
        selectionHighlightStyle = .none
        focusRingType = .none
        allowsTypeSelect = false
        allowsColumnReordering = false
        allowsColumnResizing = false
        columnAutoresizingStyle = .noColumnAutoresizing
        for kind in HistoryColumns.Kind.allCases where kind != .actions {
            addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("\(kind)")))
        }
        dataSource = self
        delegate = self
        addTrackingArea(KeelTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    // MARK: Contents

    /// The rows are read again only when the list is another one: a new price or a selection redraws what is in sight.
    func show(_ next: HistoryViewModel, isNew: Bool, selected: RecordedTrade.ID?) {
        if isNew || model == nil {
            model = next
            words = [:]
            entries = (next.missingText == nil ? [] : [.missing]) + next.entries.map { entry in
                switch entry {
                case .month(let place): .month(place)
                case .trade(let place): .trade(place)
                }
            }
            for (column, kind) in zip(tableColumns, HistoryColumns.Kind.allCases) {
                column.title = kind.title.map { next.localizer.string($0) } ?? ""
            }
            hoveredRow = -1
            reloadData()
        }
        guard selected != selectedId || isNew else { return }
        selectedId = selected
        isPlacingSelection = true
        if let row = selected.flatMap(row(of:)) {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            scrollRowToVisible(row)
        } else {
            deselectAll(nil)
        }
        isPlacingSelection = false
        needsDisplay = true
    }

    /// The size for what is free beside the scroll bar.
    func fit(width: CGFloat) {
        let next = HistoryColumns(availableWidth: width)
        guard next.width != columns.width || abs(frame.width - max(width, next.width)) > 0.5 else { return }
        columns = next
        for (column, place) in zip(tableColumns, next.frames) { column.width = place.width }
        setFrameSize(NSSize(width: max(width, next.width), height: frame.height))
        needsDisplay = true
    }

    /// AppKit makes a table as wide as its columns alone; the room for the button of a row is behind them.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(NSSize(width: max(newSize.width, columns.width), height: newSize.height))
    }

    func row(of id: RecordedTrade.ID) -> Int? {
        guard let model, let place = model.place(of: id) else { return nil }
        return place + (model.missingText == nil ? 0 : 1)
    }

    func trade(at row: Int) -> RecordedTrade.ID? {
        guard let model, entries.indices.contains(row), case .trade(let place) = entries[row] else { return nil }
        return model.trades[place].id
    }

    private func row(for place: Int) -> HistoryViewModel.Row? {
        if let known = words[place] { return known }
        guard let model else { return nil }
        // What was scrolled past long ago is not kept.
        if words.count > 400 { words = [:] }
        let made = model.row(place)
        words[place] = made
        return made
    }

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard entries.indices.contains(row) else { return KeelMetrics.tableRowHeight }
        return switch entries[row] {
        case .missing: Self.missingHeight
        case .month: Self.monthHeight
        case .trade: KeelMetrics.tableRowHeight
        }
    }

    // MARK: VoiceOver

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        guard let model, let tableColumn, let place = tableColumns.firstIndex(of: tableColumn), entries.indices.contains(row) else { return nil }
        switch entries[row] {
        case .missing: return place == 0 ? model.missingText : nil
        case .month(let month):
            guard place == 0 else { return nil }
            let head = model.months[month]
            return [head.title, head.heading.countText, head.heading.realizedText, head.heading.commissionText].compactMap(\.self).joined(separator: ", ")
        case .trade(let trade):
            return self.row(for: trade).map { Self.text(of: $0, in: HistoryColumns.Kind.allCases[place]) }
        }
    }

    func tableView(_ tableView: NSTableView, dataCellFor tableColumn: NSTableColumn?, row: Int) -> NSCell? {
        guard let tableColumn, let cell = tableColumn.dataCell as? NSCell else { return nil }
        cell.setAccessibilityLabel(tableColumn.title)
        return cell
    }

    func tableView(_ tableView: NSTableView, shouldEdit tableColumn: NSTableColumn?, row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { trade(at: row) != nil }

    /// VoiceOver chooses rows without a key or a click.
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isPlacingSelection, let id = trade(at: selectedRow), id != selectedId else { return }
        onSelect?(id)
    }

    private static func text(of row: HistoryViewModel.Row, in kind: HistoryColumns.Kind) -> String {
        switch kind {
        case .date: row.time
        case .symbol: row.instrument
        case .side: row.side
        case .quantity: row.quantity
        case .price: row.price
        case .amount: row.amount
        case .commission: row.commission
        case .realized: row.realized
        case .actions: ""
        }
    }

    // MARK: Keys and Pointer

    override func keyDown(with event: NSEvent) {
        let isPlain = event.modifierFlags.isDisjoint(with: [.command, .control, .option])
        switch event.keyCode {
        case 125 where isPlain: walk(by: 1)
        case 126 where isPlain: walk(by: -1)
        case 36 where isPlain && !isPreviewOpen(), 76 where isPlain && !isPreviewOpen():
            if let selectedId, row(of: selectedId) != nil { onOpen?(selectedId) } else { nextResponder?.keyDown(with: event) }
        case 115: scrollRowToVisible(0)
        case 119: scrollRowToVisible(numberOfRows - 1)
        case 116, 121: super.keyDown(with: event)
        default: nextResponder?.keyDown(with: event)
        }
    }

    private func walk(by step: Int) {
        let current = selectedId.flatMap(row(of:))
        var next = current.map { $0 + step } ?? (step > 0 ? 0 : entries.count - 1)
        while entries.indices.contains(next) {
            if let id = trade(at: next) {
                // Chosen here at once, so that the next press goes on from this row.
                selectedId = id
                isPlacingSelection = true
                selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
                isPlacingSelection = false
                scrollRowToVisible(next)
                needsDisplay = true
                onWalk?(id)
                return
            }
            next += step
        }
    }

    override func mouseDown(with event: NSEvent) {
        takeKeyboard()
        let point = convert(event.locationInWindow, from: nil)
        let row = row(at: point)
        guard let id = trade(at: row) else { return }
        if replayRect(ofRow: row)?.contains(point) == true {
            // A dimmed button takes the click and says why with its help.
            if refusal(id) == nil { onReplay?(id) }
            return
        }
        onSelect?(id)
        if event.clickCount == 2 { onOpen?(id) }
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let id = trade(at: row(at: point)) else { return }
        onSelect?(id)
        onMenu?(id, point)
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let row = trade(at: row(at: point)) == nil ? -1 : row(at: point)
        toolTip = help(at: point, row: row)
        hover(row)
    }

    override func mouseExited(with event: NSEvent) { hover(-1) }

    private func hover(_ row: Int) {
        guard row != hoveredRow else { return }
        for changed in [row, hoveredRow] where changed >= 0 && changed < numberOfRows { setNeedsDisplay(rect(ofRow: changed)) }
        hoveredRow = row
        onHover?(trade(at: row))
    }

    private func help(at point: CGPoint, row: Int) -> String? {
        guard let model, let id = trade(at: row) else { return nil }
        if replayRect(ofRow: row)?.contains(point) == true { return refusal(id) }
        guard let realized = columns.frames.first(where: { $0.kind == .realized }) else { return nil }
        let isOnProfit = point.x >= realized.x && point.x < realized.x + realized.width
        return isOnProfit && self.model?.row(of: id)?.realized.isEmpty == false ? model.localizer.string("history.realizedTip") : nil
    }

    // MARK: Drawing

    override func drawBackground(inClipRect clipRect: NSRect) {}

    private var buttonFont: NSFont { KeelTypography.systemFont(ofSize: 12, weight: .medium, tabularDigits: false) }

    /// The button of the row under the pointer and of the selected one: at the end of what is in sight.
    func replayRect(ofRow row: Int) -> CGRect? {
        guard let model, let id = trade(at: row), id == selectedId || row == hoveredRow else { return nil }
        let title = model.localizer.string("portfolio.action.replayThisMoment")
        let width = ceil(KeelTypography.measureSingleLine(title, font: buttonFont).width) + 10
        let rect = rect(ofRow: row), right = min(rect.maxX, visibleRect.maxX)
        return CGRect(x: right - 5 - width, y: rect.minY + 4, width: width, height: rect.height - 8)
    }

    override func drawRow(_ row: Int, clipRect: NSRect) {
        guard let model, entries.indices.contains(row) else { return }
        let rect = rect(ofRow: row)
        guard rect.intersects(clipRect) else { return }
        switch entries[row] {
        case .missing: drawMissing(model.missingText ?? "", in: rect)
        case .month(let place): drawMonth(model.months[place], in: rect)
        case .trade(let place): self.row(for: place).map { drawTrade($0, row: row, in: rect) }
        }
    }

    private func drawMissing(_ text: String, in rect: CGRect) {
        KeelDrawing.drawSymbol(
            named: "info.circle", in: CGRect(x: visibleRect.minX + 12, y: rect.midY - 6.5, width: 13, height: 13), pointSize: 12, color: theme.muted
        )
        KeelTypography.drawSingleLine(
            text, in: CGRect(x: visibleRect.minX + 32, y: rect.minY, width: max(0, visibleRect.width - 44), height: rect.height),
            font: KeelTypography.font(.callout, tabularDigits: true), color: theme.muted, alignment: .left
        )
    }

    private func drawMonth(_ month: HistoryViewModel.Month, in rect: CGRect) {
        let bar = CGRect(x: visibleRect.minX + 6, y: rect.minY + 9, width: visibleRect.width - 12, height: rect.height - 14)
        KeelDrawing.fillRoundedRect(bar, radius: 7, color: theme.controlSubtleFill)
        HistorySumLine.draw(title: month.title, heading: month.heading, in: bar.insetBy(dx: 8, dy: 0), theme: theme)
    }

    private func drawTrade(_ trade: HistoryViewModel.Row, row: Int, in rect: CGRect) {
        let isSelected = trade.id == selectedId, isOnTint = isSelected && !theme.isWindowInactive
        let pill = CGRect(x: visibleRect.minX + 2, y: rect.minY + 0.5, width: visibleRect.width - 4, height: rect.height - 1)
        if isSelected {
            KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused)
        } else if row == hoveredRow {
            KeelDrawing.fillRoundedRect(pill, radius: 7, color: theme.hoverOverlay)
        }
        let regular = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let bold = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: true)
        let button = replayRect(ofRow: row)
        for column in columns.frames where column.kind != .actions {
            var cell = CGRect(x: column.x + 5, y: rect.minY, width: column.width - 10, height: rect.height)
            // The button covers a figure rather than being mixed with it.
            if let button, cell.maxX > button.minX - 3 {
                guard !column.kind.isNumber, cell.minX < button.minX - 40 else { continue }
                cell.size.width = button.minX - 6 - cell.minX
            }
            let ink: NSColor = switch column.kind {
            case .side: tone(trade.sideTone)
            case .realized: tone(trade.realizedTone)
            default: theme.text
            }
            KeelTypography.drawSingleLine(
                Self.text(of: trade, in: column.kind), in: cell, font: column.kind == .symbol ? bold : regular,
                color: isOnTint ? theme.onTint : ink, alignment: column.kind.isNumber ? .right : .left
            )
        }
        guard let button, let model else { return }
        let isRefused = refusal(trade.id) != nil
        KeelDrawing.fillRoundedRect(button, radius: 6, color: isOnTint ? theme.background : theme.controlFill)
        KeelTypography.drawSingleLine(
            model.localizer.string("portfolio.action.replayThisMoment"), in: button, font: buttonFont,
            color: isRefused ? theme.faint : theme.text, alignment: .center
        )
    }

    private func tone(_ tone: SemanticValueTone) -> NSColor {
        switch tone {
        case .positive: theme.rise
        case .negative: theme.fall
        default: theme.muted
        }
    }
}

/// `"November 2026  16 trades  Realized +569.51  Commission 9.40"`.
@MainActor
enum HistorySumLine {
    /// How far the line reaches.
    @discardableResult
    static func draw(title: String?, heading: HistoryViewModel.Heading, in rect: CGRect, theme: KeelTheme) -> CGFloat {
        let bold = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: true)
        let regular = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        var parts: [(String, NSFont, NSColor)] = title.map { [($0, bold, theme.text)] } ?? []
        parts.append((heading.countText, title == nil ? bold : regular, title == nil ? theme.text : theme.muted))
        if let realized = heading.realizedText {
            parts.append((realized, regular, heading.realizedTone == .negative ? theme.fall : theme.rise))
        }
        parts.append((heading.commissionText, regular, theme.muted))
        var x = rect.minX
        for (text, font, color) in parts {
            let width = ceil(KeelTypography.measureSingleLine(text, font: font).width) + 1
            guard x + width <= rect.maxX else { break }
            KeelTypography.drawSingleLine(
                text, in: CGRect(x: x, y: rect.minY, width: width, height: rect.height), font: font, color: color, alignment: .left
            )
            x += width + 14
        }
        return x - 14
    }
}
