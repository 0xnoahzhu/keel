import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// What one tile shows: its view model and the settings it shares with the chart of the Trade page.
struct ChartTileContent: Equatable {
    var tile: ChartsGridTileViewModel
    var context: ChartTileContext
    var averages: [Int] = []
    var showsVolume = true
    var extendedHours = true
    var isHollowRising = true
    var isReplaying = false
    var sessionLabels: [SessionKind: String] = [:]
}

/// 1 to 16 charts side by side (`FEATURE-SPEC.md` §5, `grid.html` `gr-area`): up to four are full candles, more are small
/// lines. The places come from the view model; a tile moves to a new place in 0.18 s, at once with Reduce Motion.
@MainActor
public final class MultiChartGridView: KeelFlippedView, KeelThemeable, KeelKeyStopping {
    public var keyStop: KeelKeyStop { .itselfAndContents }

    /// Room around the area for the outline of the outermost tiles.
    static let margin: CGFloat = 2
    static let moveDuration: TimeInterval = 0.18
    /// Rest of the pointer before the lens follows it to another tile.
    static let lensDelay: TimeInterval = 0.09

    var localizer: Localizer {
        didSet { setAccessibilityLabel(localizer.string("chartsPage.tiles")) }
    }

    public var theme: KeelTheme {
        didSet {
            tileViews.forEach { $0.theme = theme }
            emptyView.theme = theme
            needsDisplay = true
        }
    }

    var onSelect: ((ChartsGridTileViewModel) -> Void)?
    var onOpen: ((ChartsGridTileViewModel) -> Void)?
    var onMenu: ((_ tile: ChartsGridTileViewModel, _ rect: CGRect) -> Void)?
    /// A right click on the candles of a tile, with the price for an alert there; without it the menu of the tile opens.
    var onChartMenu: ((_ tile: ChartsGridTileViewModel, _ alertPrice: Double, _ rect: CGRect) -> Void)?
    /// A bar was pinned or let go.
    var onPinChange: (() -> Void)?
    var onRemove: ((ChartsGridTileViewModel) -> Void)?
    /// The tile's single range/interval button was clicked, with its button rect in the grid's coordinates (`A186`).
    var onOpenIntervalMenu: ((_ tile: ChartsGridTileViewModel, _ rect: CGRect) -> Void)?
    /// The candles of a tile were moved or zoomed (`A186`).
    var onViewportChange: ((_ tile: ChartsGridTileViewModel, _ viewport: ChartViewportEvent) -> Void)?
    /// The bar under the pointer in one tile, nil when the pointer leaves it.
    var onHoverBar: ((_ tile: ChartsGridTileViewModel, _ bar: Bar?) -> Void)?
    /// The candles of a tile were scrolled to their left end.
    var onReachOldest: ((ChartsGridTileViewModel) -> Void)?
    /// The tile the pointer rests on, nil outside the tiles.
    var onRest: ((Int?) -> Void)?
    var onWalk: ((GridNavigationDirection) -> Void)?
    var onEmptyAction: (() -> Void)? {
        didSet { emptyView.onAction = onEmptyAction }
    }

    /// The tiles on show, in the order of the set.
    private(set) var tileViews: [ChartTileView] = []
    private(set) var emptyText: String?
    let emptyView: KeelEmptyStateView
    /// The size the tiles were placed in last.
    private var areaSize: CGSize = .zero
    private var hoveredTileId: String?
    private var restTask: Task<Void, Never>?
    private var trackingAreaRef: NSTrackingArea?

    init(localizer: Localizer, theme: KeelTheme) {
        self.localizer = localizer
        self.theme = theme
        self.emptyView = KeelEmptyStateView(title: "", subtitle: "", titleStyle: .large, theme: theme)
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(localizer.string("chartsPage.tiles"))
        emptyView.isHidden = true
        addSubview(emptyView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    // MARK: - Content

    /// Shows `contents`. Tiles that stay keep their view, so that they can move to their new place.
    func show(_ contents: [ChartTileContent], linkedBar: (ChartsGridTileViewModel, ClosedRange<Int>?) -> Int?) {
        var known = Dictionary(uniqueKeysWithValues: tileViews.map { ($0.content.tile.id, $0) })
        // Only tiles that change their place in the same area move there; a new size of the area puts them in place at once.
        let moves = !tileViews.isEmpty && areaSize == bounds.size
        areaSize = bounds.size
        tileViews = contents.map { content in
            if let existing = known.removeValue(forKey: content.tile.id) {
                existing.content = content
                move(existing, to: frame(of: content.tile.cell), animated: moves)
                return existing
            }
            let view = ChartTileView(content: content, localizer: localizer, theme: theme)
            wire(view)
            view.targetFrame = frame(of: content.tile.cell)
            view.frame = view.targetFrame
            addSubview(view)
            return view
        }
        known.values.forEach { $0.removeFromSuperview() }
        if let hoveredTileId, !contents.contains(where: { $0.tile.id == hoveredTileId }) {
            self.hoveredTileId = nil
        }
        for view in tileViews {
            view.localizer = localizer
            view.isPointerInside = view.content.tile.id == hoveredTileId
        }
        updateLinkedBars(linkedBar)
    }

    /// Marks in every tile the moment under the pointer; cheap, because it follows every move of the pointer.
    func updateLinkedBars(_ linkedBar: (ChartsGridTileViewModel, ClosedRange<Int>?) -> Int?) {
        for view in tileViews {
            view.linkedBar = linkedBar(view.content.tile, view.canvas?.shownBars)
        }
    }

    func tileView(of symbol: String) -> ChartTileView? {
        tileViews.first { $0.content.tile.symbol == symbol }
    }

    var hasPinnedBar: Bool { tileViews.contains { $0.pinnedBar != nil } }

    func unpinBars() {
        tileViews.forEach { $0.unpinBar() }
    }

    func showEmptyState(title: String, message: String?, action: String?) {
        let nextHidden = message == nil
        let nextSub = message ?? ""
        if emptyText == message && emptyView.isHidden == nextHidden && emptyView.title == title && emptyView.subtitle == nextSub && emptyView.actionTitle == action {
            return
        }
        emptyText = message
        emptyView.isHidden = nextHidden
        emptyView.title = title
        emptyView.subtitle = nextSub
        emptyView.actionTitle = action
        needsLayout = true
    }

    /// Place of a cell.
    func frame(of cell: CellRect) -> CGRect {
        CGRect(x: CGFloat(cell.x), y: CGFloat(cell.y), width: CGFloat(cell.width), height: CGFloat(cell.height))
            .insetBy(dx: -ChartTileView.outset, dy: -ChartTileView.outset)
            .offsetBy(dx: Self.margin, dy: Self.margin)
    }

    private func move(_ view: ChartTileView, to target: CGRect, animated: Bool) {
        guard view.targetFrame != target || (!animated && view.frame != target) else { return }
        // A window nobody sees draws no steps on the way: the tile would stay where it is.
        guard animated, let window, window.occlusionState.contains(.visible), !isHiddenOrHasHiddenAncestor, !theme.reduceMotion else {
            place(view, at: target)
            return
        }
        view.targetFrame = target
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.moveDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            view.animator().frame = target
        }
    }

    private func place(_ view: ChartTileView, at target: CGRect) {
        view.targetFrame = target
        // Ends a move that is under way; it would go on to its old target.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            view.animator().frame = target
        }
        view.frame = target
    }

    /// Puts every tile in its place at once: the window changed its size, the tiles did not move.
    func placeTilesNow() {
        for view in tileViews {
            place(view, at: frame(of: view.content.tile.cell))
        }
        areaSize = bounds.size
    }

    override public func layout() {
        super.layout()
        emptyView.frame = bounds
    }

    private func wire(_ view: ChartTileView) {
        view.onSelect = { [weak self] tile in
            guard let self else { return }
            self.takeKeyboard()
            self.onSelect?(tile)
        }
        view.onOpen = { [weak self] tile in self?.onOpen?(tile) }
        view.onMenu = { [weak self, weak view] tile, rect in
            guard let self, let view else { return }
            self.onMenu?(tile, self.convert(rect, from: view))
        }
        if onChartMenu != nil {
            view.onChartMenu = { [weak self, weak view] tile, price, rect in
                guard let self, let view else { return }
                self.onChartMenu?(tile, price, self.convert(rect, from: view))
            }
        }
        view.onPinChange = { [weak self] in self?.onPinChange?() }
        view.onRemove = { [weak self] tile in self?.onRemove?(tile) }
        view.onOpenIntervalMenu = { [weak self, weak view] tile, rect in
            guard let self, let view else { return }
            self.onOpenIntervalMenu?(tile, self.convert(rect, from: view))
        }
        view.onViewportChange = { [weak self] tile, viewport in self?.onViewportChange?(tile, viewport) }
        view.onHoverBar = { [weak self] tile, bar in self?.onHoverBar?(tile, bar) }
        view.onReachOldest = { [weak self] tile in self?.onReachOldest?(tile) }
    }

    // MARK: - Pointer

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override public func mouseMoved(with event: NSEvent) {
        pointerMoved(to: convert(event.locationInWindow, from: nil))
    }

    override public func mouseExited(with event: NSEvent) {
        pointerMoved(to: nil)
    }

    /// Follows the pointer; nil when it has left the tiles.
    func pointerMoved(to point: CGPoint?) {
        let hit = point.flatMap { point in tileViews.first { $0.targetFrame.contains(point) } }
        let id = hit?.content.tile.id
        if id != hoveredTileId {
            hoveredTileId = id
            tileViews.forEach { $0.isPointerInside = $0 === hit }
            rest(on: hit?.content.tile.tileIndex, isLeaving: point == nil)
        }
        if let hit, let point {
            hit.pointerMoved(to: convert(point, to: hit))
        }
    }

    /// The gap between two tiles does not count as leaving them.
    private func rest(on index: Int?, isLeaving: Bool) {
        restTask?.cancel()
        restTask = nil
        guard index != nil || isLeaving else { return }
        guard window != nil else {
            onRest?(index)
            return
        }
        restTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(Self.lensDelay))
            if !Task.isCancelled { self?.onRest?(index) }
        }
    }

    // MARK: - Keys

    override public var acceptsFirstResponder: Bool { true }

    override public func mouseDown(with event: NSEvent) {
        takeKeyboard()
    }

    /// While the preview is open, Return belongs to it.
    var isPreviewOpen: (() -> Bool)?

    override public func keyDown(with event: NSEvent) {
        let selected = tileViews.first { $0.content.tile.isSelected }?.content.tile
        switch event.keyCode {
        case 123: onWalk?(.left)
        case 124: onWalk?(.right)
        case 126: onWalk?(.up)
        case 125: onWalk?(.down)
        case 36 where isPreviewOpen?() != true, 76 where isPreviewOpen?() != true:
            if let selected { onOpen?(selected) }
        case 51:
            if let selected, selected.canRemoveFromSet { onRemove?(selected) }
        default:
            let mods = event.modifierFlags.intersection([.command, .control, .option])
            if mods.isEmpty, let tileView = tileViews.first(where: { $0.content.tile.isSelected }), tileView.showsCandles {
                switch event.charactersIgnoringModifiers {
                case "+", "=":
                    tileView.zoom(isIn: true)
                    return
                case "-":
                    tileView.zoom(isIn: false)
                    return
                default:
                    break
                }
            }
            super.keyDown(with: event)
        }
    }
}

/// One chart of the grid: candles with a readout row, or a small line (`grid.html` `gr-tile`, `chart.html` `ch-tile`).
@MainActor
final class ChartTileView: KeelGroundView, KeelThemeable {
    /// The outline stands outside the tile, the view is larger by this much on every side.
    static let outset: CGFloat = 2
    static let lineHeadHeight: CGFloat = 32
    static let candleHeadHeight: CGFloat = 28
    static let readoutHeight: CGFloat = 22
    private static let candleIntervalHeight: CGFloat = KeelControlSize.mini.height
    private static let lineIntervalHeight: CGFloat = KeelControlSize.mini.height
    /// Below this height a tile with candles has no readout row and no words on its lines.
    static let compactHeight: CGFloat = 260

    var content: ChartTileContent {
        didSet {
            if oldValue != content { applyContent(previous: oldValue) }
        }
    }

    var localizer: Localizer {
        didSet {
            if localizer.language != oldValue.language {
                applyTexts(force: true)
                markCandleStripsDirty()
            }
        }
    }

    var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            actionGlassPlate.theme = theme
            actionGlassPlate.plainFill = theme.glassFill(for: .popover, isOffscreen: true)
            let buttonTheme = showsCandles ? theme : theme.onGlass
            openButton.theme = buttonTheme
            removeButton.theme = buttonTheme
            intervalButton.theme = theme
            canvas?.theme = theme
            outlineView.theme = theme
            markCandleStripsDirty()
            needsDisplay = true
        }
    }

    var isPointerInside = false {
        didSet {
            guard oldValue != isPointerInside else { return }
            if !isPointerInside {
                hoveredBar = nil
                toolTip = nil
            }
            applyActionVisibility()
            if showsCandles { markCandleStripsDirty() } else { needsDisplay = true }
        }
    }

    /// The bar at the moment another tile points at.
    var linkedBar: Int? {
        didSet {
            guard oldValue != linkedBar else { return }
            applyCrosshair()
            if !showsCandles { needsDisplay = true }
        }
    }

    /// The bar under the pointer in this tile; the readout row shows it.
    private(set) var hoveredBar: Int? {
        didSet {
            guard oldValue != hoveredBar else { return }
            // The interval stands behind the change, which can give way in a small head.
            if showsCandles, isCompact, (oldValue == nil) != (hoveredBar == nil) { needsLayout = true }
            applyCrosshair()
            if showsCandles {
                markCandleStripsDirty()
            } else {
                needsDisplay = true
            }
            let bars = content.tile.bars
            onHoverBar?(content.tile, hoveredBar.flatMap { bars.indices.contains($0) ? bars[$0] : nil })
        }
    }

    /// The moment of the bar that a click has pinned; another click on it, or Escape, lets it go.
    private var pinnedMoment: Date? {
        didSet {
            guard oldValue != pinnedMoment else { return }
            if canvas != nil { canvas?.model = canvasModel() }
            needsLayout = true
            if showsCandles { markCandleStripsDirty() } else { needsDisplay = true }
            onPinChange?()
        }
    }

    /// The pinned bar among the bars of the interval that is shown.
    var pinnedBar: Int? {
        guard showsCandles, let pinnedMoment, let first = tile.bars.first, first.timestamp <= pinnedMoment else { return nil }
        return tile.bars.lastIndex { $0.timestamp <= pinnedMoment }
    }

    func unpinBar() { pinnedMoment = nil }

    /// Where the tile is going, or stands when it does not move.
    var targetFrame: CGRect = .zero

    var onSelect: ((ChartsGridTileViewModel) -> Void)?
    var onOpen: ((ChartsGridTileViewModel) -> Void)?
    var onMenu: ((_ tile: ChartsGridTileViewModel, _ rect: CGRect) -> Void)?
    var onChartMenu: ((_ tile: ChartsGridTileViewModel, _ alertPrice: Double, _ rect: CGRect) -> Void)?
    var onPinChange: (() -> Void)?
    var onRemove: ((ChartsGridTileViewModel) -> Void)?
    var onOpenIntervalMenu: ((_ tile: ChartsGridTileViewModel, _ rect: CGRect) -> Void)?
    var onViewportChange: ((_ tile: ChartsGridTileViewModel, _ viewport: ChartViewportEvent) -> Void)?
    var onHoverBar: ((_ tile: ChartsGridTileViewModel, _ bar: Bar?) -> Void)?
    var onReachOldest: ((ChartsGridTileViewModel) -> Void)?

    let actionGlassPlate: KeelGlassBody
    let openButton: KeelIconButton
    private(set) var removeButton: KeelIconButton
    let intervalButton: KeelButton
    private(set) var canvas: ChartCanvasView?
    private let outlineView: ChartTileOutlineView
    private let tileGroundLayer = CALayer()
    /// Opaque non-overlapping text strips for candle tiles so quote ticks never dirty a backing layer behind `intervalButton`/`removeButton` glass (`A138`).
    private let headLeadingStripView = ChartTileStripView()
    private let headTrailingStripView = ChartTileStripView()
    private let readoutStripView = ChartTileStripView()
    private var lastAppliedTextKey: String?

    init(content: ChartTileContent, localizer: Localizer, theme: KeelTheme) {
        self.content = content
        self.localizer = localizer
        self.theme = theme
        let isCandles = content.tile.renderMode == .detailedCandles
        let buttonTheme = isCandles ? theme : theme.onGlass
        self.actionGlassPlate = KeelGlassBody(cornerRadius: nil, isInteractive: false, theme: theme)
        self.actionGlassPlate.plainFill = theme.glassFill(for: .popover, isOffscreen: true)
        self.openButton = KeelIconButton(
            icon: .arrowUpRight,
            accessibilityTitle: localizer.string("chartsPage.openOnTradeTip"),
            sizeStyle: .regular24,
            isBordered: false,
            theme: buttonTheme,
            glass: .none
        )
        self.removeButton = Self.makeRemoveButton(content.tile, theme: buttonTheme)
        let startButtonLabel = content.tile.intervalButtonLabel.isEmpty
            ? content.tile.interval.localizedLabel(using: localizer)
            : content.tile.intervalButtonLabel
        self.intervalButton = KeelButton(title: startButtonLabel, size: .mini, theme: theme)
        self.outlineView = ChartTileOutlineView(theme: theme)
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)

        headLeadingStripView.onDraw = { [weak self] _ in
            guard let self, self.showsCandles, let ctx = NSGraphicsContext.current?.cgContext else { return }
            self.theme.background.setFill()
            self.headLeadingStripView.bounds.fill()
            let strip = self.headLeadingStripView.frame
            ctx.saveGState()
            ctx.translateBy(x: -strip.minX, y: -strip.minY)
            self.drawCandleHeadLeading()
            ctx.restoreGState()
        }
        headTrailingStripView.onDraw = { [weak self] _ in
            guard let self, self.showsCandles, let ctx = NSGraphicsContext.current?.cgContext else { return }
            self.theme.background.setFill()
            self.headTrailingStripView.bounds.fill()
            let strip = self.headTrailingStripView.frame
            ctx.saveGState()
            ctx.translateBy(x: -strip.minX, y: -strip.minY)
            self.drawCandleHeadTrailing()
            ctx.restoreGState()
        }
        readoutStripView.onDraw = { [weak self] _ in
            guard let self, self.showsCandles, self.showsReadoutRow, let ctx = NSGraphicsContext.current?.cgContext else { return }
            self.theme.background.setFill()
            self.readoutStripView.bounds.fill()
            let strip = self.readoutStripView.frame
            ctx.saveGState()
            ctx.translateBy(x: -strip.minX, y: -strip.minY)
            self.drawReadoutRow()
            ctx.restoreGState()
        }

        addSubview(headLeadingStripView)
        addSubview(headTrailingStripView)
        addSubview(readoutStripView)
        addSubview(outlineView)
        addSubview(actionGlassPlate)
        for control in [openButton, removeButton, intervalButton] as [NSView] { addSubview(control) }
        openButton.onAction = { [weak self] in self.map { $0.onOpen?($0.content.tile) } }
        removeButton.onAction = { [weak self] in self?.remove() }
        intervalButton.onAction = { [weak self] in self.map { $0.onOpenIntervalMenu?($0.content.tile, $0.intervalButton.frame) } }
        applyContent()
        applyTexts(force: true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    // MARK: - Content

    private var tile: ChartsGridTileViewModel { content.tile }
    private var resolvedIntervalButtonLabel: String {
        tile.intervalButtonLabel.isEmpty ? tile.interval.localizedLabel(using: localizer) : tile.intervalButtonLabel
    }
    var showsCandles: Bool { tile.renderMode == .detailedCandles }
    private var isCompact: Bool { CGFloat(tile.cell.height) < Self.compactHeight }
    var showsReadoutRow: Bool { showsCandles && !isCompact }

    /// What the readout row shows: the bar under the pointer, else the pinned one, else the latest one.
    var readout: BarReadout? {
        guard let shown = hoveredBar ?? pinnedBar, tile.bars.indices.contains(shown) else { return tile.readout }
        return ChartGeometry.readout(
            bars: tile.bars,
            at: shown,
            closeBefore: tile.closeBefore,
            decimals: tile.frame.decimals,
            extendedHours: content.extendedHours,
            schedule: content.context.schedule,
            clock: localizer.clock
        )
    }

    private func readoutOf(_ bar: Int) -> BarReadout? {
        ChartGeometry.readout(
            bars: tile.bars, at: bar, closeBefore: tile.closeBefore, decimals: tile.frame.decimals,
            extendedHours: content.extendedHours, schedule: content.context.schedule, clock: localizer.clock
        )
    }

    private func applyContent(previous: ChartTileContent? = nil) {
        if let hoveredBar, !tile.bars.indices.contains(hoveredBar) { self.hoveredBar = nil }
        let hadCanvas = canvas != nil
        if showsCandles {
            if canvas == nil {
                let view = ChartCanvasView(model: canvasModel(), style: .tile, theme: theme)
                view.onHover = { [weak self] event in self?.hoveredBar = event?.barIndex }
                view.keepsUserViewport = false
                view.onViewportChange = { [weak self] viewport in
                    guard let self else { return }
                    if let onViewportChange = self.onViewportChange {
                        onViewportChange(self.content.tile, viewport)
                    } else if viewport.needsOlder {
                        self.onReachOldest?(self.content.tile)
                    }
                }
                canvas = view
                addSubview(view, positioned: .below, relativeTo: outlineView)
            } else {
                canvas?.model = canvasModel()
            }
        } else {
            canvas?.removeFromSuperview()
            canvas = nil
        }
        if outlineView.isSelected != tile.isSelected { outlineView.isSelected = tile.isSelected }
        // The two buttons of a small tile lie on one piece of glass over the line; the one of a tile with candles lies in its head.
        let buttonTheme = showsCandles ? theme : theme.onGlass
        if removeButton.isQuiet == showsCandles {
            let next = Self.makeRemoveButton(tile, theme: buttonTheme)
            next.onAction = { [weak self] in self?.remove() }
            replaceSubview(removeButton, with: next)
            removeButton = next
        } else {
            removeButton.theme = buttonTheme
        }
        openButton.theme = buttonTheme
        removeButton.isBordered = false
        let nextIntervalLabel = resolvedIntervalButtonLabel
        if intervalButton.title != nextIntervalLabel {
            intervalButton.title = nextIntervalLabel
        }
        if intervalButton.customToolTip != tile.intervalTooltip {
            intervalButton.customToolTip = tile.intervalTooltip
        }
        removeButton.isEnabled = tile.canRemoveFromSet
        applyTexts(force: false)
        let prevTile = previous?.tile
        let head = showsCandles ? candleHead : nil
        let expectedIntervalX = head.map { min(8 + $0.width, max(8, tileRect.width - 6 - 26 - intervalWidth)) } ?? 0
        let intervalMoved = showsCandles && bounds.width > 0
            && abs((tileRect.minX + expectedIntervalX) - intervalButton.frame.minX) > 0.5
        let structureChanged = prevTile == nil
            || hadCanvas != (canvas != nil)
            || intervalMoved
            || prevTile?.renderMode != tile.renderMode
            || prevTile?.cell.width != tile.cell.width
            || prevTile?.cell.height != tile.cell.height
            || prevTile?.symbol != tile.symbol
            || prevTile?.interval != tile.interval
            || prevTile?.rangeId != tile.rangeId
            || prevTile?.intervalButtonLabel != tile.intervalButtonLabel
            || prevTile?.isIntervalFixedBySync != tile.isIntervalFixedBySync
            || prevTile?.isSelected != tile.isSelected
            || prevTile?.canRemoveFromSet != tile.canRemoveFromSet
            || prevTile?.isFrozen != tile.isFrozen
            || prevTile?.isDelayed != tile.isDelayed
            || prevTile?.frozenStatusText != tile.frozenStatusText
            || prevTile?.isReadOnlyIndex != tile.isReadOnlyIndex
            || prevTile?.isLensPinned != tile.isLensPinned
            || prevTile?.isLensFocused != tile.isLensFocused
        if structureChanged {
            applyActionVisibility()
            needsLayout = true
            if showsCandles {
                markCandleStripsDirty()
            } else {
                needsDisplay = true
            }
            if hadCanvas != (canvas != nil) || prevTile == nil || prevTile?.renderMode != tile.renderMode {
                needsDisplay = true
            }
        } else if showsCandles {
            if prevTile?.lastText != tile.lastText
                || prevTile?.changePercentText != tile.changePercentText
                || prevTile?.tone != tile.tone
                || prevTile?.symbol != tile.symbol {
                headLeadingStripView.needsDisplay = true
            }
            if previous?.context.sessionTag != content.context.sessionTag
                || prevTile?.haltedTooltip != tile.haltedTooltip
                || prevTile?.asOfText != tile.asOfText
                || (isCompact && prevTile?.readout != tile.readout) {
                headTrailingStripView.needsDisplay = true
            }
            if showsReadoutRow && (prevTile?.readout != tile.readout || prevTile?.lacksPrice != tile.lacksPrice || prevTile?.asOfText != tile.asOfText || prevTile?.endsNow != tile.endsNow || prevTile?.messageText != tile.messageText) {
                readoutStripView.needsDisplay = true
            }
        } else {
            needsDisplay = true
        }
    }

    private func markCandleStripsDirty() {
        guard showsCandles else { return }
        headLeadingStripView.needsDisplay = true
        headTrailingStripView.needsDisplay = true
        if showsReadoutRow { readoutStripView.needsDisplay = true }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        markCandleStripsDirty()
    }

    private func remove() { onRemove?(tile) }

    /// The cross in the head over candles has the colour of the text; on the line of a small tile it is quieter.
    private static func makeRemoveButton(_ tile: ChartsGridTileViewModel, theme: KeelTheme) -> KeelIconButton {
        KeelIconButton(
            icon: .xmark,
            accessibilityTitle: tile.removeTooltip,
            sizeStyle: .compact20,
            isQuiet: tile.renderMode != .detailedCandles,
            theme: theme,
            glass: tile.renderMode == .detailedCandles ? .regular : .none
        )
    }

    private func applyTexts(force: Bool = false) {
        let intervalWord = resolvedIntervalButtonLabel
        let markWords = markTexts.map(\.0)
        let lineWords = showsCandles ? content.context.lines.map(\.label).filter { !$0.isEmpty } : []
        let frozenWord = (tile.isFrozen && !showsCandles && hasFrozenInHead) ? frozenTag.text : ""
        let key = "\(localizer.language.rawValue)|\(localizer.clock.identity)|\(tile.symbol)|\(tile.name)|\(tile.lastText)|\(tile.changePercentText)|\(intervalWord)|\(tile.removeTooltip)|\(tile.isSelected)|\(markWords.joined(separator: ","))|\(lineWords.joined(separator: ","))|\(frozenWord)"
        guard force || key != lastAppliedTextKey else { return }
        lastAppliedTextKey = key
        openButton.accessibilityTitle = localizer.string("chartsPage.openOnTradeTip")
        openButton.toolTip = openButton.accessibilityTitle
        removeButton.accessibilityTitle = tile.removeTooltip
        removeButton.toolTip = tile.removeTooltip
        setAccessibilitySelected(tile.isSelected)
        setAccessibilityLabel(
            ([tile.symbol] + (tile.name.isEmpty ? [] : [tile.name]) + [tile.lastText, tile.changePercentText, intervalWord] + markWords
                + lineWords + (frozenWord.isEmpty ? [] : [frozenWord]))
                .spokenList()
        )
    }

    private var isOnPage: Bool { tile.hostId == ChartsPageViewController.mainHostId }

    private func applyActionVisibility() {
        let isActive = (isOnPage || showsCandles) && (isPointerInside || (tile.isSelected && !showsCandles))
        openButton.isHidden = showsCandles || !isActive
        removeButton.isHidden = !isActive || (showsCandles && !tile.canRemoveFromSet)
        actionGlassPlate.isHidden = showsCandles || (openButton.isHidden && removeButton.isHidden)
        // A small line tile whose interval follows Sync shows it as plain text (`grid.css` `gr-iv.fixed`, `CHART-BAR.md` §4).
        intervalButton.isHidden = !showsCandles && tile.isIntervalFixedBySync
    }

    /// The time of the bar under the pointer; calendar bars (`D`, `W`, `M`, `Q`, `Y`) include the year when not current year and localize cleanly (`A186`).
    private func shownTime(_ readout: BarReadout) -> String {
        let idx = hoveredBar ?? pinnedBar ?? (tile.bars.isEmpty ? nil : tile.bars.count - 1)
        if let idx, tile.bars.indices.contains(idx) {
            let bar = tile.bars[idx]
            if bar.interval == .day1 || bar.interval == .week1 {
                let day = EasternWallTime(date: bar.timestamp).calendarDate
                if let todayYear = content.context.today?.year, day.year != todayYear {
                    let english = "\(day.shortLabel), \(day.year)"
                    guard localizer.language != .english else { return english }
                    return ChartDateWords(localeIdentifier: localizer.language.localeIdentifier).shown(english)
                }
            }
        }
        guard localizer.language != .english else { return readout.time }
        return ChartDateWords(localeIdentifier: localizer.language.localeIdentifier).shown(readout.time)
    }

    private func applyCrosshair() {
        guard let canvas else { return }
        let crosshair = hoveredBar == nil ? linkedBar.map { ChartCrosshairState.linkedBar(barIndex: $0) } : nil
        if canvas.model.crosshair != crosshair { canvas.model.crosshair = crosshair }
    }

    private func canvasModel() -> ChartCanvasModel {
        let range = tile.frame.fromIndex...max(tile.frame.fromIndex, tile.frame.toIndex)
        var model = ChartCanvasModel(
            bars: tile.bars,
            interval: tile.interval.barInterval,
            decimals: tile.frame.decimals,
            priceStep: tile.frame.decimals > 2 ? 0.0001 : 0.01,
            candleFillStyle: content.isHollowRising ? .hollow : .filled,
            showsSessionBands: content.extendedHours,
            sessionLabels: content.sessionLabels,
            schedule: content.context.schedule,
            // Without candles no line runs through the words that say why.
            previousClose: tile.bars.isEmpty ? nil : content.context.previousClose,
            lastPrice: content.isReplaying ? nil : content.context.lastPrice,
            lastPriceIsUp: tile.tone != .negative,
            countdownText: tile.countdownOrStatusText,
            isFrozen: tile.isFrozen,
            averages: content.averages.map(ChartAverageSpec.ma),
            showsVolume: content.showsVolume && !tile.isReadOnlyIndex,
            lines: content.context.lines.map(taggedLine),
            pinnedBar: pinnedBar.map { bar in
                ChartPinnedBar(barIndex: bar, volumeBadgeText: readoutOf(bar).map { localizer.format("trade.pinnedVolBadge", $0.volume) })
            },
            crosshair: hoveredBar == nil ? linkedBar.map { .linkedBar(barIndex: $0) } : nil,
            visibleRange: tile.bars.isEmpty ? nil : range,
            cornerNote: tile.bars.isEmpty ? nil : tile.messageText ?? (asOfFitsInMarks ? nil : tile.asOfText),
            emptyState: tile.messageText.map { ChartEmptyStateSpec(message: $0) },
            accessibilitySummary: "\(tile.symbol) \(resolvedIntervalButtonLabel)"
        )
        model.barsBefore = tile.barsBefore
        model.lacksPrice = tile.lacksPrice && !content.isReplaying
        model.lastPriceHasNoDirection = tile.tone == .neutral
        model.part = tile.viewedPart
        model.automaticCount = tile.automaticBarCount
        model.extendedHours = content.extendedHours
        model.today = content.context.today
        model.fitPricesTitle = localizer.string("chart.fitPrices")
        model.fitPricesTooltip = localizer.string("chart.tip.fitPrices")
        model.lastPriceTooltip = tile.isFrozen
            ? tile.frozenTooltip
            : tile.haltedTooltip ?? (tile.countdownOrStatusText == nil ? nil : localizer.string(tile.interval.barInterval.isIntraday ? "trade.tag.timeLeftBar" : "trade.tag.timeLeftSession"))
        return model.withDates(inLocale: localizer.language.localeIdentifier, clock: localizer.clock)
    }

    private func taggedLine(_ line: ChartTilePriceLine) -> ChartTaggedLine {
        let tone: ChartLineTone
        switch line.kind {
        case .averageCost: tone = .averageCost
        case .order: tone = line.side == .sell ? .sellOrder : .buyOrder
        case .alert: tone = .alert
        case .draft: tone = line.id == "d:stop" ? .draftStop : line.id == "d:target" ? .draftTarget : .draftEntry
        case .last: tone = .lastPrice
        case .mark: tone = .neutral
        }
        return ChartTaggedLine(
            id: line.id,
            price: line.price,
            label: line.label,
            leadingWord: line.kind == .draft || line.kind == .mark
                ? localizer.string(line.side == .sell ? "ticket.side.sell" : "ticket.side.buy") : nil,
            tone: tone,
            tagPlacement: isCompact ? .none : .automatic,
            showsBellIcon: line.hasBellIcon,
            tooltip: line.tooltip
        )
    }

    // MARK: - Places

    /// The tile itself, without the room for its outline.
    var tileRect: CGRect { bounds.insetBy(dx: Self.outset, dy: Self.outset) }

    private var headRect: CGRect {
        CGRect(
            x: tileRect.minX,
            y: tileRect.minY,
            width: tileRect.width,
            height: showsCandles ? Self.candleHeadHeight : Self.lineHeadHeight
        )
    }

    private var readoutRect: CGRect {
        CGRect(x: tileRect.minX, y: headRect.maxY, width: tileRect.width, height: showsReadoutRow ? Self.readoutHeight : 0)
    }

    var plotRect: CGRect {
        let top = showsCandles ? readoutRect.maxY : headRect.maxY
        return CGRect(x: tileRect.minX, y: top, width: tileRect.width, height: max(0, tileRect.maxY - top))
    }

    /// `rect` measured from the leading edge of the tile.
    private func placed(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(
            x: tileRect.minX + x,
            y: tileRect.minY + y,
            width: width,
            height: height
        )
    }

    private var intervalWidth: CGFloat { max(28, intervalButton.intrinsicContentSize.width) }

    private var actionPlateRect: CGRect {
        placed(x: tileRect.width - 6 - 50, y: 32, width: 50, height: 28)
    }

    private static var noteFont: NSFont { KeelTypography.systemFont(ofSize: 12, tabularDigits: true) }
    private static var noteFigureFont: NSFont { KeelTypography.figures(ofSize: 12) }

    /// The symbol, the price and the change at the head of a tile, whole: smaller where the tile has no room for them, and without
    /// the change where even that is too wide. Half a figure is a wrong figure.
    private struct HeadTexts {
        static let gap: CGFloat = 6
        private(set) var symbolFont: NSFont
        private(set) var priceFont: NSFont
        private(set) var changeFont: NSFont
        private(set) var showsChange = true
        private(set) var width: CGFloat = 0

        /// Every size uses kept system font for the symbol and kept Menlo for the price and change (`A153`).
        @MainActor
        init(tile: ChartsGridTileViewModel, isOverCandles: Bool, room: CGFloat) {
            func fonts(_ size: CGFloat) -> (NSFont, NSFont, NSFont) {
                (
                    KeelTypography.systemFont(ofSize: min(size, isOverCandles ? 12 : 13), weight: isOverCandles ? .bold : .semibold),
                    KeelTypography.figures(ofSize: size, weight: isOverCandles ? .semibold : .regular),
                    KeelTypography.figures(ofSize: min(size, 12))
                )
            }
            (symbolFont, priceFont, changeFont) = fonts(13)
            // One dash says that there is no price; a second one for its change says nothing more (`A211`).
            let change = tile.lastText == KeelFormat.emDash && tile.changePercentText == KeelFormat.emDash ? "" : tile.changePercentText
            showsChange = !change.isEmpty
            for size in [13, 12, 11] as [CGFloat] {
                (symbolFont, priceFont, changeFont) = fonts(size)
                width = Self.width([(tile.symbol, symbolFont), (tile.lastText, priceFont)] + (showsChange ? [(change, changeFont)] : []))
                if width <= room { return }
            }
            showsChange = false
            width = Self.width([(tile.symbol, symbolFont), (tile.lastText, priceFont)])
        }

        @MainActor
        func withoutChange(of tile: ChartsGridTileViewModel) -> HeadTexts {
            var head = self
            head.showsChange = false
            head.width = Self.width([(tile.symbol, symbolFont), (tile.lastText, priceFont)])
            return head
        }

        @MainActor
        private static func width(_ parts: [(String, NSFont)]) -> CGFloat {
            parts.reduce(0) { $0 + ceil(KeelTypography.measureSingleLine($1.0, font: $1.1).width) + gap }
        }
    }

    private var lineHeadBox: CGRect {
        CGRect(x: tileRect.minX + 9, y: tileRect.minY, width: tileRect.width - 15, height: Self.lineHeadHeight)
    }

    private var lineHead: HeadTexts {
        // The gap behind the last of the texts needs no room.
        let taken: CGFloat
        if !intervalButton.isHidden {
            taken = intervalWidth + HeadTexts.gap
        } else if tile.cell.width >= 260 {
            taken = ceil(KeelTypography.measureSingleLine(resolvedIntervalButtonLabel, font: KeelTypography.systemFont(ofSize: 11)).width) + 5 + HeadTexts.gap
        } else {
            taken = 0
        }
        return HeadTexts(tile: tile, isOverCandles: false, room: lineHeadBox.width - taken + HeadTexts.gap)
    }

    private var frozenTag: KeelTagModel { KeelTagModel(text: localizer.string("phrase.frozen"), tone: .warning) }

    /// In a chart window `Frozen` stands in the head of a small tile when there is room for it, else below, as on the page.
    var hasFrozenInHead: Bool {
        guard !isOnPage else { return false }
        let interval: CGFloat
        if !intervalButton.isHidden {
            interval = intervalWidth + 6
        } else if tile.cell.width >= 260 {
            interval = ceil(KeelTypography.measureSingleLine(resolvedIntervalButtonLabel, font: KeelTypography.systemFont(ofSize: 11)).width) + 13
        } else {
            interval = 0
        }
        return lineHead.width + KeelTagView.measuredSize(for: frozenTag).width + interval <= lineHeadBox.width
    }

    /// Before the interval; the button that removes the tile stands at the end.
    private var candleHead: HeadTexts {
        let taken = intervalWidth + 26 + 14
        let head = HeadTexts(tile: tile, isOverCandles: true, room: tileRect.width - taken)
        // The time and the close of a bar that is pointed at come before the change of the day (`A91`).
        guard isCompact, head.showsChange, hoveredBar ?? pinnedBar != nil, compactHeadTime(beside: head) == nil else { return head }
        return head.withoutChange(of: tile)
    }

    /// The time of the bar for the end of a small head, only where it stands whole beside the rest.
    var compactHeadTime: String? { showsCandles ? compactHeadTime(beside: candleHead) : nil }

    private func compactHeadTime(beside head: HeadTexts) -> String? {
        guard isCompact, let readout else { return nil }
        let time = shownTime(readout)
        let marksWidth = markTexts.reduce(0) { $0 + KeelTagView.measuredSize(for: KeelTagModel(text: $1.0, tone: $1.1)).width + 6 }
        let taken = head.width + intervalWidth + 6 + marksWidth + 26 + Self.noteFigureWidth(readout.close) + 6
        return tileRect.width - 14 - taken >= Self.noteWidth(time) ? time : nil
    }

    private static func noteWidth(_ text: String) -> CGFloat {
        ceil(KeelTypography.measureSingleLine(text, font: noteFont).width)
    }

    private static func noteFigureWidth(_ text: String) -> CGFloat {
        ceil(KeelTypography.measureSingleLine(text, font: noteFigureFont).width)
    }

    /// The change is written out at the head of the tile.
    var showsChange: Bool { (showsCandles ? candleHead : lineHead).showsChange }

    override func layout() {
        super.layout()
        outlineView.frame = bounds
        canvas?.frame = plotRect
        let intervalWidth = self.intervalWidth
        if showsCandles {
            let head = candleHead
            let ivFrame = placed(
                x: min(8 + head.width, max(8, tileRect.width - 6 - 26 - intervalWidth)),
                y: (Self.candleHeadHeight - Self.candleIntervalHeight) * 0.5,
                width: intervalWidth,
                height: Self.candleIntervalHeight
            )
            if intervalButton.frame != ivFrame { intervalButton.frame = ivFrame }
            let rmFrame = placed(x: tileRect.width - 6 - 22, y: (Self.candleHeadHeight - 20) * 0.5, width: 20, height: 20)
            if removeButton.frame != rmFrame { removeButton.frame = rmFrame }

            // Place the three opaque text strips strictly outside `intervalButton` and `removeButton` glass (`A138`).
            let leadMinX = floor(tileRect.minX + 8)
            let leadMaxX = floor(ivFrame.minX)
            let leadFrame = CGRect(
                x: leadMinX,
                y: floor(tileRect.minY),
                width: max(0, leadMaxX - leadMinX),
                height: ceil(Self.candleHeadHeight)
            )
            let trailMinX = ceil(ivFrame.maxX)
            let trailMaxX = floor(rmFrame.minX)
            let trailFrame = CGRect(
                x: trailMinX,
                y: floor(tileRect.minY),
                width: max(0, trailMaxX - trailMinX),
                height: ceil(Self.candleHeadHeight)
            )
            if headLeadingStripView.isHidden { headLeadingStripView.isHidden = false }
            if headLeadingStripView.frame != leadFrame {
                headLeadingStripView.frame = leadFrame
                headLeadingStripView.needsDisplay = true
            }
            if headTrailingStripView.isHidden { headTrailingStripView.isHidden = false }
            if headTrailingStripView.frame != trailFrame {
                headTrailingStripView.frame = trailFrame
                headTrailingStripView.needsDisplay = true
            }
            let nextReadoutHidden = !showsReadoutRow
            if readoutStripView.isHidden != nextReadoutHidden { readoutStripView.isHidden = nextReadoutHidden }
            if showsReadoutRow {
                let roFrame = readoutRect.integral
                if readoutStripView.frame != roFrame {
                    readoutStripView.frame = roFrame
                    readoutStripView.needsDisplay = true
                }
            }
        } else {
            if !headLeadingStripView.isHidden { headLeadingStripView.isHidden = true }
            if !headTrailingStripView.isHidden { headTrailingStripView.isHidden = true }
            if !readoutStripView.isHidden { readoutStripView.isHidden = true }
            intervalButton.frame = placed(
                x: tileRect.width - 6 - intervalWidth,
                y: (Self.lineHeadHeight - Self.lineIntervalHeight) * 0.5,
                width: intervalWidth,
                height: Self.lineIntervalHeight
            )
            let plate = actionPlateRect
            actionGlassPlate.frame = plate
            openButton.frame = CGRect(x: plate.minX + 2, y: plate.midY - 12, width: 24, height: 24)
            removeButton.frame = CGRect(x: plate.maxX - 2 - 20, y: plate.midY - 10, width: 20, height: 20)
        }
    }

    // MARK: - Pointer

    /// Where the button went down, until it is let go.
    private var press: CGPoint?
    private var isDraggingCandles = false

    /// The chart below is only looked at: a click selects the tile, and the lens and the menu belong to the tile.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview, frame.contains(point) else { return nil }
        let local = convert(point, from: superview)
        for control in [openButton, removeButton, intervalButton] as [NSView]
        where !control.isHidden && control.frame.contains(local) {
            return control
        }
        if let canvas, let control = canvas.control(at: canvas.convert(local, from: self)) { return control }
        return self
    }

    /// Follows the pointer: a tile with a line finds its own bar, the canvas of a tile with candles does it itself.
    func pointerMoved(to point: CGPoint) {
        toolTip = toolTipText(at: point)
        guard !showsCandles else { return }
        let plot = plotRect
        guard plot.contains(point), plot.width > 0, !tile.bars.isEmpty else {
            hoveredBar = nil
            return
        }
        let x = Double((point.x - plot.minX) / plot.width) * tile.frame.box.width
        let index = tile.frame.barIndex(atX: x)
        hoveredBar = tile.bars.indices.contains(index) ? index : nil
    }

    private func toolTipText(at point: CGPoint) -> String? {
        if let mark = marks.first(where: { $0.rect.contains(point) }) { return mark.toolTip }
        if let canvas, canvas.frame.contains(point) { return canvas.toolTipText(at: canvas.convert(point, from: self)) }
        guard headRect.contains(point) else { return nil }
        let symbolWidth = KeelTypography.measureSingleLine(tile.symbol, font: (showsCandles ? candleHead : lineHead).symbolFont).width
        return placed(x: 0, y: 0, width: 9 + symbolWidth + 4, height: headRect.height).contains(point) ? tile.name : nil
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onOpen?(tile)
        } else if event.clickCount == 1 {
            press = convert(event.locationInWindow, from: nil)
            onSelect?(tile)
        }
    }

    /// A click on the candles pins the bar under the pointer, or lets the pinned one go (`chart.js` `click`).
    func pinBar(at point: CGPoint) {
        guard onChartMenu != nil, let canvas, plotRect.contains(point) else { return }
        canvas.simulateHover(at: canvas.convert(point, from: self))
        guard let hoveredBar, tile.bars.indices.contains(hoveredBar) else { return }
        pinnedMoment = pinnedBar == hoveredBar ? nil : tile.bars[hoveredBar].timestamp
    }

    // MARK: - Zoom

    /// The menu of the candles zooms by the same steps as the chart of the Trade page.
    func canZoom(isIn: Bool) -> Bool {
        canvas?.canZoomStep(isIn: isIn) ?? false
    }

    /// The latest bars stay where they are.
    func zoom(isIn: Bool) {
        guard let canvas, canZoom(isIn: isIn) else { return }
        canvas.zoomStep(isIn: isIn)
    }

    /// The tile takes the pointer for its canvas, so it hands on what moves the candles.
    override func scrollWheel(with event: NSEvent) {
        guard let canvas else { return super.scrollWheel(with: event) }
        canvas.scrollWheel(with: event)
    }

    /// A press on the candles that moves drags them, as on the chart of Trade; one that does not move pins the bar when it is let go.
    override func mouseDragged(with event: NSEvent) {
        guard let canvas, let press else { return super.mouseDragged(with: event) }
        let point = convert(event.locationInWindow, from: nil)
        if !isDraggingCandles {
            guard hypot(point.x - press.x, point.y - press.y) >= 5 else { return }
            isDraggingCandles = canvas.beginMoving(at: canvas.convert(press, from: self))
            guard isDraggingCandles else { return self.press = nil }
        }
        canvas.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        defer { (press, isDraggingCandles) = (nil, false) }
        if isDraggingCandles {
            canvas?.mouseUp(with: event)
        } else if let press {
            pinBar(at: press)
        } else {
            super.mouseUp(with: event)
        }
    }

    override func magnify(with event: NSEvent) {
        guard let canvas else { return super.magnify(with: event) }
        canvas.magnify(with: event)
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let rect = CGRect(x: point.x, y: point.y, width: 1, height: 1)
        if let onChartMenu, let canvas, plotRect.contains(point), !tile.bars.isEmpty {
            var alertPrice = 0.0
            canvas.onRightClick = { alertPrice = $0.alertSnappedPrice }
            canvas.rightMouseDown(with: event)
            canvas.onRightClick = nil
            onChartMenu(tile, alertPrice, rect)
        } else {
            onMenu?(tile, rect)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect?(tile)
        return true
    }

    override func accessibilityChildren() -> [Any]? {
        ([openButton, removeButton, intervalButton] as [NSView]).filter { !$0.isHidden }
    }

    // MARK: - Drawing

    private struct Mark {
        let model: KeelTagModel
        let toolTip: String
        let rect: CGRect
    }

    /// `Delayed`, `Index` and `Frozen`, below the head of a small tile and in the head of a tile with candles.
    private var markTexts: [(String, KeelTagTone, String)] {
        let texts = markTextsWithoutTime
        guard let asOf = tile.asOfText, asOfFitsInMarks else { return texts }
        return texts + [(asOf, .neutral, tile.frozenTooltip)]
    }

    /// Whether the time of an old price stands whole behind the other marks; where it does not, it stands in the corner of the candles.
    private var asOfFitsInMarks: Bool {
        guard let asOf = tile.asOfText else { return false }
        let gap: CGFloat = showsCandles ? 6 : 4
        let marksWidth = (markTextsWithoutTime.map(\.0) + [asOf]).reduce(CGFloat(0)) {
            $0 + KeelTagView.measuredSize(for: KeelTagModel(text: $1, tone: .neutral)).width + gap
        }
        guard showsCandles else { return 8 + marksWidth + 4 <= tileRect.width }
        let head = HeadTexts(tile: tile, isOverCandles: true, room: .greatestFiniteMagnitude)
        return 8 + head.width + intervalWidth + gap + marksWidth + 26 <= tileRect.width
    }

    private var markTextsWithoutTime: [(String, KeelTagTone, String)] {
        var texts: [(String, KeelTagTone, String)] = []
        if let halted = tile.haltedTooltip { texts.append((localizer.string("trade.halted"), .danger, halted)) }
        if showsCandles {
            if let session = content.context.sessionTag { texts.append((session, .info, "")) }
            if tile.isFrozen { texts.append((localizer.string("phrase.frozen"), .warning, tile.frozenTooltip)) }
            if tile.isDelayed { texts.append((localizer.string("phrase.delayed"), .warning, localizer.string("chartsPage.delayedTip"))) }
        } else if isOnPage {
            if tile.isDelayed { texts.append((localizer.string("phrase.delayed"), .neutral, localizer.string("chartsPage.delayedTip"))) }
            if tile.isReadOnlyIndex { texts.append((localizer.string("chartsPage.index"), .neutral, localizer.string("chartsPage.indexTip"))) }
            if tile.isFrozen { texts.append((localizer.string("phrase.frozen"), .warning, tile.frozenTooltip)) }
        } else if tile.isFrozen, !hasFrozenInHead {
            texts.append((localizer.string("phrase.frozen"), .warning, tile.frozenTooltip))
        }
        return texts
    }

    private var marks: [Mark] {
        let gap: CGFloat = showsCandles ? 6 : 4
        var x: CGFloat = showsCandles ? 8 + candleHead.width + intervalWidth + gap : 8
        return markTexts.map { text, tone, toolTip in
            let model = KeelTagModel(text: text, tone: tone)
            let size = KeelTagView.measuredSize(for: model)
            defer { x += size.width + gap }
            return Mark(
                model: model,
                toolTip: toolTip,
                rect: placed(x: x, y: showsCandles ? (Self.candleHeadHeight - size.height) * 0.5 : 32, width: size.width, height: size.height)
            )
        }
    }

    override var ground: NSColor { .clear }

    override var paintedParts: [CGRect] {
        // Candle tiles paint their static rounded ground in `tileGroundLayer` and dynamic header/readout text in
        // dedicated strip subviews clear of `intervalButton`/`removeButton` glass (`A138`).
        showsCandles ? [] : [tileRect]
    }

    override func updateLayer() {
        super.updateLayer()
        guard let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tileGroundLayer.isHidden = !showsCandles
        if showsCandles {
            if tileGroundLayer.superlayer !== layer {
                tileGroundLayer.zPosition = -2
                layer.addSublayer(tileGroundLayer)
            }
            effectiveAppearance.performAsCurrentDrawingAppearance {
                tileGroundLayer.frame = tileRect
                tileGroundLayer.cornerRadius = 8
                tileGroundLayer.backgroundColor = theme.background.cgColor
            }
        }
        CATransaction.commit()
    }

    override func draw(_ dirtyRect: NSRect) {
        if showsCandles {
            KeelDrawing.fillRoundedRect(tileRect, radius: 8, color: theme.background)
        }
        super.draw(dirtyRect)
    }

    override func paint(_ dirtyRect: CGRect) {
        guard !showsCandles else { return }
        KeelDrawing.fillRoundedRect(tileRect, radius: 8, color: theme.panel)
        drawLineTile()
    }

    private var changeColor: NSColor {
        switch tile.tone {
        case .negative: theme.fall
        case .neutral: theme.muted
        default: theme.rise
        }
    }

    private func drawLineTile() {
        let plot = plotRect
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: tileRect, xRadius: 8, yRadius: 8).addClip()
        // Without candles the line of the close before would only run through the words.
        if !tile.bars.isEmpty || tile.messageText == nil {
            MiniLineDrawing(
                frame: tile.frame,
                isRising: tile.lineTone != .negative,
                isNeutral: tile.lineTone == .neutral,
                lineWidth: 1.4,
                showsArea: true,
                baseDash: [3, 3],
                baseColor: theme.muted.withAlphaComponent(0.6),
                crosshairBar: linkedBar,
                alpha: tile.isFrozen ? 0.55 : 1
            ).draw(in: plot, theme: theme)
        }
        if let message = tile.messageText {
            // Candles that end in the past keep their note at the foot, as in the larger charts.
            KeelTypography.drawSingleLine(
                message,
                in: CGRect(x: plot.minX + 9, y: tile.bars.isEmpty ? plot.midY - 8 : plot.maxY - 20, width: max(0, plot.width - 18), height: 16),
                font: Self.noteFont,
                color: tile.bars.isEmpty ? theme.muted : theme.text,
                alignment: tile.bars.isEmpty ? .center : .left
            )
        }
        NSGraphicsContext.restoreGraphicsState()

        let head = lineHead
        var row = TileRow(box: lineHeadBox, theme: theme)
        if !intervalButton.isHidden {
            row.skipTrailing(intervalButton.frame.width + 6)
        } else if tile.cell.width >= 260 {
            row.trailing(resolvedIntervalButtonLabel, font: KeelTypography.systemFont(ofSize: 11), color: theme.muted, inset: 5)
        }
        row.leading(tile.symbol, font: head.symbolFont, color: theme.text)
        row.leading(
            tile.lastText,
            font: head.priceFont,
            color: theme.text.withAlphaComponent(tile.isFrozen ? 0.55 : 1)
        )
        if head.showsChange { row.leading(tile.changePercentText, font: head.changeFont, color: changeColor) }
        if tile.isFrozen, hasFrozenInHead { row.tag(frozenTag) }

        for mark in marks { KeelTagView.draw(model: mark.model, in: mark.rect, theme: theme) }
    }

    private func drawCandleHeadLeading() {
        let head = candleHead
        let box = CGRect(x: tileRect.minX + 8, y: tileRect.minY, width: tileRect.width - 14, height: Self.candleHeadHeight)
        var row = TileRow(box: box, theme: theme)
        row.leading(tile.symbol, font: head.symbolFont, color: theme.text)
        row.leading(
            tile.lastText,
            font: head.priceFont,
            color: theme.text.withAlphaComponent(tile.isFrozen ? 0.55 : 1)
        )
        if head.showsChange { row.leading(tile.changePercentText, font: head.changeFont, color: changeColor) }
    }

    private func drawCandleHeadTrailing() {
        let head = candleHead
        let box = CGRect(x: tileRect.minX + 8, y: tileRect.minY, width: tileRect.width - 14, height: Self.candleHeadHeight)
        var row = TileRow(box: box, theme: theme)
        row.skipLeading(head.width + intervalButton.frame.width + 6)
        for mark in marks where mark.rect.maxX < tileRect.maxX - 26 && mark.rect.minX > tileRect.minX {
            KeelTagView.draw(model: mark.model, in: mark.rect, theme: theme)
            row.skipLeading(mark.rect.width + 6)
        }
        if isCompact, let readout {
            row.skipTrailing(20 + 6)
            if row.room >= Self.noteFigureWidth(readout.close) { row.trailing(readout.close, font: Self.noteFigureFont, color: theme.text) }
            if let time = compactHeadTime(beside: head) { row.trailing(time, font: Self.noteFont, color: theme.muted) }
        }
    }

    /// `1:50 PM  O 184.94  H 185.06  L 184.30  C 184.35  −0.59 (−0.32%)  Vol 804.8K  Latest`, as far as it fits.
    /// Words are 11 pt system font and figures 11 pt Menlo; any part of `O H L C Vol` without room is left out whole, never cut (`A153`).
    private func drawReadoutRow() {
        guard let readout else { return }
        let wordFont = KeelTypography.systemFont(ofSize: 11, tabularDigits: false)
        let figureFont = KeelTypography.figures(ofSize: 11)
        let box = CGRect(x: readoutRect.minX + 10, y: readoutRect.minY, width: readoutRect.width - 12, height: readoutRect.height)
        var row = TileRow(box: box, theme: theme)
        let isGoodNews = SemanticValueTone.forChange(Double(readout.direction), ofSymbol: tile.symbol) == .positive
        let toneColor = readout.direction == 0 ? theme.muted : (isGoodNews ? theme.rise : theme.fall)
        let parts: [[(String, NSFont, NSColor)]] = [
            [(shownTime(readout), wordFont, theme.muted)],
            [(localizer.string("chart.letter.open"), wordFont, theme.muted), (readout.open, figureFont, theme.text)],
            [(localizer.string("chart.letter.high"), wordFont, theme.muted), (readout.high, figureFont, theme.text)],
            [(localizer.string("chart.letter.low"), wordFont, theme.muted), (readout.low, figureFont, theme.text)],
            [(localizer.string("chart.letter.close"), wordFont, theme.muted), (readout.close, figureFont, theme.text)],
            [(readout.changeSummary, figureFont, toneColor)],
            [(localizer.string("trade.volLabel"), wordFont, theme.muted), (readout.volume, figureFont, theme.text)]
        ]
        for part in parts {
            let width = part.enumerated().reduce(CGFloat(0)) { total, item in
                let w = ceil(KeelTypography.measureSingleLine(item.element.0, font: item.element.1).width)
                return total + w + (item.offset == part.count - 1 ? 0 : 3)
            }
            guard row.room >= width else { return }
            for (index, piece) in part.enumerated() {
                row.leading(piece.0, font: piece.1, color: piece.2, gap: index == part.count - 1 ? 7 : 3)
            }
        }
        // While the newest candles are missing, the last one there is not the latest (`A82`).
        // Nor is it without a price of now, and beside an old one (`A211`).
        let isLatest = tile.messageText == nil && tile.endsNow && !tile.isFrozen && !tile.lacksPrice && tile.asOfText == nil
        if hoveredBar == nil, pinnedBar != nil || isLatest {
            let tag = pinnedBar == nil
                ? KeelTagModel(text: localizer.string("trade.latest"), tone: .neutral)
                : KeelTagModel(text: localizer.string("trade.pinned"), tone: .info)
            if row.room >= KeelTagView.measuredSize(for: tag).width { row.tag(tag) }
        }
    }
}

/// The hairline around a tile, or the thicker line around the selected one; above the chart, which has square corners.
@MainActor
private final class ChartTileOutlineView: KeelFlippedView {
    private let borderLayer = CALayer()

    var isSelected = false {
        didSet { needsDisplay = true }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var wantsUpdateLayer: Bool { NSGraphicsContext.current == nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { needsDisplay = true }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func updateLayer() {
        guard let layer else { return }
        let width: CGFloat = isSelected ? 2 : 0.5
        let outer = bounds.insetBy(dx: ChartTileView.outset - width, dy: ChartTileView.outset - width)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.contents = nil
        if borderLayer.superlayer !== layer { layer.addSublayer(borderLayer) }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            borderLayer.frame = outer
            borderLayer.cornerRadius = 8 + width
            borderLayer.borderWidth = width
            borderLayer.borderColor = (isSelected ? theme.tint : theme.line).cgColor
        }
        CATransaction.commit()
    }

    override func draw(_ dirtyRect: NSRect) {
        let width: CGFloat = isSelected ? 2 : 0.5
        let outer = bounds.insetBy(dx: ChartTileView.outset - width, dy: ChartTileView.outset - width)
        KeelDrawing.strokeRoundedRect(
            outer,
            radius: 8 + width,
            lineWidth: width,
            color: isSelected ? theme.tint : theme.line
        )
    }
}

/// Opaque strip view that paints a candle tile's dynamic header or readout text clear of its Liquid Glass buttons (`A138`).
@MainActor
private final class ChartTileStripView: KeelFlippedView {
    var onDraw: ((CGRect) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var isOpaque: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { onDraw?(dirtyRect) }
}
