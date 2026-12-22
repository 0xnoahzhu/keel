import Foundation
import KeelDomain

/// Playback speed multiplier for the 24-hour Day Replay bar (`1× / 10× / 60×`, `timeline.js` `SPEEDS`).
public enum ReplaySpeed: Int, Sendable, Hashable, Codable, CaseIterable {
    case x1 = 1
    case x10 = 10
    case x60 = 60

    public var label: String {
        "\(rawValue)\u{00D7}"
    }

    /// Simulated market minutes advanced per wall/clock second (`1`, `10`, `60`).
    public var minutesPerSecond: Int {
        rawValue
    }

    /// Discrete playhead step per timer tick (`timeline.js` line 32: `1` min @ `1.0 s`, `5` min @ `0.5 s`, `30` min @ `0.5 s`).
    public var stepMinutesPerTick: Int {
        switch self {
        case .x1: return 1
        case .x10: return 5
        case .x60: return 30
        }
    }

    /// Timer interval on `KeelClock` between playback ticks (`timeline.js` line 35).
    public var tickInterval: Duration {
        switch self {
        case .x1: return .milliseconds(1_000)
        case .x10, .x60: return .milliseconds(500)
        }
    }

    /// Next speed when cycling the compact speed button on narrow layouts (`timeline.js` line 124).
    public var nextSpeed: ReplaySpeed {
        switch self {
        case .x1: return .x10
        case .x10: return .x60
        case .x60: return .x1
        }
    }

    public func tooltip(localizer: Localizer = .english) -> String {
        switch self {
        case .x1:
            return localizer.string("replay.speed1xTooltip")
        case .x10, .x60:
            return localizer.format("replay.speedNxTooltip", rawValue)
        }
    }
}

/// Resolved time coordinate on the 24-hour trade-date replay axis (`HOURS-SPEC.md` §1 & §3, `timeline.js` `axisOf`, `core.js` `cal`).
///
/// Negative `relativeMinuteET` values (`-240..<0` for 8:00 PM–midnight, or `-360..<0` on Mondays from Sunday 6:00 PM)
/// map to `calendarDayOffset = tradeDayOffset - 1` and `calendarMinuteET = relativeMinuteET + 1440`.
public struct ReplayMoment: Sendable, Hashable, Codable {
    public let tradeDayOffset: Int
    public let relativeMinuteET: Int
    public let calendarDayOffset: Int
    public let calendarMinuteET: Int
    public let tradeDate: TradeDate
    public let timestamp: Date
    public let isLive: Bool

    /// `relativeMinuteET` counts from midnight of `tradeDate`; the offsets are calendar days from today's trade date `liveTradeDate`.
    public init(
        tradeDate: TradeDate,
        relativeMinuteET: Int,
        isLive: Bool,
        liveTradeDate: TradeDate
    ) {
        let dayDelta = Int(floor(Double(relativeMinuteET) / 1_440.0))
        let calendarDate = tradeDate.addingCalendarDays(dayDelta)
        self.tradeDate = tradeDate
        self.relativeMinuteET = relativeMinuteET
        self.tradeDayOffset = tradeDate.calendarDays(from: liveTradeDate)
        self.calendarDayOffset = calendarDate.calendarDays(from: liveTradeDate)
        self.calendarMinuteET = relativeMinuteET - dayDelta * 1_440
        self.timestamp = calendarDate.easternDate(minuteOfDay: relativeMinuteET - dayDelta * 1_440)
        self.isLive = isLive
    }

    public var formattedTimeET: String {
        "\(KeelFormat.timeOfDay(minute: calendarMinuteET)) ET"
    }
}

/// Session band along one 24-hour trade date (`8:00 PM` evening before to `8:00 PM` ET, `timeline.js` `bands`).
public struct ReplaySessionBand: Sendable, Hashable, Codable, Identifiable {
    public let session: SessionKind
    public let label: String
    public let startRelativeMinute: Int
    public let endRelativeMinute: Int
    public let timeRangeText: String
    public let x: Double
    public let width: Double
    public let showInlineName: Bool
    public let tooltip: String

    public var id: String { session.rawValue }
}

/// Linear coordinate axis for one trade date (`timeline.js` `axisOf`, `xOf`, `mOf`).
public struct ReplayAxis: Sendable, Hashable, Codable {
    public static let defaultEndMinuteET = 1_200 // 8:00 PM ET

    public let dayInfo: TradeDayInfo
    public let startMinute: Int
    public let endMinute: Int
    public let closedFromMinute: Int?

    public init(dayInfo: TradeDayInfo) {
        self.dayInfo = dayInfo
        self.endMinute = Self.defaultEndMinuteET
        if let first = dayInfo.sessions.first, let last = dayInfo.sessions.last {
            let endRel = last.endRelativeMinuteET
            self.startMinute = first.startRelativeMinuteET
            self.closedFromMinute = endRel < Self.defaultEndMinuteET ? endRel : nil
        } else {
            self.startMinute = -240
            self.closedFromMinute = nil
        }
    }

    public var spanMinutes: Int {
        max(1, endMinute - startMinute)
    }

    public func clamp(_ minute: Int) -> Int {
        min(endMinute, max(startMinute, minute))
    }

    public func xPosition(forRelativeMinute minute: Int, trackWidth: Double) -> Double {
        let clampedW = max(0.0, trackWidth)
        let ratio = Double(clamp(minute) - startMinute) / Double(spanMinutes)
        return (ratio * clampedW * 10.0).rounded() / 10.0
    }

    public func relativeMinute(atX x: Double, trackWidth: Double) -> Int {
        let safeW = max(1.0, trackWidth)
        let clampedX = min(safeW, max(0.0, x))
        let raw = Double(startMinute) + (clampedX / safeW) * Double(spanMinutes)
        return clamp(Int(raw.rounded()))
    }
}

/// De-collided event pin along the 24-hour Day Replay timeline (`timeline.js` `marks`).
public struct ReplayTimelineEventPin: Sendable, Hashable, Codable, Identifiable {
    public let event: ReplayTimelineEvent
    public let relativeMinuteET: Int
    public let trueX: Double
    public let spreadX: Double
    public let tooltip: String

    public var id: String { event.id }
}

/// Single weekday cell inside the monthly replay P&L calendar popover (`timeline.js` `calVals`, `FEATURE-SPEC.md` §3).
public struct ReplayCalendarDayViewModel: Sendable, Hashable, Codable, Identifiable {
    public let cell: ReplayCalendarCell
    /// Calendar days from today's trade date.
    public let dayOffset: Int
    public let formattedShortPnL: String
    public let intensityAlpha: Double
    public let sourceBadge: String?
    public let isToday: Bool
    public let isCurrentReplayDay: Bool
    public let isSelectable: Bool
    public let tooltip: String

    public var id: Int { dayOffset }
}

/// Monthly P&L calendar popover view model (`timeline.calendar`, `timeline.js` `calVals`).
public struct ReplayCalendarMonthViewModel: Sendable, Hashable, Codable {
    public let year: Int
    public let month: Int
    public let title: String
    public let canAdvanceToNextMonth: Bool
    public let weekdayHeaders: [String]
    public let weeks: [[ReplayCalendarDayViewModel]]
}

/// Recent trading-day row for quick replay switching (`timeline.js` `daysVals`).
public struct ReplayRecentDayItem: Sendable, Hashable, Codable, Identifiable {
    public let tradeDayOffset: Int
    public let label: String
    public let subtitle: String?
    public let formattedPnL: String
    public let isPositivePnL: Bool
    /// False for a day whose fills or prices are not known: its P&L is `—`.
    public let isPnLKnown: Bool
    public let sourceShortMark: String
    public let isCurrent: Bool

    public var id: Int { tradeDayOffset }
}

/// Immutable presentation snapshot of the 24-hour Day Replay bar (`timeline.js` `vals`).
public struct ReplayTimelineViewModel: Sendable, Hashable, Codable {
    public let moment: ReplayMoment
    public let axis: ReplayAxis
    public let dateLabel: String
    public let formattedDayPnL: String
    public let isPositiveDayPnL: Bool
    public let isDayPnLKnown: Bool
    public let eventsCountText: String
    public let timeLabelET: String
    public let liveOrBackButtonTitle: String
    public let isPlaying: Bool
    public let speed: ReplaySpeed
    public let isCollapsed: Bool
    public let areTradeDetailsVisible: Bool
    public let detailsToggleLabel: String
    public let canStepNextDay: Bool
    public let playheadX: Double
    public let futureRegionStartX: Double?
    public let sessionBands: [ReplaySessionBand]
    public let pnlCurvePoints: [ChartPoint]
    public let eventPins: [ReplayTimelineEventPin]
    public let recentDays: [ReplayRecentDayItem]
}

/// Serializable state slice of `ReplayEngine`.
public struct ReplayState: Sendable, Hashable, Codable {
    public var isReplaying: Bool
    /// The replayed trade date; `nil` while live.
    public var tradeDate: TradeDate?
    public var relativeMinuteET: Int
    public var isPlaying: Bool
    public var speed: ReplaySpeed
    public var isCollapsed: Bool
    /// The month the calendar shows; `nil` for the month of today's trade date.
    public var calendarMonth: ReplayCalendarMonth?

    public init(
        isReplaying: Bool = false,
        tradeDate: TradeDate? = nil,
        relativeMinuteET: Int = 0,
        isPlaying: Bool = false,
        speed: ReplaySpeed = .x1,
        isCollapsed: Bool = false,
        calendarMonth: ReplayCalendarMonth? = nil
    ) {
        self.isReplaying = isReplaying && tradeDate != nil
        self.tradeDate = isReplaying ? tradeDate : nil
        self.relativeMinuteET = relativeMinuteET
        self.isPlaying = isPlaying
        self.speed = speed
        self.isCollapsed = isCollapsed
        self.calendarMonth = calendarMonth
    }
}

/// A month of the replay calendar.
public struct ReplayCalendarMonth: Sendable, Hashable, Codable {
    public let year: Int
    public let month: Int

    public init(year: Int, month: Int) {
        self.year = year
        self.month = min(12, max(1, month))
    }

    public init(of date: TradeDate) {
        self.init(year: date.year, month: date.month)
    }

    fileprivate var index: Int { year * 12 + month - 1 }

    fileprivate init(index: Int) {
        self.init(year: index / 12, month: index % 12 + 1)
    }
}

/// Where the replay takes its numbers from: the bars, fills and messages the store has. `nil` is what is not known (yet).
@MainActor
public protocol ReplayDataSource: AnyObject {
    /// Trading days, half days and sessions, with the real ones of past days where the broker gave them.
    var replaySchedule: SessionSchedule { get }
    func replayAccount(at moment: ReplayMoment) -> ReplayAccountPoint?
    func replayPositions(at moment: ReplayMoment) -> [Position]?
    func replayQuote(symbol: String, at moment: ReplayMoment) -> Quote?
    /// The P&L of the whole trade date, today's so far.
    func replayDayPnL(on tradeDate: TradeDate) -> Double?
    /// The day P&L at each of `minutes`, counted from midnight of `tradeDate`.
    func replayDayPnLCurve(on tradeDate: TradeDate, minutes: [Int]) -> [Double?]
    /// The marks of a trade date, oldest first.
    func replayEvents(on tradeDate: TradeDate) -> [ReplayTimelineEvent]
    /// Who the fills of a trade date came from; `nil` when they are not known.
    func replayDaySource(of tradeDate: TradeDate) -> DataSourceTag?
}

/// Deterministic 24-hour Day Replay state machine (`FEATURE-SPEC.md` §3 & §8, `HOURS-SPEC.md` §1 & §3, `timeline.js`, `core.js`).
///
/// - Operates on trade dates (`8:00 PM` ET evening before to `8:00 PM` ET; Sunday `6:00 PM` ET for Mondays).
/// - Steps playback at `1×` (`1 min / 1.0 s`), `10×` (`5 min / 0.5 s`), and `60×` (`30 min / 0.5 s`).
/// - Gates order submission/modification/cancellation while replaying without pausing live `AlertEvaluator` ticks in `KeelStore`.
/// - Enforces `T23` / `ANSWERS.md`: replayed past days (`tradeDayOffset < 0`) never carry cancelled-order records or pins.
@MainActor
public final class ReplayEngine {
    public private(set) var state: ReplayState
    public private(set) var liveTradeDate: TradeDate
    /// Bars, fills and marks; the store's (`ReplayHistorySource`).
    public var source: (any ReplayDataSource)?
    /// Called after the replayed trade date changed, or the replay began or ended.
    public var onTradeDateChange: (@MainActor () -> Void)?
    /// Called with the trade date that ended, after the 8:00 PM roll.
    public var onLiveTradeDateChange: (@MainActor (TradeDate) -> Void)?
    private var liveNowRelativeMinuteET: Int

    public init(initialState: ReplayState = ReplayState(), now: Date) {
        self.state = initialState
        self.liveTradeDate = SessionSchedule.usEquities.tradeDate(at: now)
        self.liveNowRelativeMinuteET = 0
        updateLiveClock(date: now)
    }

    public var isReplaying: Bool { state.isReplaying }
    public var isPlaying: Bool { state.isPlaying }
    public var speed: ReplaySpeed { state.speed }
    public var isCollapsed: Bool { state.isCollapsed }
    public var liveRelativeMinuteET: Int { liveNowRelativeMinuteET }

    /// The trade date on the replay bar: the replayed one, or today's.
    public var shownTradeDate: TradeDate { state.tradeDate ?? liveTradeDate }

    public var moment: ReplayMoment {
        ReplayMoment(
            tradeDate: shownTradeDate,
            relativeMinuteET: state.isReplaying ? state.relativeMinuteET : liveNowRelativeMinuteET,
            isLive: !state.isReplaying,
            liveTradeDate: liveTradeDate
        )
    }

    private var schedule: SessionSchedule { source?.replaySchedule ?? .usEquities }

    private var calendar: TradingCalendar {
        TradingCalendar(
            schedule: schedule,
            fixedNow: liveTradeDate.easternDate(minuteOfDay: min(liveNowRelativeMinuteET, TradeDate.rollMinuteET - 1))
        )
    }

    /// The time axis of the trade date `tradeDayOffset` calendar days from today's.
    public func axis(forTradeDayOffset tradeDayOffset: Int) -> ReplayAxis {
        axis(for: liveTradeDate.addingCalendarDays(tradeDayOffset))
    }

    public func axis(for tradeDate: TradeDate) -> ReplayAxis {
        ReplayAxis(dayInfo: calendar.dayInfo(for: tradeDate))
    }

    /// Updates the live reference minute on today's trade date as `KeelClock` advances.
    public func updateLiveClock(date: Date) {
        let wall = EasternWallTime(date: date)
        let tradeDate = SessionSchedule.usEquities.tradeDate(at: date)
        let relMinute = wall.calendarDate.calendarDays(from: tradeDate) * 1_440 + wall.minuteOfDay
        let clampedLive = min(ReplayAxis.defaultEndMinuteET, max(-360, relMinute))
        let previous = liveTradeDate
        liveNowRelativeMinuteET = clampedLive
        liveTradeDate = tradeDate
        if !state.isReplaying {
            state.relativeMinuteET = clampedLive
        }
        if tradeDate > previous {
            onLiveTradeDateChange?(previous)
        }
    }

    /// Jumps to a past trading day or an earlier minute on today's trade date (`core.js` `ACT.replay`, `timeline.js` `go`).
    ///
    /// If `dayOffset == 0` and `minuteET >= liveRelativeMinuteET`, automatically returns to Live (`Back to Today`).
    @discardableResult
    public func enterReplay(dayOffset: Int? = nil, relativeMinuteET: Int? = nil) -> Bool {
        enterReplay(tradeDate: liveTradeDate.addingCalendarDays(min(0, dayOffset ?? -1)), relativeMinuteET: relativeMinuteET)
    }

    /// Jumps to `tradeDate`, or to the trading day before it when it is none.
    @discardableResult
    public func enterReplay(tradeDate requested: TradeDate, relativeMinuteET: Int? = nil) -> Bool {
        guard let day = resolveTradingDay(startingAt: min(requested, liveTradeDate), direction: -1) else {
            return false
        }
        let axis = axis(for: day)
        let defaultMinute = day == liveTradeDate ? 570 : (axis.dayInfo.closeMinuteET ?? 960)
        let clampedMinute = axis.clamp(relativeMinuteET ?? defaultMinute)
        if day == liveTradeDate && clampedMinute >= liveNowRelativeMinuteET {
            return returnToLive()
        }
        if state.isReplaying && state.tradeDate == day && state.relativeMinuteET == clampedMinute {
            return false
        }
        let isOtherDay = state.tradeDate != day
        state.isReplaying = true
        state.tradeDate = day
        state.relativeMinuteET = clampedMinute
        state.calendarMonth = ReplayCalendarMonth(of: day)
        if isOtherDay {
            onTradeDateChange?()
        }
        return true
    }

    /// Exits Day Replay and returns to live market tracking (`Back to Today`, `core.js` `ACT.live`).
    @discardableResult
    public func returnToLive() -> Bool {
        let wasReplaying = state.isReplaying
        let wasActive = wasReplaying || state.isPlaying
        state.isPlaying = false
        state.isReplaying = false
        state.tradeDate = nil
        state.relativeMinuteET = liveNowRelativeMinuteET
        state.calendarMonth = nil
        if wasReplaying {
            onTradeDateChange?()
        }
        return wasActive
    }

    /// Steps to the previous (`-1`, `⌥←`) or next (`+1`, `⌥→`) trading day, skipping weekends and market holidays (`core.js` `ACT.stepDay`).
    @discardableResult
    public func stepTradingDay(_ direction: Int) -> Bool {
        let stepDir = direction < 0 ? -1 : (direction > 0 ? 1 : 0)
        guard stepDir != 0 else { return false }
        state.isPlaying = false
        let base = shownTradeDate.addingCalendarDays(stepDir)
        guard let nextDay = resolveTradingDay(startingAt: base, direction: stepDir) else {
            return false
        }
        if nextDay == liveTradeDate {
            return returnToLive()
        }
        return enterReplay(tradeDate: nextDay, relativeMinuteET: state.isReplaying ? state.relativeMinuteET : nil)
    }

    /// Scrubs the playhead by `deltaMinutes` (`±5` min on `←/→`, `±60` min on `⇧←/⇧→`, `timeline.js` line 172).
    @discardableResult
    public func stepMinutes(_ deltaMinutes: Int) -> Bool {
        guard deltaMinutes != 0 else { return false }
        state.isPlaying = false
        let currentMin = state.isReplaying ? state.relativeMinuteET : liveNowRelativeMinuteET
        return enterReplay(tradeDate: shownTradeDate, relativeMinuteET: currentMin + deltaMinutes)
    }

    /// Sets the playback speed (`1×`, `10×`, `60×`).
    public func setSpeed(_ speed: ReplaySpeed) {
        state.speed = speed
    }

    /// Cycles playback speed (`1× -> 10× -> 60× -> 1×`).
    public func cycleSpeed() {
        state.speed = state.speed.nextSpeed
    }

    /// Starts or pauses replay playback (`timeline.js` `play`).
    @discardableResult
    public func togglePlay() -> Bool {
        if state.isPlaying {
            return pause()
        }
        return startPlaying()
    }

    /// Starts replay playback from the current playhead (or from the start of today's trade date `-240` / `-360` when currently Live, matching `timeline.js` line 40).
    @discardableResult
    public func startPlaying() -> Bool {
        if state.isPlaying { return false }
        let day = shownTradeDate
        let axis = axis(for: day)
        if !state.isReplaying || state.relativeMinuteET >= axis.endMinute {
            _ = enterReplay(tradeDate: day, relativeMinuteET: axis.startMinute)
        }
        guard state.isReplaying else { return false }
        state.isPlaying = true
        return true
    }

    /// Pauses active replay playback (`Esc` rung when playing, `timeline.js` `stop`).
    @discardableResult
    public func pause() -> Bool {
        guard state.isPlaying else { return false }
        state.isPlaying = false
        return true
    }

    /// Advances one playback timer step (`+1` min at `1×`, `+5` min at `10×`, `+30` min at `60×`; `timeline.js` `tickPlay`).
    ///
    /// Returns `true` if playback continues, or `false` when the end of the day (or live `now` on today) is reached and playback stops.
    @discardableResult
    public func stepPlaybackTick() -> Bool {
        guard state.isPlaying, state.isReplaying else { return false }
        let day = shownTradeDate
        let axis = axis(for: day)
        let nextMinute = state.relativeMinuteET + state.speed.stepMinutesPerTick

        if day == liveTradeDate && nextMinute >= liveNowRelativeMinuteET {
            _ = returnToLive()
            return false
        }
        if nextMinute >= axis.endMinute {
            state.relativeMinuteET = axis.endMinute
            state.isPlaying = false
            return false
        }
        state.relativeMinuteET = axis.clamp(nextMinute)
        return true
    }

    public func setCollapsed(_ collapsed: Bool) {
        state.isCollapsed = collapsed
    }

    public func toggleCollapsed() {
        state.isCollapsed.toggle()
    }

    public func stepCalendarMonth(_ deltaMonths: Int) {
        guard deltaMonths != 0 else { return }
        let live = ReplayCalendarMonth(of: liveTradeDate)
        let wanted = (state.calendarMonth ?? live).index + deltaMonths
        state.calendarMonth = ReplayCalendarMonth(
            index: min(live.index, max(live.index - 12 * Self.reachableYears, wanted))
        )
    }

    // MARK: - Trading Gate & Replayed Projections

    /// Returns the replay trade gate (`isAllowed == false` while replaying, with verbatim mockup wording).
    public func tradeGate(phraseBook: PhraseBook = .english) -> TradeActionGate {
        guard state.isReplaying else { return .allowed }
        let m = moment
        let dayLabel = calendar.dayInfo(for: m.tradeDate).label
        return phraseBook.tradeGate(
            isLocked: false,
            isReplaying: true,
            replayDayOffset: m.tradeDayOffset,
            replayDayLabel: dayLabel,
            replayCalendarMinuteET: m.calendarMinuteET,
            isConnected: true,
            isReadOnly: false
        )
    }

    /// The account at the playhead. Its amounts are not a number (`—`) when the fills or the prices of that day are not known.
    public func replayedAccount() -> ReplayAccountPoint {
        let m = moment
        return source?.replayAccount(at: m) ?? ReplayAccountPoint(
            dayOffset: m.calendarDayOffset,
            minuteET: m.calendarMinuteET,
            tradeDayOffset: m.tradeDayOffset,
            timestamp: m.timestamp,
            netLiquidation: .nan,
            dayPnL: .nan,
            realizedPnL: .nan,
            isTradingDay: schedule.isTradingDay(m.tradeDate)
        )
    }

    /// The positions at the playhead; none when they are not known (`replayedAccount().isKnown` tells the two apart).
    public func replayedPositions() -> [Position] {
        source?.replayPositions(at: moment) ?? []
    }

    /// Reconstructs a historical `Quote` at the current replay playhead (`core.js` `pastQ`).
    public func replayedQuote(for rawSymbol: String) -> Quote? {
        source?.replayQuote(symbol: rawSymbol, at: moment)
    }

    /// Returns timeline events for the active trade date, filtering future events of today and omitting cancelled orders on past days (`T23`).
    public func timelineEvents() -> [ReplayTimelineEvent] {
        let day = shownTradeDate
        let isToday = day == liveTradeDate
        let axis = axis(for: day)
        return (source?.replayEvents(on: day) ?? []).filter { event in
            if !isToday && event.kind == .cancel {
                return false
            }
            let minute = relativeMinute(of: event, on: day)
            return minute >= axis.startMinute && minute <= (isToday ? liveNowRelativeMinuteET : axis.endMinute)
        }
    }

    private func relativeMinute(of event: ReplayTimelineEvent, on day: TradeDate) -> Int {
        (event.dayOffset - day.calendarDays(from: liveTradeDate)) * 1_440 + event.minuteET
    }

    /// Builds the immutable presentation model for the 24-hour Day Replay bar (`timeline.js` `vals`).
    public func timelineViewModel(
        trackWidth: Double = 876.0,
        trackHeight: Double = 50.0,
        liveDayPnL: Double? = nil,
        areTradeDetailsVisible: Bool = true,
        localizer: Localizer = .english
    ) -> ReplayTimelineViewModel {
        let phraseBook = PhraseBook(localizer: localizer)
        let m = moment
        let day = m.tradeDate
        let isToday = day == liveTradeDate
        let axis = axis(for: day)
        let safeW = max(120.0, trackWidth)
        let safeH = max(20.0, trackHeight)

        let bands: [ReplaySessionBand] = axis.dayInfo.sessions.map { ses in
            let fromRel = ses.startRelativeMinuteET
            let toRel = ses.endRelativeMinuteET
            let x0 = axis.xPosition(forRelativeMinute: fromRel, trackWidth: safeW)
            let x1 = axis.xPosition(forRelativeMinute: toRel, trackWidth: safeW)
            let bandW = max(1.0, x1 - x0)
            let name = phraseBook.sessionName(ses.session)
            return ReplaySessionBand(
                session: ses.session,
                label: name,
                startRelativeMinute: fromRel,
                endRelativeMinute: toRel,
                timeRangeText: ses.timeRangeText,
                x: x0,
                width: bandW,
                showInlineName: bandW > 64.0,
                tooltip: "\(name) \u{00B7} \(ses.timeRangeText) ET"
            )
        }

        let curveUntil = isToday ? liveNowRelativeMinuteET : (axis.closedFromMinute ?? axis.endMinute)
        let sampleMinutes = Array(stride(from: axis.startMinute, through: max(axis.startMinute, curveUntil), by: 15))
        let curve = source?.replayDayPnLCurve(on: day, minutes: sampleMinutes) ?? []
        let rawSamples: [(min: Int, pnl: Double)] = zip(sampleMinutes, curve).compactMap { minute, pnl in
            pnl.map { (min: minute, pnl: $0) }
        }
        let maxAbsPnL = max(1.0, rawSamples.map { abs($0.pnl) }.max() ?? 1.0)
        let midY = safeH / 2.0
        let scaleK = (safeH / 2.0 - 3.0) / maxAbsPnL
        let curvePoints: [ChartPoint] = rawSamples.map { sample in
            let px = axis.xPosition(forRelativeMinute: sample.min, trackWidth: safeW)
            let py = ((midY - sample.pnl * scaleK) * 10.0).rounded() / 10.0
            return ChartPoint(x: px, y: py)
        }

        let activeEvents = timelineEvents()
        let rawPositions = activeEvents.map { ev -> Double in
            let rel = relativeMinute(of: ev, on: day)
            return axis.xPosition(forRelativeMinute: rel, trackWidth: safeW)
        }
        let spreadPositions = LevelSpreader.spread(
            rawPositions,
            minGap: 18.0,
            bounds: 6.0...max(6.0, safeW - 6.0)
        )
        let pins: [ReplayTimelineEventPin] = activeEvents.enumerated().map { index, ev in
            let rel = relativeMinute(of: ev, on: day)
            let tx = rawPositions[index]
            let sx = index < spreadPositions.count ? spreadPositions[index] : tx
            let hm = KeelFormat.timeOfDay(minute: ((rel % 1_440) + 1_440) % 1_440)
            return ReplayTimelineEventPin(
                event: ev,
                relativeMinuteET: rel,
                trueX: tx,
                spreadX: sx,
                tooltip: "\(hm) ET \u{00B7} \(ev.text)"
            )
        }

        let dayPnL: Double? = isToday && !state.isReplaying
            ? (liveDayPnL ?? source?.replayDayPnL(on: day))
            : replayedAccount().dayPnL
        let knownDayPnL = dayPnL.flatMap { $0.isFinite ? $0 : nil }

        let evCount = activeEvents.count
        let evText = localizer.format(
            evCount == 1 ? "replay.eventsOne" : "replay.eventsMany",
            evCount
        )
        let playheadX = axis.xPosition(forRelativeMinute: m.relativeMinuteET, trackWidth: safeW)
        let futureStart = isToday ? axis.xPosition(forRelativeMinute: liveNowRelativeMinuteET, trackWidth: safeW) : nil

        let dayNames = WorkspaceDayNames(language: localizer.language)
        let calendar = calendar
        let recentDays: [ReplayRecentDayItem] = calendar.tradingDays(count: 7, endingAt: liveTradeDate).reversed().map { date in
            let isLiveDay = date == liveTradeDate
            let info = calendar.dayInfo(for: date)
            let pnl = isLiveDay && !state.isReplaying
                ? (liveDayPnL ?? source?.replayDayPnL(on: date))
                : source?.replayDayPnL(on: date)
            let mark: String
            switch isLiveDay ? .ibGateway : source?.replayDaySource(of: date) {
            case .ibGateway: mark = "IB"
            case .recordedByKeel: mark = "Keel"
            case .ibStatement: mark = localizer.string("replay.sourceStmtShort")
            case nil: mark = ""
            }
            return ReplayRecentDayItem(
                tradeDayOffset: date.calendarDays(from: liveTradeDate),
                label: isLiveDay ? localizer.string("replay.live") : dayNames.translated(info.label),
                subtitle: isLiveDay
                    ? localizer.format("replay.todayDate", dayNames.translated(info.shortLabel))
                    : nil,
                formattedPnL: KeelFormat.signed(pnl, decimals: 0),
                isPositivePnL: (pnl ?? 0) >= 0,
                isPnLKnown: pnl != nil,
                sourceShortMark: mark,
                isCurrent: isLiveDay ? !state.isReplaying || day == date : state.isReplaying && day == date
            )
        }

        return ReplayTimelineViewModel(
            moment: m,
            axis: axis,
            dateLabel: dayNames.translated(axis.dayInfo.label),
            formattedDayPnL: KeelFormat.signed(knownDayPnL, decimals: 2),
            isPositiveDayPnL: (knownDayPnL ?? 0) >= 0,
            isDayPnLKnown: knownDayPnL != nil,
            eventsCountText: evText,
            timeLabelET: m.formattedTimeET,
            liveOrBackButtonTitle: m.isLive
                ? localizer.string("replay.live")
                : localizer.string("replay.backToToday"),
            isPlaying: state.isPlaying,
            speed: state.speed,
            isCollapsed: state.isCollapsed,
            areTradeDetailsVisible: areTradeDetailsVisible,
            detailsToggleLabel: localizer.string(
                areTradeDetailsVisible ? "replay.hideDetailsLabel" : "replay.showDetailsLabel"
            ),
            canStepNextDay: state.isReplaying,
            playheadX: playheadX,
            futureRegionStartX: futureStart,
            sessionBands: bands,
            pnlCurvePoints: curvePoints,
            eventPins: pins,
            recentDays: recentDays
        )
    }

    /// Builds the monthly P&L calendar popover view model (`timeline.js` `calVals`).
    public func calendarViewModel(localizer: Localizer = .english) -> ReplayCalendarMonthViewModel {
        let phraseBook = PhraseBook(localizer: localizer)
        let dayNames = WorkspaceDayNames(language: localizer.language)
        let calendar = calendar
        let live = ReplayCalendarMonth(of: liveTradeDate)
        let shown = state.calendarMonth ?? live
        let grid = calendar.replayCalendar(year: shown.year, month: shown.month, dayPnLByDate: [:]).flatMap { $0 }
        var pnlByDate: [TradeDate: Double] = [:]
        for cell in grid where cell.isTradingDay && cell.tradeDate <= liveTradeDate {
            pnlByDate[cell.tradeDate] = source?.replayDayPnL(on: cell.tradeDate)
        }
        let rawWeeks = calendar.replayCalendar(year: shown.year, month: shown.month, dayPnLByDate: pnlByDate)
        let maxAbs = max(1.0, pnlByDate.values.map(abs).max() ?? 1.0)

        let activeDate = shownTradeDate
        var weekdayRows: [[ReplayCalendarDayViewModel]] = []
        for week in rawWeeks where week.count >= 6 {
            let monToFri = Array(week[1...5])
            guard monToFri.contains(where: \.isInDisplayedMonth) else { continue }
            let mapped = monToFri.map { cell -> ReplayCalendarDayViewModel in
                let isPast = cell.tradeDate <= liveTradeDate
                let hasRecord = (cell.dayPnL != nil && isPast && cell.isTradingDay)
                let pnlValue = cell.dayPnL ?? 0.0
                let shortPnL: String
                if hasRecord {
                    if abs(pnlValue) >= 1_000.0 {
                        let sign = pnlValue > 0 ? "+" : (pnlValue < 0 ? KeelFormat.minusSign : "")
                        shortPnL = "\(sign)\(KeelFormat.decimal(abs(pnlValue) / 1_000.0, decimals: 1))K"
                    } else {
                        shortPnL = KeelFormat.signed(pnlValue, decimals: 0)
                    }
                } else if cell.holidayName != nil {
                    shortPnL = ""
                } else if cell.isTradingDay && isPast {
                    shortPnL = localizer.string("replay.noRecord")
                } else {
                    shortPnL = ""
                }

                let alpha = hasRecord ? (((0.10 + 0.45 * abs(pnlValue) / maxAbs) * 100.0).rounded() / 100.0) : 0.0
                let info = (cell.isTradingDay && isPast) ? calendar.dayInfo(for: cell.tradeDate) : nil
                let daySource = info.flatMap { source?.replayDaySource(of: $0.tradeDate) }
                let srcBadge = (daySource == .ibStatement) ? phraseBook.statement : nil

                let tip: String
                if let holiday = cell.holidayName {
                    tip = localizer.format("replay.marketsClosed", holiday)
                } else if !cell.isTradingDay {
                    tip = ""
                } else if !isPast {
                    tip = localizer.string("replay.notTradedYet")
                } else {
                    var parts: [String] = []
                    if let info {
                        let dayLabel = dayNames.translated(info.label)
                        if hasRecord {
                            parts.append("\(dayLabel): \(localizer.string("peek.word.dayPnL")) \(KeelFormat.signed(pnlValue, decimals: 2))")
                        } else {
                            parts.append("\(dayLabel): \(localizer.string("replay.noRecord"))")
                        }
                    }
                    if cell.isHalfDay {
                        parts.append(localizer.string("replay.halfDayCloses"))
                    }
                    if let daySource {
                        parts.append("\(daySource.label): \(daySource.note)")
                    }
                    tip = parts.joined(separator: ". ")
                }

                return ReplayCalendarDayViewModel(
                    cell: cell,
                    dayOffset: cell.tradeDate.calendarDays(from: liveTradeDate),
                    formattedShortPnL: shortPnL,
                    intensityAlpha: alpha,
                    sourceBadge: srcBadge,
                    isToday: cell.tradeDate == liveTradeDate,
                    isCurrentReplayDay: state.isReplaying && cell.tradeDate == activeDate,
                    isSelectable: cell.isTradingDay && isPast,
                    tooltip: tip
                )
            }
            weekdayRows.append(mapped)
        }

        return ReplayCalendarMonthViewModel(
            year: shown.year,
            month: shown.month,
            title: dayNames.monthAndYear(year: shown.year, month: shown.month),
            canAdvanceToNextMonth: shown.index < live.index,
            weekdayHeaders: ["Mon", "Tue", "Wed", "Thu", "Fri"].map(dayNames.translated),
            weeks: weekdayRows
        )
    }

    // MARK: - Trading-Day Search Helper

    /// How far back a day can be chosen.
    public static let reachableYears = 2

    private func resolveTradingDay(startingAt date: TradeDate, direction: Int) -> TradeDate? {
        let step = direction < 0 ? -1 : 1
        let schedule = schedule
        let earliest = liveTradeDate.addingCalendarDays(-366 * Self.reachableYears)
        var candidate = date
        for _ in 0..<14 {
            guard candidate <= liveTradeDate, candidate >= earliest else { return nil }
            if schedule.isTradingDay(candidate) { return candidate }
            candidate = candidate.addingCalendarDays(step)
        }
        return nil
    }
}
