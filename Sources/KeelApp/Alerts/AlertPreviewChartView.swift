import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// The picture on the left of the New Alert window: 1-hour bars of the last five trading days with the alert's level, range,
/// average or indicator, and a mark wherever the condition came true (`ALERTS2.md`).
///
/// The shared chart draws it in its `alert` style. Here it is a picture only: no crosshair, no zoom, no dragging.
@MainActor
final class AlertPreviewChartView: NSView, KeelThemeable, NSViewToolTipOwner {
    /// The candles are 424 wide like the design's; the price axis reaches a little into the column's margin.
    static let width: CGFloat = 484
    /// One total height across all kinds: with an indicator sub-pane (84 pt + 4 pt gap) the candles give up 88 pt (`A154`).
    private static let totalHeight: CGFloat = 416
    private static let timeAxisHeight: CGFloat = 20
    private static let paneGap: CGFloat = 4
    private static let paneHeight: CGFloat = 84
    private static let levelLineId = "alert-level"

    let canvas: ChartCanvasView

    private(set) var series: AlertPreviewSeries?
    private var levelTooltip = ""
    private var lastPriceTooltip = ""
    private var helpTags: [(rect: CGRect, text: String)] = []

    var theme: KeelTheme {
        didSet { canvas.theme = theme }
    }

    init(theme: KeelTheme) {
        self.theme = theme
        self.canvas = ChartCanvasView(style: .alert, theme: theme)
        super.init(frame: .zero)
        clipsToBounds = false
        canvas.clipsToBounds = false
        addSubview(canvas)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var isFlipped: Bool { true }

    /// The pointer never reaches the chart's own crosshair and panning.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    static func height(hasPane: Bool) -> CGFloat {
        totalHeight
    }

    /// The language and clock of the dates and times below the chart.
    var dateLocaleIdentifier = "en"
    var shownClock: ShownClock = .default

    func show(_ next: AlertPreviewSeries, isRising: Bool?, isHollowRising: Bool, summary: String, levelTooltip: String, lastPriceTooltip: String) {
        self.levelTooltip = levelTooltip
        self.lastPriceTooltip = lastPriceTooltip
        series = next
        canvas.model = Self.model(for: next, isRising: isRising, isHollowRising: isHollowRising, summary: summary)
            .withDates(inLocale: dateLocaleIdentifier, clock: shownClock)
        if bounds.width > 0 {
            rebuildHelpTags()
        }
        needsLayout = true
    }

    private static func model(
        for series: AlertPreviewSeries,
        isRising: Bool?,
        isHollowRising: Bool,
        summary: String
    ) -> ChartCanvasModel {
        var lines: [ChartTaggedLine] = []
        if let level = series.level {
            lines.append(ChartTaggedLine(
                id: levelLineId,
                price: level,
                label: "",
                tone: .alert,
                showsBellIcon: true,
                // One far from the market would flatten the candles: then its tag waits at the edge.
                includeInAutoScale: false
            ))
        }
        var zones: [ChartShadedZone] = []
        if let low = series.rangeLow, let high = series.rangeHigh {
            zones.append(ChartShadedZone(id: "alert-range", lowPrice: low, highPrice: high, tone: .alertRange))
        }
        let roles: [ChartSubPaneLineRole] = [.primary, .secondary, .tertiary]
        var model = ChartCanvasModel(
            bars: series.bars,
            interval: .hour1,
            decimals: series.decimals,
            candleFillStyle: isHollowRising ? .hollow : .filled,
            schedule: series.schedule,
            customDayLabels: series.dayLabels,
            lastPrice: series.lastPrice,
            lastPriceIsUp: isRising,
            showsVisibleExtremes: false,
            averages: series.overlay.contains { $0 != nil } ? [.custom(id: "alert-average", values: series.overlay)] : [],
            showsVolume: true,
            subPane: series.pane.map { pane in
                ChartSubPaneSpec(
                    title: pane.title,
                    indicator: .custom(
                        lines: zip(roles, pane.lines).enumerated().map { index, line in
                            ChartSubPaneSeries(id: "alert-pane-\(index)", role: line.0, values: line.1)
                        },
                        referenceLevels: pane.referenceLevels,
                        fixedMin: pane.fixedMinimum,
                        fixedMax: pane.fixedMaximum
                    ),
                    height: Double(paneHeight)
                )
            },
            lines: lines,
            marks: series.marks.enumerated().map { index, mark in
                ChartMark(
                    id: "alert-mark-\(index)",
                    barIndex: mark.barIndex,
                    price: mark.price,
                    kind: .alertPreview(willSound: mark.isFilled)
                )
            },
            shadedZones: zones,
            includePrices: series.pricesInView,
            accessibilitySummary: summary
        )
        model.lacksPrice = series.lacksPrice
        model.isFrozen = series.isFrozen
        model.lastPriceHasNoDirection = isRising == nil
        return model
    }

    override func layout() {
        super.layout()
        canvas.frame = bounds
        rebuildHelpTags()
    }

    // MARK: Help Tags

    private func rebuildHelpTags() {
        removeAllToolTips()
        helpTags = []
        guard let series, bounds.width > 0 else { return }
        for tag in canvas.placedTags {
            if tag.lineId == Self.levelLineId {
                helpTags.append((tag.frame, levelTooltip))
            } else if tag.category == .priceAxisTag {
                helpTags.append((tag.frame, lastPriceTooltip))
            }
        }
        let frame = canvas.currentLayout.frame
        for mark in series.marks where series.bars.indices.contains(mark.barIndex) {
            let y = mark.price.map { frame.y(forPrice: $0) } ?? frame.y(forPrice: series.bars[mark.barIndex].high) - 8
            let center = CGPoint(
                x: frame.x(forBarAt: mark.barIndex),
                y: min(max(y, frame.plot.minY + 5), frame.plot.maxY - 5)
            )
            helpTags.append((CGRect(x: center.x - 5, y: center.y - 5, width: 10, height: 10), mark.tooltip))
        }
        for tag in helpTags {
            addToolTip(tag.rect, owner: self, userData: nil)
        }
    }

    /// The help tag at a point of the picture. The mark drawn last lies on top.
    func helpTag(at point: CGPoint) -> String? {
        helpTags.last { $0.rect.contains(point) }?.text
    }

    func view(
        _ view: NSView,
        stringForToolTip tag: NSView.ToolTipTag,
        point: NSPoint,
        userData data: UnsafeMutableRawPointer?
    ) -> String {
        helpTag(at: point) ?? ""
    }
}

// MARK: - Legend Under the Chart

/// `● Sounds  ○ True, but kept quiet by Repeat` and, at the other end, which bars the chart shows.
@MainActor
final class AlertPreviewLegendView: AlertsSurfaceView {
    var soundsText = "" { didSet { refresh() } }
    var quietText = "" { didSet { refresh() } }
    var barsText = "" { didSet { refresh() } }

    override init(theme: KeelTheme) {
        super.init(theme: theme)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    private func refresh() {
        setAccessibilityLabel([soundsText, quietText, barsText].spokenList())
        needsDisplay = true
    }

    private static let rowHeight: CGFloat = 14
    private static var font: NSFont { KeelTypography.systemFont(ofSize: 11) }

    private func width(of text: String) -> CGFloat {
        KeelTypography.measureSingleLine(text, font: Self.font).width + 1
    }

    /// Where no room is left beside the signs, the words on the bars take a second line.
    private func hasSecondLine(forWidth width: CGFloat) -> Bool {
        let signs = [soundsText, quietText].reduce(0) { $0 + 13 + self.width(of: $1) + 9 }
        return signs + self.width(of: barsText) > width
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        hasSecondLine(forWidth: width) ? Self.rowHeight * 2 + 2 : Self.rowHeight
    }

    override func draw(_ dirtyRect: NSRect) {
        let font = Self.font
        var x: CGFloat = 0
        for (text, isFilled) in [(soundsText, true), (quietText, false)] {
            let dot = CGRect(x: x, y: Self.rowHeight * 0.5 - 4, width: 8, height: 8)
            if isFilled {
                KeelDrawing.fillRoundedRect(dot, radius: 4, color: theme.warningFill)
            } else {
                KeelDrawing.strokeRoundedRect(dot, radius: 4, lineWidth: 1.5, color: theme.warningFill)
            }
            x += 13
            let width = width(of: text)
            draw(text, at: CGPoint(x: x, y: 0), width: width, font: font, isTrailing: false)
            x += width + 9
        }
        if hasSecondLine(forWidth: bounds.width) {
            draw(barsText, at: CGPoint(x: 0, y: Self.rowHeight + 2), width: bounds.width, font: font, isTrailing: false)
        } else {
            draw(barsText, at: CGPoint(x: x, y: 0), width: max(0, bounds.width - x), font: font, isTrailing: true)
        }
    }

    private func draw(_ text: String, at origin: CGPoint, width: CGFloat, font: NSFont, isTrailing: Bool) {
        KeelTypography.drawSingleLine(
            text,
            in: CGRect(x: origin.x, y: origin.y, width: width, height: Self.rowHeight),
            font: font,
            color: theme.muted,
            alignment: isTrailing ? .right : .left
        )
    }
}
