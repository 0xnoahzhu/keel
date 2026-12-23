import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// 4-tab `Portfolio` Gallery tile view (`PLAN.md` A02, `portfolio-gallery-dark.png`, `Q-Peek.src.html` `.pk-gal` / `PK.tile`).
///
/// Renders `Positions` (grouped by underlying with day sparkline, day-range level strip, `Avg` / `No stop` legend,
/// working-order & option-leg lines), `Orders` (day sparkline + dashed trigger/limit level), `Filled` (trade-date tiles
/// with buy/sell session triangles & execution lines), and `Cancelled` (quiet outline tiles).
@MainActor
public final class PortfolioGalleryView: KeelFlippedView, KeelThemeable, KeelKeyStopping {
    public var keyStop: KeelKeyStop { .itselfAndContents }

    public static let tileWidth: CGFloat = 226
    public static let tileGap: CGFloat = 14

    public var portfolioViewModel: PortfolioViewModel {
        didSet {
            syncHeaderAndTiles()
        }
    }

    public var localizer: Localizer {
        didSet {
            setAccessibilityLabel(localizer.string("portfolio.a11yGallery"))
            gridDocumentView.localizer = localizer
            syncHeaderAndTiles()
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            tabBar.theme = theme
            assetFilterSegment.theme = theme
            fillRangeSegment.theme = theme
            symbolFilterChip.theme = theme
            gridDocumentView.theme = theme
            needsDisplay = true
        }
    }

    public var onSelectTab: ((PortfolioTabId) -> Void)?
    public var onSelectAssetFilter: ((PortfolioAssetFilter) -> Void)?
    public var onSelectFillRange: ((FillHistoryRange) -> Void)?
    public var onClearOrderSymbolFilter: (() -> Void)?
    public var onSelectTile: ((PortfolioGalleryTileViewModel) -> Void)?
    public var onActivateTile: ((PortfolioGalleryTileViewModel) -> Void)?
    public var onSelectFillLine: ((String) -> Void)?
    public var onQuickLookRequested: (() -> Void)?
    /// While the preview is open, Return belongs to it.
    var isPreviewOpen: (() -> Bool)?
    /// The menu of a tile, or of a fill in the tile of its day.
    var onItemMenu: ((_ menu: PortfolioItemMenu, _ pointInGallery: CGPoint) -> Void)?
    public var onWalkDirection: ((_ direction: GridNavigationDirection, _ columnsCount: Int) -> Void)?

    private let tabBar: KeelTabBar
    private let assetFilterSegment: KeelSegmentedControl
    private let fillRangeSegment: KeelSegmentedControl
    private let symbolFilterChip: KeelChip
    private let scrollView = NSScrollView()
    private let gridDocumentView: GalleryTilesDocumentView

    public init(
        portfolioViewModel: PortfolioViewModel,
        localizer: Localizer = .english,
        theme: KeelTheme = .default
    ) {
        self.portfolioViewModel = portfolioViewModel
        self.localizer = localizer
        self.theme = theme

        self.tabBar = KeelTabBar(
            tabs: [],
            style: .content,
            theme: theme
        )
        self.assetFilterSegment = KeelSegmentedControl(
            segments: [],
            visualStyle: .content,
            size: .small,
            theme: theme
        )
        self.fillRangeSegment = KeelSegmentedControl(
            segments: [],
            visualStyle: .content,
            size: .small,
            theme: theme
        )
        self.symbolFilterChip = KeelChip(
            title: "",
            isSelected: true,
            showsRemoveButton: true,
            theme: theme
        )
        self.gridDocumentView = GalleryTilesDocumentView(
            portfolioViewModel: portfolioViewModel,
            localizer: localizer,
            theme: theme
        )

        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(localizer.string("portfolio.a11yGallery"))

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.documentView = gridDocumentView

        addSubview(tabBar)
        addSubview(assetFilterSegment)
        addSubview(fillRangeSegment)
        addSubview(symbolFilterChip)
        addSubview(scrollView)

        tabBar.onSelectTab = { [weak self] raw in
            if let tab = PortfolioTabId(rawValue: raw) {
                self?.onSelectTab?(tab)
            }
        }
        assetFilterSegment.onSelect = { [weak self] raw in
            if let f = PortfolioAssetFilter(rawValue: raw) {
                self?.onSelectAssetFilter?(f)
            }
        }
        fillRangeSegment.onSelect = { [weak self] raw in
            if let r = FillHistoryRange(rawValue: raw) {
                self?.onSelectFillRange?(r)
            }
        }
        symbolFilterChip.onSelect = { [weak self] in self?.onClearOrderSymbolFilter?() }
        symbolFilterChip.onRemove = { [weak self] in self?.onClearOrderSymbolFilter?() }

        gridDocumentView.onSelectTile = { [weak self] tile in
            self?.onSelectTile?(tile)
        }
        gridDocumentView.onActivateTile = { [weak self] tile in
            self?.onActivateTile?(tile)
        }
        gridDocumentView.onSelectFillLine = { [weak self] fillId in
            self?.onSelectFillLine?(fillId)
        }
        gridDocumentView.onItemMenu = { [weak self] menu, ptInDoc in
            guard let self else { return }
            self.onItemMenu?(menu, self.convert(ptInDoc, from: self.gridDocumentView))
        }

        syncHeaderAndTiles()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var acceptsFirstResponder: Bool { true }

    private struct Revealed: Equatable {
        let tile: WorkspaceSelection
        let frame: CGRect
        let pageHeight: CGFloat
    }
    private var revealed: Revealed?

    public var currentColumnsCount: Int {
        gridDocumentView.columnsCount
    }

    public func tileFrames() -> [CGRect] {
        gridDocumentView.tileFrames
    }

    /// The part in sight of the tile that shows `item`.
    func visibleTileRect(for item: WorkspaceSelection, in targetView: NSView) -> CGRect? {
        guard let index = portfolioViewModel.gallery.tiles.firstIndex(where: { $0.selectionTarget == item }),
              gridDocumentView.tileFrames.indices.contains(index) else { return nil }
        let rect = gridDocumentView.tileFrames[index].intersection(scrollView.documentVisibleRect)
        return rect.isEmpty ? nil : targetView.convert(rect, from: gridDocumentView)
    }

    private func syncHeaderAndTiles() {
        tabBar.setAccessibilityLabel(localizer.string("page.portfolio"))
        tabBar.tabs = portfolioViewModel.tabs.map {
            KeelTabItem(id: $0.id.rawValue, title: $0.title, countText: $0.countText)
        }
        tabBar.selectedTabId = portfolioViewModel.activeTab.rawValue

        let tab = portfolioViewModel.activeTab
        assetFilterSegment.isHidden = (tab != .positions)
        if tab == .positions {
            assetFilterSegment.setAccessibilityLabel(localizer.string("a11y.group.assetFilter"))
            assetFilterSegment.segments = portfolioViewModel.positionsTab.filters.map {
                KeelSegmentItem(id: $0.id, title: $0.title)
            }
            assetFilterSegment.selectedId = portfolioViewModel.positionsTab.filters.first(where: \.isSelected)?.id
        }

        fillRangeSegment.isHidden = (tab != .filled)
        if tab == .filled {
            fillRangeSegment.setAccessibilityLabel(localizer.string("a11y.group.fillRange"))
            fillRangeSegment.segments = portfolioViewModel.filledTab.rangeSegments.map {
                KeelSegmentItem(id: $0.id, title: $0.title)
            }
            fillRangeSegment.selectedId = portfolioViewModel.filledTab.activeRange.rawValue
        }

        if tab == .orders, let sym = portfolioViewModel.ordersTab.symbolFilter {
            symbolFilterChip.isHidden = false
            symbolFilterChip.title = localizer.format("portfolio.onlyFilterChip", sym)
        } else {
            symbolFilterChip.isHidden = true
        }

        gridDocumentView.portfolioViewModel = portfolioViewModel
        needsLayout = true
        needsDisplay = true
    }

    private var headerControls: [NSView] { [tabBar, assetFilterSegment, fillRangeSegment, symbolFilterChip] }

    private static let hintFont = KeelTypography.font(.callout, tabularDigits: false)

    /// Where the hint of the header stands: only whole, in what the filters beside the tabs leave free (C20).
    var hintRect: CGRect? {
        let width = ceil(KeelTypography.measureSingleLine(portfolioViewModel.gallery.footerGuidanceNote, font: Self.hintFont).width)
        let headerEnd = headerControls.filter { !$0.isHidden }.map(\.frame.maxX).max() ?? 0
        let start = bounds.width - 18 - width
        return start >= headerEnd + 12 ? CGRect(x: start, y: 0, width: width, height: 36) : nil
    }

    override public func layout() {
        super.layout()
        // The note of the header depends on the places given here.
        needsDisplay = true
        let padX: CGFloat = 14
        let headerH: CGFloat = 36

        let tabSize = tabBar.intrinsicContentSize
        var cursorX = padX + 4
        tabBar.frame = CGRect(x: cursorX, y: (headerH - tabSize.height) * 0.5, width: tabSize.width, height: tabSize.height)
        cursorX += tabSize.width + 8

        if !assetFilterSegment.isHidden {
            let s = assetFilterSegment.intrinsicContentSize
            assetFilterSegment.frame = CGRect(x: cursorX, y: (headerH - s.height) * 0.5, width: s.width, height: s.height)
            cursorX += s.width + 8
        }
        if !fillRangeSegment.isHidden {
            let s = fillRangeSegment.intrinsicContentSize
            fillRangeSegment.frame = CGRect(x: cursorX, y: (headerH - s.height) * 0.5, width: s.width, height: s.height)
            cursorX += s.width + 8
        }
        if !symbolFilterChip.isHidden {
            let s = symbolFilterChip.intrinsicContentSize
            symbolFilterChip.frame = CGRect(x: cursorX, y: (headerH - s.height) * 0.5, width: s.width, height: s.height)
        }

        let scrollY = headerH + 2
        let scrollW = max(0, bounds.width - padX * 2)
        let scrollH = max(0, bounds.height - scrollY)
        scrollView.frame = CGRect(x: padX, y: scrollY, width: scrollW, height: scrollH)
        scrollView.fitDocument { self.gridDocumentView.recomputeLayout(availableWidth: $0) }
        revealSelectedTile()
    }

    /// The arrow keys walk past the edge of the page, and the docked preview or a new line in a tile moves the tiles: the selected one
    /// stays in sight. Whoever scrolls away from it is left alone.
    private func revealSelectedTile() {
        let frames = gridDocumentView.tileFrames
        guard scrollView.frame.height > 0 else { return }
        let index = portfolioViewModel.gallery.tiles.firstIndex(where: \.isSelected).flatMap { frames.indices.contains($0) ? $0 : nil }
        let now = index.map {
            Revealed(tile: portfolioViewModel.gallery.tiles[$0].selectionTarget, frame: frames[$0], pageHeight: scrollView.frame.height)
        }
        guard now != revealed else { return }
        revealed = now
        if let now { gridDocumentView.scrollToVisible(now.frame.insetBy(dx: 0, dy: -8)) }
    }

    override public func keyDown(with event: NSEvent) {
        let cols = max(1, currentColumnsCount)
        switch event.keyCode {
        case 123: // Left
            onWalkDirection?(.left, cols)
        case 124: // Right
            onWalkDirection?(.right, cols)
        case 126: // Up
            onWalkDirection?(.up, cols)
        case 125: // Down
            onWalkDirection?(.down, cols)
        case 36 where isPreviewOpen?() != true, 76 where isPreviewOpen?() != true: // Return
            if let sel = portfolioViewModel.gallery.tiles.first(where: \.isSelected) {
                onActivateTile?(sel)
            }
        default:
            super.keyDown(with: event)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()

        // Top hairline (`hair-t`)
        let rule = NSBezierPath()
        rule.lineWidth = 0.75
        rule.move(to: CGPoint(x: 14, y: 0.5))
        rule.line(to: CGPoint(x: max(14, bounds.width - 14), y: 0.5))
        theme.line.setStroke()
        rule.stroke()

        // Right-aligned guidance note
        if let hintRect {
            KeelTypography.drawSingleLine(
                portfolioViewModel.gallery.footerGuidanceNote, in: hintRect, font: Self.hintFont, color: theme.muted, alignment: .right
            )
        }
    }
}

@MainActor
private final class GalleryTilesDocumentView: KeelFlippedView, KeelThemeable {
    var portfolioViewModel: PortfolioViewModel {
        didSet {
            _ = recomputeLayout(availableWidth: bounds.width)
            needsDisplay = true
        }
    }
    var localizer: Localizer
    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onSelectTile: ((PortfolioGalleryTileViewModel) -> Void)?
    var onActivateTile: ((PortfolioGalleryTileViewModel) -> Void)?
    var onSelectFillLine: ((String) -> Void)?
    var onItemMenu: ((_ menu: PortfolioItemMenu, _ pointInDoc: CGPoint) -> Void)?

    private(set) var columnsCount: Int = 4
    private(set) var tileFrames: [CGRect] = []
    private var fillLineHitRects: [(fillId: String, rect: CGRect)] = []

    init(portfolioViewModel: PortfolioViewModel, localizer: Localizer, theme: KeelTheme) {
        self.portfolioViewModel = portfolioViewModel
        self.localizer = localizer
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func recomputeLayout(availableWidth: CGFloat) -> CGFloat {
        let tiles = portfolioViewModel.gallery.tiles
        tileFrames.removeAll()
        fillLineHitRects.removeAll()

        guard !tiles.isEmpty else { return 80 }
        let tw = PortfolioGalleryView.tileWidth
        let gap = PortfolioGalleryView.tileGap
        let usable = max(tw, availableWidth - 4)
        let cols = max(1, Int(floor((usable + gap) / (tw + gap))))
        columnsCount = cols

        let naturalHeights = tiles.map(naturalHeight(for:))
        let rowCount = (tiles.count + cols - 1) / cols
        var y: CGFloat = 2

        for r in 0..<rowCount {
            let start = r * cols
            let end = min(tiles.count, start + cols)
            let rowMaxH = naturalHeights[start..<end].max() ?? 160
            for idx in start..<end {
                let c = idx - start
                let rect = CGRect(
                    x: 2 + CGFloat(c) * (tw + gap),
                    y: y,
                    width: tw,
                    height: rowMaxH
                )
                tileFrames.append(rect)

                let tile = tiles[idx]
                if tile.kind == .fillTradeDay {
                    var ly = rect.minY + 9 + 18 + 16 + 26
                    for line in tile.lines where line.id.hasPrefix("pk-tf-") {
                        let fillId = String(line.id.dropFirst(6))
                        fillLineHitRects.append((fillId, CGRect(x: rect.minX + 8, y: ly, width: rect.width - 16, height: 16)))
                        ly += 16
                    }
                }
            }
            y += rowMaxH + gap
        }
        return y + 8
    }

    private func naturalHeight(for tile: PortfolioGalleryTileViewModel) -> CGFloat {
        var h: CGFloat = 9 + 18 + 8 // top pad + top row + bottom pad
        if tile.kind != .cancelledOrder {
            h += 16 // subtitle row
        }
        if let sent = tile.sentenceText, !sent.isEmpty {
            let attrs = KeelTypography.attributes(
                style: .callout,
                color: theme.text,
                tabularDigits: true,
                lineBreakMode: .byWordWrapping
            )
            let box = (sent as NSString).boundingRect(
                with: CGSize(width: PortfolioGalleryView.tileWidth - 24, height: 100),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs
            )
            h += ceil(box.height) + 6
        }
        if tile.sparkline != nil {
            let sparkH: CGFloat
            if tile.kind == .workingOrder {
                sparkH = 60
            } else if tile.averageCostLabel == nil {
                sparkH = 88
            } else {
                sparkH = 62
            }
            h += sparkH + 9
        }
        if tile.kind == .underlyingPosition && tile.averageCostLabel != nil {
            h += 12 + 14 // range strip + Avg/No stop legend
        } else if tile.kind == .fillTradeDay {
            h += 26 // trade-date fill triangle strip
        }
        h += CGFloat(tile.lines.count) * 16
        if tile.footerLeftText != nil || tile.footerRightText != nil {
            h += 18
        }
        return max(112, h)
    }

    override func mouseDown(with event: NSEvent) {
        enclosingScrollView?.superview?.takeKeyboard()
        let pt = convert(event.locationInWindow, from: nil)
        if let fillHit = fillLineHitRects.first(where: { $0.rect.contains(pt) }) {
            onSelectFillLine?(fillHit.fillId)
            if event.clickCount == 2,
               let parentTile = tileFrames.enumerated().first(where: { $0.element.contains(pt) })?.offset {
                onActivateTile?(portfolioViewModel.gallery.tiles[parentTile])
            }
            return
        }
        guard let idx = tileFrames.firstIndex(where: { $0.contains(pt) }),
              idx < portfolioViewModel.gallery.tiles.count else {
            return
        }
        let tile = portfolioViewModel.gallery.tiles[idx]
        onSelectTile?(tile)
        if event.clickCount == 2 {
            onActivateTile?(tile)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let fillId = fillLineHitRects.first(where: { $0.rect.contains(pt) })?.fillId,
           let fill = portfolioViewModel.filledTab.daySections.lazy.flatMap(\.rows).first(where: { $0.executionId == fillId }) {
            onSelectFillLine?(fillId)
            onItemMenu?(PortfolioItemMenu(items: fill.contextMenuItems, symbol: fill.underlyingSymbol, happenedAt: fill.happenedAt), pt)
            return
        }
        guard let idx = tileFrames.firstIndex(where: { $0.contains(pt) }),
              idx < portfolioViewModel.gallery.tiles.count else {
            return
        }
        let tile = portfolioViewModel.gallery.tiles[idx]
        onSelectTile?(tile)
        onItemMenu?(PortfolioItemMenu(items: tile.contextMenuItems, symbol: tile.underlyingSymbol, happenedAt: tile.happenedAt), pt)
    }

    private func color(for tone: SemanticValueTone) -> NSColor {
        switch tone {
        case .neutral: return theme.text
        case .positive: return theme.rise
        case .negative: return theme.fall
        case .warning: return theme.warning
        case .critical: return theme.danger
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let gallery = portfolioViewModel.gallery
        if gallery.isEmpty {
            KeelTypography.drawSingleLine(
                gallery.emptyText,
                in: CGRect(x: 4, y: 24, width: max(120, bounds.width - 8), height: 22),
                font: KeelTypography.font(.body, tabularDigits: false),
                color: theme.muted,
                alignment: .left
            )
            return
        }

        let symFont = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: false)
        let numBodyFont = KeelTypography.systemFont(ofSize: 13, weight: .medium, tabularDigits: true)
        let chgFont = KeelTypography.systemFont(ofSize: 12, weight: .medium, tabularDigits: true)
        let rowFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
        let subFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)

        for (idx, tile) in gallery.tiles.enumerated() where idx < tileFrames.count {
            let card = tileFrames[idx]
            guard card.intersects(dirtyRect) else { continue }

            // Card background & border (`.pk-t.q` quiet outline for cancelled orders)
            if tile.kind == .cancelledOrder {
                KeelDrawing.strokeRoundedRect(
                    card,
                    radius: 10,
                    lineWidth: tile.isSelected ? 2.0 : 1.0,
                    color: tile.isSelected ? theme.tint : theme.line
                )
            } else {
                KeelDrawing.fillRoundedRect(card, radius: 10, color: theme.panel)
                KeelDrawing.strokeRoundedRect(
                    card,
                    radius: 10,
                    lineWidth: tile.isSelected ? 2.0 : 0.75,
                    color: tile.isSelected ? theme.tint : theme.line
                )
            }

            let innerX = card.minX + 12
            let innerW = card.width - 24
            var y = card.minY + 9
            let frozenAlpha: CGFloat = tile.isFrozen ? 0.55 : 1.0

            // Top header row (`18 pt`): Symbol | [Frozen] | Last | ▲/▼ Chg %
            var rightEdge = innerX + innerW
            if let chg = tile.changeText, !chg.isEmpty {
                let cw = KeelTypography.measureSingleLine(chg, font: chgFont).width + 4
                rightEdge -= cw
                KeelTypography.drawSingleLine(
                    chg,
                    in: CGRect(x: rightEdge, y: y, width: cw, height: 18),
                    font: chgFont,
                    color: color(for: tile.changeTone).withAlphaComponent(frozenAlpha),
                    alignment: .right
                )
                rightEdge -= 5
            }
            if !tile.headerRightText.isEmpty {
                let rw = KeelTypography.measureSingleLine(tile.headerRightText, font: numBodyFont).width + 4
                rightEdge -= rw
                let rColor = (tile.kind == .fillTradeDay || tile.kind == .cancelledOrder) ? theme.muted : theme.text.withAlphaComponent(frozenAlpha)
                KeelTypography.drawSingleLine(
                    tile.headerRightText,
                    in: CGRect(x: rightEdge, y: y, width: rw, height: 18),
                    font: (tile.kind == .fillTradeDay || tile.kind == .cancelledOrder) ? rowFont : numBodyFont,
                    color: rColor,
                    alignment: .right
                )
                rightEdge -= 6
            }
            KeelTypography.drawSingleLine(
                tile.titleText,
                in: CGRect(x: innerX, y: y, width: max(0, rightEdge - innerX), height: 18),
                font: symFont,
                color: theme.text,
                alignment: .left
            )
            y += 18

            // Second row (`16 pt`): [Side] + Subtitle (600 shares) + Right P&L / Status
            if tile.kind != .cancelledOrder {
                var leadX = innerX
                if let side = tile.sideBadgeText, !side.isEmpty {
                    let sideColor = (tile.kind == .fillTradeDay) ? theme.muted : color(for: tile.sideTone)
                    let sw = KeelTypography.measureSingleLine(side, font: rowFont).width + 5
                    KeelTypography.drawSingleLine(side, in: CGRect(x: leadX, y: y, width: sw, height: 16), font: rowFont, color: sideColor, alignment: .left)
                    leadX += sw
                }

                var trailW: CGFloat = 0
                if !tile.statusOrPnLText.isEmpty {
                    if tile.kind == .workingOrder {
                        let tagModel = KeelTagModel(
                            text: tile.statusOrPnLText,
                            tone: tile.statusOrPnLTone == .warning ? .warning : .neutral,
                            isCompact: true
                        )
                        let ts = KeelTagView.measuredSize(for: tagModel)
                        trailW = ts.width + 4
                        KeelTagView.draw(
                            model: tagModel,
                            in: CGRect(x: innerX + innerW - ts.width, y: y, width: ts.width, height: 16),
                            theme: theme
                        )
                    } else {
                        trailW = KeelTypography.measureSingleLine(tile.statusOrPnLText, font: rowFont).width + 4
                        let stColor = (tile.kind == .fillTradeDay) ? theme.muted : color(for: tile.statusOrPnLTone)
                        KeelTypography.drawSingleLine(
                            tile.statusOrPnLText,
                            in: CGRect(x: innerX + innerW - trailW, y: y, width: trailW, height: 16),
                            font: rowFont,
                            color: stColor,
                            alignment: .right
                        )
                    }
                }

                let subColor: NSColor
                if tile.kind == .fillTradeDay && tile.sideBadgeText != nil {
                    subColor = tile.subtitleText.hasPrefix(KeelFormat.minusSign) ? theme.fall : theme.rise
                } else if tile.kind == .workingOrder {
                    subColor = theme.text
                } else {
                    subColor = theme.muted
                }
                KeelTypography.drawSingleLine(
                    tile.subtitleText,
                    in: CGRect(x: leadX, y: y, width: max(0, innerX + innerW - trailW - leadX - 4), height: 16),
                    font: rowFont,
                    color: subColor,
                    alignment: .left
                )
                y += 16
            }

            // Cancelled order sentence
            if let sent = tile.sentenceText, !sent.isEmpty {
                y += 2
                let used = KeelTypography.drawWrapped(
                    sent,
                    in: CGRect(x: innerX, y: y, width: innerW, height: 80),
                    style: .callout,
                    color: theme.text,
                    alignment: .left
                )
                y += used + 4
            }

            // Day sparkline (`pk-t-line`)
            if let spark = tile.sparkline, spark.points.count >= 2 {
                y += 5
                let sparkH: CGFloat
                if tile.kind == .workingOrder {
                    sparkH = 60
                } else if tile.averageCostLabel == nil {
                    sparkH = 88
                } else {
                    sparkH = 62
                }
                let sparkRect = CGRect(x: innerX, y: y, width: innerW, height: sparkH)
                drawSparkline(
                    spark,
                    coordHeight: sparkH,
                    in: sparkRect,
                    tone: tile.changeTone,
                    dashedOrderY: tile.dashedOrderLevelY,
                    isStopOrder: tile.lines.first?.isStopMarker == true,
                    alpha: frozenAlpha
                )
                y += sparkH + 4
            }

            // Stock day-range strip & `Avg` / `No stop` legend (`pk-lv` & `pk-lg`)
            if tile.kind == .underlyingPosition, let avgLabel = tile.averageCostLabel {
                let lvRect = CGRect(x: innerX + 4, y: y, width: innerW - 8, height: 8)
                drawStockLevelStrip(tile: tile, in: lvRect)
                y += 12

                // `| Avg 176.20   No stop`
                let tickPath = NSBezierPath()
                tickPath.lineWidth = 2.0
                tickPath.move(to: CGPoint(x: innerX + 1, y: y + 2.5))
                tickPath.line(to: CGPoint(x: innerX + 1, y: y + 11.5))
                theme.text.setStroke()
                tickPath.stroke()

                let avgPrefix = localizer.string("portfolio.gallery.avgPrefix")
                let avgWordW = KeelTypography.measureSingleLine(avgPrefix, font: subFont).width
                KeelTypography.drawSingleLine(avgPrefix, in: CGRect(x: innerX + 6, y: y, width: avgWordW + 2, height: 14), font: subFont, color: theme.muted, alignment: .left)
                let avgValX = innerX + 6 + avgWordW + 4
                let avgValW = KeelTypography.measureSingleLine(avgLabel, font: subFont).width
                KeelTypography.drawSingleLine(avgLabel, in: CGRect(x: avgValX, y: y, width: avgValW + 4, height: 14), font: subFont, color: theme.text, alignment: .left)

                if tile.hasNoProtectiveStopWarning {
                    let nsX = avgValX + avgValW + 10
                    KeelTypography.drawSingleLine(
                        localizer.string("portfolio.gallery.noStop"),
                        in: CGRect(x: nsX, y: y, width: max(0, innerX + innerW - nsX), height: 14),
                        font: subFont,
                        color: theme.muted,
                        alignment: .left
                    )
                }
                y += 14
            } else if tile.kind == .fillTradeDay {
                // Trade-date session strip with upward/downward fill triangles
                y += 9
                let lvRect = CGRect(x: innerX + 4, y: y, width: innerW - 8, height: 8)
                drawFillDayStrip(tile: tile, in: lvRect)
                y += 17
            }

            // Tile lines (working orders, option legs, fills, or cancellation reason)
            for line in tile.lines {
                var lx = innerX
                if line.hasOrderMarker {
                    let mk = NSBezierPath()
                    mk.lineWidth = 2.0
                    let dash: [CGFloat] = [2.5, 2.0]
                    mk.setLineDash(dash, count: 2, phase: 0)
                    mk.move(to: CGPoint(x: lx + 1, y: y + 3.5))
                    mk.line(to: CGPoint(x: lx + 1, y: y + 12.5))
                    (line.isStopMarker ? theme.warning : theme.muted).setStroke()
                    mk.stroke()
                    lx += 7
                }
                if let tm = line.timePrefix, !tm.isEmpty {
                    let tw = max(50, KeelTypography.measureSingleLine(tm, font: subFont).width + 4)
                    KeelTypography.drawSingleLine(tm, in: CGRect(x: lx, y: y, width: tw, height: 16), font: subFont, color: theme.muted, alignment: .left)
                    lx += tw + 4
                }
                var rw: CGFloat = 0
                if let rv = line.rightValueText, !rv.isEmpty {
                    rw = KeelTypography.measureSingleLine(rv, font: rowFont).width + 4
                    let rColor = (tile.kind == .workingOrder) ? theme.muted : color(for: line.tone)
                    KeelTypography.drawSingleLine(
                        rv,
                        in: CGRect(x: innerX + innerW - rw, y: y, width: rw, height: 16),
                        font: rowFont,
                        color: rColor,
                        alignment: .right
                    )
                }
                let lineColor: NSColor
                if tile.kind == .cancelledOrder {
                    lineColor = theme.muted
                } else if tile.kind == .fillTradeDay {
                    lineColor = color(for: line.tone)
                } else {
                    lineColor = theme.text
                }
                KeelTypography.drawSingleLine(
                    line.text,
                    in: CGRect(x: lx, y: y, width: max(0, innerX + innerW - rw - lx - 4), height: 16),
                    font: rowFont,
                    color: lineColor,
                    alignment: .left
                )
                y += 16
            }

            // Bottom footer (`14 pt`)
            if tile.footerLeftText != nil || tile.footerRightText != nil {
                let footY = card.maxY - 8 - 14
                var rightW: CGFloat = 0
                if let fr = tile.footerRightText, !fr.isEmpty {
                    rightW = KeelTypography.measureSingleLine(fr, font: subFont).width + 4
                    KeelTypography.drawSingleLine(
                        fr,
                        in: CGRect(x: innerX + innerW - rightW, y: footY, width: rightW, height: 14),
                        font: subFont,
                        color: theme.muted,
                        alignment: .right
                    )
                }
                if let fl = tile.footerLeftText, !fl.isEmpty {
                    KeelTypography.drawSingleLine(
                        fl,
                        in: CGRect(x: innerX, y: footY, width: max(0, innerW - rightW - 6), height: 14),
                        font: subFont,
                        color: theme.muted,
                        alignment: .left
                    )
                }
            }
        }
    }

    private func drawSparkline(
        _ spark: SparklineGeometry,
        coordHeight: CGFloat,
        in rect: CGRect,
        tone: SemanticValueTone,
        dashedOrderY: Double?,
        isStopOrder: Bool,
        alpha: CGFloat
    ) {
        let coordWidth: CGFloat = max(202.0, CGFloat(spark.lastX))
        let sx = rect.width / max(1, coordWidth)
        let sy = rect.height / max(1, coordHeight)

        let py = rect.minY + CGFloat(spark.baseY) * sy
        let base = NSBezierPath()
        base.lineWidth = 0.85
        let dash: [CGFloat] = [2.5, 2.5]
        base.setLineDash(dash, count: 2, phase: 0)
        base.move(to: CGPoint(x: rect.minX, y: py))
        base.line(to: CGPoint(x: rect.maxX, y: py))
        theme.faint.withAlphaComponent(0.65 * alpha).setStroke()
        base.stroke()

        if let ordY = dashedOrderY {
            let py = rect.minY + CGFloat(ordY) * sy
            let ordPath = NSBezierPath()
            ordPath.lineWidth = 1.2
            let dash: [CGFloat] = [4, 3]
            ordPath.setLineDash(dash, count: 2, phase: 0)
            ordPath.move(to: CGPoint(x: rect.minX, y: py))
            ordPath.line(to: CGPoint(x: rect.maxX, y: py))
            (isStopOrder ? theme.warning : theme.muted).withAlphaComponent(alpha).setStroke()
            ordPath.stroke()
        }

        let path = NSBezierPath()
        path.lineWidth = 1.4
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        for (idx, pt) in spark.points.enumerated() {
            let p = CGPoint(x: rect.minX + CGFloat(pt.x) * sx, y: rect.minY + CGFloat(pt.y) * sy)
            if idx == 0 {
                path.move(to: p)
            } else {
                path.line(to: p)
            }
        }
        let lineColor = (tone == .negative ? theme.fall : theme.rise).withAlphaComponent(alpha)
        lineColor.setStroke()
        path.stroke()
    }

    private func drawStockLevelStrip(tile: PortfolioGalleryTileViewModel, in rect: CGRect) {
        let baseTrack = CGRect(x: rect.minX - 4, y: rect.minY + 3, width: rect.width + 8, height: 2)
        KeelDrawing.fillRoundedRect(baseTrack, radius: 1, color: theme.line)

        // Compute deterministic normalized positions from Avg, Last, and any working order price
        let lastVal = Double(tile.headerRightText.replacingOccurrences(of: ",", with: "")) ?? 100.0
        let avgVal = tile.averageCostLabel.flatMap { Double($0.replacingOccurrences(of: ",", with: "")) } ?? lastVal
        let dayLo = min(lastVal * 0.985, lastVal)
        let dayHi = max(lastVal * 1.01, lastVal)
        var values: [Double] = [dayLo, dayHi, lastVal, avgVal]
        var orderMarks: [(px: Double, isStop: Bool)] = []
        for ln in tile.lines where ln.hasOrderMarker {
            let tokens = ln.text.split(separator: " ")
            for tok in tokens {
                if let v = Double(tok.replacingOccurrences(of: ",", with: "")), v > 0 {
                    values.append(v)
                    orderMarks.append((v, ln.isStopMarker))
                    break
                }
            }
        }
        let lo = values.min() ?? 0
        let hi = values.max() ?? 1
        let span = max(0.01, hi - lo)
        func xAt(_ v: Double) -> CGFloat {
            rect.minX + CGFloat((v - lo) / span) * rect.width
        }

        let dayX0 = xAt(dayLo)
        let dayX1 = xAt(dayHi)
        KeelDrawing.fillRoundedRect(
            CGRect(x: dayX0, y: rect.minY + 2, width: max(4, dayX1 - dayX0), height: 4),
            radius: 2,
            color: theme.faint
        )

        for mk in orderMarks {
            let ox = xAt(mk.px)
            let p = NSBezierPath()
            p.lineWidth = 2.0
            let dash: [CGFloat] = [2.5, 1.5]
            p.setLineDash(dash, count: 2, phase: 0)
            p.move(to: CGPoint(x: ox, y: rect.minY - 1))
            p.line(to: CGPoint(x: ox, y: rect.minY + 9))
            (mk.isStop ? theme.warning : theme.muted).setStroke()
            p.stroke()
        }

        let ax = xAt(avgVal)
        let avgPath = NSBezierPath()
        avgPath.lineWidth = 2.0
        avgPath.move(to: CGPoint(x: ax, y: rect.minY - 1))
        avgPath.line(to: CGPoint(x: ax, y: rect.minY + 9))
        theme.text.setStroke()
        avgPath.stroke()

        let lx = xAt(lastVal)
        KeelDrawing.fillRoundedRect(
            CGRect(x: lx - 4, y: rect.minY, width: 8, height: 8),
            radius: 4,
            color: theme.accent
        )
    }

    private func drawFillDayStrip(tile: PortfolioGalleryTileViewModel, in rect: CGRect) {
        let baseTrack = CGRect(x: rect.minX - 4, y: rect.minY + 3, width: rect.width + 8, height: 2)
        KeelDrawing.fillRoundedRect(baseTrack, radius: 1, color: theme.line)

        // Regular session shaded span (9:30 AM..4:00 PM inside 8:00 PM..8:00 PM 24h trade day)
        let regStartFrac: CGFloat = 13.5 / 24.0
        let regWidthFrac: CGFloat = 6.5 / 24.0
        KeelDrawing.fillRoundedRect(
            CGRect(x: rect.minX + rect.width * regStartFrac, y: rect.minY + 2, width: rect.width * regWidthFrac, height: 4),
            radius: 2,
            color: theme.faint
        )

        let fillLines = tile.lines.filter { $0.timePrefix != nil }
        for (idx, line) in fillLines.enumerated() {
            let frac = CGFloat(idx + 1) / CGFloat(max(2, fillLines.count + 1))
            let cx = rect.minX + rect.width * (0.25 + 0.62 * frac)
            let tri = NSBezierPath()
            if line.tone == .positive {
                tri.move(to: CGPoint(x: cx, y: rect.minY))
                tri.line(to: CGPoint(x: cx + 4, y: rect.minY + 8))
                tri.line(to: CGPoint(x: cx - 4, y: rect.minY + 8))
                tri.close()
                theme.rise.setFill()
            } else {
                tri.move(to: CGPoint(x: cx - 4, y: rect.minY))
                tri.line(to: CGPoint(x: cx + 4, y: rect.minY))
                tri.line(to: CGPoint(x: cx, y: rect.minY + 8))
                tri.close()
                theme.fall.setFill()
            }
            tri.fill()
        }
    }
}
