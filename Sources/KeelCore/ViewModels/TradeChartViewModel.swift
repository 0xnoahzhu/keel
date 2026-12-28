import Foundation
import KeelDomain
import KeelStorage

// MARK: - Chart Interval Catalog (22 Intervals Across 4 Groups + `★` Favorites) & Separate Ranges (`A157`)

/// Category group in the Trade chart's `More` interval pull-down (`CHART-BAR.md` §3).
public enum ChartIntervalGroupId: String, Sendable, Hashable, Codable, CaseIterable {
    case seconds = "Seconds"
    case minutes = "Minutes"
    case hours = "Hours"
    case daysAndLonger = "Days and Longer"

    public var title: String { rawValue }

    public func localizedTitle(using localizer: Localizer) -> String {
        switch self {
        case .seconds: return localizer.string("trade.ivGroup.seconds")
        case .minutes: return localizer.string("trade.ivGroup.minutes")
        case .hours: return localizer.string("trade.ivGroup.hours")
        case .daysAndLonger: return localizer.string("trade.ivGroup.days")
        }
    }

    public func footnote(using localizer: Localizer) -> String? {
        switch self {
        case .seconds:
            return localizer.string("trade.ivGroup.secondsNote")
        case .minutes, .hours, .daysAndLonger:
            return nil
        }
    }
}

extension MeasureKind {
    public func localizedTitle(using localizer: Localizer) -> String {
        localizer.string("trade.tool.\(rawValue)")
    }
}

extension PatternKind {
    public func localizedTitle(using localizer: Localizer) -> String {
        localizer.string("trade.pattern.\(rawValue)")
    }
}

/// Descriptor for one of the 22 chart candle intervals (`CHART-BAR.md` §1–3; ranges live in `ChartRangeCatalog`).
public struct ChartIntervalSpec: Sendable, Hashable, Codable, Identifiable {
    /// `5 minutes`, `Day`, `Month`.
    public func localizedLongLabel(using localizer: Localizer) -> String {
        localizer.string("trade.interval.\(id)", default: longLabel)
    }

    /// Short bar label (`5m`, `D`, `M` in English, or the localized short label in Chinese).
    public func localizedShortLabel(using localizer: Localizer) -> String {
        localizer.string("trade.intervalShort.\(id)", default: shortLabel)
    }

    /// What a pill inside the `More` popover shows for calendar intervals when they give way (`D Day` in English, long candle name in Chinese).
    public func localizedMenuPillLabel(using localizer: Localizer) -> String {
        guard !isPinnable else { return localizedShortLabel(using: localizer) }
        if localizer.language == .simplifiedChinese {
            return localizedLongLabel(using: localizer)
        }
        return "\(localizedShortLabel(using: localizer)) \(localizedLongLabel(using: localizer))"
    }

    /// Pre-A157 button name (`1D`, `1W`, `Mo`, `Qtr`, `Yr`; `1m..4h` ASCII in both languages) for surfaces moved in `A186`.
    public func legacyShortLabel(using localizer: Localizer) -> String {
        switch id {
        case "D": return localizer.string("charts.intervalShort.D")
        case "W": return localizer.language == .simplifiedChinese ? localizedShortLabel(using: localizer) : "1W"
        case "M": return localizer.language == .simplifiedChinese ? localizedShortLabel(using: localizer) : "Mo"
        case "Q": return localizer.language == .simplifiedChinese ? localizedShortLabel(using: localizer) : "Qtr"
        case "Y": return localizer.language == .simplifiedChinese ? localizedShortLabel(using: localizer) : "Yr"
        default: return shortLabel
        }
    }

    public let id: String
    public let shortLabel: String
    public let longLabel: String
    public let group: ChartIntervalGroupId
    public let barInterval: BarInterval
    public let defaultIntradayBarCount: Int?

    public init(
        id: String,
        shortLabel: String,
        longLabel: String,
        group: ChartIntervalGroupId,
        barInterval: BarInterval,
        defaultIntradayBarCount: Int? = nil
    ) {
        self.id = id
        self.shortLabel = shortLabel
        self.longLabel = longLabel
        self.group = group
        self.barInterval = barInterval
        self.defaultIntradayBarCount = defaultIntradayBarCount
    }

    /// Only seconds, minutes, and hours can be pinned with `★`; `D W M Q Y` always stand in the bar (`A157`).
    public var isPinnable: Bool {
        group != .daysAndLonger
    }
}

/// Chart lookback range identifier (`5D 1M 3M YTD 1Y 5Y Max`), separate from candle length (`A157`).
public enum ChartRangeId: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case fiveDays = "5D"
    case oneMonth = "1M"
    case threeMonths = "3M"
    case yearToDate = "YTD"
    case oneYear = "1Y"
    case fiveYears = "5Y"
    case max = "Max"

    public var id: String { rawValue }
}

/// How far back a chart range stretches from the latest shown candle (including the running/replayed candle).
public enum ChartRangeSpan: Sendable, Hashable, Codable {
    /// Exact number of trading dates from `SessionSchedule` (over weekends, holidays, and half-days).
    case tradingDays(Int)
    /// Calendar months back from the latest bar's trade date.
    case calendarMonths(Int)
    /// From January 1 of the latest bar's calendar year through the latest bar.
    case yearToDate
    /// Calendar years back from the latest bar's trade date.
    case calendarYears(Int)
    /// All history available.
    case allHistory
}

/// Descriptor for one of the 7 chart ranges (`CHART-BAR.md` §1, §3; `A157`).
public struct ChartRangeSpec: Sendable, Hashable, Codable, Identifiable {
    public let id: ChartRangeId
    public let shortLabel: String
    public let longLabel: String
    public let intervalId: String
    public let barInterval: BarInterval
    public let span: ChartRangeSpan

    public init(
        id: ChartRangeId,
        shortLabel: String,
        longLabel: String,
        intervalId: String,
        barInterval: BarInterval,
        span: ChartRangeSpan
    ) {
        self.id = id
        self.shortLabel = shortLabel
        self.longLabel = longLabel
        self.intervalId = intervalId
        self.barInterval = barInterval
        self.span = span
    }

    public func localizedShortLabel(using localizer: Localizer) -> String {
        localizer.string("trade.rangeShort.\(id.rawValue)", default: shortLabel)
    }

    public func localizedLongLabel(using localizer: Localizer) -> String {
        localizer.string("trade.range.\(id.rawValue)", default: longLabel)
    }

    /// Number of bars to request (before moving-average warm-up) so the whole stretch fits cleanly.
    public func wantedBarCount(barsPerTradeDate: Int) -> Int {
        switch span {
        case .tradingDays(let days):
            return max(1, days) * max(1, barsPerTradeDate)
        case .calendarMonths(let months):
            return max(24, months * 23)
        case .yearToDate:
            return 260
        case .calendarYears(let years):
            switch barInterval {
            case .week1: return max(52, years * 53)
            case .month1: return max(12, years * 12)
            default: return max(252, years * 260)
            }
        case .allHistory:
            return ChartSeriesRequest.monthlyCount
        }
    }

    /// Earliest trade date included in this range ending on `endDate` (using `schedule` for trading-day spans).
    public func startTradeDate(endingAt endDate: TradeDate, schedule: SessionSchedule) -> TradeDate? {
        switch span {
        case .tradingDays(let count):
            var day = endDate
            for _ in 1..<max(1, count) {
                day = schedule.previousTradingDay(before: day)
            }
            return day
        case .calendarMonths(let months):
            return Self.subtractingMonths(months, from: endDate)
        case .yearToDate:
            return TradeDate(year: endDate.year, month: 1, day: 1)
        case .calendarYears(let years):
            return Self.subtractingMonths(years * 12, from: endDate)
        case .allHistory:
            return nil
        }
    }

    /// Index of the first candle in `bars` that belongs to this range (returns `0` when history is shorter than the range).
    public func firstBarIndex(in bars: [Bar], schedule: SessionSchedule) -> Int {
        guard let last = bars.last else { return 0 }
        let endDate = BarStatistics.barTradeDate(of: last, schedule: schedule)
        guard let start = startTradeDate(endingAt: endDate, schedule: schedule) else { return 0 }
        if let idx = bars.firstIndex(where: { BarStatistics.barTradeDate(of: $0, schedule: schedule) >= start }) {
            return idx
        }
        return 0
    }

    private static func subtractingMonths(_ months: Int, from date: TradeDate) -> TradeDate {
        let totalMonths = date.year * 12 + (date.month - 1) - months
        let targetYear = totalMonths >= 0 ? totalMonths / 12 : (totalMonths - 11) / 12
        let targetMonth = totalMonths - targetYear * 12 + 1
        let maxDay = TradeDate.daysInMonth(year: targetYear, month: targetMonth)
        return TradeDate(year: targetYear, month: targetMonth, day: min(date.day, maxDay))
    }
}

/// Complete 7-entry chart range catalog (`5D 1M 3M YTD 1Y 5Y Max`, `A157`).
public enum ChartRangeCatalog: Sendable {
    public static let all: [ChartRangeSpec] = [
        ChartRangeSpec(id: .fiveDays, shortLabel: "5D", longLabel: "5 days, 30-minute candles", intervalId: "30m", barInterval: .minute30, span: .tradingDays(5)),
        ChartRangeSpec(id: .oneMonth, shortLabel: "1M", longLabel: "1 month, daily candles", intervalId: "D", barInterval: .day1, span: .calendarMonths(1)),
        ChartRangeSpec(id: .threeMonths, shortLabel: "3M", longLabel: "3 months, daily candles", intervalId: "D", barInterval: .day1, span: .calendarMonths(3)),
        ChartRangeSpec(id: .yearToDate, shortLabel: "YTD", longLabel: "Year to date, daily candles", intervalId: "D", barInterval: .day1, span: .yearToDate),
        ChartRangeSpec(id: .oneYear, shortLabel: "1Y", longLabel: "1 year, daily candles", intervalId: "D", barInterval: .day1, span: .calendarYears(1)),
        ChartRangeSpec(id: .fiveYears, shortLabel: "5Y", longLabel: "5 years, weekly candles", intervalId: "W", barInterval: .week1, span: .calendarYears(5)),
        ChartRangeSpec(id: .max, shortLabel: "Max", longLabel: "All history, monthly candles", intervalId: "M", barInterval: .month1, span: .allHistory)
    ]

    private static let byId: [ChartRangeId: ChartRangeSpec] = Dictionary(
        uniqueKeysWithValues: all.map { ($0.id, $0) }
    )

    public static func spec(for id: ChartRangeId) -> ChartRangeSpec {
        byId[id] ?? all[0]
    }

    /// Maps a legacy `"r..."` range id from earlier versions (`r1M..rMax`) to its `ChartRangeSpec`.
    public static func spec(forLegacyOnlyId rawId: String) -> ChartRangeSpec? {
        switch rawId {
        case "r1M": return spec(for: .oneMonth)
        case "r3M": return spec(for: .threeMonths)
        case "rYTD": return spec(for: .yearToDate)
        case "r1Y": return spec(for: .oneYear)
        case "r5Y": return spec(for: .fiveYears)
        case "rMax": return spec(for: .max)
        default: return nil
        }
    }

    /// Maps either a current `ChartRangeId` raw value (`"5D"`, `"1M"`, ..., `"Max"`) or a legacy `"r..."` id to its `ChartRangeSpec`.
    public static func spec(forRawOrLegacyId rawId: String) -> ChartRangeSpec? {
        if let direct = ChartRangeId(rawValue: rawId) {
            return spec(for: direct)
        }
        return spec(forLegacyOnlyId: rawId)
    }
}

/// Complete 22-entry chart interval catalog (`CHART-BAR.md` §1–3; ranges are in `ChartRangeCatalog`).
public enum ChartIntervalCatalog: Sendable {
    /// Fixed calendar intervals always shown in the Trade bar (cannot be pinned; drop into `More` only when narrow).
    public static let fixedBarIds: [String] = ["D", "W", "M", "Q", "Y"]
    /// Default pinned intraday intervals on a new Keel (`A157`).
    public static let defaultPinnedIds: [String] = ["1m", "5m", "15m", "1h"]
    public static let availableMovingAverages: [Int] = [5, 10, 20, 50, 200]

    public static let all: [ChartIntervalSpec] = [
        // Seconds
        ChartIntervalSpec(id: "1s", shortLabel: "1s", longLabel: "1 second", group: .seconds, barInterval: .second1),
        ChartIntervalSpec(id: "5s", shortLabel: "5s", longLabel: "5 seconds", group: .seconds, barInterval: .second5),
        ChartIntervalSpec(id: "10s", shortLabel: "10s", longLabel: "10 seconds", group: .seconds, barInterval: .second10),
        ChartIntervalSpec(id: "15s", shortLabel: "15s", longLabel: "15 seconds", group: .seconds, barInterval: .second15),
        ChartIntervalSpec(id: "30s", shortLabel: "30s", longLabel: "30 seconds", group: .seconds, barInterval: .second30),
        ChartIntervalSpec(id: "45s", shortLabel: "45s", longLabel: "45 seconds", group: .seconds, barInterval: .second45),
        // Minutes
        ChartIntervalSpec(id: "1m", shortLabel: "1m", longLabel: "1 minute", group: .minutes, barInterval: .minute1),
        ChartIntervalSpec(id: "2m", shortLabel: "2m", longLabel: "2 minutes", group: .minutes, barInterval: .minute2),
        ChartIntervalSpec(id: "3m", shortLabel: "3m", longLabel: "3 minutes", group: .minutes, barInterval: .minute3),
        ChartIntervalSpec(id: "5m", shortLabel: "5m", longLabel: "5 minutes", group: .minutes, barInterval: .minute5),
        ChartIntervalSpec(id: "10m", shortLabel: "10m", longLabel: "10 minutes", group: .minutes, barInterval: .minute10),
        ChartIntervalSpec(id: "15m", shortLabel: "15m", longLabel: "15 minutes", group: .minutes, barInterval: .minute15),
        ChartIntervalSpec(id: "30m", shortLabel: "30m", longLabel: "30 minutes", group: .minutes, barInterval: .minute30, defaultIntradayBarCount: 48),
        // Hours
        ChartIntervalSpec(id: "1h", shortLabel: "1h", longLabel: "1 hour", group: .hours, barInterval: .hour1, defaultIntradayBarCount: 60),
        ChartIntervalSpec(id: "2h", shortLabel: "2h", longLabel: "2 hours", group: .hours, barInterval: .hour2, defaultIntradayBarCount: 60),
        ChartIntervalSpec(id: "3h", shortLabel: "3h", longLabel: "3 hours", group: .hours, barInterval: .hour3, defaultIntradayBarCount: 40),
        ChartIntervalSpec(id: "4h", shortLabel: "4h", longLabel: "4 hours", group: .hours, barInterval: .hour4, defaultIntradayBarCount: 40),
        // Days and Longer
        ChartIntervalSpec(id: "D", shortLabel: "D", longLabel: "Day", group: .daysAndLonger, barInterval: .day1),
        ChartIntervalSpec(id: "W", shortLabel: "W", longLabel: "Week", group: .daysAndLonger, barInterval: .week1),
        ChartIntervalSpec(id: "M", shortLabel: "M", longLabel: "Month", group: .daysAndLonger, barInterval: .month1),
        ChartIntervalSpec(id: "Q", shortLabel: "Q", longLabel: "Quarter", group: .daysAndLonger, barInterval: .quarter1),
        ChartIntervalSpec(id: "Y", shortLabel: "Y", longLabel: "Year", group: .daysAndLonger, barInterval: .year1)
    ]

    private static let byId: [String: ChartIntervalSpec] = Dictionary(
        uniqueKeysWithValues: all.map { ($0.id, $0) }
    )

    private static let orderById: [String: Int] = Dictionary(
        uniqueKeysWithValues: all.enumerated().map { ($1.id, $0) }
    )

    public static func isPinnable(_ rawId: String) -> Bool {
        byId[rawId]?.isPinnable == true
    }

    /// One rule in one place for pinned intervals (this Mac's layout file and another Mac's):
    /// keeps only seconds/minutes/hours in time order, drops ranges, fixed `D W M Q Y`, unknowns, and duplicates;
    /// preserves an empty list (never falls back to defaults).
    public static func normalizedPinnedIds(_ rawIds: [String]) -> [String] {
        var seen = Set<String>()
        var kept: [String] = []
        for raw in rawIds {
            guard let spec = byId[raw], spec.isPinnable, seen.insert(spec.id).inserted else { continue }
            kept.append(spec.id)
        }
        kept.sort { (orderById[$0] ?? 0) < (orderById[$1] ?? 0) }
        return kept
    }

    /// Returns the canonical catalog interval id for `rawId` (accepting legacy `"1D"`, `"1W"`, `"1M"`), or `nil` if unknown (`A186`).
    public static func canonicalIntervalId(for rawId: String) -> String? {
        if byId[rawId] != nil { return rawId }
        switch rawId {
        case "1D": return "D"
        case "1W": return "W"
        case "1M": return "M"
        default: return nil
        }
    }

    /// Label shown on the single compact chart button (tile, pop-out window, order window): `"5m"`, or `"1M · D"` when a range is active (`A186`).
    public static func compactButtonLabel(
        intervalId: String,
        rangeId: ChartRangeId?,
        using localizer: Localizer
    ) -> String {
        let ivLabel = spec(for: intervalId).localizedShortLabel(using: localizer)
        guard let rangeId else { return ivLabel }
        let rangeLabel = ChartRangeCatalog.spec(for: rangeId).localizedShortLabel(using: localizer)
        return "\(rangeLabel) \u{00B7} \(ivLabel)"
    }

    /// One rule in one place: maps any interval or range (current or legacy) to its candle interval.
    /// Places that cannot show a range call this so a range chosen on Trade never leaks there.
    public static func spec(for rawId: String) -> ChartIntervalSpec {
        if let canonical = canonicalIntervalId(for: rawId), let found = byId[canonical] {
            return found
        }
        if let rangeSpec = ChartRangeCatalog.spec(forRawOrLegacyId: rawId),
           let paired = byId[rangeSpec.intervalId] {
            return paired
        }
        return byId["5m"] ?? all[9]
    }

    /// One rule in one place for reading saved `(tradeInterval, tradeRange)` from a local or another-Mac layout file.
    /// An older file with `tradeInterval = "r1Y"` and no `tradeRange` opens with `(intervalId: "D", rangeId: .oneYear)`.
    public static func normalizedChartSelection(
        interval rawInterval: String?,
        range rawRange: String?
    ) -> (intervalId: String, rangeId: ChartRangeId?) {
        if let rawRange, !rawRange.isEmpty {
            if let rangeSpec = ChartRangeCatalog.spec(forRawOrLegacyId: rawRange) {
                return (rangeSpec.intervalId, rangeSpec.id)
            }
        }
        if rawRange == nil, let rawInterval, let legacyRange = ChartRangeCatalog.spec(forLegacyOnlyId: rawInterval) {
            return (legacyRange.intervalId, legacyRange.id)
        }
        if let rawInterval {
            return (spec(for: rawInterval).id, nil)
        }
        return (ChartInstanceState().intervalId, nil)
    }
}

// MARK: - Chart Workspace State, Pinned Bars, Tools, Hover, & Tag Drag

/// Timestamp anchor identifying a pinned bar across re-renders (`chart.js` `pin: {day, minute}`).
public struct PinnedBarAnchor: Sendable, Hashable, Codable {
    /// The calendar day the bar began on.
    public let date: TradeDate
    public let minuteOfDayET: Int
    public let secondET: Int

    public init(date: TradeDate, minuteOfDayET: Int, secondET: Int = 0) {
        self.date = date
        self.minuteOfDayET = minuteOfDayET
        self.secondET = secondET
    }

    public init(bar: Bar) {
        let wall = EasternWallTime(date: bar.timestamp)
        self.date = wall.calendarDate
        self.minuteOfDayET = wall.minuteOfDay
        self.secondET = wall.second
    }
}

/// Active Measure or Pattern tool selected on a chart instance (`chart.js` `tool`).
public enum ActiveChartTool: Sendable, Hashable, Codable {
    case measure(MeasureKind)
    case pattern(PatternKind)

    public var id: String {
        switch self {
        case .measure(let m): return "measure:\(m.rawValue)"
        case .pattern(let p): return "pattern:\(p.rawValue)"
        }
    }

    public var title: String {
        switch self {
        case .measure(let m): return m.title
        case .pattern(let p): return p.title
        }
    }

    public func localizedTitle(using localizer: Localizer) -> String {
        switch self {
        case .measure(let m): return m.localizedTitle(using: localizer)
        case .pattern(let p): return p.localizedTitle(using: localizer)
        }
    }

    public var isMeasure: Bool {
        if case .measure = self { return true }
        return false
    }

    public var isPattern: Bool {
        if case .pattern = self { return true }
        return false
    }

    public func guidanceText(using localizer: Localizer) -> String {
        switch self {
        case .measure:
            return localizer.string("trade.toolGuide.measure")
        case .pattern:
            return localizer.string("trade.toolGuide.pattern")
        }
    }
}

/// The part of a chart the user went to by scrolling, dragging or zooming. It stays while bars join on either side.
public struct ChartViewedPart: Sendable, Hashable, Codable {
    /// The chart it belongs to; another symbol, interval, trading hours or replayed day shows the newest candles again.
    struct Subject: Sendable, Hashable, Codable {
        let symbol: String
        let intervalId: String
        let showsExtendedHours: Bool
        let replayedDay: TradeDate?
    }

    let subject: Subject
    public internal(set) var firstBar: Date
    public internal(set) var barCount: Int
    /// The newest bar is in sight, so the chart goes along with it.
    public internal(set) var followsNewest: Bool
    /// The candle at the right edge, how many candles the edge lies behind its beginning, and how many are in view, all with fractions.
    /// Older versions wrote none of the four (`A119`).
    private var edgeBar: Date?
    private var behindEdge: Double?
    private var count: Double?
    private var lowestPrice: Double?
    private var highestPrice: Double?

    var pricesAreSet: Bool { lowestPrice != nil }

    /// The empty candles behind the newest one in a chart that nobody has moved.
    static let room = 3.0

    init(subject: Subject, part: ChartPart, of bars: [Bar]) {
        self.subject = subject
        let first = min(max(0, Int(floor(part.left + 1e-6))), bars.count - 1)
        let edge = min(max(first, Int(ceil(part.right - 1e-6)) - 1), bars.count - 1)
        firstBar = bars[first].timestamp
        barCount = edge - first + 1
        followsNewest = part.right >= Double(bars.count) - 1e-6
        edgeBar = bars[edge].timestamp
        behindEdge = part.right - Double(edge)
        count = part.count
        lowestPrice = part.prices?.lowerBound
        highestPrice = part.prices?.upperBound
    }

    /// The same part among the candles there are now; `nil` when none of them is in it.
    func part(in bars: [Bar]) -> ChartPart? {
        guard !bars.isEmpty else { return nil }
        let newest = Double(bars.count)
        let count = min(count ?? Double(barCount) + Self.room, newest + Self.room)
        let left: Double
        if followsNewest {
            left = newest + (behindEdge.map { $0 - 1 } ?? Self.room) - count
        } else if let edgeBar, let behindEdge, let edge = bars.firstIndex(where: { $0.timestamp >= edgeBar }) {
            left = Double(edge) + behindEdge - count
        } else if let first = bars.firstIndex(where: { $0.timestamp >= firstBar }) {
            left = Double(first)
        } else {
            return nil
        }
        var part = ChartPart(left: max(0, left), count: count)
        if let lowestPrice, let highestPrice, lowestPrice < highestPrice { part.prices = lowestPrice...highestPrice }
        return part
    }
}

/// Per-instance chart state (`"main"` on `Trade`, or tile IDs when reused).
public struct ChartInstanceState: Sendable, Hashable, Codable {
    public static let mainInstanceId = "main"

    public var intervalId: String
    /// Active chart range, or `nil` when no range is lit (`A157`, reusable by `A186`).
    public var rangeId: ChartRangeId?
    public var zoomLevel: Int
    public var pinnedBar: PinnedBarAnchor?
    public var activeTool: ActiveChartTool?
    public var toolDrawing: ChartToolDragState?
    /// Candles that joined on the left because the user went there.
    public var olderBarCount: Int = 0
    /// `nil` as long as the user has not moved the chart.
    public internal(set) var viewedPart: ChartViewedPart?
    var shownBarCountBeforeOlder: Int = 0

    public init(
        intervalId: String = "5m",
        rangeId: ChartRangeId? = nil,
        zoomLevel: Int = 0,
        pinnedBar: PinnedBarAnchor? = nil,
        activeTool: ActiveChartTool? = nil,
        toolDrawing: ChartToolDragState? = nil
    ) {
        if let rangeId {
            self.rangeId = rangeId
            self.intervalId = ChartRangeCatalog.spec(for: rangeId).intervalId
        } else {
            self.rangeId = nil
            self.intervalId = ChartIntervalCatalog.spec(for: intervalId).id
        }
        self.zoomLevel = max(-6, min(8, zoomLevel))
        self.pinnedBar = pinnedBar
        self.activeTool = activeTool
        self.toolDrawing = toolDrawing
    }
}

/// Pointer or keyboard crosshair hover state on a chart (`chart.js` `hov`).
public struct ChartHoverState: Sendable, Hashable, Codable {
    public let instanceId: String
    public let x: Double
    public let y: Double
    public let barIndex: Int
    public let date: TradeDate?
    public let minuteOfDayET: Double?
    public let isKeyboardDriven: Bool
    /// Exact bar timestamp reported by the canvas or keyboard step (keeps candle identity across store refreshes).
    public let barTimestamp: Date?
    /// Exact price reported by the canvas or taken from the candle's close (avoids re-projecting `y` in another frame).
    public let price: Double?
    public let isInsidePlot: Bool
    public let isInsideVolume: Bool

    public init(
        instanceId: String,
        x: Double,
        y: Double,
        barIndex: Int,
        date: TradeDate? = nil,
        minuteOfDayET: Double? = nil,
        isKeyboardDriven: Bool = false,
        barTimestamp: Date? = nil,
        price: Double? = nil,
        isInsidePlot: Bool = true,
        isInsideVolume: Bool = false
    ) {
        self.instanceId = instanceId
        self.x = x
        self.y = y
        self.barIndex = barIndex
        self.date = date
        self.minuteOfDayET = minuteOfDayET
        self.isKeyboardDriven = isKeyboardDriven
        self.barTimestamp = barTimestamp
        self.price = price
        self.isInsidePlot = isInsidePlot
        self.isInsideVolume = isInsideVolume
    }
}

/// Target mutated when a horizontal chart price tag is dragged (`chart.js` `labelVals`).
public enum ChartDraggableTagTarget: Sendable, Hashable, Codable {
    case workingOrder(orderId: String, fieldKey: PortfolioModifyFieldKey, basePrice: Double)
    case alert(alertId: String, symbol: String, basePrice: Double)
    case draftLimit
    case draftStop
    case draftTrigger
    case draftTrailing
    case draftLimitOffset
    case draftPriceCap
    case draftBracketStop
    case draftBracketTarget

    /// The fields of the order window that a line of the draft stands for.
    var draftFields: Set<OrderTicketField> {
        switch self {
        case .workingOrder, .alert: []
        case .draftLimit: [.limitPrice]
        case .draftStop: [.stopPrice]
        case .draftTrigger: [.triggerPrice]
        case .draftTrailing: [.trailing, .initialStop]
        case .draftLimitOffset: [.limitOffset]
        case .draftPriceCap: [.priceCap]
        case .draftBracketStop: [.bracketStop]
        case .draftBracketTarget: [.bracketTarget]
        }
    }

    public var tagId: String {
        switch self {
        case .workingOrder(let orderId, _, _): return "o:\(orderId)"
        case .alert(let alertId, _, _): return "a:\(alertId)"
        case .draftLimit: return "d:entry"
        case .draftStop: return "d:stopPrice"
        case .draftTrigger: return "d:trigger"
        case .draftTrailing: return "d:trail"
        case .draftLimitOffset: return "d:lmtOffset"
        case .draftPriceCap: return "d:cap"
        case .draftBracketStop: return "d:stop"
        case .draftBracketTarget: return "d:target"
        }
    }
}

/// Active horizontal price-tag drag session (`> 3 pt` threshold; `Esc` cancels; never sends an order directly).
public struct ChartTagDragState: Sendable, Hashable, Codable {
    public static let dragThresholdPoints: Double = 3.0

    public let instanceId: String
    public let target: ChartDraggableTagTarget
    public let initialPrice: Double
    public let startY: Double
    public var currentY: Double
    public var currentPrice: Double
    public var hasMoved: Bool

    public init(
        instanceId: String,
        target: ChartDraggableTagTarget,
        initialPrice: Double,
        startY: Double,
        currentY: Double? = nil,
        currentPrice: Double? = nil,
        hasMoved: Bool = false
    ) {
        self.instanceId = instanceId
        self.target = target
        self.initialPrice = initialPrice
        self.startY = startY
        self.currentY = currentY ?? startY
        self.currentPrice = currentPrice ?? initialPrice
        self.hasMoved = hasMoved
    }
}

/// Mutable state slice for the `Trade` chart & gallery (`KeelStore.tradeChartState`).
public struct TradeChartWorkspaceState: Sendable, Hashable, Codable {
    public var pinnedIntervals: [String]
    public var showExtendedHours: Bool
    public var enabledMovingAverages: [Int]
    public var showVolume: Bool
    public var chartMode: ChartMode
    public var instancesById: [String: ChartInstanceState]
    public var hover: ChartHoverState?
    public var tagDrag: ChartTagDragState?
    /// The charts that can be seen, with their size (`setTradeChartVisible`).
    public internal(set) var visibleBoxesByInstanceId: [String: ChartBox] = [:]

    public init(
        pinnedIntervals: [String] = ChartIntervalCatalog.defaultPinnedIds,
        showExtendedHours: Bool = true,
        enabledMovingAverages: [Int] = [20, 50],
        showVolume: Bool = true,
        chartMode: ChartMode = .candles,
        instancesById: [String: ChartInstanceState] = [ChartInstanceState.mainInstanceId: ChartInstanceState()],
        hover: ChartHoverState? = nil,
        tagDrag: ChartTagDragState? = nil
    ) {
        self.pinnedIntervals = ChartIntervalCatalog.normalizedPinnedIds(pinnedIntervals)
        self.showExtendedHours = showExtendedHours
        self.enabledMovingAverages = enabledMovingAverages.sorted()
        self.showVolume = showVolume
        self.chartMode = chartMode
        self.instancesById = instancesById
        self.hover = hover
        self.tagDrag = tagDrag
    }

    public func instance(for id: String = ChartInstanceState.mainInstanceId) -> ChartInstanceState {
        instancesById[id] ?? ChartInstanceState()
    }
}

// MARK: - Trade Quote Header, Toolbar, Overlays, & Gallery Presentation Models

/// Action button in the Trade quote header (`Buy`, `Sell`, `Options`, `New Alert`).
public struct TradeHeaderActionButtonViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let title: String
    public let isEnabled: Bool
    public let disabledReason: String?
    public let tone: SemanticValueTone

    public init(
        id: String,
        title: String,
        isEnabled: Bool,
        disabledReason: String? = nil,
        tone: SemanticValueTone = .neutral
    ) {
        self.id = id
        self.title = title
        self.isEnabled = isEnabled
        self.disabledReason = disabledReason
        self.tone = tone
    }
}

/// Top quote header of the `Trade` page (`chart.js` `headVals`, `FEATURE-SPEC.md` §3).
public struct TradeQuoteHeaderViewModel: Sendable, Hashable, Codable {
    public let symbol: String
    public let name: String
    public let assetKind: AssetKind
    public let lastText: String
    public let changeText: String
    public let changePercentText: String
    public let directionArrow: String
    public let tone: SemanticValueTone
    public let colorRole: SemanticColorRole
    public let sessionTag: String?
    public let sessionTooltip: String
    public let extendedCloseComparisonLine: String?
    public let lastTradeTimestampText: String
    public let lastTradeTooltip: String
    public let hasOrderBookQuote: Bool
    public let bidAskText: String?
    public let bidAskSizesText: String?
    public let dayRangeText: String
    public let volumeText: String?
    public let isDelayed: Bool
    public let isFrozen: Bool
    public let frozenText: String?
    public let frozenTooltip: String?
    public let isReadOnlyIndex: Bool
    public let readOnlyIndexExplanation: String?
    public let proxyETFSymbol: String?
    public let buyButton: TradeHeaderActionButtonViewModel?
    public let sellButton: TradeHeaderActionButtonViewModel?
    public let optionsButton: TradeHeaderActionButtonViewModel
    public let newAlertButton: TradeHeaderActionButtonViewModel
    public let activeAlertCount: Int
    public let activeAlertBadgeText: String?
    public let activeAlertBadgeTooltip: String?
    /// Trading is halted: the word beside the price, and what it means (`A102`).
    public var haltedText: String?
    public var haltedTooltip: String?
    /// Whether the head says of when its price is: then the chart below does not say it again (`A211`).
    public var namesTimeOfPrice = false
}

/// Range chip on Group 1 of the Trade chart toolbar (`5D 1M 3M YTD 1Y 5Y Max`, `A157`).
public struct ChartRangeChipViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: ChartRangeId
    public let shortLabel: String
    public let longLabel: String
    public let tooltip: String
    public let isSelected: Bool
    /// Why IB has no bars of this range's interval for the contract; dimmed when non-nil.
    public let unavailableReason: String?
}

/// Pinned or fixed interval chip on the Trade chart toolbar (`D W M Q Y`, `1m 5m 15m 1h`).
public struct ChartPinnedIntervalChipViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let shortLabel: String
    public let tooltip: String
    public let isSelected: Bool
    /// Why IB has no such bars for the contract; the chip is dimmed then.
    public let unavailableReason: String?
}

/// Menu row in the `More` interval pull-down (`★` pin/unpin star alongside pinnable presets only; none for `D W M Q Y`).
public struct ChartIntervalMenuItemViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let shortLabel: String
    public let longLabel: String
    public let menuPillLabel: String
    public let isSelected: Bool
    public let isPinned: Bool
    public let isPinnable: Bool
    public let pinStarTooltip: String
    /// Why IB has no such bars for the contract; the row is dimmed then.
    public let unavailableReason: String?
}

/// Group section in the `More` interval pull-down (`Seconds`, `Minutes`, `Hours`, and `Days and Longer` only when needed).
public struct ChartIntervalMenuGroupViewModel: Sendable, Hashable, Codable, Identifiable {
    public var id: String { group.rawValue }
    public let group: ChartIntervalGroupId
    public let title: String
    public let footnote: String?
    public let items: [ChartIntervalMenuItemViewModel]
}

/// Indicator toggle item in the `Indicators` menu (`MA 5/10/20/50/200`, `Volume`, `Volume Profile`).
public struct ChartIndicatorOptionViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let label: String
    public let movingAveragePeriod: Int?
    public let isChecked: Bool
}

/// Controls bar directly above the Trade candle plot (`CHART-BAR.md` §1–3, `A157`).
public struct TradeChartToolbarViewModel: Sendable, Hashable, Codable {
    public static let intervalPopoverId = "chart.iv"
    public static let rangePopoverId = "chart.range"

    public let activeRangeId: ChartRangeId?
    public let activeRangeShortLabel: String?
    public let rangeChips: [ChartRangeChipViewModel]
    public let rangeButtonLabel: String
    public let isRangePopoverOpen: Bool
    public let activeIntervalId: String
    public let activeIntervalShortLabel: String
    public let activeIntervalLongLabel: String
    public let calendarChips: [ChartPinnedIntervalChipViewModel]
    public let pinnedChips: [ChartPinnedIntervalChipViewModel]
    public let moreButtonLabel: String
    public let isMoreIntervalActive: Bool
    public let isIntervalPopoverOpen: Bool
    public let intervalMenuGroups: [ChartIntervalMenuGroupViewModel]
    public let toolsButtonLabel: String
    public let indicatorOptions: [ChartIndicatorOptionViewModel]
    public let measureTools: [MeasureKind]
    public let patternTools: [PatternKind]
    public let activeTool: ActiveChartTool?
    public let toolBannerText: String?
    public let isExtendedHoursEnabled: Bool
    public var isExtendedHoursAvailable: Bool = true
    public let extendedHoursLabel: String
    public let extendedHoursTooltip: String
    public let isHollowRisingCandles: Bool
    public let areDetailsVisible: Bool
    public let isReplaying: Bool
    public let replayBadgeText: String?
}

/// Moving-average value displayed in the OHLCV readout strip (`MA 20`, `MA 50`, etc.).
public struct ChartReadoutMovingAverageViewModel: Sendable, Hashable, Codable, Identifiable {
    public var id: Int { period }
    public let period: Int
    public let label: String
    public let formattedValue: String
}

/// Single-bar OHLCV + change + MA readout strip (`"Latest"`, `"Pinned"`, or hovered bar; `chart.js` `ro`).
public struct TradeChartReadoutViewModel: Sendable, Hashable, Codable {
    public enum SourceKind: String, Sendable, Hashable, Codable {
        case latest
        case pinned
        case hovered
    }

    public let source: SourceKind
    public let barIndex: Int
    public let tagText: String?
    public let timeLabel: String
    public let openText: String
    public let highText: String
    public let lowText: String
    public let closeText: String
    public let changeSummaryText: String
    public let volumeText: String
    public let direction: Int
    public let tone: SemanticValueTone
    public let colorRole: SemanticColorRole
    public let movingAverages: [ChartReadoutMovingAverageViewModel]
}

/// Highlighted volume column and `"Vol <volume>"` callout when a bar is click-pinned (`chart.js` `pinCol`).
public struct PinnedVolumeColumnViewModel: Sendable, Hashable, Codable {
    public let barIndex: Int
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double
    public let calloutLabel: String
}

/// Crosshair overlay for the hovered bar and cursor Y price (`chart.js` `cross`).
public struct TradeChartCrosshairViewModel: Sendable, Hashable, Codable {
    public let barIndex: Int
    public let x: Double
    public let y: Double
    public let price: Double
    public let priceLabel: String
    public let timeLabel: String
    public let isInsidePlot: Bool
    public let isInsideVolume: Bool
    public let svgPath: String
}

/// Right-axis last-price tag with live bar/session countdown or `"Frozen"` badge (`chart.js` `last`).
public struct TradeChartLastPriceTagViewModel: Sendable, Hashable, Codable {
    public let price: Double
    public let y: Double
    public let priceLabel: String
    public let countdownOrStatusText: String?
    public let isFrozen: Bool
    public let tone: SemanticValueTone
    public let colorRole: SemanticColorRole
    public let tooltip: String
    public let dottedLinePath: String
}

/// Volume-at-price overlay growing leftward from the chart's right edge (`chart.js` `profileVals`).
public struct TradeChartVolumeProfileViewModel: Sendable, Hashable, Codable {
    public let bins: [VolumeProfileBin]
    public let geometry: VolumeProfileGeometry
    public let pointOfControl: VolumeProfileRow?
    public let caption: String
}

/// De-collided horizontal price line and right-edge draggable/fixed tag (`Avg`, `Order`, `Alert`, `OrderDraft`; `chart.js` `lineItems` + `labelVals`).
public struct TradeChartHorizontalLineViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let kind: ChartPriceLevelKind
    public let price: Double
    public let basePrice: Double
    public let lineY: Double
    public let labelY: Double
    public let offRange: LevelOffRange?
    public let displayText: String
    public let pendingChipText: String?
    public let isPendingModification: Bool
    public let isDraggable: Bool
    public let isDragging: Bool
    public let isFixedQuoteMark: Bool
    public let hasBellIcon: Bool
    public let isSelectedOrder: Bool
    public let dragTarget: ChartDraggableTagTarget?
    public let orderId: String?
    public let alertId: String?
    public let side: OrderSide?
    public let tooltip: String
}

/// Shaded risk, reward, trailing-band, or corner-note zone on the Trade chart (`chart.js` `zones`).
public struct TradeChartZoneViewModel: Sendable, Hashable, Codable, Identifiable {
    public enum Kind: String, Sendable, Hashable, Codable {
        case bracketLoss
        case bracketGain
        case trailingBand
        case cornerNote
    }

    public let id: String
    public let kind: Kind
    public let y: Double
    public let height: Double
    public let width: Double
    public let labelText: String?
    public let lowPrice: Double?
    public let highPrice: Double?

    public init(
        id: String,
        kind: Kind,
        y: Double,
        height: Double,
        width: Double,
        labelText: String?,
        lowPrice: Double? = nil,
        highPrice: Double? = nil
    ) {
        self.id = id
        self.kind = kind
        self.y = y
        self.height = height
        self.width = width
        self.labelText = labelText
        self.lowPrice = lowPrice
        self.highPrice = highPrice
    }
}

/// Pivot callout label drawn by a Pattern tool (`A`, `B`, `C`, `1`..`5`, `S`, `H`, `Neckline`, `Target`).
public struct TradeChartToolMarkViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let label: String
    public let x: Double
    public let y: Double
}

/// Rule validation line inside a Measure or Pattern tool overlay card.
public struct TradeChartToolRuleLineViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let text: String
    public let isFailedRule: Bool
}

/// Drawn Measure (`Ruler`, `Price Range`, `Time Range`) or Pattern (`Triangle`..`Double Bottom`) overlay (`chart.js` `toolDraw`).
public struct TradeChartToolOverlayViewModel: Sendable, Hashable, Codable {
    public let tool: ActiveChartTool
    public let title: String
    public let solidSVGPaths: [String]
    public let dashedSVGPaths: [String]
    public let shadedBox: ChartBox?
    public let marks: [TradeChartToolMarkViewModel]
    public let ruleLines: [TradeChartToolRuleLineViewModel]
    public let measurement: ChartMeasurement?
    public let patternAnalysis: PatternAnalysis?
    /// The candles it stands on now.
    public let place: ChartToolPlace
}

/// Empty-bars recovery prompt (e.g. pre-market when `Extended Hours` is turned off; `chart.js` `empty`).
public struct TradeChartEmptyStateViewModel: Sendable, Hashable, Codable {
    public enum RecoveryAction: String, Sendable, Hashable, Codable {
        case showExtendedHours
        case showDailyBars
        /// The interval has no bars for an option; hours have.
        case showHourBars
        /// Nothing to do but wait, or a refusal of IB.
        case none
    }

    public let message: String
    public let actionTitle: String?
    public let action: RecoveryAction
}

/// Sparkline tile in `Trade` Gallery mode (`⌥⌘2`, `Q-Peek.src.html` `gallery` for `!L.pf`).
public struct TradeGalleryTileViewModel: Sendable, Hashable, Codable, Identifiable {
    public var id: String { symbol }
    public let symbol: String
    public let name: String
    public let isReadOnlyIndex: Bool
    public let lastText: String
    public let changePercentText: String
    public let tone: SemanticValueTone
    public let colorRole: SemanticColorRole
    public let isFrozen: Bool
    public let sparkline: SparklineGeometry
    public let heldPositionBadge: String?
    public let activeAlertCount: Int
    public let isSelected: Bool
    /// Why there is no curve yet.
    public var chartMessage: String?
    /// Since when and why its price stands still.
    public var frozenHelp: String?
    /// The colour of the line: the change of the quote, or of the candles while no quote has come (`A102`).
    public var lineTone: SemanticValueTone = .neutral
    /// What the mark Halted means, while IBKR has halted trading in it (A122).
    public var haltedHelp: String?
}

/// Gallery presentation for the `Trade` page showing the selected watchlist's symbols as sparkline tiles (`Q-Peek.src.html` line 1007).
public struct TradeGalleryViewModel: Sendable, Hashable, Codable {
    public let isActive: Bool
    public let listId: String
    public let listTitle: String
    public let symbolCountText: String
    public let footerNote: String
    public let tiles: [TradeGalleryTileViewModel]
    public let emptyMessage: String?
}

/// Complete immutable, `Sendable` presentation model for the upper half (or full height when details are hidden) of the `Trade` page (`PLAN.md` §2 T16).
public struct TradeChartViewModel: Sendable, Hashable, Codable {
    public static let axisWidthPoints: Double = 58.0
    public static let timeAxisHeightPoints: Double = 18.0
    public static let toolbarHeightPoints: Double = 32.0
    public static let readoutHeightPoints: Double = 22.0
    public static let instantAlertSnapIncrement: Double = 0.05

    public let instanceId: String
    public let symbol: String
    public let displayMode: WorkspaceDisplayMode
    public let areDetailsVisible: Bool
    public let box: ChartBox
    public let plotWidth: Double
    public let plotHeight: Double
    public let quoteHeader: TradeQuoteHeaderViewModel
    public let toolbar: TradeChartToolbarViewModel
    public let bars: [Bar]
    public let frame: ChartFrame
    public internal(set) var readout: TradeChartReadoutViewModel
    public let pinnedVolumeHighlight: PinnedVolumeColumnViewModel?
    public internal(set) var crosshair: TradeChartCrosshairViewModel?
    public let lastPriceTag: TradeChartLastPriceTagViewModel?
    public let volumeProfile: TradeChartVolumeProfileViewModel?
    public let horizontalLevels: [TradeChartHorizontalLineViewModel]
    public let zones: [TradeChartZoneViewModel]
    public let toolOverlay: TradeChartToolOverlayViewModel?
    public let emptyState: TradeChartEmptyStateViewModel?
    public let gallery: TradeGalleryViewModel
    /// The prices of lines and tags that the scale takes in besides the candles.
    public internal(set) var scalePrices: [Double] = []
    /// Where somebody has moved the chart to; `nil` shows the newest candles.
    public internal(set) var part: ChartPart?
    /// The close of the bar before the first one.
    var closeBefore: Double?
    /// The candles before the first shown one, for the moving averages (`A102`).
    public var barsBefore: [Bar] = []
    /// Why the candles end in the past.
    public internal(set) var historyNote: String?
    /// Why the volume profile that is switched on is missing.
    public internal(set) var volumeProfileNote: String?
    /// The price of now that no quote names: the close of the running candles (`A211`).
    public internal(set) var runningPrice: Double?
    /// There is no price of now (`PriceOfNow`).
    public internal(set) var lacksPrice = false
    /// What the tag of the price would say under it: the axis keeps the room for it while there is no price.
    public internal(set) var countdownRoomText: String?
    /// Where the prices stand while no quote says it, for the steps of the scale; it is never shown.
    public internal(set) var levelWithoutQuote: Double?

    /// Computes the Trade chart container height for `viewportHeight`, expanding into the lower half when `Hide Details` (`⇧⌘Y`) is active (`Q-Peek.src.html` line 522).
    public static func recommendedChartHeight(
        viewportHeight: Double = 796.0,
        areDetailsVisible: Bool
    ) -> Double {
        // The head (48) and the bar of the replay (42).
        let headerAndTimelineAllowance = 90.0
        if areDetailsVisible {
            let raw = viewportHeight - headerAndTimelineAllowance - Double(KeelStore.defaultTradeDetailHeight)
            return min(max(raw, 240.0), 760.0)
        }
        return max(240.0, viewportHeight - headerAndTimelineAllowance)
    }
}

// MARK: - KeelStore Trade Chart & Trade Gallery View-Model Projection & Actions

extension KeelStore {
    /// Builds the live or replayed `TradeChartViewModel` for `symbol` (`navigation.activeSymbol` by default).
    public func tradeChartViewModel(
        symbol explicitSymbol: String? = nil,
        instanceId: String = ChartInstanceState.mainInstanceId,
        box explicitBox: ChartBox? = nil,
        viewportHeight: Double = 796.0
    ) async -> TradeChartViewModel {
        let resolvedSymbol = resolveTradeChartSymbol(explicitSymbol)
        let detailsVisible = settings.showTradeDetails
        let defaultHeight = TradeChartViewModel.recommendedChartHeight(
            viewportHeight: viewportHeight,
            areDetailsVisible: detailsVisible
        )
        let resolvedBox = explicitBox ?? ChartBox(x: 0.0, y: 0.0, width: 860.0, height: defaultHeight)
        let wlSnapshot = (await log.attempt("read the lists") { try await watchlistStore.snapshot() })
            ?? WatchlistWorkspaceSnapshot(lists: watchlists, selectedListId: selectedWatchlistId)
        return buildTradeChartViewModel(
            symbol: resolvedSymbol,
            instanceId: instanceId,
            box: resolvedBox,
            watchlistSnapshot: wlSnapshot
        )
    }

    /// The chart from what the store holds now, without waiting for the list store (`TradePageViewController`).
    public func tradeChartViewModelImmediate(
        box: ChartBox,
        instanceId: String = ChartInstanceState.mainInstanceId
    ) -> TradeChartViewModel {
        buildTradeChartViewModel(
            symbol: navigation.activeSymbol,
            instanceId: instanceId,
            box: box,
            watchlistSnapshot: WatchlistWorkspaceSnapshot(lists: watchlists, selectedListId: selectedWatchlistId)
        )
    }

    // MARK: - Range, Interval, Pinning, Zoom, Indicator, & `Hide Details` (`⇧⌘Y`) Actions

    /// Chooses a range (`5D 1M 3M YTD 1Y 5Y Max`), sets its paired interval, and shows that whole stretch (`A157`).
    /// Clicking the already-lit range restores that exact stretch whole again.
    public func selectTradeChartRange(
        _ rangeId: ChartRangeId,
        instanceId: String = ChartInstanceState.mainInstanceId
    ) {
        let act = LoggedAct(log, "select-trade-chart-range", ["rangeId": rangeId.rawValue, "instanceId": instanceId]); defer { act.end() }
        let rangeSpec = ChartRangeCatalog.spec(for: rangeId)
        let contract = chartContract(forSymbol: navigation.activeSymbol)
        if chartIntervalRefusal(rangeSpec.barInterval, for: contract) != nil {
            act.no("chartIntervalRefusal for range \(rangeId.rawValue)")
            return
        }
        var inst = tradeChartState.instance(for: instanceId)
        inst.rangeId = rangeSpec.id
        inst.intervalId = rangeSpec.intervalId
        inst.zoomLevel = 0
        inst.olderBarCount = 0
        inst.viewedPart = nil
        tradeChartState.instancesById[instanceId] = inst
        refreshTradeChartNeeds()
        closeT16PopoverIfMatching(TradeChartToolbarViewModel.rangePopoverId)
        closeT16PopoverIfMatching(TradeChartToolbarViewModel.intervalPopoverId)
        notifyT16StateChanged()
    }

    public func toggleTradeChartRangePopover(
        instanceId: String = ChartInstanceState.mainInstanceId,
        anchor: OverlayAnchorRect? = nil
    ) {
        let act = LoggedAct(log, "toggle-trade-chart-range-popover", ["instanceId": instanceId]); defer { act.end() }
        togglePopover(TradeChartToolbarViewModel.rangePopoverId, anchor: anchor, argument: instanceId)
    }

    public func selectTradeChartInterval(
        _ intervalId: String,
        instanceId: String = ChartInstanceState.mainInstanceId
    ) {
        let act = LoggedAct(log, "select-trade-chart-interval", ["intervalId": intervalId, "instanceId": instanceId]); defer { act.end() }
        let spec = ChartIntervalCatalog.spec(for: intervalId)
        var inst = tradeChartState.instance(for: instanceId)
        if inst.intervalId == spec.id, let activeRangeId = inst.rangeId {
            // Choosing the interval that is already lit while a range is lit puts only the range out (no jump, `A157`).
            let symbol = navigation.activeSymbol
            let box = tradeChartState.visibleBoxesByInstanceId[instanceId] ?? ChartBox(x: 0.0, y: 0.0, width: 860.0, height: 420.0)
            let width = max(80.0, max(200.0, floor(box.width)) - TradeChartViewModel.axisWidthPoints)
            let fitting = Self.fittingBarCount(plotWidth: width, interval: spec.barInterval, zoomLevel: inst.zoomLevel)
            if let request = tradeChartRequest(symbol: symbol, instance: inst, visibleCount: fitting) {
                let bars = chartSeries(request, quote: chartQuote(forSymbol: symbol)).bars
                if !bars.isEmpty {
                    let schedule = chartSchedule(forSymbol: symbol)
                    let startIdx = ChartRangeCatalog.spec(for: activeRangeId).firstBarIndex(in: bars, schedule: schedule)
                    let part = ChartPart(left: Double(startIdx), count: Double(bars.count - startIdx) + ChartViewedPart.room)
                    inst.viewedPart = ChartViewedPart(subject: chartSubject(of: inst, symbol: symbol), part: part, of: bars)
                }
            }
            inst.rangeId = nil
        } else {
            inst.intervalId = spec.id
            inst.rangeId = nil
            inst.zoomLevel = 0
            inst.olderBarCount = 0
            inst.viewedPart = nil
        }
        tradeChartState.instancesById[instanceId] = inst
        refreshTradeChartNeeds()
        closeT16PopoverIfMatching(TradeChartToolbarViewModel.intervalPopoverId)
        closeT16PopoverIfMatching(TradeChartToolbarViewModel.rangePopoverId)
        notifyT16StateChanged()
    }

    /// Toggles `★` favorite pin status for `intervalId` on the chart toolbar (`chart.js` `ivMenu.star`).
    /// Only seconds, minutes, and hours can be pinned; `D W M Q Y` and ranges cannot (`A157`).
    public func togglePinnedChartInterval(_ intervalId: String) {
        let act = LoggedAct(log, "toggle-pinned-chart-interval", ["intervalId": intervalId]); defer { act.end() }
        guard ChartIntervalCatalog.isPinnable(intervalId) else {
            act.no("interval \(intervalId) is not pinnable")
            return
        }
        let canonicalId = ChartIntervalCatalog.spec(for: intervalId).id
        var next = ChartIntervalCatalog.normalizedPinnedIds(tradeChartState.pinnedIntervals)
        if let idx = next.firstIndex(of: canonicalId) {
            next.remove(at: idx)
        } else {
            next.append(canonicalId)
            next = ChartIntervalCatalog.normalizedPinnedIds(next)
        }
        tradeChartState.pinnedIntervals = next
        notifyT16StateChanged()
    }

    public func toggleTradeChartIntervalPopover(
        instanceId: String = ChartInstanceState.mainInstanceId,
        anchor: OverlayAnchorRect? = nil
    ) {
        let act = LoggedAct(log, "toggle-trade-chart-interval-popover", ["instanceId": instanceId]); defer { act.end() }
        togglePopover(TradeChartToolbarViewModel.intervalPopoverId, anchor: anchor, argument: instanceId)
    }

    public func zoomTradeChart(by delta: Int, instanceId: String = ChartInstanceState.mainInstanceId) {
        let act = LoggedAct(log, "zoom-trade-chart", ["delta": delta, "instanceId": instanceId]); defer { act.end() }
        isRangeSetByPerson = true
        defer { isRangeSetByPerson = false }
        guard let next = zoomedTradeChart(by: delta, instanceId: instanceId) else { act.no("a zoom step that is left"); return }
        isChartUnderGesture = false
        tradeChartState.instancesById[instanceId] = next
        refreshTradeChartNeeds()
        notifyT16StateChanged()
    }

    /// Whether a zoom step changes what the chart shows; Zoom In and Zoom Out are dimmed at the limit.
    public func canZoomTradeChart(by delta: Int, instanceId: String = ChartInstanceState.mainInstanceId) -> Bool {
        zoomedTradeChart(by: delta, instanceId: instanceId) != nil
    }

    /// The chart with a quarter fewer candles or more; `nil` when it stays as it is.
    /// Any zoom puts an active range out without jumping the picture (`A157`).
    private func zoomedTradeChart(by delta: Int, instanceId: String) -> ChartInstanceState? {
        guard delta != 0 else { return nil }
        let symbol = navigation.activeSymbol
        var inst = tradeChartState.instance(for: instanceId)
        let spec = ChartIntervalCatalog.spec(for: inst.intervalId)
        let activeRange = inst.rangeId.map(ChartRangeCatalog.spec(for:))
        let schedule = chartSchedule(forSymbol: symbol)
        let box = tradeChartState.visibleBoxesByInstanceId[instanceId] ?? ChartBox(x: 0.0, y: 0.0, width: 860.0, height: 420.0)
        let width = max(80.0, max(200.0, floor(box.width)) - TradeChartViewModel.axisWidthPoints)
        let fitting = Self.fittingBarCount(plotWidth: width, interval: spec.barInterval, zoomLevel: inst.zoomLevel)
        guard let request = tradeChartRequest(symbol: symbol, instance: inst, visibleCount: fitting) else { return nil }
        let bars = chartSeries(request, quote: nil).bars
        guard !bars.isEmpty else { return nil }
        let hasMore = !market.hasOldestBar(chartSeriesKey(request))
        let (newest, room) = (Double(bars.count), ChartViewedPart.room)

        let shown = viewedPart(of: inst, symbol: symbol)?.part(in: bars) ?? {
            if let activeRange {
                let startIdx = activeRange.firstBarIndex(in: bars, schedule: schedule)
                let count = Double(bars.count - startIdx)
                return ChartPart(left: Double(startIdx), count: count + room)
            }
            let count = min(Double(fitting), newest)
            return ChartPart(left: newest - count, count: count + room)
        }()
        // Those that are still to come count too: the chart asks for them.
        let limits = ChartPart.countLimits(barCount: hasMore ? .max : bars.count, plotWidth: width, gapRight: room)
        let wanted = min(max(shown.count * pow(1.25, -Double(delta)), limits.lowerBound), limits.upperBound)
        guard abs(wanted - shown.count) > 1e-6 else { return nil }
        // About the newest candle while it is in sight, else about the middle.
        let fixed = shown.right >= newest - 1e-6 ? newest - 0.5 : shown.left + shown.count / 2
        var next = shown
        next.count = wanted
        next.left = fixed - (fixed - shown.left) * wanted / shown.count
        inst.rangeId = nil
        inst.viewedPart = ChartViewedPart(subject: chartSubject(of: inst, symbol: symbol), part: next, of: bars)
        // Farther back than the candles that are there: as many as are wanted have to come.
        if next.left < 0, hasMore { inst.viewedPart?.barCount = Int(ceil(wanted)) }
        return inst
    }

    public func setTradeChartZoom(_ zoom: Int, instanceId: String = ChartInstanceState.mainInstanceId) {
        let act = LoggedAct(log, "set-trade-chart-zoom", ["zoom": zoom, "instanceId": instanceId]); defer { act.end() }
        isRangeSetByPerson = true
        defer { isRangeSetByPerson = false }
        var inst = tradeChartState.instance(for: instanceId)
        inst.rangeId = nil
        inst.zoomLevel = max(-6, min(8, zoom))
        inst.viewedPart = nil
        tradeChartState.instancesById[instanceId] = inst
        refreshTradeChartNeeds()
        notifyT16StateChanged()
    }

    /// A gesture has brought the chart to `part` of `bars`, the candles it shows. It is told once the gesture rests, which is the one
    /// line of the log (`chartPart`, from where to where), and before that only when older candles are needed.
    public func viewTradeChart(
        _ part: ChartPart,
        of bars: [Bar],
        in box: ChartBox = ChartBox(x: 0.0, y: 0.0, width: 860.0, height: 420.0),
        isAtRest: Bool = true,
        needsOlder: Bool = false,
        clearsRange: Bool = true,
        instanceId: String = ChartInstanceState.mainInstanceId
    ) {
        guard !bars.isEmpty else { return }
        isRangeSetByPerson = true
        isChartUnderGesture = !isAtRest
        defer { isRangeSetByPerson = false }
        var inst = tradeChartState.instance(for: instanceId)
        let clearedRange = clearsRange && inst.rangeId != nil
        if clearsRange { inst.rangeId = nil }
        let viewed = ChartViewedPart(subject: chartSubject(of: inst, symbol: navigation.activeSymbol), part: part, of: bars)
        let isNew = inst.viewedPart != viewed || clearedRange
        inst.viewedPart = viewed
        tradeChartState.instancesById[instanceId] = inst
        if needsOlder { showOlderTradeChartBars(instanceId: instanceId, in: box) }
        if isNew || needsOlder { notifyT16StateChanged() }
    }

    /// The newest candles again, with the width a chart begins with and prices that fit.
    public func showNewestTradeChartBars(instanceId: String = ChartInstanceState.mainInstanceId) {
        let act = LoggedAct(log, "show-newest-trade-chart-bars", ["instanceId": instanceId]); defer { act.end() }
        var inst = tradeChartState.instance(for: instanceId)
        inst.viewedPart = nil
        inst.zoomLevel = 0
        inst.olderBarCount = 0
        tradeChartState.instancesById[instanceId] = inst
        refreshTradeChartNeeds()
        notifyT16StateChanged()
    }

    /// Whether the chart of `symbol` has a volume below its candles: IBKR sends none for an index.
    public func showsChartVolume(forSymbol symbol: String) -> Bool {
        tradeChartState.showVolume && chartContract(forSymbol: symbol)?.kind != .index
    }

    /// The trade date that runs on a chart: that of now, or of the moment that is replayed.
    public func chartToday(_ schedule: SessionSchedule) -> TradeDate {
        schedule.tradeDate(at: replayEngine.isReplaying ? replayEngine.moment.timestamp : clock.now)
    }

    /// So many candles a chart begins with, those behind the newest one included.
    public func automaticTradeChartCount(in box: ChartBox, instanceId: String = ChartInstanceState.mainInstanceId) -> Double {
        let inst = tradeChartState.instance(for: instanceId)
        let spec = ChartIntervalCatalog.spec(for: inst.intervalId)
        if let rangeId = inst.rangeId, ChartRangeCatalog.spec(for: rangeId).span == .allHistory {
            return .greatestFiniteMagnitude
        }
        let width = max(80.0, max(200.0, floor(box.width)) - TradeChartViewModel.axisWidthPoints)
        return Double(Self.fittingBarCount(plotWidth: width, interval: spec.barInterval, zoomLevel: 0)) + ChartViewedPart.room
    }

    private func chartSubject(of instance: ChartInstanceState, symbol: String) -> ChartViewedPart.Subject {
        ChartViewedPart.Subject(
            symbol: symbol,
            intervalId: instance.intervalId,
            showsExtendedHours: tradeChartState.showExtendedHours,
            replayedDay: replayEngine.isReplaying ? replayEngine.moment.tradeDate : nil
        )
    }

    private func viewedPart(of instance: ChartInstanceState, symbol: String) -> ChartViewedPart? {
        guard let part = instance.viewedPart, part.subject == chartSubject(of: instance, symbol: symbol) else { return nil }
        return part
    }

    public func setTradeChartExtendedHours(_ enabled: Bool) {
        let act = LoggedAct(log, "set-trade-chart-extended-hours", ["enabled": enabled]); defer { act.end() }
        guard tradeChartState.showExtendedHours != enabled else { act.no("tradeChartState.showExtendedHours != enabled"); return }
        tradeChartState.showExtendedHours = enabled
        refreshTradeChartNeeds()
        notifyT16StateChanged()
    }

    public func toggleTradeChartMovingAverage(_ period: Int) async {
        let act = LoggedAct(log, "toggle-trade-chart-moving-average", ["period": period]); defer { act.end() }
        guard ChartIntervalCatalog.availableMovingAverages.contains(period) else { act.no("ChartIntervalCatalog.availableMovingAverages.contains(period)"); return }
        if !settings.showMovingAverages {
            await setMovingAveragesVisible(true)
        }
        if let idx = tradeChartState.enabledMovingAverages.firstIndex(of: period) {
            tradeChartState.enabledMovingAverages.remove(at: idx)
        } else {
            tradeChartState.enabledMovingAverages.append(period)
            tradeChartState.enabledMovingAverages.sort()
        }
        refreshTradeChartNeeds()
        notifyT16StateChanged()
    }

    public func setTradeChartShowVolume(_ show: Bool) {
        let act = LoggedAct(log, "set-trade-chart-show-volume", ["show": show]); defer { act.end() }
        guard tradeChartState.showVolume != show else { act.no("tradeChartState.showVolume != show"); return }
        tradeChartState.showVolume = show
        notifyT16StateChanged()
    }

    /// Toggles the lower `Trade` details pane (`⇧⌘Y` / timeline chevron; `Q-Peek.src.html` line 769).
    public func toggleTradeDetails() async {
        let act = LoggedAct(log, "toggle-trade-details"); defer { act.end() }
        await setTradeDetailsVisible(!settings.showTradeDetails)
    }

    // MARK: - Crosshair Hover, Keyboard Scrubbing, & Click-to-Pin Bar (`Esc` Unpins)

    public func hoverTradeChart(
        x: Double,
        y: Double,
        in box: ChartBox = ChartBox(x: 0.0, y: 0.0, width: 860.0, height: 420.0),
        symbol explicitSymbol: String? = nil,
        instanceId: String = ChartInstanceState.mainInstanceId
    ) {
        let sym = resolveTradeChartSymbol(explicitSymbol)
        let computed = computeChartBarsAndFrame(symbol: sym, instanceId: instanceId, box: box)
        let cross = ChartGeometry.crosshair(in: computed.frame, px: x, py: y)
        let bar = computed.bars.indices.contains(cross.barIndex) ? computed.bars[cross.barIndex] : nil
        let wall = bar.map { EasternWallTime(date: $0.timestamp) }
        let minute = wall.map { Double($0.minuteOfDay) + Double($0.second) / 60.0 }
        tradeChartState.hover = ChartHoverState(
            instanceId: instanceId,
            x: x,
            y: y,
            barIndex: cross.barIndex,
            date: wall?.calendarDate,
            minuteOfDayET: minute,
            isKeyboardDriven: false,
            barTimestamp: bar?.timestamp,
            price: cross.price,
            isInsidePlot: cross.isInsidePlot,
            isInsideVolume: cross.isInsideVolume
        )
        notifyT16StateChanged()
    }

    public func clearTradeChartHover(instanceId: String? = nil) {
        if let instanceId, tradeChartState.hover?.instanceId != instanceId {
            return
        }
        guard tradeChartState.hover != nil else { return }
        tradeChartState.hover = nil
        notifyT16StateChanged()
    }

    /// Scrubs the hovered bar left (`-1`) or right (`+1`) with arrow keys (`chart.js` `key`).
    /// `visibleBars` is the range of candles in sight on the canvas when a canvas draws the chart.
    @discardableResult
    public func stepTradeChartHoverBar(
        direction: Int,
        in box: ChartBox = ChartBox(x: 0.0, y: 0.0, width: 860.0, height: 420.0),
        symbol explicitSymbol: String? = nil,
        instanceId: String = ChartInstanceState.mainInstanceId,
        visibleBars: ClosedRange<Int>? = nil
    ) -> Bool {
        guard direction != 0 else { return false }
        let sym = resolveTradeChartSymbol(explicitSymbol)
        let computed = computeChartBarsAndFrame(symbol: sym, instanceId: instanceId, box: box)
        guard !computed.bars.isEmpty else { return false }

        let visibleRange: ClosedRange<Int>
        if let visibleBars {
            let lo = min(max(0, visibleBars.lowerBound), computed.bars.count - 1)
            let hi = min(max(lo, visibleBars.upperBound), computed.bars.count - 1)
            visibleRange = lo...hi
        } else {
            visibleRange = computed.frame.fromIndex...computed.frame.toIndex
        }

        let inst = tradeChartState.instance(for: instanceId)
        let pinnedIdx = resolvePinnedBarIndex(anchor: inst.pinnedBar, in: computed.bars, schedule: computed.schedule)
        let currentIdx: Int
        if let hov = tradeChartState.hover, hov.instanceId == instanceId,
           let hovered = hoveredBarIndex(hov, in: computed, visibleRange: visibleRange) {
            currentIdx = hovered
        } else if let pinnedIdx {
            currentIdx = min(max(visibleRange.lowerBound, pinnedIdx), visibleRange.upperBound)
        } else {
            currentIdx = visibleRange.upperBound
        }
        let step = direction > 0 ? 1 : -1
        let targetIdx = min(max(visibleRange.lowerBound, currentIdx + step), visibleRange.upperBound)
        let bar = computed.bars[targetIdx]
        let wall = EasternWallTime(date: bar.timestamp)
        let nextHover = ChartHoverState(
            instanceId: instanceId,
            x: computed.frame.x(forBarAt: targetIdx),
            y: computed.frame.y(forPrice: bar.close),
            barIndex: targetIdx,
            date: wall.calendarDate,
            minuteOfDayET: Double(wall.minuteOfDay) + Double(wall.second) / 60.0,
            isKeyboardDriven: true,
            barTimestamp: bar.timestamp,
            price: bar.close,
            isInsidePlot: true,
            isInsideVolume: false
        )
        if tradeChartState.hover != nextHover {
            tradeChartState.hover = nextHover
            notifyT16StateChanged()
        }
        return true
    }

    /// The bar the hover reads: resolved from the candle's own timestamp when known (both canvas hover and arrow keys),
    /// falling back to `hover.x` only for legacy point-only callers without a candle identity.
    private func hoveredBarIndex(
        _ hover: ChartHoverState,
        in computed: ComputedBarsAndFrame,
        visibleRange: ClosedRange<Int>? = nil
    ) -> Int? {
        guard !computed.bars.isEmpty else { return nil }
        let resolved: Int?
        if let ts = hover.barTimestamp {
            if computed.bars.indices.contains(hover.barIndex), computed.bars[hover.barIndex].timestamp == ts {
                resolved = hover.barIndex
            } else {
                resolved = ChartGeometry.indexAtTime(
                    bars: computed.bars, at: ts, extendedHours: effectiveChartExtendedHours(forSymbol: navigation.activeSymbol), schedule: computed.schedule
                )
            }
        } else if let date = hover.date, let minute = hover.minuteOfDayET {
            let totalSeconds = Int((minute * 60.0).rounded())
            let wall = EasternWallTime(calendarDate: date, minuteOfDay: totalSeconds / 60, second: totalSeconds % 60)
            resolved = ChartGeometry.indexAtTime(
                bars: computed.bars, wallTime: wall, extendedHours: effectiveChartExtendedHours(forSymbol: navigation.activeSymbol), schedule: computed.schedule
            )
        } else {
            let index = ChartGeometry.crosshair(in: computed.frame, px: hover.x, py: hover.y).barIndex
            return computed.bars.indices.contains(index) ? index : nil
        }
        guard let index = resolved, computed.bars.indices.contains(index) else { return nil }
        if let visibleRange {
            return min(max(index, visibleRange.lowerBound), visibleRange.upperBound)
        }
        return index
    }

    /// Clicks the chart plot to pin or unpin the bar under `x` (`chart.js` `svgEv.click`).
    @discardableResult
    public func clickTradeChartToTogglePinBar(
        atX x: Double,
        y: Double = 40.0,
        in box: ChartBox = ChartBox(x: 0.0, y: 0.0, width: 860.0, height: 420.0),
        symbol explicitSymbol: String? = nil,
        instanceId: String = ChartInstanceState.mainInstanceId
    ) -> PinnedBarAnchor? {
        var inst = tradeChartState.instance(for: instanceId)
        guard inst.activeTool == nil else { return inst.pinnedBar }
        let sym = resolveTradeChartSymbol(explicitSymbol)
        let computed = computeChartBarsAndFrame(symbol: sym, instanceId: instanceId, box: box)
        guard x <= computed.plotWidth, !computed.bars.isEmpty else { return inst.pinnedBar }

        let cross = ChartGeometry.crosshair(in: computed.frame, px: x, py: y)
        guard computed.bars.indices.contains(cross.barIndex) else { return inst.pinnedBar }
        let clickedAnchor = PinnedBarAnchor(bar: computed.bars[cross.barIndex])
        if inst.pinnedBar == clickedAnchor {
            inst.pinnedBar = nil
        } else {
            inst.pinnedBar = clickedAnchor
        }
        tradeChartState.instancesById[instanceId] = inst
        updateChartTransientToolMarker()
        notifyT16StateChanged()
        return inst.pinnedBar
    }

    public func unpinTradeChartBar(instanceId: String = ChartInstanceState.mainInstanceId) {
        let act = LoggedAct(log, "unpin-trade-chart-bar", ["instanceId": instanceId]); defer { act.end() }
        var inst = tradeChartState.instance(for: instanceId)
        guard inst.pinnedBar != nil else { act.no("inst.pinnedBar != nil"); return }
        inst.pinnedBar = nil
        tradeChartState.instancesById[instanceId] = inst
        updateChartTransientToolMarker()
        notifyT16StateChanged()
    }

    // MARK: - Horizontal Price-Tag Dragging (Order Pending Modify, Alert Move + Undo, OrderDraft Sync)

    /// Starts dragging a modifiable working-order tag, price-level alert tag, or `OrderDraft` price tag (`chart.js` `labelVals`).
    @discardableResult
    public func beginTradeChartTagDrag(
        tagId: String,
        startY: Double,
        in box: ChartBox = ChartBox(x: 0.0, y: 0.0, width: 860.0, height: 420.0),
        symbol explicitSymbol: String? = nil,
        instanceId: String = ChartInstanceState.mainInstanceId
    ) -> Bool {
        let sym = resolveTradeChartSymbol(explicitSymbol)
        let wlSnapshot = WatchlistWorkspaceSnapshot(lists: watchlists, selectedListId: selectedWatchlistId)
        let vm = buildTradeChartViewModel(
            symbol: sym,
            instanceId: instanceId,
            box: box,
            watchlistSnapshot: wlSnapshot
        )
        guard let line = vm.horizontalLevels.first(where: { $0.id == tagId }),
              line.isDraggable,
              let target = line.dragTarget else {
            return false
        }
        tradeChartState.tagDrag = ChartTagDragState(
            instanceId: instanceId,
            target: target,
            initialPrice: line.price,
            startY: startY
        )
        updateChartTransientToolMarker()
        notifyT16StateChanged()
        return true
    }

    /// The line of `target` is being dragged on the chart and stands at `price` now.
    public func moveTradeChartTag(
        _ target: ChartDraggableTagTarget,
        from initialPrice: Double,
        to price: Double,
        instanceId: String = ChartInstanceState.mainInstanceId
    ) {
        let hasMoved = abs(price - initialPrice) >= 1e-6
        // The canvas keeps to the step at the last price; the line may stand where another one holds.
        let step = chartPriceStep(forSymbol: resolveTradeChartSymbol(nil), at: price)
        tradeChartState.tagDrag = ChartTagDragState(
            instanceId: instanceId,
            target: target,
            initialPrice: initialPrice,
            startY: 0,
            currentY: hasMoved ? 12 : 0,
            currentPrice: hasMoved ? max(step, ChartGeometry.snap(price, to: step)) : price,
            hasMoved: hasMoved
        )
        notifyT16StateChanged()
    }

    public func updateTradeChartTagDrag(
        currentY: Double,
        in box: ChartBox = ChartBox(x: 0.0, y: 0.0, width: 860.0, height: 420.0),
        symbol explicitSymbol: String? = nil
    ) {
        guard var drag = tradeChartState.tagDrag else { return }
        let dy = currentY - drag.startY
        if abs(dy) >= ChartTagDragState.dragThresholdPoints {
            drag.hasMoved = true
        }
        let sym = resolveTradeChartSymbol(explicitSymbol)
        let computed = computeChartBarsAndFrame(symbol: sym, instanceId: drag.instanceId, box: box)
        let y0 = computed.frame.y(forPrice: drag.initialPrice)
        let rawPx = computed.frame.price(atY: y0 + dy)
        let step = chartPriceStep(forSymbol: sym, at: rawPx)
        let snapped = max(step, ChartGeometry.snap(rawPx, to: step))
        drag.currentY = currentY
        drag.currentPrice = snapped
        tradeChartState.tagDrag = drag
        notifyT16StateChanged()
    }

    /// Commits or cancels an active price-tag drag (`chart.js` `labelVals.end`).
    ///
    /// - Working order tag: stages `PortfolioPendingOrderModification` (`"→ <px> · Modify…"`), never sending an order before Review confirmation! Clicking without dragging selects the order and opens Review if a pending change already exists.
    /// - Alert tag: moves the alert's price level, saves `alerts.json`, and records `"Move Alert"` on `UndoStack` in `.alerts`.
    /// - Draft tag: mutates `activeOrderDraft` (`isTouched = true`).
    public func endTradeChartTagDrag(cancelled: Bool = false) async {
        guard let drag = tradeChartState.tagDrag else { return }
        let act = LoggedAct(log, "end-trade-chart-tag-drag", [
            "tag": String(describing: drag.target), "moved": drag.hasMoved, "from": drag.initialPrice, "to": drag.currentPrice,
            "cancelled": cancelled
        ])
        defer { act.end() }
        tradeChartState.tagDrag = nil
        updateChartTransientToolMarker()

        if cancelled || !drag.hasMoved {
            if !cancelled, !drag.hasMoved, case .workingOrder(let orderId, _, _) = drag.target {
                setSelection(.order(id: orderId))
                if portfolioState.pendingModificationsByOrderId[orderId] != nil && tradeGate.isAllowed {
                    _ = openModifyOrderReview(orderId: orderId)
                }
            } else {
                notifyT16StateChanged()
            }
            return
        }

        let newPrice = drag.currentPrice
        switch drag.target {
        case .workingOrder(let orderId, let fieldKey, let basePrice):
            if abs(newPrice - basePrice) < 1e-6 {
                portfolioState.pendingModificationsByOrderId.removeValue(forKey: orderId)
            } else {
                var patch = BrokerOrderPatch()
                switch fieldKey {
                case .limitPrice:
                    patch.limitPrice = newPrice
                case .stopPrice:
                    patch.stopPrice = newPrice
                case .triggerPrice:
                    patch.triggerPrice = newPrice
                case .trailingAmount:
                    patch.trailing = .amount(newPrice)
                case .priceCap:
                    patch.priceCap = newPrice
                case .trailingPercent:
                    patch.trailing = .percent(newPrice)
                }
                if let pending = PortfolioPendingOrderModification.make(orderId: orderId, patch: patch, localizer: localizer) {
                    portfolioState.pendingModificationsByOrderId[orderId] = pending
                }
            }
            notifyT16StateChanged()

        case .alert(let alertId, _, _):
            _ = await moveAlertLevel(alertId: alertId, toPrice: newPrice)

        case .draftLimit, .draftStop, .draftTrigger, .draftTrailing, .draftLimitOffset, .draftPriceCap, .draftBracketStop, .draftBracketTarget:
            applyDraggedPriceToActiveOrderDraft(target: drag.target, price: newPrice)
        }
    }

    /// Discards a staged chart/cell order modification before Review confirmation (`chart.js` `labelVals.drop`).
    public func discardPendingOrderModification(orderId: String) {
        let act = LoggedAct(log, "discard-pending-order-modification", ["orderId": orderId]); defer { act.end() }
        guard portfolioState.pendingModificationsByOrderId.removeValue(forKey: orderId) != nil else {
            act.no("portfolioState.pendingModificationsByOrderId.removeValue(forKey: orderId) != nil")
            return
        }
        notifyT16StateChanged()
    }

    // MARK: - Alert Level Move & `0.05`-Snapped Instant Chart Alert (`⌘Z` / `⇧⌘Z` Undo in `.alerts`)

    /// Moves an existing price-level `AlertRule` to `rawNewPrice`, persisting to `DiskStore` and recording `"Move Alert"` on `UndoStack`.
    @discardableResult
    public func moveAlertLevel(alertId: String, toPrice rawNewPrice: Double) async -> Bool {
        let act = LoggedAct(log, "move-alert-level", ["alertId": alertId, "rawNewPrice": rawNewPrice]); defer { act.end() }
        guard let existing = alertEngineState.rules.first(where: { $0.id == alertId }),
              rawNewPrice.isFinite,
              rawNewPrice > 0.0 else {
            return act.no("let existing = alertEngineState.rules.first(where: { $0.id == alertId }), rawNewPrice.i...")
        }
        let symbol = existing.subject.underlyingSymbol ?? navigation.activeSymbol
        let currentQuote = equityOrIndexQuote(forSymbol: symbol)
        let currentLast = currentQuote?.last
        let snapped = AlertKindCatalog.snapToTick(rawNewPrice, minTick: existing.subject.minTick)
        if let prevLevel = existing.chartLevelPrice, abs(prevLevel - snapped) < 1e-6 {
            notifyT16StateChanged()
            return act.no()
        }

        let updated = existing.movingLevel(to: snapped, currentPrice: currentLast)
        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        guard let committed = (await act.attempt("keep the alert") { try await addOrReplaceAlertRule(updated, tellOnFailure: true) }) ?? nil else {
            return false
        }

        let pxLabel = existing.subject.priceText(snapped)
        await recordAlertChange(
            label: "Move Alert",
            note: "Moved \(symbol) alert to \(pxLabel).",
            origin: .chart(symbol: symbol),
            from: existing,
            to: committed
        )
        return true
    }

    /// Creates a one-gesture `"Alert at <price>"` rule snapped to `0.05` (`chart.js` `chartMenu`, `PLAN.md` §2 T16), persisting to `DiskStore` and recording `"Add Alert"` on `UndoStack`.
    @discardableResult
    public func createInstantPriceAlert(
        symbol explicitSymbol: String? = nil,
        atRawPrice rawPrice: Double
    ) async -> AlertRule? {
        let act = LoggedAct(log, "create-price-alert", ["symbol": explicitSymbol, "price": rawPrice]); defer { act.end() }
        let sym = resolveTradeChartSymbol(explicitSymbol)
        guard rawPrice.isFinite, rawPrice > 0.0,
              let contract = chartContract(forSymbol: sym) else {
            act.no("no such price or contract")
            return nil
        }
        let allowIndex = settings.alertConfiguration.allowIndexAlerts
        if contract.kind == .index && !allowIndex {
            act.no("alerts on an index are off")
            return nil
        }
        let snappedPrice = ChartGeometry.snap(rawPrice, to: instantAlertStep(forSymbol: sym, at: rawPrice))
        guard snappedPrice > 0.0,
              let subject = try? AlertSubject.forContract(contract, allowIndex: allowIndex) else {
            act.no("the contract takes no alert")
            return nil
        }

        let currentQuote = quote(for: contract)
        let currentLast = currentQuote?.last ?? snappedPrice
        let kind: AlertKindId = (snappedPrice >= currentLast) ? .risesAbove : .fallsBelow
        let params: AlertParameterValues = [.value: .number(snappedPrice)]
        let condition = AlertCondition(kind: kind, parameters: params, priceBasis: .last)
        let ruleId = makeNextT16AlertId()

        guard let created = try? AlertRule(
            id: ruleId,
            subject: subject,
            condition: condition,
            repeatRule: .onlyOnce,
            hours: .preMarketToAfterHours,
            note: "",
            isEnabled: true,
            isArmed: true,
            createdAt: clock.now,
            createdViaGesture: true,
            chartLevelPrice: snappedPrice,
            lastEvaluatedValue: currentLast,
            allowIndexAlerts: allowIndex
        ) else {
            act.no("the alert is not valid")
            return nil
        }

        changesOnTheWay.begin(); defer { changesOnTheWay.end() }
        guard let committed = (await act.attempt("keep the alert") { try await addOrReplaceAlertRule(created, tellOnFailure: true) }) ?? nil else {
            return nil
        }
        let dp = chartPriceDecimals(forSymbol: sym)
        let pxText = KeelFormat.price(snappedPrice, upTo: dp)
        await recordAlertChange(
            label: "Add Alert",
            note: "Alert set on \(sym) at \(pxText).",
            origin: .chart(symbol: sym),
            from: nil,
            to: committed
        )
        return committed
    }

    /// Creates an instant `0.05`-snapped price alert at pointer `(x, y)` inside `box` (right-click `"Alert at <px>"` or `⌥`-click on the chart).
    @discardableResult
    public func createInstantPriceAlertAtChartPoint(
        x: Double,
        y: Double,
        in box: ChartBox = ChartBox(x: 0.0, y: 0.0, width: 860.0, height: 420.0),
        symbol explicitSymbol: String? = nil,
        instanceId: String = ChartInstanceState.mainInstanceId
    ) async -> AlertRule? {
        let sym = resolveTradeChartSymbol(explicitSymbol)
        let computed = computeChartBarsAndFrame(symbol: sym, instanceId: instanceId, box: box)
        let cross = ChartGeometry.crosshair(in: computed.frame, px: x, py: y)
        return await createInstantPriceAlert(symbol: sym, atRawPrice: cross.price)
    }

    /// Builds and optionally presents the Trade chart right-click context menu (`Buy`, `Sell`, `Alert at <0.05-snapped>`, `Add Alert…`, `Show Option Chain`, `Zoom In/Out`, `Extended Hours`, `Unpin Bar`; `chart.js` `chartMenu`).
    public func tradeChartContextMenu(
        atX x: Double,
        y: Double,
        in box: ChartBox = ChartBox(x: 0.0, y: 0.0, width: 860.0, height: 420.0),
        symbol explicitSymbol: String? = nil,
        instanceId: String = ChartInstanceState.mainInstanceId,
        present: Bool = true
    ) -> [ContextMenuItemSpec] {
        let sym = resolveTradeChartSymbol(explicitSymbol)
        let isIndex = chartContract(forSymbol: sym)?.kind == .index
        let gate = currentTradeGate(forSymbol: sym)
        let computed = computeChartBarsAndFrame(symbol: sym, instanceId: instanceId, box: box)
        let cross = ChartGeometry.crosshair(in: computed.frame, px: x, py: y)
        let snappedAlertPx = ChartGeometry.snap(cross.price, to: instantAlertStep(forSymbol: sym, at: cross.price))
        let dp = chartPriceDecimals(forSymbol: sym)
        let chartInst = tradeChartState.instance(for: instanceId)

        var items: [ContextMenuItemSpec] = []
        if !isIndex {
            items.append(
                ContextMenuItemSpec(
                    id: "buy:\(sym)",
                    title: localizer.format("trade.buySymbolEllipsis", sym),
                    commandId: .buy,
                    isEnabled: gate.isAllowed,
                    disabledReason: gate.isAllowed ? nil : gate.reason
                )
            )
            items.append(
                ContextMenuItemSpec(
                    id: "sell:\(sym)",
                    title: localizer.format("trade.sellSymbolEllipsis", sym),
                    commandId: .sell,
                    isEnabled: gate.isAllowed,
                    disabledReason: gate.isAllowed ? nil : gate.reason
                )
            )
            if snappedAlertPx > 0.0 {
                let formattedPx = KeelFormat.price(snappedAlertPx, upTo: dp)
                items.append(
                    ContextMenuItemSpec(
                        id: "alertAt:\(formattedPx)",
                        title: localizer.format("trade.alertAtPrice", formattedPx),
                        isEnabled: true
                    )
                )
            }
        }
        let canCarryAlert = !isIndex || settings.alertConfiguration.allowIndexAlerts
        items.append(
            ContextMenuItemSpec(
                id: "addAlert",
                title: localizer.string("portfolio.menu.addAlert"),
                commandId: .alert,
                isEnabled: canCarryAlert,
                disabledReason: canCarryAlert ? nil : localizer.string("trade.indexNoAlerts")
            )
        )
        items.append(
            ContextMenuItemSpec(
                id: "optionChain",
                title: localizer.string("trade.showOptionChain"),
                commandId: .chain,
                isEnabled: !isIndex,
                disabledReason: isIndex ? localizer.string("trade.indexNoOptions") : nil
            )
        )
        items.append(ContextMenuItemSpec(id: "zoomIn", title: localizer.string("trade.zoomIn"), isEnabled: canZoomTradeChart(by: 1)))
        items.append(ContextMenuItemSpec(id: "zoomOut", title: localizer.string("trade.zoomOut"), isEnabled: canZoomTradeChart(by: -1)))
        items.append(
            ContextMenuItemSpec(
                id: "extendedHours",
                title: localizer.string("trade.extendedHours")
            )
        )
        items.append(
            ContextMenuItemSpec(
                id: "unpinBar",
                title: localizer.string("trade.unpinBar"),
                isEnabled: chartInst.pinnedBar != nil
            )
        )
        if present {
            presentContextMenu(ContextMenuOverlay(x: x, y: y, items: items))
        }
        return items
    }

    // MARK: - Measure & Pattern Tool Selection, Dragging, & `Escape` Handling

    /// Toggles or selects a `Measure` (`Ruler`, `Price Range`, `Time Range`) or `Patterns` (`Triangle`..`Double Bottom`) tool (`chart.js` `barVals`).
    public func setTradeChartTool(
        _ tool: ActiveChartTool?,
        instanceId: String = ChartInstanceState.mainInstanceId
    ) {
        let act = LoggedAct(log, "set-trade-chart-tool",
            ["tool": tool.map { String(describing: $0) }, "instanceId": instanceId]
        ); defer { act.end() }
        var inst = tradeChartState.instance(for: instanceId)
        if inst.activeTool == tool {
            inst.activeTool = nil
            inst.toolDrawing = nil
        } else {
            inst.activeTool = tool
            inst.toolDrawing = nil
        }
        tradeChartState.instancesById[instanceId] = inst
        updateChartTransientToolMarker()
        notifyT16StateChanged()
    }

    @discardableResult
    public func beginTradeChartToolDrag(
        startX: Double,
        startY: Double,
        in box: ChartBox = ChartBox(x: 0.0, y: 0.0, width: 860.0, height: 420.0),
        symbol explicitSymbol: String? = nil,
        instanceId: String = ChartInstanceState.mainInstanceId
    ) -> Bool {
        var inst = tradeChartState.instance(for: instanceId)
        guard let tool = inst.activeTool else { return false }
        let sym = resolveTradeChartSymbol(explicitSymbol)
        let computed = computeChartBarsAndFrame(symbol: sym, instanceId: instanceId, box: box)
        guard !computed.bars.isEmpty else { return false }
        let cross = ChartGeometry.crosshair(in: computed.frame, px: startX, py: startY)
        guard cross.barIndex >= 0 else { return false }
        guard let start = chartToolAnchor(atBar: cross.barIndex, price: cross.price, of: computed.bars, symbol: sym) else { return false }
        inst.toolDrawing = ChartToolDragState(
            symbol: sym,
            tool: tool,
            start: start,
            end: nil,
            isActivelyDragging: true
        )
        tradeChartState.instancesById[instanceId] = inst
        updateChartTransientToolMarker()
        notifyT16StateChanged()
        return true
    }

    public func updateTradeChartToolDrag(
        currentX: Double,
        currentY: Double,
        in box: ChartBox = ChartBox(x: 0.0, y: 0.0, width: 860.0, height: 420.0),
        symbol explicitSymbol: String? = nil,
        instanceId: String = ChartInstanceState.mainInstanceId
    ) {
        var inst = tradeChartState.instance(for: instanceId)
        guard var drawing = inst.toolDrawing else { return }
        let sym = resolveTradeChartSymbol(explicitSymbol)
        let computed = computeChartBarsAndFrame(symbol: sym, instanceId: instanceId, box: box)
        let cross = ChartGeometry.crosshair(in: computed.frame, px: currentX, py: currentY)
        guard let end = chartToolAnchor(atBar: cross.barIndex, price: cross.price, of: computed.bars, symbol: sym) else { return }
        drawing.end = end
        inst.toolDrawing = drawing
        tradeChartState.instancesById[instanceId] = inst
        notifyT16StateChanged()
    }

    public func endTradeChartToolDrag(
        cancelled: Bool = false,
        instanceId: String = ChartInstanceState.mainInstanceId
    ) {
        let act = LoggedAct(log, "end-trade-chart-tool-drag", ["cancelled": cancelled, "instanceId": instanceId]); defer { act.end() }
        var inst = tradeChartState.instance(for: instanceId)
        guard var drawing = inst.toolDrawing else { act.no("var drawing = inst.toolDrawing"); return }
        if cancelled || drawing.end == nil {
            inst.toolDrawing = nil
        } else {
            drawing.isActivelyDragging = false
            inst.toolDrawing = drawing
        }
        tradeChartState.instancesById[instanceId] = inst
        updateChartTransientToolMarker()
        notifyT16StateChanged()
    }

    public func clearTradeChartToolDrawing(
        leaveTool: Bool = false,
        instanceId: String = ChartInstanceState.mainInstanceId
    ) {
        let act = LoggedAct(log, "clear-trade-chart-tool-drawing", ["leaveTool": leaveTool, "instanceId": instanceId]); defer { act.end() }
        var inst = tradeChartState.instance(for: instanceId)
        inst.toolDrawing = nil
        if leaveTool {
            inst.activeTool = nil
        }
        tradeChartState.instancesById[instanceId] = inst
        updateChartTransientToolMarker()
        notifyT16StateChanged()
    }

    /// Evaluates the Trade chart's innermost-first `Escape` ladder (`tagDrag -> activeTool/toolDrawing -> pinnedBar`; `chart.js` `esc`).
    @discardableResult
    public func handleTradeChartEscape() -> Bool {
        if tradeChartState.tagDrag != nil {
            tradeChartState.tagDrag = nil
            updateChartTransientToolMarker()
            notifyT16StateChanged()
            return true
        }
        let sortedIds = tradeChartState.instancesById.keys.sorted()
        if let toolId = sortedIds.first(where: {
            let inst = tradeChartState.instancesById[$0]
            return inst?.activeTool != nil || inst?.toolDrawing != nil
        }) {
            var inst = tradeChartState.instance(for: toolId)
            inst.activeTool = nil
            inst.toolDrawing = nil
            tradeChartState.instancesById[toolId] = inst
            updateChartTransientToolMarker()
            notifyT16StateChanged()
            return true
        }
        if let pinnedId = sortedIds.first(where: { tradeChartState.instancesById[$0]?.pinnedBar != nil }) {
            var inst = tradeChartState.instance(for: pinnedId)
            inst.pinnedBar = nil
            tradeChartState.instancesById[pinnedId] = inst
            updateChartTransientToolMarker()
            notifyT16StateChanged()
            return true
        }
        return false
    }

    // MARK: - Trade Gallery Actions (`⌥⌘2`, Arrow Walk, `Return` Opens Chart)

    /// Walks selection across `Trade` Gallery tiles in Finder reading order (`Q-Peek.src.html` `PK.walk`).
    @discardableResult
    public func walkTradeGallery(direction: GridNavigationDirection, columnsCount: Int = 4) async -> Bool {
        let act = LoggedAct(log, "walk-trade-gallery", ["columnsCount": columnsCount]); defer { act.end() }
        let vm = await tradeChartViewModel()
        let tiles = vm.gallery.tiles
        guard !tiles.isEmpty else { return act.no("!tiles.isEmpty") }
        let cols = max(1, columnsCount)
        let n = tiles.count
        let currentIndex = tiles.firstIndex(where: \.isSelected)

        let nextIndex: Int
        if let idx = currentIndex {
            switch direction {
            case .right:
                nextIndex = min(n - 1, idx + 1)
            case .left:
                nextIndex = max(0, idx - 1)
            case .down:
                if idx + cols < n {
                    nextIndex = idx + cols
                } else if (idx / cols) < ((n - 1) / cols) {
                    nextIndex = n - 1
                } else {
                    nextIndex = idx
                }
            case .up:
                nextIndex = (idx - cols >= 0) ? (idx - cols) : idx
            }
        } else {
            nextIndex = 0
        }
        let targetTile = tiles[nextIndex]
        setSelection(targetTile.isReadOnlyIndex ? .index(targetTile.symbol) : .symbol(targetTile.symbol))
        return true
    }

    /// Activates the currently selected `Trade` Gallery tile (`Return` or double-click), switching `Trade` back to `.list` chart view on that symbol.
    @discardableResult
    public func activateSelectedTradeGalleryTile() async -> Bool {
        let act = LoggedAct(log, "activate-selected-trade-gallery-tile"); defer { act.end() }
        let vm = await tradeChartViewModel()
        guard let selected = vm.gallery.tiles.first(where: \.isSelected) else {
            return act.no("let selected = vm.gallery.tiles.first(where: .isSelected)")
        }
        setDisplayMode(.list, for: .trade)
        await selectSymbol(selected.symbol, page: .trade, tradeSubView: .chart)
        return true
    }

    // MARK: - Internal Trade Chart Construction Helpers

    private struct ComputedBarsAndFrame {
        let spec: ChartIntervalSpec
        let schedule: SessionSchedule
        let series: ChartSeries
        var bars: [Bar] { series.bars }
        let frame: ChartFrame
        /// Where somebody has moved the chart to; `nil` shows the newest candles.
        let part: ChartPart?
        let plotWidth: Double
        let plotHeight: Double
        let frameHeight: Double
        let enabledMAs: [Int]
        let scalePrices: [Double]
    }

    private func resolveTradeChartSymbol(_ explicitSymbol: String?) -> String {
        if let explicitSymbol,
           let norm = try? Contract.normalizeUSSymbol(explicitSymbol) {
            return norm
        }
        return navigation.activeSymbol
    }

    private func computeChartBarsAndFrame(
        symbol: String,
        instanceId: String,
        box: ChartBox,
        includePrices: [Double] = [],
        pricesIfNear: [Double] = []
    ) -> ComputedBarsAndFrame {
        let inst = tradeChartState.instance(for: instanceId)
        let spec = ChartIntervalCatalog.spec(for: inst.intervalId)
        let dp = chartPriceDecimals(forSymbol: symbol)
        let schedule = chartSchedule(forSymbol: symbol)
        let quote = chartQuote(forSymbol: symbol)

        let totalW = max(200.0, floor(box.width))
        let totalH = max(120.0, floor(box.height))
        let plotH = max(
            40.0,
            totalH - TradeChartViewModel.toolbarHeightPoints - TradeChartViewModel.readoutHeightPoints
        )
        let fw = max(80.0, totalW - TradeChartViewModel.axisWidthPoints)
        let fh = max(40.0, plotH - TradeChartViewModel.timeAxisHeightPoints)

        let viewedPart = viewedPart(of: inst, symbol: symbol)
        let wantCount = Self.fittingBarCount(plotWidth: fw, interval: spec.barInterval, zoomLevel: inst.zoomLevel)
        let series = tradeChartRequest(symbol: symbol, instance: inst, visibleCount: wantCount)
            .map { chartSeries($0, quote: quote) } ?? .waiting
        let bars = series.bars

        let mas: [Int] = settings.showMovingAverages ? tradeChartState.enabledMovingAverages : []
        let pinnedIdx = resolvePinnedBarIndex(anchor: inst.pinnedBar, in: bars, schedule: schedule) ?? -1
        let fromIndex: Int
        let toIndex: Int?
        let activeRange = inst.rangeId.map(ChartRangeCatalog.spec(for:))
        let part = viewedPart?.part(in: bars)
        if let part {
            fromIndex = min(max(0, Int(floor(part.left + 1e-6))), bars.count - 1)
            toIndex = min(max(fromIndex, Int(ceil(part.right - 1e-6)) - 1), bars.count - 1)
        } else if let activeRange {
            fromIndex = activeRange.firstBarIndex(in: bars, schedule: schedule)
            toIndex = nil
        } else if pinnedIdx >= 0 && pinnedIdx < bars.count - wantCount {
            let shifted = max(0, pinnedIdx - Int((Double(wantCount) * 0.6).rounded()))
            fromIndex = shifted
            toIndex = min(bars.count - 1, shifted + wantCount - 1)
        } else {
            fromIndex = max(0, bars.count - wantCount)
            toIndex = nil
        }

        let visible = bars.isEmpty ? [] : bars[fromIndex...(toIndex ?? bars.count - 1)]
        let scalePrices = includePrices + Self.pricesInReach(pricesIfNear, of: visible)
        var options = ChartFrameOptions(
            showVolume: showsChartVolume(forSymbol: symbol),
            movingAverages: mas,
            includePrices: scalePrices,
            fromIndex: fromIndex,
            toIndex: toIndex,
            gapRight: 3.0,
            decimals: dp,
            mode: tradeChartState.chartMode,
            previousClose: quote?.previousClose,
            targetYTicks: max(3, Int((fh / 60.0).rounded())),
            interval: spec.barInterval,
            dayLabelStyle: .shortDate,
            schedule: schedule
        )
        options.writesPaths = false
        options.extendedHours = effectiveChartExtendedHours(forSymbol: symbol)
        options.part = part
        options.namesTimesToCome = true
        options.today = chartToday(schedule)
        options.clock = localizer.clock
        let frame = ChartGeometry.frame(
            bars: bars,
            box: ChartBox(x: 0.0, y: 0.0, width: fw, height: fh),
            options: options
        )
        return ComputedBarsAndFrame(
            spec: spec,
            schedule: schedule,
            series: series,
            frame: frame,
            part: part,
            plotWidth: fw,
            plotHeight: plotH,
            frameHeight: fh,
            enabledMAs: mas,
            scalePrices: scalePrices
        )
    }

    /// The prices the scale can take in without pressing the candles flat: they keep a quarter of its height.
    private static func pricesInReach(_ prices: [Double], of bars: ArraySlice<Bar>) -> [Double] {
        guard let first = bars.first else { return prices }
        var low = bars.reduce(first.low) { min($0, $1.low) }
        var high = bars.reduce(first.high) { max($0, $1.high) }
        let room = (high - low) * 4.0
        guard room > 0.0 else { return [] }
        var taken: [Double] = []
        for price in prices.sorted(by: { max(low - $0, $0 - high) < max(low - $1, $1 - high) }) {
            guard max(high, price) - min(low, price) <= room else { continue }
            low = min(low, price)
            high = max(high, price)
            taken.append(price)
        }
        return taken
    }

    /// How many candles fit into `plotWidth`; `zoomLevel` 0 is the usual width of a candle.
    static func fittingBarCount(plotWidth: Double, interval: BarInterval, zoomLevel: Int) -> Int {
        let step = interval.isIntraday ? (interval == .minute1 ? 3.5 : 4.2) : 5.5
        return max(12, Int(((plotWidth / step) * pow(1.5, -Double(zoomLevel))).rounded()))
    }

    private func tradeChartRequest(symbol: String, instance: ChartInstanceState, visibleCount: Int) -> ChartSeriesRequest? {
        guard let contract = chartContract(forSymbol: symbol) else { return nil }
        var request = ChartSeriesRequest(
            contract: contract,
            spec: ChartIntervalCatalog.spec(for: instance.intervalId),
            range: instance.rangeId.map(ChartRangeCatalog.spec(for:)),
            extendedHours: tradeChartState.showExtendedHours,
            visibleCount: visibleCount,
            schedule: chartSchedule(for: contract)
        )
        request.isZoomedOut = instance.zoomLevel < 0
        if let part = viewedPart(of: instance, symbol: symbol) {
            request.visibleCount = max(visibleCount, part.barCount)
            request.isZoomedOut = true
            request.firstBar = part.followsNewest ? nil : part.firstBar
        }
        request.olderCount = instance.olderBarCount
        request.warmUpCount = settings.showMovingAverages ? (tradeChartState.enabledMovingAverages.max() ?? 0) : 0
        request.needsWholeDay = instance.pinnedBar != nil
        return request
    }

    // MARK: - What the Visible Charts Need (`PLAN.md` A17)

    /// Says that the chart `instanceId` can be seen at the size `box`, or (`nil`) that it cannot. Only a chart on screen holds subscriptions.
    public func setTradeChartVisible(_ box: ChartBox?, instanceId: String = ChartInstanceState.mainInstanceId) {
        tradeChartState.visibleBoxesByInstanceId[instanceId] = box
        refreshTradeChartNeeds()
    }

    /// Asks for what the visible charts show now; called after every change of symbol, interval, hours, zoom or replayed day.
    func refreshTradeChartNeeds() {
        guard !tradeChartState.visibleBoxesByInstanceId.isEmpty else {
            market.release(.tradeChart)
            return
        }
        refreshReplayNeeds()
        let symbol = navigation.activeSymbol
        for (instanceId, instance) in tradeChartState.instancesById
        where instance.viewedPart != nil && viewedPart(of: instance, symbol: symbol) == nil {
            tradeChartState.instancesById[instanceId]?.viewedPart = nil
            tradeChartState.instancesById[instanceId]?.olderBarCount = 0
        }
        guard let contract = chartContract(forSymbol: symbol) else { return }
        var needs: Set<MarketNeed> = [.facts(symbol), .quote(contract), .pastSessions(contract)]
        if settings.showVolumeProfile { needs.insert(chartVolumeByPriceNeed(for: contract)) }
        if chartNeedsRegularClose(chartSchedule(for: contract), at: clock.now) {
            needs.insert(.bars(regularCloseKey(contract), count: 1))
        }
        for (instanceId, box) in tradeChartState.visibleBoxesByInstanceId {
            let instance = tradeChartState.instance(for: instanceId)
            let spec = ChartIntervalCatalog.spec(for: instance.intervalId)
            let width = max(80.0, max(200.0, floor(box.width)) - TradeChartViewModel.axisWidthPoints)
            let count = Self.fittingBarCount(plotWidth: width, interval: spec.barInterval, zoomLevel: instance.zoomLevel)
            guard let request = tradeChartRequest(symbol: symbol, instance: instance, visibleCount: count) else { continue }
            needs.formUnion(chartSeriesNeeds(request))
        }
        market.setNeeds(needs, for: .tradeChart)
    }

    /// The user reached the left edge of the chart: older candles join there.
    public func showOlderTradeChartBars(
        instanceId: String = ChartInstanceState.mainInstanceId,
        in box: ChartBox = ChartBox(x: 0.0, y: 0.0, width: 860.0, height: 420.0)
    ) {
        var instance = tradeChartState.instance(for: instanceId)
        let spec = ChartIntervalCatalog.spec(for: instance.intervalId)
        // A range ends once the user moves past it; older bars load freely from then on (`A157`).
        guard instance.rangeId == nil else { return }
        let width = max(80.0, max(200.0, floor(box.width)) - TradeChartViewModel.axisWidthPoints)
        let count = Self.fittingBarCount(plotWidth: width, interval: spec.barInterval, zoomLevel: instance.zoomLevel)
        guard let request = tradeChartRequest(symbol: navigation.activeSymbol, instance: instance, visibleCount: count) else { return }
        // Those asked for last time are on their way, or there are no older ones. Fewer than asked for may have come: a half day.
        let key = chartSeriesKey(request)
        let shown = chartSeries(request, quote: nil).bars.count
        let available = market.bars(key).value?.count ?? 0
        guard shown > 0, (shown >= instance.shownBarCountBeforeOlder + instance.olderBarCount && available > shown)
            || market.mayHaveOlderBars(key) else { return }
        if instance.olderBarCount == 0 { instance.shownBarCountBeforeOlder = shown }
        // One screen of them, however many a screen has now.
        instance.olderBarCount += max(count, viewedPart(of: instance, symbol: navigation.activeSymbol)?.barCount ?? 0)
        tradeChartState.instancesById[instanceId] = instance
        var older = request
        older.olderCount = instance.olderBarCount
        loadOlderBars(for: older)
        notifyT16StateChanged()
    }

    /// After hours, and until midnight of the trade date that begins in the evening or with a weekend, the close of a quote is
    /// still that of the day before: the last regular close comes from the bars.
    private func chartNeedsRegularClose(_ schedule: SessionSchedule, at moment: Date) -> Bool {
        let session = schedule.session(at: moment)
        return Self.isAfterTheClose(schedule, at: moment)
            || (session != .regular && EasternWallTime(date: moment).calendarDate != schedule.tradeDate(at: moment))
    }

    /// Whether the regular session of the trade date is over: after hours, and when nothing trades after the evening of a half day.
    private static func isAfterTheClose(_ schedule: SessionSchedule, at moment: Date) -> Bool {
        let day = schedule.tradeDate(at: moment)
        return schedule.regularCloseMinute(on: day).map { day.easternDate(minuteOfDay: $0) <= moment } == true
    }

    /// The regular bars of today, the last of which has the day's close.
    private func regularCloseKey(_ contract: Contract) -> MarketBarSeriesKey {
        MarketBarSeriesKey(contract: contract, interval: .minute5, extendedHours: false, isLive: true)
    }

    /// The regular close of `day` for the line that compares it with the price after hours.
    private func regularClose(of contract: Contract, on day: TradeDate) -> Double? {
        let key = replayEngine.isReplaying ? replayMinutesKey(contract) : regularCloseKey(contract)
        let schedule = chartSchedule(for: contract)
        return market.bars(key).value?.last {
            schedule.session(at: $0.timestamp) == .regular && schedule.tradeDate(at: $0.timestamp) == day
        }?.close
    }

    private func resolvePinnedBarIndex(
        anchor: PinnedBarAnchor?,
        in bars: [Bar],
        schedule: SessionSchedule
    ) -> Int? {
        guard let anchor, !bars.isEmpty else { return nil }
        return ChartGeometry.indexAtTime(
            bars: bars,
            wallTime: EasternWallTime(calendarDate: anchor.date, minuteOfDay: anchor.minuteOfDayET, second: anchor.secondET),
            extendedHours: tradeChartState.showExtendedHours,
            schedule: schedule
        )
    }

    private func buildTradeChartViewModel(
        symbol: String,
        instanceId: String,
        box: ChartBox,
        watchlistSnapshot: WatchlistWorkspaceSnapshot
    ) -> TradeChartViewModel {
        viewModelBuildCount &+= 1
        let inst = tradeChartState.instance(for: instanceId)
        let contract = chartContract(forSymbol: symbol)
        let dp = chartPriceDecimals(forSymbol: symbol)
        let quote = chartQuote(forSymbol: symbol)
        let lastPrice = quote?.last ?? 0.0
        let levelWithoutQuote = quote?.last == nil ? priceLevelWithoutQuote(of: contract) : nil
        let nearPrice = quote?.last ?? levelWithoutQuote ?? 0.0

        let rawLineDescriptors = buildRawLineDescriptors(symbol: symbol, quote: quote, decimals: dp)
        // Prices the user is working on are always on the scale; the others when they are near enough.
        var workedOnPrices: [Double] = []
        var otherPrices: [Double] = []
        for item in rawLineDescriptors {
            // The scale stands still under a line that is being dragged: it counts where the drag began.
            let drag = tradeChartState.tagDrag.flatMap { $0.target.tagId == item.id ? $0 : nil }
            let price = drag?.initialPrice ?? item.price
            if item.kind == .draft || (item.kind == .order && abs(price - item.basePrice) > 1e-6) {
                workedOnPrices.append(price)
            } else if item.isFixedQuoteMark || (nearPrice > 0.0 && abs(price - nearPrice) / nearPrice < 0.035) {
                otherPrices.append(price)
            }
        }

        let computed = computeChartBarsAndFrame(
            symbol: symbol,
            instanceId: instanceId,
            box: box,
            includePrices: workedOnPrices,
            pricesIfNear: otherPrices
        )

        let priceNow = priceOfNow(of: contract, quote: quote, key: computed.series.key)
        let quoteHeader = buildQuoteHeader(symbol: symbol, quote: quote, contract: contract, decimals: dp, boxWidth: box.width)
        let toolbar = buildToolbar(instanceId: instanceId, instance: inst, spec: computed.spec, contract: contract)

        // Crosshair & active readout index (`hover` -> `pinned` -> `latest`)
        var crosshairVM: TradeChartCrosshairViewModel?
        var hoveredIndex: Int?
        if let hov = tradeChartState.hover, hov.instanceId == instanceId, !computed.bars.isEmpty {
            let keyboardClamp = hov.isKeyboardDriven ? (computed.frame.fromIndex...computed.frame.toIndex) : nil
            if let index = hoveredBarIndex(hov, in: computed, visibleRange: keyboardClamp) {
                let price = hov.isKeyboardDriven ? computed.bars[index].close : hov.price
                let px = computed.frame.x(forBarAt: index)
                let py = price.map { computed.frame.y(forPrice: $0) } ?? hov.y
                crosshairVM = chartCrosshair(
                    x: px,
                    y: py,
                    barIndex: index,
                    price: price,
                    isInsidePlot: hov.isKeyboardDriven ? true : hov.isInsidePlot,
                    isInsideVolume: hov.isKeyboardDriven ? false : hov.isInsideVolume,
                    bars: computed.bars,
                    frame: computed.frame,
                    plotWidth: computed.plotWidth
                )
                hoveredIndex = crosshairVM?.barIndex
            } else if hov.barTimestamp == nil, hov.date == nil {
                crosshairVM = chartCrosshair(x: hov.x, y: hov.y, bars: computed.bars, frame: computed.frame, plotWidth: computed.plotWidth)
                hoveredIndex = crosshairVM?.barIndex
            }
        }

        let pinnedIndex = resolvePinnedBarIndex(anchor: inst.pinnedBar, in: computed.bars, schedule: computed.schedule)
        let readoutIndex: Int
        let readoutSource: TradeChartReadoutViewModel.SourceKind
        let readoutTag: String?
        if let hoveredIndex {
            readoutIndex = hoveredIndex
            readoutSource = .hovered
            readoutTag = nil
        } else if let pinnedIndex {
            readoutIndex = pinnedIndex
            readoutSource = .pinned
            readoutTag = localizer.string("trade.pinned")
        } else {
            readoutIndex = max(0, computed.bars.count - 1)
            readoutSource = .latest
            // While the newest candles are missing, the last one there is not the latest (`A82`).
            // Beside a price that stands still it is not said either (A117).
            // Without a price of now it is not either, and an old price says of when it is where nothing else does (`A211`).
            readoutTag = !computed.series.endsNow || priceNow.isMissing ? nil
                : quoteHeader.namesTimeOfPrice ? (shownPriceStanding != nil ? nil : localizer.string("trade.latest"))
                : asOfOldPrice(quote) ?? (shownPriceStanding != nil ? nil : localizer.string("trade.latest"))
        }

        let readoutVM = chartReadout(
            symbol: symbol, bars: computed.bars, at: readoutIndex, closeBefore: computed.series.closeBefore,
            averages: computed.enabledMAs, before: computed.series.barsBefore, decimals: dp, source: readoutSource, tag: readoutTag
        )

        let pinnedVolumeVM: PinnedVolumeColumnViewModel?
        if let pinnedIndex,
           pinnedIndex >= computed.frame.fromIndex,
           pinnedIndex <= computed.frame.toIndex,
           let volBox = computed.frame.volumeBox {
            let xCenter = computed.frame.x(forBarAt: pinnedIndex)
            let colW = max(4.0, computed.frame.step)
            let pinnedBarReadout = ChartGeometry.readout(
                bars: computed.bars,
                at: pinnedIndex,
                closeBefore: computed.series.closeBefore,
                decimals: dp
            )
            pinnedVolumeVM = PinnedVolumeColumnViewModel(
                barIndex: pinnedIndex,
                x: xCenter - max(2.0, computed.frame.step / 2.0),
                y: volBox.y,
                width: colW,
                height: volBox.height,
                calloutLabel: localizer.format("trade.pinnedVolBadge", pinnedBarReadout.volume)
            )
        } else {
            pinnedVolumeVM = nil
        }

        // Last price axis tag + countdown / Frozen
        let isFrozen = (quote?.feedKind.isFrozen == true) || (!connectionState.isConnected && !replayEngine.isReplaying)
        func statusText() -> String? {
            if replayEngine.isReplaying { return nil }
            if isFrozen { return localizer.string("common.frozen") }
            if let halted = quoteHeader.haltedText { return halted }
            let left = ChartGeometry.countdown(
                of: computed.bars, interval: computed.spec.barInterval, extendedHours: effectiveChartExtendedHours(for: contract),
                at: clock.now, schedule: computed.schedule
            )
            return left.isEmpty ? nil : left
        }
        let lastPriceTagVM: TradeChartLastPriceTagViewModel?
        if lastPrice > 0.0, !computed.bars.isEmpty {
            let ly = computed.frame.y(forPrice: lastPrice)
            if ly >= 0.0 && ly <= computed.frame.plot.height {
                let countdownText = statusText()
                let changeVal = quote?.change ?? 0.0
                let lTone: SemanticValueTone = isFrozen ? .neutral : .forChange(changeVal, ofSymbol: symbol)
                let tip: String
                if isFrozen {
                    let lost = connectionState.isConnected ? nil : currentLostConnectionTimeText()
                    tip = lost.map { localizer.format("trade.tag.frozenSince", $0) }
                        ?? standingHelp(quote) ?? localizer.string("common.frozenHelp")
                } else if let halted = quoteHeader.haltedTooltip {
                    tip = halted
                } else if countdownText == nil {
                    tip = quoteHeader.lastTradeTooltip
                } else if computed.spec.barInterval.isIntraday {
                    tip = localizer.string("trade.tag.timeLeftBar")
                } else {
                    tip = localizer.string("trade.tag.timeLeftSession")
                }
                lastPriceTagVM = TradeChartLastPriceTagViewModel(
                    price: lastPrice,
                    y: ChartGeometry.snap(ly),
                    priceLabel: KeelFormat.price(lastPrice),
                    countdownOrStatusText: countdownText,
                    isFrozen: isFrozen,
                    tone: lTone,
                    colorRole: lTone.colorRole(riseAndFall: settings.riseAndFall),
                    tooltip: tip,
                    dottedLinePath: "M0 \(ChartGeometry.snap(ly))H\(ChartGeometry.snap(computed.plotWidth))"
                )
            } else {
                lastPriceTagVM = nil
            }
        } else {
            lastPriceTagVM = nil
        }

        // Volume profile
        let volumeProfileVM: TradeChartVolumeProfileViewModel?
        let volumeByPrice = settings.showVolumeProfile && !computed.bars.isEmpty
            ? (contract.map(chartVolumeByPrice(for:)) ?? [])
            : []
        if !volumeByPrice.isEmpty {
            let bins = volumeByPrice.map { VolumeProfileBin(price: $0.price, size: $0.size) }
            let vpGeom = ChartGeometry.volumeProfile(
                bins: bins,
                in: computed.frame,
                maxWidth: (computed.plotWidth * 0.18).rounded()
            )
            let caption = isChartVolumeByPriceComputed
                ? localizer.string("trade.vapComputedByKeel")
                : localizer.string("trade.vapLastFiveDaysIB")
            volumeProfileVM = TradeChartVolumeProfileViewModel(
                bins: bins,
                geometry: vpGeom,
                pointOfControl: vpGeom.pointOfControl,
                caption: caption
            )
        } else {
            volumeProfileVM = nil
        }

        // De-collided horizontal price lines & tags
        let levelInputs = rawLineDescriptors.map { item in
            ChartPriceLevel(
                id: item.id,
                price: item.price,
                label: item.label,
                kind: item.kind,
                isDraggable: item.isDraggable
            )
        }
        let placedLevels = ChartGeometry.levels(in: computed.frame, items: levelInputs, minGap: 20.0)
        let horizontalLines: [TradeChartHorizontalLineViewModel] = zip(rawLineDescriptors, placedLevels).map { raw, placed in
            let prefix: String
            switch placed.offRange {
            case .above: prefix = "\u{2191} "
            case .below: prefix = "\u{2193} "
            case .none: prefix = ""
            }
            let bodyText = raw.pendingChipText ?? raw.label
            let isSelectedOrd: Bool
            if let oid = raw.orderId, case .order(let selId) = selection, selId == oid {
                isSelectedOrd = true
            } else {
                isSelectedOrd = false
            }
            return TradeChartHorizontalLineViewModel(
                id: raw.id,
                kind: raw.kind,
                price: raw.price,
                basePrice: raw.basePrice,
                lineY: placed.y,
                labelY: placed.labelY,
                offRange: placed.offRange,
                displayText: prefix + bodyText,
                pendingChipText: raw.pendingChipText,
                isPendingModification: raw.pendingChipText != nil,
                isDraggable: raw.isDraggable,
                isDragging: tradeChartState.tagDrag?.target.tagId == raw.id,
                isFixedQuoteMark: raw.isFixedQuoteMark,
                hasBellIcon: raw.hasBellIcon,
                isSelectedOrder: isSelectedOrd,
                dragTarget: raw.dragTarget,
                orderId: raw.orderId,
                alertId: raw.alertId,
                side: raw.side,
                tooltip: raw.tooltip
            )
        }

        // Draft risk/reward/trailing zones & corner notes
        let zones = buildZones(
            symbol: symbol,
            quote: quote,
            frame: computed.frame,
            plotWidth: computed.plotWidth,
            rawLines: rawLineDescriptors
        )

        // Active tool drawing overlay
        let toolOverlay = buildToolOverlay(
            tool: inst.toolDrawing?.tool,
            place: chartToolPlace(of: inst.toolDrawing, in: computed.bars, symbol: symbol),
            bars: computed.bars,
            frame: computed.frame,
            interval: computed.spec.barInterval,
            decimals: dp
        )

        // Empty-bars state
        let emptyState: TradeChartEmptyStateViewModel?
        let seriesMessage = chartSeriesMessage(computed.series)
        if computed.bars.isEmpty, let message = seriesMessage {
            if case .unavailable = computed.series.status {
                emptyState = TradeChartEmptyStateViewModel(message: message, actionTitle: localizer.string("trade.empty.showHours"), action: .showHourBars)
            } else {
                emptyState = TradeChartEmptyStateViewModel(message: message, actionTitle: nil, action: .none)
            }
        } else if computed.bars.isEmpty {
            if !effectiveChartExtendedHours(for: contract) && isChartExtendedHoursAvailable(for: contract) && computed.spec.barInterval.isIntraday {
                let rpClause: String
                if replayEngine.isReplaying {
                    if localizer.clock.isDefault {
                        rpClause = localizer.format("trade.empty.atTime", KeelFormat.timeOfDay(minute: replayEngine.moment.calendarMinuteET))
                    } else {
                        rpClause = localizer.format("time.trade.empty.atTime", localizer.formattedTimeWithZone(of: replayEngine.moment.timestamp))
                    }
                } else {
                    rpClause = ""
                }
                emptyState = TradeChartEmptyStateViewModel(
                    message: localizer.format("trade.empty.noRegularBars", symbol, rpClause),
                    actionTitle: localizer.string("trade.empty.showExtended"),
                    action: .showExtendedHours
                )
            } else {
                emptyState = TradeChartEmptyStateViewModel(
                    message: localizer.format("trade.empty.noBars", computed.spec.localizedLongLabel(using: localizer).lowercased(), symbol),
                    actionTitle: localizer.string("trade.empty.showDaily"),
                    action: .showDailyBars
                )
            }
        } else {
            emptyState = nil
        }

        // Trade Gallery (selected watchlist symbols as sparkline tiles)
        let gallery = buildTradeGallery(
            watchlistSnapshot: watchlistSnapshot, isFrozen: !connectionState.isConnected && !replayEngine.isReplaying
        )

        var model = TradeChartViewModel(
            instanceId: instanceId,
            symbol: symbol,
            displayMode: navigation.tradeDisplayMode,
            areDetailsVisible: settings.showTradeDetails,
            box: ChartBox(x: box.x, y: box.y, width: max(200.0, floor(box.width)), height: max(120.0, floor(box.height))),
            plotWidth: computed.plotWidth,
            plotHeight: computed.plotHeight,
            quoteHeader: quoteHeader,
            toolbar: toolbar,
            bars: computed.bars,
            frame: computed.frame,
            readout: readoutVM,
            pinnedVolumeHighlight: pinnedVolumeVM,
            crosshair: crosshairVM,
            lastPriceTag: lastPriceTagVM,
            volumeProfile: volumeProfileVM,
            horizontalLevels: horizontalLines,
            zones: zones,
            toolOverlay: toolOverlay,
            emptyState: emptyState,
            gallery: gallery
        )
        if case .running(let price) = priceNow { model.runningPrice = price }
        model.lacksPrice = priceNow.isMissing
        model.countdownRoomText = priceNow.isMissing && !computed.bars.isEmpty ? statusText() : nil
        model.levelWithoutQuote = levelWithoutQuote
        model.scalePrices = computed.scalePrices
        model.part = computed.part
        model.closeBefore = computed.series.closeBefore
        model.barsBefore = computed.series.barsBefore
        model.historyNote = computed.bars.isEmpty ? nil : seriesMessage
        model.volumeProfileNote = computed.bars.isEmpty ? nil : contract.flatMap(missingVolumeByPriceNote(for:))
        return model
    }

    // MARK: - Pointer

    /// The chart with the crosshair at the pointer and the bar there in the readout. No other view is told: nothing else changes.
    /// `barIndex` and `price` are the candle and price the canvas found in its own frame.
    public func pointAtTradeChart(
        x: Double,
        y: Double,
        barIndex: Int? = nil,
        price: Double? = nil,
        isInsidePlot: Bool? = nil,
        isInsideVolume: Bool? = nil,
        in model: TradeChartViewModel
    ) -> TradeChartViewModel {
        guard let cross = chartCrosshair(
            x: x,
            y: y,
            barIndex: barIndex,
            price: price,
            isInsidePlot: isInsidePlot,
            isInsideVolume: isInsideVolume,
            bars: model.bars,
            frame: model.frame,
            plotWidth: model.plotWidth
        ) else { return model }
        let bar = model.bars[cross.barIndex]
        let wall = EasternWallTime(date: bar.timestamp)
        tradeChartState.hover = ChartHoverState(
            instanceId: model.instanceId,
            x: x,
            y: y,
            barIndex: cross.barIndex,
            date: wall.calendarDate,
            minuteOfDayET: Double(wall.minuteOfDay) + Double(wall.second) / 60.0,
            isKeyboardDriven: false,
            barTimestamp: bar.timestamp,
            price: cross.price,
            isInsidePlot: cross.isInsidePlot,
            isInsideVolume: cross.isInsideVolume
        )
        var next = model
        next.crosshair = cross
        if model.readout.source != .hovered || model.readout.barIndex != cross.barIndex {
            next.readout = chartReadout(
                symbol: model.symbol, bars: model.bars, at: cross.barIndex, closeBefore: model.closeBefore,
                averages: model.readout.movingAverages.map(\.period), before: model.barsBefore,
                decimals: chartPriceDecimals(forSymbol: model.symbol),
                source: .hovered, tag: nil
            )
        }
        return next
    }

    private func chartCrosshair(
        x: Double,
        y: Double,
        barIndex: Int? = nil,
        price: Double? = nil,
        isInsidePlot: Bool? = nil,
        isInsideVolume: Bool? = nil,
        bars: [Bar],
        frame: ChartFrame,
        plotWidth: Double
    ) -> TradeChartCrosshairViewModel? {
        if let index = barIndex, let exactPrice = price, exactPrice.isFinite, bars.indices.contains(index) {
            let cx = ChartGeometry.snap(frame.x(forBarAt: index), to: 0.1)
            let clampedY = min(max(frame.y(forPrice: exactPrice), frame.plot.minY), frame.plot.maxY)
            let cy = ChartGeometry.snap(clampedY, to: 0.1)
            let insidePlot = isInsidePlot ?? true
            let insideVolume = isInsideVolume ?? false
            let hSegment = insidePlot ? "M0 \(ChartGeometry.snap(cy))H\(ChartGeometry.snap(plotWidth))" : ""
            return TradeChartCrosshairViewModel(
                barIndex: index,
                x: cx,
                y: cy,
                price: exactPrice,
                priceLabel: KeelFormat.price(exactPrice, upTo: frame.decimals),
                timeLabel: formatChartBarTimestamp(of: bars, at: index),
                isInsidePlot: insidePlot,
                isInsideVolume: insideVolume,
                svgPath: "M\(ChartGeometry.snap(cx)) 0V\(ChartGeometry.snap(frame.box.height))\(hSegment)"
            )
        }
        let cross = ChartGeometry.crosshair(in: frame, px: x, py: y)
        let index = barIndex ?? cross.barIndex
        guard bars.indices.contains(index) else { return nil }
        let insidePlot = isInsidePlot ?? cross.isInsidePlot
        let insideVolume = isInsideVolume ?? cross.isInsideVolume
        let hSegment = insidePlot ? "M0 \(ChartGeometry.snap(cross.y))H\(ChartGeometry.snap(plotWidth))" : ""
        return TradeChartCrosshairViewModel(
            barIndex: index,
            x: cross.x,
            y: cross.y,
            price: cross.price,
            priceLabel: cross.priceLabel,
            timeLabel: formatChartBarTimestamp(of: bars, at: index),
            isInsidePlot: insidePlot,
            isInsideVolume: insideVolume,
            svgPath: "M\(ChartGeometry.snap(cross.x)) 0V\(ChartGeometry.snap(frame.box.height))\(hSegment)"
        )
    }

    private func chartReadout(
        symbol: String, bars: [Bar], at index: Int, closeBefore: Double?, averages: [Int], before: [Bar], decimals: Int,
        source: TradeChartReadoutViewModel.SourceKind, tag: String?
    ) -> TradeChartReadoutViewModel {
        let numbers = ChartGeometry.readout(
            bars: bars, at: index, closeBefore: closeBefore, decimals: decimals,
            extendedHours: effectiveChartExtendedHours(forSymbol: symbol), schedule: chartSchedule(forSymbol: symbol), clock: localizer.clock
        )
        let tone: SemanticValueTone = numbers.direction == 0 ? .neutral : .forChange(Double(numbers.direction), ofSymbol: symbol)
        return TradeChartReadoutViewModel(
            source: source,
            barIndex: index,
            tagText: tag,
            timeLabel: bars.indices.contains(index) ? formatChartBarTimestamp(of: bars, at: index, symbol: symbol) : "",
            openText: numbers.open,
            highText: numbers.high,
            lowText: numbers.low,
            closeText: numbers.close,
            changeSummaryText: numbers.changeSummary,
            volumeText: chartContract(forSymbol: symbol)?.kind == .index ? "" : numbers.volume,
            direction: numbers.direction,
            tone: tone,
            colorRole: tone.colorRole(riseAndFall: settings.riseAndFall),
            movingAverages: averages.map { period in
                ChartReadoutMovingAverageViewModel(
                    period: period,
                    label: "MA \(period)",
                    formattedValue: Self.average(of: bars, before: before, period: period, at: index).map { KeelFormat.price($0, upTo: decimals) } ?? ""
                )
            }
        )
    }

    /// The average at one candle, over the candles before the first shown one too.
    private static func average(of bars: [Bar], before: [Bar], period: Int, at index: Int) -> Double? {
        guard index + 1 < period, bars.indices.contains(index) else { return Indicators.ma(bars, period: period, at: index) }
        let window = before.suffix(period - index - 1) + bars[...index]
        return Indicators.ma(Array(window), period: period, at: window.count - 1)
    }

    // MARK: - Quote Header, Toolbar, Lines, Zones, Tool Overlay, & Gallery Builders

    func chartPriceDecimals(forSymbol symbol: String) -> Int {
        // The price alone decides, not the steps of the contract: from a dollar on two decimals, whatever IBKR sends (the owner,
        // 2026-12-24); below it four, also when IB gives a step of a cent (`TRADE-4`).
        let contract = chartContract(forSymbol: symbol)
        guard contract?.kind != .index else { return 2 }
        // Without a quote the candles say it; without either the steps of the contract say whether there can be parts of a cent.
        guard let price = chartQuote(forSymbol: symbol).flatMap({ $0.last ?? $0.previousClose }) ?? priceLevelWithoutQuote(of: contract) else {
            return contract?.priceDecimals ?? 2
        }
        return KeelFormat.priceDecimals(price)
    }

    /// The step for an alert made with one gesture in the chart: five cents, and the step of the price under a dollar.
    public func instantAlertStep(forSymbol symbol: String, at price: Double) -> Double {
        chartPriceDecimals(forSymbol: symbol) > 2 && abs(price) < 1
            ? chartPriceStep(forSymbol: symbol) : TradeChartViewModel.instantAlertSnapIncrement
    }

    /// The smallest step of the prices as the chart writes them.
    public func chartPriceStep(forSymbol symbol: String) -> Double {
        let step = chartContract(forSymbol: symbol)?.minTick ?? 0.01
        return chartPriceDecimals(forSymbol: symbol) > 2 ? 0.0001 : max(0.01, step)
    }

    /// The quote a chart shows: the store's, or the hub's for a symbol the store does not follow.
    public func chartQuote(forSymbol symbol: String) -> Quote? {
        guard let contract = chartContract(forSymbol: symbol) else { return equityOrIndexQuote(forSymbol: symbol)?.withoutUnusablePrice }
        if let quote = quote(for: contract) { return quote.withoutUnusablePrice }
        return replayEngine.isReplaying ? nil : market.quote(contract).value?.withoutUnusablePrice
    }

    private func buildQuoteHeader(
        symbol: String,
        quote: Quote?,
        contract: Contract?,
        decimals dp: Int,
        boxWidth: Double
    ) -> TradeQuoteHeaderViewModel {
        let isIndex = contract?.kind == .index
        let name = chartName(forSymbol: symbol)
        let lastVal = quote?.last
        let chgVal = quote?.change
        let chgPctVal = quote?.changePercent
        let tone = SemanticValueTone.forChange(chgVal, ofSymbol: symbol)
        let colorRole = tone.colorRole(riseAndFall: settings.riseAndFall)

        let refMoment = replayEngine.moment
        let refTimestamp = refMoment.isLive ? clock.now : refMoment.timestamp
        let schedule = chartSchedule(forSymbol: symbol)
        let activeSession = schedule.session(at: refTimestamp)
        let sessionSummary = phraseBook.toolbarSessionStatus(schedule: schedule, at: refTimestamp)

        var extendedCloseLine: String?
        if activeSession != .regular && !isIndex, let lastPx = lastVal, lastPx > 0.0 {
            // Before the open it is the close of the trading day before; a half day closes at its own time.
            let shownDay = schedule.tradeDate(at: refTimestamp)
            let isAfterTheClose = Self.isAfterTheClose(schedule, at: refTimestamp)
            let closeDay = isAfterTheClose ? shownDay : schedule.previousTradingDay(before: shownDay)
            let isFromBars = isAfterTheClose || (refMoment.isLive && chartNeedsRegularClose(schedule, at: refTimestamp))
            let closePx = isFromBars ? contract.flatMap { regularClose(of: $0, on: closeDay) } : quote?.previousClose
            if let closePx, closePx > 0.0 {
                let extPct = ((lastPx - closePx) / closePx) * 100.0
                let closeMinute = schedule.regularCloseMinute(on: closeDay) ?? schedule.defaultRegularCloseMinute
                let closeTime = localizer.clock.isDefault
                    ? explained(KeelFormat.timeOfDay(minute: closeMinute))
                    : localizer.formattedTime(easternCalendarDate: closeDay, minuteET: closeMinute)
                extendedCloseLine = localizer.format("trade.extendedCloseLine", closeTime, KeelFormat.price(closePx), phraseBook.sessionName(activeSession), KeelFormat.price(lastPx), KeelFormat.percent(extPct, decimals: 2, signed: true))
            }
        }
        // The name of the close stands where the session has its own: the toolbar says the session (`A116`).
        let closeHelp = localizer.closeHelp(quote, symbol: symbol)
        let sessionTag: String? = closeHelp != nil ? localizer.string("quote.close")
            : (activeSession != .regular && extendedCloseLine == nil) ? phraseBook.sessionName(activeSession) : nil

        let lastTradeDate = quote?.lastTradeTimestamp ?? clock.now
        let lastTradeWall = EasternWallTime(date: lastTradeDate)
        let lastTimeText: String
        if !replayEngine.isReplaying && boxWidth >= 1320.0 && closeHelp == nil {
            let wallNow = EasternWallTime(date: clock.now)
            if activeSession == .closed {
                let closeMin = schedule.lastRegularCloseMinute(before: wallNow)
                let closeStr = localizer.clock.isDefault
                    ? explained(KeelFormat.timeOfDay(minute: closeMin))
                    : localizer.formattedTime(easternCalendarDate: wallNow.calendarDate, minuteET: closeMin)
                lastTimeText = localizer.format("trade.marketClosedLine", closeStr)
            } else if localizer.clock.isDefault {
                lastTimeText = localizer.format("trade.lastTradeAtET", lastTradeWall.timeLabel)
            } else {
                lastTimeText = localizer.format("time.trade.lastTradeAt", localizer.formattedTimeWithZone(of: lastTradeDate))
            }
        } else {
            lastTimeText = ""
        }

        let lastTradeTip: String
        if let closeHelp {
            lastTradeTip = closeHelp
        } else if replayEngine.isReplaying {
            if localizer.clock.isDefault {
                let dayLbl = refMoment.tradeDate.label
                lastTradeTip = localizer.format("trade.lastTradeReplayedTip", explained(dayLbl), KeelFormat.timeOfDay(minute: refMoment.calendarMinuteET))
            } else {
                let localWall = localizer.clock.wallTime(of: refMoment.timestamp)
                let dayLbl = WorkspaceDayNames(language: localizer.language).weekdayAndDate(localWall.date)
                lastTradeTip = localizer.format("time.trade.lastTradeReplayedTip", dayLbl, localizer.formattedTimeWithZone(of: refMoment.timestamp))
            }
        } else if localizer.clock.isDefault {
            lastTradeTip = localizer.format("trade.lastTradeTip", lastTradeWall.timeLabel)
        } else {
            lastTradeTip = localizer.format("time.trade.lastTradeTip", localizer.formattedTimeWithZone(of: lastTradeDate))
        }

        let bidAsk: String?
        let sizes: String?
        let volText: String?
        if isIndex {
            bidAsk = nil
            sizes = nil
            volText = nil
        } else {
            if replayEngine.isReplaying, quote?.bid == nil || quote?.ask == nil {
                // Nobody recorded them: no dashes in their place (`A102`).
                bidAsk = nil
            } else if let bid = quote?.bid, let ask = quote?.ask {
                bidAsk = "\(KeelFormat.price(bid)) \u{00D7} \(KeelFormat.price(ask))"
            } else {
                bidAsk = "\(KeelFormat.emDash) \u{00D7} \(KeelFormat.emDash)"
            }
            // IBKR sends shares, 40 as well as 400 (`GATEWAY-FACTS.md`).
            sizes = bidAsk == nil ? nil : "\(KeelFormat.integer(quote?.bidSize)) \u{00D7} \(KeelFormat.integer(quote?.askSize))"
            volText = quote?.volume.map(KeelFormat.volume) ?? KeelFormat.emDash
        }

        let rangeText: String
        if let lo = quote?.low, let hi = quote?.high {
            rangeText = "\(KeelFormat.price(lo))\u{2013}\(KeelFormat.price(hi))"
        } else {
            rangeText = "\(KeelFormat.emDash)\u{2013}\(KeelFormat.emDash)"
        }

        let isDelayed = quote?.feedKind.isDelayed == true || (!replayEngine.isReplaying && market.hasLateCandles(chartContract(forSymbol: symbol)))
        let isFrozen = (quote?.feedKind.isFrozen == true) || (!connectionState.isConnected && !replayEngine.isReplaying)
        let lostAt = connectionState.isConnected ? nil : currentLostConnectionAt()
        // A price can stand still while the connection is up: its line was needed elsewhere.
        // Beside a dash nothing is frozen; there it says why no price comes (`A94`). A price that stands says since when, and its help
        // since when and why (`A98`).
        let why = priceReason(for: contract)
        let frozenText: String?
        let frozenTip: String?
        if isFrozen, quote?.hasPrice == true {
            let mark = replayEngine.isReplaying ? nil : quote?.standstill.map { localizer.standingMark($0, now: clock.now) }
            frozenText = why.flatMap { $0 == .standsStill ? nil : localizer.words($0) }
                ?? lostAt.map { localizer.frozenSince($0, now: clock.now) }
                ?? mark
                ?? localizer.string("common.frozen")
            frozenTip = lostAt.map { _ in localizer.string(areServersAway ? "trade.serversAwayTip" : "trade.frozenTip") } ?? standingHelp(quote)
                ?? localizer.sentence(why ?? .standsStill, now: clock.now)
        } else {
            frozenText = why.map(localizer.words)
            frozenTip = why.map { localizer.sentence($0, now: clock.now) }
        }

        let gate = currentTradeGate(forSymbol: symbol)
        let buyBtn: TradeHeaderActionButtonViewModel?
        let sellBtn: TradeHeaderActionButtonViewModel?
        let indexExplanation: String?
        if isIndex {
            buyBtn = nil
            sellBtn = nil
            indexExplanation = phraseBook.indexNotTradable
        } else {
            buyBtn = TradeHeaderActionButtonViewModel(
                id: "buy",
                title: localizer.string("trade.buy"),
                isEnabled: gate.isAllowed,
                disabledReason: gate.isAllowed ? localizer.format("trade.buyTip", symbol) : gate.reason,
                tone: .positive
            )
            sellBtn = TradeHeaderActionButtonViewModel(
                id: "sell",
                title: localizer.string("trade.sell"),
                isEnabled: gate.isAllowed,
                disabledReason: gate.isAllowed ? localizer.format("trade.sellTip", symbol) : gate.reason,
                tone: .negative
            )
            indexExplanation = nil
        }

        let optionsBtn = TradeHeaderActionButtonViewModel(
            id: "options",
            title: localizer.string("trade.options"),
            isEnabled: !isIndex,
            disabledReason: isIndex ? localizer.string("trade.indexNoOptions") : nil
        )
        let canAlert = !isIndex || settings.alertConfiguration.allowIndexAlerts
        let alertBtn = TradeHeaderActionButtonViewModel(
            id: "alert",
            title: localizer.string("alertwin.title.new"),
            isEnabled: canAlert,
            disabledReason: canAlert ? nil : localizer.string("trade.indexNoAlerts")
        )

        let activeAlertsOnSymbol = alertEngineState.rules.filter {
            $0.isEnabled && $0.subject.underlyingSymbol == symbol
        }.count

        let isHalted = isTradingHalted(contract)
        var header = TradeQuoteHeaderViewModel(
            symbol: symbol,
            name: name,
            assetKind: contract?.kind ?? .stock,
            lastText: KeelFormat.price(quote?.shownPrice),
            changeText: KeelFormat.signed(chgVal, decimals: KeelFormat.decimals(of: chgVal, upTo: dp)),
            changePercentText: KeelFormat.percent(chgPctVal, decimals: 2, signed: true),
            directionArrow: chgVal.map { $0 >= 0.0 ? "\u{25B2}" : "\u{25BC}" } ?? "",
            tone: tone,
            colorRole: colorRole,
            sessionTag: sessionTag,
            sessionTooltip: closeHelp ?? sessionSummary,
            extendedCloseComparisonLine: extendedCloseLine,
            lastTradeTimestampText: lastTimeText,
            lastTradeTooltip: lastTradeTip,
            hasOrderBookQuote: !isIndex,
            bidAskText: bidAsk,
            bidAskSizesText: sizes,
            dayRangeText: rangeText,
            volumeText: volText,
            isDelayed: isDelayed,
            isFrozen: isFrozen || why != nil,
            frozenText: frozenText,
            frozenTooltip: frozenTip,
            isReadOnlyIndex: isIndex,
            readOnlyIndexExplanation: indexExplanation,
            proxyETFSymbol: contract?.proxyETFSymbol,
            buyButton: buyBtn,
            sellButton: sellBtn,
            optionsButton: optionsBtn,
            newAlertButton: alertBtn,
            activeAlertCount: activeAlertsOnSymbol,
            activeAlertBadgeText: activeAlertsOnSymbol > 0 ? String(activeAlertsOnSymbol) : nil,
            activeAlertBadgeTooltip: activeAlertsOnSymbol > 0
                ? localizer.format(
                    activeAlertsOnSymbol == 1 ? "trade.alertsOnOne" : "trade.alertsOnMany",
                    KeelFormat.integer(activeAlertsOnSymbol),
                    symbol
                )
                : nil
        )
        header.namesTimeOfPrice = (!lastTimeText.isEmpty && activeSession != .closed)
            || (isFrozen && quote?.hasPrice == true && (why == nil || why == .standsStill) && (lostAt ?? quote?.standstill?.since) != nil)
        header.haltedText = isHalted ? localizer.string("trade.halted") : nil
        header.haltedTooltip = isHalted ? localizer.haltedHelp(symbol) : nil
        return header
    }

    internal struct TradeToolbarCacheKey: Equatable {
        let language: SupportedLanguage
        let instanceId: String
        let intervalId: String
        let rangeId: ChartRangeId?
        let pinnedIntervals: [String]
        let symbol: String?
        let contractKind: AssetKind?
        let activeTool: ActiveChartTool?
        let showExtendedHours: Bool
        let isExtendedHoursAvailable: Bool
        let showMovingAverages: Bool
        let enabledMovingAverages: [Int]
        let showVolume: Bool
        let showVolumeProfile: Bool
        let isHollowRising: Bool
        let areDetailsVisible: Bool
        let isReplaying: Bool
        let replayDate: TradeDate?
        let openPopoverId: String?
        let openPopoverArg: String?
    }

    private func buildToolbar(
        instanceId: String,
        instance: ChartInstanceState,
        spec: ChartIntervalSpec,
        contract: Contract?
    ) -> TradeChartToolbarViewModel {
        let pinnedIds = ChartIntervalCatalog.normalizedPinnedIds(tradeChartState.pinnedIntervals)
        let extAvailable = isChartExtendedHoursAvailable(for: contract)
        let cacheKey = TradeToolbarCacheKey(
            language: localizer.language,
            instanceId: instanceId,
            intervalId: spec.id,
            rangeId: instance.rangeId,
            pinnedIntervals: pinnedIds,
            symbol: contract?.symbol,
            contractKind: contract?.kind,
            activeTool: instance.activeTool,
            showExtendedHours: tradeChartState.showExtendedHours,
            isExtendedHoursAvailable: extAvailable,
            showMovingAverages: settings.showMovingAverages,
            enabledMovingAverages: tradeChartState.enabledMovingAverages,
            showVolume: tradeChartState.showVolume,
            showVolumeProfile: settings.showVolumeProfile,
            isHollowRising: settings.candleStyle == .hollowRising,
            areDetailsVisible: settings.showTradeDetails,
            isReplaying: replayEngine.isReplaying,
            replayDate: replayEngine.isReplaying ? replayEngine.moment.calendarDate : nil,
            openPopoverId: overlays.popover?.id,
            openPopoverArg: overlays.popover?.argument
        )
        if let cached = cachedTradeChartToolbar, cached.key == cacheKey {
            return cached.model
        }

        let rangeChips: [ChartRangeChipViewModel] = ChartRangeCatalog.all.map { r in
            let refusal = chartIntervalRefusal(r.barInterval, for: contract)
            let long = r.localizedLongLabel(using: localizer)
            return ChartRangeChipViewModel(
                id: r.id,
                shortLabel: r.localizedShortLabel(using: localizer),
                longLabel: long,
                tooltip: refusal ?? long,
                isSelected: instance.rangeId == r.id,
                unavailableReason: refusal
            )
        }
        let activeRangeSpec = instance.rangeId.map(ChartRangeCatalog.spec(for:))
        let activeRangeShort = activeRangeSpec?.localizedShortLabel(using: localizer)
        let rangeButtonLabel = activeRangeShort ?? localizer.string("trade.rangeLabel")
        let isRangePopOpen = overlays.popover?.id == TradeChartToolbarViewModel.rangePopoverId
            && (overlays.popover?.argument == nil || overlays.popover?.argument == instanceId)

        let calendarChips: [ChartPinnedIntervalChipViewModel] = ChartIntervalCatalog.fixedBarIds.map { calId in
            let calSpec = ChartIntervalCatalog.spec(for: calId)
            return ChartPinnedIntervalChipViewModel(
                id: calSpec.id,
                shortLabel: calSpec.localizedShortLabel(using: localizer),
                tooltip: chartIntervalRefusal(calSpec.barInterval, for: contract) ?? calSpec.localizedLongLabel(using: localizer),
                isSelected: calSpec.id == spec.id,
                unavailableReason: chartIntervalRefusal(calSpec.barInterval, for: contract)
            )
        }
        let pinnedChips: [ChartPinnedIntervalChipViewModel] = pinnedIds.map { pinId in
            let pinSpec = ChartIntervalCatalog.spec(for: pinId)
            return ChartPinnedIntervalChipViewModel(
                id: pinSpec.id,
                shortLabel: pinSpec.localizedShortLabel(using: localizer),
                tooltip: chartIntervalRefusal(pinSpec.barInterval, for: contract) ?? pinSpec.localizedLongLabel(using: localizer),
                isSelected: pinSpec.id == spec.id,
                unavailableReason: chartIntervalRefusal(pinSpec.barInterval, for: contract)
            )
        }
        let isCurrentInFullBar = ChartIntervalCatalog.fixedBarIds.contains(spec.id) || pinnedIds.contains(spec.id)
        let moreLabel = isCurrentInFullBar ? localizer.string("trade.more") : spec.localizedShortLabel(using: localizer)
        let isIvPopOpen = overlays.popover?.id == TradeChartToolbarViewModel.intervalPopoverId
            && (overlays.popover?.argument == nil || overlays.popover?.argument == instanceId)

        let menuGroups: [ChartIntervalMenuGroupViewModel] = ChartIntervalGroupId.allCases.map { grp in
            let groupSpecs = ChartIntervalCatalog.all.filter { $0.group == grp }
            let items: [ChartIntervalMenuItemViewModel] = groupSpecs.map { item in
                let pinned = item.isPinnable && pinnedIds.contains(item.id)
                let tip: String
                if item.isPinnable {
                    tip = pinned
                        ? localizer.format("trade.unpinIntervalTip", item.localizedLongLabel(using: localizer))
                        : localizer.format("trade.pinIntervalTip", item.localizedLongLabel(using: localizer))
                } else {
                    tip = ""
                }
                return ChartIntervalMenuItemViewModel(
                    id: item.id,
                    shortLabel: item.localizedShortLabel(using: localizer),
                    longLabel: item.localizedLongLabel(using: localizer),
                    menuPillLabel: item.localizedMenuPillLabel(using: localizer),
                    isSelected: item.id == spec.id,
                    isPinned: pinned,
                    isPinnable: item.isPinnable,
                    pinStarTooltip: tip,
                    unavailableReason: chartIntervalRefusal(item.barInterval, for: contract)
                )
            }
            return ChartIntervalMenuGroupViewModel(
                group: grp,
                title: grp.localizedTitle(using: localizer),
                footnote: grp.footnote(using: localizer),
                items: items
            )
        }

        var indicatorOptions: [ChartIndicatorOptionViewModel] = ChartIntervalCatalog.availableMovingAverages.map { m in
            ChartIndicatorOptionViewModel(
                id: "ma:\(m)",
                label: "MA \(m)",
                movingAveragePeriod: m,
                isChecked: settings.showMovingAverages && tradeChartState.enabledMovingAverages.contains(m)
            )
        }
        indicatorOptions.append(
            ChartIndicatorOptionViewModel(
                id: "volume",
                label: localizer.string("trade.volumeItem"),
                movingAveragePeriod: nil,
                isChecked: tradeChartState.showVolume
            )
        )
        indicatorOptions.append(
            ChartIndicatorOptionViewModel(
                id: "volumeProfile",
                label: localizer.string("trade.volumeProfileItem"),
                movingAveragePeriod: nil,
                isChecked: settings.showVolumeProfile
            )
        )

        let ext = tradeChartState.showExtendedHours && extAvailable
        let extTip = chartExtendedHoursTooltip(for: contract)
        let replayText: String? = replayEngine.isReplaying
            ? localizer.format(
                "replay.replayingDate",
                chartDayLabel(replayEngine.moment.calendarDate)
            )
            : nil

        let built = TradeChartToolbarViewModel(
            activeRangeId: instance.rangeId,
            activeRangeShortLabel: activeRangeShort,
            rangeChips: rangeChips,
            rangeButtonLabel: rangeButtonLabel,
            isRangePopoverOpen: isRangePopOpen,
            activeIntervalId: spec.id,
            activeIntervalShortLabel: spec.localizedShortLabel(using: localizer),
            activeIntervalLongLabel: spec.localizedLongLabel(using: localizer),
            calendarChips: calendarChips,
            pinnedChips: pinnedChips,
            moreButtonLabel: moreLabel,
            isMoreIntervalActive: !isCurrentInFullBar,
            isIntervalPopoverOpen: isIvPopOpen,
            intervalMenuGroups: menuGroups,
            toolsButtonLabel: localizer.string("trade.bar.tools"),
            indicatorOptions: indicatorOptions,
            measureTools: MeasureKind.allCases,
            patternTools: PatternKind.allCases,
            activeTool: instance.activeTool,
            toolBannerText: instance.activeTool?.guidanceText(using: localizer),
            isExtendedHoursEnabled: ext,
            isExtendedHoursAvailable: extAvailable,
            extendedHoursLabel: localizer.string("trade.bar.extendedHours"),
            extendedHoursTooltip: extTip,
            isHollowRisingCandles: settings.candleStyle == .hollowRising,
            areDetailsVisible: settings.showTradeDetails,
            isReplaying: replayEngine.isReplaying,
            replayBadgeText: replayText
        )
        cachedTradeChartToolbar = (cacheKey, built)
        return built
    }

    private struct RawChartLineDescriptor {
        let id: String
        let kind: ChartPriceLevelKind
        let price: Double
        let basePrice: Double
        let label: String
        let pendingChipText: String?
        let isDraggable: Bool
        let isFixedQuoteMark: Bool
        let hasBellIcon: Bool
        let hasTrailingBand: Bool
        let dragTarget: ChartDraggableTagTarget?
        let orderId: String?
        let alertId: String?
        let side: OrderSide?
        let tooltip: String
    }

    private func buildRawLineDescriptors(
        symbol: String,
        quote: Quote?,
        decimals dp: Int
    ) -> [RawChartLineDescriptor] {
        var items: [RawChartLineDescriptor] = []
        let activeDrag = tradeChartState.tagDrag
        let gate = currentTradeGate(forSymbol: symbol)
        let ownClientId = gatewayInfo?.clientId ?? 0

        // 1. Held stock/ETF average cost line (`chart.js`: `p.kind === 'STK'`)
        if let stockPos = effectivePositions.first(where: {
            $0.contract.symbol == symbol && $0.contract.kind != .option && $0.quantity != 0
        }) {
            items.append(
                RawChartLineDescriptor(
                    id: "avg",
                    kind: .averageCost,
                    price: stockPos.averagePrice,
                    basePrice: stockPos.averagePrice,
                    label: localizer.format(
                        "trade.chartAvgQty",
                        KeelFormat.price(stockPos.averagePrice),
                        KeelFormat.quantity(stockPos.quantity)
                    ),
                    pendingChipText: nil,
                    isDraggable: false,
                    isFixedQuoteMark: false,
                    hasBellIcon: false,
                    hasTrailingBand: false,
                    dragTarget: nil,
                    orderId: nil,
                    alertId: nil,
                    side: nil,
                    tooltip: localizer.string("trade.avgCostTip")
                )
            )
        }

        // 2. Working stock/ETF orders (`ORDER-WINDOW-TYPES.md` §5; options & pegged/snapped orders draw no line)
        let symbolOrders = effectiveOpenOrders.filter {
            $0.contract.symbol == symbol && $0.status.isWorking
        }
        for order in symbolOrders {
            guard order.contract.kind != .option, !order.isCombo else { continue }
            let upper = order.orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            if upper == "MIDPRICE" || upper == "REL" || upper == "SNAP MID" || upper == "SNAP MKT" {
                continue
            }
            let isTrailing = upper.hasPrefix("TRAIL")
            let basePrice: Double?
            let fieldKey: PortfolioModifyFieldKey
            if upper == "MIT" {
                basePrice = order.relevantTriggerPrice
                fieldKey = .triggerPrice
            } else if isTrailing {
                if let trailStop = order.trailStopPrice, trailStop > 0.0 {
                    basePrice = trailStop
                } else if let qLast = quote?.last, qLast > 0.0 {
                    let amt: Double
                    if let aux = order.auxPrice, aux > 0.0 {
                        amt = aux
                    } else if let pct = order.trailingPercent, pct > 0.0 {
                        amt = qLast * pct / 100.0
                    } else {
                        amt = 0.0
                    }
                    if amt > 0.0 {
                        let sitsAbove = (upper == "TRAIL MIT") ? (order.side != .buy) : (order.side == .buy)
                        basePrice = ChartGeometry.snap(qLast + (sitsAbove ? amt : -amt), to: 0.01)
                    } else {
                        basePrice = nil
                    }
                } else {
                    basePrice = nil
                }
                fieldKey = .trailingAmount
            } else if upper == "STP" {
                basePrice = order.relevantStopPrice
                fieldKey = .stopPrice
            } else {
                basePrice = order.relevantLimitPrice
                fieldKey = .limitPrice
            }

            guard let mainPrice = basePrice, mainPrice.isFinite, mainPrice > 0.0 else { continue }
            let tagId = "o:\(order.id)"
            let isDragged = (activeDrag?.target.tagId == tagId)
            let pendingMod = portfolioState.pendingModificationsByOrderId[order.id]
            let shownPrice: Double
            if isDragged, let dragPx = activeDrag?.currentPrice {
                shownPrice = dragPx
            } else if let pendPx = pendingMod?.displayPrice {
                shownPrice = pendPx
            } else {
                shownPrice = mainPrice
            }

            let remainingQty = max(0, order.totalQuantity - order.filledQuantity)
            let phrases = TradingPhrases(localizer: localizer, now: replayEngine.isReplaying ? replayEngine.moment.timestamp : clock.now)
            var lineLabel = phrases.chartLabel(of: order, price: KeelFormat.price(mainPrice), quantity: remainingQty, quote: quote)
            lineLabel += phrases.hoursSuffix(of: order)
            if let way = wayWords(of: order) { lineLabel += " \u{00B7} " + way }

            let isOwnOrder = order.isPlacedByKeel(clientId: ownClientId)
            let canModifyOrder = gate.isAllowed
                && isOwnOrder
                && order.status != .pendingCancel
                && order.status != .preCancelled
                && !OrderWaitingReason.hasChildHold(order.whyHeld)
                && !order.isUnconfirmed
                && !order.hasUnshownCondition
                && order.transmit
                && !isTrailing

            let pendingChip: String?
            if isDragged {
                pendingChip = localizer.format("portfolio.pendingModifyChip", KeelFormat.price(shownPrice))
            } else {
                pendingChip = pendingMod?.summaryChipText
            }

            let tip: String
            if pendingChip != nil {
                tip = gate.isAllowed
                    ? localizer.string("trade.tag.reviewTip")
                    : gate.reason
            } else if canModifyOrder {
                tip = localizer.string("trade.tag.dragTip")
            } else if gate.isAllowed {
                tip = isOwnOrder ? localizer.string("trade.tag.fixedTip") : phraseBook.outsideKeel
            } else {
                tip = gate.reason
            }

            items.append(
                RawChartLineDescriptor(
                    id: tagId,
                    kind: .order,
                    price: shownPrice,
                    basePrice: mainPrice,
                    label: lineLabel,
                    pendingChipText: pendingChip,
                    isDraggable: canModifyOrder,
                    isFixedQuoteMark: isTrailing,
                    hasBellIcon: false,
                    hasTrailingBand: false,
                    dragTarget: canModifyOrder
                        ? .workingOrder(orderId: order.id, fieldKey: fieldKey, basePrice: mainPrice)
                        : nil,
                    orderId: order.id,
                    alertId: nil,
                    side: order.side,
                    tooltip: tip
                )
            )
        }

        // 3. Enabled price-level AlertRules for `symbol` (`chart.js` `KA.alerts`)
        for rule in alertEngineState.rules
        where rule.isEnabled && rule.subject.underlyingSymbol == symbol && isKnownYet(rule.createdAt) {
            guard rule.subject.category != .option || !rule.condition.kind.watchesOptionContract,
                  let baseLevel = rule.chartLevelPrice,
                  baseLevel.isFinite,
                  baseLevel > 0.0 else {
                continue
            }
            let tagId = "a:\(rule.id)"
            let isDragged = (activeDrag?.target.tagId == tagId)
            let shownPx = (isDragged ? activeDrag?.currentPrice : nil) ?? baseLevel
            let movable: Bool
            switch rule.condition.kind {
            case .risesAbove, .fallsBelow, .bidRisesAbove, .askFallsBelow:
                movable = true
            default:
                movable = false
            }
            let notePart = rule.note.isEmpty ? "" : " \u{00B7} \(rule.note)"
            let baseSummary = "\(engineText.alertSentence(rule))\(notePart)"
            let tip = localizer.format(movable ? "trade.tag.alertMovableTip" : "trade.tag.alertFixedTip", baseSummary)

            items.append(
                RawChartLineDescriptor(
                    id: tagId,
                    kind: .alert,
                    price: shownPx,
                    basePrice: baseLevel,
                    label: localizer.format("trade.chartAlertPrice", KeelFormat.price(shownPx)),
                    pendingChipText: nil,
                    isDraggable: movable,
                    isFixedQuoteMark: !movable,
                    hasBellIcon: true,
                    hasTrailingBand: false,
                    dragTarget: movable ? .alert(alertId: rule.id, symbol: symbol, basePrice: baseLevel) : nil,
                    orderId: nil,
                    alertId: rule.id,
                    side: nil,
                    tooltip: tip
                )
            )
        }

        // 4. Active stock/ETF OrderDraft lines across all 18 order types (`ORDER-WINDOW-TYPES.md` §5, `chart.js` `draftLines`)
        if !replayEngine.isReplaying,
           let draft = activeOrderDraft,
           draft.contract.symbol == symbol,
           !draft.isOption,
           !draft.isCombo,
           let entryId = draft.menuEntryId {
            let acct = currentEffectiveAccountFigures(positionRows: [])
            let metrics = TicketCalculator.evaluate(draft, quote: quote, account: acct, rule: priceRule(of: draft.contract), now: clock.now)
            let levels = metrics.levels
            let buy = (draft.side == .buy)
            let sidePrefix = buy ? "Buy " : "Sell "
            let qtySuffix = " \u{00B7} \(KeelFormat.integer(max(0, metrics.shares)))"
            let nearPx = buy ? (quote?.ask ?? quote?.last) : (quote?.bid ?? quote?.last)
            let lastPx = quote?.last ?? levels.referencePrice

            func resolveDraftPx(_ target: ChartDraggableTagTarget, fallback: Double?) -> Double? {
                if activeDrag?.target == target, let dragged = activeDrag?.currentPrice {
                    return dragged
                }
                return fallback
            }

            func appendDraggableDraftLine(
                target: ChartDraggableTagTarget,
                fallbackPrice: Double?,
                hasTrailingBand: Bool = false,
                tipFieldWord: String,
                labelBuilder: (Double) -> String
            ) {
                guard target.draftFields.isDisjoint(with: trading.unreadDraftFields),
                      let px = resolveDraftPx(target, fallback: fallbackPrice),
                      px.isFinite,
                      px > 0.0 else {
                    return
                }
                let tip = explained(
                    (target == .draftTrailing)
                        ? "Drag to change the trail: its distance to the last price"
                        : "Drag to change the \(tipFieldWord) of the ticket"
                )
                items.append(
                    RawChartLineDescriptor(
                        id: target.tagId,
                        kind: .draft,
                        price: px,
                        basePrice: px,
                        label: explained(labelBuilder(px)),
                        pendingChipText: nil,
                        isDraggable: true,
                        isFixedQuoteMark: false,
                        hasBellIcon: false,
                        hasTrailingBand: hasTrailingBand,
                        dragTarget: target,
                        orderId: nil,
                        alertId: nil,
                        side: draft.side,
                        tooltip: tip
                    )
                )
            }

            func appendQuoteMark(idSuffix: String, price: Double?, label: String) {
                guard let price, price.isFinite, price > 0.0 else { return }
                items.append(
                    RawChartLineDescriptor(
                        id: "d:\(idSuffix)",
                        kind: .mark,
                        price: price,
                        basePrice: price,
                        label: explained(label),
                        pendingChipText: nil,
                        isDraggable: false,
                        isFixedQuoteMark: true,
                        hasBellIcon: false,
                        hasTrailingBand: false,
                        dragTarget: nil,
                        orderId: nil,
                        alertId: nil,
                        side: draft.side,
                        tooltip: localizer.string("trade.tag.movesWithQuote")
                    )
                )
            }

            switch entryId {
            case .limit, .limitOnOpen, .limitOnClose:
                let word = (entryId == .limit)
                    ? "limit "
                    : (entryId == .limitOnClose ? "limit on close " : "limit on open ")
                appendDraggableDraftLine(
                    target: .draftLimit,
                    fallbackPrice: draft.limitPrice ?? levels.limit,
                    tipFieldWord: "limit price"
                ) { px in
                    "\(sidePrefix)\(word)\(KeelFormat.price(px))\(qtySuffix)"
                }

            case .market, .marketToLimit:
                if let nearPx {
                    appendQuoteMark(idSuffix: "mkt", price: nearPx, label: "\(sidePrefix)market \u{2248} \(KeelFormat.price(nearPx))")
                }

            case .midPrice:
                if let mid = levels.midpoint {
                    appendQuoteMark(idSuffix: "mid", price: mid, label: "\(sidePrefix)mid \u{2248} \(KeelFormat.price(mid))")
                }
                appendDraggableDraftLine(target: .draftPriceCap, fallbackPrice: draft.priceCap, tipFieldWord: "price cap") { px in
                    "\(sidePrefix)cap \(KeelFormat.price(px))"
                }

            case .stop:
                appendDraggableDraftLine(target: .draftStop, fallbackPrice: draft.stopPrice ?? levels.stop, tipFieldWord: "stop price") { px in
                    "\(sidePrefix)stop \(KeelFormat.price(px))\(qtySuffix)"
                }

            case .stopLimit:
                appendDraggableDraftLine(target: .draftStop, fallbackPrice: draft.stopPrice ?? levels.stop, tipFieldWord: "stop price") { px in
                    "\(sidePrefix)stop \(KeelFormat.price(px))\(qtySuffix)"
                }
                appendDraggableDraftLine(target: .draftLimit, fallbackPrice: draft.limitPrice ?? levels.limit, tipFieldWord: "limit price") { px in
                    "\(sidePrefix)limit \(KeelFormat.price(px))"
                }

            case .trailingStop, .trailingStopLimit, .trailingMarketIfTouched:
                let isMit = (entryId == .trailingMarketIfTouched)
                appendDraggableDraftLine(
                    target: .draftTrailing,
                    fallbackPrice: levels.start,
                    hasTrailingBand: true,
                    tipFieldWord: "trail"
                ) { px in
                    let gap = KeelFormat.priceDistance(abs(px - lastPx), near: lastPx)
                    let dirSuffix = isMit ? (px > lastPx ? " above" : " below") : " behind"
                    let prefix = sidePrefix + (isMit ? "trailing trigger " : "trailing stop ")
                    return "\(prefix)\(KeelFormat.price(px)) \u{00B7} \(gap)\(dirSuffix)"
                }
                if entryId == .trailingStopLimit {
                    appendDraggableDraftLine(target: .draftLimitOffset, fallbackPrice: levels.limit, tipFieldWord: "limit offset") { px in
                        "\(sidePrefix)limit \(KeelFormat.price(px))"
                    }
                }

            case .marketIfTouched:
                appendDraggableDraftLine(target: .draftTrigger, fallbackPrice: draft.triggerPrice ?? levels.trigger, tipFieldWord: "trigger price") { px in
                    "\(sidePrefix)if touched \(KeelFormat.price(px))\(qtySuffix)"
                }

            case .limitIfTouched:
                appendDraggableDraftLine(target: .draftTrigger, fallbackPrice: draft.triggerPrice ?? levels.trigger, tipFieldWord: "trigger price") { px in
                    "\(sidePrefix)if touched \(KeelFormat.price(px))\(qtySuffix)"
                }
                appendDraggableDraftLine(target: .draftLimit, fallbackPrice: draft.limitPrice ?? levels.limit, tipFieldWord: "limit price") { px in
                    "\(sidePrefix)limit \(KeelFormat.price(px))"
                }

            case .relative:
                if let peg = levels.peg {
                    let offset = draft.offsetValue ?? 0.0
                    let offVal = draft.offsetMode == .percent ? KeelFormat.decimal(offset, decimals: 2) : KeelFormat.priceDistance(offset)
                    let offUnit = (draft.offsetMode == .percent) ? " %" : ""
                    appendQuoteMark(
                        idSuffix: "peg",
                        price: peg,
                        label: "\(buy ? "Buy at bid + " : "Sell at ask \u{2212} ")\(offVal)\(offUnit) \u{2248} \(KeelFormat.price(peg))"
                    )
                }
                appendDraggableDraftLine(target: .draftPriceCap, fallbackPrice: draft.priceCap, tipFieldWord: "price cap") { px in
                    "\(sidePrefix)cap \(KeelFormat.price(px))"
                }

            case .snapToMidpoint, .snapToMarket:
                if let peg = levels.peg {
                    appendQuoteMark(idSuffix: "peg", price: peg, label: "\(sidePrefix)snaps to \u{2248} \(KeelFormat.price(peg))")
                }

            case .marketOnOpen, .marketOnClose:
                break
            }

            // Attached bracket: protective Stop & profit Target
            if draft.hasBracket, draft.bracketStopPrice != nil {
                appendDraggableDraftLine(target: .draftBracketStop, fallbackPrice: draft.bracketStopPrice, tipFieldWord: "stop price") { px in
                    let riskClause = metrics.riskDollars.map { " \u{00B7} \(KeelFormat.minusSign)$\(KeelFormat.integer(Int($0.rounded())))" } ?? ""
                    return "Stop \(KeelFormat.price(px))\(riskClause)"
                }
            }
            if draft.hasBracket, draft.bracketTargetPrice != nil {
                appendDraggableDraftLine(target: .draftBracketTarget, fallbackPrice: draft.bracketTargetPrice, tipFieldWord: "target price") { px in
                    let rClause = metrics.rMultiple.map { " \u{00B7} +\(KeelFormat.decimal($0, decimals: 1)) R" } ?? ""
                    return "Target \(KeelFormat.price(px))\(rClause)"
                }
            }
        }

        return items
    }

    private func buildZones(
        symbol: String,
        quote: Quote?,
        frame: ChartFrame,
        plotWidth: Double,
        rawLines: [RawChartLineDescriptor]
    ) -> [TradeChartZoneViewModel] {
        var zones: [TradeChartZoneViewModel] = []
        guard !replayEngine.isReplaying,
              let draft = activeOrderDraft,
              draft.contract.symbol == symbol else {
            return zones
        }

        if draft.isOption {
            zones.append(
                TradeChartZoneViewModel(
                    id: "note:option",
                    kind: .cornerNote,
                    y: max(6.0, frame.box.height - 24.0),
                    height: 0.0,
                    width: 0.0,
                    labelText: localizer.string("trade.optionNotDrawn")
                )
            )
            return zones
        }

        let acct = currentEffectiveAccountFigures(positionRows: [])
        let metrics = TicketCalculator.evaluate(draft, quote: quote, account: acct, rule: priceRule(of: draft.contract), now: clock.now)

        // Without a price that can be read for the entry nothing is at stake yet, as in the order window.
        let entryFields: Set<OrderTicketField> = [.limitPrice, .stopPrice, .triggerPrice, .trailing, .initialStop]
        guard trading.unreadDraftFields.isDisjoint(with: entryFields) else { return zones }
        let entryPrice = rawLines.first(where: {
            $0.id == "d:entry" || $0.id == "d:stopPrice" || $0.id == "d:trigger"
        })?.price ?? (metrics.price > 0.0 ? metrics.price : nil)

        if let entryPx = entryPrice,
           let stopLine = rawLines.first(where: { $0.id == "d:stop" }) {
            let z = ChartGeometry.zone(in: frame, priceA: entryPx, priceB: stopLine.price)
            let riskText = metrics.riskDollars.map { "\(KeelFormat.minusSign)$\(KeelFormat.integer(Int($0.rounded())))" }
            zones.append(
                TradeChartZoneViewModel(
                    id: "zone:loss",
                    kind: .bracketLoss,
                    y: z.y,
                    height: z.height,
                    width: plotWidth,
                    labelText: z.height > 14.0 ? riskText : nil,
                    lowPrice: min(entryPx, stopLine.price),
                    highPrice: max(entryPx, stopLine.price)
                )
            )
        }

        if let entryPx = entryPrice,
           let targetLine = rawLines.first(where: { $0.id == "d:target" }) {
            let z = ChartGeometry.zone(in: frame, priceA: entryPx, priceB: targetLine.price)
            let rText = metrics.rMultiple.map { "+\(KeelFormat.decimal($0, decimals: 1)) R" }
            zones.append(
                TradeChartZoneViewModel(
                    id: "zone:gain",
                    kind: .bracketGain,
                    y: z.y,
                    height: z.height,
                    width: plotWidth,
                    labelText: z.height > 14.0 ? rText : nil,
                    lowPrice: min(entryPx, targetLine.price),
                    highPrice: max(entryPx, targetLine.price)
                )
            )
        }

        if let trailLine = rawLines.first(where: { $0.hasTrailingBand }),
           let lastPx = quote?.last,
           lastPx > 0.0 {
            let z = ChartGeometry.zone(in: frame, priceA: trailLine.price, priceB: lastPx)
            zones.append(
                TradeChartZoneViewModel(
                    id: "zone:trail",
                    kind: .trailingBand,
                    y: z.y,
                    height: z.height,
                    width: plotWidth,
                    labelText: nil,
                    lowPrice: min(trailLine.price, lastPx),
                    highPrice: max(trailLine.price, lastPx)
                )
            )
        }

        if draft.menuEntryId == .marketOnClose || draft.menuEntryId == .marketOnOpen {
            zones.append(
                TradeChartZoneViewModel(
                    id: "note:auction",
                    kind: .cornerNote,
                    y: max(6.0, frame.box.height - 24.0),
                    height: 0.0,
                    width: 0.0,
                    labelText: localizer.string("trade.auctionNoLine")
                )
            )
        }

        return zones
    }

    private func buildToolOverlay(
        tool: ActiveChartTool?,
        place: ChartToolPlace?,
        bars: [Bar],
        frame: ChartFrame,
        interval: BarInterval,
        decimals dp: Int
    ) -> TradeChartToolOverlayViewModel? {
        guard let tool, let place, !bars.isEmpty else { return nil }
        let i0 = min(place.startBar, place.endBar)
        let i1 = max(place.startBar, place.endBar)

        switch tool {
        case .measure(let kind):
            let m = PatternDetector.measure(
                kind: kind,
                bars: bars,
                from: place.startBar,
                startPrice: place.startPrice,
                to: place.endBar,
                endPrice: place.endPrice,
                interval: interval,
                decimals: dp
            )
            var solidPaths: [String] = []
            var box: ChartBox?
            let xA = ChartGeometry.snap(frame.x(forBarAt: m.startBarIndex))
            let yA = ChartGeometry.snap(frame.y(forPrice: m.startPrice))
            let xB = ChartGeometry.snap(frame.x(forBarAt: m.endBarIndex))
            let yB = ChartGeometry.snap(frame.y(forPrice: m.endPrice))
            switch kind {
            case .ruler:
                solidPaths.append("M\(xA) \(yA)L\(xB) \(yB)")
            case .priceRange:
                box = ChartBox(x: 0.0, y: min(yA, yB), width: frame.box.width, height: abs(yB - yA))
            case .timeRange:
                let xMin = frame.x(forBarAt: i0)
                let xMax = frame.x(forBarAt: i1)
                box = ChartBox(x: xMin, y: 0.0, width: max(0.0, xMax - xMin), height: frame.plot.height)
            }
            let rules = m.summaryLines.enumerated().map { idx, line in
                TradeChartToolRuleLineViewModel(id: "m:\(idx)", text: explained(line), isFailedRule: false)
            }
            return TradeChartToolOverlayViewModel(
                tool: tool,
                title: kind.localizedTitle(using: localizer),
                solidSVGPaths: solidPaths,
                dashedSVGPaths: [],
                shadedBox: box,
                marks: [],
                ruleLines: rules,
                measurement: m,
                patternAnalysis: nil,
                place: place
            )

        case .pattern(let kind):
            let analysis = PatternDetector.analyze(
                kind: kind,
                bars: bars,
                from: place.startBar,
                to: place.endBar,
                startPrice: place.startPrice,
                endPrice: place.endPrice
            )
            var solidPaths: [String] = []
            var dashedPaths: [String] = []
            for seg in analysis.lines {
                let x0 = ChartGeometry.snap(frame.x(forBarAt: seg.startBarIndex))
                let y0 = ChartGeometry.snap(frame.y(forPrice: seg.startPrice))
                let x1: Double
                if seg.isDashed && seg.startBarIndex == seg.endBarIndex {
                    x1 = ChartGeometry.snap(min(frame.box.width, x0 + 80.0))
                } else {
                    x1 = ChartGeometry.snap(frame.x(forBarAt: seg.endBarIndex))
                }
                let y1 = ChartGeometry.snap(frame.y(forPrice: seg.endPrice))
                let path = "M\(x0) \(y0)L\(x1) \(y1)"
                if seg.isDashed {
                    dashedPaths.append(path)
                } else {
                    solidPaths.append(path)
                }
            }
            var marks: [TradeChartToolMarkViewModel] = analysis.pivots.enumerated().compactMap { idx, pivot in
                guard !pivot.label.isEmpty else { return nil }
                return TradeChartToolMarkViewModel(
                    id: "piv:\(idx):\(pivot.label)",
                    label: pivot.label,
                    x: ChartGeometry.snap(frame.x(forBarAt: pivot.barIndex)),
                    y: ChartGeometry.snap(frame.y(forPrice: pivot.price))
                )
            }
            if let neck = analysis.necklinePrice, analysis.pivots.count > 1 {
                marks.append(
                    TradeChartToolMarkViewModel(
                        id: "neckline",
                        label: "\(localizer.string("trade.necklinePrefix")) \(KeelFormat.price(neck, upTo: dp))",
                        x: ChartGeometry.snap(frame.x(forBarAt: analysis.pivots[1].barIndex)),
                        y: ChartGeometry.snap(frame.y(forPrice: neck))
                    )
                )
            }
            if let target = analysis.targetPrice, let lastPivot = analysis.pivots.last {
                marks.append(
                    TradeChartToolMarkViewModel(
                        id: "target",
                        label: "\(localizer.string("trade.targetPrefix")) \(KeelFormat.price(target, upTo: dp))",
                        x: ChartGeometry.snap(frame.x(forBarAt: lastPivot.barIndex)),
                        y: ChartGeometry.snap(frame.y(forPrice: target))
                    )
                )
            }
            let ruleLines: [TradeChartToolRuleLineViewModel] = analysis.displayRules.enumerated().map { idx, text in
                TradeChartToolRuleLineViewModel(
                    id: "r:\(idx)",
                    text: explained(text),
                    isFailedRule: text.hasSuffix(": no")
                )
            }
            return TradeChartToolOverlayViewModel(
                tool: tool,
                title: kind.localizedTitle(using: localizer),
                solidSVGPaths: solidPaths,
                dashedSVGPaths: dashedPaths,
                shadedBox: nil,
                marks: marks,
                ruleLines: ruleLines,
                measurement: nil,
                patternAnalysis: analysis,
                place: place
            )
        }
    }

    private func buildTradeGallery(
        watchlistSnapshot: WatchlistWorkspaceSnapshot,
        isFrozen: Bool
    ) -> TradeGalleryViewModel {
        viewModelBuildCount &+= 1
        let isGalleryActive = (navigation.tradeDisplayMode == .gallery)
        // The symbols and the order of the side bar (`A102`).
        let baseResolved = watchlistSnapshot.resolvedLists(
            heldSymbols: currentHeldUnderlyingSymbols(),
            activeAlertSymbols: currentActiveAlertSymbols()
        )
        let resolvedLists: [WatchlistSet] = baseResolved.map { list in
            guard list.isScanner, let preset = list.scannerPreset else { return list }
            let scanned = (watchlistUIState.scannerRowsByCode[preset.rawValue]?.map(\.symbol))
                ?? market.scan(preset.rawValue).value?.map(\.symbol)
                ?? list.symbols
            return WatchlistSet(
                id: list.id,
                name: list.localizedDisplayName(using: localizer),
                symbols: scanned,
                isAutomatic: false,
                isHidden: list.isHidden,
                scannerCode: list.scannerCode
            )
        }
        let activeList = resolvedLists.first(where: { $0.id == watchlistSnapshot.selectedListId })
            ?? resolvedLists.first
            ?? WatchlistSet(id: WatchlistSet.defaultSelectedId, name: "Mine", symbols: [])

        // The tile that the keys act on has the ring; when the list has no tile of it, none has (A122).
        let marked = markedSymbol ?? navigation.activeSymbol

        let scannerRows = activeList.scannerPreset.flatMap { watchlistUIState.scannerRowsByCode[$0.rawValue] } ?? []
        let symbols = arrangeDisplaySymbols(
            baseSymbols: activeList.symbols,
            listId: activeList.id,
            isScanner: activeList.isScanner,
            sortState: watchlistArrangement.sortByListId[activeList.id] ?? WatchlistSortState(field: .myOrder),
            scannerRowBySymbol: Dictionary(scannerRows.map { ($0.symbol, $0) }, uniquingKeysWith: { first, _ in first })
        )
        let tiles: [TradeGalleryTileViewModel] = symbols.map { sym in
            let isIdx = chartContract(forSymbol: sym)?.kind == .index
            let q = chartQuote(forSymbol: sym)
            let chgPct = q?.changePercent
            let tone = SemanticValueTone.forChange(chgPct, ofSymbol: sym)
            let day = galleryDay(symbol: sym, quote: q)
            let sparkSeries = BarStatistics.sparkline(
                bars: day.bars,
                schedule: chartSchedule(forSymbol: sym)
            )
            let spark = ChartGeometry.spark(
                values: sparkSeries,
                width: 180.0,
                height: 44.0,
                baseline: q?.previousClose
            )
            let pos = effectivePositions.first(where: {
                $0.contract.symbol == sym && $0.contract.kind != .option && $0.quantity != 0
            })
            let posBadge = pos.map { localizer.format("trade.sharesBadge", "\($0.quantity > 0 ? "+" : "")\(KeelFormat.quantity($0.quantity))") }
            let alertCount = alertEngineState.rules.filter {
                $0.isEnabled && $0.subject.underlyingSymbol == sym
            }.count
            return TradeGalleryTileViewModel(
                symbol: sym,
                name: chartName(forSymbol: sym),
                isReadOnlyIndex: isIdx,
                lastText: KeelFormat.price(q?.shownPrice),
                changePercentText: localizer.closeInPlaceOfChange(q) ?? KeelFormat.percent(chgPct, decimals: 2, signed: true),
                tone: tone,
                colorRole: tone.colorRole(riseAndFall: settings.riseAndFall),
                isFrozen: isFrozen || (q?.feedKind.isFrozen == true),
                sparkline: spark,
                heldPositionBadge: posBadge,
                activeAlertCount: alertCount,
                isSelected: sym == marked,
                chartMessage: day.message,
                frozenHelp: standingHelp(q),
                lineTone: chgPct == nil ? day.tone(previousClose: q?.previousClose, symbol: sym) : tone,
                haltedHelp: !isFrozen && isTradingHalted(chartContract(forSymbol: sym)) ? localizer.haltedHelp(sym) : nil
            )
        }

        return TradeGalleryViewModel(
            isActive: isGalleryActive,
            listId: activeList.id,
            listTitle: activeList.localizedDisplayName(using: localizer),
            symbolCountText: explained("\(tiles.count) \(tiles.count == 1 ? "symbol" : "symbols")"),
            footerNote: localizer.string("portfolio.galleryHintPositions"),
            tiles: tiles,
            emptyMessage: tiles.isEmpty ? localizer.string("watchlist.emptyAuto") : nil
        )
    }

    // MARK: A04: gallery and chart tiles, built at once

    /// The gallery of the Trade page from the lists the store holds, without waiting for the list store (`TradeGalleryView`).
    public func tradeGalleryViewModelImmediate() -> TradeGalleryViewModel {
        buildTradeGallery(
            watchlistSnapshot: WatchlistWorkspaceSnapshot(lists: watchlists, selectedListId: selectedWatchlistId),
            isFrozen: !connectionState.isConnected && !replayEngine.isReplaying
        )
    }

    private func galleryRequest(_ contract: Contract) -> ChartSeriesRequest {
        var request = ChartSeriesRequest(
            contract: contract,
            interval: .minute5,
            extendedHours: tradeChartState.showExtendedHours,
            visibleCount: 12,
            schedule: chartSchedule(for: contract)
        )
        request.needsWholeDay = true
        return request
    }

    private func galleryDay(symbol: String, quote: Quote?) -> GalleryDay {
        guard let contract = chartContract(forSymbol: symbol) else { return GalleryDay(bars: [], closeBefore: nil, message: nil) }
        let series = chartSeries(galleryRequest(contract), quote: quote)
        let today = replayEngine.isReplaying ? replayEngine.moment.tradeDate : chartSchedule(forSymbol: symbol).tradeDate(at: clock.now)
        return GalleryDay(
            of: series.bars, closeBefore: series.closeBefore, lacksEnd: series.lacksEnd, today: today, message: chartSeriesMessage(series),
            schedule: chartSchedule(forSymbol: symbol)
        )
    }

    /// The tiles of the gallery that can be seen now; an empty list when the gallery is hidden.
    public func setTradeGalleryVisible(symbols: [String]) {
        var needs: Set<MarketNeed> = []
        for contract in symbols.compactMap(chartContract(forSymbol:)) {
            needs.insert(.quote(contract))
            needs.formUnion(chartSeriesNeeds(galleryRequest(contract)))
        }
        if !symbols.isEmpty, let code = watchlists.first(where: { $0.id == selectedWatchlistId })?.scannerPreset?.rawValue {
            needs.insert(.scan(code))
        }
        market.setNeeds(needs, for: .tradeGallery)
        if !symbols.isEmpty { refreshReplayNeeds() }
    }

    /// The line of the day behind one gallery tile: 5-minute closes and the previous close (`PK.tile`, `KC.mini`).
    public func tradeGalleryTileFrame(symbol: String, width: Double, height: Double) -> ChartFrame {
        let quote = chartQuote(forSymbol: symbol)
        let bars = galleryDay(symbol: symbol, quote: quote).bars
        return ChartGeometry.mini(
            bars: bars,
            box: ChartBox(x: 0.0, y: 0.0, width: width, height: height),
            previousClose: quote?.previousClose,
            decimals: chartPriceDecimals(forSymbol: symbol)
        )
    }

    /// The lines a chart tile draws for `symbol`, worded as on the Trade page's own chart (`chart.js` `lineItems`).
    public func chartTilePriceLines(symbol: String) -> [ChartTilePriceLine] {
        let quote = chartQuote(forSymbol: symbol)
        return buildRawLineDescriptors(symbol: symbol, quote: quote, decimals: chartPriceDecimals(forSymbol: symbol)).map {
            ChartTilePriceLine(
                id: $0.id,
                kind: $0.kind,
                price: $0.price,
                label: $0.label,
                side: $0.side,
                hasBellIcon: $0.hasBellIcon,
                tooltip: tileTooltip($0)
            )
        }
    }

    /// Nothing is dragged on a tile: a line that can be moved on Trade says here what it is, not how to move it (`G07`).
    private func tileTooltip(_ line: RawChartLineDescriptor) -> String {
        guard line.isDraggable else { return line.tooltip }
        guard let rule = alertEngineState.rules.first(where: { $0.id == line.alertId }) else { return line.label }
        return engineText.alertSentence(rule) + (rule.note.isEmpty ? "" : " \u{00B7} \(rule.note)")
    }

    private func applyDraggedPriceToActiveOrderDraft(target: ChartDraggableTagTarget, price: Double) {
        guard let draft = activeOrderDraft, price.isFinite, price > 0.0 else { return }
        let quote = quote(for: draft.contract)
        let rule = priceRule(of: draft.contract)
        let snapped = OrderPriceGrid.snap(price, contract: draft.contract, rule: rule)
        let minTick = OrderPriceGrid.increment(forPrice: snapped, contract: draft.contract, rule: rule)

        let updated = draft.editing { d in
            switch target {
            case .draftLimit:
                d.limitPrice = snapped
                d.rememberedLimitPrice = snapped
            case .draftStop:
                d.stopPrice = snapped
                d.rememberedStopPrice = snapped
            case .draftTrigger:
                d.triggerPrice = snapped
                d.rememberedTriggerPrice = snapped
            case .draftTrailing:
                let lastPx = quote?.last ?? snapped
                let gap = abs(snapped - lastPx)
                guard gap >= minTick, lastPx > 0.0 else { return }
                if d.trailing?.mode == .percent {
                    let pct = max(0.01, ChartGeometry.snap((gap / lastPx) * 100.0, to: 0.01))
                    d.trailing = .percent(pct)
                } else {
                    d.trailing = .amount(OrderPriceGrid.snap(gap, increment: minTick))
                }
                d.initialStop = nil
            case .draftLimitOffset:
                let acct = currentEffectiveAccountFigures(positionRows: [])
                let levels = TicketCalculator.evaluate(d, quote: quote, account: acct, rule: rule, now: clock.now).levels
                let anchor = levels.start ?? snapped
                d.limitOffset = max(0.0, OrderPriceGrid.snap(abs(snapped - anchor), increment: minTick))
            case .draftPriceCap:
                d.priceCap = snapped
            case .draftBracketStop:
                d.bracketStopPrice = snapped
            case .draftBracketTarget:
                d.bracketTargetPrice = snapped
            case .workingOrder, .alert:
                break
            }
        }
        replaceT16ActiveOrderDraft(updated)
    }

    private func formatChartBarTimestamp(of bars: [Bar], at index: Int, symbol: String? = nil) -> String {
        let bar = bars[index]
        let interval = bar.interval
        let now = replayEngine.isReplaying ? replayEngine.moment.timestamp : clock.now
        if interval.isIntraday || (interval.durationSeconds ?? 60) < 60 {
            let resolvedSymbol = symbol ?? navigation.activeSymbol
            let shownClock = localizer.clock
            let day = shownClock.isNewYork
                ? EasternWallTime(date: bar.timestamp).calendarDate
                : shownClock.wallTime(of: bar.timestamp).date
            let yearOfNow = shownClock.isNewYork
                ? EasternWallTime(date: now).calendarDate.year
                : shownClock.wallTime(of: now).date.year
            let dayLabel = CandleDateWords.text(
                for: day, interval: interval, yearOfNow: yearOfNow, localeIdentifier: localizer.language.localeIdentifier
            ) ?? chartDayLabel(day)
            let span = ChartGeometry.spanLabel(
                of: bars,
                at: index,
                interval: interval,
                extendedHours: effectiveChartExtendedHours(forSymbol: resolvedSymbol),
                schedule: chartSchedule(forSymbol: resolvedSymbol),
                clock: shownClock
            )
            if shownClock.isDefault {
                return "\(dayLabel) \u{00B7} \(localizer.format("ticket.when.time", span))"
            }
            return "\(dayLabel) \u{00B7} \(shownClock.withZone(span, isChinese: localizer.isChinese))"
        }
        let wall = EasternWallTime(date: bar.timestamp)
        let day = wall.calendarDate
        return CandleDateWords.text(
            for: day, interval: interval, yearOfNow: EasternWallTime(date: now).calendarDate.year, localeIdentifier: localizer.language.localeIdentifier
        ) ?? chartDayLabel(day)
    }

    func updateChartTransientToolMarker() {
        let hasActiveToolOrPin = (tradeChartState.tagDrag != nil)
            || tradeChartState.instancesById.values.contains {
                $0.activeTool != nil || $0.toolDrawing != nil || $0.pinnedBar != nil
            }
        if hasActiveToolOrPin {
            setActiveTransientTool("trade.chart")
        } else if overlays.activeTransientToolId == "trade.chart" {
            setActiveTransientTool(nil)
        }
    }
}
