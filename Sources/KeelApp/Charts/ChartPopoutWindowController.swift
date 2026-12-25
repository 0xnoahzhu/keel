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
        window.titlebarAppearsTransparent = true
        window.backgroundColor = KeelTheme.default.background  // before the first drawing
        window.titleVisibility = .hidden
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
        window?.title = title
        window?.level = isOnTop ? .floating : .normal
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
    public func windowDidMiniaturize(_ notification: Notification) { onSeen?(setId, false) }
    public func windowDidDeminiaturize(_ notification: Notification) { onSeen?(setId, true) }

    private func reportFrame() {
        if let window, window.isVisible, !isClosingFromStore { onMove?(setId, window.frame) }
    }
}

/// What a popped-out window shows: a title row with two buttons over the tiles of the set.
@MainActor
public final class ChartPopoutContentView: KeelFlippedView, KeelThemeable {
    static let titleHeight: CGFloat = 44

    var localizer: Localizer {
        didSet { applyTexts() }
    }

    public var theme: KeelTheme {
        didSet {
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
    let titleLabel = PageLabelView(font: KeelTypography.font(.headline, emphasized: true, tabularDigits: false), alignment: .center)
    let menuOverlay: PageMenuOverlayView
    /// The set has its own window, so the menu is not one of the main window's popovers.
    var menuRows: ((ChartsGridTileViewModel) -> [KeelMenuView.Row])?
    var onMenuItem: ((_ id: String, _ tile: ChartsGridTileViewModel) -> Void)?
    /// The menu of the candles, for the price under the pointer.
    var chartMenuRows: ((_ tile: ChartsGridTileViewModel, _ alertPrice: Double) -> [KeelMenuView.Row])?
    var onChartMenuItem: ((_ id: String, _ tile: ChartsGridTileViewModel, _ alertPrice: Double) -> Void)?
    /// Set while the menu that is open is the one of the candles.
    private var menuPrice: Double?
    private var menuTile: ChartsGridTileViewModel?

    init(localizer: Localizer, theme: KeelTheme) {
        self.localizer = localizer
        self.theme = theme
        self.keepOnTopButton = KeelButton(title: "", size: .small, theme: theme)
        self.keepOnTopButton.glass = .regular
        self.backButton = KeelButton(title: "", size: .small, theme: theme)
        self.backButton.glass = .regular
        self.gridView = MultiChartGridView(localizer: localizer, theme: theme)
        self.menuOverlay = PageMenuOverlayView(theme: theme)
        super.init(frame: .zero)
        titleLabel.color = theme.text
        for sub in [titleLabel, keepOnTopButton, backButton, gridView] as [NSView] { addSubview(sub) }
        applyTexts()
        menuOverlay.onDismiss = { [weak self] in self?.menuOverlay.hide() }
        menuOverlay.onSelect = { [weak self] id in
            guard let self, let tile = self.menuTile else { return }
            self.menuOverlay.hide()
            if let price = self.menuPrice {
                self.onChartMenuItem?(id, tile, price)
            } else {
                self.onMenuItem?(id, tile)
            }
        }
        gridView.onMenu = { [weak self] tile, rect in self?.openMenu(of: tile, at: rect) }
        gridView.onChartMenu = { [weak self] tile, price, rect in self?.openMenu(of: tile, alertPrice: price, at: rect) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isOpaque: Bool { true }

    private func applyTexts() {
        gridView.localizer = localizer
        keepOnTopButton.customToolTip = localizer.string("chartsPage.keepOnTopTip")
        backButton.customToolTip = localizer.string("chartsPage.backTip")
    }

    func show(_ viewModel: ChartsPopOutWindowViewModel, tiles: [ChartTileContent], linkedBar: (ChartsGridTileViewModel, ClosedRange<Int>?) -> Int?) {
        titleLabel.text = viewModel.windowTitle
        keepOnTopButton.title = viewModel.keepOnTopButtonLabel
        keepOnTopButton.setAccessibilityValue(viewModel.keepOnTop ? 1 : 0)
        backButton.title = viewModel.backToMainWindowButtonLabel
        keepOnTopButton.setAccessibilityLabel(viewModel.keepOnTopButtonLabel)
        backButton.setAccessibilityLabel(viewModel.backToMainWindowButtonLabel)
        needsLayout = true
        layoutSubtreeIfNeeded()
        gridView.show(tiles, linkedBar: linkedBar)
    }

    private func openMenu(of tile: ChartsGridTileViewModel, alertPrice: Double? = nil, at rect: CGRect) {
        guard let rows = alertPrice.map({ chartMenuRows?(tile, $0) }) ?? menuRows?(tile), !rows.isEmpty else { return }
        menuTile = tile
        menuPrice = alertPrice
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
        let place = PageLeadingLayout(width: bounds.width)
        let backWidth = backButton.intrinsicContentSize.width
        let topWidth = keepOnTopButton.intrinsicContentSize.width
        let y = (Self.titleHeight - KeelControlSize.small.height) * 0.5
        backButton.frame = place.rect(x: bounds.width - 10 - backWidth, y: y, width: backWidth, height: KeelControlSize.small.height)
        keepOnTopButton.frame = place.rect(x: bounds.width - 18 - backWidth - topWidth, y: y, width: topWidth, height: KeelControlSize.small.height)
        titleLabel.frame = place.rect(
            x: 80,
            y: 0,
            width: max(0, bounds.width - 26 - backWidth - topWidth - 80),
            height: Self.titleHeight
        )
        gridView.frame = Self.gridFrame(in: bounds)
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()
    }
}
