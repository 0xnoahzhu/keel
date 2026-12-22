import AppKit
import KeelCore
import KeelUI

/// `Trade` page view controller (`⌘2`; `PLAN.md` "Working at the same time", filled by `A03`).
///
/// Hosts and switches cleanly between:
/// - Chart `List` layout: leading `300 pt` `ListPaneView` (when sidebar is hidden), `44 pt` quote header region,
///   interactive chart region, `ReplayTimelineBarView` (`A04`), and `TradeDetailViewController` (`A04`, collapsible via `⇧⌘Y`),
/// - `TradeGalleryView` (`A04`, `⌥⌘2`), and
/// - `OptionChainViewController` (`A07`, `Trade › Option Chain`).
@MainActor
public final class TradePageViewController: NSViewController {
    public let store: KeelStore
    public let listPaneView: ListPaneView
    public let replayTimelineBarView: ReplayTimelineBarView
    public let detailViewController: TradeDetailViewController
    public let galleryView: TradeGalleryView
    public let optionChainViewController: OptionChainViewController

    public var theme: KeelTheme {
        didSet {
            containerView.theme = theme
            listPaneView.theme = theme
            quoteHeaderView.theme = theme
            chartRegionView.theme = theme
            replayTimelineBarView.theme = theme
            detailViewController.theme = theme
            galleryView.theme = theme
            optionChainViewController.theme = theme
        }
    }

    private let containerView: TradeHostContainerView
    private let quoteHeaderView: TradeRegionPlaceholderView
    private let chartRegionView: TradeRegionPlaceholderView
    private var observerToken: UUID?

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        self.listPaneView = ListPaneView(store: store, isEmbeddedInSidebar: false, theme: theme)
        self.replayTimelineBarView = ReplayTimelineBarView(store: store, theme: theme)
        self.detailViewController = TradeDetailViewController(store: store, theme: theme)
        self.galleryView = TradeGalleryView(store: store, theme: theme)
        self.optionChainViewController = OptionChainViewController(store: store, theme: theme)
        self.quoteHeaderView = TradeRegionPlaceholderView(
            label: "TradePageViewController · Quote Header",
            drawsBottomBorder: true,
            theme: theme
        )
        self.chartRegionView = TradeRegionPlaceholderView(
            label: "TradePageViewController",
            drawsBottomBorder: false,
            theme: theme
        )
        self.containerView = TradeHostContainerView(theme: theme)
        super.init(nibName: nil, bundle: nil)

        addChild(detailViewController)
        addChild(optionChainViewController)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func loadView() {
        containerView.addSubview(listPaneView)
        containerView.addSubview(quoteHeaderView)
        containerView.addSubview(chartRegionView)
        containerView.addSubview(replayTimelineBarView)
        containerView.addSubview(detailViewController.view)
        containerView.addSubview(galleryView)
        containerView.addSubview(optionChainViewController.view)
        containerView.onLayout = { [weak self] in
            self?.layoutRegions()
        }
        view = containerView
        observerToken = store.addObserver { [weak self] in
            self?.syncModeAndLayout()
        }
        syncModeAndLayout()
    }

    public func syncModeAndLayout() {
        let isOptions = (store.navigation.tradeSubView == .optionChain)
        let isGallery = (!isOptions && store.navigation.tradeDisplayMode == .gallery)
        let isChartList = (!isOptions && !isGallery)
        let showInPageList = isChartList && !store.settings.showSidebar
        let showDetails = isChartList && store.settings.showTradeDetails

        optionChainViewController.view.isHidden = !isOptions
        galleryView.isHidden = !isGallery
        listPaneView.isHidden = !showInPageList
        quoteHeaderView.isHidden = !isChartList
        chartRegionView.isHidden = !isChartList
        replayTimelineBarView.isHidden = !isChartList
        detailViewController.view.isHidden = !showDetails

        containerView.needsLayout = true
        containerView.needsDisplay = true
    }

    private func layoutRegions() {
        let bounds = containerView.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }

        optionChainViewController.view.frame = bounds
        galleryView.frame = bounds

        guard store.navigation.tradeSubView == .chart,
              store.navigation.tradeDisplayMode == .list else {
            return
        }

        let showListCol = !store.settings.showSidebar
        let listW: CGFloat = showListCol ? min(300, max(212, bounds.width * 0.32)) : 0
        if showListCol {
            listPaneView.frame = CGRect(x: 0, y: 0, width: listW, height: bounds.height)
        }

        let gutter: CGFloat = showListCol ? 0 : 14
        let mainX = listW + gutter
        let mainW = max(0, bounds.width - listW - gutter * 2)
        let totalH = bounds.height

        let headH: CGFloat = min(44, totalH)
        let tlH: CGFloat = min(store.replayEngine.isCollapsed ? 28 : 40, max(0, totalH - headH))
        let showDetails = store.settings.showTradeDetails
        let chartH: CGFloat
        if showDetails {
            let candidate = totalH - headH - tlH - 312
            chartH = min(max(240, candidate), max(0, totalH - headH - tlH))
        } else {
            chartH = max(0, totalH - headH - tlH)
        }
        let detailH = showDetails ? max(0, totalH - headH - tlH - chartH) : 0

        quoteHeaderView.frame = CGRect(x: mainX, y: 0, width: mainW, height: headH)
        chartRegionView.frame = CGRect(x: mainX, y: headH, width: mainW, height: chartH)
        replayTimelineBarView.frame = CGRect(x: mainX, y: headH + chartH, width: mainW, height: tlH)
        if showDetails {
            detailViewController.view.frame = CGRect(x: mainX, y: headH + chartH + tlH, width: mainW, height: detailH)
        }
    }
}

@MainActor
private final class TradeHostContainerView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    var onLayout: (() -> Void)?

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func layout() {
        super.layout()
        onLayout?()
    }

    override func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()
    }
}

@MainActor
private final class TradeRegionPlaceholderView: KeelFlippedView, KeelThemeable {
    let label: String
    let drawsBottomBorder: Bool

    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    init(label: String, drawsBottomBorder: Bool, theme: KeelTheme) {
        self.label = label
        self.drawsBottomBorder = drawsBottomBorder
        self.theme = theme
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(label)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()

        if drawsBottomBorder {
            let sep = NSBezierPath()
            sep.lineWidth = 1.0
            sep.move(to: CGPoint(x: 0, y: bounds.maxY - 0.5))
            sep.line(to: CGPoint(x: bounds.width, y: bounds.maxY - 0.5))
            theme.line.setStroke()
            sep.stroke()
        } else {
            let inset = bounds.insetBy(dx: 4, dy: 6)
            if inset.width > 40, inset.height > 40 {
                KeelDrawing.strokeRoundedRect(inset, radius: 8, lineWidth: 1.0, color: theme.line)
            }
        }

        let style: KeelTextStyle = drawsBottomBorder ? .callout : .title3
        KeelTypography.drawSingleLine(
            label,
            in: bounds.insetBy(dx: 12, dy: 0),
            font: KeelTypography.font(style, emphasized: true, tabularDigits: false),
            color: theme.muted,
            alignment: .center
        )
    }
}
