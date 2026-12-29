import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// `Gallery` of the `Trade` page (`⌥⌘2`): the list on show as tiles with the line of the day (`Q-Peek.src.html`
/// `PK.gallery`). A click selects, the arrow keys walk over the tiles, a double click or Return opens the symbol on Trade.
@MainActor
public final class TradeGalleryView: KeelGroundView, KeelThemeable {
    public static let tileMenuId = "tradeGallery.tile"
    public static let tileSize = CGSize(width: 242, height: 150)
    public static let tileGap: CGFloat = 14
    static let headHeight: CGFloat = 38
    static let chartSize = CGSize(width: 218, height: 88)

    public let store: KeelStore

    public var theme: KeelTheme {
        didSet {
            tilesView.theme = theme
            tileMenu.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public private(set) var viewModel: TradeGalleryViewModel

    let tilesView: TradeGalleryTilesView
    let tileMenu: PageMenuOverlayView
    private let scrollView = KeelScrollView()
    private var observerToken: UUID?
    private var isSyncing = false

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        self.viewModel = store.tradeGalleryViewModelImmediate()
        self.tilesView = TradeGalleryTilesView(localizer: store.localizer, theme: theme)
        self.tileMenu = PageMenuOverlayView(theme: theme)
        super.init(frame: .zero)

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.documentView = tilesView
        addSubview(scrollView)
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(tilesScrolled),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )

        tilesView.onSelect = { [weak self] tile in self?.select(tile) }
        tilesView.onOpen = { [weak self] tile in self?.open(tile) }
        tilesView.onMenu = { [weak self] tile, rect in self?.openTileMenu(of: tile, at: rect) }
        tilesView.isPreviewOpen = { [weak self] in self?.store.overlays.isPeekOpen ?? false }
        tilesView.onAppear = { [weak self] in self?.tilesAppeared() }
        tilesView.onWalk = { [weak self] direction in self?.walk(direction) }
        tileMenu.onDismiss = { [weak self] in self?.store.closePopover() }
        tileMenu.onSelect = { [weak self] id in self?.runMenuItem(id) }

        observerToken = store.addObserver(isVisible: { [weak self, weak store] in
            guard let store, !store.isLocked else { return false }
            let onShow = store.navigation.page == .trade
                && store.navigation.tradeSubView == .chart
                && store.navigation.tradeDisplayMode == .gallery
            return onShow || (self?.tileMenu.superview != nil)
        }) { [weak self] in self?.syncFromStore() }
        syncFromStore()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// Tiles in one row at the present width.
    public var columnsCount: Int { tilesView.columnsCount }

    // MARK: - Store

    private var isOnShow: Bool {
        store.navigation.page == .trade
            && store.navigation.tradeSubView == .chart
            && store.navigation.tradeDisplayMode == .gallery
    }

    public func syncFromStore() {
        guard !isSyncing else { return }
        if !isOnShow || store.isLocked { store.setTradeGalleryVisible(symbols: []) }
        guard isOnShow || tileMenu.superview != nil else { return }
        isSyncing = true
        defer { isSyncing = false }
        viewModel = store.tradeGalleryViewModelImmediate()
        let held = store.effectivePositions.filter { $0.quantity != 0 }
        tilesView.localizer = store.localizer
        tilesView.tiles = viewModel.tiles.map { tile in
            TradeGalleryTilesView.Tile(
                model: tile,
                isHeld: held.contains { $0.contract.symbol == tile.symbol },
                heldShares: held.first { $0.contract.symbol == tile.symbol && $0.contract.kind != .option }?.quantity,
                frame: store.tradeGalleryTileFrame(
                    symbol: tile.symbol,
                    width: Double(Self.chartSize.width),
                    height: Double(Self.chartSize.height - 4)
                )
            )
        }
        tilesView.emptyMessage = viewModel.emptyMessage
        needTilesInSight()
        needsLayout = true
        needsDisplay = true
    }

    @objc private func tilesScrolled(_ notification: Notification) {
        needTilesInSight()
    }

    /// Only the tiles that can be seen ask for their quote and their line; scrolling brings the others.
    private func needTilesInSight() {
        guard isOnShow, !store.isLocked, bounds.width > 0 else { return }
        let visible = tilesView.visibleRect
        let symbols = tilesView.tiles.indices
            .filter { tilesView.frame(ofTile: $0).intersects(visible) }
            .map { tilesView.tiles[$0].model.symbol }
        store.setTradeGalleryVisible(symbols: symbols)
    }

    private func select(_ tile: TradeGalleryTileViewModel) {
        store.setSelection(tile.isReadOnlyIndex ? .index(tile.symbol) : .symbol(tile.symbol))
    }

    private func open(_ tile: TradeGalleryTileViewModel) {
        select(tile)
        store.keyAnswers.answer { [weak self] in
            _ = await self?.store.activateSelectedTradeGalleryTile()
        }
    }

    private func walk(_ direction: GridNavigationDirection) {
        let columns = columnsCount
        store.keyAnswers.answer { [weak self] in
            guard let self, await self.store.walkTradeGallery(direction: direction, columnsCount: columns) else { return }
            self.tilesView.scrollToSelection()
        }
    }

    // MARK: - Tile Menu

    private func openTileMenu(of tile: TradeGalleryTileViewModel, at rect: CGRect) {
        select(tile)
        store.togglePopover(
            Self.tileMenuId,
            anchor: PageOverlaySupport.anchor(for: rect, of: tilesView),
            argument: tile.symbol
        )
    }

    /// The commands for one symbol; an index can only be looked at, its other commands say why.
    func tileMenuRows(forSymbol symbol: String) -> [KeelMenuView.Row] {
        guard let tile = viewModel.tiles.first(where: { $0.symbol == symbol }) else { return [] }
        let loc = store.localizer
        let phrases = store.phraseBook
        let gate = store.currentTradeGate(forSymbol: symbol)
        let isIndex = tile.isReadOnlyIndex
        let tradeReason = isIndex ? phrases.indexNotTradable : (gate.isAllowed ? nil : gate.reason)
        return [
            .item(.init(id: "look", title: loc.string("portfolio.menu.quickLook"), shortcutText: loc.string("shortcuts.key.space"))),
            .separator,
            .item(.init(id: "open", title: loc.format("portfolio.menu.openSymbolOnTrade", symbol))),
            .separator,
            .item(.init(id: "buy", title: loc.string("tradeGallery.buy"), isEnabled: tradeReason == nil, disabledReason: tradeReason)),
            .item(.init(id: "sell", title: loc.string("tradeGallery.sell"), isEnabled: tradeReason == nil, disabledReason: tradeReason)),
            .item(.init(
                id: "chain",
                title: loc.string("menu.item.optionChain"),
                isEnabled: !isIndex,
                disabledReason: isIndex ? phrases.indexNotTradable : nil
            )),
            .separator,
            .item(.init(
                id: "alert",
                title: loc.string("menu.item.addAlert"),
                isEnabled: !isIndex,
                disabledReason: isIndex ? phrases.indexNoAlerts : nil
            ))
        ]
    }

    func runMenuItem(_ id: String) {
        guard let popover = store.overlays.popover, popover.id == Self.tileMenuId,
              let symbol = popover.argument,
              let tile = viewModel.tiles.first(where: { $0.symbol == symbol }) else { return }
        store.closePopover()
        switch id {
        case "look": store.toggleQuickLook()
        case "open": open(tile)
        case "buy": store.openOrderTicket(symbol: symbol, side: .buy)
        case "sell": store.openOrderTicket(symbol: symbol, side: .sell)
        case "chain":
            Task { @MainActor [weak self] in
                await self?.store.selectSymbol(symbol, page: .trade, tradeSubView: .optionChain)
            }
        case "alert": store.openAlertWindow(.symbol(symbol))
        default: break
        }
    }

    // MARK: - Layout and Drawing

    override public func layout() {
        super.layout()
        let top = Self.headHeight
        scrollView.frame = CGRect(x: 14, y: top, width: max(0, bounds.width - 28), height: max(0, bounds.height - top))
        scrollView.fitDocument { self.tilesView.height(forWidth: $0) }
        needTilesInSight()
        placeTileMenu()
    }

    private func placeTileMenu() {
        guard isOnShow, let popover = store.overlays.popover, popover.id == Self.tileMenuId,
              let symbol = popover.argument, let anchor = PageOverlaySupport.rect(of: popover.anchor) else {
            tileMenu.hide()
            return
        }
        tileMenu.show(rows: tileMenuRows(forSymbol: symbol), at: anchor, in: PageOverlaySupport.rootView(of: self))
    }

    /// The footer says that Return opens a tile: it does so without a click before (`A102`).
    private func tilesAppeared() {
        if store.isLocked || window?.firstResponder is NSText || window?.attachedSheet != nil || store.overlays.popover != nil {
            PageOverlaySupport.offerKeyboard(to: tilesView)
        } else {
            tilesView.takeKeyboard()
        }
    }

    override public var ground: NSColor { theme.background }
    override public var paintedParts: [CGRect] { [CGRect(x: 0, y: 0, width: bounds.width, height: Self.headHeight)] }

    override public func paint(_ dirtyRect: CGRect) {
        let place = PageLeadingLayout(width: bounds.width)
        let titleFont = KeelTypography.systemFont(ofSize: 13, weight: .bold)
        let countFont = KeelTypography.systemFont(ofSize: 13)
        let noteFont = KeelTypography.font(.callout)
        let titleWidth = KeelTypography.measureSingleLine(viewModel.listTitle, font: titleFont).width
        place.draw(
            viewModel.listTitle,
            in: CGRect(x: 24, y: 0, width: titleWidth, height: Self.headHeight),
            font: titleFont,
            color: theme.text
        )
        let countWidth = KeelTypography.measureSingleLine(viewModel.symbolCountText, font: countFont).width
        place.draw(
            viewModel.symbolCountText,
            in: CGRect(x: 24 + titleWidth + 8, y: 0, width: countWidth, height: Self.headHeight),
            font: countFont,
            color: theme.muted
        )
        let noteX = 24 + titleWidth + 8 + countWidth + 16
        place.draw(
            viewModel.footerNote,
            in: CGRect(x: noteX, y: 0, width: max(0, bounds.width - 24 - noteX), height: Self.headHeight),
            font: noteFont,
            color: theme.muted,
            atEnd: true
        )
    }
}

/// The tiles themselves, in rows of as many as fit.
@MainActor
final class TradeGalleryTilesView: KeelFlippedView, KeelThemeable {
    struct Tile {
        let model: TradeGalleryTileViewModel
        /// True for a position in the shares or in an option on them.
        let isHeld: Bool
        /// Shares held, negative for a short position; nil when none are.
        let heldShares: Decimal?
        let frame: ChartFrame
    }

    var tiles: [Tile] = [] {
        didSet { needsDisplay = true }
    }

    var emptyMessage: String? {
        didSet { needsDisplay = true }
    }

    var localizer: Localizer {
        didSet { setAccessibilityLabel(localizer.string("tradeGallery.tiles")) }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onSelect: ((TradeGalleryTileViewModel) -> Void)?
    var onOpen: ((TradeGalleryTileViewModel) -> Void)?
    var onMenu: ((_ tile: TradeGalleryTileViewModel, _ rect: CGRect) -> Void)?
    var onAppear: (() -> Void)?
    var onWalk: ((GridNavigationDirection) -> Void)?

    private static let inset: CGFloat = 2

    init(localizer: Localizer, theme: KeelTheme) {
        self.localizer = localizer
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
        setAccessibilityLabel(localizer.string("tradeGallery.tiles"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    // MARK: - Places

    var columnsCount: Int { columns(forWidth: bounds.width) }

    private func columns(forWidth width: CGFloat) -> Int {
        let pitch = TradeGalleryView.tileSize.width + TradeGalleryView.tileGap
        return max(1, Int(floor((width - 2 * Self.inset + TradeGalleryView.tileGap) / pitch)))
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        let rows = (tiles.count + columns(forWidth: width) - 1) / columns(forWidth: width)
        return Self.inset + CGFloat(rows) * (TradeGalleryView.tileSize.height + TradeGalleryView.tileGap)
    }

    func frame(ofTile index: Int) -> CGRect {
        let size = TradeGalleryView.tileSize
        let columns = columnsCount
        let x = Self.inset + CGFloat(index % columns) * (size.width + TradeGalleryView.tileGap)
        let y = Self.inset + CGFloat(index / columns) * (size.height + TradeGalleryView.tileGap)
        return PageLeadingLayout(width: bounds.width).rect(x: x, y: y, width: size.width, height: size.height)
    }

    private func tile(at point: CGPoint) -> TradeGalleryTileViewModel? {
        tiles.indices.first { frame(ofTile: $0).contains(point) }.map { tiles[$0].model }
    }

    func scrollToSelection() {
        guard let index = tiles.firstIndex(where: \.model.isSelected) else { return }
        scrollToVisible(frame(ofTile: index).insetBy(dx: -2, dy: -8))
    }

    // MARK: - Pointer and Keys

    override var acceptsFirstResponder: Bool { true }

    /// Here and not in the gallery: AppKit tells the gallery first, and its tiles still count as hidden then and get no keyboard.
    override func viewDidUnhide() {
        super.viewDidUnhide()
        onAppear?()
    }

    override func mouseDown(with event: NSEvent) {
        takeKeyboard()
        guard let hit = tile(at: convert(event.locationInWindow, from: nil)) else { return }
        if event.clickCount == 2 {
            onOpen?(hit)
        } else {
            onSelect?(hit)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let hit = tile(at: point) else { return }
        onMenu?(hit, CGRect(x: point.x, y: point.y, width: 1, height: 1))
    }

    /// While the preview is open, Return belongs to it.
    var isPreviewOpen: (() -> Bool)?

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: onWalk?(.left)
        case 124: onWalk?(.right)
        case 126: onWalk?(.up)
        case 125: onWalk?(.down)
        case 36 where isPreviewOpen?() != true, 76 where isPreviewOpen?() != true:
            if let selected = tiles.first(where: \.model.isSelected) {
                onOpen?(selected.model)
            }
        default: super.keyDown(with: event)
        }
    }

    override func accessibilityChildren() -> [Any]? {
        tiles.enumerated().map { index, tile in
            let select: @MainActor () -> Void = { [weak self] in self?.onSelect?(tile.model) }
            return PageAccessibilityElement.make(
                label: accessibilityText(of: tile),
                rect: frame(ofTile: index),
                in: self,
                isSelected: tile.model.isSelected,
                onPress: select
            )
        }
    }

    private func accessibilityText(of tile: Tile) -> String {
        let model = tile.model
        var parts = [model.symbol, model.name, model.lastText, model.changePercentText]
        if let held = tile.heldShares {
            parts.append(localizer.format("tradeGallery.held", KeelFormat.quantity(held)))
        }
        if model.activeAlertCount > 0 {
            parts.append(localizer.string("tradeGallery.alertSet"))
        }
        if model.isFrozen {
            parts.append(model.frozenHelp ?? localizer.string("phrase.frozen"))
        }
        if let halted = model.haltedHelp { parts.append(halted) }
        if model.isDelayed { parts.append(localizer.string("phrase.delayed")) }
        if let message = model.chartMessage { parts.append(message) }
        return parts.spokenList()
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        if let emptyMessage {
            PageLeadingLayout(width: bounds.width).draw(
                emptyMessage,
                in: CGRect(x: 6, y: 24, width: bounds.width - 12, height: 20),
                font: KeelTypography.font(.body),
                color: theme.muted
            )
            return
        }
        for (index, tile) in tiles.enumerated() {
            let box = frame(ofTile: index)
            if box.insetBy(dx: -2, dy: -2).intersects(dirtyRect) {
                draw(tile, in: box)
            }
        }
    }

    private func draw(_ tile: Tile, in box: CGRect) {
        let model = tile.model
        KeelDrawing.fillRoundedRect(box, radius: 10, color: theme.panel)
        if model.isSelected {
            KeelDrawing.strokeRoundedRect(box.insetBy(dx: -1, dy: -1), radius: 11, lineWidth: 2, color: theme.tint)
        } else {
            // A hairline round the tile, outside of it.
            KeelDrawing.strokeRoundedRect(box.insetBy(dx: -0.25, dy: -0.25), radius: 10.25, lineWidth: 0.5, color: theme.line)
        }

        let inner = box.insetBy(dx: 12, dy: 0)
        let alpha: CGFloat = model.isFrozen ? 0.55 : 1
        let top = TileRow(box: CGRect(x: inner.minX, y: box.minY + 9, width: inner.width, height: 18), theme: theme)
        let isGoodNews = model.tone != .negative
        // A rising VIX is red: the color tells what it means, the arrow where it goes.
        let isRising = isGoodNews != Contract.risesWithFear(model.symbol)
        let isKnown = model.tone != .neutral
        let changeColor = (isKnown ? (isGoodNews ? theme.rise : theme.fall) : theme.muted).withAlphaComponent(alpha)

        var row = top
        let figureFont = KeelTypography.figures(ofSize: 13)
        row.trailing(
            model.changePercentText,
            font: figureFont,
            color: changeColor,
            gap: isKnown ? 2 : 6
        )
        if isKnown {
            row.trailing(
                isRising ? "\u{25B2}" : "\u{25BC}",
                font: KeelTypography.systemFont(ofSize: 11, tabularDigits: false),
                color: changeColor,
                gap: 6
            )
        }
        row.trailing(
            model.lastText,
            font: figureFont,
            color: theme.text.withAlphaComponent(alpha),
            gap: 6
        )
        if tile.isHeld {
            row.dot(diameter: 6, color: theme.muted)
        }
        let tag = KeelTagModel(text: localizer.string("phrase.frozen"), tone: .warning)
        let marksWidth = (model.activeAlertCount > 0 ? 19 : 0) + (model.isFrozen ? KeelTagView.measuredSize(for: tag).width + 6 : 0)
        row.leading(model.symbol, font: KeelTypography.systemFont(ofSize: 13, weight: .bold), color: theme.text, reserving: marksWidth)
        if model.activeAlertCount > 0 {
            row.icon(.bell, size: 13, color: theme.muted)
        }
        if model.isFrozen {
            row.tag(tag)
        }

        var sub = TileRow(box: CGRect(x: inner.minX, y: box.minY + 27, width: inner.width, height: 16), theme: theme)
        let subFont = KeelTypography.systemFont(ofSize: 12, tabularDigits: true)
        if let held = tile.heldShares {
            sub.trailing(localizer.format("tradeGallery.held", KeelFormat.quantity(held)), font: subFont, color: theme.muted, gap: 6)
        }
        // Before the name, which gives way to it: the symbol above stays whole (A122).
        if model.haltedHelp != nil { sub.tag(KeelTagModel(text: localizer.string("trade.halted"), tone: .danger)) }
        if model.isDelayed { sub.tag(KeelTagModel(text: localizer.string("phrase.delayed"), tone: .warning)) }
        sub.leading(model.name, font: subFont, color: theme.muted)

        let chart = CGRect(x: inner.minX, y: box.minY + 50, width: inner.width, height: TradeGalleryView.chartSize.height - 4)
        if let message = model.chartMessage {
            EmptyTileMessage.draw(message, in: chart, theme: theme)
        } else {
            MiniLineDrawing(
                frame: tile.frame, isRising: model.lineTone != .negative, isNeutral: model.lineTone == .neutral, alpha: alpha
            ).draw(in: chart, theme: theme)
        }
    }
}
