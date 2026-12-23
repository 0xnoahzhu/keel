import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Resolved horizontal column geometry across `Calls | Strike | Puts`.
@MainActor
public struct OptionChainColumnGeometry: Sendable, Hashable {
    public let callRects: [CGRect]
    public let strikeRect: CGRect
    public let putRects: [CGRect]

    public init(callRects: [CGRect], strikeRect: CGRect, putRects: [CGRect]) {
        self.callRects = callRects
        self.strikeRect = strikeRect
        self.putRects = putRects
    }

    static let narrowestStrikeWidth: CGFloat = 64

    public static func resolve(
        calls: [OptionColumnHead],
        puts: [OptionColumnHead],
        totalWidth: CGFloat,
        strikeBaseWidth: CGFloat = OptionChainTableView.strikeBaseWidth
    ) -> OptionChainColumnGeometry {
        guard totalWidth > 0 else {
            return OptionChainColumnGeometry(callRects: [], strikeRect: .zero, putRects: [])
        }
        // Bid and Ask alone may still want more than a very narrow page has: then every column gives a little.
        let wanted = (calls + puts).reduce(0) { $0 + CGFloat($1.id.minimumWidth) }
        let shrink = min(1, max(0, totalWidth - narrowestStrikeWidth) / max(1, wanted))
        let strikeBaseWidth = min(strikeBaseWidth, max(narrowestStrikeWidth, totalWidth - wanted))
        let callMinWidths = calls.map { CGFloat($0.id.minimumWidth) * shrink }
        let putMinWidths = puts.map { CGFloat($0.id.minimumWidth) * shrink }
        let totalMin = callMinWidths.reduce(0, +) + strikeBaseWidth + putMinWidths.reduce(0, +)
        let totalWeight = CGFloat(calls.count + puts.count) + 1.2
        let extra = max(0, totalWidth - totalMin)
        let perShare = totalWeight > 0 ? (extra / totalWeight) : 0

        var cursorX: CGFloat = 0
        var callRects: [CGRect] = []
        callRects.reserveCapacity(calls.count)
        for minW in callMinWidths {
            let w = (minW + perShare).rounded()
            callRects.append(CGRect(x: cursorX, y: 0, width: w, height: 1))
            cursorX += w
        }

        let putWidths = putMinWidths.map { ($0 + perShare).rounded() }
        let putTotal = putWidths.reduce(0, +)
        let strikeW = max(narrowestStrikeWidth, totalWidth - cursorX - putTotal)
        let strikeRect = CGRect(x: cursorX, y: 0, width: strikeW, height: 1)
        cursorX += strikeW

        var putRects: [CGRect] = []
        putRects.reserveCapacity(puts.count)
        for (idx, w) in putWidths.enumerated() {
            let actualW = (idx == putWidths.count - 1) ? max(0, totalWidth - cursorX) : w
            putRects.append(CGRect(x: cursorX, y: 0, width: actualW, height: 1))
            cursorX += actualW
        }

        return OptionChainColumnGeometry(
            callRects: callRects,
            strikeRect: strikeRect,
            putRects: putRects
        )
    }
}

/// Interactive `Calls | Strike | Puts` option chain table with ITM shading, dashed `±1σ` expected-move lines & yellow
/// strike rails, spot `Buy 100 sh`/`Sell 100 sh` stock-leg row, held (`+5`/`−2P`), working (`W`), and `Adj` tags,
/// Ask/Bid strategy leg badges, right-click contract menu, and keyboard cursor (`PLAN.md` A07, `options.html` `.op-tbl`).
@MainActor
public final class OptionChainTableView: KeelFlippedView, KeelThemeable {
    public static let headerHeight: CGFloat = 26
    public static let rowHeight: CGFloat = 26
    public static let strikeBaseWidth: CGFloat = 96

    public var columnHeads: (calls: [OptionColumnHead], strike: String, puts: [OptionColumnHead]) {
        didSet {
            headerView.columnHeads = columnHeads
            documentView.columnHeads = columnHeads
            needsLayout = true
            needsDisplay = true
        }
    }

    public var rows: [OptionChainRowItem] {
        didSet {
            documentView.rows = rows
            updateDocumentFrame()
            needsDisplay = true
        }
    }

    public var isFrozen: Bool = false {
        didSet {
            documentView.isFrozen = isFrozen
        }
    }

    public var spotHelpText: String = "" {
        didSet { documentView.spotHelpText = spotHelpText }
    }

    public var addBuySharesHelpText: String = "" {
        didSet { documentView.addBuySharesHelpText = addBuySharesHelpText }
    }

    public var addSellSharesHelpText: String = "" {
        didSet { documentView.addSellSharesHelpText = addSellSharesHelpText }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            headerView.theme = theme
            documentView.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public var onClickOptionCell: ((Double, OptionRight, OrderSide) -> Void)?
    public var onRightClickOptionCell: ((Double, OptionRight, CGPoint) -> Void)?
    public var onRightClickHeader: ((CGPoint) -> Void)?
    public var onAddStockLeg: ((OrderSide) -> Void)?
    public var onFocusChanged: ((Bool) -> Void)?
    public var onKeyInput: ((KeyInputEvent) -> Bool)?
    /// The chain was scrolled, or its height changed: other strikes are in view.
    public var onVisibleRowsChanged: (() -> Void)?
    private var reportedStrikes: [Double] = []

    /// The strikes whose rows can be seen, whole or in part.
    public var visibleStrikes: [Double] {
        let shown = scrollView.contentView.bounds
        guard shown.height > 0 else { return [] }
        let first = max(0, Int(((shown.minY - 2) / Self.rowHeight).rounded(.down)))
        let last = min(rows.count, Int(((shown.maxY - 2) / Self.rowHeight).rounded(.up)))
        guard first < last else { return [] }
        return rows[first..<last].compactMap { item in
            if case .strike(let row) = item { row.id } else { nil }
        }
    }

    @objc private func visibleAreaDidChange() {
        let strikes = visibleStrikes
        guard strikes != reportedStrikes else { return }
        reportedStrikes = strikes
        onVisibleRowsChanged?()
    }

    private let headerView: OptionChainHeaderRowView
    private let scrollView = OptionsScrollView()
    private let documentView: OptionChainRowsDocumentView
    private var lastAutoScrolledKey: String = ""

    public init(
        columnHeads: (calls: [OptionColumnHead], strike: String, puts: [OptionColumnHead]) = ([], Localizer.english.string("options.column.strike"), []),
        rows: [OptionChainRowItem] = [],
        theme: KeelTheme = .default
    ) {
        self.columnHeads = columnHeads
        self.rows = rows
        self.theme = theme
        self.headerView = OptionChainHeaderRowView(columnHeads: columnHeads, theme: theme)
        self.documentView = OptionChainRowsDocumentView(columnHeads: columnHeads, rows: rows, theme: theme)
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.documentView = documentView

        addSubview(headerView)
        addSubview(scrollView)
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.contentView.postsFrameChangedNotifications = true
        for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(visibleAreaDidChange), name: name, object: scrollView.contentView
            )
        }

        headerView.onRightClick = { [weak self] ptInHeader in
            guard let self else { return }
            let pt = self.convert(ptInHeader, from: self.headerView)
            self.onRightClickHeader?(pt)
        }

        documentView.onClickOptionCell = { [weak self] strike, right, side in
            self?.onClickOptionCell?(strike, right, side)
        }
        documentView.onRightClickOptionCell = { [weak self] strike, right, ptInDoc in
            guard let self else { return }
            let pt = self.convert(ptInDoc, from: self.documentView)
            self.onRightClickOptionCell?(strike, right, pt)
        }
        documentView.onAddStockLeg = { [weak self] side in
            self?.onAddStockLeg?(side)
        }
        documentView.onFocusChanged = { [weak self] focused in
            self?.onFocusChanged?(focused)
        }
        documentView.onKeyInput = { [weak self] event in
            self?.onKeyInput?(event) ?? false
        }

        setAccessibilityElement(true)
        setAccessibilityRole(.table)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// The rows, which hear the keys.
    var keyboardView: NSView { documentView }

    /// Makes the chain canvas focused for keyboard navigation (`←/→`, `⌥←/⌥→`, `↑/↓`, `Return`, `B`, `S`).
    public func focusChain() {
        documentView.takeKeyboard()
        onFocusChanged?(true)
    }

    /// Scrolls the chain once per `(symbol, expiryId)` so the spot/ATM row sits centered when rows exceed viewport height (`options.js` `scrollAtm`).
    public func autoScrollToSpotIfNeeded(key: String) {
        guard !key.isEmpty, key != lastAutoScrolledKey, !rows.isEmpty else { return }
        let viewportH = scrollView.contentView.bounds.height
        guard viewportH > 0 else { return }
        lastAutoScrolledKey = key

        let targetIdx = rows.firstIndex(where: {
            if case .spot = $0 { return true }
            return false
        }) ?? rows.firstIndex(where: {
            if case .strike(let r) = $0 { return r.isAtTheMoney }
            return false
        }) ?? (rows.count / 2)

        scrollToMiddle(rowAt: targetIdx)
    }

    /// Brings the row of `strike` to the middle; false while it is not there yet.
    func centerStrike(_ strike: Double) -> Bool {
        guard scrollView.contentView.bounds.height > 0, let index = rows.firstIndex(where: {
            if case .strike(let row) = $0 { return abs(row.id - strike) < 1e-6 }
            return false
        }) else { return false }
        scrollToMiddle(rowAt: index)
        return true
    }

    private func scrollToMiddle(rowAt targetIdx: Int) {
        let viewportH = scrollView.contentView.bounds.height
        let totalH = documentView.frame.height
        guard totalH > viewportH else {
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            return
        }
        let targetY = min(
            max(0, CGFloat(targetIdx) * Self.rowHeight + Self.rowHeight * 0.5 - viewportH * 0.5),
            max(0, totalH - viewportH)
        )
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: targetY))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// Ensures the row for `strike` is scrolled into the visible clip view after `↑`/`↓` cursor movement.
    public func scrollStrikeIntoView(_ strike: Double) {
        guard let idx = rows.firstIndex(where: {
            if case .strike(let s) = $0 { return abs(s.id - strike) < 1e-6 }
            return false
        }) else { return }
        let rowRect = documentView.rowFrame(at: idx)
        documentView.scrollToVisible(rowRect)
    }

    // MARK: - Deterministic Cell & Spot Geometry Accessors (in `OptionChainTableView` Coordinates)

    public func cellFrame(strike: Double, right: OptionRight, column: OptionChainColumn) -> CGRect? {
        guard let docRect = documentView.cellFrame(strike: strike, right: right, column: column) else {
            return nil
        }
        return convert(docRect, from: documentView)
    }

    public func strikeCellFrame(strike: Double) -> CGRect? {
        guard let docRect = documentView.strikeCellFrame(strike: strike) else {
            return nil
        }
        return convert(docRect, from: documentView)
    }

    public func spotBuyButtonFrame() -> CGRect? {
        guard let docRect = documentView.spotBuyButtonFrame() else {
            return nil
        }
        return convert(docRect, from: documentView)
    }

    public func spotSellButtonFrame() -> CGRect? {
        guard let docRect = documentView.spotSellButtonFrame() else {
            return nil
        }
        return convert(docRect, from: documentView)
    }

    override public func layout() {
        super.layout()
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        headerView.frame = CGRect(x: 0, y: 0, width: rect.width, height: Self.headerHeight)
        scrollView.frame = CGRect(
            x: 0,
            y: Self.headerHeight,
            width: rect.width,
            height: max(0, rect.height - Self.headerHeight)
        )
        updateDocumentFrame()
    }

    private func updateDocumentFrame() {
        let contentW = max(bounds.width, scrollView.contentSize.width)
        let contentH = max(
            scrollView.bounds.height,
            2 + CGFloat(rows.count) * Self.rowHeight + 12
        )
        documentView.frame = CGRect(x: 0, y: 0, width: contentW, height: contentH)
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()
    }
}

// MARK: - Sticky Header Row (`.op-th`)

@MainActor
private final class OptionChainHeaderRowView: KeelFlippedView, KeelThemeable {
    var columnHeads: (calls: [OptionColumnHead], strike: String, puts: [OptionColumnHead]) {
        didSet { needsDisplay = true }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onRightClick: ((CGPoint) -> Void)?

    init(
        columnHeads: (calls: [OptionColumnHead], strike: String, puts: [OptionColumnHead]),
        theme: KeelTheme
    ) {
        self.columnHeads = columnHeads
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func rightMouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        onRightClick?(pt)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            let pt = convert(event.locationInWindow, from: nil)
            onRightClick?(pt)
            return
        }
        super.mouseDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        theme.background.setFill()
        rect.fill()

        let geom = OptionChainColumnGeometry.resolve(
            calls: columnHeads.calls,
            puts: columnHeads.puts,
            totalWidth: rect.width
        )
        let font = KeelTypography.systemFont(ofSize: 11.5, weight: .semibold, tabularDigits: false)

        func drawSeparator(at x: CGFloat) {
            let path = NSBezierPath()
            path.lineWidth = 1.0
            path.move(to: CGPoint(x: x + 0.5, y: 7))
            path.line(to: CGPoint(x: x + 0.5, y: rect.height - 7))
            theme.tableHeaderSeparator.setStroke()
            path.stroke()
        }

        for (idx, head) in columnHeads.calls.enumerated() where idx < geom.callRects.count {
            let c = geom.callRects[idx]
            let cellRect = CGRect(x: c.minX + 6, y: 0, width: max(0, c.width - 12), height: rect.height)
            KeelTypography.drawSingleLine(head.title, in: cellRect, font: font, color: theme.muted, alignment: .right)
            drawSeparator(at: c.maxX)
        }

        let strikeCell = CGRect(
            x: geom.strikeRect.minX + 6,
            y: 0,
            width: max(0, geom.strikeRect.width - 12),
            height: rect.height
        )
        KeelTypography.drawSingleLine(
            columnHeads.strike,
            in: strikeCell,
            font: font,
            color: theme.muted,
            alignment: .center
        )
        drawSeparator(at: geom.strikeRect.maxX)

        for (idx, head) in columnHeads.puts.enumerated() where idx < geom.putRects.count {
            let c = geom.putRects[idx]
            let cellRect = CGRect(x: c.minX + 6, y: 0, width: max(0, c.width - 12), height: rect.height)
            KeelTypography.drawSingleLine(head.title, in: cellRect, font: font, color: theme.muted, alignment: .right)
            if idx < columnHeads.puts.count - 1 {
                drawSeparator(at: c.maxX)
            }
        }

        let bottom = NSBezierPath()
        bottom.lineWidth = 1.0
        bottom.move(to: CGPoint(x: 0, y: rect.maxY - 0.5))
        bottom.line(to: CGPoint(x: rect.maxX, y: rect.maxY - 0.5))
        theme.line.setStroke()
        bottom.stroke()
    }
}

/// Its scroller lies over the content: with one that takes room of its own the last column was cut off.
@MainActor
final class OptionsScrollView: NSScrollView {
    override func tile() {
        scrollerStyle = .overlay
        verticalScroller?.scrollerStyle = .overlay
        super.tile()
    }
}

// MARK: - Scrollable Chain Document View (`.op-body`)

@MainActor
private final class OptionChainRowsDocumentView: KeelFlippedView, KeelThemeable {
    enum HoverTarget: Equatable {
        case optionCell(rowIndex: Int, right: OptionRight, colIndex: Int)
        case spotBuy
        case spotSell
    }

    var columnHeads: (calls: [OptionColumnHead], strike: String, puts: [OptionColumnHead]) {
        didSet { needsDisplay = true }
    }

    var rows: [OptionChainRowItem] {
        didSet {
            // Another expiry has other strikes: the row under the pointer is not the one it was.
            if !rows.elementsEqual(oldValue, by: { $0.strike == $1.strike }) { hoverTarget = nil }
            needsDisplay = true
        }
    }

    var isFrozen: Bool = false {
        didSet { needsDisplay = true }
    }

    var spotHelpText: String = ""
    var addBuySharesHelpText: String = ""
    var addSellSharesHelpText: String = ""

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onClickOptionCell: ((Double, OptionRight, OrderSide) -> Void)?
    var onRightClickOptionCell: ((Double, OptionRight, CGPoint) -> Void)?
    var onAddStockLeg: ((OrderSide) -> Void)?
    var onFocusChanged: ((Bool) -> Void)?
    var onKeyInput: ((KeyInputEvent) -> Bool)?

    private var hoverTarget: HoverTarget?
    private var trackingAreaRef: NSTrackingArea?

    init(
        columnHeads: (calls: [OptionColumnHead], strike: String, puts: [OptionColumnHead]),
        rows: [OptionChainRowItem],
        theme: KeelTheme
    ) {
        self.columnHeads = columnHeads
        self.rows = rows
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocusChanged?(true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { onFocusChanged?(false) }
        return ok
    }

    func rowFrame(at index: Int) -> CGRect {
        CGRect(
            x: 0,
            y: 2 + CGFloat(index) * OptionChainTableView.rowHeight,
            width: bounds.width,
            height: OptionChainTableView.rowHeight
        )
    }

    func cellFrame(strike: Double, right: OptionRight, column: OptionChainColumn) -> CGRect? {
        guard let rowIdx = rows.firstIndex(where: {
            if case .strike(let s) = $0 { return abs(s.id - strike) < 1e-6 }
            return false
        }) else { return nil }
        let geom = OptionChainColumnGeometry.resolve(
            calls: columnHeads.calls,
            puts: columnHeads.puts,
            totalWidth: bounds.width
        )
        let rowR = rowFrame(at: rowIdx)
        switch right {
        case .call:
            guard let colIdx = columnHeads.calls.firstIndex(where: { $0.id == column }),
                  colIdx < geom.callRects.count else { return nil }
            let colR = geom.callRects[colIdx]
            return CGRect(x: colR.minX, y: rowR.minY, width: colR.width, height: rowR.height)
        case .put:
            guard let colIdx = columnHeads.puts.firstIndex(where: { $0.id == column }),
                  colIdx < geom.putRects.count else { return nil }
            let colR = geom.putRects[colIdx]
            return CGRect(x: colR.minX, y: rowR.minY, width: colR.width, height: rowR.height)
        }
    }

    func strikeCellFrame(strike: Double) -> CGRect? {
        guard let rowIdx = rows.firstIndex(where: {
            if case .strike(let s) = $0 { return abs(s.id - strike) < 1e-6 }
            return false
        }) else { return nil }
        let geom = OptionChainColumnGeometry.resolve(
            calls: columnHeads.calls,
            puts: columnHeads.puts,
            totalWidth: bounds.width
        )
        let rowR = rowFrame(at: rowIdx)
        return CGRect(
            x: geom.strikeRect.minX,
            y: rowR.minY,
            width: geom.strikeRect.width,
            height: rowR.height
        )
    }

    private func spotLayout(in rowRect: CGRect, strikeRect: CGRect, spot: OptionSpotRow) -> (
        buyButton: CGRect,
        pillRect: CGRect,
        sellButton: CGRect,
        legRect: CGRect?
    ) {
        let btnFont = KeelTypography.systemFont(ofSize: 11.5, weight: .medium, tabularDigits: true)
        let btnH: CGFloat = 20
        let btnY = rowRect.midY - btnH * 0.5

        let buyW = ceil(KeelTypography.measureSingleLine(spot.buyTitle, font: btnFont).width + 18)
        let sellW = ceil(KeelTypography.measureSingleLine(spot.sellTitle, font: btnFont).width + 18)

        let buyRect = CGRect(x: max(4, strikeRect.minX - 8 - buyW), y: btnY, width: buyW, height: btnH)
        let sellRect = CGRect(x: strikeRect.maxX + 8, y: btnY, width: sellW, height: btnH)
        let pillRect = CGRect(
            x: strikeRect.minX + 5,
            y: rowRect.midY - 11,
            width: max(44, strikeRect.width - 10),
            height: 22
        )

        var legRect: CGRect?
        if let legText = spot.legText, !legText.isEmpty {
            let legW = ceil(KeelTypography.measureSingleLine(legText, font: btnFont).width + 4)
            legRect = CGRect(
                x: max(4, buyRect.minX - 8 - legW),
                y: rowRect.minY,
                width: legW,
                height: rowRect.height
            )
        }
        return (buyRect, pillRect, sellRect, legRect)
    }

    func spotBuyButtonFrame() -> CGRect? {
        guard let idx = rows.firstIndex(where: {
            if case .spot = $0 { return true }
            return false
        }), case .spot(let spot) = rows[idx] else {
            return nil
        }
        let geom = OptionChainColumnGeometry.resolve(
            calls: columnHeads.calls,
            puts: columnHeads.puts,
            totalWidth: bounds.width
        )
        return spotLayout(in: rowFrame(at: idx), strikeRect: geom.strikeRect, spot: spot).buyButton
    }

    func spotSellButtonFrame() -> CGRect? {
        guard let idx = rows.firstIndex(where: {
            if case .spot = $0 { return true }
            return false
        }), case .spot(let spot) = rows[idx] else {
            return nil
        }
        let geom = OptionChainColumnGeometry.resolve(
            calls: columnHeads.calls,
            puts: columnHeads.puts,
            totalWidth: bounds.width
        )
        return spotLayout(in: rowFrame(at: idx), strikeRect: geom.strikeRect, spot: spot).sellButton
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func accessibilityChildren() -> [Any]? {
        let geom = OptionChainColumnGeometry.resolve(calls: columnHeads.calls, puts: columnHeads.puts, totalWidth: bounds.width)
        var children: [PageAccessibilityElement] = []
        for (index, item) in rows.enumerated() {
            let row = rowFrame(at: index)
            func element(_ label: String, _ column: CGRect, value: String? = nil, isSelected: Bool = false, press: (@MainActor () -> Void)? = nil) {
                let rect = CGRect(x: column.minX, y: row.minY, width: column.width, height: row.height)
                children.append(.make(label: label, value: value, rect: rect, in: self, isSelected: isSelected, onPress: press))
            }
            switch item {
            case .spot(let spot):
                let layout = spotLayout(in: row, strikeRect: geom.strikeRect, spot: spot)
                element("\(spotHelpText) \(spot.priceText)", layout.pillRect, value: spot.legText)
                element(addBuySharesHelpText, layout.buyButton) { [weak self] in self?.onAddStockLeg?(.buy) }
                element(addSellSharesHelpText, layout.sellButton) { [weak self] in self?.onAddStockLeg?(.sell) }
            case .strike(let strike):
                func cells(_ cells: [OptionCell], _ heads: [OptionColumnHead], _ rects: [CGRect], _ right: OptionRight) {
                    for ((cell, head), rect) in zip(zip(cells, heads), rects) {
                        let press = cell.legSide.map { side -> @MainActor () -> Void in
                            { [weak self] in self?.onClickOptionCell?(strike.id, right, side) }
                        }
                        let label = cell.legSide == nil ? "\(head.title) \(cell.text)" : cell.help ?? cell.text
                        element(label, rect, value: cell.legText, isSelected: cell.isCursor, press: press)
                    }
                }
                cells(strike.calls, columnHeads.calls, geom.callRects, .call)
                let words = ["\(columnHeads.strike) \(strike.strikeText)"] + [strike.help ?? ""] + strike.tags.map(\.help)
                element(words.filter { !$0.isEmpty }.joined(separator: ", "), geom.strikeRect)
                cells(strike.puts, columnHeads.puts, geom.putRects, .put)
            }
        }
        return children
    }

    private func hitTestPoint(_ pt: CGPoint) -> (
        hover: HoverTarget?,
        tip: String?,
        rightClickContract: (Double, OptionRight)?,
        clickAction: (() -> Void)?
    ) {
        guard pt.y >= 2 else { return (nil, nil, nil, nil) }
        let rowIdx = Int(floor((pt.y - 2) / OptionChainTableView.rowHeight))
        guard rows.indices.contains(rowIdx) else { return (nil, nil, nil, nil) }

        let geom = OptionChainColumnGeometry.resolve(
            calls: columnHeads.calls,
            puts: columnHeads.puts,
            totalWidth: bounds.width
        )
        let rowR = rowFrame(at: rowIdx)

        switch rows[rowIdx] {
        case .spot(let spot):
            let layout = spotLayout(in: rowR, strikeRect: geom.strikeRect, spot: spot)
            if layout.buyButton.contains(pt) {
                return (.spotBuy, addBuySharesHelpText, nil, { [weak self] in self?.onAddStockLeg?(.buy) })
            }
            if layout.sellButton.contains(pt) {
                return (.spotSell, addSellSharesHelpText, nil, { [weak self] in self?.onAddStockLeg?(.sell) })
            }
            if layout.pillRect.contains(pt) {
                return (nil, spotHelpText, nil, nil)
            }
            return (nil, nil, nil, nil)

        case .strike(let strikeRow):
            if geom.strikeRect.minX <= pt.x && pt.x <= geom.strikeRect.maxX {
                let tagTips = strikeRow.tags.map(\.help).filter { !$0.isEmpty }
                let combinedTip = ([strikeRow.help].compactMap(\.self) + tagTips).joined(separator: " \u{00B7} ")
                return (nil, combinedTip.isEmpty ? nil : combinedTip, nil, nil)
            }
            for (cIdx, colR) in geom.callRects.enumerated() where cIdx < strikeRow.calls.count {
                if pt.x >= colR.minX && pt.x <= colR.maxX {
                    let cell = strikeRow.calls[cIdx]
                    let hv: HoverTarget? = cell.legSide != nil
                        ? .optionCell(rowIndex: rowIdx, right: .call, colIndex: cIdx)
                        : nil
                    let action: (() -> Void)? = cell.legSide.map { side in
                        { [weak self] in self?.onClickOptionCell?(strikeRow.id, .call, side) }
                    }
                    return (hv, cell.help, (strikeRow.id, .call), action)
                }
            }
            for (cIdx, colR) in geom.putRects.enumerated() where cIdx < strikeRow.puts.count {
                if pt.x >= colR.minX && pt.x <= colR.maxX {
                    let cell = strikeRow.puts[cIdx]
                    let hv: HoverTarget? = cell.legSide != nil
                        ? .optionCell(rowIndex: rowIdx, right: .put, colIndex: cIdx)
                        : nil
                    let action: (() -> Void)? = cell.legSide.map { side in
                        { [weak self] in self?.onClickOptionCell?(strikeRow.id, .put, side) }
                    }
                    return (hv, cell.help, (strikeRow.id, .put), action)
                }
            }
            return (nil, nil, nil, nil)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hit = hitTestPoint(pt)
        toolTip = hit.tip
        if hit.hover != hoverTarget {
            hoverTarget = hit.hover
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        toolTip = nil
        if hoverTarget != nil {
            hoverTarget = nil
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        takeKeyboard()
        onFocusChanged?(true)
        let pt = convert(event.locationInWindow, from: nil)
        let hit = hitTestPoint(pt)
        if event.modifierFlags.contains(.control) {
            if let (strike, right) = hit.rightClickContract {
                onRightClickOptionCell?(strike, right, pt)
            }
            return
        }
        hit.clickAction?()
    }

    override func rightMouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hit = hitTestPoint(pt)
        if let (strike, right) = hit.rightClickContract {
            onRightClickOptionCell?(strike, right, pt)
        } else {
            super.rightMouseDown(with: event)
        }
    }

    override func keyDown(with event: NSEvent) {
        if let keyInput = MainWindowController.convertKeyEvent(event, in: window),
           onKeyInput?(keyInput) == true {
            return
        }
        super.keyDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        theme.background.setFill()
        rect.fill()

        let geom = OptionChainColumnGeometry.resolve(
            calls: columnHeads.calls,
            puts: columnHeads.puts,
            totalWidth: rect.width
        )

        let cellFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let strikeFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: true)
        let badgeFont = KeelTypography.systemFont(ofSize: 10.5, weight: .semibold, tabularDigits: true)
        let btnFont = KeelTypography.systemFont(ofSize: 11.5, weight: .medium, tabularDigits: true)

        let cellAlpha: CGFloat = isFrozen ? 0.55 : 1.0
        let itmFill = theme.text.withAlphaComponent(0.055)
        let onAccentInk = NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .accessibilityHighContrastDarkAqua, .aqua])
            let isDark = (match == .darkAqua || match == .accessibilityHighContrastDarkAqua)
            return isDark ? KeelTheme.srgb(0x0E, 0x16, 0x24) : KeelTheme.srgb(0xFF, 0xFF, 0xFF)
        }

        for (rowIdx, item) in rows.enumerated() {
            let rowR = rowFrame(at: rowIdx)
            if !rowR.intersects(dirtyRect) { continue }

            switch item {
            case .spot(let spot):
                // Top and bottom 1 pt accent rules (`.op-spot`)
                let topRule = CGRect(x: 0, y: rowR.minY, width: rect.width, height: 1)
                let botRule = CGRect(x: 0, y: rowR.maxY - 1, width: rect.width, height: 1)
                theme.accent.setFill()
                topRule.fill()
                botRule.fill()

                let layout = spotLayout(in: rowR, strikeRect: geom.strikeRect, spot: spot)

                if let legR = layout.legRect, let legText = spot.legText {
                    KeelTypography.drawSingleLine(
                        legText,
                        in: legR,
                        font: btnFont,
                        color: theme.muted,
                        alignment: .right
                    )
                }

                // Buy 100 sh button
                let buyFill = (hoverTarget == .spotBuy) ? theme.controlFill : theme.controlSubtleFill
                KeelDrawing.fillRoundedRect(layout.buyButton, radius: 5, color: buyFill)
                KeelDrawing.strokeRoundedRect(layout.buyButton, radius: 5, lineWidth: 1.0, color: theme.line)
                KeelTypography.drawSingleLine(
                    spot.buyTitle,
                    in: layout.buyButton,
                    font: btnFont,
                    color: theme.text,
                    alignment: .center
                )

                // Center spot price capsule
                KeelDrawing.fillRoundedRect(layout.pillRect, radius: 11, color: theme.accent)
                KeelTypography.drawSingleLine(
                    spot.priceText,
                    in: layout.pillRect,
                    font: strikeFont,
                    color: onAccentInk,
                    alignment: .center
                )

                // Sell 100 sh button
                let sellFill = (hoverTarget == .spotSell) ? theme.controlFill : theme.controlSubtleFill
                KeelDrawing.fillRoundedRect(layout.sellButton, radius: 5, color: sellFill)
                KeelDrawing.strokeRoundedRect(layout.sellButton, radius: 5, lineWidth: 1.0, color: theme.line)
                KeelTypography.drawSingleLine(
                    spot.sellTitle,
                    in: layout.sellButton,
                    font: btnFont,
                    color: theme.text,
                    alignment: .center
                )

            case .strike(let strikeRow):
                // 1. Call cells
                for (cIdx, cell) in strikeRow.calls.enumerated() where cIdx < geom.callRects.count {
                    let colR = geom.callRects[cIdx]
                    let cellR = CGRect(x: colR.minX, y: rowR.minY, width: colR.width, height: rowR.height)
                    drawOptionCell(
                        cell,
                        in: cellR,
                        isHovered: hoverTarget == .optionCell(rowIndex: rowIdx, right: .call, colIndex: cIdx),
                        cellFont: cellFont,
                        badgeFont: badgeFont,
                        itmFill: itmFill,
                        alpha: cellAlpha
                    )
                }

                // 2. Center Strike cell (`.op-strike`)
                let strikeR = CGRect(
                    x: geom.strikeRect.minX,
                    y: rowR.minY,
                    width: geom.strikeRect.width,
                    height: rowR.height
                )
                theme.sunk.setFill()
                strikeR.fill()

                if strikeRow.isInsideExpectedMove {
                    theme.warning.setFill()
                    CGRect(x: strikeR.minX, y: strikeR.minY, width: 3, height: strikeR.height).fill()
                    CGRect(x: strikeR.maxX - 3, y: strikeR.minY, width: 3, height: strikeR.height).fill()
                }

                drawStrikeContent(strikeRow, in: strikeR, strikeFont: strikeFont, tagFont: badgeFont)

                // 3. Put cells
                for (cIdx, cell) in strikeRow.puts.enumerated() where cIdx < geom.putRects.count {
                    let colR = geom.putRects[cIdx]
                    let cellR = CGRect(x: colR.minX, y: rowR.minY, width: colR.width, height: rowR.height)
                    drawOptionCell(
                        cell,
                        in: cellR,
                        isHovered: hoverTarget == .optionCell(rowIndex: rowIdx, right: .put, colIndex: cIdx),
                        cellFont: cellFont,
                        badgeFont: badgeFont,
                        itmFill: itmFill,
                        alpha: cellAlpha
                    )
                }

                // 4. Dashed ±1σ expected-move boundaries (`.op-emt`, `.op-emb`)
                if strikeRow.isFirstInside {
                    drawDashedExpectedMoveRule(atY: rowR.minY + 0.75, width: rect.width)
                }
                if strikeRow.isLastInside {
                    drawDashedExpectedMoveRule(atY: rowR.maxY - 0.75, width: rect.width)
                }
            }
        }
    }

    private func drawOptionCell(
        _ cell: OptionCell,
        in cellR: CGRect,
        isHovered: Bool,
        cellFont: NSFont,
        badgeFont: NSFont,
        itmFill: NSColor,
        alpha: CGFloat
    ) {
        if cell.isInTheMoney {
            itmFill.setFill()
            cellR.fill()
        }

        if isHovered && cell.legSide != nil {
            let hi = cellR.insetBy(dx: 1, dy: 1)
            KeelDrawing.fillRoundedRect(hi, radius: 5, color: theme.hoverOverlay)
            KeelDrawing.strokeRoundedRect(hi, radius: 5, lineWidth: 1.0, color: theme.tint)
        }

        if cell.isCursor {
            KeelDrawing.strokeRoundedRect(cellR.insetBy(dx: 1, dy: 1), radius: 5, lineWidth: 2.0, color: theme.focusRing)
        }

        var leftReserved: CGFloat = 6
        if let legText = cell.legText, !legText.isEmpty {
            // In a narrow column the badge gives up its margins, so that the price stays whole.
            let legW = ceil(KeelTypography.measureSingleLine(legText, font: badgeFont).width)
            let room = cellR.width - ceil(KeelTypography.measureSingleLine(cell.text, font: cellFont).width) - 13
            let bw = max(legW + 1, min(room, max(18, legW + 8)))
            let bh: CGFloat = 16
            let badgeR = CGRect(x: cellR.minX + 3, y: cellR.midY - bh * 0.5, width: bw, height: bh)
            KeelDrawing.fillRoundedRect(badgeR, radius: 4, color: theme.tint)
            KeelTypography.drawSingleLine(
                legText,
                in: badgeR,
                font: badgeFont,
                color: theme.onTint,
                alignment: .center
            )
            leftReserved = 3 + bw + 2
        }

        let isDash = (cell.text == KeelFormat.emDash)
        let textColor = (isDash ? theme.muted : theme.text).withAlphaComponent(alpha)
        let textR = CGRect(
            x: cellR.minX + leftReserved,
            y: cellR.minY,
            width: max(0, cellR.width - leftReserved - 6),
            height: cellR.height
        )
        KeelTypography.drawSingleLine(
            cell.text,
            in: textR,
            font: cellFont,
            color: textColor,
            alignment: .right
        )
    }

    private func drawStrikeContent(
        _ row: OptionStrikeRow,
        in strikeR: CGRect,
        strikeFont: NSFont,
        tagFont: NSFont
    ) {
        let strikeTextW = KeelTypography.measureSingleLine(row.strikeText, font: strikeFont).width
        let tagTextWidths = row.tags.map { KeelTypography.measureSingleLine($0.text, font: tagFont).width }
        // The strike stays whole: in a narrow column the tags give up their margins, then their place.
        var tagWidths = tagTextWidths.map { max(16, $0 + 8) }
        var gap: CGFloat = 4
        func tagsWidth() -> CGFloat { tagWidths.reduce(0, +) + CGFloat(tagWidths.count) * gap }
        let tagRoom = strikeR.width - 9 - strikeTextW
        if tagsWidth() > tagRoom {
            tagWidths = tagTextWidths.map { $0 + 2 }
            gap = 2
            while !tagWidths.isEmpty, tagsWidth() > tagRoom { tagWidths.removeLast() }
        }
        let totalTagsW = tagsWidth()
        let totalW = totalTagsW + strikeTextW
        var cursorX = max(strikeR.minX + 5, strikeR.midX - totalW * 0.5)

        for (tag, tw) in zip(row.tags, tagWidths) {
            let th: CGFloat = 15
            let tagR = CGRect(x: cursorX, y: strikeR.midY - th * 0.5, width: tw, height: th)

            let fill: NSColor
            let fg: NSColor
            var border: NSColor?
            switch tag.id {
            case .heldCall, .heldPut:
                fill = theme.accentSoft
                fg = theme.accent
            case .working:
                fill = theme.controlFill
                fg = theme.text
                border = theme.line
            case .adjusted:
                fill = theme.warningSoft
                fg = theme.warning
            }

            KeelDrawing.fillRoundedRect(tagR, radius: 3.8, color: fill)
            if let border {
                KeelDrawing.strokeRoundedRect(tagR, radius: 3.8, lineWidth: 0.75, color: border)
            }
            KeelTypography.drawSingleLine(tag.text, in: tagR, font: tagFont, color: fg, alignment: .center)
            cursorX += tw + gap
        }

        let textR = CGRect(
            x: cursorX,
            y: strikeR.minY,
            width: min(strikeTextW + 4, max(0, strikeR.maxX - 4 - cursorX)),
            height: strikeR.height
        )
        KeelTypography.drawSingleLine(
            row.strikeText,
            in: textR,
            font: strikeFont,
            color: theme.text,
            alignment: .left
        )

        if row.isAtTheMoney {
            let underY = (strikeR.midY + 7.5).rounded() + 0.5
            let path = NSBezierPath()
            path.lineWidth = 1.0
            path.move(to: CGPoint(x: cursorX, y: underY))
            path.line(to: CGPoint(x: min(strikeR.maxX - 5, cursorX + strikeTextW), y: underY))
            theme.text.setStroke()
            path.stroke()
        }
    }

    private func drawDashedExpectedMoveRule(atY y: CGFloat, width: CGFloat) {
        let path = NSBezierPath()
        path.lineWidth = 1.5
        let pattern: [CGFloat] = [4.0, 3.0]
        path.setLineDash(pattern, count: pattern.count, phase: 0)
        path.move(to: CGPoint(x: 0, y: y))
        path.line(to: CGPoint(x: width, y: y))
        theme.warning.setStroke()
        path.stroke()
    }
}

private extension OptionChainRowItem {
    /// The strike of the row; nil for the row of the stock.
    var strike: Double? {
        if case .strike(let row) = self { return row.id }
        return nil
    }
}
