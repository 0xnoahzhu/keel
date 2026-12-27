import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// `Book` tab of the details pane (`PLAN.md` A04, `detail.html`, `trade-book-and-tape-dark.png`): the SMART depth ladder
/// beside the Time & Sales tape, or above it when the pane is narrower than `600 pt`.
@MainActor
public final class OrderBookAndTapeView: KeelGroundView, KeelThemeable {
    public let bookPane: OrderBookPaneView
    public let tapePane: TimeAndSalesPaneView

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            bookPane.theme = theme
            tapePane.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public var isSideBySide = true {
        didSet {
            guard isSideBySide != oldValue else { return }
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
            // The hairline beside it is part of its width; widened for Menlo prices & sizes (`A153`).
            return CGRect(x: 0, y: 0, width: min(468, (bounds.width * 0.52).rounded()) - 0.5, height: bounds.height)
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

    override public var isOpaque: Bool { true }
    override public var ground: NSColor { theme.background }

    override public var lines: [KeelGroundLine] {
        let place = isSideBySide
            ? PageLeadingLayout(width: bounds.width).rect(x: bookFrame.maxX, y: 0, width: 0.5, height: bounds.height)
            : CGRect(x: 0, y: bookFrame.maxY, width: bounds.width, height: 0.5)
        return [KeelGroundLine(place, theme.line)]
    }
}

// MARK: - Shared pane parts

/// Metrics and pieces both panes of the `Book` tab share.
@MainActor
private enum BookTabParts {
    static let padding: CGFloat = 10
    static let headHeight: CGFloat = 32
    static let noteHeight: CGFloat = 18
    static let columnHeadHeight: CGFloat = 24
    static let rowHeight: CGFloat = 24
    static let spreadHeight: CGFloat = 26
    static var columnHeadFont: NSFont { KeelTypography.systemFont(ofSize: 11, weight: .semibold) }
    static var noteFont: NSFont { KeelTypography.font(.callout) }
    static var footerFont: NSFont { KeelTypography.font(.subheadline) }
    static var valueFont: NSFont { KeelTypography.figures(.body) }
    static var timeFont: NSFont { KeelTypography.figures(.callout) }
    static var spreadFigureFont: NSFont { KeelTypography.figures(.callout) }

    /// The title of a pane with its tags; returns where the next element may start.
    static func drawHead(title: String, titleWidth: CGFloat? = nil, tags: [KeelTagModel], place: PageLeadingLayout, theme: KeelTheme) {
        let font = KeelTypography.font(.headline, emphasized: true)
        var x = padding
        let width = titleWidth ?? (ceil(KeelTypography.measureSingleLine(title, font: font).width) + 2)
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

    static func drawNotes(_ notes: [String], place: PageLeadingLayout, maxHeight: CGFloat, theme: KeelTheme) -> CGFloat {
        var y = headHeight
        for note in notes {
            guard y + noteHeight <= maxHeight else { break }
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

    /// The room that the widest of `texts` needs.
    static func width(ofLongest texts: [String], font: NSFont) -> CGFloat {
        let widest = texts.reduce(CGFloat(0)) { max($0, KeelTypography.measureSingleLine($1, font: font).width) }
        return widest > 0 ? ceil(widest) + 1 : 0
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

    /// Underlying symbol currently shown in this book, used to cancel a mid-press pick if the symbol changes (`PLAN.md` A182).
    public var symbol: String = "" {
        didSet {
            guard symbol != oldValue else { return }
            if pointerGuard.hasActivePress {
                validateActivePress()
            }
        }
    }

    public var viewModel: TradeOrderBookViewModel? {
        didSet {
            guard oldValue != viewModel else { return }
            invalidateMetricsCache()
            if pointerGuard.hasActivePress {
                validateActivePress()
            }
            startFlashIfNeeded()
            needsDisplay = true
        }
    }

    public var localizer: Localizer {
        didSet {
            guard localizer != oldValue else { return }
            cachedTitleWidth = nil
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet { if theme != oldValue { needsDisplay = true } }
    }

    override public var isOpaque: Bool { true }

    public var onPickLevel: ((TradeOrderBookRowViewModel) -> Void)?
    public var onFlashEnded: (() -> Void)?

    private struct BookPressAction: Equatable {
        let symbol: String
        let row: TradeOrderBookRowViewModel
    }

    /// No 0.6 s post-move wait here (`A182`): remembers the rung at `mouseDown` and fills the ticket on `mouseUp` inside the book.
    private let pointerGuard = KeelPointerGuard<String, String, KeelPointerNoPlace, BookPressAction>(guardInterval: 0)
    private var hoveredRowId: String?
    private var flashingRowId: String?
    private var flashAmount: CGFloat = 0
    private var flashTask: Task<Void, Never>?
    private var trackingAreaRef: NSTrackingArea?
    private var cachedFigureWidths: (price: CGFloat, size: CGFloat)?
    private var cachedVenueRoom: CGFloat?
    private var cachedFooterWidth: CGFloat = -1
    private var cachedFooterHeights: [CGFloat] = []
    private var cachedTitleWidth: CGFloat?

    private func invalidateMetricsCache() {
        cachedFigureWidths = nil
        cachedVenueRoom = nil
        cachedFooterWidth = -1
        cachedFooterHeights = []
    }

    init(localizer: Localizer, theme: KeelTheme) {
        self.localizer = localizer
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(false)
        setAccessibilityRole(.group)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            self?.cancelPointerState(clearHover: clearHover)
        }
    }

    private func cancelPointerState(clearHover: Bool) {
        let had = pointerGuard.hasActivePress || pointerGuard.isSwallowingPress || (clearHover && hoveredRowId != nil)
        pointerGuard.noteSurfaceLostPointer()
        if clearHover {
            hoveredRowId = nil
            toolTip = nil
        }
        if had { needsDisplay = true }
    }

    private func validateActivePress() {
        let currentSymbol = symbol
        let isAvailable = viewModel?.isUnavailable == false
        if pointerGuard.validatePress(isStillValid: { press in
            isAvailable && press.thing == currentSymbol
        }) {
            needsDisplay = true
        }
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

    private static let footerTopGap: CGFloat = 6
    private static let footerBottomMargin: CGFloat = 8

    private struct LadderLayout {
        let asks: [TradeOrderBookRowViewModel]
        let bids: [TradeOrderBookRowViewModel]
        let showsColumnHeads: Bool
        let showsSpread: Bool
        let visibleFooterCount: Int
    }

    private var ladderLayout: LadderLayout {
        guard let vm = viewModel, !vm.isUnavailable else {
            return LadderLayout(asks: [], bids: [], showsColumnHeads: false, showsSpread: false, visibleFooterCount: 0)
        }
        let top = ladderTop
        let showsColumnHeads = top + BookTabParts.columnHeadHeight <= bounds.height
        guard showsColumnHeads else {
            return LadderLayout(asks: [], bids: [], showsColumnHeads: false, showsSpread: false, visibleFooterCount: 0)
        }
        let firstY = top + BookTabParts.columnHeadHeight
        let avail = max(0, bounds.height - firstY)
        let rowH = BookTabParts.rowHeight
        let spreadH: CGFloat = vm.spreadText != nil ? BookTabParts.spreadHeight : 0
        let fHeights = footerHeights
        /// The air above and below the lines at the foot (`A153`).
        let footerAir: CGFloat = fHeights.isEmpty ? 0 : Self.footerTopGap + Self.footerBottomMargin
        let totalFooterH = fHeights.reduce(0, +) + footerAir
        let pairH: CGFloat = isTwoSided ? rowH : rowH * 2

        func slice(_ count: Int) -> (asks: [TradeOrderBookRowViewModel], bids: [TradeOrderBookRowViewModel]) {
            (Array(isTwoSided ? vm.asksTop.prefix(count) : vm.asksTop.suffix(count)), Array(vm.bids.prefix(count)))
        }

        if avail - spreadH - totalFooterH >= pairH {
            let count = max(1, Int((avail - spreadH - totalFooterH) / pairH))
            let rungs = slice(count)
            return LadderLayout(asks: rungs.asks, bids: rungs.bids, showsColumnHeads: true, showsSpread: vm.spreadText != nil, visibleFooterCount: fHeights.count)
        }
        if !fHeights.isEmpty, avail - spreadH - fHeights[0] - footerAir >= pairH {
            var footerCount = 0
            var usedFooterH: CGFloat = footerAir
            // Notes give way strictly from the back (`A158`): never skip an overflowing line to count a shorter one after it.
            for h in fHeights {
                guard avail - spreadH - (usedFooterH + h) >= pairH else { break }
                usedFooterH += h
                footerCount += 1
            }
            let count = max(1, Int((avail - spreadH - usedFooterH) / pairH))
            let rungs = slice(count)
            return LadderLayout(asks: rungs.asks, bids: rungs.bids, showsColumnHeads: true, showsSpread: vm.spreadText != nil, visibleFooterCount: footerCount)
        }
        if spreadH > 0, avail - spreadH >= pairH {
            let count = max(1, Int((avail - spreadH) / pairH))
            let rungs = slice(count)
            return LadderLayout(asks: rungs.asks, bids: rungs.bids, showsColumnHeads: true, showsSpread: true, visibleFooterCount: 0)
        }
        if avail >= pairH {
            let count = max(1, Int(avail / pairH))
            let rungs = slice(count)
            return LadderLayout(asks: rungs.asks, bids: rungs.bids, showsColumnHeads: true, showsSpread: false, visibleFooterCount: 0)
        }
        if !isTwoSided, avail >= rowH {
            return LadderLayout(asks: Array(vm.asksTop.suffix(1)), bids: [], showsColumnHeads: true, showsSpread: false, visibleFooterCount: 0)
        }
        return LadderLayout(asks: [], bids: [], showsColumnHeads: true, showsSpread: false, visibleFooterCount: 0)
    }

    /// The rungs with their places in this view.
    public var rowPlacements: [RowPlacement] {
        rowPlacements(for: ladderLayout)
    }

    private func rowPlacements(for layout: LadderLayout) -> [RowPlacement] {
        guard viewModel?.isUnavailable == false else { return [] }
        let rowHeight = BookTabParts.rowHeight
        let firstY = ladderTop + BookTabParts.columnHeadHeight
        if isTwoSided {
            let half = bounds.width * 0.5
            let bids = layout.bids.enumerated().map { index, row in
                RowPlacement(row: row, frame: place.rect(x: 0, y: firstY + CGFloat(index) * rowHeight, width: half, height: rowHeight))
            }
            let asks = layout.asks.enumerated().map { index, row in
                RowPlacement(row: row, frame: place.rect(x: half, y: firstY + CGFloat(index) * rowHeight, width: half, height: rowHeight))
            }
            return bids + asks
        }
        let asks = layout.asks.enumerated().map { index, row in
            RowPlacement(row: row, frame: CGRect(x: 0, y: firstY + CGFloat(index) * rowHeight, width: bounds.width, height: rowHeight))
        }
        let bidsY = firstY + CGFloat(layout.asks.count) * rowHeight + (layout.showsSpread ? BookTabParts.spreadHeight : 0)
        let bids = layout.bids.enumerated().map { index, row in
            RowPlacement(row: row, frame: CGRect(x: 0, y: bidsY + CGFloat(index) * rowHeight, width: bounds.width, height: rowHeight))
        }
        return asks + bids
    }

    private func spreadFrame(for layout: LadderLayout) -> CGRect {
        let firstY = ladderTop + BookTabParts.columnHeadHeight
        let rows = isTwoSided ? max(layout.asks.count, layout.bids.count) : layout.asks.count
        return CGRect(x: 0, y: firstY + CGFloat(rows) * BookTabParts.rowHeight, width: bounds.width, height: layout.showsSpread ? BookTabParts.spreadHeight : 0)
    }

    private func ladderBottom(spread: CGRect, placements: [RowPlacement]) -> CGFloat {
        max(spread.maxY, placements.map(\.frame.maxY).max() ?? (ladderTop + BookTabParts.columnHeadHeight))
    }

    private func placement(at point: CGPoint) -> RowPlacement? {
        rowPlacements.first { $0.frame.contains(point) }
    }

    // MARK: - Pointer

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard trackingAreaRef == nil else { return }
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
        guard !event.modifierFlags.contains(.control) else { return }
        let winPt = event.locationInWindow
        guard KeelPointer.isExposedAt(winPt, in: self) else { return }
        let pt = convert(winPt, from: nil)
        guard let hit = placement(at: pt), hit.row.isInteractive else {
            pointerGuard.cancelPress()
            return
        }
        let currentSymbol = symbol
        let spot = KeelPointerGuard<String, String, KeelPointerNoPlace, BookPressAction>.Spot(
            windowPoint: winPt,
            isInside: true,
            thing: currentSymbol,
            control: hit.row.id,
            place: .init()
        )
        if pointerGuard.beginPress(at: spot, action: BookPressAction(symbol: currentSymbol, row: hit.row)) {
            hoveredRowId = hit.row.id
            needsDisplay = true
        }
    }

    override public func mouseDragged(with event: NSEvent) {
        guard pointerGuard.hasActivePress else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let inside = visibleRect.intersection(bounds).contains(pt)
        if pointerGuard.dragPress(isOverPressedControl: inside) {
            needsDisplay = true
        }
    }

    override public func mouseUp(with event: NSEvent) {
        guard pointerGuard.hasActivePress || pointerGuard.isSwallowingPress else { return }
        let winPt = event.locationInWindow
        let pt = convert(winPt, from: nil)
        let isExposed = KeelPointer.isExposedAt(winPt, in: self)
        let inside = visibleRect.intersection(bounds).contains(pt)
        let currentSymbol = symbol
        let isAvailable = viewModel?.isUnavailable == false
        let picked = pointerGuard.endPress(isExposed: isExposed) { press in
            inside && isAvailable && press.thing == currentSymbol
        }
        hover(at: (inside && isExposed) ? pt : nil)
        needsDisplay = true
        if let picked {
            onPickLevel?(picked.row)
        }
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
        guard let vm = viewModel, bounds.height >= BookTabParts.headHeight else { return }
        let place = self.place

        let tags = vm.isDelayed ? [KeelTagModel(text: localizer.string("tradeDetail.delayed"), tone: .warning)] : []
        let title = localizer.string("tradeDetail.orderBook")
        let titleW: CGFloat
        if let cachedTitleWidth {
            titleW = cachedTitleWidth
        } else {
            titleW = ceil(KeelTypography.measureSingleLine(title, font: KeelTypography.font(.headline, emphasized: true)).width) + 2
            cachedTitleWidth = titleW
        }
        BookTabParts.drawHead(title: title, titleWidth: titleW, tags: tags, place: place, theme: theme)
        let top = BookTabParts.drawNotes(vm.bannerNotes, place: place, maxHeight: bounds.height, theme: theme)
        if vm.isUnavailable {
            BookTabParts.drawEmpty(vm.unavailableMessage ?? "", top: top, height: bounds.height, width: bounds.width, theme: theme)
            return
        }

        let layout = ladderLayout
        guard layout.showsColumnHeads else { return }
        let halfW = isTwoSided ? bounds.width * 0.5 : bounds.width
        let bidColsBase = columns(in: CGRect(x: 0, y: 0, width: halfW, height: BookTabParts.rowHeight), side: .bid)
        let askColsBase = columns(in: CGRect(x: 0, y: 0, width: halfW, height: BookTabParts.rowHeight), side: .ask)
        drawColumnHeads(y: top, place: place, bidBase: bidColsBase, askBase: askColsBase)
        let placements = rowPlacements(for: layout)
        let maxCumulative = max(1, (layout.bids + layout.asks).map(\.cumulativeSize).max() ?? 1)
        for placed in placements where placed.frame.intersects(dirtyRect) {
            let base = (isTwoSided && placed.row.side == .bid) ? bidColsBase : askColsBase
            drawRow(placed, maxCumulative: maxCumulative, baseColumns: base)
        }
        let spreadRect = spreadFrame(for: layout)
        if layout.showsSpread, let spread = vm.spreadText {
            theme.sunk.setFill()
            spreadRect.fill()
            drawSpread(spread, in: spreadRect.insetBy(dx: BookTabParts.padding, dy: 0))
        }
        if isTwoSided {
            let lineBottom = layout.showsSpread ? spreadRect.minY : (placements.map(\.frame.maxY).max() ?? (top + BookTabParts.columnHeadHeight))
            if lineBottom > top {
                theme.line.setFill()
                CGRect(x: bounds.midX - 0.5, y: top, width: 0.5, height: lineBottom - top).fill()
            }
        }
        drawFooter(footerPlacements(for: layout, spread: spreadRect, placements: placements))
    }

    private struct Columns {
        let price: CGRect
        let size: CGRect
        let venue: CGRect

        func shifted(dx: CGFloat, dy: CGFloat, height: CGFloat) -> Columns {
            Columns(
                price: CGRect(x: price.minX + dx, y: dy, width: price.width, height: height),
                size: CGRect(x: size.minX + dx, y: dy, width: size.width, height: height),
                venue: CGRect(x: venue.minX + dx, y: dy, width: venue.width, height: height)
            )
        }
    }

    /// What the longest price and the longest size need.
    private var figureWidths: (price: CGFloat, size: CGFloat) {
        if let cachedFigureWidths { return cachedFigureWidths }
        let rows = (viewModel?.bids ?? []) + (viewModel?.asksTop ?? [])
        let measured = (
            BookTabParts.width(ofLongest: rows.map(\.priceText), font: BookTabParts.valueFont),
            BookTabParts.width(ofLongest: rows.map(\.sizeText), font: BookTabParts.valueFont)
        )
        cachedFigureWidths = measured
        return measured
    }

    private var venueRoom: CGFloat {
        if let cachedVenueRoom { return cachedVenueRoom }
        let rows = (viewModel?.bids ?? []) + (viewModel?.asksTop ?? [])
        let measured = BookTabParts.width(ofLongest: rows.map(\.venueName), font: BookTabParts.noteFont)
        cachedVenueRoom = measured
        return measured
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

    private func drawSpread(_ spread: String, in rect: CGRect) {
        if let firstDigit = spread.firstIndex(where: \.isNumber) {
            let prefix = String(spread[..<firstDigit])
            let figures = String(spread[firstDigit...])
            let prefixW = KeelTypography.measureSingleLine(prefix, font: BookTabParts.noteFont).width
            let figW = KeelTypography.measureSingleLine(figures, font: BookTabParts.spreadFigureFont).width
            let totalW = prefixW + figW
            if totalW <= rect.width {
                let startX = rect.midX - totalW * 0.5
                KeelTypography.drawSingleLine(prefix, in: CGRect(x: startX, y: rect.minY, width: prefixW + 1, height: rect.height), font: BookTabParts.noteFont, color: theme.text, alignment: .left)
                KeelTypography.drawSingleLine(figures, in: CGRect(x: startX + prefixW, y: rect.minY, width: figW + 1, height: rect.height), font: BookTabParts.spreadFigureFont, color: theme.text, alignment: .left)
                return
            }
        }
        KeelTypography.drawSingleLine(spread, in: rect, font: BookTabParts.noteFont, color: theme.text, alignment: .center)
    }

    private func drawColumnHeads(y: CGFloat, place: PageLeadingLayout, bidBase: Columns, askBase: Columns) {
        let height = BookTabParts.columnHeadHeight
        let font = BookTabParts.columnHeadFont
        func heads(in frame: CGRect, base: Columns, title: String) {
            let cols = base.shifted(dx: frame.minX, dy: frame.minY, height: frame.height)
            KeelTypography.drawSingleLine(title, in: cols.price, font: font, color: theme.muted, alignment: place.trailing)
            KeelTypography.drawSingleLine(localizer.string("tradeDetail.size"), in: cols.size, font: font, color: theme.muted, alignment: place.trailing)
            KeelTypography.drawSingleLine(
                localizer.string("tradeDetail.venue"),
                in: cols.venue,
                font: font,
                color: theme.muted,
                alignment: place.leading
            )
        }
        if isTwoSided {
            let half = bounds.width * 0.5
            heads(in: place.rect(x: 0, y: y, width: half, height: height), base: bidBase, title: localizer.string("tradeDetail.bid"))
            heads(in: place.rect(x: half, y: y, width: half, height: height), base: askBase, title: localizer.string("tradeDetail.ask"))
        } else {
            heads(in: CGRect(x: 0, y: y, width: bounds.width, height: height), base: askBase, title: localizer.string("tradeDetail.price"))
        }
        BookTabParts.hairline(y: y + height, width: bounds.width, theme: theme)
    }

    private func drawRow(_ placed: RowPlacement, maxCumulative: Int, baseColumns: Columns) {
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
        } else if pointerGuard.visuallyPressedControl != nil,
                  let active = pointerGuard.activePress?.action.row,
                  active.side == row.side, active.priceText == row.priceText {
            theme.selectedRowOverlay.setFill()
            frame.fill(using: .sourceOver)
        } else if row.id == hoveredRowId {
            theme.hoverOverlay.setFill()
            frame.fill(using: .sourceOver)
        }

        // Bars grow outwards from the middle of the ladder; in one column they grow from the trailing edge.
        let fraction = max(0.02, min(1, CGFloat(row.cumulativeSize) / CGFloat(max(1, maxCumulative))))
        let barWidth = (frame.width * fraction).rounded()
        let isAtLeft = isTwoSided && isAsk
        KeelDrawing.fillRoundedRect(
            CGRect(x: isAtLeft ? frame.minX : frame.maxX - barWidth, y: frame.minY + 3, width: barWidth, height: frame.height - 6),
            radius: 3,
            color: ink.withAlphaComponent(0.15)
        )

        let cols = baseColumns.shifted(dx: frame.minX, dy: frame.minY, height: frame.height)
        let trailing = place.trailing
        KeelTypography.drawSingleLine(row.priceText, in: cols.price, font: BookTabParts.valueFont, color: ink, alignment: trailing)
        KeelTypography.drawSingleLine(row.sizeText, in: cols.size, font: BookTabParts.valueFont, color: theme.text, alignment: trailing)
        KeelTypography.drawSingleLine(row.venueName, in: cols.venue, font: BookTabParts.noteFont, color: theme.muted, alignment: place.leading)
    }

    // MARK: - Lines under the ladder

    private static func footerLineHeight(_ text: String, width: CGFloat) -> CGFloat {
        guard width > 0 else { return 16 }
        if KeelTypography.measureSingleLine(text, font: BookTabParts.footerFont).width <= width {
            return 16
        }
        let attrs = KeelTypography.attributes(
            style: .subheadline,
            color: .labelColor,
            alignment: .left,
            lineBreakMode: .byWordWrapping
        )
        let height = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: .usesLineFragmentOrigin,
            attributes: attrs
        ).height
        return max(16, ceil(height) + 3)
    }

    private var footerHeights: [CGFloat] {
        guard let vm = viewModel, !vm.isUnavailable else { return [] }
        let width = max(0, bounds.width - BookTabParts.padding * 2)
        if abs(cachedFooterWidth - width) <= 0.5, cachedFooterHeights.count == vm.footerLines.count {
            return cachedFooterHeights
        }
        let heights = vm.footerLines.map { Self.footerLineHeight($0.text, width: width) }
        cachedFooterWidth = width
        cachedFooterHeights = heights
        return heights
    }

    var footerPlacements: [(line: TradeOrderBookFooterLineViewModel, frame: CGRect)] {
        let layout = ladderLayout
        return footerPlacements(for: layout, spread: spreadFrame(for: layout), placements: rowPlacements(for: layout))
    }

    private func footerPlacements(
        for layout: LadderLayout,
        spread: CGRect,
        placements: [RowPlacement]
    ) -> [(line: TradeOrderBookFooterLineViewModel, frame: CGRect)] {
        guard let vm = viewModel, !vm.isUnavailable else { return [] }
        let count = layout.visibleFooterCount
        guard count > 0 else { return [] }
        let width = max(0, bounds.width - BookTabParts.padding * 2)
        let heights = Array(footerHeights.prefix(count))
        let lines = Array(vm.footerLines.prefix(count))
        let bottom = ladderBottom(spread: spread, placements: placements)
        // Pinned to the foot of the pane when there is room, and never cut in half at low heights.
        var y = max(bounds.height - heights.reduce(0, +) - Self.footerBottomMargin, bottom + Self.footerTopGap)
        let maxY = bounds.height - Self.footerBottomMargin + 0.5
        var placed: [(line: TradeOrderBookFooterLineViewModel, frame: CGRect)] = []
        placed.reserveCapacity(lines.count)
        for (line, height) in zip(lines, heights) {
            guard y + height <= maxY else { break }
            placed.append((line, CGRect(x: BookTabParts.padding, y: y, width: width, height: height)))
            y += height
        }
        return placed
    }

    private func drawFooter(_ placements: [(line: TradeOrderBookFooterLineViewModel, frame: CGRect)]) {
        for placed in placements {
            if placed.frame.height > 16 {
                KeelTypography.drawWrapped(
                    placed.line.text,
                    in: CGRect(x: placed.frame.minX, y: placed.frame.minY + 1, width: placed.frame.width, height: placed.frame.height - 1),
                    style: .subheadline,
                    color: theme.muted,
                    alignment: place.leading
                )
            } else {
                KeelTypography.drawSingleLine(
                    placed.line.text,
                    in: placed.frame,
                    font: BookTabParts.footerFont,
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
            cachedColumnWidthsKey = nil
            cachedCaptionWidths = nil
            setAccessibilityValue(viewModel?.caption ?? "")
            needsDisplay = true
        }
    }

    public var localizer: Localizer {
        didSet {
            guard localizer != oldValue else { return }
            cachedColumnWidthsKey = nil
            cachedLegendItems = nil
            cachedTitleWidth = nil
            cachedCaptionWidths = nil
            setAccessibilityLabel(localizer.string("tradeDetail.timeAndSales"))
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet { if theme != oldValue { needsDisplay = true } }
    }

    override public var isOpaque: Bool { true }

    /// True when the pointer enters the tape, false when it leaves.
    public var onHoverChanged: ((Bool) -> Void)?

    private var trackingAreaRef: NSTrackingArea?
    private var cachedColumnWidthsKey: Bool?
    private var cachedColumnWidths: [CGFloat] = []
    private var cachedLegendItems: [(text: String, width: CGFloat)]?
    private var cachedTitleWidth: CGFloat?
    private var cachedCaptionWidths: (text: String, callout: CGFloat, compact: CGFloat)?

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

    /// Time, price and size: as wide as in the design (scaled for Menlo), wider where a head or a figure needs more.
    var columnWidths: [CGFloat] {
        let isWide = bounds.width >= 420
        if cachedColumnWidthsKey == isWide, cachedColumnWidths.count == 3 {
            return cachedColumnWidths
        }
        let rows = viewModel?.rows ?? []
        let timeMin: CGFloat = localizer.clock.isNewYork ? (isWide ? 98 : 78) : (isWide ? 118 : 112)
        let smallest: [CGFloat] = isWide ? [timeMin, 122, 78] : [timeMin, 76, 46]
        let heads = [
            localizer.timeColumnHeaderSpace,
            localizer.string("tradeDetail.price"),
            localizer.string("tradeDetail.size")
        ].map {
            BookTabParts.width(ofLongest: [$0], font: BookTabParts.columnHeadFont)
        }
        let timeSamples = localizer.clock.isNewYork
            ? rows.map(\.timeText)
            : rows.map(\.timeText) + [localizer.widest12HourTimeSample(withSeconds: true, withWeekday: true)]
        let figures = [
            BookTabParts.width(ofLongest: timeSamples, font: BookTabParts.timeFont),
            BookTabParts.width(ofLongest: rows.map(\.priceWithGlyphText), font: BookTabParts.valueFont),
            BookTabParts.width(ofLongest: rows.map(\.sizeText), font: BookTabParts.valueFont)
        ]
        let widths = smallest.indices.map { max(smallest[$0], heads[$0], figures[$0]) }
        cachedColumnWidthsKey = isWide
        cachedColumnWidths = widths
        return widths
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

    private var showsColumnHeads: Bool {
        rowsTop <= bounds.height
    }

    private var showsLegend: Bool {
        showsColumnHeads && rowsTop + BookTabParts.rowHeight + Self.legendHeight <= bounds.height
    }

    /// Number of complete trade rows that fit cleanly in `bounds.height` without cutting any row or legend in half.
    public var visibleRowCount: Int {
        guard showsColumnHeads, let rows = viewModel?.rows, viewModel?.isUnavailable == false else { return 0 }
        let rowsLimit = showsLegend ? bounds.height - Self.legendHeight : bounds.height
        return min(rows.count, max(0, Int(floor((rowsLimit - rowsTop) / BookTabParts.rowHeight))))
    }

    // MARK: - Pointer

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard trackingAreaRef == nil else { return }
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
        if let rows = viewModel?.rows, index >= 0, index < visibleRowCount, point.y >= rowsTop {
            toolTip = rows[index].tooltip
        } else {
            toolTip = localizer.string("tradeDetail.tapeStreams")
        }
    }

    override public func accessibilityChildren() -> [Any]? {
        (viewModel?.rows.prefix(visibleRowCount) ?? []).enumerated().map { index, row in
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
        guard let vm = viewModel, bounds.height >= BookTabParts.headHeight else { return }
        let place = self.place

        var tags: [KeelTagModel] = []
        if vm.isDelayed { tags.append(KeelTagModel(text: localizer.string("tradeDetail.delayed"), tone: .warning)) }
        if vm.isHalted { tags.append(KeelTagModel(text: localizer.string("tradeDetail.halted"), tone: .danger)) }
        let title = localizer.string("tradeDetail.timeAndSales")
        let titleW: CGFloat
        if let cachedTitleWidth {
            titleW = cachedTitleWidth
        } else {
            titleW = ceil(KeelTypography.measureSingleLine(title, font: KeelTypography.font(.headline, emphasized: true)).width) + 2
            cachedTitleWidth = titleW
        }
        BookTabParts.drawHead(title: title, titleWidth: titleW, tags: tags, place: place, theme: theme)
        drawCaption(vm, titleWidth: titleW - 2, tags: tags, place: place)

        let top = BookTabParts.drawNotes(vm.bannerNotes, place: place, maxHeight: bounds.height, theme: theme)
        if vm.isUnavailable {
            BookTabParts.drawEmpty(vm.unavailableMessage ?? "", top: top, height: bounds.height, width: bounds.width, theme: theme)
            return
        }

        guard showsColumnHeads else { return }
        let widths = columnWidths
        let heads = columns(widths, y: top, height: BookTabParts.columnHeadHeight)
        let headFont = BookTabParts.columnHeadFont
        place.draw(localizer.timeColumnHeaderSpace, in: heads.time, font: headFont, color: theme.muted)
        place.draw(localizer.string("tradeDetail.price"), in: heads.price, font: headFont, color: theme.muted, atEnd: true)
        place.draw(localizer.string("tradeDetail.size"), in: heads.size, font: headFont, color: theme.muted, atEnd: true)
        place.draw(localizer.string("tradeDetail.venue"), in: heads.venue, font: headFont, color: theme.muted)
        BookTabParts.hairline(y: top + BookTabParts.columnHeadHeight, width: bounds.width, theme: theme)

        let count = visibleRowCount
        for (index, row) in vm.rows.prefix(count).enumerated() {
            let y = rowsTop + CGFloat(index) * BookTabParts.rowHeight
            guard y + BookTabParts.rowHeight >= dirtyRect.minY, y <= dirtyRect.maxY else { continue }
            if let gap = row.gapText {
                drawGap(gap, y: y)
                continue
            }
            let cols = columns(widths, y: y, height: BookTabParts.rowHeight)
            place.draw(row.timeText, in: cols.time, font: BookTabParts.timeFont, color: theme.muted)
            place.draw(row.priceWithGlyphText, in: cols.price, font: BookTabParts.valueFont, color: ink(for: row.tone), atEnd: true)
            place.draw(row.sizeText, in: cols.size, font: BookTabParts.valueFont, color: theme.text, atEnd: true)
            place.draw(row.venueName, in: cols.venue, font: BookTabParts.noteFont, color: theme.muted)
        }
        if showsLegend {
            drawLegend(y: bounds.height - Self.legendHeight, place: place)
        }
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

    private func drawCaption(_ vm: TradeTapeViewModel, titleWidth: CGFloat, tags stateTags: [KeelTagModel], place: PageLeadingLayout) {
        let height = BookTabParts.headHeight
        let titleEnd = BookTabParts.padding + titleWidth
            + stateTags.reduce(0) { $0 + KeelTagView.measuredSize(for: $1).width + 6 } + (stateTags.isEmpty ? 0 : 2)
        shownCaption = ""
        guard vm.isPausedOnHover else {
            let room = max(0, bounds.width - titleEnd - 8 - BookTabParts.padding)
            guard !vm.caption.isEmpty else { return }
            let calloutW: CGFloat
            let compactW: CGFloat
            if let cached = cachedCaptionWidths, cached.text == vm.caption {
                calloutW = cached.callout
                compactW = cached.compact
            } else {
                calloutW = KeelTypography.measureSingleLine(vm.caption, font: KeelTypography.font(.callout)).width
                compactW = KeelTypography.measureSingleLine(vm.caption, font: KeelTypography.systemFont(ofSize: 11)).width
                cachedCaptionWidths = (vm.caption, calloutW, compactW)
            }
            let fits = calloutW <= room
            // Beside Delayed or Halted there is room for the caption or there is none: it is never written across them (A122).
            guard fits || compactW <= room else { return }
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

    private static let legendHeight: CGFloat = 22

    private func drawLegend(y: CGFloat, place: PageLeadingLayout) {
        let font = BookTabParts.noteFont
        let measured: [(text: String, width: CGFloat)]
        if let cachedLegendItems {
            measured = cachedLegendItems
        } else {
            let texts = [
                "\u{25B2} \(localizer.string("tradeDetail.atAsk"))",
                "\u{25BC} \(localizer.string("tradeDetail.atBid"))",
                "\u{2022} \(localizer.string("tradeDetail.between"))"
            ]
            measured = texts.map { ($0, KeelTypography.measureSingleLine($0, font: font).width) }
            cachedLegendItems = measured
        }
        let colors = [theme.rise, theme.fall, theme.muted]
        var x = BookTabParts.padding
        for (item, color) in zip(measured, colors) {
            place.draw(item.text, in: CGRect(x: x, y: y, width: item.width, height: 18), font: font, color: color)
            x += item.width + 10
        }
    }
}
