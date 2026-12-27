import AppKit
import KeelCore
import KeelUI

/// One set of charts in a window of its own (`Pop Out`, `FEATURE-SPEC.md` §5, `grid.html` `gr-out`): 640 × 460, with
/// `Keep on Top` and `Back to Main Window`. Every set can have one; as on the page up to four symbols are candles, and lines
/// where a cell has no room for them (`A91`).
@MainActor
public final class ChartPopoutWindowController: NSWindowController, NSWindowDelegate {
    public let setId: String

    /// The person closed the window.
    var onClose: ((String) -> Void)?
    var onMove: ((_ setId: String, _ frame: NSRect) -> Void)?
    /// The window was minimized or covered, or can be seen again.
    var onSeen: ((_ setId: String, _ isSeen: Bool) -> Void)?
    var onMiniaturize: ((String) -> Void)?
    /// Returns `true` when the lock suppresses deminiaturize (ordering the window back out).
    var onDeminiaturize: ((String) -> Bool)?
    private var isClosingFromStore = false

    /// `frame` in screen coordinates.
    init(setId: String, pane: ChartPopoutContentView, frame: NSRect) {
        self.setId = setId
        let window = ChartsWindow(
            contentRect: frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        WindowHeadChrome.attachEmptyUnifiedToolbar(to: window, kind: "chart")
        window.backgroundColor = KeelTheme.default.background  // before the first drawing
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 320, height: 240)
        window.contentView = pane
        window.initialFirstResponder = pane.gridView
        KeelKeyboard.of(window).home = { [weak pane] in pane?.gridView }
        pane.gridView.takeKeyboard()
        window.setFrame(frame, display: false)
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// Where a window opens: at `wanted`, moved and if need be made smaller until it lies in the visible frame of the
    /// screen it is mostly on. A place on no screen (one was unplugged) goes to `home`, the main window's screen.
    static func placement(of wanted: NSRect, visibleFrames: [NSRect], home: NSRect) -> NSRect {
        func area(_ rect: NSRect) -> CGFloat { rect.isNull ? 0 : rect.width * rect.height }
        let best = visibleFrames.max { area($0.intersection(wanted)) < area($1.intersection(wanted)) }
        let screen = best.flatMap { area($0.intersection(wanted)) > 0 ? $0 : nil } ?? home
        let size = NSSize(width: min(wanted.width, screen.width), height: min(wanted.height, screen.height))
        return NSRect(
            x: min(max(screen.minX, wanted.minX), screen.maxX - size.width),
            y: min(max(screen.minY, wanted.maxY - size.height), screen.maxY - size.height),
            width: size.width,
            height: size.height
        )
    }

    func update(title: String, isOnTop: Bool) {
        if window?.title != title { window?.title = title }
        let nextLevel: NSWindow.Level = isOnTop ? .floating : .normal
        if window?.level != nextLevel { window?.level = nextLevel }
    }

    /// Closes the window because the store no longer has it.
    func closeFromStore() {
        isClosingFromStore = true
        close()
    }

    public func windowWillClose(_ notification: Notification) {
        if !isClosingFromStore { onClose?(setId) }
    }

    public func windowDidMove(_ notification: Notification) { reportFrame() }
    public func windowDidResize(_ notification: Notification) { reportFrame() }

    public func windowDidChangeOcclusionState(_ notification: Notification) {
        if let window { onSeen?(setId, window.occlusionState.contains(.visible)) }
    }
    public func windowDidMiniaturize(_ notification: Notification) {
        onSeen?(setId, false)
        onMiniaturize?(setId)
    }
    public func windowDidDeminiaturize(_ notification: Notification) {
        if onDeminiaturize?(setId) == true { return }
        onSeen?(setId, true)
    }
    public func windowWillEnterFullScreen(_ notification: Notification) { window?.toolbar?.isVisible = false }
    public func windowWillExitFullScreen(_ notification: Notification) { window?.toolbar?.isVisible = true }

    private func reportFrame() {
        if let window, window.isVisible, !isClosingFromStore { onMove?(setId, window.frame) }
    }
}

/// What a popped-out window shows: a title row with two buttons over the tiles of the set.
@MainActor
public final class ChartPopoutContentView: KeelGroundView, KeelThemeable {
    static let titleHeight: CGFloat = KeelMetrics.toolbarHeight

    var localizer: Localizer {
        didSet { if localizer.language != oldValue.language { applyTexts() } }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            keepOnTopButton.theme = theme
            backButton.theme = theme
            gridView.theme = theme
            menuOverlay.theme = theme
            titleLabel.color = theme.text
            needsLayout = true
            needsDisplay = true
        }
    }

    public let keepOnTopButton: KeelButton
    public let backButton: KeelButton
    public let gridView: MultiChartGridView
    /// Count of header/chrome layout passes (a live price tick must keep this at zero, `A186`).
    public private(set) var headerLayoutCount = 0
    /// Count of menu builds (a live price tick must keep this at zero, `A186`).
    public private(set) var menuBuildCount = 0
    let titleLabel = PageLabelView(font: KeelTypography.font(.title2, tabularDigits: false), alignment: .center)
    let menuOverlay: PageMenuOverlayView
    /// The set has its own window, so the menu is not one of the main window's popovers.
    var menuRows: ((ChartsGridTileViewModel) -> [KeelMenuView.Row])?
    var onMenuItem: ((_ id: String, _ tile: ChartsGridTileViewModel) -> Void)?
    /// The shared Range + Interval menu opened by a tile's single button (`A186`).
    var intervalMenuRows: ((ChartsGridTileViewModel) -> [KeelMenuView.Row])?
    var onIntervalMenuItem: ((_ id: String, _ tile: ChartsGridTileViewModel) -> Void)?
    /// The menu of the candles, for the price under the pointer.
    var chartMenuRows: ((_ tile: ChartsGridTileViewModel, _ alertPrice: Double) -> [KeelMenuView.Row])?
    var onChartMenuItem: ((_ id: String, _ tile: ChartsGridTileViewModel, _ alertPrice: Double) -> Void)?
    /// Set while the menu that is open is the one of the candles.
    private var menuPrice: Double?
    private var menuTile: ChartsGridTileViewModel?
    private var isIntervalMenu = false

    init(localizer: Localizer, theme: KeelTheme) {
        self.localizer = localizer
        self.theme = theme
        self.keepOnTopButton = KeelButton(title: "", size: .small, theme: theme)
        self.backButton = KeelButton(title: "", size: .small, theme: theme)
        self.gridView = MultiChartGridView(localizer: localizer, theme: theme)
        self.menuOverlay = PageMenuOverlayView(theme: theme)
        super.init(frame: .zero)
        titleLabel.color = theme.text
        for sub in [titleLabel, keepOnTopButton, backButton, gridView] as [NSView] { addSubview(sub) }
        applyTexts()
        menuOverlay.onDismiss = { [weak self] in
            self?.isIntervalMenu = false
            self?.menuOverlay.hide()
        }
        menuOverlay.onSelect = { [weak self] id in
            guard let self, let tile = self.menuTile else { return }
            let wasInterval = self.isIntervalMenu
            let price = self.menuPrice
            self.isIntervalMenu = false
            self.menuOverlay.hide()
            if wasInterval {
                self.onIntervalMenuItem?(id, tile)
            } else if let price {
                self.onChartMenuItem?(id, tile, price)
            } else {
                self.onMenuItem?(id, tile)
            }
        }
        gridView.onMenu = { [weak self] tile, rect in self?.openMenu(of: tile, at: rect) }
        gridView.onOpenIntervalMenu = { [weak self] tile, rect in self?.openIntervalMenu(of: tile, at: rect) }
        gridView.onChartMenu = { [weak self] tile, price, rect in self?.openMenu(of: tile, alertPrice: price, at: rect) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isOpaque: Bool { true }
    override public var mouseDownCanMoveWindow: Bool { true }

    private func applyTexts() {
        gridView.localizer = localizer
        keepOnTopButton.customToolTip = localizer.string("chartsPage.keepOnTopTip")
        backButton.customToolTip = localizer.string("chartsPage.backTip")
    }

    private var lastShownHeader: (title: String, keepOnTop: String, keepOnTopOn: Bool, back: String)?

    func show(_ viewModel: ChartsPopOutWindowViewModel, tiles: [ChartTileContent], linkedBar: (ChartsGridTileViewModel, ClosedRange<Int>?) -> Int?) {
        let nextHeader = (viewModel.windowTitle, viewModel.keepOnTopButtonLabel, viewModel.keepOnTop, viewModel.backToMainWindowButtonLabel)
        let headerChanged = lastShownHeader.map { $0 != nextHeader } ?? true
        if headerChanged {
            lastShownHeader = nextHeader
            titleLabel.text = viewModel.windowTitle
            keepOnTopButton.title = viewModel.keepOnTopButtonLabel
            keepOnTopButton.setAccessibilityValue(viewModel.keepOnTop ? 1 : 0)
            backButton.title = viewModel.backToMainWindowButtonLabel
            keepOnTopButton.setAccessibilityLabel(viewModel.keepOnTopButtonLabel)
            backButton.setAccessibilityLabel(viewModel.backToMainWindowButtonLabel)
            needsLayout = true
            layoutSubtreeIfNeeded()
        }
        gridView.show(tiles, linkedBar: linkedBar)
    }

    private func openMenu(of tile: ChartsGridTileViewModel, alertPrice: Double? = nil, at rect: CGRect) {
        menuBuildCount += 1
        guard let rows = alertPrice.map({ chartMenuRows?(tile, $0) }) ?? menuRows?(tile), !rows.isEmpty else { return }
        menuTile = tile
        menuPrice = alertPrice
        isIntervalMenu = false
        let root = PageOverlaySupport.rootView(of: self)
        menuOverlay.show(rows: rows, at: root.convert(rect, from: gridView), in: root)
    }

    private func openIntervalMenu(of tile: ChartsGridTileViewModel, at rect: CGRect) {
        menuBuildCount += 1
        guard let rows = intervalMenuRows?(tile), !rows.isEmpty else { return }
        menuTile = tile
        menuPrice = nil
        isIntervalMenu = true
        let root = PageOverlaySupport.rootView(of: self)
        menuOverlay.show(rows: rows, at: root.convert(rect, from: gridView), in: root)
    }

    /// Room for the tiles inside a window of this size.
    static func gridFrame(in bounds: CGRect) -> CGRect {
        CGRect(x: 8, y: titleHeight, width: max(80, bounds.width - 16), height: max(80, bounds.height - titleHeight - 8))
            .insetBy(dx: -MultiChartGridView.margin, dy: -MultiChartGridView.margin)
    }

    override public func layout() {
        super.layout()
        headerLayoutCount += 1
        let place = PageLeadingLayout(width: bounds.width)
        let backSize = backButton.intrinsicContentSize
        let topSize = keepOnTopButton.intrinsicContentSize
        let rightInset: CGFloat = 14
        let gap: CGFloat = 8
        let backX = bounds.width - rightInset - backSize.width
        let topX = backX - gap - topSize.width
        backButton.frame = place.rect(
            x: backX,
            y: (Self.titleHeight - backSize.height) * 0.5,
            width: backSize.width,
            height: backSize.height
        )
        keepOnTopButton.frame = place.rect(
            x: topX,
            y: (Self.titleHeight - topSize.height) * 0.5,
            width: topSize.width,
            height: topSize.height
        )
        let titleLeft: CGFloat = 90
        titleLabel.frame = place.rect(
            x: titleLeft,
            y: 0,
            width: max(0, topX - gap - titleLeft),
            height: Self.titleHeight
        )
        gridView.frame = Self.gridFrame(in: bounds)
    }

    override public var ground: NSColor { theme.background }
}
