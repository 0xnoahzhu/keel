import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// `Book` tab of the details pane (`PLAN.md` A04, `detail.html`, `trade-book-and-tape-dark.png`): the SMART depth ladder
/// beside the Time & Sales tape, or above it when the pane is narrower than `600 pt`.
@MainActor
public final class OrderBookAndTapeView: KeelFlippedView, KeelThemeable {
    public let bookPane: OrderBookPaneView
    public let tapePane: TimeAndSalesPaneView

    public var theme: KeelTheme {
        didSet {
            bookPane.theme = theme
            tapePane.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public var isSideBySide = true {
        didSet {
            needsLayout = true
            needsDisplay = true
        }
    }

    public init(localizer: Localizer, theme: KeelTheme = .default) {
        self.theme = theme
        self.bookPane = OrderBookPaneView(localizer: localizer, theme: theme)
        self.tapePane = TimeAndSalesPaneView(localizer: localizer, theme: theme)
        super.init(frame: .zero)
        addSubview(bookPane)
        addSubview(tapePane)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private var bookFrame: CGRect {
        if isSideBySide {
            // The hairline beside it is part of its width.
            return CGRect(x: 0, y: 0, width: min(420, (bounds.width * 0.52).rounded()) - 0.5, height: bounds.height)
        }
        return CGRect(x: 0, y: 0, width: bounds.width, height: (bounds.height * 0.6).rounded())
    }

    override public func layout() {
        super.layout()
        let place = PageLeadingLayout(width: bounds.width)
        let book = bookFrame
        bookPane.frame = book
        if isSideBySide {
            tapePane.frame = place.rect(x: book.maxX + 0.5, y: 0, width: max(0, bounds.width - book.maxX - 0.5), height: bounds.height)
        } else {
            tapePane.frame = CGRect(x: 0, y: book.maxY + 1, width: bounds.width, height: max(0, bounds.height - book.maxY - 1))
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()
        theme.line.setFill()
        let place = PageLeadingLayout(width: bounds.width)
        if isSideBySide {
            place.rect(x: bookFrame.maxX, y: 0, width: 0.5, height: bounds.height).fill()
        } else {
            CGRect(x: 0, y: bookFrame.maxY, width: bounds.width, height: 0.5).fill()
        }
    }
}

// MARK: - Shared pane parts

/// Metrics and pieces both panes of the `Book` tab share.
@MainActor
private enum BookTabParts {
    static let padding: CGFloat = 10
    static let headHeight: CGFloat = 30
    static let noteHeight: CGFloat = 18
    static let columnHeadHeight: CGFloat = 22
    static let rowHeight: CGFloat = 22
    static var columnHeadFont: NSFont { KeelTypography.systemFont(ofSize: 11, weight: .semibold) }
    static var noteFont: NSFont { KeelTypography.font(.callout) }
    static var valueFont: NSFont { KeelTypography.font(.body) }

    /// The title of a pane with its tags; returns where the next element may start.
    static func drawHead(title: String, tags: [KeelTagModel], place: PageLeadingLayout, theme: KeelTheme) {
        let font = KeelTypography.font(.headline, emphasized: true)
        var x = padding
        let width = ceil(KeelTypography.measureSingleLine(title, font: font).width) + 2
        place.draw(title, in: CGRect(x: x, y: 0, width: width, height: headHeight), font: font, color: theme.text)
        x += width + 6
        for tag in tags {
            let size = KeelTagView.measuredSize(for: tag)
            KeelTagView.draw(
                model: tag,
                in: place.rect(x: x, y: (headHeight - size.height) * 0.5, width: size.width, height: size.height),
                theme: theme
            )
            x += size.width + 6
        }
    }

    static func drawNotes(_ notes: [String], place: PageLeadingLayout, theme: KeelTheme) -> CGFloat {
        var y = headHeight
        for note in notes {
            place.draw(
                note,
                in: CGRect(x: padding, y: y, width: place.width - padding * 2, height: noteHeight),
                font: noteFont,
                color: theme.warning
            )
            y += noteHeight
        }
        return y
    }

    static func drawEmpty(_ text: String, top: CGFloat, height: CGFloat, width: CGFloat, theme: KeelTheme) {
        KeelTypography.drawWrapped(
            text,
            in: CGRect(x: padding, y: top + 14, width: max(0, width - padding * 2), height: max(0, height - top - 14)),
            style: .body,
            color: theme.muted,
            alignment: .left
        )
    }

    /// The room that the longest of `texts` needs. Digits are equally wide, so the longest text is the widest.
    static func width(ofLongest texts: [String], font: NSFont) -> CGFloat {
        guard let longest = texts.max(by: { $0.count < $1.count }) else { return 0 }
        return ceil(KeelTypography.measureSingleLine(longest, font: font).width) + 1
    }

    static func hairline(y: CGFloat, width: CGFloat, theme: KeelTheme) {
        theme.line.setFill()
        CGRect(x: 0, y: y - 0.5, width: width, height: 0.5).fill()
    }
}

// MARK: - Order Book

/// The SMART depth ladder: bids left and asks right with their size bars growing from the middle, or one column under
/// `380 pt`. A click puts the price into the order ticket; nothing is ever sent from here.
@MainActor
public final class OrderBookPaneView: KeelFlippedView, KeelThemeable {
    public struct RowPlacement {
        public let row: TradeOrderBookRowViewModel
        public let frame: CGRect
    }

    public var viewModel: TradeOrderBookViewModel? {
        didSet {
            guard oldValue != viewModel else { return }
            startFlashIfNeeded()
            needsDisplay = true
        }
    }

    public var localizer: Localizer {
        didSet { needsDisplay = true }
    }

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    public var onPickLevel: ((TradeOrderBookRowViewModel) -> Void)?
    public var onFlashEnded: (() -> Void)?

    private var hoveredRowId: String?
    private var flashingRowId: String?
    private var flashAmount: CGFloat = 0
    private var flashTask: Task<Void, Never>?
    private var trackingAreaRef: NSTrackingArea?

    init(localizer: Localizer, theme: KeelTheme) {
        self.localizer = localizer
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(false)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private var place: PageLeadingLayout {
        PageLeadingLayout(width: bounds.width)
    }

    private var ladderTop: CGFloat {
        BookTabParts.headHeight + CGFloat(viewModel?.bannerNotes.count ?? 0) * BookTabParts.noteHeight
    }

    private var isTwoSided: Bool {
        viewModel?.isSideBySideWideLayout == true
    }

    /// The rungs that have room above the lines at the foot, which take two rows each when the text is large or the pane narrow.
    private var shownRungs: (asks: [TradeOrderBookRowViewModel], bids: [TradeOrderBookRowViewModel]) {
        guard let vm = viewModel else { return ([], []) }
        let room = bounds.height - footerHeights.reduce(0, +) - ladderTop - BookTabParts.columnHeadHeight - 24
        let count = max(1, Int(room / BookTabParts.rowHeight) / (isTwoSided ? 1 : 2))
        // One below the other, the best ask stands last.
        return (Array(isTwoSided ? vm.asksTop.prefix(count) : vm.asksTop.suffix(count)), Array(vm.bids.prefix(count)))
    }

    /// The rungs with their places in this view.
    public var rowPlacements: [RowPlacement] {
        guard viewModel?.isUnavailable == false else { return [] }
        let rungs = shownRungs
        let rowHeight = BookTabParts.rowHeight
        let firstY = ladderTop + BookTabParts.columnHeadHeight
        if isTwoSided {
            let half = bounds.width * 0.5
            let bids = rungs.bids.enumerated().map { index, row in
                RowPlacement(row: row, frame: place.rect(x: 0, y: firstY + CGFloat(index) * rowHeight, width: half, height: rowHeight))
            }
            let asks = rungs.asks.enumerated().map { index, row in
                RowPlacement(row: row, frame: place.rect(x: half, y: firstY + CGFloat(index) * rowHeight, width: half, height: rowHeight))
            }
            return bids + asks
        }
        let asks = rungs.asks.enumerated().map { index, row in
            RowPlacement(row: row, frame: CGRect(x: 0, y: firstY + CGFloat(index) * rowHeight, width: bounds.width, height: rowHeight))
        }
        let bidsY = firstY + CGFloat(rungs.asks.count) * rowHeight + 24
        let bids = rungs.bids.enumerated().map { index, row in
            RowPlacement(row: row, frame: CGRect(x: 0, y: bidsY + CGFloat(index) * rowHeight, width: bounds.width, height: rowHeight))
        }
        return asks + bids
    }

    private var spreadFrame: CGRect {
        let rungs = shownRungs
        let firstY = ladderTop + BookTabParts.columnHeadHeight
        let rows = isTwoSided ? max(rungs.asks.count, rungs.bids.count) : rungs.asks.count
        return CGRect(x: 0, y: firstY + CGFloat(rows) * BookTabParts.rowHeight, width: bounds.width, height: 24)
    }

    private var ladderBottom: CGFloat {
        max(spreadFrame.maxY, rowPlacements.map(\.frame.maxY).max() ?? 0)
    }

    private func placement(at point: CGPoint) -> RowPlacement? {
        rowPlacements.first { $0.frame.contains(point) }
    }

    // MARK: - Pointer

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

    override public func mouseMoved(with event: NSEvent) {
        hover(at: convert(event.locationInWindow, from: nil))
    }

    override public func mouseExited(with event: NSEvent) {
        hover(at: nil)
    }

    func hover(at point: CGPoint?) {
        let hit = point.flatMap { placement(at: $0) }
        toolTip = hit?.row.tooltip ?? point.flatMap { point in
            footerPlacements.first { $0.frame.contains(point) }?.line.tooltip
        }
        let nextId = (hit?.row.isInteractive == true) ? hit?.row.id : nil
        if nextId != hoveredRowId {
            hoveredRowId = nextId
            needsDisplay = true
        }
    }

    override public func mouseDown(with event: NSEvent) {
        press(at: convert(event.locationInWindow, from: nil))
    }

    /// Puts the price of the rung under `point` into the order ticket.
    public func press(at point: CGPoint) {
        guard let hit = placement(at: point), hit.row.isInteractive else { return }
        onPickLevel?(hit.row)
    }

    override public func accessibilityChildren() -> [Any]? {
        var children: [PageAccessibilityElement] = []
        for placed in rowPlacements {
            let row = placed.row
            let sideWord = localizer.string(row.side == .ask ? "tradeDetail.ask" : "tradeDetail.bid")
            let pick: @MainActor () -> Void = { [weak self] in self?.onPickLevel?(row) }
            children.append(PageAccessibilityElement.make(
                label: ["\(sideWord) \(row.priceText)", row.sizeText, row.venueName].spokenList(),
                rect: placed.frame,
                in: self,
                onPress: row.isInteractive ? pick : nil
            ))
        }
        return children
    }

    // MARK: - Flash of a picked price

    private func startFlashIfNeeded() {
        let flashing = (viewModel?.asksTop ?? []).first(where: \.isFlashing) ?? (viewModel?.bids ?? []).first(where: \.isFlashing)
        guard let flashing else {
            flashTask?.cancel()
            flashTask = nil
            flashingRowId = nil
            return
        }
        let key = "\(flashing.side.rawValue)\(flashing.priceText)"
        guard key != flashingRowId else { return }
        flashingRowId = key
        flashTask?.cancel()
        flashAmount = 1
        flashTask = Task { @MainActor [weak self] in
            let steps = 26
            for step in 1...steps {
                try? await Task.sleep(for: .milliseconds(650 / steps))
                guard let self, !Task.isCancelled else { return }
                self.flashAmount = 1 - CGFloat(step) / CGFloat(steps)
                self.needsDisplay = true
            }
            guard let self else { return }
            self.flashTask = nil
            self.onFlashEnded?()
        }
    }

    // MARK: - Drawing

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()
        guard let vm = viewModel else { return }
        let place = self.place

        let tags = vm.isDelayed ? [KeelTagModel(text: localizer.string("tradeDetail.delayed"), tone: .warning)] : []
        BookTabParts.drawHead(title: localizer.string("tradeDetail.orderBook"), tags: tags, place: place, theme: theme)
        let top = BookTabParts.drawNotes(vm.bannerNotes, place: place, theme: theme)
        if vm.isUnavailable {
            BookTabParts.drawEmpty(vm.unavailableMessage ?? "", top: top, height: bounds.height, width: bounds.width, theme: theme)
            return
        }

        drawColumnHeads(y: top, place: place)
        for placed in rowPlacements {
            drawRow(placed)
        }
        if let spread = vm.spreadText {
            theme.sunk.setFill()
            spreadFrame.fill()
            KeelTypography.drawSingleLine(
                spread,
                in: spreadFrame.insetBy(dx: BookTabParts.padding, dy: 0),
                font: KeelTypography.font(.callout),
                color: theme.text,
                alignment: .center
            )
        }
        if isTwoSided {
            theme.line.setFill()
            CGRect(x: bounds.midX - 0.5, y: top, width: 0.5, height: spreadFrame.minY - top).fill()
        }
        drawFooter()
    }

    private struct Columns {
        let price: CGRect
        let size: CGRect
        let venue: CGRect
    }

    /// What the longest price and the longest size need.
    private var figureWidths: (price: CGFloat, size: CGFloat) {
        let rows = (viewModel?.bids ?? []) + (viewModel?.asksTop ?? [])
        return (
            BookTabParts.width(ofLongest: rows.map(\.priceText), font: BookTabParts.valueFont),
            BookTabParts.width(ofLongest: rows.map(\.sizeText), font: BookTabParts.valueFont)
        )
    }

    private var venueRoom: CGFloat {
        let rows = (viewModel?.bids ?? []) + (viewModel?.asksTop ?? [])
        return BookTabParts.width(ofLongest: rows.map(\.venueName), font: BookTabParts.noteFont)
    }

    /// Column boxes of a rung in `frame`, measured inside that frame. Price and size share the room; a price over
    /// `1,000` takes from the size what that can spare.
    private func columns(in frame: CGRect, side: TradeOrderBookRowViewModel.Side) -> Columns {
        let pad = BookTabParts.padding
        let gap: CGFloat = 6
        // The name of an exchange is never cut: `DRCTEDGE` is wider than the room of the design.
        let venueWidth = max(isTwoSided ? 56 : 64, venueRoom)
        let half = max(0, (frame.width - pad * 2 - venueWidth - gap * 2) * 0.5)
        let needed = figureWidths
        let price = min(max(half, needed.price), max(half, half * 2 - needed.size))
        let size = half * 2 - price
        let inner = PageLeadingLayout(width: frame.width)
        func box(_ x: CGFloat, _ width: CGFloat) -> CGRect {
            inner.rect(x: x, y: 0, width: width, height: frame.height).offsetBy(dx: frame.minX, dy: frame.minY)
        }
        if isTwoSided && side == .bid {
            return Columns(
                price: box(pad + venueWidth + gap + size + gap, price),
                size: box(pad + venueWidth + gap, size),
                venue: box(pad, venueWidth)
            )
        }
        return Columns(
            price: box(pad, price),
            size: box(pad + price + gap, size),
            venue: box(pad + half * 2 + gap * 2, venueWidth)
        )
    }

    private func drawColumnHeads(y: CGFloat, place: PageLeadingLayout) {
        let height = BookTabParts.columnHeadHeight
        let font = BookTabParts.columnHeadFont
        func heads(in frame: CGRect, side: TradeOrderBookRowViewModel.Side, title: String) {
            let cols = columns(in: frame, side: side)
            KeelTypography.drawSingleLine(title, in: cols.price, font: font, color: theme.muted, alignment: place.trailing)
            KeelTypography.drawSingleLine(localizer.string("tradeDetail.size"), in: cols.size, font: font, color: theme.muted, alignment: place.trailing)
            KeelTypography.drawSingleLine(
                localizer.string("tradeDetail.venue"),
                in: cols.venue,
                font: KeelTypography.systemFont(ofSize: 12, weight: .semibold),
                color: theme.muted,
                alignment: place.leading
            )
        }
        if isTwoSided {
            let half = bounds.width * 0.5
            heads(in: place.rect(x: 0, y: y, width: half, height: height), side: .bid, title: localizer.string("tradeDetail.bid"))
            heads(in: place.rect(x: half, y: y, width: half, height: height), side: .ask, title: localizer.string("tradeDetail.ask"))
        } else {
            heads(in: CGRect(x: 0, y: y, width: bounds.width, height: height), side: .ask, title: localizer.string("tradeDetail.price"))
        }
        BookTabParts.hairline(y: y + height, width: bounds.width, theme: theme)
    }

    private func drawRow(_ placed: RowPlacement) {
        let row = placed.row
        let frame = placed.frame
        let isAsk = row.side == .ask
        let ink = isAsk ? theme.fall : theme.rise

        if "\(row.side.rawValue)\(row.priceText)" == flashingRowId {
            if theme.reduceMotion {
                KeelDrawing.strokeRoundedRect(frame.insetBy(dx: 1, dy: 1), radius: 2, lineWidth: 1.5, color: theme.tint)
            } else if flashAmount > 0 {
                theme.tint.withAlphaComponent(flashAmount).setFill()
                frame.fill(using: .sourceOver)
            }
        } else if row.id == hoveredRowId {
            theme.hoverOverlay.setFill()
            frame.fill(using: .sourceOver)
        }

        // Bars grow outwards from the middle of the ladder; in one column they grow from the trailing edge.
        let barWidth = (frame.width * CGFloat(row.barWidthPercent) / 100).rounded()
        let isAtLeft = isTwoSided && isAsk
        KeelDrawing.fillRoundedRect(
            CGRect(x: isAtLeft ? frame.minX : frame.maxX - barWidth, y: frame.minY + 3, width: barWidth, height: frame.height - 6),
            radius: 3,
            color: ink.withAlphaComponent(0.15)
        )

        let cols = columns(in: frame, side: row.side)
        let trailing = place.trailing
        KeelTypography.drawSingleLine(row.priceText, in: cols.price, font: BookTabParts.valueFont, color: ink, alignment: trailing)
        KeelTypography.drawSingleLine(row.sizeText, in: cols.size, font: BookTabParts.valueFont, color: theme.text, alignment: trailing)
        KeelTypography.drawSingleLine(row.venueName, in: cols.venue, font: BookTabParts.noteFont, color: theme.muted, alignment: place.leading)
    }

    // MARK: - Lines under the ladder

    private var footerHeights: [CGFloat] {
        guard let vm = viewModel, !vm.isUnavailable else { return [] }
        let width = max(0, bounds.width - BookTabParts.padding * 2)
        return vm.footerLines.map { line in
            KeelTypography.measureSingleLine(line.text, font: BookTabParts.noteFont).width > width ? 34 : 18
        }
    }

    var footerPlacements: [(line: TradeOrderBookFooterLineViewModel, frame: CGRect)] {
        guard let vm = viewModel, !vm.isUnavailable else { return [] }
        let width = max(0, bounds.width - BookTabParts.padding * 2)
        let heights = footerHeights
        // At the foot of the pane; in a low one they come after the ladder, and what has no room is cut off below.
        var y = max(bounds.height - heights.reduce(0, +), ladderBottom)
        return zip(vm.footerLines, heights).map { line, height in
            defer { y += height }
            return (line, CGRect(x: BookTabParts.padding, y: y, width: width, height: height))
        }
    }

    private func drawFooter() {
        for placed in footerPlacements {
            if placed.frame.height > 18 {
                KeelTypography.drawWrapped(
                    placed.line.text,
                    in: CGRect(x: placed.frame.minX, y: placed.frame.minY + 1, width: placed.frame.width, height: 32),
                    style: .callout,
                    color: theme.muted,
                    alignment: place.leading
                )
            } else {
                KeelTypography.drawSingleLine(
                    placed.line.text,
                    in: placed.frame,
                    font: BookTabParts.noteFont,
                    color: theme.muted,
                    alignment: place.leading
                )
            }
        }
    }
}

// MARK: - Time & Sales

/// The last trades, newest first. The list stands still while the pointer is over it and counts what arrives meanwhile.
@MainActor
public final class TimeAndSalesPaneView: KeelFlippedView, KeelThemeable {
    public var viewModel: TradeTapeViewModel? {
        didSet {
            guard oldValue != viewModel else { return }
            setAccessibilityValue(viewModel?.caption ?? "")
            needsDisplay = true
        }
    }

    public var localizer: Localizer {
        didSet {
            setAccessibilityLabel(localizer.string("tradeDetail.timeAndSales"))
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    /// True when the pointer enters the tape, false when it leaves.
    public var onHoverChanged: ((Bool) -> Void)?

    private var trackingAreaRef: NSTrackingArea?

    init(localizer: Localizer, theme: KeelTheme) {
        self.localizer = localizer
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(localizer.string("tradeDetail.timeAndSales"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private var place: PageLeadingLayout {
        PageLeadingLayout(width: bounds.width)
    }

    /// Tags beside the caption: what has arrived since the tape stands still.
    public var queuedBadgeText: String? {
        guard let vm = viewModel, vm.isPausedOnHover, vm.queuedPrintsCount > 0 else { return nil }
        return localizer.format("tradeDetail.queued", KeelFormat.integer(vm.queuedPrintsCount))
    }

    private struct Columns {
        let time: CGRect
        let price: CGRect
        let size: CGRect
        let venue: CGRect
    }

    /// Time, price and size: as wide as in the design, wider where a head or a figure needs more.
    var columnWidths: [CGFloat] {
        let rows = viewModel?.rows ?? []
        let smallest: [CGFloat] = bounds.width >= 420 ? [90, 110, 70] : [70, 68, 38]
        let heads = ["tradeDetail.timeET", "tradeDetail.price", "tradeDetail.size"].map {
            BookTabParts.width(ofLongest: [localizer.string($0)], font: BookTabParts.columnHeadFont)
        }
        let figures = [
            BookTabParts.width(ofLongest: rows.map(\.timeText), font: BookTabParts.noteFont),
            BookTabParts.width(ofLongest: rows.map(\.priceWithGlyphText), font: BookTabParts.valueFont),
            BookTabParts.width(ofLongest: rows.map(\.sizeText), font: BookTabParts.valueFont)
        ]
        return smallest.indices.map { max(smallest[$0], heads[$0], figures[$0]) }
    }

    private func columns(_ widths: [CGFloat], y: CGFloat, height: CGFloat) -> Columns {
        let gap: CGFloat = bounds.width >= 420 ? 6 : 4
        let pad = BookTabParts.padding
        var x = pad
        var boxes: [CGRect] = []
        for width in widths {
            boxes.append(CGRect(x: x, y: y, width: width, height: height))
            x += width + gap
        }
        return Columns(
            time: boxes[0],
            price: boxes[1],
            size: boxes[2],
            venue: CGRect(x: x, y: y, width: max(0, bounds.width - x - pad), height: height)
        )
    }

    private var rowsTop: CGFloat {
        BookTabParts.headHeight
            + CGFloat(viewModel?.bannerNotes.count ?? 0) * BookTabParts.noteHeight
            + BookTabParts.columnHeadHeight
    }

    // MARK: - Pointer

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
        onHoverChanged?(true)
    }

    override public func mouseExited(with event: NSEvent) {
        toolTip = nil
        onHoverChanged?(false)
    }

    override public func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = Int(floor((point.y - rowsTop) / BookTabParts.rowHeight))
        if let rows = viewModel?.rows, rows.indices.contains(index), point.y >= rowsTop {
            toolTip = rows[index].tooltip
        } else {
            toolTip = localizer.string("tradeDetail.tapeStreams")
        }
    }

    override public func accessibilityChildren() -> [Any]? {
        (viewModel?.rows ?? []).enumerated().map { index, row in
            PageAccessibilityElement.make(
                label: row.gapText.map { [$0, row.tooltip].spokenList() }
                    ?? [row.timeText, row.priceWithGlyphText, row.tooltip, row.sizeText, row.venueName].spokenList(),
                rect: CGRect(x: 0, y: rowsTop + CGFloat(index) * BookTabParts.rowHeight, width: bounds.width, height: BookTabParts.rowHeight),
                in: self
            )
        }
    }

    // MARK: - Drawing

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()
        guard let vm = viewModel else { return }
        let place = self.place

        var tags: [KeelTagModel] = []
        if vm.isDelayed { tags.append(KeelTagModel(text: localizer.string("tradeDetail.delayed"), tone: .warning)) }
        if vm.isHalted { tags.append(KeelTagModel(text: localizer.string("tradeDetail.halted"), tone: .danger)) }
        BookTabParts.drawHead(title: localizer.string("tradeDetail.timeAndSales"), tags: tags, place: place, theme: theme)
        drawCaption(vm, tags: tags, place: place)

        let top = BookTabParts.drawNotes(vm.bannerNotes, place: place, theme: theme)
        if vm.isUnavailable {
            BookTabParts.drawEmpty(vm.unavailableMessage ?? "", top: top, height: bounds.height, width: bounds.width, theme: theme)
            return
        }

        let widths = columnWidths
        let heads = columns(widths, y: top, height: BookTabParts.columnHeadHeight)
        let headFont = BookTabParts.columnHeadFont
        place.draw(localizer.string("tradeDetail.timeET"), in: heads.time, font: headFont, color: theme.muted)
        place.draw(localizer.string("tradeDetail.price"), in: heads.price, font: headFont, color: theme.muted, atEnd: true)
        place.draw(localizer.string("tradeDetail.size"), in: heads.size, font: headFont, color: theme.muted, atEnd: true)
        place.draw(localizer.string("tradeDetail.venue"), in: heads.venue, font: headFont, color: theme.muted)
        BookTabParts.hairline(y: top + BookTabParts.columnHeadHeight, width: bounds.width, theme: theme)

        let legendTop = bounds.height - 18
        for (index, row) in vm.rows.enumerated() {
            let y = rowsTop + CGFloat(index) * BookTabParts.rowHeight
            guard y + BookTabParts.rowHeight <= legendTop else { break }
            if let gap = row.gapText {
                drawGap(gap, y: y)
                continue
            }
            let cols = columns(widths, y: y, height: BookTabParts.rowHeight)
            place.draw(row.timeText, in: cols.time, font: BookTabParts.noteFont, color: theme.muted)
            place.draw(row.priceWithGlyphText, in: cols.price, font: BookTabParts.valueFont, color: ink(for: row.tone), atEnd: true)
            place.draw(row.sizeText, in: cols.size, font: BookTabParts.valueFont, color: theme.text, atEnd: true)
            place.draw(row.venueName, in: cols.venue, font: BookTabParts.noteFont, color: theme.muted)
        }
        drawLegend(y: legendTop, place: place)
    }

    /// The break between two prints, on a ground of its own across all columns.
    private func drawGap(_ text: String, y: CGFloat) {
        let row = CGRect(x: 0, y: y, width: bounds.width, height: BookTabParts.rowHeight)
        KeelDrawing.fillRoundedRect(row.insetBy(dx: 6, dy: 2), radius: 5, color: theme.selectedRowOverlay)
        KeelTypography.drawSingleLine(
            text, in: row.insetBy(dx: BookTabParts.padding, dy: 0), font: BookTabParts.noteFont, color: theme.muted, alignment: .center
        )
    }

    private func ink(for tone: SemanticValueTone) -> NSColor {
        switch tone {
        case .positive: return theme.rise
        case .negative: return theme.fall
        default: return theme.text
        }
    }

    /// The caption as it was drawn last; empty when it had no room (for tests).
    private(set) var shownCaption = ""

    private func drawCaption(_ vm: TradeTapeViewModel, tags stateTags: [KeelTagModel], place: PageLeadingLayout) {
        let height = BookTabParts.headHeight
        let title = localizer.string("tradeDetail.timeAndSales")
        let titleEnd = BookTabParts.padding + KeelTypography.measureSingleLine(title, font: KeelTypography.font(.headline, emphasized: true)).width
            + stateTags.reduce(0) { $0 + KeelTagView.measuredSize(for: $1).width + 6 } + (stateTags.isEmpty ? 0 : 2)
        shownCaption = ""
        guard vm.isPausedOnHover else {
            let room = max(0, bounds.width - titleEnd - 8 - BookTabParts.padding)
            func width(_ font: NSFont) -> CGFloat { KeelTypography.measureSingleLine(vm.caption, font: font).width }
            let fits = width(KeelTypography.font(.callout)) <= room
            // Beside Delayed or Halted there is room for the caption or there is none: it is never written across them (A122).
            guard !vm.caption.isEmpty, fits || width(KeelTypography.systemFont(ofSize: 11)) <= room else { return }
            shownCaption = vm.caption
            place.draw(
                vm.caption,
                in: CGRect(x: titleEnd + 8, y: 0, width: room, height: height),
                font: fits ? KeelTypography.font(.callout) : KeelTypography.systemFont(ofSize: 11),
                color: theme.muted,
                atEnd: true
            )
            return
        }
        var tags = [KeelTagModel(text: vm.caption, tone: .info)]
        if let queued = queuedBadgeText {
            tags.append(KeelTagModel(text: queued, tone: .neutral))
        }
        var end = bounds.width - BookTabParts.padding
        for tag in tags {
            let size = KeelTagView.measuredSize(for: tag)
            guard end - size.width >= titleEnd + 6 else { break }
            KeelTagView.draw(
                model: tag,
                in: place.rect(x: end - size.width, y: (height - size.height) * 0.5, width: size.width, height: size.height),
                theme: theme
            )
            end -= size.width + 6
        }
    }

    private func drawLegend(y: CGFloat, place: PageLeadingLayout) {
        let font = BookTabParts.noteFont
        var x = BookTabParts.padding
        let items: [(text: String, color: NSColor)] = [
            ("\u{25B2} \(localizer.string("tradeDetail.atAsk"))", theme.rise),
            ("\u{25BC} \(localizer.string("tradeDetail.atBid"))", theme.fall),
            ("\u{2022} \(localizer.string("tradeDetail.between"))", theme.muted)
        ]
        for item in items {
            let width = KeelTypography.measureSingleLine(item.text, font: font).width
            place.draw(item.text, in: CGRect(x: x, y: y, width: width, height: 18), font: font, color: item.color)
            x += width + 10
        }
    }
}
