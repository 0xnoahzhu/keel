import CoreGraphics
import Foundation
import KeelDomain

// MARK: - Chart Style & Primary Display Enums

/// Visual presentation preset for `ChartCanvasView` across all six chart hosts in Keel (`PLAN.md` A12).
public enum ChartStyle: String, Sendable, Hashable, Codable, CaseIterable {
    /// Trade page primary interactive chart (`chart.*`).
    case full
    /// Charts page 1–16 multi-chart grid cell (`grid.*`, `chart.*` `tile` / `mini`).
    case tile
    /// Space Quick Look (`Peek`) 488 × 232 stage with 24 pt Bézier leader rail (`PANEL.md` §2 region 4a & §W.4).
    case stage
    /// Centered 1060 × 706 Order Window left-column chart (`Q-Peek.src.html` `.tw-chart`, `TICKET.md`).
    case order
    /// 1180 × 744 New Alert sheet 5-day 1-hour preview chart with optional indicator sub-pane (`ALERTS2.md`, `alertwin.*`).
    case alert
    /// Lock Screen (`Q-L6-Stock`) 15-minute live-last-bar candle chart with neutral price & clock tags (`LOCK6-IB.md`, `lock.*`).
    case lock
}

/// Primary price-series rendering mode.
public enum ChartSeriesMode: String, Sendable, Hashable, Codable, CaseIterable {
    case candles
    case line
    /// Custom geometry mode (such as option payoff curves or rebased multi-symbol comparison series in `.stage`).
    case custom
}

/// Rising-candle body fill convention (`chart.css` `.ch-ub` vs `.ch-filled .ch-ub`).
public enum ChartCandleFillStyle: String, Sendable, Hashable, Codable, CaseIterable {
    /// Rising candles are hollow (stroked in `rise`, filled with plot ground); falling candles are filled (`fall`).
    case hollow
    /// Both rising and falling candles are solid-filled (`rise` / `fall`).
    case filled
}

// MARK: - Moving Averages, EMA & Bollinger Bands

/// Moving average calculation family.
public enum ChartMovingAverageKind: String, Sendable, Hashable, Codable, CaseIterable {
    case simple
    case exponential
}

/// Moving-average or custom overlay curve drawn on the main price plot (`MA 5/10/20/50/200`, `EMA`, or stepped daily average).
public struct ChartAverageSpec: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public var kind: ChartMovingAverageKind
    public var period: Int
    /// Optional precomputed per-bar values aligned with `ChartCanvasModel.bars` (e.g. stepped daily average across intraday bars in `alertwin.js`).
    public var customValues: [Double?]?

    public init(
        id: String? = nil,
        kind: ChartMovingAverageKind = .simple,
        period: Int,
        customValues: [Double?]? = nil
    ) {
        self.id = id ?? "\(kind.rawValue)-\(period)"
        self.kind = kind
        self.period = max(1, period)
        self.customValues = customValues
    }

    public static func ma(_ period: Int) -> ChartAverageSpec {
        ChartAverageSpec(id: "ma-\(period)", kind: .simple, period: period)
    }

    public static func ema(_ period: Int) -> ChartAverageSpec {
        ChartAverageSpec(id: "ema-\(period)", kind: .exponential, period: period)
    }

    public static func custom(id: String, values: [Double?]) -> ChartAverageSpec {
        ChartAverageSpec(id: id, kind: .simple, period: 1, customValues: values)
    }
}

/// Which Bollinger Band curves to emphasize on the price plot.
public enum BollingerBandDisplay: String, Sendable, Hashable, Codable, CaseIterable {
    case allBands
    case upperOnly
    case lowerOnly
}

/// Bollinger Bands (`BOLL`) overlay configuration (`Indicators.bollinger`, population std-dev `/ N` per `ANSWERS.md`).
public struct ChartBollingerSpec: Sendable, Hashable, Codable {
    public var period: Int
    public var width: Double
    public var display: BollingerBandDisplay

    public init(
        period: Int = 20,
        width: Double = 2.0,
        display: BollingerBandDisplay = .allBands
    ) {
        self.period = max(1, period)
        self.width = width.isFinite ? max(0.1, width) : 2.0
        self.display = display
    }
}

// MARK: - Volume Profile (`VAP`)

/// Right-edge Volume Profile (`VAP`) overlay configuration (`KC.profile`, `chart.js` `profileVals`).
public struct ChartVolumeProfileSpec: Sendable, Hashable, Codable {
    public var bins: [VolumeProfileBin]
    public var maxWidthFraction: Double
    public var caption: String?

    public init(
        bins: [VolumeProfileBin] = [],
        maxWidthFraction: Double = 0.18,
        caption: String? = nil
    ) {
        self.bins = bins
        self.maxWidthFraction = maxWidthFraction.isFinite ? min(max(0.05, maxWidthFraction), 0.45) : 0.18
        self.caption = caption
    }
}

// MARK: - Indicator Sub-Pane (`RSI`, `MACD`, `KDJ`)

/// Semantic stroke style for a custom sub-pane curve.
public enum ChartSubPaneLineRole: String, Sendable, Hashable, Codable, CaseIterable {
    case primary
    case secondary
    case tertiary
}

/// Precomputed series for a custom sub-pane plot.
public struct ChartSubPaneSeries: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public var role: ChartSubPaneLineRole
    public var values: [Double?]

    public init(id: String, role: ChartSubPaneLineRole = .primary, values: [Double?]) {
        self.id = id
        self.role = role
        self.values = values
    }
}

/// Technical oscillator indicator rendered in the lower pane (`RSI`, `MACD`, `KDJ`, or custom series).
public enum ChartSubPaneIndicator: Sendable, Hashable, Codable {
    case rsi(period: Int = 14, referenceLevels: [Double] = [70.0, 30.0])
    case macd(fast: Int = 12, slow: Int = 26, signal: Int = 9)
    case kdj(period: Int = 9, kSmooth: Int = 3, dSmooth: Int = 3, referenceLevels: [Double] = [20.0, 80.0])
    case custom(lines: [ChartSubPaneSeries], referenceLevels: [Double] = [], fixedMin: Double? = nil, fixedMax: Double? = nil)
}

/// Lower oscillator pane specification (`alertwin.css` `.aw-pane` and Trade indicators pane).
public struct ChartSubPaneSpec: Sendable, Hashable, Codable {
    public var title: String
    public var indicator: ChartSubPaneIndicator
    public var height: Double

    public init(
        title: String,
        indicator: ChartSubPaneIndicator,
        height: Double = 92.0
    ) {
        self.title = title
        self.indicator = indicator
        self.height = height.isFinite ? max(56.0, height) : 92.0
    }
}

// MARK: - Horizontal Lines With De-Collided Tags

/// Visual and semantic category of a horizontal price line (`chart.css`, `panel.css`, `alertwin.css`).
public enum ChartLineTone: String, Sendable, Hashable, Codable, CaseIterable {
    case averageCost
    case buyOrder
    case sellOrder
    case alert
    /// A price of the draft itself: black and white for buying and for selling, so that it is taken for neither a stop nor an order
    /// that stands. Its tag says the side (`A209`, in place of the colours of `REH-O13`).
    case draftEntry
    /// The protective stop of a bracket.
    case draftStop
    /// A trigger, a stop price or a trail: what starts the order.
    case draftTrigger
    case draftTarget
    case draftPegged
    case lastPrice
    case neutral
}

/// Placement target for a horizontal line's label tag.
public enum ChartTagPlacement: String, Sendable, Hashable, Codable, CaseIterable {
    /// automatically picks `.leaderRail` in `.stage`, `.priceAxis` for alerts in `.alert`, and `.plotTrailing` otherwise.
    case automatic
    /// Right-aligned inside the plot area (`4 pt` from `plot.maxX`).
    case plotTrailing
    /// Placed inside the right-hand Y-axis gutter (`alertwin.css` `.aw-tag`).
    case priceAxis
    /// Placed in the Peek 24 pt Bézier leader rail (`PANEL.md` §W.4).
    case leaderRail
    /// Draws the horizontal line only with no label tag (e.g. compact sparkline tiles).
    case none
}

/// Swatch style for multi-series legend entries in `.stage` (`PANEL.md` §W.4 `qp-ln1..3`).
public enum ChartComparisonLineStyle: String, Sendable, Hashable, Codable, CaseIterable {
    case solidAccent
    case dashedPrimary
    case dottedMuted
}

/// Horizontal price level with a non-overlapping tag or Peek rail entry (`KC.levels`, `LevelSpreader`).
public struct ChartTaggedLine: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public var price: Double
    public var label: String
    /// The first word of the label, `Buy` or `Sell` of a draft: the last that goes where the chart is too narrow for all of them.
    public var leadingWord: String?
    public var priceText: String?
    public var detailLine: String?
    public var consequenceLine: String?
    public var consequenceTone: PeekRailTone?
    public var tone: ChartLineTone
    public var tagPlacement: ChartTagPlacement
    public var isDraggable: Bool
    public var isSelected: Bool
    public var showsBellIcon: Bool
    public var showsPendingDropButton: Bool
    public var activeBarSpan: ClosedRange<Int>?
    public var isLegendFromSeriesEnd: Bool
    public var legendSwatch: ChartComparisonLineStyle?
    public var includeInAutoScale: Bool?
    public var tooltip: String?

    public init(
        id: String,
        price: Double,
        label: String,
        leadingWord: String? = nil,
        priceText: String? = nil,
        detailLine: String? = nil,
        consequenceLine: String? = nil,
        consequenceTone: PeekRailTone? = nil,
        tone: ChartLineTone,
        tagPlacement: ChartTagPlacement = .automatic,
        isDraggable: Bool = false,
        isSelected: Bool = false,
        showsBellIcon: Bool = false,
        showsPendingDropButton: Bool = false,
        activeBarSpan: ClosedRange<Int>? = nil,
        isLegendFromSeriesEnd: Bool = false,
        legendSwatch: ChartComparisonLineStyle? = nil,
        includeInAutoScale: Bool? = nil,
        tooltip: String? = nil
    ) {
        self.id = id
        self.price = price
        self.label = label
        self.leadingWord = leadingWord
        self.priceText = priceText
        self.detailLine = detailLine
        self.consequenceLine = consequenceLine
        self.consequenceTone = consequenceTone
        self.tone = tone
        self.tagPlacement = tagPlacement
        self.isDraggable = isDraggable
        self.isSelected = isSelected
        self.showsBellIcon = showsBellIcon
        self.showsPendingDropButton = showsPendingDropButton
        self.activeBarSpan = activeBarSpan
        self.isLegendFromSeriesEnd = isLegendFromSeriesEnd
        self.legendSwatch = legendSwatch
        self.includeInAutoScale = includeInAutoScale
        self.tooltip = tooltip
    }
}

// MARK: - Marks (Alert Preview Dots/Rings & Timeline Event Markers)

/// Discrete point mark on the chart: either an `ALERTS2.md` preview evaluation dot/ring or a `PANEL.md` event marker.
public enum ChartMarkKind: Sendable, Hashable, Codable {
    /// Filled amber dot (`willSound == true`) or hollow amber ring (`willSound == false`, kept quiet by Repeat rule).
    case alertPreview(willSound: Bool)
    /// Event dot + outer ring + optional X-axis pill tag joined by a dotted stem (`PANEL.md` §W.4 `markers`).
    case event(tone: PeekRailTone, axisLabel: String?)
}

/// Positioned bar/price mark rendered over the plot (and mirrored onto `subPane` for alert preview marks).
public struct ChartMark: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public var barIndex: Int
    /// Optional price coordinate; when `nil` (e.g. volume/indicator alerts), placed just above the bar's high.
    public var price: Double?
    /// Optional explicit normalized or point X override when `seriesMode == .custom`.
    public var customPlotX: Double?
    public var kind: ChartMarkKind

    public init(id: String, barIndex: Int, price: Double? = nil, customPlotX: Double? = nil, kind: ChartMarkKind) {
        self.id = id
        self.barIndex = barIndex
        self.price = price
        self.customPlotX = customPlotX
        self.kind = kind
    }
}

// MARK: - Shaded Price Zones

/// Semantic fill tone for a horizontal price band (`chart.css` `.ch-z-*`, `alertwin.css` `.aw-zone`).
public enum ChartZoneTone: String, Sendable, Hashable, Codable, CaseIterable {
    case gain
    case loss
    case trail
    case alertRange
    case accent
}

/// Shaded horizontal price band between `lowPrice` and `highPrice` (`KC.zone`).
public struct ChartShadedZone: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public var lowPrice: Double
    public var highPrice: Double
    public var tone: ChartZoneTone
    public var label: String?

    public init(
        id: String,
        lowPrice: Double,
        highPrice: Double,
        tone: ChartZoneTone,
        label: String? = nil
    ) {
        self.id = id
        self.lowPrice = min(lowPrice, highPrice)
        self.highPrice = max(lowPrice, highPrice)
        self.tone = tone
        self.label = label
    }
}

// MARK: - Pinned Bar, Crosshair, Measure & Pattern Overlays

/// Pinned bar highlight state (`chart.js` `pinCol`).
public struct ChartPinnedBar: Sendable, Hashable, Codable {
    public var barIndex: Int
    /// Optional volume badge text shown above the highlighted volume bar (e.g. `"Vol 804.8K"`).
    public var volumeBadgeText: String?

    public init(barIndex: Int, volumeBadgeText: String? = nil) {
        self.barIndex = barIndex
        self.volumeBadgeText = volumeBadgeText
    }
}

/// Active crosshair or vertical time marker state (`chart.js` `cross` / `link`, `lock.css` `.lk-now`).
public enum ChartCrosshairState: Sendable, Hashable, Codable {
    /// Interactive pointer crosshair at `(x, y)` in view coordinates with optional formatted time pill text.
    case pointer(x: Double, y: Double, timeText: String? = nil)
    /// Bar-anchored crosshair at `(barIndex, price)` with optional formatted time pill text.
    case barAndPrice(barIndex: Int, price: Double, timeText: String? = nil)
    /// Time-synchronized vertical dashed accent line from a sibling chart (`Charts` grid `Sync › Crosshair`).
    case linkedBar(barIndex: Int)
    /// Lock Screen (`Q-L6-Stock`) vertical dashed "now" line and prominent X-axis clock tag (`01:52` `PM`).
    case lockNow(barIndex: Int, timeText: String, periodText: String)
}

/// Active drawing tool selection (`MeasureKind` or `PatternKind`).
public enum ChartToolSelection: Sendable, Hashable, Codable {
    case measure(MeasureKind)
    case pattern(PatternKind)
}

/// Anchor `(barIndex, price)` endpoint for a Measure or Pattern drawing.
public struct ChartToolAnchor: Sendable, Hashable, Codable {
    public var barIndex: Int
    public var price: Double

    public init(barIndex: Int, price: Double) {
        self.barIndex = barIndex
        self.price = price
    }
}

/// Completed or in-progress Measure ruler / range or Pattern overlay on the chart (`chart.js` `toolDraw`).
public struct ChartToolOverlay: Sendable, Hashable, Codable {
    public var tool: ChartToolSelection
    public var start: ChartToolAnchor
    public var end: ChartToolAnchor
    public var titleOverride: String?
    public var clearActionTitle: String?
    public var necklinePrefix: String?
    public var targetPrefix: String?
    /// The lines of the result card in the user's language, in the order the detector gives them.
    public var ruleTexts: [String]?

    public init(
        tool: ChartToolSelection,
        start: ChartToolAnchor,
        end: ChartToolAnchor,
        titleOverride: String? = nil,
        clearActionTitle: String? = nil,
        necklinePrefix: String? = nil,
        targetPrefix: String? = nil,
        ruleTexts: [String]? = nil
    ) {
        self.tool = tool
        self.start = start
        self.end = end
        self.titleOverride = titleOverride
        self.clearActionTitle = clearActionTitle
        self.necklinePrefix = necklinePrefix
        self.targetPrefix = targetPrefix
        self.ruleTexts = ruleTexts
    }
}

// MARK: - Stage Multi-Series, Vertical Reference Lines, Custom Payoff & Empty State

/// Additional close-line series drawn on the same scale in `.stage` (`PANEL.md` `QK11` `Several` comparison).
public struct ChartComparisonSeries: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public var bars: [Bar]
    public var style: ChartComparisonLineStyle

    public init(id: String, bars: [Bar], style: ChartComparisonLineStyle) {
        self.id = id
        self.bars = bars
        self.style = style
    }
}

/// Dashed vertical reference line with an optional de-collided top pill tag & elbow connector (`PANEL.md` §W.4 `vlines`).
public struct ChartVerticalLineSpec: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public var plotX: Double
    public var tone: PeekRailTone
    public var label: String?

    public init(id: String, plotX: Double, tone: PeekRailTone = .plain, label: String? = nil) {
        self.id = id
        self.plotX = plotX
        self.tone = tone
        self.label = label
    }
}

/// Custom payoff curve geometry for `.stage` option contract `Payoff` view (`PANEL.md` `QK7`).
public struct ChartCustomPayoffSpec: Sendable, Hashable, Codable {
    public var points: [PayoffPoint]
    public var xLabels: [(x: Double, label: String)]

    public init(points: [PayoffPoint], xLabels: [(x: Double, label: String)] = []) {
        self.points = points
        self.xLabels = xLabels
    }

    public static func == (lhs: ChartCustomPayoffSpec, rhs: ChartCustomPayoffSpec) -> Bool {
        guard lhs.points == rhs.points, lhs.xLabels.count == rhs.xLabels.count else { return false }
        for (a, b) in zip(lhs.xLabels, rhs.xLabels) where a.x != b.x || a.label != b.label {
            return false
        }
        return true
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(points)
        hasher.combine(xLabels.count)
        for item in xLabels {
            hasher.combine(item.x)
            hasher.combine(item.label)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case points
        case xValues
        case labels
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.points = try container.decode([PayoffPoint].self, forKey: .points)
        let xs = try container.decode([Double].self, forKey: .xValues)
        let ls = try container.decode([String].self, forKey: .labels)
        self.xLabels = Array(zip(xs, ls))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(points, forKey: .points)
        try container.encode(xLabels.map(\.x), forKey: .xValues)
        try container.encode(xLabels.map(\.label), forKey: .labels)
    }
}

/// Empty-state overlay shown when `bars` is empty (`chart.html` `.ch-empty`).
public struct ChartEmptyStateSpec: Sendable, Hashable, Codable {
    public var message: String
    public var actionTitle: String?

    public init(message: String, actionTitle: String? = nil) {
        self.message = message
        self.actionTitle = actionTitle
    }
}

// MARK: - ChartCanvasModel

/// Complete immutable value describing everything `ChartCanvasView` renders (`PLAN.md` A12).
///
/// Holds zero mutable application state and zero hardcoded UI wording: callers supply localized labels
/// (`sessionLabels`, line `label`s, `subPane.title`, `volumeProfile.caption`, `emptyState`, etc.).
public struct ChartCanvasModel: Sendable, Hashable, Codable {
    public var bars: [Bar]
    public var interval: BarInterval
    public var decimals: Int
    public var priceStep: Double
    public var seriesMode: ChartSeriesMode
    public var candleFillStyle: ChartCandleFillStyle

    public var showsSessionBands: Bool
    public var sessionLabels: [SessionKind: String]
    public var schedule: SessionSchedule
    public var dayLabelStyle: ChartDayLabelStyle
    public var customDayLabels: [Int: String]

    public var previousClose: Double?
    public var lastPrice: Double?
    public var lastPriceIsUp: Bool?
    public var countdownText: String?
    public var lastRailBadgeText: String?
    public var isFrozen: Bool
    public var isPastSeries: Bool
    public var isCompactTile: Bool
    public var showsVisibleExtremes: Bool?

    public var averages: [ChartAverageSpec]
    public var bollinger: ChartBollingerSpec?
    public var showsVolume: Bool?
    public var volumeProfile: ChartVolumeProfileSpec?
    public var subPane: ChartSubPaneSpec?

    public var lines: [ChartTaggedLine]
    public var marks: [ChartMark]
    public var shadedZones: [ChartShadedZone]
    public var pinnedBar: ChartPinnedBar?
    public var crosshair: ChartCrosshairState?

    public var activeTool: ChartToolSelection?
    public var toolOverlay: ChartToolOverlay?

    public var visibleRange: ClosedRange<Int>?
    /// The part in view with fractions of a candle; it goes before `visibleRange` (`A119`).
    public var part: ChartPart?
    /// So many candles a double click on the axis of time gives back; without it all that `visibleRange` names.
    public var automaticCount: Double?
    /// The trade date of now. A chart whose newest candle is of another day says which.
    public var today: TradeDate?
    /// The button that fits the prices again, and what it says when the pointer rests on it.
    public var fitPricesTitle = "Auto"
    public var fitPricesTooltip: String?
    public var gapRightBars: Double?
    public var includePrices: [Double]

    public var comparisonSeries: [ChartComparisonSeries]
    public var verticalLines: [ChartVerticalLineSpec]
    public var customPayoff: ChartCustomPayoffSpec?
    public var cornerNote: String?
    public var emptyState: ChartEmptyStateSpec?
    public var accessibilitySummary: String?
    /// What the label of the last price says when it is asked.
    public var lastPriceTooltip: String?
    /// What the two small buttons drawn on the chart say: Clear in the card of a drawing, the cross beside a changed order.
    public var clearToolTooltip: String?
    public var dropChangeTooltip: String?
    /// The language of the dates on the time axis and beside the crosshair; `nil` is English.
    public var dateLocaleIdentifier: String?
    /// Active display clock for time ticks, spans, and crosshair labels (`TIME.md` §4, step A162).
    public var clock: ShownClock = .default
    /// The candles before the first of `bars`, which no chart shows: the moving averages are reckoned over them too.
    public var barsBefore: [Bar] = []
    /// Whether this series carries extended-hours candles (`nil` infers from `bars` and `showsSessionBands`, `A156`).
    public var extendedHours: Bool? = nil
    /// There is no price of now: no tag, no line and no dot of one stand beside the candles, and nothing else moves (`A211`).
    public var lacksPrice = false
    /// Nobody can say whether the last price is up or down, or it has not moved: its tag is grey, neither green nor red.
    public var lastPriceHasNoDirection = false

    public init(
        bars: [Bar] = [],
        interval: BarInterval = .minute5,
        decimals: Int = 2,
        priceStep: Double = 0.01,
        seriesMode: ChartSeriesMode = .candles,
        candleFillStyle: ChartCandleFillStyle = .hollow,
        showsSessionBands: Bool = true,
        sessionLabels: [SessionKind: String] = [:],
        schedule: SessionSchedule = .usEquities,
        dayLabelStyle: ChartDayLabelStyle = .shortDate,
        customDayLabels: [Int: String] = [:],
        previousClose: Double? = nil,
        lastPrice: Double? = nil,
        lastPriceIsUp: Bool? = nil,
        countdownText: String? = nil,
        lastRailBadgeText: String? = nil,
        isFrozen: Bool = false,
        isPastSeries: Bool = false,
        isCompactTile: Bool = false,
        showsVisibleExtremes: Bool? = nil,
        averages: [ChartAverageSpec] = [],
        bollinger: ChartBollingerSpec? = nil,
        showsVolume: Bool? = nil,
        volumeProfile: ChartVolumeProfileSpec? = nil,
        subPane: ChartSubPaneSpec? = nil,
        lines: [ChartTaggedLine] = [],
        marks: [ChartMark] = [],
        shadedZones: [ChartShadedZone] = [],
        pinnedBar: ChartPinnedBar? = nil,
        crosshair: ChartCrosshairState? = nil,
        activeTool: ChartToolSelection? = nil,
        toolOverlay: ChartToolOverlay? = nil,
        visibleRange: ClosedRange<Int>? = nil,
        gapRightBars: Double? = nil,
        includePrices: [Double] = [],
        comparisonSeries: [ChartComparisonSeries] = [],
        verticalLines: [ChartVerticalLineSpec] = [],
        customPayoff: ChartCustomPayoffSpec? = nil,
        cornerNote: String? = nil,
        emptyState: ChartEmptyStateSpec? = nil,
        accessibilitySummary: String? = nil
    ) {
        self.bars = bars
        self.interval = interval
        self.decimals = max(0, min(8, decimals))
        self.priceStep = (priceStep.isFinite && priceStep > 0) ? priceStep : 0.01
        self.seriesMode = seriesMode
        self.candleFillStyle = candleFillStyle
        self.showsSessionBands = showsSessionBands
        self.sessionLabels = sessionLabels
        self.schedule = schedule
        self.dayLabelStyle = dayLabelStyle
        self.customDayLabels = customDayLabels
        self.previousClose = previousClose
        self.lastPrice = lastPrice
        self.lastPriceIsUp = lastPriceIsUp
        self.countdownText = countdownText
        self.lastRailBadgeText = lastRailBadgeText
        self.isFrozen = isFrozen
        self.isPastSeries = isPastSeries
        self.isCompactTile = isCompactTile
        self.showsVisibleExtremes = showsVisibleExtremes
        self.averages = averages
        self.bollinger = bollinger
        self.showsVolume = showsVolume
        self.volumeProfile = volumeProfile
        self.subPane = subPane
        self.lines = lines
        self.marks = marks
        self.shadedZones = shadedZones
        self.pinnedBar = pinnedBar
        self.crosshair = crosshair
        self.activeTool = activeTool
        self.toolOverlay = toolOverlay
        self.visibleRange = visibleRange
        self.gapRightBars = gapRightBars
        self.includePrices = includePrices
        self.comparisonSeries = comparisonSeries
        self.verticalLines = verticalLines
        self.customPayoff = customPayoff
        self.cornerNote = cornerNote
        self.emptyState = emptyState
        self.accessibilitySummary = accessibilitySummary
    }

    /// Returns a copy updated with a new live tick on the forming last bar (`close`, expanded `high`/`low`, optional `volume` & `countdownText`).
    public func applyingLiveTick(
        price: Double,
        volume: Int? = nil,
        countdownText: String? = nil
    ) -> ChartCanvasModel {
        guard price.isFinite else { return self }
        var copy = self
        copy.lastPrice = price
        copy.lastPriceHasNoDirection = false
        if let prev = copy.previousClose, prev.isFinite {
            copy.lastPriceIsUp = price >= prev
        } else if let lastBar = copy.bars.last {
            copy.lastPriceIsUp = price >= lastBar.open
        }
        if let countdownText {
            copy.countdownText = countdownText
        }
        if !copy.bars.isEmpty {
            let idx = copy.bars.count - 1
            let old = copy.bars[idx]
            copy.bars[idx] = Bar(
                timestamp: old.timestamp,
                open: old.open,
                high: max(old.high, price),
                low: min(old.low, price),
                close: price,
                volume: volume ?? old.volume,
                vwap: old.vwap,
                tradeCount: old.tradeCount,
                interval: old.interval,
                session: old.session,
                tradeDayOffset: old.tradeDayOffset
            )
        }
        return copy
    }
}
