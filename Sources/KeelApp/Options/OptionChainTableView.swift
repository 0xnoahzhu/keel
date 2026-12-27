import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Widest measured texts across all rows of the current chain (`A159` R2), sticky so quote ticks never oscillate column widths.
public struct OptionChainFigureTexts: Sendable, Hashable {
    public var priceText: String = ""
    public var strikeText: String = ""
    public var spotText: String = ""

    public static let empty = OptionChainFigureTexts()

    public init(priceText: String = "", strikeText: String = "", spotText: String = "") {
        self.priceText = priceText
        self.strikeText = strikeText
        self.spotText = spotText
    }

    var isEmpty: Bool { priceText.isEmpty && strikeText.isEmpty && spotText.isEmpty }
}

/// Resolved columns, cell horizontal padding, and whole-table figure font size (`A159` R2).
@MainActor
public struct OptionChainResolvedLayout: Sendable, Hashable {
    public let geometry: OptionChainColumnGeometry
    public let cellLeftPad: CGFloat
    public let cellRightPad: CGFloat
    public let figureFontSize: CGFloat
}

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

    static let narrowestStrikeWidth: CGFloat = 76
    static let normalCellLeftPad: CGFloat = 4
    static let normalCellRightPad: CGFloat = 5
    static let minimumCellSidePad: CGFloat = 3
    public static let defaultFigureFontSize: CGFloat = 13
    public static let minimumFigureFontSize: CGFloat = 11

    static func isPriceColumn(_ col: OptionChainColumn) -> Bool {
        col == .bid || col == .ask || col == .last || col == .mark
    }

    private struct WidthCacheKey: Hashable {
        let text: String
        let fontSize: CGFloat
        let isSemibold: Bool
    }

    private static var widthCache: [WidthCacheKey: CGFloat] = [:]

    private static func measuredWidth(_ text: String, fontSize: CGFloat, isSemibold: Bool) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let key = WidthCacheKey(text: text, fontSize: fontSize, isSemibold: isSemibold)
        if let cached = widthCache[key] { return cached }
        if widthCache.count >= 128 { widthCache.removeAll(keepingCapacity: true) }
        let font = KeelTypography.figures(ofSize: fontSize, weight: isSemibold ? .semibold : .regular)
        let w = ceil(KeelTypography.measureSingleLine(text, font: font).width)
        widthCache[key] = w
        return w
    }

    static func measure(_ figures: OptionChainFigureTexts, at fontSize: CGFloat) -> (priceW: CGFloat, minStrikeW: CGFloat) {
        let priceW = measuredWidth(figures.priceText, fontSize: fontSize, isSemibold: false)
        let strikeTextW = measuredWidth(figures.strikeText, fontSize: fontSize, isSemibold: true)
        let spotTextW = measuredWidth(figures.spotText, fontSize: fontSize, isSemibold: true)
        // Strike keeps clear of both 3-pt ±1σ bars (5 + 5 = 10); spot capsule keeps >= 4.5 pt air per side (+9).
        let neededStrike = max(strikeTextW > 0 ? strikeTextW + 10 : 0, spotTextW > 0 ? spotTextW + 9 : 0)
        return (priceW, neededStrike > 0 ? neededStrike : narrowestStrikeWidth)
    }

    /// Least table width (including side insets) where every figure fits at `fontSize` with `3 pt` cell padding per side.
    public static func minimumTableWidth(
        calls: [OptionColumnHead],
        puts: [OptionColumnHead],
        figures: OptionChainFigureTexts,
        fontSize: CGFloat = defaultFigureFontSize,
        inset: CGFloat = OptionChainTableView.sideInset
    ) -> CGFloat {
        guard !figures.isEmpty else { return 0 }
        let m = measure(figures, at: fontSize)
        let tightPriceCol = m.priceW + minimumCellSidePad * 2
        let priceCols = calls.filter { isPriceColumn($0.id) }.count + puts.filter { isPriceColumn($0.id) }.count
        let nonPriceCols = (calls + puts).filter { !isPriceColumn($0.id) }.reduce(0 as CGFloat) { $0 + CGFloat($1.id.minimumWidth) }
        return 2 * inset + m.minStrikeW + CGFloat(priceCols) * tightPriceCol + nonPriceCols
    }

    public static func resolve(
        calls: [OptionColumnHead],
        puts: [OptionColumnHead],
        totalWidth: CGFloat,
        strikeBaseWidth: CGFloat = OptionChainTableView.strikeBaseWidth
    ) -> OptionChainColumnGeometry {
        resolveDefault(calls: calls, puts: puts, totalWidth: totalWidth, strikeBaseWidth: strikeBaseWidth)
    }

    private static func resolveDefault(
        calls: [OptionColumnHead],
        puts: [OptionColumnHead],
        totalWidth: CGFloat,
        strikeBaseWidth: CGFloat
    ) -> OptionChainColumnGeometry {
        guard totalWidth > 0 else {
            return OptionChainColumnGeometry(callRects: [], strikeRect: .zero, putRects: [])
        }
        // Bid and Ask alone may still want more than a very narrow page has: then every column gives a little.
        let wanted = (calls + puts).reduce(0) { $0 + CGFloat($1.id.minimumWidth) }
        let shrink = min(1, max(0, totalWidth - narrowestStrikeWidth) / max(1, wanted))
        let strikeBaseWidth = min(strikeBaseWidth, max(narrowestStrikeWidth, totalWidth - wanted))
        // Every column gets the same share of the width, the strikes 1.2 of it; one that needs more keeps what it needs
        // and the others share the rest (`minmax(60px, 1fr)` in `options.js`).
        let minimums = calls.map { CGFloat($0.id.minimumWidth) * shrink } + [strikeBaseWidth]
            + puts.map { CGFloat($0.id.minimumWidth) * shrink }
        return distribute(calls: calls, puts: puts, totalWidth: totalWidth, minimums: minimums)
    }

    private static func distribute(
        calls: [OptionColumnHead],
        puts: [OptionColumnHead],
        totalWidth: CGFloat,
        minimums: [CGFloat]
    ) -> OptionChainColumnGeometry {
        let shares = calls.map { _ in CGFloat(1) } + [1.2] + puts.map { _ in CGFloat(1) }
        var widths: [CGFloat?] = minimums.map { _ in nil }
        while true {
            let open = widths.indices.filter { widths[$0] == nil }
            let share = (totalWidth - widths.compactMap(\.self).reduce(0, +)) / max(1, open.reduce(0) { $0 + shares[$1] })
            let tooNarrow = open.filter { shares[$0] * share < minimums[$0] }
            for index in tooNarrow.isEmpty ? open : tooNarrow {
                widths[index] = tooNarrow.isEmpty ? shares[index] * share : minimums[index]
            }
            if tooNarrow.isEmpty { break }
        }
        // Whole points: two shaded cells side by side show no seam between them.
        var edge: CGFloat = 0
        var rects: [CGRect] = []
        for width in widths.compactMap(\.self) {
            rects.append(CGRect(x: edge.rounded(), y: 0, width: (edge + width).rounded() - edge.rounded(), height: 1))
            edge += width
        }
        return OptionChainColumnGeometry(
            callRects: Array(rects.prefix(calls.count)),
            strikeRect: rects[calls.count],
            putRects: Array(rects.suffix(puts.count))
        )
    }

    /// Exact integer symmetric layout for Bid & Ask + Strike so no Bid/Ask column loses a point to rounding.
    private static func buildFittedGeometry(
        calls: [OptionColumnHead],
        puts: [OptionColumnHead],
        totalWidth: CGFloat,
        strikeWidth: CGFloat,
        priceColMin: CGFloat
    ) -> OptionChainColumnGeometry {
        let allPriceOnly = calls.count == puts.count
            && calls.allSatisfy { isPriceColumn($0.id) }
            && puts.allSatisfy { isPriceColumn($0.id) }
        let sideCount = calls.count + puts.count
        if allPriceOnly, sideCount > 0 {
            let strikeW = min(totalWidth, ceil(strikeWidth))
            let colW = max(1, floor((totalWidth - strikeW) / CGFloat(sideCount)))
            let finalStrikeW = max(0, totalWidth - colW * CGFloat(sideCount))
            var x: CGFloat = 0
            var callRects: [CGRect] = []
            for _ in calls {
                callRects.append(CGRect(x: x, y: 0, width: colW, height: 1))
                x += colW
            }
            let strikeRect = CGRect(x: x, y: 0, width: finalStrikeW, height: 1)
            x += finalStrikeW
            var putRects: [CGRect] = []
            for _ in puts {
                putRects.append(CGRect(x: x, y: 0, width: colW, height: 1))
                x += colW
            }
            return OptionChainColumnGeometry(callRects: callRects, strikeRect: strikeRect, putRects: putRects)
        }
        let nonPriceWanted = (calls + puts).filter { !isPriceColumn($0.id) }.reduce(0 as CGFloat) { $0 + CGFloat($1.id.minimumWidth) }
        let priceCols = calls.filter { isPriceColumn($0.id) }.count + puts.filter { isPriceColumn($0.id) }.count
        let nonPriceRoom = max(0, totalWidth - strikeWidth - CGFloat(priceCols) * priceColMin)
        let nonPriceShrink = nonPriceWanted > 0 ? min(1, nonPriceRoom / nonPriceWanted) : 1
        let minimums = calls.map { isPriceColumn($0.id) ? priceColMin : CGFloat($0.id.minimumWidth) * nonPriceShrink }
            + [strikeWidth]
            + puts.map { isPriceColumn($0.id) ? priceColMin : CGFloat($0.id.minimumWidth) * nonPriceShrink }
        return distribute(calls: calls, puts: puts, totalWidth: totalWidth, minimums: minimums)
    }

    /// Resolves columns, cell padding, and whole-table figure font size in the order of giving way (`A159` R2):
    /// unchanged wherever nothing is cut today; then strike down to widest strike/spot pill; then cell padding down to `3 pt`
    /// a side; then Bid/Ask never below widest price; then figure font down to `11 pt` for the whole table.
    public static func resolveLayout(
        calls: [OptionColumnHead],
        puts: [OptionColumnHead],
        totalWidth: CGFloat,
        strikeBaseWidth: CGFloat = OptionChainTableView.strikeBaseWidth,
        figures: OptionChainFigureTexts = .empty
    ) -> OptionChainResolvedLayout {
        let defaultGeom = resolveDefault(calls: calls, puts: puts, totalWidth: totalWidth, strikeBaseWidth: strikeBaseWidth)
        guard totalWidth > 0, !figures.isEmpty else {
            return OptionChainResolvedLayout(
                geometry: defaultGeom,
                cellLeftPad: normalCellLeftPad,
                cellRightPad: normalCellRightPad,
                figureFontSize: defaultFigureFontSize
            )
        }

        let m13 = measure(figures, at: defaultFigureFontSize)
        let normalPadTotal = normalCellLeftPad + normalCellRightPad
        let normalPriceMin13 = m13.priceW > 0 ? m13.priceW + normalPadTotal : 0
        let defaultPriceColsOk = zip(calls, defaultGeom.callRects).allSatisfy { !isPriceColumn($0.id) || $1.width >= normalPriceMin13 }
            && zip(puts, defaultGeom.putRects).allSatisfy { !isPriceColumn($0.id) || $1.width >= normalPriceMin13 }
        let defaultStrikeOk = defaultGeom.strikeRect.width >= m13.minStrikeW
        if defaultPriceColsOk && defaultStrikeOk {
            return OptionChainResolvedLayout(
                geometry: defaultGeom,
                cellLeftPad: normalCellLeftPad,
                cellRightPad: normalCellRightPad,
                figureFontSize: defaultFigureFontSize
            )
        }

        let priceCols = calls.filter { isPriceColumn($0.id) }.count + puts.filter { isPriceColumn($0.id) }.count
        let nonPriceColsWanted = (calls + puts).filter { !isPriceColumn($0.id) }.reduce(0 as CGFloat) { $0 + CGFloat($1.id.minimumWidth) }
        let tightPadTotal = minimumCellSidePad * 2

        for fontSize in [13.0, 12.0, 11.0] as [CGFloat] {
            let m = measure(figures, at: fontSize)
            let normalCol = m.priceW + normalPadTotal
            let tightCol = m.priceW + tightPadTotal
            let neededNormal = m.minStrikeW + CGFloat(priceCols) * normalCol + nonPriceColsWanted
            if totalWidth >= neededNormal {
                let spareStrike = floor(totalWidth - CGFloat(priceCols) * normalCol - nonPriceColsWanted)
                let strikeW = max(m.minStrikeW, min(narrowestStrikeWidth, spareStrike))
                let geom = buildFittedGeometry(
                    calls: calls, puts: puts, totalWidth: totalWidth, strikeWidth: strikeW, priceColMin: normalCol
                )
                return OptionChainResolvedLayout(
                    geometry: geom,
                    cellLeftPad: normalCellLeftPad,
                    cellRightPad: normalCellRightPad,
                    figureFontSize: fontSize
                )
            }

            let neededTight = m.minStrikeW + CGFloat(priceCols) * tightCol + nonPriceColsWanted
            if totalWidth >= neededTight || fontSize <= minimumFigureFontSize {
                let availForPrice = max(0, totalWidth - m.minStrikeW - nonPriceColsWanted)
                let colW = priceCols > 0 ? floor(availForPrice / CGFloat(priceCols)) : 0
                let availPad = max(tightPadTotal, colW - m.priceW)
                let rightPad = min(normalCellRightPad, max(minimumCellSidePad, ceil(availPad * 0.5)))
                let leftPad = min(normalCellLeftPad, max(minimumCellSidePad, floor(availPad - rightPad)))
                let geom = buildFittedGeometry(
                    calls: calls, puts: puts, totalWidth: totalWidth, strikeWidth: m.minStrikeW, priceColMin: tightCol
                )
                return OptionChainResolvedLayout(
                    geometry: geom,
                    cellLeftPad: leftPad,
                    cellRightPad: rightPad,
                    figureFontSize: fontSize
                )
            }
        }

        return OptionChainResolvedLayout(
            geometry: defaultGeom,
            cellLeftPad: minimumCellSidePad,
            cellRightPad: minimumCellSidePad,
            figureFontSize: minimumFigureFontSize
        )
    }

    /// The columns inside the margins of a table that is `width` wide. The heads begin one point before the rows.
    static func resolve(
        heads: (calls: [OptionColumnHead], strike: String, puts: [OptionColumnHead]),
        tableWidth width: CGFloat,
        inset: CGFloat = OptionChainTableView.sideInset
    ) -> OptionChainColumnGeometry {
        resolveLayout(heads: heads, tableWidth: width, inset: inset, figures: .empty).geometry
    }

    static func resolveLayout(
        heads: (calls: [OptionColumnHead], strike: String, puts: [OptionColumnHead]),
        tableWidth width: CGFloat,
        inset: CGFloat = OptionChainTableView.sideInset,
        figures: OptionChainFigureTexts
    ) -> OptionChainResolvedLayout {
        let resolved = resolveLayout(calls: heads.calls, puts: heads.puts, totalWidth: width - 2 * inset, figures: figures)
        func moved(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: inset, dy: 0) }
        let geom = OptionChainColumnGeometry(
            callRects: resolved.geometry.callRects.map(moved),
            strikeRect: moved(resolved.geometry.strikeRect),
            putRects: resolved.geometry.putRects.map(moved)
        )
        return OptionChainResolvedLayout(
            geometry: geom,
            cellLeftPad: resolved.cellLeftPad,
            cellRightPad: resolved.cellRightPad,
            figureFontSize: resolved.figureFontSize
        )
    }
}

/// Interactive `Calls | Strike | Puts` option chain table with ITM shading, dashed `±1σ` expected-move lines & yellow
/// strike rails, spot `Buy 100 sh`/`Sell 100 sh` stock-leg row, held (`+5`/`−2P`), working (`W`), and `Adj` tags,
/// Ask/Bid strategy leg badges, right-click contract menu, and keyboard cursor (`PLAN.md` A07, `options.html` `.op-tbl`).
@MainActor
public final class OptionChainTableView: KeelGroundView, KeelThemeable {
    public static let headerHeight: CGFloat = KeelMetrics.tableHeaderHeight
    public static let rowHeight: CGFloat = 28
    public static let strikeBaseWidth: CGFloat = 96
    /// The rows keep this distance from both edges of the table.
    public static let sideInset: CGFloat = 10

    /// Identifies the shown symbol and expiry so the sticky figure high-water mark resets when switching chains (`A159` R2).
    public var chainIdentity: String = "" {
        didSet {
            documentView.chainIdentity = chainIdentity
        }
    }

    /// Clock backing `KeelPointerGuard` (no timer is ever started; `PLAN.md` A182).
    public var clock: any KeelClock {
        get { documentView.clock }
        set { documentView.clock = newValue }
    }

    internal var isPointerGuardedForTests: Bool { documentView.isPointerGuarded }

    /// Short localized words (`Buy` / `Sell`) used on the spot row when `"Buy 100 sh"` / `"Sell 100 sh"` do not fit (`A159` R2).
    public var shortBuyTitle: String = Localizer.english.string("trade.buy") {
        didSet { documentView.shortBuyTitle = shortBuyTitle }
    }

    public var shortSellTitle: String = Localizer.english.string("trade.sell") {
        didSet { documentView.shortSellTitle = shortSellTitle }
    }

    private struct HighWaterKey: Equatable {
        var chainIdentity: String = ""
        var strikeCount: Int = 0
        var firstStrike: Double = 0
        var lastStrike: Double = 0
        var priceColumnMask: UInt8 = 0
        var strikeTitle: String = ""
    }

    private var highWaterKey = HighWaterKey()
    private var highWaterCharCounts: (price: Int, strike: Int, spot: Int) = (0, 0, 0)
    public private(set) var figureTexts: OptionChainFigureTexts = .empty

    /// Least table width where every figure of this chain fits at 13 pt with 3 pt padding per side.
    public var minimumTableWidthForFullFigures: CGFloat {
        OptionChainColumnGeometry.minimumTableWidth(
            calls: columnHeads.calls,
            puts: columnHeads.puts,
            figures: figureTexts
        )
    }

    public var columnHeads: (calls: [OptionColumnHead], strike: String, puts: [OptionColumnHead]) {
        didSet {
            let columnsChanged = columnHeads.calls != oldValue.calls || columnHeads.puts != oldValue.puts
            guard columnsChanged || columnHeads.strike != oldValue.strike else { return }
            headerView.columnHeads = columnHeads
            documentView.columnHeads = columnHeads
            if columnsChanged {
                documentView.reconcilePointerAfterContentChange(
                    containerFrameChanged: isInWindowResize,
                    armWhenSpotWasNil: !isInWindowResize
                )
            }
            needsLayout = true
            needsDisplay = true
        }
    }

    private var lastRowsChainIdentity: String = ""
    private var lastLaidOutColumnsWidth: CGFloat = -1
    private var lastLaidOutFrame: CGRect = .zero
    private var lastLaidOutScrollWindowFrame: CGRect?
    private var windowResizeDepth = 0
    private var isInWindowResize: Bool { windowResizeDepth > 0 }

    /// Runs `work` marking any geometry or width-responsive column update as caused by a window resize
    /// (clears hover without arming the 0.6 s guard, matching `A166`/`A172`).
    func withWindowResize(_ isResize: Bool, _ work: () -> Void) {
        if isResize { windowResizeDepth += 1 }
        defer { if isResize { windowResizeDepth = max(0, windowResizeDepth - 1) } }
        work()
    }

    public var rows: OptionChainRows {
        didSet {
            let structureChanged = rows.strikes != oldValue.strikes
                || rows.spotIndex != oldValue.spotIndex
                || rows.count != oldValue.count
                || chainIdentity != lastRowsChainIdentity
            lastRowsChainIdentity = chainIdentity
            // Strikes that this expiry does not have go while the others are being read (`A113`): what is looked at stays where it is.
            let anchor = rows.strikes == oldValue.strikes && rows.spotIndex == oldValue.spotIndex ? nil : anchor(in: oldValue)
            let oldFigures = figureTexts
            updateFigureTexts()
            let geometryChanged: Bool
            if figureTexts != oldFigures, scrollView.contentSize.width > 0 {
                let width = scrollView.contentSize.width
                let beforeGeom = OptionChainColumnGeometry.resolveLayout(heads: columnHeads, tableWidth: width, figures: oldFigures).geometry
                let afterGeom = OptionChainColumnGeometry.resolveLayout(heads: columnHeads, tableWidth: width, figures: figureTexts).geometry
                geometryChanged = (beforeGeom != afterGeom)
            } else {
                geometryChanged = false
            }

            documentView.rows = rows
            if structureChanged || geometryChanged {
                let apply: () -> Void = {
                    self.updateDocumentFrame()
                    if let anchor { self.hold(anchor) }
                }
                if let scrollTracker {
                    scrollTracker.withProgrammaticScroll(notifyAfter: false, apply)
                } else {
                    apply()
                }
                documentView.reconcilePointerAfterContentChange(
                    containerFrameChanged: isInWindowResize && !structureChanged,
                    armWhenSpotWasNil: structureChanged
                )
            } else {
                updateDocumentFrame()
            }
            needsDisplay = true
        }
    }

    private func updateFigureTexts() {
        let bounds = rows.figureBounds
        let key = HighWaterKey(
            chainIdentity: chainIdentity,
            strikeCount: rows.strikes.count,
            firstStrike: rows.strikes.first ?? 0,
            lastStrike: rows.strikes.last ?? 0,
            priceColumnMask: bounds?.priceColumnMask ?? 0,
            strikeTitle: columnHeads.strike
        )
        if key != highWaterKey {
            highWaterKey = key
            highWaterCharCounts = (0, 0, 0)
            figureTexts = .empty
        }
        guard !rows.isEmpty else {
            headerView.figureTexts = figureTexts
            documentView.figureTexts = figureTexts
            return
        }

        // Never index `rows[i]` (`strikeRow`): format only when a raw figure's character count grows (`A159` R3).
        var next = figureTexts
        if let price = bounds?.price, price.characterCount > highWaterCharCounts.price {
            highWaterCharCounts.price = price.characterCount
            next.priceText = price.formatted()
        }
        if let strike = bounds?.strike, strike.characterCount > highWaterCharCounts.strike {
            highWaterCharCounts.strike = strike.characterCount
            next.strikeText = strike.formatted()
        }
        let spotText = bounds?.spotText ?? rows.spotPriceText
        let spotCount = spotText.utf16.count
        if spotCount > highWaterCharCounts.spot {
            highWaterCharCounts.spot = spotCount
            next.spotText = spotText
        }
        if next != figureTexts {
            figureTexts = next
        }
        headerView.figureTexts = figureTexts
        documentView.figureTexts = figureTexts
    }

    public var isFrozen: Bool = false {
        didSet {
            documentView.isFrozen = isFrozen
        }
    }

    public var strikeHelpText: String = "" {
        didSet { headerView.strikeHelp = strikeHelpText }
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
            headerView.theme = theme
            documentView.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public var onClickOptionCell: ((Double, OptionRight, OrderSide) -> Void)?
    public var onRightClickOptionCell: ((Double, OptionRight, CGPoint) -> Void)?
    public var onAddStockLeg: ((OrderSide) -> Void)?
    public var onFocusChanged: ((Bool) -> Void)?
    public var onKeyInput: ((KeyInputEvent) -> Bool)?
    /// Other strikes are in view: the chain was scrolled by hand, and may go on, or it stands somewhere else at once.
    public var onVisibleRowsChanged: ((_ isScrolling: Bool) -> Void)?
    private var reportedStrikes: [Double] = []
    private var isJumping = false

    /// The strikes whose rows can be seen, whole or in part.
    public var visibleStrikes: [Double] {
        let shown = scrollView.contentView.bounds
        guard shown.height > 0 else { return [] }
        let first = max(0, Int(((shown.minY - 2) / Self.rowHeight).rounded(.down)))
        let last = min(rows.count, Int(((shown.maxY - 2) / Self.rowHeight).rounded(.up)))
        guard first < last else { return [] }
        return (first..<last).compactMap { rows.strike(at: $0) }
    }

    @objc private func visibleAreaDidChange(_ change: Notification) {
        let strikes = visibleStrikes
        guard strikes != reportedStrikes else { return }
        reportedStrikes = strikes
        onVisibleRowsChanged?(change.name == NSView.boundsDidChangeNotification && !isJumping)
    }

    private let headerView: OptionChainHeaderRowView
    private let scrollView = KeelScrollView()
    private let documentView: OptionChainRowsDocumentView
    private var scrollTracker: KeelPointerScrollTracker?
    private var lastAutoScrolledKey: String = ""
    /// What the page was opened at: 2 the price, 1 the last close, 0 the middle of the strikes; and where that was.
    private var openedAt: (rank: Int, y: CGFloat) = (0, 0)

    public init(
        columnHeads: (calls: [OptionColumnHead], strike: String, puts: [OptionColumnHead]) = ([], Localizer.english.string("options.column.strike"), []),
        rows: OptionChainRows = OptionChainRows(),
        clock: any KeelClock = SystemClock(),
        theme: KeelTheme = .default
    ) {
        self.columnHeads = columnHeads
        self.rows = rows
        self.theme = theme
        self.headerView = OptionChainHeaderRowView(columnHeads: columnHeads, theme: theme)
        self.documentView = OptionChainRowsDocumentView(columnHeads: columnHeads, rows: rows, clock: clock, theme: theme)
        super.init(frame: .zero)

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.documentView = documentView
        scrollTracker = KeelPointerScrollTracker(
            scrollView: scrollView,
            onScroll: { [weak self] isUserMechanism in
                self?.documentView.handleScroll(isUserMechanism: isUserMechanism)
            },
            onLiveScrollEnded: { [weak self] in
                self?.documentView.handleLiveScrollEnded()
            }
        )

        addSubview(headerView)
        addSubview(scrollView)
        scrollView.contentView.postsBoundsChangedNotifications = true
        scrollView.contentView.postsFrameChangedNotifications = true
        for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(visibleAreaDidChange), name: name, object: scrollView.contentView
            )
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
        guard !key.isEmpty, !rows.isEmpty else { return }
        let rank = rows.spotIndex != nil ? 2 : rows.openingIndex != nil ? 1 : 0
        // A better place that becomes known later counts as long as nobody has scrolled.
        let isBetter = rank > openedAt.rank && abs(scrollView.contentView.bounds.minY - openedAt.y) < 1
        guard key != lastAutoScrolledKey || isBetter else { return }
        let viewportH = scrollView.contentView.bounds.height
        guard viewportH > 0 else { return }
        lastAutoScrolledKey = key

        scrollToMiddle(rowAt: rows.spotIndex ?? rows.openingIndex ?? (rows.count / 2))
        openedAt = (rank, scrollView.contentView.bounds.minY)
    }

    /// The row that must not move, and where its top stands in sight: the one under the pointer, else the line of the price, else the first
    /// in sight that is still there.
    private func anchor(in old: OptionChainRows) -> (strike: Double?, y: CGFloat)? {
        let shown = scrollView.contentView.bounds
        guard shown.height > 0, !old.isEmpty, !rows.isEmpty else { return nil }
        func top(_ index: Int) -> CGFloat { documentView.rowFrame(at: index).minY - shown.minY }
        func isInSight(_ index: Int) -> Bool { top(index) + Self.rowHeight > 0 && top(index) < shown.height }
        let left = Set(rows.strikes)
        if let pointer = documentView.pointerRow, old.indices.contains(pointer), isInSight(pointer), pointer != old.spotIndex {
            // When it goes itself, the next one that stays comes under the pointer.
            let near = old.indices.sorted { abs($0 - pointer) < abs($1 - pointer) }
            if let stays = near.lazy.first(where: { old.strike(at: $0).map(left.contains) ?? false }), let strike = old.strike(at: stays) {
                return (strike, stays == pointer || !isInSight(stays) ? top(stays) : top(pointer))
            }
        }
        if let spot = old.spotIndex, rows.spotIndex != nil, isInSight(spot) { return (nil, top(spot)) }
        return old.indices.first { isInSight($0) && (old.strike(at: $0).map(left.contains) ?? false) }.flatMap { index in
            old.strike(at: index).map { ($0, top(index)) }
        }
    }

    private func hold(_ anchor: (strike: Double?, y: CGFloat)) {
        guard let index = anchor.strike.map({ rows.index(ofStrike: $0) }) ?? rows.spotIndex else { return }
        let shown = scrollView.contentView.bounds
        let y = min(max(0, documentView.rowFrame(at: index).minY - anchor.y), max(0, documentView.frame.height - shown.height))
        guard abs(y - shown.minY) > 0.5 else { return }
        isJumping = true
        defer { isJumping = false }
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        // Nobody has scrolled: a better place that becomes known later still counts.
        if abs(openedAt.y - shown.minY) < 1 { openedAt.y = y }
    }

    /// Brings the row of `strike` to the middle; false while it is not there yet.
    func centerStrike(_ strike: Double) -> Bool {
        guard scrollView.contentView.bounds.height > 0, let index = rows.index(ofStrike: strike) else { return false }
        scrollToMiddle(rowAt: index)
        return true
    }

    private func scrollToMiddle(rowAt targetIdx: Int) {
        let perform: () -> Void = {
            self.isJumping = true
            defer { self.isJumping = false }
            let viewportH = self.scrollView.contentView.bounds.height
            let totalH = self.documentView.frame.height
            guard totalH > viewportH else {
                self.scrollView.contentView.scroll(to: .zero)
                self.scrollView.reflectScrolledClipView(self.scrollView.contentView)
                return
            }
            let targetY = min(
                max(0, CGFloat(targetIdx) * Self.rowHeight + Self.rowHeight * 0.5 - viewportH * 0.5),
                max(0, totalH - viewportH)
            )
            self.scrollView.contentView.scroll(to: CGPoint(x: 0, y: targetY))
            self.scrollView.reflectScrolledClipView(self.scrollView.contentView)
        }
        if let scrollTracker {
            scrollTracker.withProgrammaticScroll(perform)
        } else {
            perform()
        }
    }

    /// Ensures the row for `strike` is scrolled into the visible clip view after `↑`/`↓` cursor movement.
    public func scrollStrikeIntoView(_ strike: Double) {
        guard let idx = rows.index(ofStrike: strike) else { return }
        let rowRect = documentView.rowFrame(at: idx)
        if let scrollTracker {
            scrollTracker.withProgrammaticScroll {
                self.documentView.scrollToVisible(rowRect)
            }
        } else {
            documentView.scrollToVisible(rowRect)
        }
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

    override public func setFrameOrigin(_ newOrigin: NSPoint) {
        let changed = abs(newOrigin.x - frame.origin.x) > 0.5 || abs(newOrigin.y - frame.origin.y) > 0.5
        super.setFrameOrigin(newOrigin)
        if changed, !needsLayout {
            reconcileScrollWindowFrameChange()
        }
    }

    private func reconcileScrollWindowFrameChange() {
        let nextWidth = scrollView.contentSize.width
        let widthChanged = lastLaidOutColumnsWidth > 0 && abs(nextWidth - lastLaidOutColumnsWidth) > 0.5
        lastLaidOutColumnsWidth = nextWidth
        let nextWindowFrame: CGRect? = window != nil ? convert(scrollView.frame, to: nil) : nil
        let frameChanged: Bool
        if let prev = lastLaidOutScrollWindowFrame, let next = nextWindowFrame {
            frameChanged = abs(prev.minX - next.minX) > 0.5
                || abs(prev.minY - next.minY) > 0.5
                || abs(prev.width - next.width) > 0.5
                || abs(prev.height - next.height) > 0.5
        } else {
            frameChanged = false
        }
        if nextWindowFrame != nil {
            lastLaidOutScrollWindowFrame = nextWindowFrame
        }
        if widthChanged || frameChanged {
            documentView.reconcilePointerAfterContentChange(
                containerFrameChanged: isInWindowResize,
                armWhenSpotWasNil: false
            )
        }
    }

    override public func layout() {
        super.layout()
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        let nextFrame = frame
        let frameGeometryChanged = abs(nextFrame.minX - lastLaidOutFrame.minX) > 0.5
            || abs(nextFrame.minY - lastLaidOutFrame.minY) > 0.5
            || abs(nextFrame.width - lastLaidOutFrame.width) > 0.5
            || abs(nextFrame.height - lastLaidOutFrame.height) > 0.5
        lastLaidOutFrame = nextFrame

        headerView.frame = CGRect(x: 0, y: 0, width: rect.width, height: Self.headerHeight)
        scrollView.frame = CGRect(
            x: 0,
            y: Self.headerHeight,
            width: rect.width,
            height: max(0, rect.height - Self.headerHeight)
        )
        updateDocumentFrame()
        let nextWidth = scrollView.contentSize.width
        if frameGeometryChanged || lastLaidOutScrollWindowFrame == nil || abs(nextWidth - lastLaidOutColumnsWidth) > 0.5 {
            reconcileScrollWindowFrameChange()
        }
    }

    private func updateDocumentFrame() {
        scrollView.fitDocument { _ in 2 + CGFloat(rows.count) * Self.rowHeight + 12 }
        headerView.columnsWidth = scrollView.contentSize.width
    }

    override public var ground: NSColor { theme.background }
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

    /// The width of the rows below: a scroll bar may take a part of the table's.
    var columnsWidth: CGFloat = 0 {
        didSet { if columnsWidth != oldValue { needsDisplay = true } }
    }

    var figureTexts: OptionChainFigureTexts = .empty {
        didSet { if figureTexts != oldValue { needsDisplay = true } }
    }

    var strikeHelp = ""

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

    private struct HeadCell {
        let title: String
        let help: String
        let rect: CGRect
        let isStrike: Bool
    }

    /// The titles from left to right and where they stand: one point to the left of the figures below them.
    private var resolvedHeader: (cells: [HeadCell], rightPad: CGFloat) {
        let width = columnsWidth > 0 ? columnsWidth : bounds.width
        let docResolved = OptionChainColumnGeometry.resolveLayout(
            heads: columnHeads, tableWidth: width, inset: OptionChainTableView.sideInset, figures: figureTexts
        )
        let isDefault = docResolved.figureFontSize == OptionChainColumnGeometry.defaultFigureFontSize
            && docResolved.cellLeftPad == OptionChainColumnGeometry.normalCellLeftPad
            && docResolved.cellRightPad == OptionChainColumnGeometry.normalCellRightPad
            && docResolved.geometry == OptionChainColumnGeometry.resolve(
                heads: columnHeads, tableWidth: width, inset: OptionChainTableView.sideInset
            )
        let resolved: OptionChainResolvedLayout
        if isDefault {
            resolved = OptionChainColumnGeometry.resolveLayout(
                heads: columnHeads, tableWidth: width, inset: OptionChainTableView.sideInset - 1, figures: .empty
            )
        } else {
            let shifted = OptionChainColumnGeometry(
                callRects: docResolved.geometry.callRects.map { $0.offsetBy(dx: -1, dy: 0) },
                strikeRect: docResolved.geometry.strikeRect.offsetBy(dx: -1, dy: 0),
                putRects: docResolved.geometry.putRects.map { $0.offsetBy(dx: -1, dy: 0) }
            )
            resolved = OptionChainResolvedLayout(
                geometry: shifted,
                cellLeftPad: docResolved.cellLeftPad,
                cellRightPad: docResolved.cellRightPad,
                figureFontSize: docResolved.figureFontSize
            )
        }
        let geometry = resolved.geometry
        let calls = zip(columnHeads.calls, geometry.callRects).map { HeadCell(title: $0.title, help: $0.help, rect: $1, isStrike: false) }
        let puts = zip(columnHeads.puts, geometry.putRects).map { HeadCell(title: $0.title, help: $0.help, rect: $1, isStrike: false) }
        return (calls + [HeadCell(title: columnHeads.strike, help: strikeHelp, rect: geometry.strikeRect, isStrike: true)] + puts, resolved.cellRightPad + 2)
    }

    private var headCells: [HeadCell] { resolvedHeader.cells }

    /// What the title at `point` stands for.
    private func help(at point: CGPoint) -> String? {
        headCells.first { $0.rect.minX <= point.x && point.x < $0.rect.maxX }.flatMap { $0.help.isEmpty ? nil : $0.help }
    }

    private var trackingAreaRef: NSTrackingArea?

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
        toolTip = help(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        toolTip = nil
    }

    override func accessibilityChildren() -> [Any]? {
        headCells.map { cell in
            let rect = CGRect(x: cell.rect.minX, y: 0, width: cell.rect.width, height: bounds.height)
            let element = PageAccessibilityElement.make(label: cell.title, rect: rect, in: self)
            element.setAccessibilityHelp(cell.help)
            return element
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        theme.edgeBand.setFill()
        rect.fill()

        let header = resolvedHeader
        let font = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
        for cell in header.cells {
            theme.tableHeaderSeparator.setFill()
            CGRect(x: cell.rect.minX, y: (rect.height - 16) * 0.5, width: 1, height: 16).fill()
            KeelTypography.drawSingleLine(
                cell.title,
                in: CGRect(x: cell.rect.minX + 1, y: 0, width: max(0, cell.rect.width - (cell.isStrike ? 1 : header.rightPad)), height: rect.height),
                font: font,
                color: theme.glassInk,
                alignment: cell.isStrike ? .center : .right
            )
        }

        theme.tableHeaderLine.setFill()
        CGRect(x: 0, y: rect.maxY - 1, width: rect.width, height: 1).fill()
    }
}

// MARK: - Scrollable Chain Document View (`.op-body`)

@MainActor
final class OptionChainRowsDocumentView: KeelFlippedView, KeelThemeable, KeelAccessibilityHitContainer {
    enum HoverTarget: Equatable {
        case optionCell(strike: Double, right: OptionRight, column: OptionChainColumn)
        case spotBuy
        case spotSell
    }

    private enum ChainThing: Equatable {
        case strike(chainIdentity: String, strike: Double)
        case spot(chainIdentity: String)
    }

    private enum ChainControl: Equatable {
        case optionCell(right: OptionRight, column: OptionChainColumn, side: OrderSide)
        case spotBuy
        case spotSell
    }

    private struct CellPlace: Equatable {
        let x: CGFloat
        let y: CGFloat
        let width: CGFloat
        let height: CGFloat
    }

    private enum ChainAction: Equatable {
        case optionLeg(chainIdentity: String, strike: Double, right: OptionRight, side: OrderSide)
        case stockLeg(chainIdentity: String, side: OrderSide)
    }

    private struct StructureSnapshot: Equatable {
        let chainIdentity: String
        let strikes: [Double]
        let spotIndex: Int?
        let callColumns: [OptionChainColumn]
        let putColumns: [OptionChainColumn]
        let width: CGFloat
    }

    private typealias PointerGuard = KeelPointerGuard<ChainThing, ChainControl, CellPlace, ChainAction>

    private struct SpotButtonsState: Equatable {
        let isVisible: Bool
        let buyFrame: CGRect
        let sellFrame: CGRect
        let buyTitle: String
        let sellTitle: String
        let isBuyHovered: Bool
        let isSellHovered: Bool
        let isBuyPressed: Bool
        let isSellPressed: Bool
        let theme: KeelTheme
    }

    var chainIdentity: String = ""

    var clock: any KeelClock {
        get { pointerGuard.clock }
        set { pointerGuard.clock = newValue }
    }

    var isPointerGuarded: Bool { pointerGuard.isGuarded }

    var columnHeads: (calls: [OptionColumnHead], strike: String, puts: [OptionColumnHead]) {
        didSet {
            if columnHeads.calls != oldValue.calls || columnHeads.strike != oldValue.strike || columnHeads.puts != oldValue.puts {
                syncSpotButtons()
                needsDisplay = true
            }
        }
    }

    /// Diagnostic hook recording each changed-row dirty rect submitted to AppKit (for A138 scroll-ahead testing).
    internal var onRowRectInvalidated: ((CGRect) -> Void)?

    var rows: OptionChainRows {
        didSet {
            // Another expiry has other strikes: the row under the pointer is not the one it was.
            if rows.strikes != oldValue.strikes || rows.spotIndex != oldValue.spotIndex || rows.count != oldValue.count {
                hoverTarget = nil
                syncSpotButtons()
                needsDisplay = true
                return
            }
            guard !rows.isEmpty else { return }
            let rowH = OptionChainTableView.rowHeight
            if let changes = rows.rowChanges(from: oldValue) {
                switch changes {
                case .all:
                    syncSpotButtons()
                    needsDisplay = true
                case .indices(let changed):
                    var spotChanged = false
                    for i in changed {
                        if i == rows.spotIndex { spotChanged = true }
                        let rect = CGRect(x: 0, y: 2 + CGFloat(i) * rowH, width: bounds.width, height: rowH)
                        onRowRectInvalidated?(rect)
                        setNeedsDisplay(rect)
                    }
                    if spotChanged { syncSpotButtons() }
                }
                return
            }
            var spotChanged = false
            // Mark every changed row (not just `visibleRect`) so AppKit's scroll-ahead preparedContentRect never shows stale prices (`A138`).
            for i in 0..<rows.count where rows[i] != oldValue[i] {
                if i == rows.spotIndex { spotChanged = true }
                let rect = CGRect(x: 0, y: 2 + CGFloat(i) * rowH, width: bounds.width, height: rowH)
                onRowRectInvalidated?(rect)
                setNeedsDisplay(rect)
            }
            if spotChanged { syncSpotButtons() }
        }
    }

    var figureTexts: OptionChainFigureTexts = .empty {
        didSet {
            guard figureTexts != oldValue else { return }
            syncSpotButtons()
            needsDisplay = true
        }
    }

    var shortBuyTitle: String = Localizer.english.string("trade.buy") {
        didSet { if shortBuyTitle != oldValue { syncSpotButtons() } }
    }

    var shortSellTitle: String = Localizer.english.string("trade.sell") {
        didSet { if shortSellTitle != oldValue { syncSpotButtons() } }
    }

    var isFrozen: Bool = false {
        didSet { if isFrozen != oldValue { needsDisplay = true } }
    }

    var spotHelpText: String = ""
    var addBuySharesHelpText: String = ""
    var addSellSharesHelpText: String = ""

    var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            syncSpotButtons()
            needsDisplay = true
        }
    }

    var onClickOptionCell: ((Double, OptionRight, OrderSide) -> Void)?
    var onRightClickOptionCell: ((Double, OptionRight, CGPoint) -> Void)?
    var onAddStockLeg: ((OrderSide) -> Void)?
    var onFocusChanged: ((Bool) -> Void)?
    var onKeyInput: ((KeyInputEvent) -> Bool)?

    private static var spotLegFont: NSFont { KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false) }

    let spotBuyBody: KeelGlassBody
    let spotSellBody: KeelGlassBody
    private let pointerGuard: PointerGuard
    private var spotState: SpotButtonsState?
    private var hoverTarget: HoverTarget?
    private var lastSpotStructure: StructureSnapshot?
    private var trackingAreaRef: NSTrackingArea?
    /// Where the pointer stands in the table that is seen, whatever is scrolled below it.
    var pointer: CGPoint?

    /// The row under the pointer.
    var pointerRow: Int? {
        guard let pointer, let clip = enclosingScrollView?.contentView else { return nil }
        let place = Int(floor((pointer.y + clip.bounds.minY - 2) / OptionChainTableView.rowHeight))
        return rows.indices.contains(place) ? place : nil
    }

    init(
        columnHeads: (calls: [OptionColumnHead], strike: String, puts: [OptionColumnHead]),
        rows: OptionChainRows,
        clock: any KeelClock = SystemClock(),
        theme: KeelTheme
    ) {
        self.columnHeads = columnHeads
        self.rows = rows
        self.theme = theme
        self.pointerGuard = PointerGuard(clock: clock)
        self.spotBuyBody = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
        self.spotSellBody = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
        super.init(frame: .zero)
        spotBuyBody.onDraw = { [weak self] rect in self?.drawSpotButton(isBuy: true, in: rect) }
        spotSellBody.onDraw = { [weak self] rect in self?.drawSpotButton(isBuy: false, in: rect) }
        spotBuyBody.isHidden = true
        spotSellBody.isHidden = true
        addSubview(spotBuyBody)
        addSubview(spotSellBody)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            self?.cancelPointerState(clearHover: clearHover)
        }
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        pointerGuard.noteSurfaceRevealed()
    }

    private func cancelPointerState(clearHover: Bool) {
        let had = pointerGuard.hasActivePress || pointerGuard.isSwallowingPress || (clearHover && hoverTarget != nil)
        pointerGuard.noteSurfaceLostPointer()
        if clearHover {
            hoverTarget = nil
            toolTip = nil
            pointer = nil
        }
        if had {
            syncSpotButtons()
            needsDisplay = true
        }
    }

    private func currentStructureSnapshot() -> StructureSnapshot {
        StructureSnapshot(
            chainIdentity: chainIdentity,
            strikes: rows.strikes,
            spotIndex: rows.spotIndex,
            callColumns: columnHeads.calls.map(\.id),
            putColumns: columnHeads.puts.map(\.id),
            width: (bounds.width * 2).rounded() / 2
        )
    }

    private func cellPlace(for docRect: CGRect) -> CellPlace {
        let winRect = window != nil ? convert(docRect, to: nil) : docRect
        return CellPlace(
            x: (winRect.minX * 2).rounded() / 2,
            y: (winRect.maxY * 2).rounded() / 2,
            width: (winRect.width * 2).rounded() / 2,
            height: (winRect.height * 2).rounded() / 2
        )
    }

    private func spot(atWindowPoint winPt: CGPoint) -> (spot: PointerGuard.Spot, hit: HitResult) {
        guard !isHiddenOrHasHiddenAncestor, bounds.width > 0, bounds.height > 0 else {
            return (PointerGuard.Spot(windowPoint: winPt, isInside: false), .empty)
        }
        let localPt = convert(winPt, from: nil)
        let visible = visibleRect.intersection(bounds)
        guard visible.contains(localPt), KeelPointer.isExposedAt(winPt, in: self) else {
            return (PointerGuard.Spot(windowPoint: winPt, isInside: false), .empty)
        }
        let hit = hitTestPoint(localPt)
        let sp = PointerGuard.Spot(
            windowPoint: winPt,
            isInside: true,
            thing: hit.thing,
            control: hit.control,
            place: hit.cellRect.map(cellPlace(for:))
        )
        return (sp, hit)
    }

    private func currentSpot(fallbackToWindowPointer: Bool) -> PointerGuard.Spot? {
        guard let winPt = pointerGuard.effectivePointerWindowPoint(
            in: self,
            usingWindowLocationFallback: fallbackToWindowPointer
        ) else {
            return nil
        }
        return spot(atWindowPoint: winPt).spot
    }

    private func validateActivePress() {
        guard pointerGuard.hasActivePress else { return }
        let invalidated = pointerGuard.validatePress { press in
            guard !isHiddenOrHasHiddenAncestor else { return false }
            let now = spot(atWindowPoint: press.pressPointInWindow).spot
            return now.isInside
                && now.thing == press.thing
                && now.control == press.control
                && now.place == press.initialPlace
        }
        if invalidated {
            syncSpotButtons()
            needsDisplay = true
        }
    }

    func reconcilePointerAfterContentChange(containerFrameChanged: Bool = false, armWhenSpotWasNil: Bool) {
        if pointerGuard.hasActivePress {
            validateActivePress()
        }
        let outcome = pointerGuard.reconcileAfterContentChange(
            containerFrameChanged: containerFrameChanged,
            armWhenSpotWasNil: armWhenSpotWasNil,
            fromLayout: false,
            isLayoutPending: isHiddenOrHasHiddenAncestor || bounds.width <= 0
        ) { [weak self] fallback in
            self?.currentSpot(fallbackToWindowPointer: fallback)
        }
        if outcome == .armedGuard || outcome == .clearHover {
            if hoverTarget != nil || toolTip != nil {
                hoverTarget = nil
                toolTip = nil
                syncSpotButtons()
                needsDisplay = true
            }
        }
        if pointerGuard.lastSpot != nil {
            lastSpotStructure = currentStructureSnapshot()
        }
    }

    func handleScroll(isUserMechanism: Bool) {
        let isUser = isUserMechanism && (lastSpotStructure == currentStructureSnapshot())
        let outcome = pointerGuard.noteScroll(isUserInitiated: isUser) { [weak self] fallback in
            self?.currentSpot(fallbackToWindowPointer: fallback)
        }
        if isUser {
            lastSpotStructure = currentStructureSnapshot()
            if let winPt = pointerGuard.lastPointerWindowPoint {
                let (sp, hit) = spot(atWindowPoint: winPt)
                let nextHover = sp.isInside ? hit.hover : nil
                toolTip = sp.isInside ? hit.tip : nil
                if nextHover != hoverTarget {
                    hoverTarget = nextHover
                    syncSpotButtons()
                    needsDisplay = true
                }
            }
        } else if outcome == .armedGuard || outcome == .clearHover {
            if hoverTarget != nil || toolTip != nil {
                hoverTarget = nil
                toolTip = nil
                syncSpotButtons()
                needsDisplay = true
            }
        }
    }

    func handleLiveScrollEnded() {
        if lastSpotStructure == currentStructureSnapshot() {
            handleScroll(isUserMechanism: true)
        } else {
            reconcilePointerAfterContentChange(armWhenSpotWasNil: true)
        }
    }

    override func layout() {
        super.layout()
        syncSpotButtons()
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
            x: OptionChainTableView.sideInset,
            y: 2 + CGFloat(index) * OptionChainTableView.rowHeight,
            width: max(0, bounds.width - 2 * OptionChainTableView.sideInset),
            height: OptionChainTableView.rowHeight
        )
    }

    private func resolvedLayout(forTableWidth width: CGFloat) -> OptionChainResolvedLayout {
        OptionChainColumnGeometry.resolveLayout(heads: columnHeads, tableWidth: width, figures: figureTexts)
    }

    func cellFrame(strike: Double, right: OptionRight, column: OptionChainColumn) -> CGRect? {
        guard let rowIdx = rows.index(ofStrike: strike) else { return nil }
        let geom = resolvedLayout(forTableWidth: bounds.width).geometry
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
        guard let rowIdx = rows.index(ofStrike: strike) else { return nil }
        let geom = resolvedLayout(forTableWidth: bounds.width).geometry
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
        buyTitle: String,
        sellTitle: String,
        legRect: CGRect?
    ) {
        let gap: CGFloat = KeelMetrics.tableRowButtonGap
        let edgeAir: CGFloat = 4
        let btnH = OptionsLook.buttonHeight
        let btnY = rowRect.midY - btnH * 0.5
        let fullBuyW = OptionsLook.buttonWidth(spot.buyTitle)
        let fullSellW = OptionsLook.buttonWidth(spot.sellTitle)
        let fullFits = strikeRect.minX - gap - fullBuyW >= edgeAir
            && strikeRect.maxX + gap + fullSellW <= bounds.width - edgeAir
        let buyTitle = fullFits || shortBuyTitle.isEmpty ? spot.buyTitle : shortBuyTitle
        let sellTitle = fullFits || shortSellTitle.isEmpty ? spot.sellTitle : shortSellTitle
        let buyW = fullFits ? fullBuyW : OptionsLook.buttonWidth(buyTitle)
        let sellW = fullFits ? fullSellW : OptionsLook.buttonWidth(sellTitle)

        let buyRect = CGRect(x: max(edgeAir, strikeRect.minX - gap - buyW), y: btnY, width: buyW, height: btnH)
        let sellX = min(strikeRect.maxX + gap, max(strikeRect.maxX + 2, bounds.width - edgeAir - sellW))
        let sellRect = CGRect(x: sellX, y: btnY, width: sellW, height: btnH)
        let pillH = btnH
        let pillRect = CGRect(x: strikeRect.minX, y: rowRect.midY - pillH * 0.5, width: strikeRect.width, height: pillH)

        var legRect: CGRect?
        if let legText = spot.legText, !legText.isEmpty {
            let legW = ceil(KeelTypography.measureSingleLine(legText, font: Self.spotLegFont).width + 1)
            // In a narrow window there is no room beside the button: the strategy says the same.
            let x = buyRect.minX - 8 - legW
            if x >= 4 { legRect = CGRect(x: x, y: rowRect.minY, width: legW, height: rowRect.height) }
        }
        return (buyRect, pillRect, sellRect, buyTitle, sellTitle, legRect)
    }

    func spotBuyButtonFrame() -> CGRect? {
        guard let idx = rows.spotIndex, case .spot(let spot) = rows[idx] else {
            return nil
        }
        let geom = resolvedLayout(forTableWidth: bounds.width).geometry
        return spotLayout(in: rowFrame(at: idx), strikeRect: geom.strikeRect, spot: spot).buyButton
    }

    func spotSellButtonFrame() -> CGRect? {
        guard let idx = rows.spotIndex, case .spot(let spot) = rows[idx] else {
            return nil
        }
        let geom = resolvedLayout(forTableWidth: bounds.width).geometry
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

    /// The rows that `area` touches: of a long chain only these are worked out.
    private func rowIndices(in area: CGRect) -> Range<Int> {
        guard !rows.isEmpty, area.height > 0 else { return 0..<0 }
        let first = Int(((area.minY - 2) / OptionChainTableView.rowHeight).rounded(.down))
        let last = Int(((area.maxY - 2) / OptionChainTableView.rowHeight).rounded(.up))
        return min(max(0, first), rows.count)..<min(max(0, first, last), rows.count)
    }

    /// The rows in sight, and as many above and below, so that VoiceOver finds the next one before the chain has moved.
    override func accessibilityChildren() -> [Any]? {
        let geom = resolvedLayout(forTableWidth: bounds.width).geometry
        var children: [PageAccessibilityElement] = []
        let sight = visibleRect
        for index in rowIndices(in: sight.insetBy(dx: 0, dy: -sight.height)) {
            let item = rows[index]
            let row = rowFrame(at: index)
            func element(_ label: String, _ column: CGRect, value: String? = nil, isSelected: Bool = false, press: (@MainActor () -> Void)? = nil) {
                let rect = CGRect(x: column.minX, y: row.minY, width: column.width, height: row.height)
                children.append(.make(label: label, value: value, rect: rect, in: self, isSelected: isSelected, onPress: press))
            }
            switch item {
            case .spot(let spot):
                let layout = spotLayout(in: row, strikeRect: geom.strikeRect, spot: spot)
                element("\(spotHelpText) \(spot.priceText)" + (spot.standingHelp.map { ", \($0)" } ?? ""), layout.pillRect, value: spot.legText)
                element(addBuySharesHelpText, layout.buyButton) { [weak self] in self?.onAddStockLeg?(.buy) }
                element(addSellSharesHelpText, layout.sellButton) { [weak self] in self?.onAddStockLeg?(.sell) }
            case .strike(let strike):
                func cells(_ cells: [OptionCell], _ heads: [OptionColumnHead], _ rects: [CGRect], _ right: OptionRight) {
                    for ((cell, head), rect) in zip(zip(cells, heads), rects) {
                        let press = cell.legSide.map { side -> @MainActor () -> Void in
                            { [weak self] in self?.onClickOptionCell?(strike.id, right, side) }
                        }
                        let figure = "\(head.title) \(cell.text)"
                        let label = cell.legSide != nil ? cell.help ?? cell.text
                            : cell.isStanding ? [figure, cell.help ?? ""].spokenList() : figure
                        element(label, rect, value: cell.legText, isSelected: cell.isCursor, press: press)
                    }
                }
                cells(strike.calls, columnHeads.calls, geom.callRects, .call)
                let words = ["\(columnHeads.strike) \(strike.strikeText)"] + [strike.help ?? ""] + strike.tags.map(\.help)
                element(words.filter { !$0.isEmpty }.spokenList(), geom.strikeRect)
                cells(strike.puts, columnHeads.puts, geom.putRects, .put)
            }
        }
        return children
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        keelAccessibilityHitTestChild(at: point) { ($0 as? OptionChainRowsDocumentView)?.keelAccessibilityChild(at: point) }
            ?? super.accessibilityHitTest(point)
    }

    func keelAccessibilityChild(at screenPoint: NSPoint) -> Any? {
        guard let kids = accessibilityChildren() else { return nil }
        for kid in kids.reversed() {
            if let el = kid as? NSAccessibilityElement, el.accessibilityFrame().contains(screenPoint) { return el }
        }
        return nil
    }

    private struct HitResult {
        let hover: HoverTarget?
        let thing: ChainThing?
        let control: ChainControl?
        let cellRect: CGRect?
        let tip: String?
        let rightClickContract: (Double, OptionRight)?
        let action: ChainAction?

        static let empty = HitResult(
            hover: nil, thing: nil, control: nil, cellRect: nil, tip: nil, rightClickContract: nil, action: nil
        )
    }

    private func hitTestPoint(_ pt: CGPoint) -> HitResult {
        guard pt.y >= 2 else { return .empty }
        let rowIdx = Int(floor((pt.y - 2) / OptionChainTableView.rowHeight))
        guard rows.indices.contains(rowIdx) else { return .empty }

        let geom = resolvedLayout(forTableWidth: bounds.width).geometry
        let rowR = rowFrame(at: rowIdx)

        switch rows[rowIdx] {
        case .spot(let spot):
            let layout = spotLayout(in: rowR, strikeRect: geom.strikeRect, spot: spot)
            let thing = ChainThing.spot(chainIdentity: chainIdentity)
            if layout.buyButton.contains(pt) {
                return HitResult(
                    hover: .spotBuy,
                    thing: thing,
                    control: .spotBuy,
                    cellRect: layout.buyButton,
                    tip: addBuySharesHelpText,
                    rightClickContract: nil,
                    action: .stockLeg(chainIdentity: chainIdentity, side: .buy)
                )
            }
            if layout.sellButton.contains(pt) {
                return HitResult(
                    hover: .spotSell,
                    thing: thing,
                    control: .spotSell,
                    cellRect: layout.sellButton,
                    tip: addSellSharesHelpText,
                    rightClickContract: nil,
                    action: .stockLeg(chainIdentity: chainIdentity, side: .sell)
                )
            }
            if layout.pillRect.contains(pt) {
                return HitResult(
                    hover: nil,
                    thing: thing,
                    control: nil,
                    cellRect: layout.pillRect,
                    tip: [spotHelpText, spot.standingHelp].compactMap(\.self).joined(separator: "\n"),
                    rightClickContract: nil,
                    action: nil
                )
            }
            return HitResult(hover: nil, thing: thing, control: nil, cellRect: rowR, tip: nil, rightClickContract: nil, action: nil)

        case .strike(let strikeRow):
            let thing = ChainThing.strike(chainIdentity: chainIdentity, strike: strikeRow.id)
            if geom.strikeRect.minX <= pt.x && pt.x <= geom.strikeRect.maxX {
                let tagTips = strikeRow.tags.map(\.help).filter { !$0.isEmpty }
                let combinedTip = ([strikeRow.help].compactMap(\.self) + tagTips).joined(separator: " \u{00B7} ")
                let strikeR = CGRect(x: geom.strikeRect.minX, y: rowR.minY, width: geom.strikeRect.width, height: rowR.height)
                return HitResult(
                    hover: nil,
                    thing: thing,
                    control: nil,
                    cellRect: strikeR,
                    tip: combinedTip.isEmpty ? nil : combinedTip,
                    rightClickContract: nil,
                    action: nil
                )
            }
            for (cIdx, colR) in geom.callRects.enumerated() where cIdx < strikeRow.calls.count && cIdx < columnHeads.calls.count {
                if pt.x >= colR.minX && pt.x <= colR.maxX {
                    let cell = strikeRow.calls[cIdx]
                    let colId = columnHeads.calls[cIdx].id
                    let cellR = CGRect(x: colR.minX, y: rowR.minY, width: colR.width, height: rowR.height)
                    let hv: HoverTarget? = cell.legSide != nil
                        ? .optionCell(strike: strikeRow.id, right: .call, column: colId)
                        : nil
                    let ctrl: ChainControl? = cell.legSide.map { .optionCell(right: .call, column: colId, side: $0) }
                    let act: ChainAction? = cell.legSide.map { .optionLeg(chainIdentity: chainIdentity, strike: strikeRow.id, right: .call, side: $0) }
                    return HitResult(
                        hover: hv, thing: thing, control: ctrl, cellRect: cellR,
                        tip: cell.help, rightClickContract: (strikeRow.id, .call), action: act
                    )
                }
            }
            for (cIdx, colR) in geom.putRects.enumerated() where cIdx < strikeRow.puts.count && cIdx < columnHeads.puts.count {
                if pt.x >= colR.minX && pt.x <= colR.maxX {
                    let cell = strikeRow.puts[cIdx]
                    let colId = columnHeads.puts[cIdx].id
                    let cellR = CGRect(x: colR.minX, y: rowR.minY, width: colR.width, height: rowR.height)
                    let hv: HoverTarget? = cell.legSide != nil
                        ? .optionCell(strike: strikeRow.id, right: .put, column: colId)
                        : nil
                    let ctrl: ChainControl? = cell.legSide.map { .optionCell(right: .put, column: colId, side: $0) }
                    let act: ChainAction? = cell.legSide.map { .optionLeg(chainIdentity: chainIdentity, strike: strikeRow.id, right: .put, side: $0) }
                    return HitResult(
                        hover: hv, thing: thing, control: ctrl, cellRect: cellR,
                        tip: cell.help, rightClickContract: (strikeRow.id, .put), action: act
                    )
                }
            }
            return HitResult(hover: nil, thing: thing, control: nil, cellRect: rowR, tip: nil, rightClickContract: nil, action: nil)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let winPt = event.locationInWindow
        let pt = convert(winPt, from: nil)
        pointer = CGPoint(x: pt.x, y: pt.y - (enclosingScrollView?.contentView.bounds.minY ?? 0))
        let (nextSpot, hit) = spot(atWindowPoint: winPt)
        lastSpotStructure = currentStructureSnapshot()
        guard pointerGuard.notePointerMoved(to: nextSpot) else { return }
        toolTip = nextSpot.isInside ? hit.tip : nil
        let nextHover = nextSpot.isInside ? hit.hover : nil
        if nextHover != hoverTarget {
            let oldSpot = hoverTarget == .spotBuy || hoverTarget == .spotSell
            hoverTarget = nextHover
            let newSpot = hoverTarget == .spotBuy || hoverTarget == .spotSell
            if oldSpot || newSpot { syncSpotButtons() }
            if !oldSpot || !newSpot { needsDisplay = true }
        }
    }

    override func mouseExited(with event: NSEvent) {
        if pointerGuard.hasActivePress {
            let changed = pointerGuard.dragPress(isOverPressedControl: false)
            let hadHover = hoverTarget != nil
            hoverTarget = nil
            toolTip = nil
            if changed || hadHover {
                syncSpotButtons()
                needsDisplay = true
            }
            return
        }
        pointerGuard.notePointerExited()
        toolTip = nil
        pointer = nil
        if hoverTarget != nil {
            let wasSpot = hoverTarget == .spotBuy || hoverTarget == .spotSell
            hoverTarget = nil
            if wasSpot { syncSpotButtons() }
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        takeKeyboard()
        onFocusChanged?(true)
        let winPt = event.locationInWindow
        let pt = convert(winPt, from: nil)
        pointer = CGPoint(x: pt.x, y: pt.y - (enclosingScrollView?.contentView.bounds.minY ?? 0))
        let (currentSpot, hit) = spot(atWindowPoint: winPt)
        if event.modifierFlags.contains(.control) {
            if currentSpot.isInside, let (strike, right) = hit.rightClickContract {
                onRightClickOptionCell?(strike, right, pt)
            }
            return
        }
        let prep = pointerGuard.prepareForPress(at: currentSpot)
        if prep == .armedGuard {
            hoverTarget = nil
            toolTip = nil
            syncSpotButtons()
            needsDisplay = true
        }
        lastSpotStructure = currentStructureSnapshot()
        guard let action = hit.action, currentSpot.control != nil else {
            pointerGuard.cancelPress()
            return
        }
        if pointerGuard.isGuarded(at: currentSpot) {
            pointerGuard.swallowPress()
            return
        }
        if pointerGuard.beginPress(at: currentSpot, action: action) {
            hoverTarget = hit.hover
            syncSpotButtons()
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if pointerGuard.isSwallowingPress { return }
        guard pointerGuard.hasActivePress else { return }
        validateActivePress()
        guard let press = pointerGuard.activePress, !press.isInvalidated else { return }
        let winPt = event.locationInWindow
        let (nowSpot, hit) = spot(atWindowPoint: winPt)
        let isStillOver = nowSpot.isInside
            && nowSpot.thing == press.thing
            && nowSpot.control == press.control
        let pressChanged = pointerGuard.dragPress(isOverPressedControl: isStillOver)
        let nextHover: HoverTarget? = isStillOver ? hit.hover : nil
        if pressChanged || nextHover != hoverTarget {
            hoverTarget = nextHover
            syncSpotButtons()
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        if pointerGuard.isSwallowingPress {
            _ = pointerGuard.endPress(isExposed: false) { _ in false }
            return
        }
        guard pointerGuard.hasActivePress else { return }
        validateActivePress()
        let winPt = event.locationInWindow
        let isExposed = KeelPointer.isExposedAt(winPt, in: self)
        let (releaseSpot, hit) = spot(atWindowPoint: winPt)
        let resolved = pointerGuard.endPress(at: releaseSpot, isExposed: isExposed) { press in
            releaseSpot.isInside
                && releaseSpot.thing == press.thing
                && releaseSpot.control == press.control
        }
        if releaseSpot.isInside, isExposed {
            hoverTarget = pointerGuard.isHoverSuppressed ? nil : hit.hover
            toolTip = hoverTarget == nil ? nil : hit.tip
            _ = pointerGuard.notePointerMoved(to: releaseSpot)
            lastSpotStructure = currentStructureSnapshot()
        } else {
            hoverTarget = nil
            toolTip = nil
            pointerGuard.notePointerExited()
        }
        syncSpotButtons()
        needsDisplay = true

        guard let resolved else { return }
        switch resolved {
        case .optionLeg(_, let strike, let right, let side):
            onClickOptionCell?(strike, right, side)
        case .stockLeg(_, let side):
            onAddStockLeg?(side)
        }
    }

    private func syncSpotButtons() {
        let pressedControl = pointerGuard.visuallyPressedControl?.control
        let next: SpotButtonsState
        if bounds.width > 0, let idx = rows.spotIndex, rows.indices.contains(idx), case .spot(let spot) = rows[idx] {
            let geom = resolvedLayout(forTableWidth: bounds.width).geometry
            let layout = spotLayout(in: rowFrame(at: idx), strikeRect: geom.strikeRect, spot: spot)
            next = SpotButtonsState(
                isVisible: true,
                buyFrame: layout.buyButton,
                sellFrame: layout.sellButton,
                buyTitle: layout.buyTitle,
                sellTitle: layout.sellTitle,
                isBuyHovered: hoverTarget == .spotBuy,
                isSellHovered: hoverTarget == .spotSell,
                isBuyPressed: pressedControl == .spotBuy,
                isSellPressed: pressedControl == .spotSell,
                theme: theme
            )
        } else {
            next = SpotButtonsState(
                isVisible: false,
                buyFrame: .zero,
                sellFrame: .zero,
                buyTitle: "",
                sellTitle: "",
                isBuyHovered: false,
                isSellHovered: false,
                isBuyPressed: false,
                isSellPressed: false,
                theme: theme
            )
        }
        guard next != spotState else { return }
        let prev = spotState
        spotState = next

        spotBuyBody.isHidden = !next.isVisible
        spotSellBody.isHidden = !next.isVisible
        guard next.isVisible else { return }

        if prev?.buyFrame != next.buyFrame || spotBuyBody.frame != next.buyFrame {
            spotBuyBody.frame = next.buyFrame
        }
        if prev?.sellFrame != next.sellFrame || spotSellBody.frame != next.sellFrame {
            spotSellBody.frame = next.sellFrame
        }

        let buyChanged = prev == nil
            || prev?.isVisible != true
            || prev?.buyTitle != next.buyTitle
            || prev?.isBuyHovered != next.isBuyHovered
            || prev?.isBuyPressed != next.isBuyPressed
            || prev?.theme != next.theme
        if buyChanged {
            spotBuyBody.theme = next.theme
            spotBuyBody.isUsable = true
            spotBuyBody.tint = next.theme.isWindowInactive ? nil : next.theme.riseFill
            spotBuyBody.plainFill = next.theme.isWindowInactive ? next.theme.controlFill : nil
            spotBuyBody.needsDisplay = true
        }

        let sellChanged = prev == nil
            || prev?.isVisible != true
            || prev?.sellTitle != next.sellTitle
            || prev?.isSellHovered != next.isSellHovered
            || prev?.isSellPressed != next.isSellPressed
            || prev?.theme != next.theme
        if sellChanged {
            spotSellBody.theme = next.theme
            spotSellBody.isUsable = true
            spotSellBody.tint = next.theme.isWindowInactive ? nil : next.theme.fallFill
            spotSellBody.plainFill = next.theme.isWindowInactive ? next.theme.controlFill : nil
            spotSellBody.needsDisplay = true
        }
    }

    private func drawSpotButton(isBuy: Bool, in rect: CGRect) {
        guard rect.width > 0, rect.height > 0, let state = spotState, state.isVisible else { return }
        let radius = rect.height * 0.5
        let isHovered = isBuy ? state.isBuyHovered : state.isSellHovered
        let isPressed = isBuy ? state.isBuyPressed : state.isSellPressed
        if !state.theme.isWindowInactive, isHovered || isPressed {
            let glow = isPressed ? state.theme.glassPressOnTint : state.theme.glassGlowOnTint
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: glow)
        }
        let ink = state.theme.isWindowInactive ? state.theme.glassInk : state.theme.onAccent
        let title = isBuy ? state.buyTitle : state.sellTitle
        KeelTypography.drawSingleLine(title, in: rect.insetBy(dx: 4, dy: 0), font: OptionsLook.buttonFont, color: ink, alignment: .center)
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

        let resolved = resolvedLayout(forTableWidth: rect.width)
        let geom = resolved.geometry

        let cellFont = KeelTypography.figures(ofSize: resolved.figureFontSize, weight: .regular)
        let strikeFont = KeelTypography.figures(ofSize: resolved.figureFontSize, weight: .semibold)
        let badgeFont = KeelTypography.systemFont(ofSize: 11, weight: .semibold, tabularDigits: true)

        for rowIdx in rowIndices(in: dirtyRect.intersection(rect)) {
            let item = rows[rowIdx]
            let rowR = rowFrame(at: rowIdx)

            switch item {
            case .spot(let spot):
                // Top and bottom 1 pt accent rules (`.op-spot`)
                let topRule = CGRect(x: rowR.minX, y: rowR.minY, width: rowR.width, height: 1)
                let botRule = CGRect(x: rowR.minX, y: rowR.maxY - 1, width: rowR.width, height: 1)
                theme.accent.setFill()
                topRule.fill()
                botRule.fill()

                let layout = spotLayout(in: rowR, strikeRect: geom.strikeRect, spot: spot)

                if let legR = layout.legRect, let legText = spot.legText {
                    KeelTypography.drawSingleLine(
                        legText,
                        in: legR,
                        font: Self.spotLegFont,
                        color: theme.muted,
                        alignment: .right
                    )
                }

                // Center spot price capsule
                KeelDrawing.fillRoundedRect(layout.pillRect, radius: layout.pillRect.height * 0.5, color: theme.accent.withAlphaComponent(spot.standingHelp == nil ? 1 : OptionsLook.frozenAlpha))
                KeelTypography.drawSingleLine(
                    spot.priceText,
                    in: layout.pillRect,
                    font: strikeFont,
                    color: theme.onAccent,
                    alignment: .center
                )

            case .strike(let strikeRow):
                // A chain that stands still is dimmed as a whole: figures, strikes, tags and bars.
                let context = NSGraphicsContext.current?.cgContext
                if isFrozen {
                    context?.saveGState()
                    context?.setAlpha(OptionsLook.frozenAlpha)
                    context?.beginTransparencyLayer(auxiliaryInfo: nil)
                }

                // 1. Call cells
                let pressedVis = pointerGuard.visuallyPressedControl
                for (cIdx, cell) in strikeRow.calls.enumerated() where cIdx < geom.callRects.count && cIdx < columnHeads.calls.count {
                    let colR = geom.callRects[cIdx]
                    let colId = columnHeads.calls[cIdx].id
                    let cellR = CGRect(x: colR.minX, y: rowR.minY, width: colR.width, height: rowR.height)
                    let isPressedCell: Bool
                    if let pv = pressedVis,
                       pv.thing == .strike(chainIdentity: chainIdentity, strike: strikeRow.id),
                       case .optionCell(.call, colId, _) = pv.control {
                        isPressedCell = true
                    } else {
                        isPressedCell = false
                    }
                    drawOptionCell(
                        cell,
                        in: cellR,
                        isHovered: hoverTarget == .optionCell(strike: strikeRow.id, right: .call, column: colId),
                        isPressed: isPressedCell,
                        cellFont: cellFont,
                        badgeFont: badgeFont,
                        leftPad: resolved.cellLeftPad,
                        rightPad: resolved.cellRightPad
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
                    theme.warningFill.setFill()
                    CGRect(x: strikeR.minX, y: strikeR.minY, width: 3, height: strikeR.height).fill()
                    CGRect(x: strikeR.maxX - 3, y: strikeR.minY, width: 3, height: strikeR.height).fill()
                }

                drawStrikeContent(strikeRow, in: strikeR, strikeFont: strikeFont)

                // 3. Put cells
                for (cIdx, cell) in strikeRow.puts.enumerated() where cIdx < geom.putRects.count && cIdx < columnHeads.puts.count {
                    let colR = geom.putRects[cIdx]
                    let colId = columnHeads.puts[cIdx].id
                    let cellR = CGRect(x: colR.minX, y: rowR.minY, width: colR.width, height: rowR.height)
                    let isPressedCell: Bool
                    if let pv = pressedVis,
                       pv.thing == .strike(chainIdentity: chainIdentity, strike: strikeRow.id),
                       case .optionCell(.put, colId, _) = pv.control {
                        isPressedCell = true
                    } else {
                        isPressedCell = false
                    }
                    drawOptionCell(
                        cell,
                        in: cellR,
                        isHovered: hoverTarget == .optionCell(strike: strikeRow.id, right: .put, column: colId),
                        isPressed: isPressedCell,
                        cellFont: cellFont,
                        badgeFont: badgeFont,
                        leftPad: resolved.cellLeftPad,
                        rightPad: resolved.cellRightPad
                    )
                }

                if isFrozen {
                    context?.endTransparencyLayer()
                    context?.restoreGState()
                }

                // 4. Dashed ±1σ expected-move boundaries (`.op-emt`, `.op-emb`)
                if strikeRow.isFirstInside {
                    drawDashedExpectedMoveRule(atY: rowR.minY + 0.5, in: rowR)
                }
                if strikeRow.isLastInside {
                    drawDashedExpectedMoveRule(atY: rowR.maxY - 0.5, in: rowR)
                }
            }
        }
    }

    private func drawOptionCell(
        _ cell: OptionCell,
        in cellR: CGRect,
        isHovered: Bool,
        isPressed: Bool = false,
        cellFont: NSFont,
        badgeFont: NSFont,
        leftPad: CGFloat,
        rightPad: CGFloat
    ) {
        if cell.isInTheMoney {
            OptionsLook.inTheMoney.setFill()
            cellR.fill()
        }

        if (isHovered || isPressed) && cell.legSide != nil {
            KeelDrawing.fillRoundedRect(cellR, radius: 5, color: isPressed ? theme.selectedRowOverlay : theme.hoverOverlay)
            KeelDrawing.strokeRoundedRect(cellR, radius: 5, lineWidth: 1.0, color: theme.tint)
        }

        if cell.isCursor {
            KeelDrawing.strokeRoundedRect(cellR, radius: 5, lineWidth: 2.0, color: theme.focusRing)
        }

        var leftReserved: CGFloat = leftPad
        if let legText = cell.legText, !legText.isEmpty {
            // In a narrow column the badge gives up its margins, so that the price stays whole.
            let legW = ceil(KeelTypography.measureSingleLine(legText, font: badgeFont).width)
            let room = cellR.width - ceil(KeelTypography.measureSingleLine(cell.text, font: cellFont).width) - (rightPad + 3)
            let bw = max(legW + 1, min(room, legW + 8))
            let bh = OptionsLook.tagHeight
            let badgeR = CGRect(x: cellR.minX + 2, y: cellR.midY - bh * 0.5, width: bw, height: bh)
            KeelDrawing.fillRoundedRect(badgeR, radius: 4, color: theme.tint)
            KeelTypography.drawSingleLine(
                legText,
                in: badgeR,
                font: badgeFont,
                color: theme.onTint,
                alignment: .center
            )
            leftReserved = 2 + bw
        }

        let textR = CGRect(
            x: cellR.minX + leftReserved,
            y: cellR.minY,
            width: max(0, cellR.width - leftReserved - rightPad),
            height: cellR.height
        )
        KeelTypography.drawSingleLine(
            cell.text,
            in: textR,
            font: cellFont,
            // Without a connection the whole table is paler, and says so above it.
            color: cell.isStanding && !isFrozen ? theme.muted : theme.text,
            alignment: .right
        )
    }

    private func drawStrikeContent(
        _ row: OptionStrikeRow,
        in strikeR: CGRect,
        strikeFont: NSFont
    ) {
        let strikeTextW = KeelTypography.measureSingleLine(row.strikeText, font: strikeFont).width
        let (tags, gap) = OptionsLook.tagsThatFit(row.tags, room: strikeR.width - 9 - strikeTextW)
        let totalTagsW = tags.reduce(0) { $0 + $1.width + gap }
        let totalW = totalTagsW + strikeTextW
        var cursorX = max(strikeR.minX + 5, strikeR.midX - totalW * 0.5)

        for (tag, tw) in tags {
            let th = OptionsLook.tagHeight
            let tagR = CGRect(x: cursorX, y: strikeR.midY - th * 0.5, width: tw, height: th)

            let fill: NSColor
            let fg: NSColor
            switch tag.id {
            case .heldCall, .heldPut:
                fill = theme.accentSoft
                fg = theme.accent
            case .working:
                fill = theme.controlFill
                fg = theme.text
            case .adjusted:
                fill = theme.warningSoft
                fg = theme.warning
            }

            OptionsLook.drawTag(tag.text, in: tagR, fill: fill, ink: fg)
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
            // Beside a preview the column has no room for `Adj`: the strike has its color then.
            color: row.isBeingLookedUp ? theme.muted
                : row.tags.last?.id == .adjusted && tags.last?.tag.id != .adjusted ? theme.warning : theme.text,
            alignment: .left
        )
    }

    private func drawDashedExpectedMoveRule(atY y: CGFloat, in row: CGRect) {
        let path = NSBezierPath()
        path.lineWidth = 1
        let pattern: [CGFloat] = [3, 2]
        path.setLineDash(pattern, count: pattern.count, phase: 0)
        path.move(to: CGPoint(x: row.minX, y: y))
        path.line(to: CGPoint(x: row.maxX, y: y))
        theme.warningFill.setStroke()
        path.stroke()
    }
}
