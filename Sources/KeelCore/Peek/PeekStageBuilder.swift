import Foundation
import KeelDomain
import KeelStorage

// MARK: - Peek Panel & Stage Shared Value Types (`PANEL.md` v2.3, `r13/panel.js`)

/// All 11 Space Quick Look (`Peek`) preview kinds (`PANEL.md` §3.1–3.2, `PLAN.md` T17).
public enum PeekKind: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    /// Kind 1 (`QK1`): Stock or ETF position (`Portfolio › Positions`).
    case stockPosition = "position"
    /// Kind 2 (`QK2`): Listed option position (`Portfolio › Positions`).
    case optionPosition = "optionpos"
    /// Kind 3 (`QK3`): Stock or ETF symbol (`Watchlist`, `Trade`, `Charts`).
    case symbol = "symbol"
    /// Kind 4 (`QK4`): Working order (`Portfolio › Orders`).
    case workingOrder = "order"
    /// Kind 5 (`QK5`): Execution fill (`Portfolio › Filled`).
    case fill = "fill"
    /// Kind 6 (`QK6`): Today's cancelled/finished order (`Portfolio › Cancelled`).
    case cancelledOrder = "cancelled"
    /// Kind 7 (`Q-P-Contract`): Single option contract (`Option Chain`, `Payoff | Price` toggle).
    case optionContract = "contract"
    /// Kind 8 (`QK8`): Notification entry (`Notifications` page, preserving unread state per `R4`).
    case notification = "notification"
    /// Kind 9 (`Q-P-Day`): Past/replayed trading day P&L curve (`Portfolio › Filled` Gallery day tile).
    case tradingDay = "day"
    /// Kind 10 (`QK10`): Read-only US market index (`Market Strip`: `SPX`, `NDX`, `RUT`, `VIX`).
    case index = "index"
    /// Kind 11 (`QK11`): Two or more positions multi-selected together (`Portfolio › Positions` List).
    case severalPositions = "several"
    /// Kind 12 (`A164`): Price, indicator, position, option, event, or account alert (`Bell › Alerts`, `Trade › Activity`, chart line).
    case alert = "alert"

    public var id: String { rawValue }
}

/// Tab identifier in the Peek panel (`Overview`, `Book`, `News`, `Details`; `PANEL.md` §2 region 3).
public enum PeekTabId: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case overview
    case book
    case news
    case details

    public var id: String { rawValue }

    public func localizedTitle(using localizer: Localizer) -> String {
        switch self {
        case .overview: return localizer.string("peek.tab.overview")
        case .book: return localizer.string("peek.tab.book")
        case .news: return localizer.string("peek.tab.news")
        case .details: return localizer.string("peek.tab.details")
        }
    }
}

/// Price-series range selector in the Peek tab row (`1D · 5D · 1M · 1Y`, `PANEL.md` §2 region 3 & §W.4).
public enum PeekChartRange: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case oneDay = "1D"
    case fiveDays = "5D"
    case oneMonth = "1M"
    case oneYear = "1Y"

    public var id: String { rawValue }

    public var barInterval: BarInterval {
        switch self {
        case .oneDay: return .minute5
        case .fiveDays: return .minute30
        case .oneMonth, .oneYear: return .day1
        }
    }

    public var chartMode: ChartMode {
        switch self {
        case .oneMonth: return .candles
        case .oneDay, .fiveDays, .oneYear: return .line
        }
    }

    public var isDailyBars: Bool {
        switch self {
        case .oneMonth, .oneYear: return true
        case .oneDay, .fiveDays: return false
        }
    }

    public func tooltip(using localizer: Localizer) -> String {
        switch self {
        case .oneDay: return localizer.string("peek.range.1dTip")
        case .fiveDays: return localizer.string("peek.range.5dTip")
        case .oneMonth: return localizer.string("peek.range.1mTip")
        case .oneYear: return localizer.string("peek.range.1yTip")
        }
    }
}

/// Right-side segmented picture switch for Kind 7 (`Option Contract`: `Payoff | Price`, `PANEL.md` §3.2 row 7 & §W.4).
public enum PeekContractPictureMode: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case payoff
    case price

    public var id: String { rawValue }

    public func localizedTitle(using localizer: Localizer) -> String {
        switch self {
        case .payoff: return localizer.string("peek.picture.payoff")
        case .price: return localizer.string("peek.picture.price")
        }
    }

    public func tooltip(using localizer: Localizer) -> String {
        switch self {
        case .payoff: return localizer.string("peek.picture.payoffTip")
        case .price: return localizer.string("peek.picture.priceTip")
        }
    }
}

/// Semantic tone for Peek panel glyphs, answer lines, pills, chips, fact values, and markers (`PANEL.md` §2).
public enum PeekSemanticTone: String, Sendable, Hashable, Codable, CaseIterable {
    case plain
    case muted
    case up
    case down
    case warn
    case accent

    public static func directional(_ value: Double, inverse: Bool = false) -> PeekSemanticTone {
        guard value.isFinite, abs(value) >= 0.000_05 else { return .plain }
        let nonNegative = value >= 0.0
        let favorable = inverse ? !nonNegative : nonNegative
        return favorable ? .up : .down
    }

    public func colorRole(riseAndFall: RiseAndFallColorChoice) -> SemanticColorRole {
        switch self {
        case .plain, .muted, .accent:
            return .neutral
        case .warn:
            return .amber
        case .up:
            return riseAndFall.isSwapped ? .red : .green
        case .down:
            return riseAndFall.isSwapped ? .green : .red
        }
    }
}

/// Distinguishable non-gain/loss line style for multi-series and payoff plots (`qp-ln1`, `qp-ln2`, `qp-ln3`, `qp-pf-gain`, `qp-pf-loss`, `qx-gap`; `PANEL.md` §W.4).
public enum PeekPlotLineStyle: String, Sendable, Hashable, Codable, CaseIterable {
    /// Solid accent line (`qp-ln1`).
    case line1 = "qp-ln1"
    /// Dashed primary-ink line (`qp-ln2`).
    case line2 = "qp-ln2"
    /// Dotted muted line (`qp-ln3`).
    case line3 = "qp-ln3"
    /// Closed payoff profit area fill (`qp-pf-gain`).
    case payoffGain = "qp-pf-gain"
    /// Closed payoff loss area fill (`qp-pf-loss`).
    case payoffLoss = "qp-pf-loss"
    /// Rejected-stop vertical gap bracket (`qx-gap`, Kind 8).
    case rejectedStopGapBracket = "qx-gap"

    public static let multiSeriesPalette: [PeekPlotLineStyle] = [.line1, .line2, .line3]
}

/// Tooltip horizontal anchor alignment preventing edge clipping (`QP.place`, `PANEL.md` §W.6).
public enum PeekTooltipAlignment: String, Sendable, Hashable, Codable {
    case leading = "qp-tl"
    case center = ""
    case trailing = "qp-tr"
}

/// Shared geometry for the round panel close button and the head strip that holds it
/// (`design/docs/LIQUID-GLASS-RULES.md`, section 0: 14 pt glass circle at 19/19 in a 52 pt head).
public enum KeelPanelHeadMetrics: Sendable {
    public static let closeDiscSize: Double = 14.0
    public static let closeEdgeInset: Double = 19.0
    public static let headHeight: Double = closeEdgeInset * 2.0 + closeDiscSize
}

/// Exact coordinate & height constants of the 520 pt Peek panel (`PANEL.md` §2 & §W.4 `QP.G`).
public enum PeekPanelMetrics: Sendable {
    public static let panelWidth: Double = 560.0
    public static let dockedGutter: Double = 14.0
    public static let contentInsetX: Double = 16.0
    public static let contentWidth: Double = 528.0
    public static let titleBarHeight: Double = KeelPanelHeadMetrics.headHeight
    public static let headHeight: Double = 98.0
    public static let tabRowHeight: Double = 38.0
    public static let bodyHeight: Double = 340.0
    public static let commandBarHeight: Double = 52.0
    public static let footHeight: Double = 30.0
    public static let referenceHeightWithFoot: Double =
        titleBarHeight + headHeight + tabRowHeight + bodyHeight + commandBarHeight + footHeight
    public static let referenceHeightWithoutFoot: Double =
        titleBarHeight + headHeight + tabRowHeight + bodyHeight + commandBarHeight
    public static let maxPanelHeight: Double = referenceHeightWithFoot + 18.0

    // Answer-line pixel width budgets (`PANEL.md` §W.5)
    public static let answerWidthBudgetBesideQuote: Double = 404.0
    public static let answerWidthBudgetFullWidth: Double = 528.0
    public static let answerWidthBudgetBesideStockSide: Double = 351.0
    public static let answerWidthBudgetBesideIndexSide: Double = 302.0

    /// Stage coordinate metrics (`528 × 232`, `plot` `320 × 178` at `y = 26..204`, `24 pt` leaders `320..344`, rail `350..528`).
    public static let stageGeometry = PeekStageGeometry(
        stageWidth: 528.0,
        stageHeight: 232.0,
        plot: ChartBox(x: 0.0, y: 26.0, width: 320.0, height: 178.0),
        leaderWidth: 24.0,
        railTextGapFromKnot: 6.0,
        railMinTop: 2.0,
        railBottomMargin: 2.0,
        twoLineEntryHeight: 31.0,
        threeLineEntryHeight: 46.0,
        minEntryGap: 5.0,
        minEntryPitch: 36.0,
        knotOffsetFromEntryTop: 8.5,
        maxLine1Characters: 22,
        maxDetailLineCharacters: 24
    )

    public static let wellMinX: Double = -8.0
    public static let wellWidth: Double = 544.0
    public static let wellHeight: Double = 232.0
    public static let wellCornerRadius: Double = 12.0
    public static let sessionNameTopY: Double = 7.0
    public static let timeAxisLabelY: Double = 210.0
}

// MARK: - Unified Moment Clock (`QP.clock`, `PANEL.md` §W.12)

/// Single moment snapshot read consistently by every Peek kind so the head, rail, chart, distances, and book never disagree (`QP.clock`).
public struct PeekClockSnapshot: Sendable, Hashable {
    public let isLive: Bool
    /// The trade date on screen: the running one, or the one that is replayed.
    public let tradeDate: TradeDate
    /// The Eastern calendar date and minute of this moment.
    public let calendarDate: TradeDate
    public let calendarMinuteET: Int
    public let timestamp: Date
    public let session: SessionKind
    public let sessionLabel: String
    public let sessionStatusText: String
    public let formattedTime: String
    public let schedule: SessionSchedule
    /// Active display clock carried into Peek stage charts (`A162`).
    public let shownClock: ShownClock

    public init(
        replayMoment: ReplayMoment?,
        now: Date,
        schedule: SessionSchedule = .usEquities,
        shownClock: ShownClock = .default
    ) {
        let replayed = (replayMoment?.isLive == false) ? replayMoment : nil
        let moment = replayed?.timestamp ?? now
        let wall = EasternWallTime(date: moment)
        self.isLive = replayed == nil
        self.timestamp = moment
        self.tradeDate = replayed?.tradeDate ?? schedule.tradeDate(at: moment)
        self.calendarDate = wall.calendarDate
        self.calendarMinuteET = wall.minuteOfDay
        self.schedule = schedule
        self.shownClock = shownClock
        let resolvedSession = schedule.session(at: moment)
        self.session = resolvedSession
        self.sessionLabel = Self.displayLabel(for: resolvedSession)
        self.sessionStatusText = PhraseBook().toolbarSessionStatus(schedule: schedule, at: moment)
        // The end of a replayed day is called 8:00 PM here as on the time line.
        self.formattedTime = KeelFormat.timeOfDay(minute: replayed?.calendarMinuteET ?? wall.minuteOfDay)
    }

    public static func displayLabel(for session: SessionKind) -> String {
        switch session {
        case .weekend: return "Weekend"
        case .early: return "Early"
        case .overnight: return "Overnight"
        case .pre: return "Pre-market"
        case .regular: return "Regular"
        case .after: return "After-hours"
        case .closed: return "Closed"
        }
    }

    /// The minute the Regular session of `date` ends: 4:00 PM, or 1:00 PM on a half day.
    func closeMinuteET(on date: TradeDate) -> Int {
        schedule.regularCloseMinute(on: date) ?? 960
    }

    /// The Regular session of `date`: `"9:30 AM to 4:00 PM ET"`, or to 1:00 PM on a half day.
    func regularHoursText(on date: TradeDate) -> String {
        let opening = schedule.regularOpenMinute(on: date) ?? schedule.defaultRegularOpenMinute
        return "\(KeelFormat.timeOfDay(minute: opening)) to \(KeelFormat.timeOfDay(minute: closeMinuteET(on: date))) ET"
    }

    /// `"Today"` for the calendar date of this moment, else what `label` says.
    func dayWord(_ date: TradeDate, else label: (TradeDate) -> String) -> String {
        date == calendarDate ? "Today" : label(date)
    }
}

// MARK: - Stage Input & Output Models (`PANEL.md` §2 region 4a & §W.4)

/// Moment anchor (Eastern calendar date and minute) for stage spans and markers.
public struct PeekStageMoment: Sendable, Hashable, Codable, Comparable {
    public let date: TradeDate
    public let minuteET: Int

    public init(date: TradeDate, minuteET: Int) {
        self.date = date
        self.minuteET = minuteET
    }

    public init(timestamp: Date) {
        let wall = EasternWallTime(date: timestamp)
        self.date = wall.calendarDate
        self.minuteET = wall.minuteOfDay
    }

    public static func < (lhs: PeekStageMoment, rhs: PeekStageMoment) -> Bool {
        lhs.date == rhs.date ? lhs.minuteET < rhs.minuteET : lhs.date < rhs.date
    }
}

/// Active time span during which a level line was working (such as a cancelled or working order; `PANEL.md` §W.4 `span`).
public struct PeekLevelTimeSpan: Sendable, Hashable, Codable {
    public let from: PeekStageMoment
    public let to: PeekStageMoment?

    public init(from: PeekStageMoment, to: PeekStageMoment? = nil) {
        self.from = from
        self.to = to
    }
}

/// Input level descriptor for `PeekStageBuilder` (`QP.stage` `o.levels`).
public struct PeekStageLevelSpec: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let price: Double
    public let priceText: String
    public let tone: PeekRailTone
    public let label: String
    public let line2: String
    public let line3: String?
    public let line3Tone: PeekRailTone?
    public let iconName: String?
    public let span: PeekLevelTimeSpan?
    public let legendSwatch: PeekPlotLineStyle?
    public let fromEndOfSwatchLine: Bool
    public let isCoincidentPair: Bool

    public init(
        id: String,
        price: Double,
        priceText: String? = nil,
        tone: PeekRailTone = .plain,
        label: String,
        line2: String = "",
        line3: String? = nil,
        line3Tone: PeekRailTone? = nil,
        iconName: String? = nil,
        span: PeekLevelTimeSpan? = nil,
        legendSwatch: PeekPlotLineStyle? = nil,
        fromEndOfSwatchLine: Bool = false,
        isCoincidentPair: Bool = false
    ) {
        self.id = id
        self.price = price
        self.priceText = priceText ?? KeelFormat.price(price)
        self.tone = tone
        self.label = label
        self.line2 = line2
        let trimmedL3 = line3?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.line3 = (trimmedL3?.isEmpty == false) ? trimmedL3 : nil
        self.line3Tone = line3Tone
        self.iconName = iconName
        self.span = span
        self.legendSwatch = legendSwatch
        self.fromEndOfSwatchLine = fromEndOfSwatchLine
        self.isCoincidentPair = isCoincidentPair
    }
}

/// Input marker descriptor for `PeekStageBuilder` (`QP.stage` `o.markers`).
public struct PeekStageMarkerSpec: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let moment: PeekStageMoment?
    public let explicitX: Double?
    public let price: Double
    public let tone: PeekSemanticTone
    public let label: String
    public let dayLabel: String?

    public init(
        id: String,
        moment: PeekStageMoment? = nil,
        explicitX: Double? = nil,
        price: Double,
        tone: PeekSemanticTone = .plain,
        label: String,
        dayLabel: String? = nil
    ) {
        self.id = id
        self.moment = moment
        self.explicitX = explicitX
        self.price = price
        self.tone = tone
        self.label = label
        self.dayLabel = dayLabel
    }
}

/// Input vertical line descriptor for non-time-series stages (`QP.stage` `o.vlines`, e.g. Kind 7 Strike, Breakeven, Today).
public struct PeekStageVerticalLineSpec: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let x: Double
    public let tone: PeekRailTone
    public let label: String

    public init(id: String, x: Double, tone: PeekRailTone = .plain, label: String) {
        self.id = id
        self.x = x
        self.tone = tone
        self.label = label
    }
}

/// Extra bar series overlaid on one shared scale (`QP.stage` `o.lines`, Kind 11).
public struct PeekStageOverlaySeriesSpec: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let bars: [Bar]
    public let style: PeekPlotLineStyle

    public init(id: String, bars: [Bar], style: PeekPlotLineStyle) {
        self.id = id
        self.bars = bars
        self.style = style
    }
}

/// Arbitrary custom path drawn inside the stage well (`QP.stage` `o.paths`, Kind 7 payoff, Kind 8 gap bracket, Kind 9 day P&L curve).
public struct PeekStageCustomPath: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let path: String
    public let style: PeekPlotLineStyle

    public init(id: String, path: String, style: PeekPlotLineStyle) {
        self.id = id
        self.path = path
        self.style = style
    }
}

/// Shaded non-regular session band on the stage plot (`qp-band`).
public struct PeekStageBandViewModel: Sendable, Hashable, Codable {
    public let session: SessionKind
    public let x: Double
    public let width: Double
    public let height: Double
}

/// Session name or narrow-band tick at the top of a `1D` stage (`qp-bn` / `qp-tick`, `y = 7`).
public struct PeekStageSessionHeaderMark: Sendable, Hashable, Codable {
    public let x: Double
    public internal(set) var label: String
    public internal(set) var tooltip: String
    public let isFullNameVisible: Bool
}

/// X-axis label under the stage plot (`qp-xl`, `y = 210`).
public struct PeekStageXAxisLabel: Sendable, Hashable, Codable {
    public let x: Double
    public internal(set) var label: String
}

/// Placed horizontal level line, optional ghost continuation, 24 pt Bezier leader, and knot (`qp-lv`, `qp-lead`, `qp-knot`).
public struct PeekStagePlacedLevel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let tone: PeekRailTone
    public let lineY: Double
    public let activeStartX: Double?
    public let activeEndX: Double?
    public let linePath: String
    public let ghostPath: String
    public let leaderPath: String
    public let knotX: Double
    public let knotY: Double
    public let swatchStyle: PeekPlotLineStyle?
    public let isCoincidentPair: Bool
}

/// Placed right-hand rail entry (`qp-re`, `x = 350..488`, guaranteed `>= 36 pt` pitch, `>= 51 pt` after 3-line entries).
public struct PeekRailEntryViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let rank: Int
    public let tone: PeekRailTone
    public let isLastTag: Bool
    public let top: Double
    public let height: Double
    public let bottom: Double
    public let lineY: Double
    public let knotX: Double
    public let knotY: Double
    public let leaderWidth: Double
    public let leaderPath: String
    public internal(set) var label: String
    public internal(set) var priceText: String
    public internal(set) var line2: String
    public internal(set) var line3: String?
    public let line3Tone: PeekRailTone?
    public let iconName: String?
    public let swatchStyle: PeekPlotLineStyle?
    public let exceedsCharacterBudget: Bool
}

/// Placed dot-and-ring marker with de-collided axis tag and straight or bent dotted stem (`qp-mk`, `qp-mkr`, `qp-mks`, `qp-ml`).
public struct PeekStagePlacedMarker: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let x: Double
    public let y: Double
    public let tone: PeekSemanticTone
    public internal(set) var label: String
    public let tagCenterX: Double
    public let tagY: Double
    public let tagWidth: Double
    public let hasBentStem: Bool
    public let stemPath: String
}

/// Placed dashed vertical line with de-collided top label and elbow when displaced (`qp-vl`, `qp-vlab`).
public struct PeekStagePlacedVerticalLine: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let lineX: Double
    public let labelCenterX: Double
    public let labelWidth: Double
    public let tone: PeekRailTone
    public internal(set) var label: String
    public let hasElbow: Bool
    public let path: String
}

/// Kind 6 (`cancelledOrder`) start-fade and end-cap marks showing unknown placement start and exact cancellation drop (`cancelled-marks.html`).
public struct PeekCancelledSpanMarks: Sendable, Hashable, Codable {
    public let showStartFade: Bool
    public let startPanelX: Double
    public let lineY: Double
    public let fadeWidth: Double
    public internal(set) var startTooltip: String
    public let showEndCap: Bool
    public let endStageX: Double
    public let dropPath: String
    public let capPath: String
    public let tone: PeekRailTone
}

/// Complete, framework-free presentation model for the `488 × 232` (`320 × 178` plot + `24 pt` leaders + `138 pt` rail) Peek stage (`PANEL.md` §2 region 4a & §W.4).
public struct PeekStageViewModel: Sendable, Hashable, Codable {
    public let geometry: PeekStageGeometry
    public let plotBox: ChartBox
    public let isLineSeries: Bool
    public let isCandleSeries: Bool
    public let isCustomNonPricePlot: Bool
    public let isPastTradeDate: Bool
    public let linePath: String
    public let areaPath: String
    public let upBodyPath: String
    public let downBodyPath: String
    public let upWickPath: String
    public let downWickPath: String
    public let bands: [PeekStageBandViewModel]
    public internal(set) var sessionHeaders: [PeekStageSessionHeaderMark]
    public let separatorPaths: [String]
    public let gridPaths: [String]
    public internal(set) var xLabels: [PeekStageXAxisLabel]
    public let levels: [PeekStagePlacedLevel]
    public internal(set) var rail: [PeekRailEntryViewModel]
    public let isRailCapacityExceeded: Bool
    public internal(set) var markers: [PeekStagePlacedMarker]
    public internal(set) var verticalLines: [PeekStagePlacedVerticalLine]
    public let customPaths: [PeekStageCustomPath]
    public let hasNowDot: Bool
    public let nowX: Double
    public let nowY: Double
    public let frame: ChartFrame?
    public internal(set) var cancelledSpanMarks: PeekCancelledSpanMarks?
    /// What stands in the frame when there is nothing to draw: the history is on its way, was refused, or does not exist.
    public internal(set) var statusText: String?
    /// True when `xLabels` were already formatted in the user's `ShownClock` (`A162`) so `PeekWording` localizes dates only.
    public var hasClockFormattedXLabels: Bool = false

    /// Verifies the `PANEL.md` W.4 / R11 minimum `36 pt` (`51 pt` after 3-line entries) top-to-top pitch across all rail entries.
    public var minimumObservedRailPitch: Double? {
        guard rail.count >= 2 else { return nil }
        var minPitch = Double.greatestFiniteMagnitude
        for idx in 1..<rail.count {
            minPitch = min(minPitch, rail[idx].top - rail[idx - 1].top)
        }
        return minPitch
    }
}

// MARK: - Facts, Details Groups, Coverage Bar, Book, & News View Models (`PANEL.md` §W.6–W.8)

/// Discriminated payload of one `QP.F` fact row (`panel-fact.html`).
public enum PeekFactRowKind: Sendable, Hashable, Codable {
    case text(value: String, tone: PeekSemanticTone, colorRole: SemanticColorRole, note: String?, mark: String?)
    case range(lowText: String, highText: String, dotPercent: Double, tickPercent: Double?)
    case meter(valueText: String, fillPercent: Double)
    case chip(text: String, tone: PeekSemanticTone, iconName: String)
    case twoLine(value: String, subtitle: String, tone: PeekSemanticTone, colorRole: SemanticColorRole)
    case sentence(text: String, tone: PeekSemanticTone)
}

/// One fact cell in Overview's 2-column fact grid or a Details group (`QP.F` + `QP.place`).
public struct PeekFactRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public internal(set) var label: String
    public let hasLabel: Bool
    public internal(set) var kind: PeekFactRowKind
    public let isWide: Bool
    public let isTall: Bool
    public internal(set) var tooltip: String?
    public let tooltipAlignment: PeekTooltipAlignment
    /// The value is in the user's language already, or it is somebody's own words: it is not written anew.
    var isValueWorded = false

    public init(
        id: String,
        label: String,
        kind: PeekFactRowKind,
        isWide: Bool = false,
        isTall: Bool = false,
        tooltip: String? = nil,
        tooltipAlignment: PeekTooltipAlignment = .center
    ) {
        self.id = id
        self.label = label
        self.hasLabel = !label.isEmpty
        self.kind = kind
        self.isWide = isWide
        self.isTall = isTall
        let trimmedTip = tooltip?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.tooltip = (trimmedTip?.isEmpty == false) ? trimmedTip : nil
        self.tooltipAlignment = tooltipAlignment
    }
}

/// Segment of the 488 pt trading-hours coverage bar (`QP.coverage`, `HOURS-SPEC.md` §2).
public struct PeekCoverageSegmentViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let session: SessionKind
    public let leftPercent: Double
    public let widthPercent: Double
    public let isCovered: Bool
    public internal(set) var tooltip: String
    public let tooltipAlignment: PeekTooltipAlignment
}

/// De-collided tick label beneath a `PeekCoverageBarViewModel` (`"8 PM"`, `"4 AM"`, `"9:30"`, `"4 PM"`, `"8 PM"`; `"9 PM"` omitted at `488 pt`).
public struct PeekCoverageTickViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let leftPercent: Double
    public internal(set) var label: String
    public let isFirst: Bool
    public let isLast: Bool
}

/// Read-only order trading-hours coverage bar in `Details` (`QP.coverage`, `PANEL.md` §W.8).
public struct PeekCoverageBarViewModel: Sendable, Hashable, Codable {
    public let choice: TradingHoursChoice
    public internal(set) var segments: [PeekCoverageSegmentViewModel]
    public internal(set) var ticks: [PeekCoverageTickViewModel]
    public let nowPercent: Double?
    public internal(set) var nowTooltip: String?
    public let domainBar: CoverageBar?
}

/// Group inside the `Details` tab (`QP.group(title, rows, note, { cov })`, `panel-details.html`).
public struct PeekDetailGroupViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public internal(set) var title: String
    public internal(set) var trailingNote: String?
    public internal(set) var coverageBar: PeekCoverageBarViewModel?
    public internal(set) var rows: [PeekFactRowViewModel]
    /// The rounds of the diluted cost, in the user's language already. The group has no rows then.
    public internal(set) var dilutedCost: DilutedCostViewModel?

    public init(
        id: String,
        title: String,
        trailingNote: String? = nil,
        coverageBar: PeekCoverageBarViewModel? = nil,
        rows: [PeekFactRowViewModel]
    ) {
        self.id = id
        self.title = title
        let trimmed = trailingNote?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.trailingNote = (trimmed?.isEmpty == false) ? trimmed : nil
        self.coverageBar = coverageBar
        self.rows = PeekStageBuilder.placeFactTooltips(rows)
    }

    init(_ cost: DilutedCostViewModel) {
        self.init(id: "g-diluted", title: cost.groupTitle, trailingNote: cost.since, rows: [])
        dilutedCost = cost
    }
}

/// Single row of the 8-level-per-side Peek `Book` depth ladder (`QP.book`).
public struct PeekBookLevelRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let venue: String
    public let priceText: String
    public let sizeText: String
    public let barWidthPercent: Int
}

/// Single row of Peek's 15-row Time & Sales tape (`QP.book`).
public struct PeekBookPrintRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let timeText: String
    public let priceText: String
    public let sizeText: String
    public let venue: String
    public internal(set) var sideAtText: String
    /// Instead of a print: from when to when the prints are missing (`A116`).
    public internal(set) var gapText: String?
}

/// Presentation model for the `Book` tab of Kinds 1 and 3 (`QP.book`, `booknews.html`).
public struct PeekBookTabViewModel: Sendable, Hashable, Codable {
    public internal(set) var sourceCaption: String
    public internal(set) var note: String?
    public let isLiveOnlyReplayPlaceholder: Bool
    public internal(set) var spreadSummary: String
    public let asks: [PeekBookLevelRowViewModel]
    public let bids: [PeekBookLevelRowViewModel]
    public internal(set) var prints: [PeekBookPrintRowViewModel]
    /// What the tape says when it shows no trade: none has come yet, or IB refused it.
    public let printsNote: String?
}

/// Single headline row in the `News` tab of Kinds 1 and 3 (`QP.news`, `booknews.html`).
public struct PeekNewsItemViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let articleId: String
    public let providerCode: String
    public let headline: String
    public internal(set) var tagText: String
    public let mentionsSymbol: Bool
    public internal(set) var metaText: String
    public let isRead: Bool

    public init(
        id: String,
        articleId: String? = nil,
        providerCode: String = "",
        headline: String,
        tagText: String,
        mentionsSymbol: Bool,
        metaText: String,
        isRead: Bool = false
    ) {
        self.id = id
        self.articleId = articleId ?? id
        self.providerCode = providerCode
        self.headline = headline
        self.tagText = tagText
        self.mentionsSymbol = mentionsSymbol
        self.metaText = metaText
        self.isRead = isRead
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedId = try c.decode(String.self, forKey: .id)
        id = decodedId
        articleId = try c.decodeIfPresent(String.self, forKey: .articleId) ?? decodedId
        providerCode = try c.decodeIfPresent(String.self, forKey: .providerCode) ?? ""
        headline = try c.decode(String.self, forKey: .headline)
        tagText = try c.decode(String.self, forKey: .tagText)
        mentionsSymbol = try c.decode(Bool.self, forKey: .mentionsSymbol)
        metaText = try c.decode(String.self, forKey: .metaText)
        isRead = try c.decodeIfPresent(Bool.self, forKey: .isRead) ?? false
    }
}

// MARK: - PeekStageBuilder (`QP` Pure Geometry, Stage, Coverage, Facts, Book & News Engine)

/// Framework-free builder implementing `r13/panel.js` (`QP.stage`, `QP.coverage`, `QP.F`, `QP.place`, `QP.book`, `QP.news`, `QP.away`, `QP.textW`).
public enum PeekStageBuilder: Sendable {
    @inline(__always)
    public static func round1(_ value: Double) -> Double {
        ((value * 10.0).rounded()) / 10.0
    }

    /// Formats a stage SVG coordinate without trailing `.0` (`184.0 -> "184"`, `184.3 -> "184.3"`).
    public static func svgNumber(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        let rounded = round1(value)
        guard abs(rounded) < 1e12 else { return String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), rounded) }
        let tenths = Int((abs(rounded) * 10).rounded())
        let text = tenths % 10 == 0 ? String(tenths / 10) : "\(tenths / 10).\(tenths % 10)"
        return rounded < 0 && tenths > 0 ? "-" + text : text
    }

    /// Formats relative distance from `referencePrice` (`QP.away(190.00, 184.35)` -> `"3.1% above"`).
    public static func awayText(price: Double, from referencePrice: Double) -> String {
        guard referencePrice.isFinite, abs(referencePrice) > 1e-9, price.isFinite else {
            return KeelFormat.emDash
        }
        let deltaPct = ((price - referencePrice) / referencePrice) * 100.0
        let mag = String(format: "%.1f", abs(deltaPct))
        return "\(mag)% \(deltaPct >= 0.0 ? "above" : "below")"
    }

    /// Normalized `[0, 100]` dot/tick percentage along `[low, high]` (`QP.pctOf`).
    public static func rangePercent(low: Double, high: Double, value: Double) -> Double {
        round1(ChartGeometry.rangePosition(low: low, high: high, value: value) * 100.0)
    }

    /// Percentage of a usual whole trading day's average volume (`QP.usualPct`, `"94% of a usual day"`).
    public static func usualVolumePercent(volume: Int?, averageVolume: Int?) -> Int? {
        guard let volume, let averageVolume, averageVolume > 0 else { return nil }
        // The first shares of a day are no "0%".
        let percent = Int(((Double(volume) / Double(averageVolume)) * 100.0).rounded())
        return percent == 0 ? nil : percent
    }

    /// Applies non-breaking spaces inside clock/span expressions and inside parenthetical time ranges (`QP.nb`, `A198`).
    public static func nonBreakingClockAndParens(_ text: String) -> String {
        var out = Localizer.nonBreakingClock(text)
        var result = ""
        var insideParens = false
        for ch in out {
            if ch == "(" {
                insideParens = true
                result.append(ch)
            } else if ch == ")" {
                insideParens = false
                result.append(ch)
            } else if ch == " " && insideParens {
                result.append("\u{00A0}")
            } else {
                result.append(ch)
            }
        }
        out = result
        return out
    }

    private static func isFullWidthScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x2E80...0x2EFF, 0x3000...0x303F, 0x3040...0x30FF, 0x3400...0x4DBF,
             0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF:
            return true
        default:
            return false
        }
    }

    /// True when `text` is a figure, price, quantity, percentage, ratio, or dash that should be set in Menlo
    /// rather than the system font (which is used for words, Greek letters such as `Θ`/`Δ`, venues, sessions, and sentences).
    public static func isFigureText(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if trimmed == KeelFormat.emDash || trimmed == "-" || trimmed == "\u{2212}" { return true }
        var hasDigit = false
        var prevWasDigit = false
        for scalar in trimmed.unicodeScalars {
            if isFullWidthScalar(scalar) { return false }
            if scalar >= "0" && scalar <= "9" {
                hasDigit = true
                prevWasDigit = true
                continue
            }
            if (scalar >= "A" && scalar <= "Z") || (scalar >= "a" && scalar <= "z") {
                // Allow a single compact magnitude/multiplier suffix right after a digit (e.g. `171.81M`, `804.8K`, `1.97x`).
                if prevWasDigit && (scalar == "K" || scalar == "M" || scalar == "B" || scalar == "T" || scalar == "x" || scalar == "X") {
                    prevWasDigit = false
                    continue
                }
                return false
            }
            // Any other alphabetic letter (including Greek `Θ`, `Δ`, `σ`) belongs in the system font, not Menlo.
            if scalar.properties.isAlphabetic { return false }
            prevWasDigit = false
        }
        return hasDigit
    }

    /// True when the Preview head's main answer carries figures or an order price (`+4,746.00`, `184.11`, `Sold 50 @ 222.80`),
    /// as opposed to a pure word status such as `Rejected`.
    public static func isNumericAnswer(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if trimmed == KeelFormat.emDash { return true }
        return trimmed.unicodeScalars.contains { $0 >= "0" && $0 <= "9" }
    }

    /// Measured system-font width in points for Latin and CJK text at `size` (`KeelTypography.systemFont`).
    public static func measuredSystemTextWidth(_ text: String, size: Double = 11.0, bold: Bool = false) -> Double {
        let scale = size / 11.0
        let weightFactor = bold ? 1.03 : 1.0
        var total = 0.0
        for scalar in text.unicodeScalars {
            if isFullWidthScalar(scalar) {
                total += size
            } else {
                total += HorizontalAxisTag.estimatedWidth(for: String(scalar), horizontalPadding: 0.0) * scale * weightFactor
            }
        }
        return total
    }

    /// Measured Menlo figure-font width in points at `size` (`KeelTypography.figures`).
    /// Menlo monospace glyphs have an exact advance of `1233 / 2048 ≈ 0.60205 * size`; CJK fallback glyphs are `~1.0 * size`.
    public static func measuredFiguresWidth(_ text: String, size: Double, bold: Bool = false) -> Double {
        _ = bold
        let monoAdvance = 0.60205078125 * size
        var total = 0.0
        for scalar in text.unicodeScalars {
            if isFullWidthScalar(scalar) {
                total += size
            } else if scalar == "\u{25B2}" || scalar == "\u{25BC}" {
                total += 0.90 * size
            } else {
                total += monoAdvance
            }
        }
        return total
    }

    /// Measured 11 pt SF Pro Text width in points (`QP.textW(text, bold)`).
    public static func measuredTagTextWidth(_ text: String, bold: Bool = false) -> Double {
        measuredSystemTextWidth(text, size: 11.0, bold: bold)
    }

    /// The decimals of a price, as everywhere in Keel.
    public static func priceDecimals(forPrice price: Double?) -> Int { KeelFormat.priceDecimals(price) }

    /// A share of one as a percentage with one decimal (`"38.0%"`), `—` when it is not known.
    static func percentText(_ ratio: Double?) -> String {
        guard let ratio, ratio.isFinite else { return KeelFormat.emDash }
        return "\(String(format: "%.1f", ratio * 100.0))%"
    }

    /// A share of the account that is a percentage already, `—` when it is not known.
    static func shareText(_ percent: Double) -> String {
        percent.isFinite ? "\(KeelFormat.decimal(percent, decimals: 1))%" : KeelFormat.emDash
    }

    /// A change with its arrow (`"▲ +1.20"`), `—` when it is not known.
    static func changeText(_ change: Double, decimals: Int) -> String {
        guard change.isFinite else { return KeelFormat.emDash }
        return "\(change >= 0 ? "\u{25B2}" : "\u{25BC}") \(KeelFormat.signed(change, decimals: KeelFormat.decimals(of: change, upTo: decimals)))"
    }

    /// Arrow, change and percent of a quote, `—` when there is none.
    static func changeText(_ quote: Quote, decimals: Int) -> String {
        guard let change = quote.change, let percent = quote.changePercent else { return KeelFormat.emDash }
        return "\(changeText(change, decimals: decimals)) \(KeelFormat.percent(percent, decimals: 2))"
    }

    /// Last price, arrow and change of another symbol in one line, `—` for what is not known.
    static func priceAndChange(_ quote: Quote, decimals: Int) -> String {
        guard let last = quote.last else { return KeelFormat.emDash }
        guard let change = quote.change, let percent = quote.changePercent else {
            return KeelFormat.price(last, upTo: decimals)
        }
        let arrow = change >= 0 ? "\u{25B2}" : "\u{25BC}"
        return "\(KeelFormat.price(last, upTo: decimals))  \(arrow) \(KeelFormat.percent(percent, decimals: 2))"
    }

    /// The next dividend out of IB's facts; `—` as long as they have not arrived.
    static func dividendText(_ instrument: PeekInstrument?, _ phrases: TradingPhrases) -> String {
        guard let instrument else { return KeelFormat.emDash }
        guard let dividend = instrument.dividend else {
            // IBKR has not said anything yet: a dash. "No dividend" is its own word (`A92`).
            return instrument.expectsNoDividend ? "No dividend" : KeelFormat.emDash
        }
        return phrases.localizer.format(
            "peek.fact.w.dividendOn", KeelFormat.decimal(dividend.nextAmount, decimals: 2), phrases.dayText(dividend.nextExDate)
        )
    }

    /// The date a bar stands for: daily bars carry it in their own time.
    static func calendarDate(of bar: Bar) -> TradeDate {
        EasternWallTime(date: bar.timestamp).calendarDate
    }

    /// The trade date a bar belongs to.
    static func tradeDate(of bar: Bar, schedule: SessionSchedule) -> TradeDate {
        bar.interval.isIntraday ? schedule.tradeDate(at: bar.timestamp) : calendarDate(of: bar)
    }

    /// Human-readable exchange name (`position.js` / `symbol.js` `ex`).
    public static func displayExchangeName(_ code: String) -> String {
        switch code.uppercased() {
        case "NASDAQ", "NSDQ": return "Nasdaq"
        case "NYSE": return "NYSE"
        case "ARCA": return "NYSE Arca"
        case "CBOE": return "Cboe"
        default: return code
        }
    }

    /// Venue name matching Trade's Book & Tape (`panel.js` `VN`: `NSDQ -> NASDAQ`, `CBOE -> Cboe`).
    public static func bookVenueName(_ raw: String) -> String {
        switch raw.uppercased() {
        case "NSDQ": return "NASDAQ"
        case "CBOE": return "Cboe"
        default: return raw
        }
    }

    // MARK: - Fact Row Constructors (`QP.F`) & Tooltip Placement (`QP.place`)

    public static func textFact(
        id: String,
        label: String,
        value: String,
        tone: PeekSemanticTone = .plain,
        riseAndFall: RiseAndFallColorChoice = .greenUp,
        note: String? = nil,
        mark: String? = nil,
        tooltip: String? = nil,
        isWide: Bool = false,
        isTall: Bool = false
    ) -> PeekFactRowViewModel {
        let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedMark = mark?.trimmingCharacters(in: .whitespacesAndNewlines)
        return PeekFactRowViewModel(
            id: id,
            label: label,
            kind: .text(
                value: value,
                tone: tone,
                colorRole: tone.colorRole(riseAndFall: riseAndFall),
                note: (trimmedNote?.isEmpty == false) ? trimmedNote : nil,
                mark: (trimmedMark?.isEmpty == false) ? trimmedMark : nil
            ),
            isWide: isWide,
            isTall: isTall,
            tooltip: tooltip
        )
    }

    public static func signedFact(
        id: String,
        label: String,
        value: Double,
        decimals: Int = 2,
        percent: Double? = nil,
        riseAndFall: RiseAndFallColorChoice = .greenUp,
        note: String? = nil,
        tooltip: String? = nil,
        isWide: Bool = false
    ) -> PeekFactRowViewModel {
        var formatted = KeelFormat.signed(value, decimals: decimals)
        if let percent {
            formatted += " (\(KeelFormat.percent(percent, decimals: 2)))"
        }
        let tone = PeekSemanticTone.directional(value)
        return textFact(
            id: id,
            label: label,
            value: formatted,
            tone: tone,
            riseAndFall: riseAndFall,
            note: note,
            tooltip: tooltip,
            isWide: isWide
        )
    }

    /// The kind of a fact whose value has not arrived.
    private static let missingValue = PeekFactRowKind.text(
        value: KeelFormat.emDash, tone: .plain, colorRole: .neutral, note: nil, mark: nil
    )

    public static func rangeFact(
        id: String,
        label: String,
        low: Double,
        high: Double,
        at value: Double,
        tick: Double? = nil,
        decimals: Int = 2,
        tooltip: String? = nil,
        isWide: Bool = false
    ) -> PeekFactRowViewModel {
        PeekFactRowViewModel(
            id: id,
            label: label,
            kind: !low.isFinite || !high.isFinite || !value.isFinite ? missingValue : .range(
                lowText: KeelFormat.price(low, upTo: decimals),
                highText: KeelFormat.price(high, upTo: decimals),
                dotPercent: rangePercent(low: low, high: high, value: value),
                tickPercent: tick.map { rangePercent(low: low, high: high, value: $0) }
            ),
            isWide: isWide,
            tooltip: tooltip
        )
    }

    public static func meterFact(
        id: String,
        label: String,
        valueText: String,
        percent: Double,
        tooltip: String? = nil
    ) -> PeekFactRowViewModel {
        let clamped = min(100.0, max(0.0, round1(percent.isFinite ? percent : 0.0)))
        return PeekFactRowViewModel(
            id: id,
            label: label,
            kind: percent.isFinite ? .meter(valueText: valueText, fillPercent: clamped) : missingValue,
            tooltip: tooltip
        )
    }

    public static func chipFact(
        id: String,
        label: String,
        text: String,
        tone: PeekSemanticTone = .accent,
        iconName: String = "info",
        tooltip: String? = nil
    ) -> PeekFactRowViewModel {
        PeekFactRowViewModel(
            id: id,
            label: label,
            kind: .chip(text: text, tone: tone, iconName: iconName),
            tooltip: tooltip
        )
    }

    public static func sentenceFact(
        id: String,
        text: String,
        tone: PeekSemanticTone = .plain
    ) -> PeekFactRowViewModel {
        PeekFactRowViewModel(
            id: id,
            label: "",
            kind: .sentence(text: nonBreakingClockAndParens(text), tone: tone),
            isWide: true
        )
    }

    /// Anchors left-column fact tooltips to `.leading` and right-column fact tooltips to `.trailing` so no tooltip overflows the 520 pt panel (`QP.place`).
    public static func placeFactTooltips(_ rows: [PeekFactRowViewModel]) -> [PeekFactRowViewModel] {
        var col = 0
        return rows.map { row in
            let alignment: PeekTooltipAlignment
            if row.isWide {
                alignment = .center
                col = 0
            } else if col == 0 {
                alignment = .leading
                col = 1
            } else {
                alignment = .trailing
                col = 0
            }
            guard row.tooltip != nil else { return row }
            var placed = PeekFactRowViewModel(
                id: row.id,
                label: row.label,
                kind: row.kind,
                isWide: row.isWide,
                isTall: row.isTall,
                tooltip: row.tooltip,
                tooltipAlignment: alignment
            )
            placed.isValueWorded = row.isValueWorded
            return placed
        }
    }

    // MARK: - Trading-Hours Coverage Bar (`QP.coverage`, `HOURS-SPEC.md` §2)

    public static func buildCoverageBar(
        choice: TradingHoursChoice,
        tif: TimeInForce = .day,
        schedule: SessionSchedule = .usEquities,
        clock: PeekClockSnapshot,
        tradeDate: TradeDate? = nil,
        widthPoints: Double = PeekPanelMetrics.contentWidth
    ) -> PeekCoverageBarViewModel {
        let tradeDate = tradeDate ?? clock.tradeDate
        let domainCov = schedule.coverage(for: choice, tif: tif, tradeDate: tradeDate, now: clock.timestamp)
        let W = max(100.0, widthPoints)

        struct KeptTick {
            let leftPercent: Double
            let label: String
            let isFirst: Bool
            let isLast: Bool
            let rightEdgePx: Double
        }
        var kept: [KeptTick] = []
        for (idx, tick) in domainCov.ticks.enumerated() {
            let x = tick.position * W
            let w = measuredSystemTextWidth(tick.label, size: 11.0)
            let isFirst = (idx == 0)
            let isLast = (idx == domainCov.ticks.count - 1)
            let leftPx = isFirst ? x : (isLast ? (x - w) : (x - w / 2.0))
            if let prev = kept.last, leftPx < prev.rightEdgePx + 8.0 {
                if !isLast {
                    continue
                }
                kept.removeLast()
            }
            kept.append(
                KeptTick(
                    leftPercent: round1(tick.position * 100.0),
                    label: tick.label,
                    isFirst: isFirst,
                    isLast: isLast,
                    rightEdgePx: leftPx + w
                )
            )
        }

        let segVMs: [PeekCoverageSegmentViewModel] = domainCov.segments.enumerated().map { idx, seg in
            let align: PeekTooltipAlignment = seg.from > 0.6 ? .trailing : (seg.to < 0.4 ? .leading : .center)
            let workSuffix = seg.isCovered ? "works" : "does not work"
            let tip = "\(seg.label) \u{00B7} \(seg.startLabel) to \(seg.endLabel) \u{00B7} \(workSuffix)"
            return PeekCoverageSegmentViewModel(
                id: "cov-seg-\(idx)-\(seg.kind.rawValue)",
                session: seg.kind,
                leftPercent: round1(seg.from * 100.0),
                widthPercent: round1((seg.to - seg.from) * 100.0),
                isCovered: seg.isCovered,
                tooltip: tip,
                tooltipAlignment: align
            )
        }

        let tickVMs: [PeekCoverageTickViewModel] = kept.enumerated().map { idx, item in
            PeekCoverageTickViewModel(
                id: "cov-tk-\(idx)",
                leftPercent: item.leftPercent,
                label: item.label,
                isFirst: item.isFirst,
                isLast: item.isLast
            )
        }

        let nowPct = domainCov.nowPosition.map { round1($0 * 100.0) }
        let nowTip = nowPct != nil ? "Now, \(clock.formattedTime)" : nil

        return PeekCoverageBarViewModel(
            choice: choice,
            segments: segVMs,
            ticks: tickVMs,
            nowPercent: nowPct,
            nowTooltip: nowTip,
            domainBar: domainCov
        )
    }

    // MARK: - Book & News Tab Builders (`QP.book`, `QP.news`)

    /// Headlines on the News tab.
    static let newsLimit = 6

    /// Low and high since the trade date began the evening before; a dash until its candles are there: the Regular range is another figure.
    internal static func rangeSinceEvening(of symbol: String, context: PeekBuildContext) -> String {
        let bars = context.fiveMinuteBars(for: symbol).filter { context.clock.schedule.tradeDate(at: $0.timestamp) == context.clock.tradeDate }
        guard let low = bars.map(\.low).min(), let high = bars.map(\.high).max() else { return KeelFormat.emDash }
        return "\(KeelFormat.price(low)) \u{2013} \(KeelFormat.price(high))"
    }

    internal static func buildBookTab(symbol: String, context: PeekBuildContext) -> PeekBookTabViewModel {
        let clock = context.clock
        let norm = PeekBuildContext.normalized(symbol)
        if !clock.isLive {
            let dayShort = clock.tradeDate.label.split(separator: ",").first.map(String.init) ?? "Replay"
            return PeekBookTabViewModel(
                sourceCaption: "Live only",
                note: "IB sends depth and prints live only: a replay of \(dayShort) \(clock.formattedTime) has no book.",
                isLiveOnlyReplayPlaceholder: true,
                spreadSummary: "",
                asks: [],
                bids: [],
                prints: [],
                printsNote: nil
            )
        }

        let bookReading = context.market.book(norm)
        let bookSnapshot = bookReading.value ?? OrderBookSnapshot(symbol: norm, bids: [], asks: [], isFullDepthSubscribed: false)
        let dp = priceDecimals(forPrice: context.quote(forSymbol: norm).last ?? bookSnapshot.bids.first?.price)
        let maxDisplayRows = 8
        let ladder = ChartGeometry.depth(
            book: bookSnapshot,
            scaleBy: .size
        )

        let asksSlice = Array(ladder.asks.prefix(maxDisplayRows).reversed())
        let bidsSlice = Array(ladder.bids.prefix(maxDisplayRows))

        let askRows: [PeekBookLevelRowViewModel] = asksSlice.enumerated().map { idx, row in
            PeekBookLevelRowViewModel(
                id: "ask-\(idx)",
                venue: bookVenueName(row.marketMaker),
                priceText: KeelFormat.price(row.price, upTo: dp),
                sizeText: KeelFormat.integer(row.size),
                barWidthPercent: Int((row.normalizedWidth * 100.0).rounded())
            )
        }
        let bidRows: [PeekBookLevelRowViewModel] = bidsSlice.enumerated().map { idx, row in
            PeekBookLevelRowViewModel(
                id: "bid-\(idx)",
                venue: bookVenueName(row.marketMaker),
                priceText: KeelFormat.price(row.price, upTo: dp),
                sizeText: KeelFormat.integer(row.size),
                barWidthPercent: Int((row.normalizedWidth * 100.0).rounded())
            )
        }

        let bestBid = bookSnapshot.bids.first?.price
        let bestAsk = bookSnapshot.asks.first?.price
        let spreadSummary: String
        if let bestBid, let bestAsk {
            let spread = max(0.0, bestAsk - bestBid)
            let mid = (bestAsk + bestBid) / 2.0
            spreadSummary = "Spread \(KeelFormat.price(spread, upTo: dp)) \u{00B7} mid \(KeelFormat.price(mid, upTo: dp))"
        } else {
            spreadSummary = ""
        }

        let note: String?
        switch bookReading {
        case .waiting: note = context.localizer.string("peek.book.waiting")
        case .refused(let error): note = context.localizer.refusalSentence(error, now: context.present.now, areServersAway: context.areServersAway)
        case .ready(let snapshot, _): note = snapshot.note?.isEmpty == false ? snapshot.note : nil
        }
        let sourceCaption = !bookReading.isReady ? "" : bookSnapshot.isFullDepthSubscribed
            ? "Best \(min(maxDisplayRows, max(bookSnapshot.bids.count, bookSnapshot.asks.count))) of \(max(bookSnapshot.bids.count, bookSnapshot.asks.count)) a side"
            : "Top of book"

        let printsReading = context.market.trades(norm)
        let rawPrints = printsReading.value ?? []
        let printsNote: String?
        if let error = printsReading.error {
            printsNote = context.localizer.refusalSentence(error, now: context.present.now, areServersAway: context.areServersAway)
        } else if context.market.isWaitingToAskForTrades(norm) {
            printsNote = context.localizer.string("detail.tapeWaits")
        } else if printsReading.isWaiting {
            printsNote = context.localizer.string("detail.tape.loading")
        } else {
            printsNote = rawPrints.isEmpty ? context.localizer.string("peek.book.noTrades") : nil
        }
        let printRows: [PeekBookPrintRowViewModel] = Array(rawPrints.prefix(15).enumerated().flatMap { idx, pr in
            let timeWithSec = context.localizer.formattedTime(
                of: pr.timestamp,
                relativeTo: context.clock.tradeDate,
                seconds: true
            )
            let sideAt: String
            switch pr.side {
            case .buy: sideAt = "Ask"
            case .sell: sideAt = "Bid"
            case .mid: sideAt = "Mid"
            case .unknown: sideAt = ""
            }
            let row = PeekBookPrintRowViewModel(
                id: "pr-\(idx)-\(pr.timestamp.timeIntervalSince1970)",
                timeText: timeWithSec,
                priceText: KeelFormat.price(pr.price, upTo: dp),
                sizeText: KeelFormat.integer(pr.size),
                venue: bookVenueName(pr.venue),
                sideAtText: sideAt
            )
            // The newest print stands on top: what is missing before it stands below it.
            return [row] + (pr.missingSince.map { since in
                [PeekBookPrintRowViewModel(
                    id: "gap-\(since.timeIntervalSince1970)", timeText: "", priceText: "", sizeText: "", venue: "", sideAtText: "",
                    gapText: context.localizer.tapeGap(from: since, to: pr.timestamp)
                )]
            } ?? [])
        }.prefix(15))

        return PeekBookTabViewModel(
            sourceCaption: sourceCaption,
            note: note,
            isLiveOnlyReplayPlaceholder: false,
            spreadSummary: spreadSummary,
            asks: askRows,
            bids: bidRows,
            prints: printRows,
            printsNote: printsNote
        )
    }

    internal static func buildNewsTab(
        symbol: String,
        context: PeekBuildContext,
        limit: Int = newsLimit
    ) -> (items: [PeekNewsItemViewModel], sourceCaption: String) {
        let norm = PeekBuildContext.normalized(symbol)
        guard context.instrument(norm)?.kind != .index else {
            return (items: [], sourceCaption: context.localizer.string("news.noneForIndex"))
        }
        let own = context.market.headlines(norm)
        let general = context.market.headlines(nil)
        let ownList = own.value ?? []
        let sourceList = ownList.isEmpty ? (general.value ?? []) : ownList
        if sourceList.isEmpty {
            let answer: String
            if let since = context.market.historySilentSince {
                answer = context.localizer.historyAway(since: since, now: context.present.now)
            } else if let error = own.error ?? general.error {
                answer = context.localizer.refusalSentence(error, now: context.present.now, areServersAway: context.areServersAway)
            } else if own.isWaiting || general.isWaiting {
                answer = context.localizer.string("peek.news.waiting")
            } else {
                answer = context.localizer.string("peek.book.emptyNews")
            }
            return (items: [], sourceCaption: answer)
        }
        let sorted = sourceList.sorted { $0.timestamp > $1.timestamp }.prefix(limit)
        var anyMentionsSymbol = false
        let items: [PeekNewsItemViewModel] = sorted.map { h in
            let cleanedHeadline = stripIBHeadlineMetadata(h.headline)
            let mentions = h.relatedSymbols.contains(norm)
            if mentions {
                anyMentionsSymbol = true
            }
            let loc = context.localizer
            let localWall = loc.clock.wallTime(of: h.timestamp)
            let localNow = loc.clock.wallTime(of: context.clock.timestamp)
            let dayPrefix = localWall.date == localNow.date
                ? loc.string("portfolio.range.today")
                : loc.shortWeekday(localWall.date.weekday)
            let timeStr = loc.clock.time(minute: localWall.minuteOfDay)
            let isRead = context.readArticleIds.contains(h.id)
                || context.readArticleIds.contains(h.articleId)
            return PeekNewsItemViewModel(
                id: h.id,
                articleId: h.articleId,
                providerCode: h.providerCode,
                headline: cleanedHeadline,
                tagText: mentions ? norm : loc.string("peek.news.marketTag"),
                mentionsSymbol: mentions,
                metaText: "\(h.providerName) \u{00B7} \(dayPrefix) \(timeStr)",
                isRead: isRead
            )
        }
        let caption = anyMentionsSymbol
            ? "Headlines from the news providers of the account."
            : "No headline names \(norm) today: market-wide headlines, from the account\u{2019}s providers."
        return (items: items, sourceCaption: caption)
    }

    public static func stripIBHeadlineMetadata(_ raw: String) -> String {
        guard raw.hasPrefix("{"), let closeBrace = raw.firstIndex(of: "}") else {
            return raw
        }
        var next = raw.index(after: closeBrace)
        if next < raw.endIndex && raw[next] == "!" {
            next = raw.index(after: next)
        }
        return String(raw[next...]).trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Stage Builders (`QP.stage` for Price Series, Multi-Line Percent, and Custom Plots)

    /// Builds a price-series or multi-line percent stage (`Kinds 1, 2, 3, 4, 5, 6, 7 [Price], 8, 10, 11`).
    public static func buildPriceStage(
        bars: [Bar],
        range: PeekChartRange,
        mode: ChartMode?,
        interval: BarInterval,
        levels: [PeekStageLevelSpec],
        markers: [PeekStageMarkerSpec] = [],
        overlaySeries: [PeekStageOverlaySeriesSpec] = [],
        customPaths: [PeekStageCustomPath] = [],
        includePrices: [Double] = [],
        isPastTradeDate: Bool = false,
        cancelledStartNoteTime: String? = nil,
        statusText: String? = nil,
        currentTradeDate: TradeDate,
        schedule: SessionSchedule = .usEquities,
        decimals: Int = 2,
        geometry: PeekStageGeometry = PeekPanelMetrics.stageGeometry,
        clock: ShownClock = .default
    ) -> PeekStageViewModel {
        // Without bars there is no scale: the frame stays and says why it is empty.
        let levels = bars.isEmpty ? [] : levels.filter(\.price.isFinite)
        let markers = bars.isEmpty ? [] : markers.filter(\.price.isFinite)
        let includePrices = includePrices.filter(\.isFinite)
        let plot = geometry.plot
        let plotRight = plot.maxX
        let plotBottom = plot.maxY
        let isCustomMode = (mode == nil) // Kind 11 uses mode 'none' over rebased pseudo-bars
        let frameMode: ChartMode = mode ?? .line
        let isDaily = !interval.isIntraday || range.isDailyBars

        var allIncluded: [Double] = includePrices
        allIncluded.append(contentsOf: levels.map(\.price))
        allIncluded.append(contentsOf: markers.map(\.price))
        for series in overlaySeries {
            for bar in series.bars {
                allIncluded.append(bar.high)
                allIncluded.append(bar.low)
            }
        }

        var frameOptions = ChartFrameOptions(
            showVolume: false,
            padTop: 10.0,
            padBottom: 8.0,
            includePrices: allIncluded,
            gapRight: frameMode == .candles ? 1.0 : 0.0,
            minStep: frameMode == .candles ? 2.0 : 0.5,
            decimals: decimals,
            mode: frameMode,
            interval: interval,
            schedule: schedule
        )
        frameOptions.clock = clock
        let frame = ChartGeometry.frame(
            bars: bars,
            box: plot,
            options: frameOptions
        )

        let halfStep = frame.step / 2.0
        func clampPlotX(_ x: Double) -> Double {
            min(plotRight, max(plot.minX, x))
        }

        // Session runs (`1D` and `5D` intraday)
        struct SessionRun {
            let session: SessionKind
            var fromIndex: Int
            var toIndex: Int
            var x0: Double = 0.0
            var x1: Double = 0.0
        }
        var runs: [SessionRun] = []
        if !isDaily {
            for (idx, bar) in bars.enumerated() {
                let sKind = SessionKind(rawValue: bar.session ?? "") ?? schedule.session(at: bar.timestamp)
                if let lastIdx = runs.indices.last,
                   runs[lastIdx].session == sKind,
                   runs[lastIdx].toIndex == idx - 1 {
                    runs[lastIdx].toIndex = idx
                } else {
                    runs.append(SessionRun(session: sKind, fromIndex: idx, toIndex: idx))
                }
            }
            for idx in runs.indices {
                runs[idx].x0 = clampPlotX(frame.x(forBarAt: runs[idx].fromIndex) - halfStep)
                runs[idx].x1 = clampPlotX(frame.x(forBarAt: runs[idx].toIndex) + halfStep)
            }
        }

        let bands: [PeekStageBandViewModel] = runs
            .filter { $0.session != .regular }
            .map { run in
                PeekStageBandViewModel(
                    session: run.session,
                    x: round1(run.x0),
                    width: round1(run.x1 - run.x0),
                    height: plotBottom
                )
            }

        var sessionHeaders: [PeekStageSessionHeaderMark] = []
        var separatorPaths: [String] = []

        if range == .oneDay {
            let refTD = bars.first.map { tradeDate(of: $0, schedule: schedule) } ?? currentTradeDate
            let cov = schedule.coverage(for: .regular, tradeDate: refTD, now: refTD.easternDate(minuteOfDay: 720))
            for (idx, run) in runs.enumerated() {
                let label = PeekClockSnapshot.displayLabel(for: run.session)
                let width = run.x1 - run.x0
                let matchingSeg = cov.segments.first(where: { $0.kind == run.session })
                let tip: String
                if let matchingSeg {
                    tip = "\(label) \u{00B7} \(matchingSeg.startLabel) to \(matchingSeg.endLabel) ET"
                } else {
                    tip = label
                }
                let minNameWidth = max(44.0, ceil(measuredSystemTextWidth(label, size: 11.0)) + 12.0)
                if width >= minNameWidth {
                    sessionHeaders.append(
                        PeekStageSessionHeaderMark(
                            x: (run.x0 + 6.0).rounded(),
                            label: label,
                            tooltip: tip,
                            isFullNameVisible: true
                        )
                    )
                } else {
                    sessionHeaders.append(
                        PeekStageSessionHeaderMark(
                            x: round1((run.x0 + run.x1) / 2.0),
                            label: label,
                            tooltip: tip,
                            isFullNameVisible: false
                        )
                    )
                }
                if idx > 0 {
                    separatorPaths.append("M\(PeekStageBuilder.svgNumber(round1(run.x0))) 0V\(PeekStageBuilder.svgNumber(plotBottom))")
                }
            }
        }

        // X labels (`5D` groups by chart day block so weekends get their own dates; `1D`, `1M`, `1Y` use `frame.xTicks`)
        var xLabels: [PeekStageXAxisLabel] = []
        if range == .fiveDays {
            if !bars.isEmpty {
                var dayGroups: [(start: Int, end: Int, block: ChartDayBlock)] = []
                var groupStart = 0
                var currentBlock = ChartDayBlock.of(bars[0], schedule: schedule)
                for idx in 1..<bars.count {
                    let barBlock = ChartDayBlock.of(bars[idx], schedule: schedule)
                    if barBlock != currentBlock {
                        dayGroups.append((start: groupStart, end: idx - 1, block: currentBlock))
                        groupStart = idx
                        currentBlock = barBlock
                        let sepX = round1(frame.x(forBarAt: idx) - halfStep)
                        separatorPaths.append("M\(PeekStageBuilder.svgNumber(sepX)) 0V\(PeekStageBuilder.svgNumber(plotBottom))")
                    }
                }
                dayGroups.append((start: groupStart, end: bars.count - 1, block: currentBlock))
                let hasWeekend = dayGroups.contains { $0.block.isWeekend }
                if hasWeekend {
                    var placed: [(x: Double, halfW: Double, label: String)] = []
                    for grp in dayGroups.reversed() {
                        let rawMidX = ((frame.x(forBarAt: grp.start) + frame.x(forBarAt: grp.end)) / 2.0).rounded()
                        let grpWidth = max(0.0, frame.x(forBarAt: grp.end) - frame.x(forBarAt: grp.start) + frame.step)
                        let candidates: [String]
                        switch grp.block {
                        case .weekend:
                            let fullW = HorizontalAxisTag.estimatedWidth(for: grp.block.label, horizontalPadding: 4.0)
                            candidates = fullW <= grpWidth ? [grp.block.label, grp.block.shortLabel] : [grp.block.shortLabel]
                        case .tradeDate(let td):
                            candidates = [td == currentTradeDate ? "Today" : td.weekdayWord]
                        }
                        for candidate in candidates {
                            let halfW = HorizontalAxisTag.estimatedWidth(for: candidate, horizontalPadding: 4.0) * 0.5
                            let clampedX = min(plotRight - max(4.0, halfW), max(plot.minX + max(4.0, halfW), rawMidX)).rounded()
                            let overlaps = placed.contains { abs($0.x - clampedX) < ($0.halfW + halfW + 4.0) }
                            if !overlaps {
                                placed.append((clampedX, halfW, candidate))
                                break
                            }
                        }
                    }
                    xLabels = placed.reversed().map { PeekStageXAxisLabel(x: $0.x, label: $0.label) }
                } else {
                    for grp in dayGroups {
                        let midX = ((frame.x(forBarAt: grp.start) + frame.x(forBarAt: grp.end)) / 2.0).rounded()
                        let label = grp.block.tradeDate == currentTradeDate ? "Today" : grp.block.tradeDate.weekdayWord
                        xLabels.append(PeekStageXAxisLabel(x: midX, label: label))
                    }
                }
            }
        } else {
            let hasWeekend = range == .oneDay
                && (bars.contains { ChartDayBlock.of($0, schedule: schedule).isWeekend }
                    || frame.xTicks.contains { $0.label.contains("\u{2013}") })
            for tick in frame.xTicks {
                let clamped: Double
                if hasWeekend {
                    let half = max(20.0, HorizontalAxisTag.estimatedWidth(for: tick.label, horizontalPadding: 4.0) * 0.5)
                    clamped = min(plotRight - half, max(half, tick.x)).rounded()
                } else {
                    clamped = min(plotRight - 20.0, max(20.0, tick.x)).rounded()
                }
                xLabels.append(PeekStageXAxisLabel(x: clamped, label: tick.label))
            }
        }

        let gridPaths: [String] = frame.yTicks
            .filter { $0.y > plot.minY + 4.0 && $0.y < plotBottom - 4.0 }
            .map { "M\(PeekStageBuilder.svgNumber(plot.minX)) \(PeekStageBuilder.svgNumber(round1($0.y)))H\(PeekStageBuilder.svgNumber(plotRight))" }

        let hasNow = !isCustomMode && frame.visibleCount > 0 && !isPastTradeDate
        let nowX = round1(frame.lastMark.x)
        let nowY = round1(frame.lastMark.y)

        // Overlay line paths (Kind 11 multi-line percent comparison) + custom paths (Kind 8 gap bracket)
        var allCustomPaths: [PeekStageCustomPath] = overlaySeries.map { series in
            let d: String
            if series.bars.count > 1 {
                let pts = series.bars.enumerated().map { idx, bar in
                    "\(PeekStageBuilder.svgNumber(round1(frame.x(forBarAt: idx)))) \(PeekStageBuilder.svgNumber(round1(frame.y(forPrice: bar.close))))"
                }
                d = "M" + pts.joined(separator: "L")
            } else {
                d = ""
            }
            return PeekStageCustomPath(id: series.id, path: d, style: series.style)
        }
        allCustomPaths.append(contentsOf: customPaths)

        let placedMarkers = placeMarkers(
            markers,
            bars: bars,
            isDaily: isDaily,
            xForBar: { frame.x(forBarAt: $0) },
            yForPrice: { frame.y(forPrice: $0) },
            plot: plot,
            xLabels: &xLabels
        )

        let (placedLevels, railEntries, capacityExceeded) = placeLevelsAndRail(
            levels: levels,
            bars: bars,
            isDaily: isDaily,
            hasNowDot: hasNow,
            isPastTradeDate: isPastTradeDate,
            nowX: nowX,
            overlaySeries: overlaySeries,
            xForBar: { frame.x(forBarAt: $0) },
            yForPrice: { frame.y(forPrice: $0) },
            geometry: geometry
        )

        // Optional Kind 6 cancelled-order start fade & end cap
        var cancelledMarks: PeekCancelledSpanMarks?
        if let startClockText = cancelledStartNoteTime,
           let spanLevel = placedLevels.first(where: { $0.tone == .up || $0.tone == .down }) {
            let xa = spanLevel.activeStartX ?? plot.minX
            let xb = spanLevel.activeEndX ?? xa
            let runW = max(0.0, xb - xa)
            let showStart = !spanLevel.linePath.isEmpty && runW >= 12.0
            let markerY = placedMarkers.first?.y
            let showEnd = (spanLevel.activeEndX != nil) && (markerY != nil)
            let dropPath: String
            if let mkY = markerY, spanLevel.activeEndX != nil {
                dropPath = "M\(PeekStageBuilder.svgNumber(xb)) \(PeekStageBuilder.svgNumber(round1(spanLevel.lineY + 5.0)))V\(PeekStageBuilder.svgNumber(round1(mkY - 8.0)))"
            } else {
                dropPath = ""
            }
            let capPath = spanLevel.activeEndX != nil
                ? "M\(PeekStageBuilder.svgNumber(xb)) \(PeekStageBuilder.svgNumber(round1(spanLevel.lineY - 4.0)))V\(PeekStageBuilder.svgNumber(round1(spanLevel.lineY + 4.0)))"
                : ""
            cancelledMarks = PeekCancelledSpanMarks(
                showStartFade: showStart,
                startPanelX: PeekPanelMetrics.contentInsetX + xa,
                lineY: spanLevel.lineY,
                fadeWidth: min(32.0, runW / 3.0).rounded(),
                startTooltip: "The record has no time of placing: the line starts with this trade date, \(startClockText) the evening before",
                showEndCap: showEnd,
                endStageX: xb,
                dropPath: dropPath,
                capPath: capPath,
                tone: spanLevel.tone
            )
        }

        let isLine = !isCustomMode && frameMode == .line
        let isCandles = !isCustomMode && frameMode == .candles

        var built = PeekStageViewModel(
            geometry: geometry,
            plotBox: plot,
            isLineSeries: isLine,
            isCandleSeries: isCandles,
            isCustomNonPricePlot: isCustomMode,
            isPastTradeDate: isPastTradeDate,
            linePath: isLine ? frame.paths.line : "",
            areaPath: isLine ? frame.paths.area : "",
            upBodyPath: isCandles ? frame.paths.upBody : "",
            downBodyPath: isCandles ? frame.paths.downBody : "",
            upWickPath: isCandles ? frame.paths.upWick : "",
            downWickPath: isCandles ? frame.paths.downWick : "",
            bands: bands,
            sessionHeaders: sessionHeaders,
            separatorPaths: separatorPaths,
            gridPaths: gridPaths,
            xLabels: xLabels,
            levels: placedLevels,
            rail: railEntries,
            isRailCapacityExceeded: capacityExceeded,
            markers: placedMarkers,
            verticalLines: [],
            customPaths: allCustomPaths,
            hasNowDot: hasNow,
            nowX: nowX,
            nowY: nowY,
            frame: frame,
            cancelledSpanMarks: cancelledMarks,
            statusText: bars.isEmpty ? statusText : nil
        )
        built.hasClockFormattedXLabels = !clock.isDefault
        return built
    }

    /// Builds a custom non-bar stage (`mode: 'none'`, `range: 'custom'`) for Kind 7 (`Option Contract Payoff`) and Kind 9 (`Trading Day Account P&L Curve`).
    public static func buildCustomStage(
        yForValue: (Double) -> Double,
        yTickYs: [Double] = [],
        xLabels inputXLabels: [PeekStageXAxisLabel] = [],
        separatorXs: [Double] = [],
        verticalLines: [PeekStageVerticalLineSpec] = [],
        levels: [PeekStageLevelSpec],
        markers: [PeekStageMarkerSpec] = [],
        customPaths: [PeekStageCustomPath],
        statusText: String? = nil,
        hasClockFormattedXLabels: Bool = false,
        geometry: PeekStageGeometry = PeekPanelMetrics.stageGeometry
    ) -> PeekStageViewModel {
        let levels = levels.filter(\.price.isFinite)
        let plot = geometry.plot
        let plotRight = plot.maxX
        let plotBottom = plot.maxY

        var xLabels: [PeekStageXAxisLabel] = inputXLabels.map { item in
            PeekStageXAxisLabel(
                x: min(plotRight - 20.0, max(20.0, item.x)).rounded(),
                label: item.label
            )
        }

        let separatorPaths = separatorXs.map { sx in
            "M\(PeekStageBuilder.svgNumber(round1(sx))) 0V\(PeekStageBuilder.svgNumber(plotBottom))"
        }
        let gridPaths = yTickYs
            .filter { $0 > plot.minY + 4.0 && $0 < plotBottom - 4.0 }
            .map { "M\(PeekStageBuilder.svgNumber(plot.minX)) \(PeekStageBuilder.svgNumber(round1($0)))H\(PeekStageBuilder.svgNumber(plotRight))" }

        let placedMarkers = placeMarkers(
            markers,
            bars: [],
            isDaily: false,
            xForBar: { _ in plot.minX },
            yForPrice: yForValue,
            plot: plot,
            xLabels: &xLabels
        )

        let placedVerticals = placeVerticalLines(verticalLines, plot: plot)

        let (placedLevels, railEntries, capacityExceeded) = placeLevelsAndRail(
            levels: levels,
            bars: [],
            isDaily: false,
            hasNowDot: false,
            isPastTradeDate: false,
            nowX: plotRight,
            overlaySeries: [],
            xForBar: { _ in plotRight },
            yForPrice: yForValue,
            geometry: geometry
        )

        var built = PeekStageViewModel(
            geometry: geometry,
            plotBox: plot,
            isLineSeries: false,
            isCandleSeries: false,
            isCustomNonPricePlot: true,
            isPastTradeDate: false,
            linePath: "",
            areaPath: "",
            upBodyPath: "",
            downBodyPath: "",
            upWickPath: "",
            downWickPath: "",
            bands: [],
            sessionHeaders: [],
            separatorPaths: separatorPaths,
            gridPaths: gridPaths,
            xLabels: xLabels,
            levels: placedLevels,
            rail: railEntries,
            isRailCapacityExceeded: capacityExceeded,
            markers: placedMarkers,
            verticalLines: placedVerticals,
            customPaths: customPaths,
            hasNowDot: false,
            nowX: 0.0,
            nowY: 0.0,
            frame: nil,
            cancelledSpanMarks: nil,
            statusText: statusText
        )
        built.hasClockFormattedXLabels = hasClockFormattedXLabels
        return built
    }

    // MARK: - Internal De-Collision & Path Helpers

    /// Finds the bar that holds `moment` (`QP.barAt`), following the single candle-end rule (`A156`).
    public static func barIndex(
        in bars: [Bar],
        at moment: PeekStageMoment,
        isDaily: Bool,
        schedule: SessionSchedule = .usEquities
    ) -> Int? {
        guard !bars.isEmpty else { return nil }
        if isDaily {
            return bars.firstIndex { calendarDate(of: $0) == moment.date }
        }
        let wall = EasternWallTime(calendarDate: moment.date, minuteOfDay: moment.minuteET)
        if let matched = ChartGeometry.indexAtTime(bars: bars, wallTime: wall, schedule: schedule) {
            return matched
        }
        var found: Int?
        for (idx, bar) in bars.enumerated() {
            let start = PeekStageMoment(timestamp: bar.timestamp)
            if start.date == moment.date && start.minuteET <= moment.minuteET {
                found = idx
            } else if start.date < moment.date && found == nil && idx + 1 < bars.count {
                let next = PeekStageMoment(timestamp: bars[idx + 1].timestamp)
                if next.date == moment.date && next.minuteET > moment.minuteET {
                    found = idx
                }
            }
        }
        return found
    }

    private static func placeLevelsAndRail(
        levels: [PeekStageLevelSpec],
        bars: [Bar],
        isDaily: Bool,
        hasNowDot: Bool,
        isPastTradeDate: Bool,
        nowX: Double,
        overlaySeries: [PeekStageOverlaySeriesSpec],
        xForBar: (Int) -> Double,
        yForPrice: (Double) -> Double,
        geometry: PeekStageGeometry
    ) -> ([PeekStagePlacedLevel], [PeekRailEntryViewModel], Bool) {
        guard !levels.isEmpty else { return ([], [], false) }
        let plot = geometry.plot
        let plotRight = plot.maxX

        // Sort highest price first; ties preserve input order (`PANEL.md` §W.4).
        let orderedIndices = levels.indices.sorted { lhs, rhs in
            let lp = levels[lhs].price.isFinite ? levels[lhs].price : -Double.greatestFiniteMagnitude
            let rp = levels[rhs].price.isFinite ? levels[rhs].price : -Double.greatestFiniteMagnitude
            if lp != rp {
                return lp > rp
            }
            return lhs < rhs
        }
        let ordered = orderedIndices.map { levels[$0] }

        // Build a synthetic 2-bar ChartFrame whose linear Y scale matches `[plot.minY, plot.maxY]` so we delegate rail layout directly to `LevelSpreader.layoutPeekRail` (`KeelDomain`), guaranteeing identical PAVA 36/51 pt pitch math everywhere.
        let clampedYs: [Double] = ordered.map { spec in
            let rawY = yForPrice(spec.price)
            let cleanY = rawY.isFinite ? rawY : plot.minY
            return min(plot.maxY, max(plot.minY, cleanY))
        }

        // Map `clampedY` back into a linear synthetic price `[0, 1000]` where `plot.minY -> 1000` and `plot.maxY -> 0`.
        let syntheticFrame = ChartFrame(
            box: plot,
            plot: plot,
            volumeBox: nil,
            visibleCount: 0,
            fromIndex: 0,
            toIndex: 0,
            step: 1.0,
            barWidth: 1.0,
            minPrice: 0.0,
            maxPrice: 1_000.0,
            baseY: plot.maxY,
            decimals: 2,
            yTop: plot.minY,
            priceScaleY: plot.height / 1_000.0,
            paths: ChartPaths(),
            yTicks: [],
            xTicks: [],
            bands: [],
            separators: [],
            highMark: PriceExtremeMark(index: 0, x: 0, y: plot.minY, price: 1_000, label: "", side: .left),
            lowMark: PriceExtremeMark(index: 0, x: 0, y: plot.maxY, price: 0, label: "", side: .left),
            lastMark: LastBarMark(index: 0, x: 0, y: plot.minY, price: 1_000, label: "", isUp: true)
        )

        let domainRailInputs: [PeekRailLevel] = ordered.enumerated().map { idx, spec in
            let normalizedSyntheticPrice = ((plot.maxY - clampedYs[idx]) / max(1e-9, plot.height)) * 1_000.0
            return PeekRailLevel(
                id: spec.id,
                price: normalizedSyntheticPrice,
                priceText: spec.priceText,
                tone: spec.tone,
                label: spec.label,
                line2: spec.line2,
                line3: spec.line3,
                line3Tone: spec.line3Tone,
                iconName: spec.iconName,
                isLegendFromEnd: spec.fromEndOfSwatchLine
            )
        }

        let railLayout = LevelSpreader.layoutPeekRail(
            entries: domainRailInputs,
            in: syntheticFrame,
            geometry: geometry
        )

        var placedLevels: [PeekStagePlacedLevel] = []
        var railEntries: [PeekRailEntryViewModel] = []

        for (rank, spec) in ordered.enumerated() {
            let domainPlaced = railLayout.entries[rank]
            let y = round1(clampedYs[rank])
            let ey = domainPlaced.knotY
            let isLast = (spec.tone == .last)

            var linePath = ""
            var ghostPath = ""
            var activeStart: Double?
            var activeEnd: Double?

            if isLast {
                if isPastTradeDate {
                    activeStart = plot.minX
                    activeEnd = plotRight
                    linePath = "M\(PeekStageBuilder.svgNumber(plot.minX)) \(PeekStageBuilder.svgNumber(y))H\(PeekStageBuilder.svgNumber(plotRight))"
                } else if hasNowDot && nowX < plotRight - 1.0 {
                    activeStart = nowX
                    activeEnd = plotRight
                    linePath = "M\(PeekStageBuilder.svgNumber(nowX)) \(PeekStageBuilder.svgNumber(y))H\(PeekStageBuilder.svgNumber(plotRight))"
                }
            } else if spec.fromEndOfSwatchLine {
                let matchingOverlay = overlaySeries.first { $0.style == spec.legendSwatch }
                let fx: Double
                if let matchingOverlay, !matchingOverlay.bars.isEmpty {
                    fx = round1(xForBar(matchingOverlay.bars.count - 1))
                } else {
                    fx = plotRight
                }
                if fx < plotRight - 1.0 {
                    activeStart = fx
                    activeEnd = plotRight
                    linePath = "M\(PeekStageBuilder.svgNumber(fx)) \(PeekStageBuilder.svgNumber(y))H\(PeekStageBuilder.svgNumber(plotRight))"
                }
            } else if let span = spec.span {
                let startIdx = barIndex(in: bars, at: span.from, isDaily: isDaily)
                let endIdx = span.to.flatMap { barIndex(in: bars, at: $0, isDaily: isDaily) }
                let xa = startIdx.map { round1(xForBar($0)) } ?? plot.minX
                let xb: Double
                if span.to == nil {
                    xb = plotRight
                } else if let endIdx {
                    xb = round1(xForBar(endIdx))
                } else {
                    xb = plotRight
                }
                activeStart = xa
                activeEnd = xb
                if xb > xa {
                    linePath = "M\(PeekStageBuilder.svgNumber(xa)) \(PeekStageBuilder.svgNumber(y))H\(PeekStageBuilder.svgNumber(xb))"
                }
                if xb < plotRight {
                    ghostPath = "M\(PeekStageBuilder.svgNumber(xb)) \(PeekStageBuilder.svgNumber(y))H\(PeekStageBuilder.svgNumber(plotRight))"
                }
            } else {
                activeStart = plot.minX
                activeEnd = plotRight
                linePath = "M\(PeekStageBuilder.svgNumber(plot.minX)) \(PeekStageBuilder.svgNumber(y))H\(PeekStageBuilder.svgNumber(plotRight))"
            }

            let dx = geometry.knotX - plotRight
            let leaderPath: String
            if abs(ey - y) < 0.6 {
                leaderPath = "M\(PeekStageBuilder.svgNumber(plotRight)) \(PeekStageBuilder.svgNumber(y))H\(PeekStageBuilder.svgNumber(geometry.knotX))"
            } else {
                let c1x = round1(plotRight + dx * 0.55)
                let c2x = round1(geometry.knotX - dx * 0.55)
                leaderPath = "M\(PeekStageBuilder.svgNumber(plotRight)) \(PeekStageBuilder.svgNumber(y))C\(PeekStageBuilder.svgNumber(c1x)) \(PeekStageBuilder.svgNumber(y)) \(PeekStageBuilder.svgNumber(c2x)) \(PeekStageBuilder.svgNumber(ey)) \(PeekStageBuilder.svgNumber(geometry.knotX)) \(PeekStageBuilder.svgNumber(ey))"
            }

            placedLevels.append(
                PeekStagePlacedLevel(
                    id: spec.id,
                    tone: spec.tone,
                    lineY: y,
                    activeStartX: activeStart,
                    activeEndX: activeEnd,
                    linePath: linePath,
                    ghostPath: ghostPath,
                    leaderPath: leaderPath,
                    knotX: geometry.knotX,
                    knotY: ey,
                    swatchStyle: spec.legendSwatch,
                    isCoincidentPair: spec.isCoincidentPair
                )
            )

            let railBoxWidth = max(80.0, geometry.stageWidth - geometry.railTextMinX)
            let swatchExtra = (spec.legendSwatch != nil ? 23.0 : 0.0) + (spec.iconName != nil ? 16.0 : 0.0)
            let labelPx = isLast
                ? ceil(measuredSystemTextWidth(spec.label, size: 11.0, bold: true) + 12.0)
                : measuredSystemTextWidth(spec.label, size: 12.0, bold: false)
            let pricePx = measuredFiguresWidth(spec.priceText, size: 13.0, bold: true)
            let line1Px = swatchExtra + labelPx + 5.0 + pricePx
            let line2Px = measuredSystemTextWidth(spec.line2, size: 11.0)
            let line3Px = spec.line3.map { measuredSystemTextWidth($0, size: 11.0) } ?? 0.0
            let exceedsRailWidth = (line1Px > railBoxWidth + 2.0)
                || (line2Px > railBoxWidth + 2.0)
                || (line3Px > railBoxWidth + 2.0)

            railEntries.append(
                PeekRailEntryViewModel(
                    id: spec.id,
                    rank: rank,
                    tone: spec.tone,
                    isLastTag: isLast,
                    top: domainPlaced.top,
                    height: domainPlaced.height,
                    bottom: domainPlaced.bottom,
                    lineY: y,
                    knotX: domainPlaced.knotX,
                    knotY: ey,
                    leaderWidth: domainPlaced.leaderWidth,
                    leaderPath: leaderPath,
                    label: spec.label,
                    priceText: spec.priceText,
                    line2: spec.line2,
                    line3: spec.line3,
                    line3Tone: spec.line3Tone,
                    iconName: spec.iconName,
                    swatchStyle: spec.legendSwatch,
                    exceedsCharacterBudget: exceedsRailWidth
                )
            )
        }

        return (placedLevels, railEntries, railLayout.isCapacityExceeded)
    }

    private static func placeMarkers(
        _ markers: [PeekStageMarkerSpec],
        bars: [Bar],
        isDaily: Bool,
        xForBar: (Int) -> Double,
        yForPrice: (Double) -> Double,
        plot: ChartBox,
        xLabels: inout [PeekStageXAxisLabel]
    ) -> [PeekStagePlacedMarker] {
        guard !markers.isEmpty else { return [] }
        let plotRight = plot.maxX
        let axisY = PeekPanelMetrics.timeAxisLabelY - 2.0

        struct RawMarker {
            let spec: PeekStageMarkerSpec
            let x: Double
            let y: Double
            let label: String
            let width: Double
            var labelCenterX: Double
        }

        var resolved: [RawMarker] = []
        for m in markers {
            let rawX: Double
            if let explicitX = m.explicitX {
                rawX = explicitX
            } else if let moment = m.moment, let bIdx = barIndex(in: bars, at: moment, isDaily: isDaily) {
                rawX = xForBar(bIdx)
            } else {
                continue
            }
            let text = (isDaily ? (m.dayLabel ?? m.label) : m.label)
            let w = ceil(measuredTagTextWidth(text, bold: true) + 14.0)
            let x = round1(rawX)
            let y = round1(min(plot.maxY, max(plot.minY, yForPrice(m.price))))
            let clampedLX = min(plotRight - 4.0 - w / 2.0, max(plot.minX + 4.0 + w / 2.0, x)).rounded()
            resolved.append(
                RawMarker(
                    spec: m,
                    x: x,
                    y: y,
                    label: text,
                    width: w,
                    labelCenterX: clampedLX
                )
            )
        }

        // Spread overlapping marker tags (`4 pt` gap inside `[plot.minX + 4, plotRight - 4]`) via `LevelSpreader.spreadHorizontalTags`.
        let namedIndices = resolved.indices.filter { !resolved[$0].label.isEmpty }
        if namedIndices.count > 1 {
            let tags = namedIndices.map { idx in
                HorizontalAxisTag(
                    id: resolved[idx].spec.id,
                    label: resolved[idx].label,
                    anchorX: resolved[idx].labelCenterX,
                    width: resolved[idx].width
                )
            }
            let spread = LevelSpreader.spreadHorizontalTags(
                tags,
                minGap: 4.0,
                minX: plot.minX + 4.0,
                maxX: plotRight - 4.0
            )
            for (tagPos, markerIdx) in namedIndices.enumerated() {
                resolved[markerIdx].labelCenterX = spread[tagPos].centerX.rounded()
            }
        }

        // Drop only `xLabels` that would touch a marker tag (`< 4 pt` clearance, `PANEL.md` v2.3 #4).
        for marker in resolved where !marker.label.isEmpty {
            xLabels.removeAll { xl in
                let minDist = marker.width / 2.0 + measuredTagTextWidth(xl.label) / 2.0 + 4.0
                return abs(xl.x - marker.labelCenterX) < minDist
            }
        }

        return resolved.map { item in
            let lx = item.labelCenterX
            let displaced = !item.label.isEmpty && abs(lx - item.x) > (item.width / 2.0 - 8.0)
            let stem: String
            if item.label.isEmpty {
                stem = ""
            } else if displaced {
                let sign: Double = (item.x >= lx) ? 1.0 : -1.0
                let endX = round1(lx + sign * (item.width / 2.0 - 8.0))
                stem = "M\(PeekStageBuilder.svgNumber(item.x)) \(PeekStageBuilder.svgNumber(round1(item.y + 8.0)))V\(PeekStageBuilder.svgNumber(axisY - 14.0))L\(PeekStageBuilder.svgNumber(endX)) \(PeekStageBuilder.svgNumber(axisY))"
            } else {
                stem = "M\(PeekStageBuilder.svgNumber(item.x)) \(PeekStageBuilder.svgNumber(round1(item.y + 8.0)))V\(PeekStageBuilder.svgNumber(axisY))"
            }
            return PeekStagePlacedMarker(
                id: item.spec.id,
                x: item.x,
                y: item.y,
                tone: item.spec.tone,
                label: item.label,
                tagCenterX: lx,
                tagY: axisY,
                tagWidth: item.width,
                hasBentStem: displaced,
                stemPath: stem
            )
        }
    }

    private static func placeVerticalLines(
        _ vlines: [PeekStageVerticalLineSpec],
        plot: ChartBox
    ) -> [PeekStagePlacedVerticalLine] {
        guard !vlines.isEmpty else { return [] }
        let plotRight = plot.maxX
        let plotBottom = plot.maxY

        struct RawVLine {
            let spec: PeekStageVerticalLineSpec
            let vx: Double
            let width: Double
            var labelCenterX: Double
        }

        var items: [RawVLine] = vlines.map { v in
            let w = ceil(measuredTagTextWidth(v.label) + 12.0)
            let vx = round1(min(plotRight, max(plot.minX, v.x)))
            let cx = min(plotRight - w / 2.0, max(plot.minX + w / 2.0, vx)).rounded()
            return RawVLine(spec: v, vx: vx, width: w, labelCenterX: cx)
        }

        let namedIndices = items.indices.filter { !items[$0].spec.label.isEmpty }
        if namedIndices.count > 1 {
            let tags = namedIndices.map { idx in
                HorizontalAxisTag(
                    id: items[idx].spec.id,
                    label: items[idx].spec.label,
                    anchorX: items[idx].labelCenterX,
                    width: items[idx].width
                )
            }
            let spread = LevelSpreader.spreadHorizontalTags(
                tags,
                minGap: 6.0,
                minX: plot.minX,
                maxX: plotRight
            )
            for (pos, vIdx) in namedIndices.enumerated() {
                items[vIdx].labelCenterX = spread[pos].centerX.rounded()
            }
        }

        return items.map { item in
            let hasLabel = !item.spec.label.isEmpty
            let displaced = hasLabel && abs(item.labelCenterX - item.vx) > (item.width / 2.0 - 6.0)
            let path: String
            if displaced {
                let sign: Double = (item.vx >= item.labelCenterX) ? 1.0 : -1.0
                let elbowEndX = round1(item.labelCenterX + sign * (item.width / 2.0 - 3.0))
                path = "M\(PeekStageBuilder.svgNumber(item.vx)) \(PeekStageBuilder.svgNumber(plotBottom))V15H\(PeekStageBuilder.svgNumber(elbowEndX))"
            } else {
                path = "M\(PeekStageBuilder.svgNumber(item.vx)) \(PeekStageBuilder.svgNumber(plotBottom))V\(PeekStageBuilder.svgNumber(plot.minY))"
            }
            return PeekStagePlacedVerticalLine(
                id: item.spec.id,
                lineX: item.vx,
                labelCenterX: item.labelCenterX,
                labelWidth: item.width,
                tone: item.spec.tone,
                label: item.spec.label,
                hasElbow: displaced,
                path: path
            )
        }
    }
}

extension TradeDate {
    /// The weekday alone (`"Thu"`), as the time axis and the headlines write it.
    var weekdayWord: String {
        label.split(separator: ",").first.map(String.init) ?? shortLabel
    }
}
