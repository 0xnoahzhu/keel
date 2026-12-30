import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// A column of one of the two lists on History, with its place.
struct HistoryColumn: Equatable {
    let id: String
    let title: String
    let x: CGFloat
    let width: CGFloat
    let isNumber: Bool

    /// Side by side from the left edge. What is free goes to the columns with a share of it.
    static func placed(
        _ kinds: [(id: String, title: String, smallest: CGFloat, share: CGFloat, isNumber: Bool)], in available: CGFloat
    ) -> [HistoryColumn] {
        let smallest = kinds.map { KeelTypography.columnWidth($0.smallest) }
        let free = max(0, available - margin * 2 - smallest.reduce(0, +)), shares = kinds.map(\.share).reduce(0, +)
        var x = margin
        return zip(kinds, smallest).map { kind, least in
            let width = least + free * kind.share / max(shares, 0.001)
            defer { x += width }
            return HistoryColumn(id: kind.id, title: kind.title, x: x, width: width, isNumber: kind.isNumber)
        }
    }

    /// With the five points beside a text: eight from the edge.
    static let margin: CGFloat = 3
}

/// The heads of a list. They stand still while the rows scroll below them; a click sorts.
@MainActor
final class HistoryHeadView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme { didSet { needsDisplay = true } }
    var onSort: ((String) -> Void)?
    /// How far the rows are scrolled to the side.
    var offset: CGFloat = 0 { didSet { if offset != oldValue { needsDisplay = true } } }
    private(set) var columns: [HistoryColumn] = []
    private var sortedBy = ""
    private var isAscending = false
    private var words = (up: "", down: "")

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        clipsToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func show(_ columns: [HistoryColumn], sortedBy: String, isAscending: Bool, localizer: Localizer) {
        words = (localizer.string("history.sorted.up"), localizer.string("history.sorted.down"))
        guard columns != self.columns || sortedBy != self.sortedBy || isAscending != self.isAscending else { return }
        (self.columns, self.sortedBy, self.isAscending) = (columns, sortedBy, isAscending)
        needsDisplay = true
    }

    private func rect(of column: HistoryColumn) -> CGRect { CGRect(x: column.x - offset, y: 0, width: column.width, height: bounds.height) }

    /// The mark of the order may reach over the edge of a narrow column of figures: the head before it ends well before that.
    private func textRect(of column: HistoryColumn) -> CGRect {
        let rect = rect(of: column).insetBy(dx: 5, dy: 0), more: CGFloat = column.isNumber ? 9 : 0
        return CGRect(x: rect.minX - more, y: rect.minY, width: rect.width + more, height: rect.height)
    }

    /// Where a head stands, for the tests.
    func rect(ofColumn id: String) -> CGRect? { columns.first { $0.id == id }.map(rect) }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let column = columns.first(where: { rect(of: $0).contains(point) }) { onSort?(column.id) }
    }

    override func accessibilityChildren() -> [Any]? {
        columns.map { column in
            PageAccessibilityElement.make(
                label: column.title, value: column.id == sortedBy ? (isAscending ? words.up : words.down) : nil, rect: rect(of: column), in: self,
                isSelected: column.id == sortedBy, onPress: { [weak self] in self?.onSort?(column.id) }
            )
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        for column in columns {
            let isChosen = column.id == sortedBy
            KeelTypography.drawSingleLine(
                isChosen ? "\(column.title) \(isAscending ? "\u{25B4}" : "\u{25BE}")" : column.title, in: textRect(of: column),
                font: KeelTypography.font(.subheadline, emphasized: isChosen, tabularDigits: false), color: isChosen ? theme.text : theme.muted,
                alignment: column.isNumber ? .right : .left
            )
        }
        theme.line.setFill()
        CGRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }
}

/// The rows of one of the two lists on History. The words of a row are made when it comes into sight, so that ten thousand trades cost
/// no more than twenty.
@MainActor
class HistoryRowsTableView: NSTableView, NSTableViewDataSource, NSTableViewDelegate {
    struct Cell: Equatable {
        enum Ink { case text, muted, rise, fall }
        var text: String
        var ink = Ink.text
        var isBold = false

        static func ink(_ tone: SemanticValueTone) -> Ink {
            switch tone {
            case .positive: .rise
            case .negative: .fall
            default: .muted
            }
        }
    }

    var theme: KeelTheme = .default { didSet { needsDisplay = true } }
    var isPreviewOpen: () -> Bool = { false }
    /// The cells of a row, in the order of the columns.
    var makeCells: (Int) -> [Cell] = { _ in [] }
    /// The help of a column in a row.
    var help: (Int, String) -> String? = { _, _ in nil }
    /// Why nothing can be opened for a row: a small sign stands beside its name.
    var refusal: (Int) -> String? = { _ in nil }
    var onSelect: ((Int) -> Void)?
    var onWalk: ((Int) -> Void)?
    var onOpen: ((Int) -> Void)?
    var onMenu: ((Int, CGPoint) -> Void)?
    var onHover: ((Int?) -> Void)?

    private(set) var columns: [HistoryColumn] = []
    /// A line above the first row.
    private(set) var note: String?
    private(set) var count = 0
    /// Without the line above the first row, like every row that a closure gets.
    private(set) var chosen: Int?
    private var hovered = -1
    private var known: [Int: [Cell]] = [:]
    private var isPlacingSelection = false

    init(rowHeight: CGFloat) {
        super.init(frame: .zero)
        style = .plain
        headerView = nil
        backgroundColor = .clear
        intercellSpacing = .zero
        self.rowHeight = rowHeight
        selectionHighlightStyle = .none
        focusRingType = .none
        allowsTypeSelect = false
        allowsColumnReordering = false
        allowsColumnResizing = false
        columnAutoresizingStyle = .noColumnAutoresizing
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

    private var offset: Int { note == nil ? 0 : 1 }
    var hoveredRow: Int? { hovered < 0 ? nil : hovered }

    /// The rows are read again only when they are other ones: a new price or a selection redraws what is in sight.
    func show(count: Int, note: String?, isNew: Bool, chosen: Int?) {
        if isNew {
            self.count = count
            self.note = note
            known = [:]
            hovered = -1
            reloadData()
        }
        guard chosen != self.chosen || isNew else { return }
        let hasMoved = chosen != self.chosen
        self.chosen = chosen
        place(chosen, isShown: hasMoved)
    }

    private func place(_ row: Int?, isShown: Bool = true) {
        isPlacingSelection = true
        if let row {
            selectRowIndexes(IndexSet(integer: row + offset), byExtendingSelection: false)
            if isShown { scrollRowToVisible(row + offset) }
        } else {
            deselectAll(nil)
        }
        isPlacingSelection = false
        needsDisplay = true
    }

    /// The columns for what is free beside the scroll bar. A list whose columns need more than that scrolls to the side.
    func lay(_ next: [HistoryColumn], width: CGFloat) {
        let needed = (next.last.map { $0.x + $0.width } ?? 0) + HistoryColumn.margin, wide = max(width, needed)
        guard next != columns || abs(frame.width - wide) > 0.5 else { return }
        if next.map(\.id) != columns.map(\.id) || next.map(\.title) != columns.map(\.title) {
            for column in tableColumns { removeTableColumn(column) }
            for column in next {
                let own = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.id))
                own.title = column.title
                addTableColumn(own)
            }
            known = [:]
        }
        columns = next
        for (column, place) in zip(tableColumns, next) { column.width = place.width }
        setFrameSize(NSSize(width: wide, height: frame.height))
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        let needed = (columns.last.map { $0.x + $0.width } ?? 0) + HistoryColumn.margin
        super.setFrameSize(NSSize(width: max(newSize.width, needed), height: newSize.height))
    }

    func cells(_ row: Int) -> [Cell] {
        if let cells = known[row] { return cells }
        // What was scrolled past long ago is not kept.
        if known.count > 400 { known = [:] }
        let made = makeCells(row)
        known[row] = made
        return made
    }

    func numberOfRows(in tableView: NSTableView) -> Int { count + offset }

    // MARK: VoiceOver

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        guard let tableColumn, let place = columns.firstIndex(where: { $0.id == tableColumn.identifier.rawValue }) else { return nil }
        if row < offset { return place == 0 ? note : nil }
        guard row - offset < count else { return nil }
        let cells = cells(row - offset)
        guard cells.indices.contains(place) else { return nil }
        let refusal = tableColumn.identifier.rawValue == HistoryPageState.TradeColumn.symbol.rawValue ? refusal(row - offset) : nil
        return refusal.map { "\(cells[place].text). \($0)" } ?? cells[place].text
    }

    func tableView(_ tableView: NSTableView, dataCellFor tableColumn: NSTableColumn?, row: Int) -> NSCell? {
        guard let tableColumn, let cell = tableColumn.dataCell as? NSCell else { return nil }
        cell.setAccessibilityLabel(tableColumn.title)
        return cell
    }

    func tableView(_ tableView: NSTableView, shouldEdit tableColumn: NSTableColumn?, row: Int) -> Bool { false }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { row >= offset }

    /// VoiceOver chooses rows without a key or a click.
    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = selectedRow - offset
        guard !isPlacingSelection, row >= 0, row < count, row != chosen else { return }
        onSelect?(row)
    }

    // MARK: Keys and Pointer

    override func keyDown(with event: NSEvent) {
        let isPlain = event.modifierFlags.isDisjoint(with: [.command, .control, .option])
        switch event.keyCode {
        case 125 where isPlain: walk(by: 1)
        case 126 where isPlain: walk(by: -1)
        case 36 where isPlain && !isPreviewOpen(), 76 where isPlain && !isPreviewOpen():
            if let chosen { onOpen?(chosen) } else { nextResponder?.keyDown(with: event) }
        case 115: scrollRowToVisible(0)
        case 119: scrollRowToVisible(numberOfRows - 1)
        case 116, 121: super.keyDown(with: event)
        default: nextResponder?.keyDown(with: event)
        }
    }

    private func walk(by step: Int) {
        let next = chosen.map { $0 + step } ?? (step > 0 ? 0 : count - 1)
        guard next >= 0, next < count else { return }
        // Chosen here at once, so that the next press goes on from this row.
        chosen = next
        place(next)
        onWalk?(next)
    }

    private func row(under event: NSEvent) -> Int? {
        let row = row(at: convert(event.locationInWindow, from: nil)) - offset
        return row >= 0 && row < count ? row : nil
    }

    override func mouseDown(with event: NSEvent) {
        takeKeyboard()
        guard let row = row(under: event) else { return }
        onSelect?(row)
        if event.clickCount == 2 { onOpen?(row) }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard onMenu != nil, let row = row(under: event) else { return }
        onSelect?(row)
        onMenu?(row, convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        if let contentView = window?.contentView {
            let hitPoint = contentView.superview.map { $0.convert(event.locationInWindow, from: nil) }
                ?? contentView.convert(event.locationInWindow, from: nil)
            guard let hit = contentView.hitTest(hitPoint), hit === self || hit.isDescendant(of: self) else {
                toolTip = nil
                hover(-1)
                return
            }
        }
        let row = row(under: event), x = convert(event.locationInWindow, from: nil).x
        let column = columns.first { x >= $0.x && x < $0.x + $0.width }
        toolTip = row.flatMap { row in refusal(row) ?? column.flatMap { help(row, $0.id) } }
        hover(row ?? -1)
    }

    override func mouseExited(with event: NSEvent) { hover(-1) }

    private func hover(_ row: Int) {
        guard row != hovered else { return }
        for changed in [row, hovered] where changed >= 0 && changed < count { setNeedsDisplay(rect(ofRow: changed + offset)) }
        hovered = row
        onHover?(hoveredRow)
    }

    // MARK: Drawing

    override func drawBackground(inClipRect clipRect: NSRect) {}

    override func drawRow(_ row: Int, clipRect: NSRect) {
        let rect = rect(ofRow: row)
        guard rect.intersects(clipRect), row < numberOfRows else { return }
        if row < offset { drawNote(note ?? "", in: rect) } else { drawCells(of: row - offset, in: rect) }
    }

    private func drawNote(_ text: String, in rect: CGRect) {
        KeelDrawing.drawIcon(.info, box: 13, in: CGRect(x: visibleRect.minX + 8, y: rect.midY - 6.5, width: 13, height: 13), color: theme.muted)
        KeelTypography.drawSingleLine(
            text, in: CGRect(x: visibleRect.minX + 27, y: rect.minY, width: max(0, visibleRect.width - 35), height: rect.height),
            font: KeelTypography.font(.body, tabularDigits: true), color: theme.muted, alignment: .left
        )
        drawLine(under: rect)
    }

    private func drawLine(under rect: CGRect) {
        theme.line.setFill()
        CGRect(x: visibleRect.minX, y: rect.maxY - 1, width: visibleRect.width, height: 1).fill()
    }

    var hasLines: Bool { true }

    /// A name that has not enough room is a little smaller rather than cut: strike and right stand at its end (A111).
    /// Numeric columns use Menlo; symbols use bold UI font; date & side words use regular UI font (`TEXT-SIZES.md` §1–2).
    static func font(for cell: Cell, isNumber: Bool = false, width: CGFloat) -> NSFont {
        if isNumber {
            return KeelTypography.figures(ofSize: 13)
        }
        let usual = KeelTypography.systemFont(ofSize: 13, weight: cell.isBold ? .bold : .regular, tabularDigits: true)
        guard cell.isBold, !KeelTypography.fits(cell.text, font: usual, width: width) else { return usual }
        return KeelTypography.systemFont(ofSize: 11, weight: .bold, tabularDigits: true)
    }

    private func drawCells(of row: Int, in rect: CGRect) {
        let isChosen = row == chosen, isOnTint = isChosen && !theme.isWindowInactive
        let pill = CGRect(x: visibleRect.minX, y: rect.minY, width: visibleRect.width, height: rect.height - (hasLines ? 1 : 0))
        if hasLines { drawLine(under: rect) }
        if isChosen {
            KeelDrawing.fillRoundedRect(pill, radius: 6, color: theme.isWindowInactive ? theme.selectedRowUnfocused : theme.selectedRowFocused)
        } else if row == hovered {
            KeelDrawing.fillRoundedRect(pill, radius: 6, color: theme.hoverOverlay)
        }
        let isRefused = refusal(row) != nil
        for (cell, column) in zip(cells(row), columns) {
            let ink: NSColor = switch cell.ink {
            case .text: theme.text
            case .muted: theme.muted
            case .rise: theme.rise
            case .fall: theme.fall
            }
            var area = CGRect(x: column.x + 5, y: rect.minY, width: column.width - 10, height: rect.height)
            let font = Self.font(for: cell, isNumber: column.isNumber, width: area.width)
            if isRefused, column.id == HistoryPageState.TradeColumn.symbol.rawValue {
                let width = min(area.width - 16, ceil(KeelTypography.measureSingleLine(cell.text, font: font).width) + 1)
                KeelDrawing.drawIcon(
                    .info, box: 13, in: CGRect(x: area.minX + width + 4, y: rect.midY - 6, width: 12, height: 12),
                    color: isOnTint ? theme.onTint : theme.muted
                )
                area.size.width = width
            }
            KeelTypography.drawSingleLine(
                cell.text, in: area, font: font, color: isOnTint ? theme.onTint : ink, alignment: column.isNumber ? .right : .left
            )
        }
    }
}

/// The trades on the right.
@MainActor
final class HistoryTableView: HistoryRowsTableView {
    static let height: CGFloat = 29
    /// The words of the heads and the widths, beside the stocks and without them. What is free goes to the symbols: a long name of an
    /// option is shortened before any figure is. Every figure column is at least as wide as its widest formatted text (`A150`).
    private static func kinds(
        _ localizer: Localizer, figures: [HistoryPageState.TradeColumn: CGFloat]
    ) -> [(id: HistoryPageState.TradeColumn, title: String, wide: CGFloat, narrow: CGFloat, isNumber: Bool)] {
        let isEnglish = localizer.language == .english
        func fig(_ column: HistoryPageState.TradeColumn, _ base: CGFloat) -> CGFloat {
            max(base, figures[column] ?? 0)
        }
        let baseDate: CGFloat = isEnglish ? 128 : 136
        let dateWidth: CGFloat
        if localizer.clock.isNewYork {
            dateWidth = baseDate
        } else {
            let headFont = KeelTypography.font(.subheadline, tabularDigits: false)
            let figFont = KeelTypography.figures(ofSize: 13)
            let scale = 100 / KeelTypography.columnWidth(100)
            let headNeed = ceil((KeelTypography.measureSingleLine(localizer.dateColumnHeader, font: headFont).width + 14) * scale)
            let sampleDate = isEnglish ? "Dec 28, 12:59 PM" : "12\u{6708}28\u{65E5} 12:59 PM"
            let cellNeed = ceil((KeelTypography.measureSingleLine(sampleDate, font: figFont).width + 14) * scale)
            dateWidth = max(baseDate, headNeed, cellNeed)
        }
        return [
            // `TEXT-SIZES.md` §5 (10:00): date column 128 pt in NY (136 pt in Chinese), wider for long zone names with zero 12h/24h shift.
            (.date, localizer.dateColumnHeader, dateWidth, dateWidth, false),
            (.symbol, "history.col.symbol", 92, 56, false),
            (.side, "history.col.side", isEnglish ? 62 : 50, isEnglish ? 60 : 50, false),
            (.quantity, "history.col.quantity", fig(.quantity, 48), fig(.quantity, 46), true),
            (.price, "history.col.price", fig(.price, 72), fig(.price, 68), true),
            (.amount, "history.col.amount", fig(.amount, 94), 0, true),
            (.commission, "history.col.commission", fig(.commission, isEnglish ? 82 : 72), fig(.commission, isEnglish ? 80 : 68), true),
            (.realized, "history.stocks.realized", fig(.realized, 92), fig(.realized, 86), true)
        ]
    }

    /// The widths of the prototype, as soon as the name of an option still has its room.
    private static let roomy: [HistoryPageState.TradeColumn: CGFloat] = [
        .date: 134, .symbol: 148, .side: 64, .quantity: 56, .price: 82, .amount: 108, .commission: 84, .realized: 100
    ]

    /// With the column Amount, or the narrow list without it.
    func smallestWidth(withAmount hasAmount: Bool, localizer: Localizer) -> CGFloat {
        let figures = figureWidths()
        return KeelTypography.columnWidth(Self.kinds(localizer, figures: figures).map { hasAmount ? $0.wide : $0.narrow }.reduce(0, +)) + HistoryColumn.margin * 2
    }

    /// The longest quantity of the trades on show: a fraction of a share is shown whole.
    var longestQuantity = ""
    /// The widest formatted text of every numeric column on show so no figure is ever cut.
    var longestFigures: [HistoryPageState.TradeColumn: String] = [:]
    /// With options among the trades the free room goes to their names, not to the figures (A111).
    var namesOptions = false

    /// What each numeric column needs for its widest figure, measured in Menlo 13 (`A150`).
    private func figureWidths() -> [HistoryPageState.TradeColumn: CGFloat] {
        let font = KeelTypography.figures(ofSize: 13)
        let scale = 100 / KeelTypography.columnWidth(100)
        var widths: [HistoryPageState.TradeColumn: CGFloat] = [:]
        for column in [HistoryPageState.TradeColumn.quantity, .price, .amount, .commission, .realized] {
            let text = column == .quantity ? (longestFigures[.quantity] ?? longestQuantity) : (longestFigures[column] ?? "")
            guard !text.isEmpty else { continue }
            // Cell draws inside `column.width - 10`; +12 guarantees zero truncation for Menlo figures.
            widths[column] = ceil((KeelTypography.measureSingleLine(text, font: font).width + 12) * scale)
        }
        return widths
    }

    init() { super.init(rowHeight: KeelTypography.lineHeight(Self.height)) }

    func fit(width: CGFloat, localizer: Localizer) {
        let figures = figureWidths()
        let allKinds = Self.kinds(localizer, figures: figures)
        // `TEXT-SIZES.md` §5 (10:00): under 680 pt Amount goes; under 560 pt Commission too; under 440 pt Side and Qty too.
        let wideMin = KeelTypography.columnWidth(allKinds.map(\.wide).reduce(0, +)) + HistoryColumn.margin * 2
        let hasAmount = width >= max(680, wideMin)
        var kinds = allKinds.filter { hasAmount || $0.id != .amount }
        if width < 560 {
            kinds.removeAll { $0.id == .commission }
        }
        if width < 440 {
            kinds.removeAll { $0.id == .side || $0.id == .quantity }
        }
        // If wide figures still exceed `width`, drop optional columns in order so no figure is cut or overflows.
        for next in [HistoryPageState.TradeColumn.amount, .commission, .side, .quantity, .price] where !hasAmount {
            guard KeelTypography.columnWidth(kinds.map(\.narrow).reduce(0, +)) + HistoryColumn.margin * 2 > width else { break }
            kinds.removeAll { $0.id == next }
        }
        // Long figures take more than their usual columns: without counting them the last column would end outside of the page (A111).
        let roomyExtra = figures.reduce(CGFloat(0)) { total, item in
            total + max(0, item.value - (Self.roomy[item.key] ?? 0))
        }
        let roomyWidth = Self.roomy.values.reduce(0, +) + roomyExtra
        let isRoomy = !(namesOptions && hasAmount) && width >= KeelTypography.columnWidth(roomyWidth) + HistoryColumn.margin * 2
        lay(HistoryColumn.placed(kinds.map {
            // The name of an option in Chinese is long: day, side, price and commission still have their room in the narrow widths.
            let givesWay = namesOptions && [.date, .side, .price, .commission].contains($0.id)
            let usual = (isRoomy ? Self.roomy[$0.id] : nil) ?? (hasAmount && !givesWay ? $0.wide : $0.narrow)
            let own = $0.isNumber ? max(usual, figures[$0.id] ?? 0) : ($0.id == .date ? max(usual, $0.wide) : usual)
            let titleText = $0.id == .date ? $0.title : localizer.string($0.title)
            return ($0.id.rawValue, titleText, own, $0.id == .symbol ? 1 : 0, $0.isNumber)
        }, in: width), width: width)
    }

    /// The whole name, or the one without the year where it has no room.
    private static func name(of row: HistoryViewModel.Row, in width: CGFloat) -> String {
        KeelTypography.fits(row.instrument, font: KeelTypography.systemFont(ofSize: 13, weight: .bold), width: width - 10)
            ? row.instrument : row.shortInstrument
    }

    /// The cells of a trade for the columns that are there.
    func cells(of row: HistoryViewModel.Row) -> [Cell] {
        let nameWidth = columns.first { $0.id == HistoryPageState.TradeColumn.symbol.rawValue }?.width ?? 0
        return columns.compactMap { HistoryPageState.TradeColumn(rawValue: $0.id) }.map { column in
            switch column {
            case .date: Cell(text: row.time, ink: .muted)
            case .symbol: Cell(text: Self.name(of: row, in: nameWidth), isBold: true)
            case .side: Cell(text: row.side, ink: Cell.ink(row.sideTone))
            case .quantity: Cell(text: row.quantity)
            case .price: Cell(text: row.price)
            case .amount: Cell(text: row.amount)
            case .commission: Cell(text: row.commission)
            case .realized: Cell(text: row.realized, ink: Cell.ink(row.realizedTone))
            }
        }
    }
}

/// All, and every stock of the period.
@MainActor
final class HistoryStocksTableView: HistoryRowsTableView {
    static let height: CGFloat = 30
    static let kinds: [(id: HistoryPageState.StockColumn, title: String, smallest: CGFloat, share: CGFloat, isNumber: Bool)] = [
        (.symbol, "history.col.symbol", 80, 1, false), (.trades, "history.tile.trades", 54, 0, true),
        (.commission, "history.col.commission", 92, 0, true), (.realized, "history.stocks.realized", 106, 0, true)
    ]

    static var smallestWidth: CGFloat { KeelTypography.columnWidth(kinds.map(\.smallest).reduce(0, +)) + HistoryColumn.margin * 2 }

    /// The widest formatted text of each numeric stock summary column so no figure is cut.
    var longestFigures: [HistoryPageState.StockColumn: String] = [:]

    override var hasLines: Bool { false }

    init() { super.init(rowHeight: KeelTypography.lineHeight(Self.height)) }

    func fit(width: CGFloat, localizer: Localizer) {
        let font = KeelTypography.figures(ofSize: 13)
        let scale = 100 / KeelTypography.columnWidth(100)
        var measured: [HistoryPageState.StockColumn: CGFloat] = [:]
        for (column, text) in longestFigures where !text.isEmpty {
            measured[column] = ceil((KeelTypography.measureSingleLine(text, font: font).width + 12) * scale)
        }
        let numWidths = Self.kinds.filter(\.isNumber).map { max($0.smallest, measured[$0.id] ?? 0) }.reduce(0, +)
        let symbolMin = min(CGFloat(80), max(52, (width - HistoryColumn.margin * 2) * scale - numWidths))
        lay(HistoryColumn.placed(Self.kinds.map {
            let own = $0.isNumber ? max($0.smallest, measured[$0.id] ?? 0) : symbolMin
            return ($0.id.rawValue, localizer.string($0.title), own, $0.share, $0.isNumber)
        }, in: width), width: width)
    }

    static func cells(of stock: HistoryViewModel.Stock) -> [Cell] {
        [
            Cell(text: stock.name, isBold: true), Cell(text: stock.trades, ink: .muted), Cell(text: stock.commission, ink: .muted),
            Cell(text: stock.realized, ink: Cell.ink(stock.tone))
        ]
    }
}
