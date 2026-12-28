import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Portfolio Account Summary header (`PLAN.md` A02, `FEATURE-SPEC.md` §2, `account.html` / `account.css` / `account.js`).
///
/// Renders:
/// - 6 hero account tiles (`Net liquidation`, `Day P&L`, `Unrealized`, `Realized today`, `Excess liquidity` with `25%/10%` cushion bar, `Buying power`)
///   with What-If `"→ ..."` scenario projections and the trailing 3-minute `asOf` freshness stamp (reflowing into 3 columns beside Docked Peek).
/// - Collapsible 7 secondary detail figures (`Cash` / `Cash (margin loan)`, `Stock value`, `Option value`, `Initial margin`, `Maintenance margin`, `Leverage`, `Accrued dividends`).
@MainActor
public final class AccountSummaryView: KeelFlippedView, KeelThemeable {
    public var viewModel: AccountHeaderViewModel {
        didSet {
            guard viewModel != oldValue else { return }
            let heightChanged = bounds.width > 0
                && abs(preferredHeight(forWidth: bounds.width) - bounds.height) > 0.5
            let structureChanged = heightChanged
                || viewModel.tiles.count != oldValue.tiles.count
                || viewModel.isDetailsExpanded != oldValue.isDetailsExpanded
                || viewModel.detailFigures.count != oldValue.detailFigures.count
                || viewModel.whatIf.isOpen != oldValue.whatIf.isOpen
                || viewModel.freshnessStamp != oldValue.freshnessStamp
                || viewModel.tiles.contains(where: { $0.scenarioProjectionText != nil }) != oldValue.tiles.contains(where: { $0.scenarioProjectionText != nil })
            rebuildControlsAndMetrics(needsRelayout: structureChanged)
        }
    }

    public var summaryAccessibilityLabel: String {
        didSet {
            if summaryAccessibilityLabel != oldValue { setAccessibilityLabel(summaryAccessibilityLabel) }
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            cushionMeterView.theme = theme
            makeCardButton.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    /// Invoked when the user clicks `Excess liquidity` or `Buying power` to toggle the `Margin Outlook` popover.
    public var onToggleMarginOutlook: ((_ tileId: AccountFigureId, _ tileRectInSelf: CGRect) -> Void)?
    public var onToggleDetailsExpanded: ((Bool) -> Void)?

    /// The small button beside Day P&L (`A61`). It shows while the pointer is on the figure, or while it has the keys.
    public var onMakeCard: (() -> Void)? {
        didSet { needsLayout = true }
    }
    let makeCardButton = KeelIconButton(icon: .card, accessibilityTitle: "", sizeStyle: .regular24)
    private var isPointerOnDayResult = false {
        didSet { if isPointerOnDayResult != oldValue { showMakeCardButton() } }
    }

    private let cushionMeterView: KeelMeterView

    private var computedTileRects: [AccountFigureId: CGRect] = [:]
    private var computedStampRect: CGRect = .zero
    private var computedDetailItemsLayout: [(item: AccountDetailFigureViewModel, rect: CGRect)] = []
    private var computedGrid: GridPlan?
    private var hoveredTileId: AccountFigureId?
    private var trackingAreaRef: NSTrackingArea?

    public init(
        viewModel: AccountHeaderViewModel,
        summaryAccessibilityLabel: String = Localizer.english.string("account.a11ySummary"),
        theme: KeelTheme = .default
    ) {
        self.viewModel = viewModel
        self.summaryAccessibilityLabel = summaryAccessibilityLabel
        self.theme = theme
        self.cushionMeterView = KeelMeterView(
            value: 0,
            maximum: 100,
            tone: .normal,
            theme: theme
        )
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(summaryAccessibilityLabel)

        addSubview(cushionMeterView)
        makeCardButton.isHidden = true
        makeCardButton.onAction = { [weak self] in self?.onMakeCard?() }
        addSubview(makeCardButton)
        rebuildControlsAndMetrics()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private func rebuildControlsAndMetrics(needsRelayout: Bool = true) {
        let wasHidden = cushionMeterView.isHidden
        let oldCaption = cushionMeterView.captionText
        if let excessTile = viewModel.tiles.first(where: { $0.id == .excessLiquidity }),
           let barPct = excessTile.cushionBarPercent,
           let band = excessTile.cushionBand {
            if cushionMeterView.isHidden { cushionMeterView.isHidden = false }
            cushionMeterView.value = barPct
            cushionMeterView.maximum = 100.0
            switch band {
            case .comfortable: cushionMeterView.tone = .normal
            case .watch: cushionMeterView.tone = .warning
            case .low, .belowZero: cushionMeterView.tone = .critical
            }
            // The bar is empty then: its word says it in the colour of danger.
            cushionMeterView.captionTone = band == .belowZero ? .critical : nil
            cushionMeterView.captionText = excessTile.cushionBandWord
            let label = [excessTile.caption, excessTile.cushionBandWord].compactMap(\.self).filter { !$0.isEmpty }.spokenList()
            if cushionMeterView.accessibilityLabel() != label { cushionMeterView.setAccessibilityLabel(label) }
        } else {
            if !cushionMeterView.isHidden { cushionMeterView.isHidden = true }
        }
        if needsRelayout || wasHidden != cushionMeterView.isHidden || oldCaption != cushionMeterView.captionText {
            needsLayout = true
        }
        needsDisplay = true
    }

    private func showMakeCardButton() {
        let hasFigure = viewModel.tiles.contains { $0.id == .dayPnL && $0.valueTone != .neutral }
        makeCardButton.isHidden = onMakeCard == nil || !hasFigure
        let hasKeys = window?.firstResponder === makeCardButton
        makeCardButton.alphaValue = isPointerOnDayResult || hasKeys ? 1 : 0
    }

    /// Returns the bounding box of a hero account tile in `AccountSummaryView` coordinates.
    public func tileFrame(for figureId: AccountFigureId) -> CGRect? {
        computedTileRects[figureId]
    }

    /// Common horizontal lines shared by every tile in one row of the account header (`A150`).
    struct RowLines: Equatable {
        let tileIds: [AccountFigureId]
        let rect: CGRect
        let captionY: CGFloat
        let figureTopY: CGFloat
        let figureBandHeight: CGFloat
        let figureBaselineY: CGFloat
        let subLineY: CGFloat?
        let scenarioY: CGFloat?
    }

    private struct GridPlan {
        let columns: Int
        let heroSize: CGFloat
        let regularSize: CGFloat
        let tileRects: [AccountFigureId: CGRect]
        let rows: [RowLines]
        let rowByTile: [AccountFigureId: Int]
        let stampRect: CGRect
        let stampLineCount: Int
        let tilesHeight: CGFloat
    }

    private static let heroTrackingEm: CGFloat = -0.02
    private static let captionHeight: CGFloat = 14
    private static let subLineHeight: CGFloat = 14
    private static let scenarioHeight: CGFloat = 15
    private static let detailStep: CGFloat = 20
    /// Between the time of the figures and the first line, and under the last one.
    private static let detailRoom: (above: CGFloat, below: CGFloat) = (2.5, 6.5)

    private static func figureFont(isHero: Bool, heroSize: CGFloat, regularSize: CGFloat) -> NSFont {
        isHero
            ? KeelTypography.figures(ofSize: heroSize, weight: .semibold)
            : KeelTypography.figures(ofSize: regularSize, weight: .medium)
    }

    private static func heroLetterSpacing(for pointSize: CGFloat) -> CGFloat {
        heroTrackingEm * pointSize
    }

    private static func figureBoxHeight(isHero: Bool, heroSize: CGFloat, regularSize: CGFloat, isSingleRow: Bool) -> CGFloat {
        if isHero {
            if heroSize >= 32 { return 38 }
            if isSingleRow {
                return heroSize >= 28 ? 32 : ceil(heroSize * 1.15)
            }
            return heroSize >= 28 ? 34 : ceil(heroSize * 1.2)
        }
        if isSingleRow {
            return regularSize >= 18 ? 21 : ceil(regularSize * 1.2)
        }
        return regularSize >= 18 ? 23 : ceil(regularSize * 1.25)
    }

    private static var subtitleFont: NSFont { KeelTypography.figures(ofSize: 12, weight: .regular) }
    private static var detailCaptionFont: NSFont { KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false) }
    private static var detailValueFont: NSFont { KeelTypography.figures(ofSize: 12, weight: .regular) }

    /// Beside the line of `.ac-t` stand 12 points on both sides; the first tile of a row has no line and begins at 4.
    private static func padding(isLeading: Bool) -> (left: CGFloat, right: CGFloat) { (isLeading ? 4 : 12.5, 12) }

    private static func measureFigure(_ text: String, isHero: Bool, heroSize: CGFloat, regularSize: CGFloat) -> CGFloat {
        let font = figureFont(isHero: isHero, heroSize: heroSize, regularSize: regularSize)
        let kern = isHero ? heroLetterSpacing(for: heroSize) : 0
        return KeelTypography.measureSingleLine(text, font: font, letterSpacing: kern).width
    }

    private func neededWidth(
        of tile: AccountHeroTileViewModel,
        isLeading: Bool,
        heroSize: CGFloat,
        regularSize: CGFloat
    ) -> CGFloat {
        let pad = Self.padding(isLeading: isLeading)
        let capW = KeelTypography.measureSingleLine(tile.caption, font: KeelTypography.font(.subheadline, tabularDigits: false)).width
        let figW = Self.measureFigure(tile.formattedValue, isHero: tile.isHero, heroSize: heroSize, regularSize: regularSize)
        let subW = tile.subtitle.map { $0.isEmpty ? 0 : KeelTypography.measureSingleLine($0, font: Self.subtitleFont).width + 2 } ?? 0
        let scenW = tile.scenarioProjectionText.map {
            $0.isEmpty ? 0 : KeelTypography.measureSingleLine($0, font: KeelTypography.figures(ofSize: 12, weight: .medium)).width + 2
        } ?? 0
        let meterW: CGFloat
        if hasMeter(tile) {
            let wordW = tile.cushionBandWord.map {
                KeelTypography.measureSingleLine($0, font: KeelTypography.font(.subheadline, tabularDigits: false)).width
            } ?? 0
            meterW = 48 + (wordW > 0 ? 8 + wordW : 0)
        } else {
            meterW = 0
        }
        return ceil(pad.left + max(capW, figW, subW, scenW, meterW) + pad.right)
    }

    /// The tiles share the row by their weight. One whose figure would not fit gets what the others have to spare.
    private static func widths(_ shares: [CGFloat], needed: [CGFloat]) -> [CGFloat] {
        let missing = zip(shares, needed).reduce(0) { $0 + max(0, $1.1 - $1.0) }
        let spare = zip(shares, needed).reduce(0) { $0 + max(0, $1.0 - $1.1) }
        guard missing > 0, spare > 0 else { return shares }
        let part = min(1, missing / spare)
        return zip(shares, needed).map { $0 < $1 ? $0 + ($1 - $0) * min(1, spare / missing) : $0 - ($0 - $1) * part }
    }

    private func hasMeter(_ tile: AccountHeroTileViewModel) -> Bool { tile.id == .excessLiquidity && !cushionMeterView.isHidden }

    private func computeGrid(forWidth width: CGFloat) -> GridPlan {
        let padX: CGFloat = 14
        let innerW = max(200, width - padX * 2)
        let tiles = viewModel.tiles
        let count = tiles.count

        // 1. Choose column count and font sizes so every figure fits whole across the full width
        //    (the `as of` freshness stamp stands on its own full-width line directly below the tiles,
        //    matching the 09:15 prototype).
        var cols = max(1, count)
        var heroSize: CGFloat = 32
        var regularSize: CGFloat = 18

        func fitsInOneRow(hero: CGFloat, regular: CGFloat) -> Bool {
            guard count > 0 else { return true }
            let sum = tiles.enumerated().reduce(CGFloat(0)) { acc, pair in
                acc + neededWidth(of: pair.element, isLeading: pair.offset == 0, heroSize: hero, regularSize: regular)
            }
            return sum <= innerW
        }

        if count > 0, innerW >= 820, fitsInOneRow(hero: 32, regular: 18) {
            cols = count
            heroSize = 32
            regularSize = 18
        } else if count > 0, innerW >= 820, fitsInOneRow(hero: 28, regular: 18) {
            cols = count
            heroSize = 28
            regularSize = 18
        } else {
            // Wrapped grid: 3 columns x 2 rows when roomy (e.g. 960-1000 wide undocked),
            // 2 columns x 3 rows beside the docked 560 pt preview or when 7-digit figures need room.
            heroSize = 28
            regularSize = 18
            func fitsWrapped(columns: Int, hero: CGFloat, regular: CGFloat) -> Bool {
                let colW = floor(innerW / CGFloat(columns))
                return tiles.enumerated().allSatisfy { idx, tile in
                    neededWidth(of: tile, isLeading: idx % columns == 0, heroSize: hero, regularSize: regular) <= colW + 2
                }
            }
            if innerW >= 590, fitsWrapped(columns: 3, hero: 28, regular: 18) {
                cols = 3
            } else if fitsWrapped(columns: 2, hero: 28, regular: 18) {
                cols = 2
            } else {
                cols = innerW >= 320 ? 2 : 1
                for (h, r) in [(CGFloat(26), CGFloat(17)), (24, 16), (22, 15), (20, 14), (18, 13), (16, 12)] {
                    heroSize = h
                    regularSize = r
                    if fitsWrapped(columns: cols, hero: h, regular: r) { break }
                }
            }
        }

        // 2. Build rows with exact shared lines (captionY, figureBaselineY, subLineY, scenarioY).
        var tileRects: [AccountFigureId: CGRect] = [:]
        var rows: [RowLines] = []
        var rowByTile: [AccountFigureId: Int] = [:]
        let isSingleRow = (cols == count && count > 0)

        let tilesBottom: CGFloat

        if isSingleRow {
            let needed = tiles.enumerated().map { idx, tile in
                neededWidth(of: tile, isLeading: idx == 0, heroSize: heroSize, regularSize: regularSize)
            }
            let tilesAvailW = innerW

            let weights: [CGFloat] = tiles.enumerated().map { idx, _ in idx == 0 ? 1.45 : 1.0 }
            let pads: [CGFloat] = tiles.indices.map { idx in
                let p = Self.padding(isLeading: idx == 0)
                return p.left + p.right
            }
            let unit = max(0, tilesAvailW - pads.reduce(0, +)) / max(1.0, weights.reduce(0, +))
            let shares = zip(weights, pads).map { $0 * unit + $1 }
            let resolvedW = Self.widths(shares, needed: needed)

            let rowHasHero = tiles.contains(where: \.isHero)
            let rowHasSub = tiles.contains { hasMeter($0) || ($0.subtitle?.isEmpty == false) }
            let rowHasScen = tiles.contains { $0.scenarioProjectionText?.isEmpty == false }

            let topPad: CGFloat = 8
            let bottomPad: CGFloat = 6
            let captionY = topPad
            let figureTopY = captionY + Self.captionHeight + 4
            let figureBandH = Self.figureBoxHeight(isHero: rowHasHero, heroSize: heroSize, regularSize: regularSize, isSingleRow: true)
            let refFont = Self.figureFont(isHero: rowHasHero, heroSize: heroSize, regularSize: regularSize)
            let baselineY = KeelTypography.baselineY(
                in: CGRect(x: 0, y: figureTopY, width: 100, height: figureBandH),
                font: refFont
            )
            let subLineY: CGFloat? = rowHasSub ? (figureTopY + figureBandH + 2) : nil
            let scenarioY: CGFloat? = rowHasScen ? ((subLineY.map { $0 + Self.subLineHeight + 2 }) ?? (figureTopY + figureBandH + 2)) : nil
            let contentBottom = (scenarioY.map { $0 + Self.scenarioHeight })
                ?? (subLineY.map { $0 + Self.subLineHeight })
                ?? (figureTopY + figureBandH)
            let rowH = contentBottom + bottomPad

            var x = padX
            for (idx, tile) in tiles.enumerated() {
                let w = (idx == tiles.count - 1)
                    ? max(40, padX + tilesAvailW - x)
                    : PortfolioLook.half(resolvedW[idx])
                tileRects[tile.id] = CGRect(x: x, y: 0, width: w, height: rowH)
                rowByTile[tile.id] = 0
                x += w
            }
            rows.append(RowLines(
                tileIds: tiles.map(\.id),
                rect: CGRect(x: padX, y: 0, width: tilesAvailW, height: rowH),
                captionY: captionY,
                figureTopY: figureTopY,
                figureBandHeight: figureBandH,
                figureBaselineY: baselineY,
                subLineY: subLineY,
                scenarioY: scenarioY
            ))
            tilesBottom = rowH + 2
        } else {
            let wideBandH = Self.figureBoxHeight(isHero: true, heroSize: 32, regularSize: 18, isSingleRow: true)
            let wideFont = Self.figureFont(isHero: true, heroSize: 32, regularSize: 18)
            let wideMeterGap = (wideBandH + 2) - KeelTypography.baselineY(
                in: CGRect(x: 0, y: 0, width: 100, height: wideBandH),
                font: wideFont
            )
            let colW = floor(innerW / CGFloat(cols))
            let rowCount = max(1, (count + cols - 1) / cols)
            var yCursor: CGFloat = 2

            for r in 0..<rowCount {
                let start = r * cols
                let end = min(count, start + cols)
                let rowTiles = Array(tiles[start..<end])
                let rowHasHero = rowTiles.contains(where: \.isHero)
                let rowHasMeter = rowTiles.contains(where: hasMeter)
                let rowHasSub = rowHasMeter || rowTiles.contains { $0.subtitle?.isEmpty == false }
                let rowHasScen = rowTiles.contains { $0.scenarioProjectionText?.isEmpty == false }

                let topPad: CGFloat = 2
                let bottomPad: CGFloat = 3
                let captionY = yCursor + topPad
                let figureTopY = captionY + Self.captionHeight + 2
                let figureBandH = Self.figureBoxHeight(isHero: rowHasHero, heroSize: heroSize, regularSize: regularSize, isSingleRow: false)
                let refFont = Self.figureFont(isHero: rowHasHero, heroSize: heroSize, regularSize: regularSize)
                let baselineY = KeelTypography.baselineY(
                    in: CGRect(x: 0, y: figureTopY, width: 100, height: figureBandH),
                    font: refFont
                )
                let subLineY: CGFloat? = rowHasSub
                    ? (rowHasMeter ? max(figureTopY + figureBandH + 1, ceil(baselineY + wideMeterGap)) : figureTopY + figureBandH + 1)
                    : nil
                let scenarioY: CGFloat? = rowHasScen ? ((subLineY.map { $0 + Self.subLineHeight + 1 }) ?? (figureTopY + figureBandH + 1)) : nil
                let contentBottom = (scenarioY.map { $0 + Self.scenarioHeight })
                    ?? (subLineY.map { $0 + Self.subLineHeight })
                    ?? (figureTopY + figureBandH)
                let rowH = (contentBottom - yCursor) + bottomPad

                for (c, tile) in rowTiles.enumerated() {
                    let w = (c == cols - 1) ? (innerW - colW * CGFloat(cols - 1)) : colW
                    tileRects[tile.id] = CGRect(x: padX + CGFloat(c) * colW, y: yCursor, width: w, height: rowH)
                    rowByTile[tile.id] = r
                }
                rows.append(RowLines(
                    tileIds: rowTiles.map(\.id),
                    rect: CGRect(x: padX, y: yCursor, width: innerW, height: rowH),
                    captionY: captionY,
                    figureTopY: figureTopY,
                    figureBandHeight: figureBandH,
                    figureBaselineY: baselineY,
                    subLineY: subLineY,
                    scenarioY: scenarioY
                ))
                yCursor += rowH + 1
            }
            tilesBottom = yCursor
        }

        // 3. Full-width freshness stamp below the tiles (1 line at 1440/2560, at most 2 lines when narrow).
        let stampW = max(1, innerW - 8)
        let wrappedH = viewModel.freshnessStamp.isEmpty
            ? 0
            : min(KeelTextStyle.subheadline.lineHeight * 2, PortfolioLook.wrappedHeight(viewModel.freshnessStamp, style: .subheadline, width: stampW))
        let stampH = viewModel.freshnessStamp.isEmpty ? 0 : max(KeelTextStyle.subheadline.lineHeight, wrappedH)
        let stampRect = CGRect(x: padX + 4, y: tilesBottom, width: stampW, height: stampH)
        let stampLineCount = viewModel.freshnessStamp.isEmpty
            ? 0
            : max(1, Int((wrappedH / KeelTextStyle.subheadline.lineHeight).rounded()))
        let tilesHeight = tilesBottom + (viewModel.freshnessStamp.isEmpty ? 0 : stampH + 2)

        return GridPlan(
            columns: cols,
            heroSize: heroSize,
            regularSize: regularSize,
            tileRects: tileRects,
            rows: rows,
            rowByTile: rowByTile,
            stampRect: stampRect,
            stampLineCount: stampLineCount,
            tilesHeight: tilesHeight
        )
    }

    public func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        let innerW = max(200, width - 28)
        let grid = computeGrid(forWidth: width)
        let detailH: CGFloat
        if viewModel.isDetailsExpanded {
            let rows = measureDetailRows(availableWidth: innerW)
            detailH = Self.detailRoom.above + CGFloat(max(1, rows.rowCount)) * Self.detailStep + Self.detailRoom.below
        } else {
            detailH = 22
        }
        return grid.tilesHeight + detailH
    }

    /// Where the captions stand, in the order of the figures.
    var captionTops: [CGFloat] {
        guard let grid = computedGrid else { return [] }
        return viewModel.tiles.compactMap { tile in
            grid.rowByTile[tile.id].map { grid.rows[$0].captionY }
        }
    }

    /// Common line geometry for each row of tiles (for layout verification tests).
    var layoutRows: [RowLines] { computedGrid?.rows ?? [] }

    /// Exact baseline Y of every figure drawn in the account header (for layout verification tests).
    var tileFigureBaselines: [AccountFigureId: CGFloat] {
        guard let grid = computedGrid else { return [:] }
        let isSingleRow = grid.columns == viewModel.tiles.count && !viewModel.tiles.isEmpty
        var out: [AccountFigureId: CGFloat] = [:]
        for tile in viewModel.tiles {
            guard let rowIdx = grid.rowByTile[tile.id] else { continue }
            let row = grid.rows[rowIdx]
            let font = Self.figureFont(isHero: tile.isHero, heroSize: grid.heroSize, regularSize: grid.regularSize)
            let boxH = Self.figureBoxHeight(isHero: tile.isHero, heroSize: grid.heroSize, regularSize: grid.regularSize, isSingleRow: isSingleRow)
            let minY = KeelTypography.boxMinY(forBaseline: row.figureBaselineY, boxHeight: boxH, font: font)
            out[tile.id] = KeelTypography.baselineY(in: CGRect(x: 0, y: minY, width: 100, height: boxH), font: font)
        }
        return out
    }

    /// Sub-line frame (Day P&L percentage or Excess Liquidity cushion meter) per tile.
    var tileSubLineFrames: [AccountFigureId: CGRect] {
        guard let grid = computedGrid else { return [:] }
        var out: [AccountFigureId: CGRect] = [:]
        for (idx, tile) in viewModel.tiles.enumerated() {
            guard let rect = grid.tileRects[tile.id],
                  let rowIdx = grid.rowByTile[tile.id],
                  let subY = grid.rows[rowIdx].subLineY else { continue }
            let isLeading = idx % grid.columns == 0
            let leadPad = Self.padding(isLeading: isLeading).left
            if tile.id == .excessLiquidity, !cushionMeterView.isHidden {
                out[tile.id] = cushionMeterView.frame
            } else if let sub = tile.subtitle, !sub.isEmpty {
                out[tile.id] = CGRect(x: rect.minX + leadPad, y: subY, width: max(0, rect.width - leadPad - 8), height: Self.subLineHeight)
            }
        }
        return out
    }

    /// Number of wrapped lines used by the freshness stamp at the current width.
    var stampLineCount: Int { computedGrid?.stampLineCount ?? 0 }

    /// Active font size of the Net Liquidation hero figure.
    var heroFontPointSize: CGFloat { computedGrid?.heroSize ?? 32 }

    private func measureDetailRows(availableWidth: CGFloat) -> (
        placements: [(item: AccountDetailFigureViewModel, rect: CGRect)],
        rowCount: Int
    ) {
        let capFont = Self.detailCaptionFont
        let valFont = Self.detailValueFont
        var placements: [(item: AccountDetailFigureViewModel, rect: CGRect)] = []
        var cursorX: CGFloat = 0
        var rowIndex = 0
        let lineH: CGFloat = 18
        let rowStep = Self.detailStep
        let maxW = max(160, availableWidth)

        for item in viewModel.detailFigures {
            let capW = KeelTypography.measureSingleLine(item.caption, font: capFont).width
            let valW = KeelTypography.measureSingleLine(item.formattedValue, font: valFont).width
            let itemW = ceil(capW + 5 + valW)
            if cursorX > 0 && (cursorX + itemW > maxW) {
                rowIndex += 1
                cursorX = 0
            }
            let rect = CGRect(x: cursorX, y: CGFloat(rowIndex) * rowStep, width: itemW, height: lineH)
            placements.append((item, rect))
            cursorX += itemW + 12
        }
        return (placements, rowIndex + 1)
    }

    override public func layout() {
        super.layout()
        let padX: CGFloat = 14
        let innerW = max(200, bounds.width - padX * 2)
        let grid = computeGrid(forWidth: bounds.width)
        computedGrid = grid
        computedTileRects = grid.tileRects
        computedStampRect = grid.stampRect

        let tiles = viewModel.tiles
        if let tile = tiles.first(where: hasMeter),
           let exRect = computedTileRects[.excessLiquidity],
           let exIdx = tiles.firstIndex(where: { $0.id == .excessLiquidity }),
           let rowIdx = grid.rowByTile[.excessLiquidity],
           let meterY = grid.rows[rowIdx].subLineY {
            let word = tile.cushionBandWord.map {
                KeelTypography.measureSingleLine($0, font: KeelTypography.font(.subheadline, tabularDigits: false)).width
            } ?? 0
            let padding = Self.padding(isLeading: exIdx % grid.columns == 0)
            let free = exRect.width - padding.left - padding.right
            let bar = min(90, max(24, free - 6 - word))
            cushionMeterView.frame = CGRect(
                x: exRect.minX + padding.left,
                y: meterY,
                width: bar + (word > 0 ? 8 + word : 0),
                height: Self.subLineHeight
            )
        }

        if let day = computedTileRects[.dayPnL],
           onMakeCard != nil,
           let tile = tiles.first(where: { $0.id == .dayPnL }),
           let dayIdx = tiles.firstIndex(where: { $0.id == .dayPnL }),
           let rowIdx = grid.rowByTile[.dayPnL] {
            let isLeading = dayIdx % grid.columns == 0
            let isSingleRow = grid.columns == tiles.count && !tiles.isEmpty
            let row = grid.rows[rowIdx]
            let font = Self.figureFont(isHero: tile.isHero, heroSize: grid.heroSize, regularSize: grid.regularSize)
            let boxH = Self.figureBoxHeight(isHero: tile.isHero, heroSize: grid.heroSize, regularSize: grid.regularSize, isSingleRow: isSingleRow)
            let figY = KeelTypography.boxMinY(forBaseline: row.figureBaselineY, boxHeight: boxH, font: font)
            let figureW = Self.measureFigure(tile.formattedValue, isHero: tile.isHero, heroSize: grid.heroSize, regularSize: grid.regularSize)
            let x = day.minX + Self.padding(isLeading: isLeading).left + figureW + 4
            let side = makeCardButton.sizeStyle.dimension
            makeCardButton.frame = CGRect(
                x: min(x, day.maxX - side),
                y: (figY + (boxH - side) * 0.5).rounded(),
                width: side,
                height: side
            )
        }
        showMakeCardButton()

        // Detail figures row(s)
        let detailStartY = grid.tilesHeight + Self.detailRoom.above
        if viewModel.isDetailsExpanded {
            let measured = measureDetailRows(availableWidth: innerW)
            computedDetailItemsLayout = measured.placements.map { entry in
                (
                    entry.item,
                    entry.rect.offsetBy(dx: padX, dy: detailStartY)
                )
            }
        } else {
            computedDetailItemsLayout = []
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

    override public func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        var hitClickTile: AccountFigureId?
        var hitTip: String?
        isPointerOnDayResult = computedTileRects[.dayPnL]?.contains(pt) == true
        for tile in viewModel.tiles {
            if let rect = computedTileRects[tile.id], rect.contains(pt) {
                hitTip = tile.helpTooltip
                if tile.opensMarginOutlookPopover {
                    hitClickTile = tile.id
                }
                break
            }
        }
        if hitTip == nil {
            for (detail, rect) in computedDetailItemsLayout where rect.contains(pt) {
                hitTip = detail.helpTooltip
                break
            }
        }
        toolTip = hitTip
        if hoveredTileId != hitClickTile {
            hoveredTileId = hitClickTile
            needsDisplay = true
        }
    }

    override public func mouseExited(with event: NSEvent) {
        isPointerOnDayResult = false
        if hoveredTileId != nil {
            hoveredTileId = nil
            needsDisplay = true
        }
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        for tile in viewModel.tiles where tile.opensMarginOutlookPopover {
            if let rect = computedTileRects[tile.id], rect.contains(pt) {
                onToggleMarginOutlook?(tile.id, rect)
                return
            }
        }
        super.mouseDown(with: event)
    }

    // MARK: - VoiceOver

    /// Every figure is read with its name, the word of the bar with the figure it belongs to.
    override public func accessibilityChildren() -> [Any]? {
        var children: [Any] = viewModel.tiles.compactMap { tile in
            guard let rect = computedTileRects[tile.id] else { return nil }
            let value = [
                tile.formattedValue, tile.subtitle, hasMeter(tile) ? tile.cushionBandWord : nil, tile.scenarioProjectionText
            ].compactMap(\.self).filter { !$0.isEmpty }.spokenList()
            let press: @MainActor () -> Void = { [weak self] in self?.onToggleMarginOutlook?(tile.id, rect) }
            let element = PageAccessibilityElement.make(
                label: tile.caption, value: value, rect: rect, in: self, onPress: tile.opensMarginOutlookPopover ? press : nil
            )
            element.setAccessibilityHelp(tile.helpTooltip)
            return element
        }
        if !makeCardButton.isHidden { children.append(makeCardButton) }
        if !viewModel.freshnessStamp.isEmpty {
            children.append(PageAccessibilityElement.make(label: viewModel.freshnessStamp, rect: computedStampRect, in: self))
        }
        for (item, rect) in computedDetailItemsLayout {
            let element = PageAccessibilityElement.make(label: item.caption, value: item.formattedValue, rect: rect, in: self)
            element.setAccessibilityHelp(item.helpTooltip)
            children.append(element)
        }
        return children
    }

    private func resolvedValueColor(for tone: SemanticValueTone, isDimmed: Bool) -> NSColor {
        let base: NSColor
        switch tone {
        case .neutral: base = theme.text
        case .positive: base = theme.rise
        case .negative: base = theme.fall
        case .warning: base = theme.warning
        case .critical: base = theme.danger
        }
        return isDimmed ? base.withAlphaComponent(0.50) : base
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()

        let grid = computedGrid ?? computeGrid(forWidth: bounds.width)
        let capFont = KeelTypography.font(.subheadline, tabularDigits: false)
        let scenFont = KeelTypography.figures(ofSize: 12, weight: .medium)
        let subFont = Self.subtitleFont

        for (idx, tile) in viewModel.tiles.enumerated() {
            guard let rect = computedTileRects[tile.id],
                  let rowIdx = grid.rowByTile[tile.id] else { continue }
            let row = grid.rows[rowIdx]
            let isLeadingColumn = (idx % grid.columns == 0)

            let isActivePopoverAnchor = viewModel.marginOutlook.isOpen && tile.id == .excessLiquidity
            if hoveredTileId == tile.id || isActivePopoverAnchor {
                KeelDrawing.fillRoundedRect(rect, radius: 6, color: theme.hoverOverlay)
            }

            if !isLeadingColumn {
                theme.line.setFill()
                CGRect(x: rect.minX, y: rect.minY, width: 0.5, height: rect.height).fill()
            }

            let leadPad = Self.padding(isLeading: isLeadingColumn).left
            let innerX = rect.minX + leadPad
            let innerW = max(0, rect.width - leadPad - 8)

            // 1. Common caption line for this row
            KeelTypography.drawSingleLine(
                tile.caption,
                in: CGRect(x: innerX, y: row.captionY, width: innerW, height: Self.captionHeight),
                font: capFont,
                color: theme.muted,
                alignment: .left
            )

            // 2. Common baseline for every figure in this row (hero total and secondary tiles alike)
            let isSingleRow = grid.columns == viewModel.tiles.count && !viewModel.tiles.isEmpty
            let figFont = Self.figureFont(isHero: tile.isHero, heroSize: grid.heroSize, regularSize: grid.regularSize)
            let figBoxH = Self.figureBoxHeight(isHero: tile.isHero, heroSize: grid.heroSize, regularSize: grid.regularSize, isSingleRow: isSingleRow)
            let figMinY = KeelTypography.boxMinY(forBaseline: row.figureBaselineY, boxHeight: figBoxH, font: figFont)
            let figColor = resolvedValueColor(for: tile.valueTone, isDimmed: tile.isDimmedWhenFrozen)
            let kern = tile.isHero ? Self.heroLetterSpacing(for: grid.heroSize) : 0
            KeelTypography.drawSingleLine(
                tile.formattedValue,
                in: CGRect(x: innerX, y: figMinY, width: innerW, height: figBoxH),
                font: figFont,
                color: figColor,
                alignment: .left,
                letterSpacing: kern
            )

            // 3. Common sub-line below figures (Day P&L percentage stands on the same line as Excess Liquidity's meter)
            if let sub = tile.subtitle, !sub.isEmpty, let subY = row.subLineY {
                let subColor = resolvedValueColor(for: tile.subtitleTone, isDimmed: false)
                KeelTypography.drawSingleLine(
                    sub,
                    in: CGRect(x: innerX, y: subY, width: innerW, height: Self.subLineHeight),
                    font: subFont,
                    color: subColor,
                    alignment: .left
                )
            }

            // 4. Optional What-If scenario projection line below the sub-line
            if let scen = tile.scenarioProjectionText, !scen.isEmpty, let scenY = row.scenarioY {
                KeelTypography.drawSingleLine(
                    scen,
                    in: CGRect(x: innerX, y: scenY, width: innerW, height: Self.scenarioHeight),
                    font: scenFont,
                    color: theme.accent,
                    alignment: .left
                )
            }
        }

        // Full-width `as of` freshness stamp directly below the tiles (2 lines at most)
        if computedStampRect.width > 20, !viewModel.freshnessStamp.isEmpty {
            let stampColor = viewModel.isFrozen ? theme.warning : theme.muted
            KeelTypography.drawWrapped(
                viewModel.freshnessStamp,
                in: computedStampRect,
                style: .subheadline,
                color: stampColor,
                alignment: .left
            )
        }

        // Collapsible 7 detail figures (`Cash (margin loan)`, `Stock value`, `Option value`, `Initial margin`, `Maintenance margin`, `Leverage`, `Accrued dividends`)
        if viewModel.isDetailsExpanded {
            let detCapFont = Self.detailCaptionFont
            let detValFont = Self.detailValueFont
            for (item, rect) in computedDetailItemsLayout {
                let capW = KeelTypography.measureSingleLine(item.caption, font: detCapFont).width
                KeelTypography.drawSingleLine(
                    item.caption,
                    in: CGRect(x: rect.minX, y: rect.minY, width: capW + 2, height: rect.height),
                    font: detCapFont,
                    color: theme.muted,
                    alignment: .left
                )
                KeelTypography.drawSingleLine(
                    item.formattedValue,
                    in: CGRect(x: rect.minX + capW + 5, y: rect.minY, width: max(0, rect.width - capW - 3), height: rect.height),
                    font: detValFont,
                    color: theme.text,
                    alignment: .left
                )
            }
        }
    }
}
