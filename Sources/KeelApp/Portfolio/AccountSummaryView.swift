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
/// - Optional first-visit Quick Look hint bar (`shell-portfolio-light.png`, `Q-Peek.src.html` line 296).
@MainActor
public final class AccountSummaryView: KeelFlippedView, KeelThemeable {
    public var viewModel: AccountHeaderViewModel {
        didSet {
            rebuildControlsAndMetrics()
        }
    }

    public var isQuickLookHintVisible: Bool {
        didSet {
            hintNoteView.isHidden = !isQuickLookHintVisible
            needsLayout = true
            needsDisplay = true
        }
    }

    public var quickLookHintText: String {
        didSet {
            syncHintModel()
        }
    }

    public var summaryAccessibilityLabel: String {
        didSet {
            setAccessibilityLabel(summaryAccessibilityLabel)
        }
    }

    public var hideHintAccessibilityLabel: String {
        didSet {
            syncHintModel()
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            cushionMeterView.theme = theme
            hintNoteView.theme = theme
            makeCardButton.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    /// Invoked when the user clicks `Excess liquidity` or `Buying power` to toggle the `Margin Outlook` popover.
    public var onToggleMarginOutlook: ((_ tileId: AccountFigureId, _ tileRectInSelf: CGRect) -> Void)?
    public var onToggleDetailsExpanded: ((Bool) -> Void)?
    public var onDismissQuickLookHint: (() -> Void)?

    /// The small button beside Day P&L (`A61`). It shows while the pointer is on the figure, or while it has the keys.
    public var onMakeCard: (() -> Void)? {
        didSet { needsLayout = true }
    }
    let makeCardButton = KeelIconButton(symbolName: "square.and.arrow.up", accessibilityTitle: "", sizeStyle: .compact20)
    private var isPointerOnDayResult = false {
        didSet { if isPointerOnDayResult != oldValue { showMakeCardButton() } }
    }

    private let cushionMeterView: KeelMeterView
    private let hintNoteView: KeelNoteBarView

    private var computedTileRects: [AccountFigureId: CGRect] = [:]
    private var computedStampRect: CGRect = .zero
    private var computedDetailItemsLayout: [(item: AccountDetailFigureViewModel, rect: CGRect)] = []
    private var hoveredTileId: AccountFigureId?
    private var trackingAreaRef: NSTrackingArea?

    public init(
        viewModel: AccountHeaderViewModel,
        isQuickLookHintVisible: Bool = true,
        quickLookHintText: String,
        hideHintAccessibilityLabel: String,
        summaryAccessibilityLabel: String = Localizer.english.string("account.a11ySummary"),
        theme: KeelTheme = .default
    ) {
        self.viewModel = viewModel
        self.isQuickLookHintVisible = isQuickLookHintVisible
        self.quickLookHintText = quickLookHintText
        self.hideHintAccessibilityLabel = hideHintAccessibilityLabel
        self.summaryAccessibilityLabel = summaryAccessibilityLabel
        self.theme = theme
        self.cushionMeterView = KeelMeterView(
            value: 0,
            maximum: 100,
            tone: .normal,
            theme: theme
        )
        self.hintNoteView = KeelNoteBarView(
            model: KeelNoteBarModel(
                text: quickLookHintText,
                tone: .neutral,
                leadingSymbolName: "eye",
                dismissAccessibilityLabel: hideHintAccessibilityLabel,
                showsDismissButton: true
            ),
            theme: theme
        )
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(summaryAccessibilityLabel)

        addSubview(cushionMeterView)
        addSubview(hintNoteView)
        makeCardButton.isHidden = true
        makeCardButton.onAction = { [weak self] in self?.onMakeCard?() }
        addSubview(makeCardButton)
        hintNoteView.isHidden = !isQuickLookHintVisible
        hintNoteView.onDismiss = { [weak self] in
            self?.onDismissQuickLookHint?()
        }
        rebuildControlsAndMetrics()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private func syncHintModel() {
        hintNoteView.model = KeelNoteBarModel(
            text: quickLookHintText,
            tone: .neutral,
            leadingSymbolName: "eye",
            dismissAccessibilityLabel: hideHintAccessibilityLabel,
            showsDismissButton: true
        )
    }

    private func rebuildControlsAndMetrics() {
        if let excessTile = viewModel.tiles.first(where: { $0.id == .excessLiquidity }),
           let barPct = excessTile.cushionBarPercent,
           let band = excessTile.cushionBand {
            cushionMeterView.isHidden = false
            cushionMeterView.value = barPct
            cushionMeterView.maximum = 100.0
            switch band {
            case .comfortable: cushionMeterView.tone = .normal
            case .watch: cushionMeterView.tone = .warning
            case .low: cushionMeterView.tone = .critical
            }
            cushionMeterView.captionText = excessTile.cushionBandWord
            cushionMeterView.setAccessibilityLabel(
                [excessTile.caption, excessTile.cushionBandWord].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ")
            )
        } else {
            cushionMeterView.isHidden = true
        }
        needsLayout = true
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

    /// Computes exact height needed for `width` (`76 pt` tiles in single row, or wrapped 3-up beside Docked Peek, + detail lines + optional hint bar).
    private static func figureFont(isHero: Bool) -> NSFont {
        isHero
            ? KeelTypography.systemFont(ofSize: 22, weight: .semibold, tabularDigits: true)
            : KeelTypography.systemFont(ofSize: 17, weight: .medium, tabularDigits: true)
    }

    private static var subtitleFont: NSFont { KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true) }

    private static func neededWidth(of tile: AccountHeroTileViewModel, isLeading: Bool) -> CGFloat {
        let figure = KeelTypography.measureSingleLine(tile.formattedValue, font: figureFont(isHero: tile.isHero)).width
        let side = tile.subtitle.map { $0.isEmpty ? 0 : 7 + KeelTypography.measureSingleLine($0, font: subtitleFont).width } ?? 0
        return ceil((isLeading ? 4 : 12) + figure + side + 8)
    }

    /// The tiles share the row by their weight. One whose figure would not fit gets what the others have to spare.
    private static func widths(_ shares: [CGFloat], needed: [CGFloat]) -> [CGFloat] {
        let missing = zip(shares, needed).reduce(0) { $0 + max(0, $1.1 - $1.0) }
        let spare = zip(shares, needed).reduce(0) { $0 + max(0, $1.0 - $1.1) }
        guard missing > 0, spare > 0 else { return shares }
        let part = min(1, missing / spare)
        return zip(shares, needed).map { $0 < $1 ? $0 + ($1 - $0) * min(1, spare / missing) : $0 - ($0 - $1) * part }
    }

    public func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        let innerW = max(240, width - 28)
        let isCompactWrap = innerW < 760
        let tilesH: CGFloat = isCompactWrap ? 136 + roomForScenarioOverMeter : 76

        let detailH: CGFloat
        if viewModel.isDetailsExpanded {
            let rows = measureDetailRows(availableWidth: isCompactWrap ? innerW : innerW - 22)
            detailH = 4 + CGFloat(max(1, rows.rowCount)) * 19 + 8
        } else {
            detailH = 22
        }

        let hintH: CGFloat = isQuickLookHintVisible ? 36 : 0
        return tilesH + detailH + hintH
    }

    private func hasMeter(_ tile: AccountHeroTileViewModel) -> Bool { tile.id == .excessLiquidity && !cushionMeterView.isHidden }

    /// Three lines and the bar need more than a row of the two holds.
    private var roomForScenarioOverMeter: CGFloat {
        viewModel.tiles.contains { hasMeter($0) && $0.scenarioProjectionText != nil } ? 15 : 0
    }

    private static func figureHeight(of tile: AccountHeroTileViewModel) -> CGFloat { tile.isHero ? 26 : 22 }

    /// Where the lines of a tile begin; the bar of `Excess liquidity` hangs on them.
    private func contentTop(of tile: AccountHeroTileViewModel, in rect: CGRect) -> CGFloat {
        var height: CGFloat = 14 + 2 + Self.figureHeight(of: tile)
        if tile.scenarioProjectionText != nil { height += 15 }
        if hasMeter(tile) { height += 15 }
        return rect.minY + max(hasMeter(tile) ? 0 : 4, floor((rect.height - height) * 0.5))
    }

    private func measureDetailRows(availableWidth: CGFloat) -> (
        placements: [(item: AccountDetailFigureViewModel, rect: CGRect)],
        rowCount: Int
    ) {
        let capFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
        let valFont = KeelTypography.systemFont(ofSize: 12, weight: .medium, tabularDigits: true)
        var placements: [(item: AccountDetailFigureViewModel, rect: CGRect)] = []
        var cursorX: CGFloat = 0
        var rowIndex = 0
        let lineH: CGFloat = 18
        let rowStep: CGFloat = 19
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
        let isCompactWrap = innerW < 760

        computedTileRects.removeAll()
        let tiles = viewModel.tiles

        var yCursor: CGFloat = 0
        if isCompactWrap {
            // Docked Peek 3-column wrap (`Q-Peek.src.html` `.pk-dock .pk-tiles`)
            let cols = 3
            let colW = floor(innerW / CGFloat(cols))
            let rowH: CGFloat = 54
            let topPad: CGFloat = 6
            let meterRow = roomForScenarioOverMeter > 0 ? tiles.firstIndex(where: hasMeter).map { $0 / cols } : nil
            for (idx, tile) in tiles.enumerated() {
                let r = idx / cols
                let c = idx % cols
                let w = (c == cols - 1) ? (innerW - colW * CGFloat(cols - 1)) : colW
                let rect = CGRect(
                    x: padX + CGFloat(c) * colW,
                    y: topPad + CGFloat(r) * (rowH + 4) + (meterRow.map { r > $0 } == true ? roomForScenarioOverMeter : 0),
                    width: w,
                    height: rowH + (r == meterRow ? roomForScenarioOverMeter : 0)
                )
                computedTileRects[tile.id] = rect
            }
            let rowsUsed = max(1, (tiles.count + cols - 1) / cols)
            let stampY = topPad + CGFloat(rowsUsed) * (rowH + 4) + roomForScenarioOverMeter
            computedStampRect = CGRect(x: padX + 4, y: stampY, width: innerW - 8, height: 18)
            yCursor = 136 + roomForScenarioOverMeter
        } else {
            let stampW: CGFloat = 128
            let tilesAvailW = max(180, innerW - stampW)
            let weights: [CGFloat] = tiles.enumerated().map { idx, _ in idx == 0 ? 1.25 : 1.0 }
            let weightSum = max(1.0, weights.reduce(0, +))
            let widths = Self.widths(weights.map { tilesAvailW * $0 / weightSum }, needed: tiles.enumerated().map { idx, tile in
                Self.neededWidth(of: tile, isLeading: idx == 0)
            })
            var x = padX
            for (idx, tile) in tiles.enumerated() {
                let w = (idx == tiles.count - 1)
                    ? max(40, padX + tilesAvailW - x)
                    : floor(widths[idx])
                let rect = CGRect(x: x, y: 0, width: w, height: 76)
                computedTileRects[tile.id] = rect
                x += w
            }
            computedStampRect = CGRect(x: padX + tilesAvailW, y: 0, width: stampW, height: 76)
            yCursor = 76
        }

        if let tile = tiles.first(where: hasMeter), let exRect = computedTileRects[.excessLiquidity] {
            let meterY = contentTop(of: tile, in: exRect) + 16 + Self.figureHeight(of: tile)
                + (tile.scenarioProjectionText == nil ? 1 : 16)
            let meterW = min(max(60, exRect.width - 24), 144)
            cushionMeterView.frame = CGRect(x: exRect.minX + 12, y: meterY, width: meterW, height: 14)
        }

        if let day = computedTileRects[.dayPnL], onMakeCard != nil {
            makeCardButton.frame = CGRect(x: day.maxX - 26, y: day.minY + (isCompactWrap ? 2 : 8), width: 20, height: 20)
        }
        showMakeCardButton()

        // Detail figures row(s)
        let detailStartY = yCursor + 4
        if viewModel.isDetailsExpanded {
            let measured = measureDetailRows(availableWidth: isCompactWrap ? innerW : innerW - 22)
            computedDetailItemsLayout = measured.placements.map { entry in
                (
                    entry.item,
                    entry.rect.offsetBy(dx: isCompactWrap ? padX : padX + 4, dy: detailStartY)
                )
            }
            yCursor = detailStartY + CGFloat(max(1, measured.rowCount)) * 19 + 8
        } else {
            computedDetailItemsLayout = []
            yCursor = detailStartY + 18
        }

        // First-visit Quick Look hint bar (`pk-hint`)
        hintNoteView.isHidden = !isQuickLookHintVisible
        if isQuickLookHintVisible {
            hintNoteView.frame = CGRect(x: padX, y: yCursor, width: innerW, height: 28)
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

        let isCompactWrap = (bounds.width - 28) < 760
        let capFont = KeelTypography.font(.subheadline, tabularDigits: false)
        let scenFont = KeelTypography.systemFont(ofSize: 12, weight: .medium, tabularDigits: true)
        let subFont = Self.subtitleFont

        for (idx, tile) in viewModel.tiles.enumerated() {
            guard let rect = computedTileRects[tile.id] else { continue }
            let isLeadingColumn = isCompactWrap ? (idx % 3 == 0) : (idx == 0)

            let isActivePopoverAnchor = viewModel.marginOutlook.isOpen && tile.id == .excessLiquidity
            if hoveredTileId == tile.id || isActivePopoverAnchor {
                let hiRect = rect.insetBy(dx: 2, dy: 4)
                KeelDrawing.fillRoundedRect(
                    hiRect,
                    radius: 6,
                    color: isActivePopoverAnchor ? theme.sunk : theme.hoverOverlay
                )
            }

            if !isLeadingColumn {
                let sep = NSBezierPath()
                sep.lineWidth = 0.75
                sep.move(to: CGPoint(x: rect.minX + 0.5, y: rect.minY + 12))
                sep.line(to: CGPoint(x: rect.minX + 0.5, y: rect.maxY - 12))
                theme.line.setStroke()
                sep.stroke()
            }

            let leadPad: CGFloat = isLeadingColumn ? 4 : 12
            let innerX = rect.minX + leadPad
            let innerW = max(0, rect.width - leadPad - 8)

            let figFont = Self.figureFont(isHero: tile.isHero)
            let figLineH = Self.figureHeight(of: tile)
            var y = contentTop(of: tile, in: rect)
            KeelTypography.drawSingleLine(
                tile.caption,
                in: CGRect(x: innerX, y: y, width: innerW, height: 14),
                font: capFont,
                color: theme.muted,
                alignment: .left
            )
            y += 16

            let figColor = resolvedValueColor(for: tile.valueTone, isDimmed: tile.isDimmedWhenFrozen)
            let figW = KeelTypography.measureSingleLine(tile.formattedValue, font: figFont).width
            KeelTypography.drawSingleLine(
                tile.formattedValue,
                in: CGRect(x: innerX, y: y, width: min(innerW, figW + 4), height: figLineH),
                font: figFont,
                color: figColor,
                alignment: .left
            )

            if let sub = tile.subtitle, !sub.isEmpty {
                let subColor = resolvedValueColor(for: tile.subtitleTone, isDimmed: tile.isDimmedWhenFrozen)
                let subX = innerX + figW + 6
                // A part of a percentage is a wrong percentage: it is shown whole or not at all.
                if KeelTypography.fits(sub, font: subFont, width: innerX + innerW - subX) {
                    KeelTypography.drawSingleLine(
                        sub,
                        in: CGRect(x: subX, y: y + (tile.isHero ? 5 : 3), width: max(0, innerX + innerW - subX), height: 16),
                        font: subFont,
                        color: subColor,
                        alignment: .left
                    )
                }
            }
            y += figLineH

            if let scen = tile.scenarioProjectionText, !scen.isEmpty {
                KeelTypography.drawSingleLine(
                    scen,
                    in: CGRect(x: innerX, y: y, width: innerW, height: 15),
                    font: scenFont,
                    color: theme.accent,
                    alignment: .left
                )
            }
        }

        // Trailing `as of` freshness stamp
        if computedStampRect.width > 20 {
            if !isCompactWrap {
                let sep = NSBezierPath()
                sep.lineWidth = 0.75
                sep.move(to: CGPoint(x: computedStampRect.minX + 0.5, y: computedStampRect.minY + 12))
                sep.line(to: CGPoint(x: computedStampRect.minX + 0.5, y: computedStampRect.maxY - 12))
                theme.line.setStroke()
                sep.stroke()
            }
            let stampColor = viewModel.isFrozen ? theme.warning : theme.muted
            if isCompactWrap {
                KeelTypography.drawSingleLine(
                    viewModel.freshnessStamp,
                    in: computedStampRect,
                    font: capFont,
                    color: stampColor,
                    alignment: .left
                )
            } else {
                let stampTextRect = CGRect(
                    x: computedStampRect.minX + 10,
                    y: computedStampRect.minY + 10,
                    width: max(0, computedStampRect.width - 10),
                    height: max(0, computedStampRect.height - 12)
                )
                KeelTypography.drawWrapped(
                    viewModel.freshnessStamp,
                    in: stampTextRect,
                    style: .subheadline,
                    color: stampColor,
                    alignment: .left
                )
            }
        }

        // Collapsible 7 detail figures (`Cash (margin loan)`, `Stock value`, `Option value`, `Initial margin`, `Maintenance margin`, `Leverage`, `Accrued dividends`)
        if viewModel.isDetailsExpanded {
            let detCapFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
            let detValFont = KeelTypography.systemFont(ofSize: 12, weight: .medium, tabularDigits: true)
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
