import Foundation
import Synchronization

/// Axis-aligned rectangle in framework-free chart points (`CHART-KIT-SPEC.md`).
public struct ChartBox: Sendable, Hashable, Codable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double = 0.0, y: Double = 0.0, width: Double, height: Double) {
        self.x = x.isFinite ? x : 0.0
        self.y = y.isFinite ? y : 0.0
        self.width = width.isFinite ? max(0.0, width) : 0.0
        self.height = height.isFinite ? max(0.0, height) : 0.0
    }

    public init(x: Double = 0.0, y: Double = 0.0, w: Double, h: Double) {
        self.init(x: x, y: y, width: w, height: h)
    }

    public var w: Double { width }
    public var h: Double { height }
    public var minX: Double { x }
    public var maxX: Double { x + width }
    public var minY: Double { y }
    public var maxY: Double { y + height }

    internal var sanitized: ChartBox {
        ChartBox(x: x, y: y, width: width, height: height)
    }
}

/// 2D point in framework-free chart coordinates.
public struct ChartPoint: Sendable, Hashable, Codable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// Vertical line segment in framework-free chart coordinates (used for candle wicks and separators).
public struct VerticalSegment: Sendable, Hashable, Codable {
    public let index: Int
    public let x: Double
    public let y0: Double
    public let y1: Double

    public init(index: Int, x: Double, y0: Double, y1: Double) {
        self.index = index
        self.x = x
        self.y0 = y0
        self.y1 = y1
    }
}

/// Bar-indexed rectangle in framework-free chart coordinates (used for candle bodies and volume columns).
public struct BarColumnRect: Sendable, Hashable, Codable {
    public let index: Int
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(index: Int, x: Double, y: Double, width: Double, height: Double) {
        self.index = index
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxY: Double { y + height }
}

/// Primary rendering mode for a price series (`CHART-KIT-SPEC.md`).
public enum ChartMode: String, Sendable, Hashable, Codable, CaseIterable {
    case candles
    case line
}

/// Horizontal label placement side for visible high/low callouts.
public enum HorizontalSide: String, Sendable, Hashable, Codable {
    case left = "l"
    case right = "r"
}

/// Formatting style for intraday trade-date boundary ticks and separators.
public enum ChartDayLabelStyle: String, Sendable, Hashable, Codable {
    /// Short calendar label such as `"Dec 4"` (`TradeDate.shortLabel`).
    case shortDate
}

/// Configuration options for `ChartGeometry.frame(bars:box:options:)` (`CHART-KIT-SPEC.md`).
public struct ChartFrameOptions: Sendable, Hashable, Codable {
    public var showVolume: Bool
    public var volumeFraction: Double
    public var padTop: Double
    public var padBottom: Double
    public var axisWidth: Double
    public var movingAverages: [Int]
    public var includePrices: [Double]
    public var fromIndex: Int?
    public var toIndex: Int?
    public var gapRight: Double
    public var maxBarWidth: Double
    public var minStep: Double
    public var decimals: Int
    public var mode: ChartMode
    public var previousClose: Double?
    public var targetYTicks: Int
    public var interval: BarInterval?
    public var dayLabelStyle: ChartDayLabelStyle
    /// Names of days in place of their dates, by `ChartGeometry.dayLabelKey(of:schedule:)`.
    public var customDayLabels: [Int: String]
    public var schedule: SessionSchedule
    /// Whether the frame also has its candles and averages as the path texts of the prototype. A chart that is drawn has no use for
    /// them, and they cost more than all the rest.
    public var writesPaths = true

    public init(
        showVolume: Bool = true,
        volumeFraction: Double = 0.18,
        padTop: Double = 16.0,
        padBottom: Double = 8.0,
        axisWidth: Double = 0.0,
        movingAverages: [Int] = [],
        includePrices: [Double] = [],
        fromIndex: Int? = nil,
        toIndex: Int? = nil,
        gapRight: Double = 2.0,
        maxBarWidth: Double = 14.0,
        minStep: Double = 2.0,
        decimals: Int = 2,
        mode: ChartMode = .candles,
        previousClose: Double? = nil,
        targetYTicks: Int = 6,
        interval: BarInterval? = nil,
        dayLabelStyle: ChartDayLabelStyle = .shortDate,
        customDayLabels: [Int: String] = [:],
        schedule: SessionSchedule = .usEquities
    ) {
        self.showVolume = showVolume
        self.volumeFraction = volumeFraction
        self.padTop = padTop
        self.padBottom = padBottom
        self.axisWidth = axisWidth
        self.movingAverages = movingAverages
        self.includePrices = includePrices
        self.fromIndex = fromIndex
        self.toIndex = toIndex
        self.gapRight = gapRight
        self.maxBarWidth = maxBarWidth
        self.minStep = minStep
        self.decimals = decimals
        self.mode = mode
        self.previousClose = previousClose
        self.targetYTicks = targetYTicks
        self.interval = interval
        self.dayLabelStyle = dayLabelStyle
        self.customDayLabels = customDayLabels
        self.schedule = schedule
    }
}

/// Precomputed SVG path strings and Core Graphics structured primitives for a `ChartFrame`.
public struct ChartPaths: Sendable, Hashable, Codable {
    public let upBody: String
    public let downBody: String
    public let upWick: String
    public let downWick: String
    public let volUp: String
    public let volDown: String
    public let ma: [Int: String]
    public let line: String
    public let area: String

    public let upBodies: [BarColumnRect]
    public let downBodies: [BarColumnRect]
    public let upWicks: [VerticalSegment]
    public let downWicks: [VerticalSegment]
    public let volumeUpBars: [BarColumnRect]
    public let volumeDownBars: [BarColumnRect]
    public let closePoints: [ChartPoint]
    public let maPolylines: [Int: [[ChartPoint]]]

    public init(
        upBody: String = "",
        downBody: String = "",
        upWick: String = "",
        downWick: String = "",
        volUp: String = "",
        volDown: String = "",
        ma: [Int: String] = [:],
        line: String = "",
        area: String = "",
        upBodies: [BarColumnRect] = [],
        downBodies: [BarColumnRect] = [],
        upWicks: [VerticalSegment] = [],
        downWicks: [VerticalSegment] = [],
        volumeUpBars: [BarColumnRect] = [],
        volumeDownBars: [BarColumnRect] = [],
        closePoints: [ChartPoint] = [],
        maPolylines: [Int: [[ChartPoint]]] = [:]
    ) {
        self.upBody = upBody
        self.downBody = downBody
        self.upWick = upWick
        self.downWick = downWick
        self.volUp = volUp
        self.volDown = volDown
        self.ma = ma
        self.line = line
        self.area = area
        self.upBodies = upBodies
        self.downBodies = downBodies
        self.upWicks = upWicks
        self.downWicks = downWicks
        self.volumeUpBars = volumeUpBars
        self.volumeDownBars = volumeDownBars
        self.closePoints = closePoints
        self.maPolylines = maPolylines
    }
}

/// Round Y-axis price tick guaranteed to stay at least 28 pt from neighboring price ticks.
public struct PriceTick: Sendable, Hashable, Codable {
    public let y: Double
    public let price: Double
    public let label: String

    public init(y: Double, price: Double, label: String) {
        self.y = y
        self.price = price
        self.label = label
    }
}

/// X-axis time/date tick guaranteed to stay at least 64 pt from neighboring time ticks.
public struct TimeTick: Sendable, Hashable, Codable {
    public let x: Double
    public let label: String
    public let isMajor: Bool
    public let barIndex: Int

    public init(x: Double, label: String, isMajor: Bool, barIndex: Int) {
        self.x = x
        self.label = label
        self.isMajor = isMajor
        self.barIndex = barIndex
    }

    public var major: Bool { isMajor }
}

/// Shaded background band marking contiguous bars outside the regular US session (`HOURS-SPEC.md`).
public struct ChartSessionBand: Sendable, Hashable, Codable {
    public let x: Double
    public let width: Double
    public let session: SessionKind

    public init(x: Double, width: Double, session: SessionKind) {
        self.x = x
        self.width = width
        self.session = session
    }

    public var w: Double { width }
}

/// Vertical intraday separator placed where the `HOURS-SPEC.md` trade date rolls (`8:00 PM` ET, or `6:00 PM` ET Sunday).
public struct ChartDaySeparator: Sendable, Hashable, Codable {
    public let x: Double
    public let label: String
    /// The trade date that begins here.
    public let tradeDate: TradeDate

    public init(x: Double, label: String, tradeDate: TradeDate) {
        self.x = x
        self.label = label
        self.tradeDate = tradeDate
    }
}

/// Callout mark for the highest high or lowest low among the visible bars.
public struct PriceExtremeMark: Sendable, Hashable, Codable {
    public let index: Int
    public let x: Double
    public let y: Double
    public let price: Double
    public let label: String
    public let side: HorizontalSide

    public init(
        index: Int,
        x: Double,
        y: Double,
        price: Double,
        label: String,
        side: HorizontalSide
    ) {
        self.index = index
        self.x = x
        self.y = y
        self.price = price
        self.label = label
        self.side = side
    }
}

/// Callout mark for the last visible bar's close.
public struct LastBarMark: Sendable, Hashable, Codable {
    public let index: Int
    public let x: Double
    public let y: Double
    public let price: Double
    public let label: String
    public let isUp: Bool

    public init(
        index: Int,
        x: Double,
        y: Double,
        price: Double,
        label: String,
        isUp: Bool
    ) {
        self.index = index
        self.x = x
        self.y = y
        self.price = price
        self.label = label
        self.isUp = isUp
    }

    public var up: Bool { isUp }
}

/// Complete, immutable, `Sendable` coordinate frame and geometry for a price chart (`CHART-KIT-SPEC.md`).
public struct ChartFrame: Sendable, Hashable, Codable {
    public let box: ChartBox
    public let plot: ChartBox
    public let volumeBox: ChartBox?
    public let visibleCount: Int
    public let fromIndex: Int
    public let toIndex: Int
    public let step: Double
    public let barWidth: Double
    public let minPrice: Double
    public let maxPrice: Double
    public let baseY: Double
    public let decimals: Int
    public let paths: ChartPaths
    public let yTicks: [PriceTick]
    public let xTicks: [TimeTick]
    public let bands: [ChartSessionBand]
    public let separators: [ChartDaySeparator]
    public let highMark: PriceExtremeMark
    public let lowMark: PriceExtremeMark
    public let lastMark: LastBarMark

    internal let yTop: Double
    internal let priceScaleY: Double

    public init(
        box: ChartBox,
        plot: ChartBox,
        volumeBox: ChartBox?,
        visibleCount: Int,
        fromIndex: Int,
        toIndex: Int,
        step: Double,
        barWidth: Double,
        minPrice: Double,
        maxPrice: Double,
        baseY: Double,
        decimals: Int,
        yTop: Double,
        priceScaleY: Double,
        paths: ChartPaths,
        yTicks: [PriceTick],
        xTicks: [TimeTick],
        bands: [ChartSessionBand],
        separators: [ChartDaySeparator],
        highMark: PriceExtremeMark,
        lowMark: PriceExtremeMark,
        lastMark: LastBarMark
    ) {
        self.box = box
        self.plot = plot
        self.volumeBox = volumeBox
        self.visibleCount = visibleCount
        self.fromIndex = fromIndex
        self.toIndex = toIndex
        self.step = step
        self.barWidth = barWidth
        self.minPrice = minPrice
        self.maxPrice = maxPrice
        self.baseY = baseY
        self.decimals = decimals
        self.yTop = yTop
        self.priceScaleY = priceScaleY
        self.paths = paths
        self.yTicks = yTicks
        self.xTicks = xTicks
        self.bands = bands
        self.separators = separators
        self.highMark = highMark
        self.lowMark = lowMark
        self.lastMark = lastMark
    }

    // Aliases matching `CHART-KIT-SPEC.md` field names
    public var vol: ChartBox? { volumeBox }
    public var n: Int { visibleCount }
    public var from: Int { fromIndex }
    public var to: Int { toIndex }
    public var barW: Double { barWidth }
    public var min: Double { minPrice }
    public var max: Double { maxPrice }
    public var seps: [ChartDaySeparator] { separators }
    public var hi: PriceExtremeMark { highMark }
    public var lo: PriceExtremeMark { lowMark }
    public var last: LastBarMark { lastMark }

    /// Exact X coordinate of bar center `index`.
    public func x(forBarAt index: Int) -> Double {
        plot.x + (Double(index - fromIndex) + 0.5) * step
    }

    /// Exact Y coordinate for `price`.
    public func y(forPrice price: Double) -> Double {
        let clean = price.isFinite ? price : minPrice
        return yTop + (maxPrice - clean) * priceScaleY
    }

    /// Exact price inverse for `y` (`abs(y(forPrice: price(atY: py)) - py) <= 0.01`).
    public func price(atY py: Double) -> Double {
        let clean = py.isFinite ? py : yTop
        guard priceScaleY > 0 else { return (minPrice + maxPrice) / 2.0 }
        return maxPrice - (clean - yTop) / priceScaleY
    }

    /// Clamps `px` to the nearest visible bar index in `fromIndex...toIndex` (`-1` when `visibleCount == 0`).
    public func barIndex(atX px: Double) -> Int {
        guard visibleCount > 0, step > 0 else { return -1 }
        let clean = px.isFinite ? px : plot.x
        let raw = fromIndex + Int(floor((clean - plot.x) / step))
        return Swift.min(Swift.max(raw, fromIndex), toIndex)
    }
}

// MARK: - Overlay, Profile, Sparkline, Depth & Day-Axis Value Types

/// Vertical risk/reward zone rectangle between two prices clamped to `frame.plot` (`KC.zone`).
public struct ChartPriceZone: Sendable, Hashable, Codable {
    public let y: Double
    public let height: Double

    public init(y: Double, height: Double) {
        self.y = y
        self.height = height
    }

    public var h: Double { height }
}

/// Snapped crosshair coordinates and formatted price readout (`KC.cross`).
public struct ChartCrosshair: Sendable, Hashable, Codable {
    public let barIndex: Int
    public let x: Double
    public let y: Double
    public let price: Double
    public let priceLabel: String
    public let isInsidePlot: Bool
    public let isInsideVolume: Bool

    public init(
        barIndex: Int,
        x: Double,
        y: Double,
        price: Double,
        priceLabel: String,
        isInsidePlot: Bool,
        isInsideVolume: Bool
    ) {
        self.barIndex = barIndex
        self.x = x
        self.y = y
        self.price = price
        self.priceLabel = priceLabel
        self.isInsidePlot = isInsidePlot
        self.isInsideVolume = isInsideVolume
    }

    public var i: Int { barIndex }
    public var inside: Bool { isInsidePlot }
    public var inVol: Bool { isInsideVolume }
}

/// Formatted OHLCV + change readout strings using `U+2212` minus (`KC.readout`).
public struct BarReadout: Sendable, Hashable, Codable {
    public let time: String
    public let open: String
    public let high: String
    public let low: String
    public let close: String
    public let change: String
    public let changePercent: String
    public let volume: String
    public let direction: Int

    public init(
        time: String,
        open: String,
        high: String,
        low: String,
        close: String,
        change: String,
        changePercent: String,
        volume: String,
        direction: Int
    ) {
        self.time = time
        self.open = open
        self.high = high
        self.low = low
        self.close = close
        self.change = change
        self.changePercent = changePercent
        self.volume = volume
        self.direction = direction
    }

    /// `−0.59 (−0.32%)`; a dash for a bar whose predecessor is not known.
    public var changeSummary: String {
        change == KeelFormat.emDash ? change : "\(change) (\(changePercent))"
    }
}

/// Input price/size bin for Volume Profile (`reqHistogramData` or local intraday aggregation).
public struct VolumeProfileBin: Sendable, Hashable, Codable {
    public let price: Double
    public let size: Double

    public init(price: Double, size: Double) {
        self.price = price
        self.size = size
    }
}

/// Positioned horizontal volume-at-price bar growing leftward from the plot's right edge.
public struct VolumeProfileRow: Sendable, Hashable, Codable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    public let price: Double
    public let size: Double
    public let isPointOfControl: Bool

    public init(
        x: Double,
        y: Double,
        width: Double,
        height: Double,
        price: Double,
        size: Double,
        isPointOfControl: Bool
    ) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.price = price
        self.size = size
        self.isPointOfControl = isPointOfControl
    }

    public var poc: Bool { isPointOfControl }
}

/// Volume-at-price overlay geometry (`KC.profile`).
public struct VolumeProfileGeometry: Sendable, Hashable, Codable {
    public let rows: [VolumeProfileRow]
    public let path: String

    public init(rows: [VolumeProfileRow], path: String) {
        self.rows = rows
        self.path = path
    }

    public var pointOfControl: VolumeProfileRow? {
        rows.first(where: \.isPointOfControl)
    }
}

/// Compact sparkline geometry (`KC.spark`).
public struct SparklineGeometry: Sendable, Hashable, Codable {
    public let line: String
    public let area: String
    public let points: [ChartPoint]
    public let lastX: Double
    public let lastY: Double
    public let baseY: Double
    public let isUp: Bool
    /// Where a price that is no trade, such as an order's, stands in the scale of the line.
    public let levelY: Double?

    public init(
        line: String,
        area: String,
        points: [ChartPoint],
        lastX: Double,
        lastY: Double,
        baseY: Double,
        isUp: Bool,
        levelY: Double? = nil
    ) {
        self.levelY = levelY
        self.line = line
        self.area = area
        self.points = points
        self.lastX = lastX
        self.lastY = lastY
        self.baseY = baseY
        self.isUp = isUp
    }
}

/// Depth ladder bar-width scaling mode (`KC.depth`).
public enum DepthBarScaleMode: String, Sendable, Hashable, Codable {
    case cumulative
    case size
}

/// Single computed row of an order-book depth ladder.
public struct DepthLadderRow: Sendable, Hashable, Codable {
    public let price: Double
    public let size: Int
    public let cumulativeSize: Int
    public let normalizedWidth: Double
    public let marketMaker: String

    public init(
        price: Double,
        size: Int,
        cumulativeSize: Int,
        normalizedWidth: Double,
        marketMaker: String
    ) {
        self.price = price
        self.size = size
        self.cumulativeSize = cumulativeSize
        self.normalizedWidth = normalizedWidth
        self.marketMaker = marketMaker
    }
}

/// Computed depth ladder geometry for Level 2 / top-of-book displays (`KC.depth`).
public struct DepthLadderGeometry: Sendable, Hashable, Codable {
    public let bids: [DepthLadderRow]
    public let asks: [DepthLadderRow]
    public let spread: Double?
    public let midpoint: Double?
    public let maxCumulativeSize: Int

    public init(
        bids: [DepthLadderRow],
        asks: [DepthLadderRow],
        spread: Double?,
        midpoint: Double?,
        maxCumulativeSize: Int
    ) {
        self.bids = bids
        self.asks = asks
        self.spread = spread
        self.midpoint = midpoint
        self.maxCumulativeSize = maxCumulativeSize
    }
}

/// Tick alignment along the 24-hour replay timeline axis (`KC.dayAxis`).
public enum AxisTickAlignment: String, Sendable, Hashable, Codable {
    case start
    case middle
    case end
}

/// Session band along the 24-hour replay timeline (`KC.dayAxis`).
public struct DayAxisBand: Sendable, Hashable, Codable {
    public let x: Double
    public let width: Double
    public let session: SessionKind

    public init(x: Double, width: Double, session: SessionKind) {
        self.x = x
        self.width = width
        self.session = session
    }
}

/// Clock tick along the 24-hour replay timeline (`KC.dayAxis`).
public struct DayAxisTick: Sendable, Hashable, Codable {
    public let x: Double
    public let label: String
    public let alignment: AxisTickAlignment

    public init(x: Double, label: String, alignment: AxisTickAlignment) {
        self.x = x
        self.label = label
        self.alignment = alignment
    }
}

/// 24-hour replay timeline running left-to-right from `8:00 PM` ET the previous evening to `8:00 PM` ET (`HOURS-SPEC.md`, `KC.dayAxis`).
public struct DayAxisGeometry: Sendable, Hashable, Codable {
    public let box: ChartBox
    public let bands: [DayAxisBand]
    public let ticks: [DayAxisTick]

    public init(box: ChartBox, bands: [DayAxisBand], ticks: [DayAxisTick]) {
        self.box = box
        self.bands = bands
        self.ticks = ticks
    }

    /// Maps an Eastern minute-of-day (`0..<1440`, where `1200` = `8:00 PM` left edge and `1199` = `7:59 PM` right edge) to X.
    public func x(forMinuteOfDay minute: Int) -> Double {
        let elapsed = (((minute + 240) % 1_440) + 1_440) % 1_440
        return box.x + (Double(elapsed) / 1_440.0) * box.width
    }

    /// Inverse mapping from pointer X back to Eastern minute-of-day (`0..<1440`).
    public func minuteOfDay(atX px: Double) -> Int {
        guard box.width > 0 else { return 1_200 }
        let clean = px.isFinite ? px : box.x
        let rawElapsed = Int(((clean - box.x) / box.width * 1_440.0).rounded())
        let clampedElapsed = min(max(rawElapsed, 0), 1_439)
        return (clampedElapsed + 1_200) % 1_440
    }
}

/// Round tick-step calculation result (`KC.nice`).
public struct NiceTickScale: Sendable, Hashable, Codable {
    public let step: Double
    public let ticks: [Double]

    public init(step: Double, ticks: [Double]) {
        self.step = step
        self.ticks = ticks
    }
}

// MARK: - ChartGeometry Namespace

/// Framework-free pure chart geometry, scales, ticks, overlays, volume profile, and grid layout (`CHART-KIT-SPEC.md`).
public enum ChartGeometry: Sendable {
    /// Minimum vertical distance in points between Y-axis price tick labels (`CHART-KIT-SPEC.md`).
    public static let minPriceTickGap: Double = 28.0
    /// Minimum horizontal distance in points between X-axis time tick labels (`CHART-KIT-SPEC.md`).
    public static let minTimeTickGap: Double = 64.0
    /// Minimum horizontal inset in points between an X-axis label center and plot sides (`CHART-KIT-SPEC.md`).
    public static let minTimeEdgeInset: Double = 20.0

    private static let intradayTickStridesSeconds: [Int] =
        [5, 10, 15, 30] + [1, 2, 5, 10, 15, 30, 60, 120, 240, 360, 720].map { $0 * 60 }
    /// `"1:48:15 PM"` is wider than `"1:48"`.
    private static let minSecondsTickGap = 84.0

    // MARK: - Primary Chart Frame & Mini Frame

    /// Computes complete candle/line chart geometry, paths, ticks, session bands, day separators, and extremes (`KC.frame`).
    public static func frame(
        bars: [Bar],
        box: ChartBox,
        options: ChartFrameOptions = ChartFrameOptions()
    ) -> ChartFrame {
        buildFrame(bars: bars, box: box, options: options, isMini: false)
    }

    /// Computes a lightweight thumbnail/grid-tile frame with no volume strip or axis ticks (`KC.mini`).
    public static func mini(
        bars: [Bar],
        box: ChartBox,
        mode: ChartMode = .line,
        previousClose: Double? = nil,
        decimals: Int = 2
    ) -> ChartFrame {
        let opts = ChartFrameOptions(
            showVolume: false,
            padTop: 4.0,
            padBottom: 4.0,
            gapRight: 0.0,
            minStep: mode == .line ? 0.0 : 2.0,
            decimals: decimals,
            mode: mode,
            previousClose: previousClose
        )
        return buildFrame(bars: bars, box: box, options: opts, isMini: true)
    }

    // MARK: - Multi-Chart Grid & Lens

    /// Computes the 1–16 multi-chart `Charts` grid layout, optionally magnifying `lensFocus` by `lensFactor` (`KC.grid` / `KC.lens`).
    public static func grid(
        count: Int,
        box: ChartBox,
        gap: Double = GridLayout.defaultGap,
        lensFocus: Int? = nil,
        lensFactor: Double = GridLayout.defaultLensFactor
    ) -> [CellRect] {
        GridLayout.cells(
            count: count,
            box: box,
            gap: gap,
            lensFocus: lensFocus,
            lensFactor: lensFactor
        )
    }

    /// Convenience alias for `grid(count:box:gap:lensFocus:lensFactor:)` when `focus >= 0`.
    public static func lens(
        count: Int,
        box: ChartBox,
        gap: Double = GridLayout.defaultGap,
        focus: Int,
        factor: Double = GridLayout.defaultLensFactor
    ) -> [CellRect] {
        GridLayout.cells(
            count: count,
            box: box,
            gap: gap,
            lensFocus: focus >= 0 ? focus : nil,
            lensFactor: factor
        )
    }

    // MARK: - Overlays, Readouts & Volume Profile

    /// De-collides horizontal chart price lines and their labels inside `frame.plot` (`KC.levels`).
    public static func levels(
        in frame: ChartFrame,
        items: [ChartPriceLevel],
        minGap: Double = 20.0,
        bounds: ClosedRange<Double>? = nil
    ) -> [PlacedChartPriceLevel] {
        LevelSpreader.spreadChartLevels(in: frame, items: items, minGap: minGap, bounds: bounds)
    }

    /// Computes the vertical rectangle `{y, height}` between two prices clamped to `frame.plot` (`KC.zone`).
    public static func zone(
        in frame: ChartFrame,
        priceA: Double,
        priceB: Double
    ) -> ChartPriceZone {
        let top = frame.plot.minY
        let bot = frame.plot.maxY
        let ya = min(max(frame.y(forPrice: priceA.isFinite ? priceA : frame.minPrice), top), bot)
        let yb = min(max(frame.y(forPrice: priceB.isFinite ? priceB : frame.minPrice), top), bot)
        return ChartPriceZone(
            y: round1(min(ya, yb)),
            height: round1(abs(yb - ya))
        )
    }

    /// Snaps pointer `(px, py)` to the nearest visible bar center on X and free clamped price on Y (`KC.cross`).
    public static func crosshair(
        in frame: ChartFrame,
        px: Double,
        py: Double
    ) -> ChartCrosshair {
        let p = frame.plot
        let cleanX = px.isFinite ? px : p.minX
        let cleanY = py.isFinite ? py : p.minY
        let barIdx = frame.barIndex(atX: cleanX)
        let clampedY = min(max(cleanY, p.minY), p.maxY)
        let rawPrice = frame.price(atY: clampedY)
        let factor = pow(10.0, Double(frame.decimals))
        let roundedPrice = (rawPrice * factor).rounded() / factor
        let snappedX = barIdx < 0
            ? min(max(cleanX, p.minX), p.maxX)
            : frame.x(forBarAt: barIdx)

        let inX = px.isFinite && px >= p.minX && px <= p.maxX
        let hasBars = frame.visibleCount > 0 && barIdx >= 0
        let insidePlot = hasBars && inX && py.isFinite && py >= p.minY && py <= p.maxY
        let insideVol: Bool
        if let vol = frame.volumeBox, hasBars, inX, py.isFinite {
            insideVol = py > p.maxY && py <= vol.maxY
        } else {
            insideVol = false
        }

        return ChartCrosshair(
            barIndex: barIdx,
            x: round1(snappedX),
            y: round1(clampedY),
            price: roundedPrice,
            priceLabel: KeelFormat.price(roundedPrice, upTo: frame.decimals),
            isInsidePlot: insidePlot,
            isInsideVolume: insideVol
        )
    }

    /// `"1:48 PM"`, and `"1:48:05 PM"` where bars are shorter than a minute.
    public static func clockLabel(_ wall: EasternWallTime, interval: BarInterval) -> String {
        guard let seconds = interval.durationSeconds, seconds < 60 else { return wall.timeLabel }
        return KeelFormat.timeOfDay(minute: wall.minuteOfDay, second: wall.second)
    }

    /// Formats a single bar's OHLCV and change against the previous bar's close using `U+2212` (`KC.readout`). `closeBefore` is
    /// the close of the bar that came before the first one; without it the first bar has no change.
    public static func readout(
        bars: [Bar],
        at index: Int,
        closeBefore: Double? = nil,
        decimals: Int = 2
    ) -> BarReadout {
        let dp = max(0, min(8, decimals))
        guard bars.indices.contains(index) else {
            return BarReadout(
                time: "",
                open: KeelFormat.emDash,
                high: KeelFormat.emDash,
                low: KeelFormat.emDash,
                close: KeelFormat.emDash,
                change: KeelFormat.emDash,
                changePercent: KeelFormat.emDash,
                volume: KeelFormat.emDash,
                direction: 0
            )
        }

        let bar = bars[index]
        let reference = index > 0 ? bars[index - 1].close : closeBefore.flatMap { $0.isFinite ? $0 : nil }
        let ref = reference ?? bar.close
        let delta = bar.close - ref
        let roundingScale = pow(10.0, Double(dp))
        let roundedDelta = (delta * roundingScale).rounded() / roundingScale
        let isFlat = roundedDelta == 0.0
        let direction = isFlat ? 0 : (roundedDelta > 0 ? 1 : -1)
        let pct = abs(ref) > 1e-12 ? (delta / ref) * 100.0 : 0.0

        let wall = EasternWallTime(date: bar.timestamp)
        let timeString: String
        switch bar.interval {
        case .day1, .week1:
            timeString = wall.calendarDate.shortLabel
        case .month1, .quarter1:
            let monthPart = wall.calendarDate.shortLabel.split(separator: " ").first.map(String.init) ?? ""
            timeString = "\(monthPart) \(wall.calendarDate.year)"
        case .year1:
            timeString = String(wall.calendarDate.year)
        default:
            timeString = clockLabel(wall, interval: bar.interval)
        }

        return BarReadout(
            time: timeString,
            open: KeelFormat.price(bar.open, upTo: dp),
            high: KeelFormat.price(bar.high, upTo: dp),
            low: KeelFormat.price(bar.low, upTo: dp),
            close: KeelFormat.price(bar.close, upTo: dp),
            change: reference == nil ? KeelFormat.emDash
                : isFlat ? KeelFormat.price(0.0, upTo: dp) : KeelFormat.signed(delta, decimals: KeelFormat.decimals(of: delta, upTo: dp)),
            changePercent: reference == nil ? KeelFormat.emDash
                : isFlat ? KeelFormat.percent(0.0, decimals: 2, signed: false) : KeelFormat.percent(pct, decimals: 2, signed: true),
            volume: KeelFormat.volume(bar.volume),
            direction: direction
        )
    }

    /// Computes horizontal volume-at-price bars growing leftward from `frame.plot.maxX`, marking the Point of Control (`KC.profile`).
    public static func volumeProfile(
        bins: [VolumeProfileBin],
        in frame: ChartFrame,
        maxWidth: Double? = nil
    ) -> VolumeProfileGeometry {
        let p = frame.plot
        let right = p.maxX
        let bottom = p.maxY

        let sortedValidBins = bins
            .filter { $0.price.isFinite && $0.size.isFinite && $0.size >= 0.0 }
            .sorted { $0.price > $1.price }

        var validBins: [VolumeProfileBin] = []
        validBins.reserveCapacity(sortedValidBins.count)
        for bin in sortedValidBins {
            if let last = validBins.last, abs(last.price - bin.price) <= 1e-9 {
                validBins[validBins.count - 1] = VolumeProfileBin(
                    price: last.price,
                    size: last.size + bin.size
                )
            } else {
                validBins.append(bin)
            }
        }

        guard !validBins.isEmpty, p.width > 0, p.height > 0 else {
            return VolumeProfileGeometry(rows: [], path: "")
        }

        var maxSize = 0.0
        var pocIndex = -1
        var minPriceGap = Double.greatestFiniteMagnitude

        for (idx, bin) in validBins.enumerated() {
            if bin.size > maxSize {
                maxSize = bin.size
                pocIndex = idx
            }
            if idx > 0 {
                let priceDelta = validBins[idx - 1].price - bin.price
                if priceDelta > 1e-9 {
                    minPriceGap = min(minPriceGap, priceDelta)
                }
            }
        }
        if !minPriceGap.isFinite || minPriceGap <= 0 {
            minPriceGap = max(1e-6, (frame.maxPrice - frame.minPrice) / 24.0)
        }

        let requestedMax = maxWidth ?? (p.width / 4.0)
        let clampedMaxWidth = min(max(0.0, requestedMax.isFinite ? requestedMax : (p.width / 4.0)), p.width)

        var rows: [VolumeProfileRow] = []
        var pathParts: [String] = []
        rows.reserveCapacity(validBins.count)

        for (idx, bin) in validBins.enumerated() {
            let upperNeighborMid = idx > 0
                ? (validBins[idx - 1].price + bin.price) / 2.0
                : (bin.price + minPriceGap / 2.0)
            let lowerNeighborMid = (idx + 1 < validBins.count)
                ? (bin.price + validBins[idx + 1].price) / 2.0
                : (bin.price - minPriceGap / 2.0)

            let yt = min(max(frame.y(forPrice: upperNeighborMid), p.minY), bottom)
            let yb = min(max(frame.y(forPrice: lowerNeighborMid), p.minY), bottom)
            guard yb - yt >= 0.5 else { continue }

            let w = maxSize > 0 ? round1((bin.size / maxSize) * clampedMaxWidth) : 0.0
            let h = max(1.0, round1(yb - yt - 1.0))
            let yy = round1((yt + yb - h) / 2.0)
            let xx = round1(right - w)

            rows.append(
                VolumeProfileRow(
                    x: xx,
                    y: yy,
                    width: w,
                    height: h,
                    price: bin.price,
                    size: bin.size,
                    isPointOfControl: idx == pocIndex
                )
            )
            if w > 0 {
                pathParts.append("M\(svgNumber(xx)) \(svgNumber(yy))h\(svgNumber(w))v\(svgNumber(h))h\(svgNumber(-w))z")
            }
        }

        return VolumeProfileGeometry(rows: rows, path: pathParts.joined())
    }

    /// Builds a Volume Profile histogram locally from OHLCV `bars` across `binCount` price buckets.
    public static func buildVolumeProfileBins(
        from bars: [Bar],
        binCount: Int = 24,
        decimals: Int = 2
    ) -> [VolumeProfileBin] {
        let count = max(1, binCount)
        guard !bars.isEmpty else { return [] }

        var lowest = Double.greatestFiniteMagnitude
        var highest = -Double.greatestFiniteMagnitude
        for bar in bars {
            if bar.low.isFinite { lowest = min(lowest, bar.low) }
            if bar.high.isFinite { highest = max(highest, bar.high) }
        }
        guard lowest.isFinite, highest.isFinite else { return [] }

        let span = highest - lowest
        let step = span > 1e-9 ? (span / Double(count)) : 1.0
        let factor = pow(10.0, Double(max(0, min(8, decimals))))

        var sizes = Array(repeating: 0.0, count: count)
        for bar in bars where bar.volume > 0 {
            let typical = (bar.high + bar.low + bar.close) / 3.0
            let bucket = span > 1e-9
                ? min(max(Int(floor((typical - lowest) / step)), 0), count - 1)
                : (count / 2)
            sizes[bucket] += Double(bar.volume)
        }

        return (0..<count).map { idx in
            let center = span > 1e-9 ? (lowest + step * (Double(idx) + 0.5)) : lowest
            let roundedPrice = (center * factor).rounded() / factor
            return VolumeProfileBin(price: roundedPrice, size: sizes[idx])
        }
    }

    // MARK: - Sparkline, Depth Ladder & 24h Day Axis

    /// Computes a compact sparkline and closed area fill in `width × height` (`KC.spark`). `level` counts in the scale only: it is
    /// no point of the line.
    public static func spark(
        values: [Double],
        width: Double,
        height: Double,
        baseline: Double? = nil,
        padding: Double = 2.0,
        level: Double? = nil
    ) -> SparklineGeometry {
        let finiteValues = values.filter(\.isFinite)
        let n = finiteValues.count
        let w = width.isFinite ? max(0.0, width) : 0.0
        let h = height.isFinite ? max(0.0, height) : 0.0
        let pad = padding.isFinite ? max(0.0, min(padding, min(w, h) / 2.0)) : 0.0
        let base = (baseline?.isFinite == true ? baseline : nil) ?? (finiteValues.first ?? 0.0)

        var lo = base
        var hi = base
        for v in finiteValues {
            if v < lo { lo = v }
            if v > hi { hi = v }
        }
        let shownLevel = level.flatMap { $0.isFinite ? $0 : nil }
        if let shownLevel {
            lo = min(lo, shownLevel)
            hi = max(hi, shownLevel)
        }

        let innerW = max(0.0, w - 2.0 * pad)
        let innerH = max(0.0, h - 2.0 * pad)
        let bot = round1(h)

        func xAt(_ i: Int) -> Double {
            pad + (n > 1 ? Double(i) / Double(n - 1) : 1.0) * innerW
        }
        func yAt(_ val: Double) -> Double {
            hi > lo ? (pad + ((hi - val) / (hi - lo)) * innerH) : (pad + innerH / 2.0)
        }

        let lastX = round1(pad + innerW)
        let lastVal = finiteValues.last ?? base
        let lastY = round1(yAt(lastVal))
        let baseY = round1(yAt(base))
        let isUp = n > 0 ? (lastVal >= base) : true

        guard n > 0 else {
            return SparklineGeometry(
                line: "",
                area: "",
                points: [],
                lastX: lastX,
                lastY: lastY,
                baseY: baseY,
                isUp: true
            )
        }

        let pts: [ChartPoint] = finiteValues.enumerated().map { idx, val in
            ChartPoint(x: round1(xAt(idx)), y: round1(yAt(val)))
        }

        let line: String
        let area: String
        if n == 1 {
            let startX = round1(pad)
            line = "M\(svgNumber(startX)) \(svgNumber(lastY))H\(svgNumber(lastX))"
            area = "\(line)L\(svgNumber(lastX)) \(svgNumber(bot))L\(svgNumber(startX)) \(svgNumber(bot))Z"
        } else {
            let coords = pts.map { "\(svgNumber($0.x)) \(svgNumber($0.y))" }
            line = "M" + coords.joined(separator: "L")
            area = "\(line)L\(svgNumber(lastX)) \(svgNumber(bot))L\(svgNumber(round1(pad))) \(svgNumber(bot))Z"
        }

        return SparklineGeometry(
            line: line,
            area: area,
            points: pts,
            lastX: lastX,
            lastY: lastY,
            baseY: baseY,
            isUp: isUp,
            levelY: shownLevel.map { round1(yAt($0)) }
        )
    }

    /// Computes normalized order-book depth ladder rows, cumulative sizes, spread, and midpoint (`KC.depth`).
    ///
    /// When either side of the book is empty, `spread` and `midpoint` are `nil` (avoiding bogus one-sided spreads, `CHART-KIT-REVIEW.md` `KC-17`).
    public static func depth(
        book: OrderBookSnapshot,
        scaleBy mode: DepthBarScaleMode = .cumulative
    ) -> DepthLadderGeometry {
        let sortedBids = book.bids
            .filter { $0.price.isFinite && $0.price >= 0.0 && $0.price < Double.greatestFiniteMagnitude / 2.0 }
            .sorted { $0.price > $1.price }
        let sortedAsks = book.asks
            .filter { $0.price.isFinite && $0.price >= 0.0 && $0.price < Double.greatestFiniteMagnitude / 2.0 }
            .sorted { $0.price < $1.price }

        var maxCum = 0
        var maxSize = 0

        func buildPartial(_ levels: [DepthLevel]) -> [(level: DepthLevel, size: Int, cum: Int)] {
            var running = 0
            return levels.map { level in
                let cleanSize = max(0, level.size)
                running += cleanSize
                maxCum = max(maxCum, running)
                maxSize = max(maxSize, cleanSize)
                return (level, cleanSize, running)
            }
        }

        let rawBids = buildPartial(sortedBids)
        let rawAsks = buildPartial(sortedAsks)

        func finalize(_ items: [(level: DepthLevel, size: Int, cum: Int)]) -> [DepthLadderRow] {
            items.map { item in
                let ratio: Double
                switch mode {
                case .cumulative:
                    ratio = maxCum > 0 ? Double(item.cum) / Double(maxCum) : 0.0
                case .size:
                    ratio = maxSize > 0 ? Double(item.size) / Double(maxSize) : 0.0
                }
                let roundedW = (ratio * 1_000.0).rounded() / 1_000.0
                return DepthLadderRow(
                    price: item.level.price,
                    size: item.size,
                    cumulativeSize: item.cum,
                    normalizedWidth: roundedW,
                    marketMaker: item.level.marketMaker
                )
            }
        }

        let bids = finalize(rawBids)
        let asks = finalize(rawAsks)

        let spread: Double?
        let mid: Double?
        if let bestBid = bids.first?.price,
           let bestAsk = asks.first?.price,
           bestBid >= 0.0,
           bestAsk > 0.0,
           bestAsk >= bestBid {
            spread = ((bestAsk - bestBid) * 1e6).rounded() / 1e6
            mid = (((bestAsk + bestBid) / 2.0) * 1e6).rounded() / 1e6
        } else {
            spread = nil
            mid = nil
        }

        return DepthLadderGeometry(
            bids: bids,
            asks: asks,
            spread: spread,
            midpoint: mid,
            maxCumulativeSize: maxCum
        )
    }

    /// Computes the 24-hour replay timeline axis from `8:00 PM` ET the evening before to `8:00 PM` ET (`HOURS-SPEC.md`, `KC.dayAxis`).
    public static func dayAxis(
        box: ChartBox,
        sessions: [(session: SessionKind, fromMinute: Int, toMinute: Int)]? = nil
    ) -> DayAxisGeometry {
        let cleanBox = box.sanitized
        let defaultSessions: [(session: SessionKind, fromMinute: Int, toMinute: Int)] = [
            (.early, 1_200, 1_260),
            (.overnight, 1_260, 240),
            (.pre, 240, 570),
            (.regular, 570, 960),
            (.after, 960, 1_200)
        ]

        let source = (sessions?.isEmpty == false) ? (sessions ?? defaultSessions) : defaultSessions
        let k = cleanBox.width / 1_440.0

        func elapsedSince8PM(_ minute: Int) -> Int {
            (((minute + 240) % 1_440) + 1_440) % 1_440
        }

        var bands: [DayAxisBand] = []
        for entry in source {
            guard entry.fromMinute != entry.toMinute else { continue }
            let t0 = elapsedSince8PM(entry.fromMinute)
            let rawT1 = elapsedSince8PM(entry.toMinute)
            let t1 = rawT1 > t0 ? rawT1 : 1_440
            let xa = round1(cleanBox.x + Double(t0) * k)
            let xb = round1(cleanBox.x + Double(t1) * k)
            let width = round1(xb - xa)
            if let last = bands.last,
               last.session == entry.session,
               abs((last.x + last.width) - xa) < 0.11 {
                bands[bands.count - 1] = DayAxisBand(
                    x: last.x,
                    width: round1(xb - last.x),
                    session: last.session
                )
            } else {
                bands.append(DayAxisBand(x: xa, width: width, session: entry.session))
            }
        }

        let strideHours = [1, 2, 4, 6, 12].first { h in
            (Double(h) * cleanBox.width) / 24.0 >= 60.0
        } ?? 24

        var ticks: [DayAxisTick] = []
        var elapsed = 0
        while elapsed <= 1_440 {
            let align: AxisTickAlignment = elapsed == 0 ? .start : (elapsed == 1_440 ? .end : .middle)
            ticks.append(
                DayAxisTick(
                    x: round1(cleanBox.x + Double(elapsed) * k),
                    label: shortClockLabel(minuteOfDay: elapsed + 1_200),
                    alignment: align
                )
            )
            elapsed += strideHours * 60
        }

        return DayAxisGeometry(box: cleanBox, bands: bands, ticks: ticks)
    }

    // MARK: - Time Synchronization & Countdown (`indexAtTime`, `timeAt`, `countdown`)

    /// Returns the Eastern wall-clock instant of `bars[index]` (clamping `index` into `0..<bars.count`), or `nil` when `bars` is empty (`KC.timeAt`).
    public static func timeAt(bars: [Bar], index: Int) -> EasternWallTime? {
        guard !bars.isEmpty else { return nil }
        let clamped = min(max(index, 0), bars.count - 1)
        return EasternWallTime(date: bars[clamped].timestamp)
    }

    /// Finds the index of the bar in `bars` containing `timestamp`, enabling cross-interval crosshair synchronization (`1m` ↔ `5m` ↔ `1h` ↔ `4h` ↔ `1D` ↔ `1W` ↔ `1M`) (`KC.indexAtTime`).
    public static func indexAtTime(
        bars: [Bar],
        at timestamp: Date,
        schedule: SessionSchedule = .usEquities
    ) -> Int? {
        indexAtTime(bars: bars, wallTime: EasternWallTime(date: timestamp), schedule: schedule)
    }

    /// The key of the trade date of `bar` in `ChartFrameOptions.customDayLabels`. It comes from the time of the bar: `tradeDayOffset`
    /// counts from the day on which the broker answered, which can be another one for each bar (`A74`).
    public static func dayLabelKey(of bar: Bar, schedule: SessionSchedule = .usEquities) -> Int {
        BarStatistics.barTradeDate(of: bar, schedule: schedule).epochDay
    }

    /// Finds the index of the bar in `bars` containing `wallTime` (`KC.indexAtTime`), handling session boundaries, half-day closes (`KC-02`), and partial current weekly bars (`KC-01`).
    public static func indexAtTime(
        bars: [Bar],
        wallTime: EasternWallTime,
        schedule: SessionSchedule = .usEquities
    ) -> Int? {
        guard let firstBar = bars.first else { return nil }
        let interval = firstBar.interval

        if interval.isIntraday {
            let targetSec = wallTime.linearSecond
            var lo = 0
            var hi = bars.count - 1
            var found = -1

            while lo <= hi {
                let mid = (lo + hi) / 2
                let midSec = EasternWallTime(date: bars[mid].timestamp).linearSecond
                if midSec <= targetSec {
                    found = mid
                    lo = mid + 1
                } else {
                    hi = mid - 1
                }
            }
            guard found >= 0 else { return nil }

            let barWall = EasternWallTime(date: bars[found].timestamp)
            let barStartSec = barWall.linearSecond
            let nominalSec = bars[found].interval.durationSeconds ?? inferredIntradaySeconds(bars)
            let sessionBoundarySec = nextSessionCutLinearSecond(from: barWall, schedule: schedule)

            var barEndSec = min(barStartSec + nominalSec, sessionBoundarySec)
            if found + 1 < bars.count {
                let nextBarSec = EasternWallTime(date: bars[found + 1].timestamp).linearSecond
                if nextBarSec > barStartSec {
                    barEndSec = min(barEndSec, nextBarSec)
                }
            }

            return targetSec < barEndSec ? found : nil
        }

        let activeSession = schedule.session(wallTime: wallTime)
        let targetDate: TradeDate
        if activeSession != .closed {
            targetDate = schedule.tradeDate(wallTime: wallTime)
        } else {
            let calDate = wallTime.calendarDate
            let rollStart = TradeDate.rollMinuteET
            guard schedule.isTradingDay(calDate), wallTime.minuteOfDay < rollStart else {
                return nil
            }
            targetDate = calDate
        }

        func barTradeDate(_ bar: Bar) -> TradeDate { BarStatistics.barTradeDate(of: bar, schedule: schedule) }

        switch interval {
        case .day1:
            var lo = 0
            var hi = bars.count - 1
            while lo <= hi {
                let mid = (lo + hi) / 2
                let midDate = barTradeDate(bars[mid])
                if midDate == targetDate {
                    return mid
                } else if midDate < targetDate {
                    lo = mid + 1
                } else {
                    hi = mid - 1
                }
            }
            return nil

        case .week1:
            guard schedule.isTradingDay(targetDate) else { return nil }
            let targetWeekKey = mondayEpochDay(of: targetDate)
            var lo = 0
            var hi = bars.count - 1
            while lo <= hi {
                let mid = (lo + hi) / 2
                let midDate = barTradeDate(bars[mid])
                let midWeekKey = mondayEpochDay(of: midDate)
                if midWeekKey == targetWeekKey {
                    return mid
                } else if midWeekKey < targetWeekKey {
                    lo = mid + 1
                } else {
                    hi = mid - 1
                }
            }
            return nil

        case .month1, .quarter1, .year1:
            guard schedule.isTradingDay(targetDate) else { return nil }
            let months = interval.composition?.count ?? 1
            let targetMonthKey = (targetDate.year * 12 + (targetDate.month - 1)) / months
            var lo = 0
            var hi = bars.count - 1
            while lo <= hi {
                let mid = (lo + hi) / 2
                let midDate = barTradeDate(bars[mid])
                let midMonthKey = (midDate.year * 12 + (midDate.month - 1)) / months
                if midMonthKey == targetMonthKey {
                    return mid
                } else if midMonthKey < targetMonthKey {
                    lo = mid + 1
                } else {
                    hi = mid - 1
                }
            }
            return nil

        default:
            return nil
        }
    }

    /// The time left in the candle that runs at `now` (`"2:14"`, `"38:00"`, `"2:08:00"`), and for daily and longer candles the time to
    /// the regular close of the trade date that runs (`"2h 08m"`, `"78h 00m"` on Christmas Day). Empty when that close is over, and for
    /// a candle of minutes while nothing trades (`KC.countdown`, `A75`).
    public static func countdown(interval: BarInterval, at now: Date, schedule: SessionSchedule = .usEquities) -> String {
        func two(_ number: Int) -> String { number < 10 ? "0\(number)" : "\(number)" }
        let wall = EasternWallTime(date: now)
        let tradeDate = schedule.tradeDate(wallTime: wall)
        guard interval.isIntraday else {
            guard let close = schedule.regularCloseMinute(on: tradeDate) else { return "" }
            let minutes = Int(ceil(tradeDate.easternDate(minuteOfDay: close).timeIntervalSince(now) / 60 - 1e-9))
            guard minutes > 0 else { return "" }
            return minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(two(minutes % 60))m"
        }
        // The candles of a session stand from its start on, so the weekend's are not cut by the hours of the Monday after it.
        guard schedule.session(wallTime: wall).isOpen,
              let session = schedule.segments(for: tradeDate).first(where: { $0.start <= wall && wall < $0.end }) else { return "" }
        let length = max(1, Int(interval.durationSeconds ?? 60))
        let inCandle = length - (wall.linearSecond - session.start.linearSecond) % length
        let left = min(inCandle, session.end.linearSecond - wall.linearSecond)
        let minutes = left % 3_600 / 60
        return left >= 3_600 ? "\(left / 3_600):\(two(minutes)):\(two(left % 60))" : "\(minutes):\(two(left % 60))"
    }

    // MARK: - Numeric Scale & Tick Utilities (`nice`, `snap`, `range`)

    /// Computes ~`targetCount` human-friendly round tick marks (`1, 2, 2.5, 5 × 10^k`) across `min...max` (`KC.nice`).
    public static func niceTicks(
        min minVal: Double,
        max maxVal: Double,
        targetCount: Int = 6
    ) -> NiceTickScale {
        var a = minVal.isFinite ? minVal : 0.0
        var b = maxVal.isFinite ? maxVal : a
        if b < a { swap(&a, &b) }
        let step = niceStep((b - a) / Double(max(1, targetCount)), preferNearest: true)
        return NiceTickScale(step: step, ticks: generateTicks(min: a, max: b, step: step))
    }

    /// Snaps `price` to the nearest multiple of `tick` (half-away-from-zero), eliminating floating-point dust and negative zero (`KC.snap`).
    public static func snap(_ price: Double, to tick: Double = 0.01) -> Double {
        guard price.isFinite, tick.isFinite, tick > 0 else { return price }
        let dp = stepDecimals(tick)
        let absRatio = abs(price) / tick
        let slack = max(1e-9, absRatio * 1e-12)
        let snappedMag = floor(absRatio + 0.5 + slack) * tick
        let signedVal = price < 0 ? -snappedMag : snappedMag
        if let exact = Double(String(format: "%.*f", dp, signedVal)), exact.isFinite {
            return exact == 0.0 ? 0.0 : exact
        }
        let factor = pow(10.0, Double(dp))
        let rounded = (signedVal * factor).rounded(.toNearestOrAwayFromZero) / factor
        return rounded == 0.0 ? 0.0 : rounded
    }

    /// Normalized position `0...1` of `value` inside `low...high` (`0.5` when the range is degenerate or non-finite) (`KC.range`).
    public static func rangePosition(low: Double, high: Double, value: Double) -> Double {
        let denom = high - low
        guard low.isFinite, high.isFinite, value.isFinite, abs(denom) > 1e-12 else {
            return 0.5
        }
        return min(max((value - low) / denom, 0.0), 1.0)
    }

    // MARK: - Internal Frame Construction & Helpers

    internal static func round1(_ value: Double) -> Double {
        guard value.isFinite else { return 0.0 }
        let r = (value * 10.0).rounded() / 10.0
        return r == 0.0 ? 0.0 : r
    }

    internal static func svgNumber(_ value: Double) -> String {
        let r = round1(value)
        guard abs(r) < 1e12 else { return String(format: "%.1f", r) }
        // Whole numbers instead of a format: a chart writes thousands of these for each frame.
        let tenths = Int((abs(r) * 10).rounded())
        let text = tenths % 10 == 0 ? String(tenths / 10) : "\(tenths / 10).\(tenths % 10)"
        return r < 0 && tenths > 0 ? "-" + text : text
    }

    internal static func stepDecimals(_ step: Double) -> Int {
        guard step.isFinite, step > 0 else { return 2 }
        var d = 0
        while d < 8 {
            let scaled = step * pow(10.0, Double(d))
            if abs(scaled - scaled.rounded()) <= 1e-9 {
                break
            }
            d += 1
        }
        return d
    }

    internal static func niceStep(_ raw: Double, preferNearest: Bool) -> Double {
        guard raw.isFinite, raw > 0 else { return 1.0 }
        let exponent = floor(log10(raw))
        let power = pow(10.0, exponent)
        let mantissa = raw / power

        let up: Double
        if mantissa <= 1.0000001 {
            up = 1.0
        } else if mantissa <= 2.0000001 {
            up = 2.0
        } else if mantissa <= 2.5000001 {
            up = 2.5
        } else if mantissa <= 5.0000001 {
            up = 5.0
        } else {
            up = 10.0
        }

        let down: Double
        switch up {
        case 10.0: down = 5.0
        case 5.0: down = 2.5
        case 2.5: down = 2.0
        default: down = 1.0
        }

        let chosen = (preferNearest && (mantissa / down) < (up / mantissa)) ? down : up
        return chosen * power
    }

    internal static func generateTicks(min minVal: Double, max maxVal: Double, step: Double) -> [Double] {
        guard step.isFinite, step > 0, minVal.isFinite, maxVal.isFinite, maxVal >= minVal else {
            return []
        }
        let dp = stepDecimals(step)
        let factor = pow(10.0, Double(dp))
        let eps = step * 1e-6

        let startK = Int(ceil((minVal - eps) / step))
        var ticks: [Double] = []
        var k = startK
        while Double(k) * step <= maxVal + eps && ticks.count < 400 {
            let val = ((Double(k) * step) * factor).rounded() / factor
            ticks.append(val == 0.0 ? 0.0 : val)
            k += 1
        }
        return ticks
    }

    internal static func pixelTicks(
        min minVal: Double,
        max maxVal: Double,
        pixelsPerUnit: Double,
        targetCount: Int,
        minPixelsApart: Double,
        maxDecimals: Int = 8
    ) -> NiceTickScale {
        guard minVal.isFinite, maxVal.isFinite, maxVal > minVal, pixelsPerUnit.isFinite, pixelsPerUnit > 0 else {
            return NiceTickScale(step: 1.0, ticks: [])
        }
        var step = niceStep((maxVal - minVal) / Double(max(1, targetCount)), preferNearest: true)
        var guardCount = 0
        while step * pixelsPerUnit < minPixelsApart + 0.2 && guardCount < 99 {
            step = niceStep(step * 1.01, preferNearest: false)
            guardCount += 1
        }
        // A mark never stands between two prices that would be written alike: with cents no step of half a cent (`A115`).
        while stepDecimals(step) > maxDecimals && guardCount < 99 {
            step = niceStep(step * 1.01, preferNearest: false)
            guardCount += 1
        }
        return NiceTickScale(step: step, ticks: generateTicks(min: minVal, max: maxVal, step: step))
    }

    // MARK: - Time Axis

    /// What the ticks, the days and the bands under the candles depend on: not on any price, so a tick changes none of it.
    private struct TimeAxisKey: Equatable, Sendable {
        struct Place: Equatable, Sendable {
            let time: Date
            let session: String?
        }

        let places: [Place]
        /// The newest candle there is: dates and years are written where the chart shows another one.
        let newest: Date?
        let from: Int
        let step: Double
        let x: Double
        let width: Double
        let interval: BarInterval
        let dayLabelStyle: ChartDayLabelStyle
        let customDayLabels: [Int: String]
        let schedule: SessionSchedule

        init(bars: [Bar], from: Int, to: Int, step: Double, plot: ChartBox, options: ChartFrameOptions) {
            places = bars[max(0, from - 1)...to].map { Place(time: $0.timestamp, session: $0.session) }
            newest = bars.last?.timestamp
            self.from = from
            self.step = step
            x = plot.x
            width = plot.width
            interval = options.interval ?? bars[from].interval
            dayLabelStyle = options.dayLabelStyle
            customDayLabels = options.customDayLabels
            schedule = options.schedule
        }
    }

    private struct TimeAxis: Sendable {
        let ticks: [TimeTick]
        let bands: [ChartSessionBand]
        let separators: [ChartDaySeparator]
    }

    /// Those of the last charts, newest first: a page of small charts has a dozen, and the large one is worked out twice.
    private static let timeAxes = Mutex<[(key: TimeAxisKey, axis: TimeAxis)]>([])

    private static func buildFrame(
        bars: [Bar],
        box: ChartBox,
        options: ChartFrameOptions,
        isMini: Bool
    ) -> ChartFrame {
        let b = box.sanitized
        let totalBars = bars.count
        let dp = max(0, min(8, options.decimals))
        let lineMode = options.mode == .line
        let prevClose = (options.previousClose?.isFinite == true) ? options.previousClose : nil

        let clampedAxisW = min(max(options.axisWidth.isFinite ? options.axisWidth : 0.0, 0.0), b.width)
        let plotW = b.width >= 1.0 ? max(1.0, b.width - clampedAxisW) : max(0.0, b.width - clampedAxisW)

        let volFrac = min(max(options.volumeFraction.isFinite ? options.volumeFraction : 0.18, 0.0), 0.6)
        let hasVolume = !isMini && options.showVolume
        let volH: Double = hasVolume ? (b.height * volFrac).rounded() : -1.0
        let plotH: Double
        if b.height >= 1.0 {
            plotH = max(1.0, b.height - max(0.0, volH))
        } else {
            plotH = max(0.0, b.height)
        }
        let plot = ChartBox(x: b.x, y: b.y, width: plotW, height: plotH)
        let volumeBox: ChartBox? = hasVolume
            ? ChartBox(x: b.x, y: plot.y + plot.height, width: plotW, height: max(0.0, b.height - plot.height))
            : nil

        let gapR = max(0.0, options.gapRight.isFinite ? options.gapRight : (isMini ? 0.0 : 2.0))
        let minStep = max(0.0, options.minStep.isFinite ? options.minStep : (isMini && lineMode ? 0.0 : 2.0))

        let toIndex: Int
        var fromIndex: Int
        if totalBars > 0 {
            toIndex = min(max(options.toIndex ?? (totalBars - 1), 0), totalBars - 1)
            fromIndex = min(max(options.fromIndex ?? 0, 0), toIndex)
            if minStep > 0 && plotW > 0 {
                let maxFit = max(1, Int(floor(plotW / minStep - gapR + 1e-9)))
                fromIndex = max(fromIndex, toIndex + 1 - maxFit)
            }
        } else {
            toIndex = -1
            fromIndex = 0
        }

        let visibleCount = totalBars > 0 ? (toIndex - fromIndex + 1) : 0
        let step = plotW / max(Double(visibleCount) + gapR, 1.0)
        let maxBarW = max(1.0, options.maxBarWidth.isFinite ? options.maxBarWidth : 14.0)
        let barWidth = min(max(step * 0.68, 1.0), maxBarW)

        // Price range: visible highs & lows + includePrices (+ previousClose in line or mini mode), padded by 4%.
        var lo = Double.greatestFiniteMagnitude
        var hi = -Double.greatestFiniteMagnitude
        var hiIndex = fromIndex
        var loIndex = fromIndex
        var foundFiniteHigh = false
        var foundFiniteLow = false
        var maxVolume = 0

        if visibleCount > 0 {
            for i in fromIndex...toIndex {
                let bar = bars[i]
                if bar.high.isFinite && bar.high > hi {
                    hi = bar.high
                    hiIndex = i
                    foundFiniteHigh = true
                }
                if bar.low.isFinite && bar.low < lo {
                    lo = bar.low
                    loIndex = i
                    foundFiniteLow = true
                }
                if bar.volume > maxVolume {
                    maxVolume = bar.volume
                }
            }
        }

        var pmin = lo
        var pmax = hi
        for p in options.includePrices where p.isFinite {
            if p < pmin { pmin = p }
            if p > pmax { pmax = p }
        }
        if (lineMode || isMini), let prevClose {
            if prevClose < pmin { pmin = prevClose }
            if prevClose > pmax { pmax = prevClose }
        }

        let hasNegativePriceInput = (pmin.isFinite && pmin < 0.0)
        if !(pmax >= pmin) || !(pmax - pmin).isFinite {
            pmin = 0.0
            pmax = 1.0
        }
        if pmax == pmin {
            let eps = max(abs(pmax) * 0.005, pow(10.0, Double(-dp)))
            pmin -= eps
            pmax += eps
        }

        let minPrice = pmin - (pmax - pmin) * 0.04
        let maxPrice = pmax + (pmax - pmin) * 0.04

        let padT = max(0.0, options.padTop.isFinite ? options.padTop : (isMini ? 4.0 : 16.0))
        let padB = max(0.0, options.padBottom.isFinite ? options.padBottom : (isMini ? 4.0 : 8.0))
        let padSum = padT + padB
        let squeeze = padSum > 0 ? min(1.0, max(0.0, plot.height * 0.35) / padSum) : 1.0
        let yTop = plot.y + padT * squeeze
        let usablePlotH = max(1e-6, plot.height - (padT + padB) * squeeze)
        let ky = usablePlotH / max(1e-12, maxPrice - minPrice)
        let plotBottom = plot.maxY

        func xAt(_ i: Int) -> Double {
            plot.x + (Double(i - fromIndex) + 0.5) * step
        }
        func yAt(_ price: Double) -> Double {
            let clean = price.isFinite ? price : ((minPrice + maxPrice) / 2.0)
            return yTop + (maxPrice - clean) * ky
        }
        func priceAt(_ py: Double) -> Double {
            maxPrice - (py - yTop) / ky
        }

        // Pre-populate requested MA keys so 0-bar frames still hold empty strings (`KC-10`).
        var maStrings: [Int: String] = [:]
        var maPolylines: [Int: [[ChartPoint]]] = [:]
        for period in options.movingAverages where period > 0 {
            maStrings[period] = ""
            maPolylines[period] = []
        }

        var upBodyParts: [String] = []
        var downBodyParts: [String] = []
        var upWickParts: [String] = []
        var downWickParts: [String] = []
        var volUpParts: [String] = []
        var volDownParts: [String] = []
        var lineCoordParts: [String] = []

        var upBodies: [BarColumnRect] = []
        var downBodies: [BarColumnRect] = []
        var upWicks: [VerticalSegment] = []
        var downWicks: [VerticalSegment] = []
        var volUpBars: [BarColumnRect] = []
        var volDownBars: [BarColumnRect] = []
        var closePoints: [ChartPoint] = []

        var linePath = ""
        var areaPath = ""

        if visibleCount > 0 {
            let bw = round1(barWidth)
            let writes = options.writesPaths
            let backCmd = "h\(svgNumber(-bw))z"
            let volScale: Double
            let volBottom: Double
            if let volumeBox, maxVolume > 0, volumeBox.height > 0 {
                volScale = volumeBox.height / Double(maxVolume)
                volBottom = volumeBox.maxY
            } else {
                volScale = 0.0
                volBottom = 0.0
            }

            for i in fromIndex...toIndex {
                let bar = bars[i]
                guard bar.open.isFinite, bar.close.isFinite, bar.high.isFinite, bar.low.isFinite else {
                    continue
                }
                let cx = xAt(i)
                let isUp = bar.close >= bar.open
                let leftX = round1(cx - bw / 2.0)
                let moveLeft = writes ? "M\(svgNumber(leftX)) " : ""

                let closePt = ChartPoint(x: round1(cx), y: round1(yAt(bar.close)))
                closePoints.append(closePt)
                if writes { lineCoordParts.append("\(svgNumber(closePt.x)) \(svgNumber(closePt.y))") }

                if !lineMode {
                    var yt = yAt(isUp ? bar.close : bar.open)
                    var yb = yAt(isUp ? bar.open : bar.close)
                    if yb - yt < 1.0 {
                        yt = (yt + yb) / 2.0 - 0.5
                        yb = yt + 1.0
                    }
                    yt = round1(yt)
                    yb = max(round1(yb), round1(yt + 1.0))

                    let bodyRect = BarColumnRect(
                        index: i,
                        x: leftX,
                        y: yt,
                        width: bw,
                        height: round1(yb - yt)
                    )
                    let rectCmd = !writes ? "" : "\(moveLeft)\(svgNumber(yt))h\(svgNumber(bw))V\(svgNumber(yb))\(backCmd)"
                    if isUp {
                        upBodies.append(bodyRect)
                        if writes { upBodyParts.append(rectCmd) }
                    } else {
                        downBodies.append(bodyRect)
                        if writes { downBodyParts.append(rectCmd) }
                    }

                    let roundedCx = round1(cx)
                    let wickPrefix = !writes ? "" : "M\(svgNumber(roundedCx)) "
                    let yh = round1(yAt(bar.high))
                    let yl = round1(yAt(bar.low))

                    if yh < yt {
                        let seg = VerticalSegment(index: i, x: roundedCx, y0: yh, y1: yt)
                        let cmd = !writes ? "" : "\(wickPrefix)\(svgNumber(yh))V\(svgNumber(yt))"
                        if isUp {
                            upWicks.append(seg)
                            if writes { upWickParts.append(cmd) }
                        } else {
                            downWicks.append(seg)
                            if writes { downWickParts.append(cmd) }
                        }
                    }
                    if yl > yb {
                        let seg = VerticalSegment(index: i, x: roundedCx, y0: yb, y1: yl)
                        let cmd = !writes ? "" : "\(wickPrefix)\(svgNumber(yb))V\(svgNumber(yl))"
                        if isUp {
                            upWicks.append(seg)
                            if writes { upWickParts.append(cmd) }
                        } else {
                            downWicks.append(seg)
                            if writes { downWickParts.append(cmd) }
                        }
                    }
                }

                if volScale > 0 && bar.volume > 0 {
                    let topY = round1(volBottom - max(1.0, Double(bar.volume) * volScale))
                    let botY = round1(volBottom)
                    let rect = BarColumnRect(
                        index: i,
                        x: leftX,
                        y: topY,
                        width: bw,
                        height: round1(botY - topY)
                    )
                    let cmd = !writes ? "" : "\(moveLeft)\(svgNumber(topY))h\(svgNumber(bw))V\(svgNumber(botY))\(backCmd)"
                    if isUp {
                        volUpBars.append(rect)
                        if writes { volUpParts.append(cmd) }
                    } else {
                        volDownBars.append(rect)
                        if writes { volDownParts.append(cmd) }
                    }
                }
            }

            if !writes {
                // Nobody reads them.
            } else if closePoints.count > 1 {
                let firstX = closePoints[0].x
                let lastX = closePoints[closePoints.count - 1].x
                linePath = "M" + lineCoordParts.joined(separator: "L")
                areaPath = "\(linePath)L\(svgNumber(lastX)) \(svgNumber(round1(plotBottom)))L\(svgNumber(firstX)) \(svgNumber(round1(plotBottom)))Z"
            } else if let onlyPt = closePoints.first {
                let dashLeft = round1(onlyPt.x - bw / 2.0)
                let dashY = onlyPt.y
                linePath = "M\(svgNumber(dashLeft)) \(svgNumber(dashY))h\(svgNumber(bw))"
                areaPath = "\(linePath)V\(svgNumber(round1(plotBottom)))\(backCmd)"
            }

            for period in options.movingAverages where period > 0 && writes {
                let startIdx = max(fromIndex, period - 1)
                guard startIdx <= toIndex else { continue }
                let maSeries = Indicators.ma(bars, period: period)

                var allPaths: [String] = []
                var allSegments: [[ChartPoint]] = []
                var runXs: [Double] = []
                var runYs: [Double] = []

                func flushRun() {
                    guard runXs.count >= 2 else {
                        runXs.removeAll(keepingCapacity: true)
                        runYs.removeAll(keepingCapacity: true)
                        return
                    }
                    let clipped = clipPolyline(xs: runXs, ys: runYs, top: plot.minY, bottom: plotBottom)
                    if !clipped.path.isEmpty {
                        allPaths.append(clipped.path)
                    }
                    if !clipped.segments.isEmpty {
                        allSegments.append(contentsOf: clipped.segments)
                    }
                    runXs.removeAll(keepingCapacity: true)
                    runYs.removeAll(keepingCapacity: true)
                }

                for i in startIdx...toIndex {
                    if let val = maSeries[i], val.isFinite {
                        runXs.append(xAt(i))
                        runYs.append(yAt(val))
                    } else {
                        flushRun()
                    }
                }
                flushRun()

                maStrings[period] = allPaths.joined()
                maPolylines[period] = allSegments
            }
        }

        let paths = ChartPaths(
            upBody: upBodyParts.joined(),
            downBody: downBodyParts.joined(),
            upWick: upWickParts.joined(),
            downWick: downWickParts.joined(),
            volUp: volUpParts.joined(),
            volDown: volDownParts.joined(),
            ma: maStrings,
            line: linePath,
            area: areaPath,
            upBodies: upBodies,
            downBodies: downBodies,
            upWicks: upWicks,
            downWicks: downWicks,
            volumeUpBars: volUpBars,
            volumeDownBars: volDownBars,
            closePoints: closePoints,
            maPolylines: maPolylines
        )

        var yTicks: [PriceTick] = []
        // Without bars there is no scale: a chart that waits names no prices.
        if !isMini && plot.height > 14.0 && !(bars.isEmpty && options.includePrices.isEmpty) {
            let scale = pixelTicks(
                min: priceAt(plotBottom - 7.0),
                max: priceAt(plot.minY + 7.0),
                pixelsPerUnit: ky,
                targetCount: max(1, options.targetYTicks),
                minPixelsApart: minPriceTickGap,
                maxDecimals: dp
            )
            let filteredTicks = hasNegativePriceInput
                ? scale.ticks
                : scale.ticks.filter { $0 >= -1e-12 }.map { $0 == 0.0 ? 0.0 : max(0.0, $0) }
            yTicks = filteredTicks.map { price in
                PriceTick(
                    y: round1(yAt(price)),
                    price: price,
                    label: KeelFormat.price(price, upTo: dp)
                )
            }
        }

        var xTicks: [TimeTick] = []
        var bands: [ChartSessionBand] = []
        var separators: [ChartDaySeparator] = []

        let timeAxisKey = isMini || visibleCount == 0 || plot.width <= 0
            ? nil : TimeAxisKey(bars: bars, from: fromIndex, to: toIndex, step: step, plot: plot, options: options)
        if let timeAxisKey, let known = timeAxes.withLock({ $0.first { $0.key == timeAxisKey }?.axis }) {
            (xTicks, bands, separators) = (known.ticks, known.bands, known.separators)
        } else if let timeAxisKey {
            let resolvedInterval = options.interval ?? bars[fromIndex].interval
            let isIntraday = resolvedInterval.isIntraday
            let barSeconds: Int
            if isIntraday {
                barSeconds = max(1, resolvedInterval.durationSeconds ?? inferredIntradaySeconds(bars))
            } else {
                barSeconds = 86_400
            }

            let firstWall = max(0, fromIndex - 1)
            let wallTimes: [EasternWallTime] = (firstWall...toIndex).map { EasternWallTime(date: bars[$0].timestamp) }
            func wallTime(_ idx: Int) -> EasternWallTime { wallTimes[idx - firstWall] }

            // The date comes from the time of the candle, whatever day the broker counted from (`A74`).
            let tradeDays = isIntraday ? wallTimes.map { options.schedule.tradeDate(wallTime: $0) } : wallTimes.map(\.calendarDate)
            func tradeDayOf(_ idx: Int) -> TradeDate { tradeDays[idx - firstWall] }

            func sessionOf(_ idx: Int) -> SessionKind {
                if let raw = bars[idx].session, let parsed = SessionKind(rawValue: raw) {
                    return parsed
                }
                return options.schedule.session(wallTime: wallTime(idx))
            }

            func dayText(for day: TradeDate) -> String { options.customDayLabels[day.epochDay] ?? day.shortLabel }

            func nonIntradayLabel(_ idx: Int) -> String {
                let d = wallTime(idx).calendarDate
                if resolvedInterval == .year1 { return String(d.year) }
                if resolvedInterval == .month1 || resolvedInterval == .quarter1 {
                    let monthStr = d.shortLabel.split(separator: " ").first.map(String.init) ?? ""
                    return "\(monthStr) \(d.year)"
                }
                // The first candle of a year names it.
                if idx > 0, d.year != wallTime(idx - 1).calendarDate.year { return "\(CandleDateWords.monthName(d)) \(d.year)" }
                return d.shortLabel
            }

            func majorGroup(_ idx: Int) -> String {
                let d = wallTime(idx).calendarDate
                if resolvedInterval == .year1 { return "" }
                if resolvedInterval == .month1 || resolvedInterval == .quarter1 {
                    return String(d.year)
                }
                return String(d.month)
            }

            func sessionOpen(forMinute m: Int, on date: TradeDate) -> Int {
                let cuts = sessionCutMinutes(on: date, schedule: options.schedule)
                var open = 0
                for c in cuts where c <= m {
                    open = c
                }
                return open
            }

            var everySeconds = 0
            if isIntraday {
                for strideCandidate in intradayTickStridesSeconds {
                    if strideCandidate >= barSeconds
                        && (Double(strideCandidate) * step) / Double(barSeconds)
                            >= (strideCandidate < 60 ? minSecondsTickGap : minTimeTickGap) {
                        everySeconds = strideCandidate
                        break
                    }
                }
            }

            func secondOfDay(_ wall: EasternWallTime) -> Int { wall.minuteOfDay * 60 + wall.second }

            func slot(_ wall: EasternWallTime) -> Int {
                let s = secondOfDay(wall)
                guard everySeconds > 0 else { return s }
                let open = sessionOpen(forMinute: wall.minuteOfDay, on: wall.calendarDate) * 60
                let base = (open % barSeconds != 0) ? open : 0
                let bucket = Int(floor(Double(s - base) / Double(everySeconds)))
                return base + bucket * everySeconds
            }

            func clockTick(_ wall: EasternWallTime) -> String {
                everySeconds < 60
                    ? KeelFormat.timeOfDay(minute: wall.minuteOfDay, second: wall.second)
                    : shortClockLabel(minuteOfDay: wall.minuteOfDay)
            }

            struct TickCandidate {
                let x: Double
                let label: String
                let isTurn: Bool
                let barIndex: Int
                let separatorIndex: Int?
                var isMajor: Bool
            }

            let nonIntradayStride = max(1, Int(ceil(minTimeTickGap / max(1e-9, step))))
            var anchor = fromIndex
            var bandStart = -1
            var candidates: [TickCandidate] = []

            func makeBand(from startIdx: Int, to endIdx: Int, session: SessionKind) -> ChartSessionBand {
                let xa = round1(xAt(startIdx) - step / 2.0)
                let xb = round1(xAt(endIdx) + step / 2.0)
                return ChartSessionBand(x: xa, width: round1(xb - xa), session: session)
            }

            for i in fromIndex...toIndex {
                let xi = xAt(i)
                let xr = round1(xi)
                let hasPrev = i > 0
                let isTurn: Bool
                if hasPrev {
                    if isIntraday {
                        isTurn = tradeDayOf(i) != tradeDayOf(i - 1)
                    } else {
                        isTurn = majorGroup(i) != majorGroup(i - 1)
                    }
                } else {
                    isTurn = false
                }

                var label = ""
                if !isIntraday {
                    if isTurn { anchor = i }
                    if (i - anchor).isMultiple(of: nonIntradayStride) {
                        label = nonIntradayLabel(i)
                    }
                } else if isTurn {
                    label = dayText(for: tradeDayOf(i))
                } else if everySeconds > 0 {
                    if hasPrev {
                        // At a weekend a trade date has more than one day: the same hour of another day is another tick.
                        if slot(wallTime(i)) != slot(wallTime(i - 1)) || wallTime(i).calendarDate != wallTime(i - 1).calendarDate {
                            label = clockTick(wallTime(i))
                        }
                    } else if slot(wallTime(i)) == secondOfDay(wallTime(i)) {
                        label = clockTick(wallTime(i))
                    }
                }

                var sepIdx: Int?
                if isIntraday && isTurn && i > fromIndex {
                    sepIdx = separators.count
                    separators.append(
                        ChartDaySeparator(
                            x: round1(xi - step / 2.0),
                            label: "",
                            tradeDate: tradeDayOf(i)
                        )
                    )
                }

                let edgeInset = max(minTimeEdgeInset, Double(label.count) * 3.3)
                if !label.isEmpty && xi >= plot.minX + edgeInset && xi <= plot.maxX - edgeInset {
                    candidates.append(
                        TickCandidate(
                            x: xr,
                            label: label,
                            isTurn: isTurn,
                            barIndex: i,
                            separatorIndex: sepIdx,
                            isMajor: false
                        )
                    )
                }

                if isIntraday {
                    let sess = sessionOf(i)
                    let extSession: SessionKind? = (sess != .regular && sess != .closed) ? sess : nil
                    if bandStart >= 0 && extSession != sessionOf(bandStart) {
                        bands.append(makeBand(from: bandStart, to: i - 1, session: sessionOf(bandStart)))
                        bandStart = -1
                    }
                    if extSession != nil && bandStart < 0 {
                        bandStart = i
                    }
                }
            }

            if bandStart >= 0 {
                bands.append(makeBand(from: bandStart, to: toIndex, session: sessionOf(bandStart)))
            }

            // Two-pass right-to-left spacing so newest trade dates and sessions retain their labels.
            var nextMajorX = Double.greatestFiniteMagnitude
            for k in candidates.indices.reversed() {
                let c = candidates[k]
                let major = c.isTurn && (nextMajorX - c.x >= minTimeTickGap)
                candidates[k].isMajor = major
                if major {
                    nextMajorX = c.x
                    if let sepIdx = c.separatorIndex {
                        separators[sepIdx] = ChartDaySeparator(
                            x: separators[sepIdx].x,
                            label: c.label,
                            tradeDate: separators[sepIdx].tradeDate
                        )
                    }
                }
            }

            let majors = candidates.filter(\.isMajor)
            let candidateTurns = Set(candidates.filter(\.isTurn).map(\.barIndex))
            var nextTickX = Double.greatestFiniteMagnitude
            var majorCursor = majors.count - 1
            var selected: [TimeTick] = []

            for k in candidates.indices.reversed() {
                let c = candidates[k]
                if c.isMajor {
                    majorCursor -= 1
                } else {
                    if nextTickX - c.x < minTimeTickGap { continue }
                    if majorCursor >= 0 && (c.x - majors[majorCursor].x) < minTimeTickGap { continue }
                }
                selected.append(
                    TimeTick(
                        x: c.x,
                        label: c.label,
                        isMajor: c.isMajor,
                        barIndex: c.barIndex
                    )
                )
                nextTickX = c.x
            }
            xTicks = selected.reversed()
            // The words for morning and evening stand on full hours. Where a session starts at another minute, no tick may fall on one:
            // then the first time names its half of the day, and each one where another half begins.
            let clockTicks = xTicks.indices.filter { !xTicks[$0].isMajor && isIntraday && everySeconds >= 60 && !candidateTurns.contains(xTicks[$0].barIndex) }
            if !clockTicks.contains(where: { wallTime(xTicks[$0].barIndex).minuteOfDay.isMultiple(of: 60) }) {
                var half: Bool?
                for index in clockTicks {
                    let tick = xTicks[index], isMorning = wallTime(tick.barIndex).minuteOfDay < 720
                    defer { half = isMorning }
                    guard half != isMorning else { continue }
                    xTicks[index] = TimeTick(
                        x: tick.x, label: tick.label + (isMorning ? " AM" : " PM"), isMajor: tick.isMajor, barIndex: tick.barIndex
                    )
                }
            }
            // Whoever has gone back reads the day, or the year, at the left end (`A102`).
            if let first = xTicks.first, let newest = bars.last.map({ EasternWallTime(date: $0.timestamp) }), resolvedInterval != .year1 {
                let now = isIntraday ? options.schedule.tradeDate(wallTime: newest) : newest.calendarDate
                let day = tradeDayOf(first.barIndex)
                let namesYear = xTicks.contains { tick in
                    tick.barIndex > 0 && !isIntraday && wallTime(tick.barIndex).calendarDate.year != wallTime(tick.barIndex - 1).calendarDate.year
                }
                var label: String?
                if isIntraday, day != now, !candidateTurns.contains(first.barIndex) || day.year != now.year {
                    label = day.year == now.year ? dayText(for: day) : CandleDateWords.dateAndYear(day)
                } else if !isIntraday, day.year != now.year, !namesYear, resolvedInterval != .month1, resolvedInterval != .quarter1 {
                    label = CandleDateWords.dateAndYear(day)
                }
                if let label { xTicks[0] = TimeTick(x: first.x, label: label, isMajor: isIntraday || first.isMajor, barIndex: first.barIndex) }
            }
            let axis = TimeAxis(ticks: xTicks, bands: bands, separators: separators)
            timeAxes.withLock { known in
                known.insert((timeAxisKey, axis), at: 0)
                if known.count > 24 { known.removeLast() }
            }
        }

        func makeExtremeMark(index: Int, price: Double) -> PriceExtremeMark {
            let label = KeelFormat.price(price, upTo: dp)
            let xi = xAt(index)
            let fitsRight = xi + 16.0 + Double(label.count) * 7.0 <= plot.maxX
            return PriceExtremeMark(
                index: index,
                x: round1(xi),
                y: round1(yAt(price)),
                price: price,
                label: label,
                side: fitsRight ? .right : .left
            )
        }

        let midPrice = (minPrice + maxPrice) / 2.0
        let emptyExtreme = PriceExtremeMark(
            index: -1,
            x: round1(plot.x),
            y: round1(yAt(midPrice)),
            price: 0.0,
            label: "",
            side: .right
        )

        let highMark = (visibleCount > 0 && foundFiniteHigh) ? makeExtremeMark(index: hiIndex, price: hi) : emptyExtreme
        let lowMark = (visibleCount > 0 && foundFiniteLow) ? makeExtremeMark(index: loIndex, price: lo) : emptyExtreme

        let lastMark: LastBarMark
        if visibleCount > 0, bars[toIndex].close.isFinite {
            let lastBar = bars[toIndex]
            let fallbackOpen = lastBar.open.isFinite ? lastBar.open : lastBar.close
            let ref = prevClose ?? fallbackOpen
            lastMark = LastBarMark(
                index: toIndex,
                x: round1(xAt(toIndex)),
                y: round1(yAt(lastBar.close)),
                price: lastBar.close,
                label: KeelFormat.price(lastBar.close, upTo: dp),
                isUp: lastBar.close >= ref
            )
        } else {
            lastMark = LastBarMark(
                index: -1,
                x: round1(plot.x),
                y: round1(yAt(midPrice)),
                price: 0.0,
                label: "",
                isUp: true
            )
        }

        let firstFiniteOpen = (visibleCount > 0 && bars[fromIndex].open.isFinite) ? bars[fromIndex].open : midPrice
        let basePrice = prevClose ?? firstFiniteOpen
        let baseY = round1(min(max(yAt(basePrice), plot.minY), plotBottom))

        return ChartFrame(
            box: b,
            plot: plot,
            volumeBox: volumeBox,
            visibleCount: visibleCount,
            fromIndex: fromIndex,
            toIndex: toIndex,
            step: step,
            barWidth: barWidth,
            minPrice: minPrice,
            maxPrice: maxPrice,
            baseY: baseY,
            decimals: dp,
            yTop: yTop,
            priceScaleY: ky,
            paths: paths,
            yTicks: yTicks,
            xTicks: xTicks,
            bands: bands,
            separators: separators,
            highMark: highMark,
            lowMark: lowMark,
            lastMark: lastMark
        )
    }

    private static func clipPolyline(
        xs: [Double],
        ys: [Double],
        top: Double,
        bottom: Double
    ) -> (path: String, segments: [[ChartPoint]]) {
        guard xs.count >= 2, xs.count == ys.count else {
            return ("", [])
        }
        var d: [String] = []
        var segments: [[ChartPoint]] = []
        var currentSegment: [ChartPoint] = []
        var penDown = false

        for i in 1..<xs.count {
            let ya = ys[i - 1]
            let dy = ys[i] - ya
            let dx = xs[i] - xs[i - 1]

            var t0 = 0.0
            var t1 = 1.0
            if dy != 0.0 {
                let a = (top - ya) / dy
                let b = (bottom - ya) / dy
                t0 = max(0.0, min(a, b))
                t1 = min(1.0, max(a, b))
            }
            if t0 > t1 || (dy == 0.0 && (ya < top || ya > bottom)) {
                if !currentSegment.isEmpty {
                    segments.append(currentSegment)
                    currentSegment = []
                }
                penDown = false
                continue
            }

            if !penDown || t0 > 0.0 {
                if !currentSegment.isEmpty {
                    segments.append(currentSegment)
                    currentSegment = []
                }
                let sx = round1(xs[i - 1] + dx * t0)
                let sy = round1(ya + dy * t0)
                d.append("M\(svgNumber(sx)) \(svgNumber(sy))")
                currentSegment.append(ChartPoint(x: sx, y: sy))
            }
            let ex = round1(xs[i - 1] + dx * t1)
            let ey = round1(ya + dy * t1)
            d.append("L\(svgNumber(ex)) \(svgNumber(ey))")
            currentSegment.append(ChartPoint(x: ex, y: ey))
            penDown = (t1 == 1.0)
        }

        if !currentSegment.isEmpty {
            segments.append(currentSegment)
        }
        return (d.joined(), segments)
    }

    private static func shortClockLabel(minuteOfDay: Int) -> String {
        let m = ((minuteOfDay % 1_440) + 1_440) % 1_440
        let h24 = m / 60
        let h12 = (h24 % 12 == 0) ? 12 : (h24 % 12)
        let rem = m % 60
        if rem != 0 {
            let padded = rem < 10 ? "0\(rem)" : "\(rem)"
            return "\(h12):\(padded)"
        }
        let meridiem = h24 < 12 ? " AM" : " PM"
        return "\(h12)\(meridiem)"
    }

    private static func sessionCutMinutes(on date: TradeDate?, schedule: SessionSchedule) -> [Int] {
        guard let date else {
            let regOpen = schedule.defaultRegularOpenMinute
            let regClose = schedule.defaultRegularCloseMinute
            let afterClose = min(TradeDate.rollMinuteET, regClose + schedule.afterHoursDurationMinutes)
            return Array(Set([240, regOpen, regClose, afterClose, 1_200, 1_260, 1_440])).sorted()
        }

        var raw: [Int] = [1_440]
        if schedule.isTradingDay(date) {
            let regOpen = schedule.regularOpenMinute(on: date) ?? schedule.defaultRegularOpenMinute
            let regClose = schedule.regularCloseMinute(on: date) ?? schedule.defaultRegularCloseMinute
            raw.append(regOpen)
            raw.append(regClose)
            if schedule.profile == .usEquities {
                raw.append(240)
                if let afterClose = schedule.afterHoursCloseMinute(on: date) {
                    raw.append(afterClose)
                }
            }
        }
        if schedule.profile == .usEquities && schedule.isTradingDay(date.addingCalendarDays(1)) {
            if schedule.hasEarlySession, let start = schedule.eveningStartMinute(onCalendarDay: date) {
                raw.append(start)
            }
            raw.append(1_260)
        }
        return Array(Set(raw)).sorted()
    }

    private static func nextSessionCutLinearSecond(
        from wall: EasternWallTime,
        schedule: SessionSchedule
    ) -> Int {
        let cuts = sessionCutMinutes(on: wall.calendarDate, schedule: schedule)
        let currentSecInDay = wall.minuteOfDay * 60 + wall.second
        for cut in cuts {
            let cutSec = cut * 60
            if cutSec > currentSecInDay {
                return wall.calendarDate.epochDay * 86_400 + cutSec
            }
        }
        return (wall.calendarDate.epochDay + 1) * 86_400
    }

    private static func inferredIntradaySeconds(_ bars: [Bar]) -> Int {
        guard bars.count >= 2 else {
            return bars.first?.interval.durationSeconds ?? 300
        }
        var best = Int.max
        for i in 1..<min(bars.count, 32) {
            let a = EasternWallTime(date: bars[i - 1].timestamp).linearSecond
            let b = EasternWallTime(date: bars[i].timestamp).linearSecond
            let diff = b - a
            if diff > 0 && diff < best {
                best = diff
            }
        }
        return best < Int.max ? best : 300
    }

    private static func mondayEpochDay(of date: TradeDate) -> Int {
        // Weekday rawValue: Sunday=0, Monday=1, ..., Saturday=6 -> offset since Monday is (raw + 6) % 7
        let daysSinceMonday = (date.weekday.rawValue + 6) % 7
        return date.epochDay - daysSinceMonday
    }
}
