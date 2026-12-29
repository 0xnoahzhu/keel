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
public final class PortfolioGalleryView: KeelGroundView, KeelThemeable, KeelKeyStopping {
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
            tabBar.theme = theme
            assetFilterSegment.theme = theme
            symbolFilterChip.theme = theme
            gridDocumentView.theme = theme
            needsDisplay = true
        }
    }

    public var onSelectTab: ((PortfolioTabId) -> Void)?
    public var onSelectAssetFilter: ((PortfolioAssetFilter) -> Void)?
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

    /// What the page's own buttons take at the end of the header (A60).
    var roomForTools: CGFloat = 0 {
        didSet { if roomForTools != oldValue { needsLayout = true; needsDisplay = true } }
    }
    /// Vertical offset of the row that holds `PortfolioPageTools` (`0` on one line, `34` on the second line when wrapped, `A152`).
    public private(set) var toolsBarY: CGFloat = 0
    var onToolsBarYChanged: (() -> Void)?

    private let tabBar: KeelTabBar
    private let assetFilterSegment: KeelSegmentedControl
    private let symbolFilterChip: KeelChip
    private let scrollView = KeelScrollView()
    let gridDocumentView: GalleryTilesDocumentView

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
            size: .largeCapsule,
            theme: theme
        )
        self.symbolFilterChip = KeelChip(
            title: "",
            isSelected: true,
            showsRemoveButton: true,
            theme: theme
        )
        self.symbolFilterChip.preferredHeight = KeelMetrics.controlHeightLarge
        self.gridDocumentView = GalleryTilesDocumentView(
            portfolioViewModel: portfolioViewModel,
            localizer: localizer,
            theme: theme
        )

        super.init(frame: .zero)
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
        tabBar.keepsRoomForCounts = true
        addSubview(assetFilterSegment)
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

    private var headerControls: [NSView] { [tabBar, assetFilterSegment, symbolFilterChip] }

    private static let hintFont = KeelTypography.font(.callout, tabularDigits: false)

    /// Where the hint of the header stands: only whole, in what the filters beside the tabs leave free (C20).
    var hintRect: CGRect? {
        let visible = headerControls.filter { !$0.isHidden }
        guard toolsBarY == 0, visible.allSatisfy({ $0.frame.maxY <= 38 }) else { return nil }
        let width = ceil(KeelTypography.measureSingleLine(portfolioViewModel.gallery.footerGuidanceNote, font: Self.hintFont).width)
        let headerEnd = visible.map(\.frame.maxX).max() ?? 0
        let start = bounds.width - (roomForTools > 0 ? 32 : 24) - roomForTools - width
        return start >= headerEnd + 12 ? CGRect(x: start, y: 0, width: width, height: 38) : nil
    }

    override public func layout() {
        super.layout()
        // The note of the header depends on the places given here.
        needsDisplay = true
        let padX: CGFloat = 14
        let headerH: CGFloat = 38
        let rowStep: CGFloat = 34
        let startX = padX + 10
        let barEnd = bounds.width - startX
        let toolsRightLimit = roomForTools > 0 ? min(barEnd, bounds.width - 24) - roomForTools : barEnd

        let middleControls: [NSView] = [assetFilterSegment, symbolFilterChip].filter { !$0.isHidden }
        let tabNaturalSize = tabBar.intrinsicContentSize
        var oneLineX = startX + tabNaturalSize.width
        for control in middleControls {
            oneLineX += 8 + control.intrinsicContentSize.width
        }
        let hasTrailingItems = !middleControls.isEmpty || roomForTools > 0
        let fitsOneLine = !hasTrailingItems || oneLineX <= toolsRightLimit

        var tabSize = tabNaturalSize
        let tabMaxWidth = fitsOneLine ? max(0, toolsRightLimit - startX) : max(0, barEnd - startX)
        tabSize.width = min(tabSize.width, tabMaxWidth)
        tabBar.frame = CGRect(x: startX, y: (headerH - tabSize.height) * 0.5, width: tabSize.width, height: tabSize.height)

        let nextToolsBarY: CGFloat = fitsOneLine ? 0 : (roomForTools > 0 ? rowStep : 0)
        var rowY: CGFloat = fitsOneLine ? 0 : ((middleControls.isEmpty && roomForTools == 0) ? 0 : rowStep)
        var cursorX: CGFloat = fitsOneLine ? (tabBar.frame.maxX + 8) : startX

        for control in middleControls {
            let s = control.intrinsicContentSize
            let rowEnd = (roomForTools > 0 && rowY == nextToolsBarY) ? toolsRightLimit : barEnd
            if cursorX > startX, cursorX + s.width > rowEnd {
                cursorX = startX
                rowY += rowStep
            }
            control.frame = CGRect(x: cursorX, y: rowY + (headerH - s.height) * 0.5, width: s.width, height: s.height)
            cursorX += s.width + 8
        }

        let oldToolsBarY = toolsBarY
        toolsBarY = nextToolsBarY
        if toolsBarY != oldToolsBarY {
            onToolsBarYChanged?()
        }

        let scrollY = rowY + headerH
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

    override public var ground: NSColor { theme.background }
    override public var paintedParts: [CGRect] { hintRect.map { [$0.insetBy(dx: -4, dy: 0)] } ?? [] }

    override public func paint(_ dirtyRect: CGRect) {
        // Right-aligned guidance note
        if let hintRect {
            KeelTypography.drawSingleLine(
                portfolioViewModel.gallery.footerGuidanceNote, in: hintRect, font: Self.hintFont, color: theme.muted, alignment: .right
            )
        }
    }
}

@MainActor
final class GalleryTilesDocumentView: KeelFlippedView, KeelThemeable {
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
    private(set) var fillLineHitRects: [(fillId: String, rect: CGRect)] = []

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
                    for line in tile.lines where line.id.hasPrefix(Self.fillLinePrefix) {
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

    private static let fillLinePrefix = "pk-tf-"

    private static func sentenceHeight(_ text: String) -> CGFloat {
        PortfolioLook.sentenceHeight(text, width: PortfolioGalleryView.tileWidth - 24)
    }

    // MARK: - What the Pointer Is On

    private var pointerArea: NSTrackingArea?
    /// The fill under the pointer; its line shows that it can be selected.
    private var hoveredLineId: String? {
        didSet { if hoveredLineId != oldValue { needsDisplay = true } }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerArea { removeTrackingArea(pointerArea) }
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil
        )
        addTrackingArea(area)
        pointerArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        hoveredLineId = fillLineHitRects.first { $0.rect.contains(point) }?.fillId
        let help = help(at: point)
        if toolTip != help { toolTip = help }
    }

    override func mouseExited(with event: NSEvent) {
        hoveredLineId = nil
        toolTip = nil
    }

    private func delayedTagPlacement(for tile: PortfolioGalleryTileViewModel, in card: CGRect) -> (onRow1: Bool, rect: CGRect)? {
        guard tile.isDelayed else { return nil }
        let innerX = card.minX + 12
        let innerW = card.width - 24
        let bodyFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let numBodyFont = KeelTypography.figures(ofSize: 13)
        var rightEdge = innerX + innerW
        if let chg = tile.changeText, !chg.isEmpty {
            rightEdge -= ceil(KeelTypography.measureSingleLine(chg, font: numBodyFont).width) + 6
        }
        if !tile.headerRightText.isEmpty {
            let rightFont = tile.kind == .fillTradeDay ? bodyFont : numBodyFont
            let rw = ceil(KeelTypography.measureSingleLine(tile.headerRightText, font: rightFont).width)
            rightEdge -= rw + (tile.kind == .fillTradeDay || tile.kind == .cancelledOrder ? 6 : 0) + 6
        }
        let titleFont = KeelTypography.systemFont(ofSize: 13, weight: tile.kind == .cancelledOrder ? .medium : .bold, tabularDigits: false)
        let titleW = ceil(KeelTypography.measureSingleLine(tile.titleText, font: titleFont).width)
        let delayedTag = KeelTagModel(text: localizer.string("phrase.delayed"), tone: .warning, isCompact: true)
        let ts = KeelTagView.measuredSize(for: delayedTag)
        let row1Y = card.minY + 9
        if innerX + titleW + 6 + ts.width <= rightEdge {
            return (true, CGRect(x: innerX + titleW + 6, y: row1Y + (18 - ts.height) * 0.5, width: ts.width, height: ts.height))
        }
        guard tile.kind != .cancelledOrder else { return nil }
        let row2Y = row1Y + 18
        var leadX = innerX
        if tile.haltedHelp != nil {
            leadX += KeelTagView.measuredSize(for: KeelTagModel(text: localizer.string("trade.halted"), tone: .danger)).width + 6
        }
        return (false, CGRect(x: leadX, y: row2Y + (16 - ts.height) * 0.5, width: ts.width, height: ts.height))
    }

    /// What the help tag says at `point`: the parts of a tile stand where `draw` puts them (A71).
    func help(at point: CGPoint) -> String? {
        let tiles = portfolioViewModel.gallery.tiles
        guard let index = tileFrames.firstIndex(where: { $0.contains(point) }), tiles.indices.contains(index) else { return nil }
        let tile = tiles[index], card = tileFrames[index], help = tile.help
        if let delayed = delayedTagPlacement(for: tile, in: card), delayed.rect.contains(point) {
            return localizer.string("tradeDetail.tip.delayed")
        }
        let isLeading = point.x < card.midX
        var y = card.minY + 9 + 18
        if point.y < y { return isLeading ? help.title : help.headerRight }
        if tile.kind == .cancelledOrder {
            y += (tile.sentenceText.map(Self.sentenceHeight) ?? 0) + 5
            if point.y < y { return nil }
        } else {
            y += 16
            if point.y < y {
                if let halted = tile.haltedHelp {
                    let tagW = KeelTagView.measuredSize(for: KeelTagModel(text: localizer.string("trade.halted"), tone: .danger)).width
                    if point.x >= card.minX + 12 && point.x <= card.minX + 12 + tagW { return halted }
                }
                return isLeading ? help.subtitle : help.value
            }
        }
        if tile.sparkline != nil {
            y += 5 + Self.chartHeight(of: tile) + 4
            if point.y < y { return help.chart }
        }
        if tile.kind == .fillTradeDay {
            y += 26
            if point.y < y { return help.strip }
        } else if tile.averageCostLabel != nil {
            y += 12 + 14
            if point.y < y { return help.strip }
        }
        for line in tile.lines {
            y += 16
            if point.y < y { return line.tooltip }
        }
        return point.y >= card.maxY - 8 - 14 ? help.footer : nil
    }

    private static func chartHeight(of tile: PortfolioGalleryTileViewModel) -> CGFloat {
        tile.kind == .workingOrder ? 60 : tile.averageCostLabel == nil ? 88 : 62
    }

    private func naturalHeight(for tile: PortfolioGalleryTileViewModel) -> CGFloat {
        var h: CGFloat = 9 + 18 + 8 // top pad + top row + bottom pad
        if tile.kind != .cancelledOrder {
            h += 16 // subtitle row
        }
        if let sent = tile.sentenceText, !sent.isEmpty {
            h += Self.sentenceHeight(sent) + 5
        }
        if tile.sparkline != nil {
            h += Self.chartHeight(of: tile) + 9
        }
        if tile.kind == .underlyingPosition && tile.averageCostLabel != nil {
            h += 12 + 14 // range strip + Avg/No stop legend
        } else if tile.kind == .fillTradeDay {
            h += 26 // trade-date fill triangle strip
        }
        h += CGFloat(tile.lines.count) * 16
        if tile.footerLeftText != nil || tile.footerRightText != nil {
            h += 14
        }
        return h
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

        let bodyFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let numBodyFont = KeelTypography.figures(ofSize: 13)
        let rowFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
        let numRowFont = KeelTypography.figures(ofSize: 12)
        let subFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
        let numSubFont = KeelTypography.figures(ofSize: 11)

        for (idx, tile) in gallery.tiles.enumerated() where idx < tileFrames.count {
            let card = tileFrames[idx]
            guard card.intersects(dirtyRect) else { continue }

            // Card background & border (`.pk-t.q` quiet outline for cancelled orders)
            if tile.kind == .cancelledOrder {
                if !tile.isSelected { KeelDrawing.strokeRoundedRect(card, radius: 10, lineWidth: 1, color: theme.line) }
            } else {
                KeelDrawing.fillRoundedRect(card, radius: 10, color: theme.panel)
                if !tile.isSelected {
                    KeelDrawing.strokeRoundedRect(card.insetBy(dx: -0.5, dy: -0.5), radius: 10.5, lineWidth: 0.5, color: theme.line)
                }
            }
            // The ring of the selected tile lies outside of it.
            if tile.isSelected {
                KeelDrawing.strokeRoundedRect(card.insetBy(dx: -2, dy: -2), radius: 12, lineWidth: 2, color: theme.tint)
            }

            let innerX = card.minX + 12
            let innerW = card.width - 24
            var y = card.minY + 9
            let frozenAlpha: CGFloat = tile.isFrozen ? 0.55 : 1.0

            // Top header row (`18 pt`): Symbol | [Frozen] | Last | ▲/▼ Chg %
            var rightEdge = innerX + innerW
            if let chg = tile.changeText, !chg.isEmpty {
                let cw = ceil(KeelTypography.measureSingleLine(chg, font: numBodyFont).width)
                rightEdge -= cw
                KeelTypography.drawSingleLine(
                    chg,
                    in: CGRect(x: rightEdge, y: y, width: cw, height: 18),
                    font: numBodyFont,
                    color: color(for: tile.changeTone),
                    alignment: .right
                )
                rightEdge -= 6
            }
            if !tile.headerRightText.isEmpty {
                let rightFont = tile.kind == .fillTradeDay ? bodyFont : numBodyFont
                let rw = ceil(KeelTypography.measureSingleLine(tile.headerRightText, font: rightFont).width)
                // Where no change follows it, the text ends 6 before the edge, as in the prototype.
                rightEdge -= rw + (tile.kind == .fillTradeDay || tile.kind == .cancelledOrder ? 6 : 0)
                let rColor = (tile.kind == .fillTradeDay || tile.kind == .cancelledOrder) ? theme.muted : theme.text.withAlphaComponent(frozenAlpha)
                KeelTypography.drawSingleLine(
                    tile.headerRightText,
                    in: CGRect(x: rightEdge, y: y, width: rw, height: 18),
                    font: rightFont,
                    color: rColor,
                    alignment: .right
                )
                rightEdge -= 6
            }
            let delayedPlacement = delayedTagPlacement(for: tile, in: card)
            let titleFont = KeelTypography.systemFont(ofSize: 13, weight: tile.kind == .cancelledOrder ? .medium : .bold, tabularDigits: false)
            let titleRoom = (delayedPlacement?.onRow1 == true)
                ? max(0, (delayedPlacement?.rect.minX ?? rightEdge) - innerX - 6)
                : max(0, rightEdge - innerX)
            KeelTypography.drawSingleLine(
                tile.titleText,
                in: CGRect(x: innerX, y: y, width: titleRoom, height: 18),
                font: titleFont,
                color: theme.text,
                alignment: .left
            )
            if let delayedPlacement, delayedPlacement.onRow1 {
                KeelTagView.draw(
                    model: KeelTagModel(text: localizer.string("phrase.delayed"), tone: .warning, isCompact: true),
                    in: delayedPlacement.rect,
                    theme: theme
                )
            }
            y += 18

            var secondSubtitle: String?
            // Second row (`16 pt`): [Halted] + [Delayed] + [Side] + Subtitle (600 shares) + Right P&L / Status
            if tile.kind != .cancelledOrder {
                var leadX = innerX
                if tile.haltedHelp != nil {
                    let tag = KeelTagModel(text: localizer.string("trade.halted"), tone: .danger)
                    let ts = KeelTagView.measuredSize(for: tag)
                    KeelTagView.draw(
                        model: tag,
                        in: CGRect(x: leadX, y: y + (16 - ts.height) * 0.5, width: ts.width, height: ts.height),
                        theme: theme
                    )
                    leadX += ts.width + 6
                }
                if let delayedPlacement, !delayedPlacement.onRow1 {
                    KeelTagView.draw(
                        model: KeelTagModel(text: localizer.string("phrase.delayed"), tone: .warning, isCompact: true),
                        in: delayedPlacement.rect,
                        theme: theme
                    )
                    leadX += delayedPlacement.rect.width + 6
                }
                if let side = tile.sideBadgeText, !side.isEmpty {
                    let sideColor = (tile.kind == .fillTradeDay) ? theme.muted : color(for: tile.sideTone)
                    let sw = ceil(KeelTypography.measureSingleLine(side, font: rowFont).width) + 6
                    KeelTypography.drawSingleLine(side, in: CGRect(x: leadX, y: y, width: sw, height: 16), font: rowFont, color: sideColor, alignment: .left)
                    leadX += sw
                }

                var trailW: CGFloat = 0
                if !tile.statusOrPnLText.isEmpty {
                    if tile.kind == .workingOrder {
                        // The tags of the gallery are a little larger than those of the lists.
                        let isWarning = tile.statusOrPnLTone == .warning
                        let tagFont = KeelTypography.systemFont(ofSize: 11, weight: .semibold, tabularDigits: true)
                        let width = ceil(KeelTypography.measureSingleLine(tile.statusOrPnLText, font: tagFont).width) + 10
                        let tag = CGRect(x: innerX + innerW - width, y: y, width: width, height: 16)
                        trailW = width + 2
                        KeelDrawing.fillRoundedRect(tag, radius: 4, color: isWarning ? theme.warningSoft : theme.controlFill)
                        KeelTypography.drawSingleLine(
                            tile.statusOrPnLText, in: tag, font: tagFont, color: isWarning ? theme.warning : theme.text, alignment: .center
                        )
                    } else {
                        let statusFont = tile.kind == .fillTradeDay ? rowFont : numRowFont
                        trailW = ceil(KeelTypography.measureSingleLine(tile.statusOrPnLText, font: statusFont).width) + 1
                        let stColor = (tile.kind == .fillTradeDay) ? theme.muted : color(for: tile.statusOrPnLTone)
                        KeelTypography.drawSingleLine(
                            tile.statusOrPnLText,
                            in: CGRect(x: innerX + innerW - trailW, y: y, width: trailW, height: 16),
                            font: statusFont,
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
                // `100, limit 1,184.3562` beside the state is longer than the row: a little smaller (never below 11 pt) rather than cut.
                // `Short 2 · Dec 18 340 Put` beside a long result goes on in a row of its own, which the chart below makes room for.
                let subWidth = max(0, innerX + innerW - trailW - leadX - 4)
                var subtitle = tile.subtitleText
                if tile.kind == .underlyingPosition, tile.sparkline != nil, !KeelTypography.fits(subtitle, font: subFont, width: subWidth),
                   let held = subtitle.firstMatch(of: /^(\S+ [\d,.]+(?: [^\d]+(?= \u{00B7} ))?) (?:\u{00B7} )?(.+)$/) {
                    secondSubtitle = String(held.output.2)
                    subtitle = String(held.output.1)
                }
                KeelTypography.drawSingleLine(
                    subtitle,
                    in: CGRect(x: leadX, y: y, width: subWidth, height: 16),
                    font: PeekFittingText.font(for: subtitle, size: 12, smallest: 11, width: subWidth),
                    color: subColor,
                    alignment: .left
                )
                y += 16
                if let secondSubtitle {
                    KeelTypography.drawSingleLine(
                        secondSubtitle, in: CGRect(x: innerX, y: y, width: innerW, height: 16), font: rowFont, color: subColor, alignment: .left
                    )
                    y += 16
                }
            }

            // Cancelled order sentence
            if let sent = tile.sentenceText, !sent.isEmpty {
                y += 2
                PortfolioLook.drawSentence(sent, in: CGRect(x: innerX, y: y, width: innerW, height: Self.sentenceHeight(sent)), color: theme.text)
                y += Self.sentenceHeight(sent) + 3
            }

            // Day sparkline (`pk-t-line`)
            if let spark = tile.sparkline, spark.points.count >= 2 {
                y += 5
                let sparkH = Self.chartHeight(of: tile) - (secondSubtitle == nil ? 0 : 16)
                let sparkRect = CGRect(x: innerX, y: y, width: innerW, height: sparkH)
                drawSparkline(
                    spark,
                    coordHeight: sparkH,
                    in: sparkRect,
                    tone: tile.changeTone,
                    dashedOrderY: tile.dashedOrderLevelY,
                    isStopOrder: tile.lines.first?.isStopMarker == true,
                    isPosition: tile.kind == .underlyingPosition,
                    alpha: frozenAlpha
                )
                y += sparkH + 4
            } else if tile.sparkline != nil {
                // The place of the chart stays, and says why it is empty.
                let sparkH = Self.chartHeight(of: tile) - (secondSubtitle == nil ? 0 : 16)
                if let message = tile.chartMessage {
                    EmptyTileMessage.draw(message, in: CGRect(x: innerX, y: y + 5, width: innerW, height: sparkH), theme: theme)
                }
                y += 5 + sparkH + 4
            }

            // Stock day-range strip & `Avg` / `No stop` legend (`pk-lv` & `pk-lg`)
            if tile.kind == .underlyingPosition, let avgLabel = tile.averageCostLabel {
                let lvRect = CGRect(x: innerX + 4, y: y, width: innerW - 8, height: 8)
                drawStockLevelStrip(tile: tile, in: lvRect)
                y += 12

                // `| Avg 176.20   No stop`
                theme.text.setFill()
                CGRect(x: innerX, y: y + 3, width: 2, height: 9).fill()

                let avgPrefix = localizer.string("portfolio.gallery.avgPrefix")
                let avgWordW = KeelTypography.measureSingleLine(avgPrefix, font: subFont).width
                KeelTypography.drawSingleLine(avgPrefix, in: CGRect(x: innerX + 6, y: y, width: avgWordW + 2, height: 14), font: subFont, color: theme.muted, alignment: .left)
                let avgValX = innerX + 6 + avgWordW + 3
                let avgValW = KeelTypography.measureSingleLine(avgLabel, font: numSubFont).width
                KeelTypography.drawSingleLine(avgLabel, in: CGRect(x: avgValX, y: y, width: avgValW + 4, height: 14), font: numSubFont, color: theme.text, alignment: .left)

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
                let place = CGRect(x: innerX - 4, y: y, width: innerW + 8, height: 16)
                if line.isSelected {
                    KeelDrawing.fillRoundedRect(place, radius: 4, color: theme.tint)
                } else if let hoveredLineId, line.id == Self.fillLinePrefix + hoveredLineId {
                    KeelDrawing.fillRoundedRect(place, radius: 4, color: theme.hoverOverlay)
                }
                if line.hasOrderMarker {
                    (line.isStopMarker ? theme.warningFill : theme.muted).setFill()
                    CGRect(x: lx, y: y + 3.5, width: 2, height: 9).fill()
                    lx += 8
                }
                if let tm = line.timePrefix, !tm.isEmpty {
                    let tw = max(56, ceil(KeelTypography.measureSingleLine(tm, font: numSubFont).width))
                    KeelTypography.drawSingleLine(
                        tm, in: CGRect(x: lx, y: y, width: tw, height: 16), font: numSubFont,
                        color: line.isSelected ? theme.onTint : theme.muted, alignment: .right
                    )
                    lx += tw + 5
                }
                var rw: CGFloat = 0
                if let rv = line.rightValueText, !rv.isEmpty {
                    let rightValFont = (tile.kind == .underlyingPosition || tile.kind == .fillTradeDay) ? numRowFont : rowFont
                    rw = ceil(KeelTypography.measureSingleLine(rv, font: rightValFont).width) + 1
                    let rColor = line.isSelected ? theme.onTint
                        : tile.kind == .workingOrder ? theme.muted : tile.kind == .fillTradeDay ? theme.text : color(for: line.tone)
                    KeelTypography.drawSingleLine(
                        rv,
                        in: CGRect(x: innerX + innerW - rw, y: y, width: rw, height: 16),
                        font: rightValFont,
                        color: rColor,
                        alignment: .right
                    )
                }
                let lineColor: NSColor
                if line.isSelected {
                    lineColor = theme.onTint
                } else if tile.kind == .cancelledOrder {
                    lineColor = theme.muted
                } else if tile.kind == .fillTradeDay {
                    lineColor = color(for: line.tone)
                } else {
                    lineColor = theme.text
                }
                // Smaller rather than cut: strike and right stand at the end of the line (A111).
                let textWidth = max(0, innerX + innerW - rw - lx - 4)
                KeelTypography.drawSingleLine(
                    line.text,
                    in: CGRect(x: lx, y: y, width: textWidth, height: 16),
                    font: KeelTypography.fits(line.text, font: rowFont, width: textWidth) ? rowFont : subFont,
                    color: lineColor,
                    alignment: .left
                )
                y += 16
            }

            // Bottom footer (`14 pt`)
            if tile.footerLeftText != nil || tile.footerRightText != nil {
                let footY = card.maxY - 20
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
        isPosition: Bool,
        alpha: CGFloat
    ) {
        // The geometry keeps 2 free on every side. The line reaches from edge to edge and has 8 above and below it.
        let free: CGFloat = 2, end = max(200, CGFloat(spark.lastX)), above: CGFloat = 8
        func x(_ value: Double) -> CGFloat { rect.minX + (CGFloat(value) - free) / (end - free) * rect.width }
        func y(_ value: Double) -> CGFloat {
            rect.minY + above + (CGFloat(value) - free) / max(1, coordHeight - 2 * free) * (rect.height - 2 * above)
        }

        // The tile of an order has its price as the one line, that of a position the previous close.
        let py = y(spark.baseY)
        let base = NSBezierPath()
        base.lineWidth = 1
        let dash: [CGFloat] = [2, 2]
        base.setLineDash(dash, count: 2, phase: 0)
        base.move(to: CGPoint(x: rect.minX, y: py))
        base.line(to: CGPoint(x: rect.maxX, y: py))
        theme.faint.withAlphaComponent(alpha).setStroke()
        if isPosition { base.stroke() }

        if let ordY = dashedOrderY {
            let py = y(ordY)
            let ordPath = NSBezierPath()
            ordPath.lineWidth = 1.2
            let dash: [CGFloat] = [4, 3]
            ordPath.setLineDash(dash, count: 2, phase: 0)
            ordPath.move(to: CGPoint(x: rect.minX, y: py))
            ordPath.line(to: CGPoint(x: rect.maxX, y: py))
            (isStopOrder ? theme.warningFill : theme.muted).withAlphaComponent(alpha).setStroke()
            ordPath.stroke()
        }

        let path = NSBezierPath()
        path.lineWidth = 1.3
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        for (idx, pt) in spark.points.enumerated() {
            let p = CGPoint(x: x(pt.x), y: y(pt.y))
            if idx == 0 {
                path.move(to: p)
            } else {
                path.line(to: p)
            }
        }
        let lineColor = (tone == .negative ? theme.fallFill : theme.riseFill).withAlphaComponent(alpha)
        lineColor.setStroke()
        path.stroke()
    }

    private func drawStockLevelStrip(tile: PortfolioGalleryTileViewModel, in rect: CGRect) {
        let baseTrack = CGRect(x: rect.minX - 4, y: rect.minY + 3, width: rect.width + 8, height: 2)
        KeelDrawing.fillRoundedRect(baseTrack, radius: 1, color: theme.line)

        guard let levels = tile.levels else { return }
        let values = [levels.average] + [levels.last, levels.dayRange?.lowerBound, levels.dayRange?.upperBound].compactMap(\.self)
            + levels.orders.map(\.price)
        let lo = values.min() ?? 0
        let hi = values.max() ?? 1
        let span = max(0.01, hi - lo)
        func xAt(_ v: Double) -> CGFloat {
            rect.minX + CGFloat((v - lo) / span) * rect.width
        }

        if let range = levels.dayRange {
            let start = xAt(range.lowerBound)
            KeelDrawing.fillRoundedRect(
                CGRect(x: start, y: rect.minY + 2, width: max(4, xAt(range.upperBound) - start), height: 4), radius: 2, color: theme.faint
            )
        }
        for order in levels.orders {
            (order.isStop ? theme.warningFill : theme.muted).setFill()
            CGRect(x: xAt(order.price) - 1, y: rect.minY - 1, width: 2, height: 10).fill()
        }
        theme.text.setFill()
        CGRect(x: xAt(levels.average) - 1, y: rect.minY - 1, width: 2, height: 10).fill()

        if let last = levels.last {
            KeelDrawing.fillRoundedRect(CGRect(x: xAt(last) - 4, y: rect.minY, width: 8, height: 8), radius: 4, color: theme.accent)
        }
    }

    private func drawFillDayStrip(tile: PortfolioGalleryTileViewModel, in rect: CGRect) {
        let baseTrack = CGRect(x: rect.minX - 4, y: rect.minY + 3, width: rect.width + 8, height: 2)
        KeelDrawing.fillRoundedRect(baseTrack, radius: 1, color: theme.line)

        if let regular = tile.regularSpan {
            KeelDrawing.fillRoundedRect(
                CGRect(
                    x: rect.minX + rect.width * regular.lowerBound, y: rect.minY + 2,
                    width: rect.width * (regular.upperBound - regular.lowerBound), height: 4
                ),
                radius: 2,
                color: theme.faint
            )
        }

        for line in tile.lines.reversed() {
            guard let place = line.dayPlace else { continue }
            let cx = rect.minX + rect.width * place
            let tri = NSBezierPath()
            if line.tone == .positive {
                tri.move(to: CGPoint(x: cx, y: rect.minY))
                tri.line(to: CGPoint(x: cx + 4, y: rect.minY + 8))
                tri.line(to: CGPoint(x: cx - 4, y: rect.minY + 8))
                tri.close()
                theme.riseFill.setFill()
            } else {
                tri.move(to: CGPoint(x: cx - 4, y: rect.minY))
                tri.line(to: CGPoint(x: cx + 4, y: rect.minY))
                tri.line(to: CGPoint(x: cx, y: rect.minY + 8))
                tri.close()
                theme.fallFill.setFill()
            }
            tri.fill()
        }
    }
}
