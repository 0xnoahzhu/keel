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
/// Negative `relativeMinuteET` values (`-240..<0` for 8:00 PM–midnight, from `-3_120` on for a Monday that begins on Friday at 8:00 PM)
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
        let moment = calendarDate.easternDate(minuteOfDay: relativeMinuteET - dayDelta * 1_440)
        // At 8:00 PM the next trade date begins. The end of a replayed day still belongs to it, with the session and the prices it ended with.
        self.timestamp = !isLive && relativeMinuteET >= ReplayAxis.defaultEndMinuteET ? moment.addingTimeInterval(-BarStatistics.lastInstant) : moment
        self.isLive = isLive
    }

    /// The day on the calendar that `calendarMinuteET` belongs to: 11:45 PM of the evening that opens a trade date is the day before.
    public var calendarDate: TradeDate { tradeDate.addingCalendarDays(calendarDayOffset - tradeDayOffset) }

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

/// Coordinate axis for one trade date (`timeline.js` `axisOf`, `xOf`, `mOf`): minutes are equally wide, but the weekend before a Monday
/// is one short block, as wide as seven hours (`HOURS-SPEC.md` §3).
public struct ReplayAxis: Sendable, Hashable, Codable {
    public static let defaultEndMinuteET = 1_200 // 8:00 PM ET

    public let dayInfo: TradeDayInfo
    public let startMinute: Int
    public let endMinute: Int
    public let closedFromMinute: Int?
    /// Where the weekend at the beginning of the axis ends; `nil` for a day without one.
    public let weekendEndMinute: Int?

    public init(dayInfo: TradeDayInfo) {
        self.dayInfo = dayInfo
        self.weekendEndMinute = dayInfo.sessions.first.flatMap { $0.session == .weekend ? $0.endRelativeMinuteET : nil }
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

    /// Minutes of width that a weekend takes, however long it lasts.
    private static let weekendWidth = CoverageBar.weekendWidthMinutes

    /// The length of the axis, the weekend counted as wide as it is drawn.
    private var drawnSpan: Double {
        guard let weekendEndMinute else { return Double(spanMinutes) }
        return Self.weekendWidth + Double(max(1, endMinute - weekendEndMinute))
    }

    public func xPosition(forRelativeMinute minute: Int, trackWidth: Double) -> Double {
        let clampedW = max(0.0, trackWidth)
        let ratio = drawnMinutes(until: Double(clamp(minute))) / drawnSpan
        return (ratio * clampedW * 10.0).rounded() / 10.0
    }

    private func drawnMinutes(until minute: Double) -> Double {
        guard let weekendEndMinute else { return minute - Double(startMinute) }
        let (start, end) = (Double(startMinute), Double(weekendEndMinute))
        return minute < end ? (minute - start) / (end - start) * Self.weekendWidth : Self.weekendWidth + minute - end
    }

    /// A weekend has two days and more, so a time in it needs its day.
    func isInWeekend(_ minute: Int) -> Bool { weekendEndMinute.map { minute < $0 } ?? false }

    /// The minutes at which a curve is drawn: a quarter of an hour apart, in the short block of a weekend as many as in seven hours.
    func sampleMinutes(until end: Int) -> [Int] {
        guard let weekendEndMinute else { return Array(stride(from: startMinute, through: max(startMinute, end), by: 15)) }
        let step = max(15, Int(Double(15 * (weekendEndMinute - startMinute)) / Self.weekendWidth))
        return Array(stride(from: startMinute, to: min(weekendEndMinute, max(startMinute + 1, end + 1)), by: step))
            + Array(stride(from: weekendEndMinute, through: end, by: 15))
    }

    public func relativeMinute(atX x: Double, trackWidth: Double) -> Int {
        let safeW = max(1.0, trackWidth)
        let drawn = min(safeW, max(0.0, x)) / safeW * drawnSpan
        guard let weekendEndMinute else { return clamp(Int((Double(startMinute) + drawn).rounded())) }
        let (start, end) = (Double(startMinute), Double(weekendEndMinute))
        let raw = drawn < Self.weekendWidth ? start + drawn / Self.weekendWidth * (end - start) : end + drawn - Self.weekendWidth
        return clamp(Int(raw.rounded()))
    }
}

/// Event pin along the 24-hour Day Replay timeline (`timeline.js` `marks`).
public struct ReplayTimelineEventPin: Sendable, Hashable, Codable, Identifiable {
    public let event: ReplayTimelineEvent
    public let relativeMinuteET: Int
    public let trueX: Double
    public let tooltip: String

    public var id: String { event.id }
}

/// One weekday in the calendar of the replay (`timeline.js` `calVals`): a dot marks a day with trades.
public struct ReplayCalendarDayViewModel: Sendable, Hashable, Codable, Identifiable {
    public let cell: ReplayCalendarCell
    /// Calendar days from today's trade date.
    public let dayOffset: Int
    /// Trades of the history on that trade date; today, the fills since midnight.
    public let tradeCount: Int
    public let isToday: Bool
    public let isCurrentReplayDay: Bool
    public let isSelectable: Bool
    public let tooltip: String

    public var id: Int { dayOffset }
}

/// The month that the calendar of the replay shows (`timeline.calendar`, `timeline.js` `calVals`).
public struct ReplayCalendarMonthViewModel: Sendable, Hashable, Codable {
    public let year: Int
    public let month: Int
    public let title: String
    public let canAdvanceToNextMonth: Bool
    public let weekdayHeaders: [String]
    public let weeks: [[ReplayCalendarDayViewModel]]
}

/// Immutable presentation snapshot of the 24-hour Day Replay bar (`timeline.js` `vals`).
public struct ReplayTimelineViewModel: Sendable, Hashable, Codable {
    public let moment: ReplayMoment
    public let axis: ReplayAxis
    public let dateLabel: String
    public let formattedDayPnL: String
    public let isPositiveDayPnL: Bool
    public let isZeroDayPnL: Bool
    public let isDayPnLKnown: Bool
    public let eventsCountText: String
    public let timeLabelET: String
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
    /// The parts of the shown trade date without a connection, in minutes like those of the axis (`JN4-S-X2`).
    public var interruptions: [ClosedRange<Int>] = []
    /// The longest texts `timeLabelET` can have on this trade date: the track keeps its width while the playhead moves.
    public var longestTimeLabels: [String] = []
    /// The date labels the date button can take on this trade date (e.g. Fri/Sat/Sun/Mon when a weekend is on the track) so dragging never shifts the track (`A198`).
    public var longestDateLabels: [String] = []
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
    /// The day P&L at each of `minutes`, counted from midnight of `tradeDate`.
    func replayDayPnLCurve(on tradeDate: TradeDate, minutes: [Int]) -> [Double?]
    func replayDayPnLByMinute(on tradeDate: TradeDate, minutes: [Int]) -> [Double?]
    /// The marks of a trade date, oldest first.
    func replayEvents(on tradeDate: TradeDate) -> [ReplayTimelineEvent]
    /// When the connection was away, whatever day the entries about it stand on.
    func replayInterruptions() -> [DateInterval]
    /// The trades that Keel knows of a trade date: those of the history, and the fills of today.
    func replayTradeCount(on tradeDate: TradeDate) -> Int
}

extension ReplayDataSource {
    public func replayInterruptions() -> [DateInterval] { [] }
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
        // A trade date begins on the evening before, that of a Monday with the weekend on Friday evening.
        let clampedLive = min(ReplayAxis.defaultEndMinuteET, relMinute)
        liveNowRelativeMinuteET = clampedLive
        liveTradeDate = tradeDate
        if !state.isReplaying {
            state.relativeMinuteET = clampedLive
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

    /// Starts replay playback from the current playhead (or from the start of today's trade date when currently Live, matching `timeline.js` line 40).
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
        let dayLabel = m.calendarDate.label
        return phraseBook.tradeGate(
            isLocked: false,
            isReplaying: true,
            replayDayOffset: m.calendarDayOffset,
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

    /// Whether the fills say what was held at the playhead. A price that is missing changes nothing about it (`A108`).
    public var arePositionsKnown: Bool { source?.replayPositions(at: moment) != nil }

    /// The positions at the playhead; none when they are not known (`arePositionsKnown` tells the two apart). One without a price has none.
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

    /// Each trade date has its own part of an interruption that reaches over its end.
    private func interruptions(on day: TradeDate, axis: ReplayAxis) -> [ClosedRange<Int>] {
        func minute(_ instant: Date) -> Int {
            let wall = EasternWallTime(date: instant)
            return wall.calendarDate.calendarDays(from: day) * 1_440 + wall.minuteOfDay
        }
        return (source?.replayInterruptions() ?? []).compactMap { gap in
            let (start, end) = (max(axis.startMinute, minute(gap.start)), min(axis.endMinute, minute(gap.end)))
            guard end >= start, minute(gap.start) < axis.endMinute, minute(gap.end) >= axis.startMinute else { return nil }
            return start...end
        }
    }

    private func relativeMinute(of event: ReplayTimelineEvent, on day: TradeDate) -> Int {
        (event.dayOffset - day.calendarDays(from: liveTradeDate)) * 1_440 + event.minuteET
    }

    /// The last minute of `day` that has a day P&L: now, or the close.
    func lastKnownMinute(of day: TradeDate, on axis: ReplayAxis) -> Int {
        day == liveTradeDate ? liveNowRelativeMinuteET : (axis.closedFromMinute ?? axis.endMinute)
    }

    /// The day P&L of the running trade date as the curve of the bar has it, oldest first; empty while it is not known.
    func courseOfToday() -> [Double] {
        let axis = axis(for: liveTradeDate)
        let minutes = axis.sampleMinutes(until: lastKnownMinute(of: liveTradeDate, on: axis))
        return (source?.replayDayPnLCurve(on: liveTradeDate, minutes: minutes) ?? []).compactMap(\.self)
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
        let phrases = TradingPhrases(localizer: localizer, today: liveTradeDate)
        let isToday = day == liveTradeDate
        let axis = axis(for: day)
        let safeW = max(44.0, trackWidth)
        let safeH = max(20.0, trackHeight)

        let shownClock = localizer.clock
        let isDefaultClock = shownClock.isDefault
        func instant(atRelativeMinute rel: Int) -> Date {
            let dayDelta = Int(floor(Double(rel) / 1_440.0))
            let calDate = day.addingCalendarDays(dayDelta)
            return calDate.easternDate(minuteOfDay: rel - dayDelta * 1_440)
        }
        func formatReplayTime(at date: Date, inWeekend: Bool) -> String {
            let localWall = shownClock.wallTime(of: date)
            let hm = shownClock.time(minute: localWall.minuteOfDay)
            let showWeekday = inWeekend || (!shownClock.isNewYork && localWall.date != day)
            let body = showWeekday ? "\(localizer.shortWeekday(localWall.date.weekday)) \(hm)" : hm
            return shownClock.withZone(body, isChinese: localizer.isChinese)
        }

        let bands: [ReplaySessionBand] = axis.dayInfo.sessions.map { ses in
            let fromRel = ses.startRelativeMinuteET
            let toRel = ses.endRelativeMinuteET
            let x0 = axis.xPosition(forRelativeMinute: fromRel, trackWidth: safeW)
            let x1 = axis.xPosition(forRelativeMinute: toRel, trackWidth: safeW)
            let bandW = min(max(0.0, safeW - x0), max(1.0, x1 - x0))
            let name = phraseBook.sessionName(ses.session)
            let tooltipRange: String
            if isDefaultClock {
                tooltipRange = phrases.line("\(ses.timeRangeText) ET")
            } else {
                tooltipRange = localizer.formattedTimeRange(
                    from: instant(atRelativeMinute: fromRel),
                    to: instant(atRelativeMinute: toRel),
                    includeWeekdaysIfDifferent: ses.session == .weekend
                )
            }
            return ReplaySessionBand(
                session: ses.session,
                label: name,
                startRelativeMinute: fromRel,
                endRelativeMinute: toRel,
                timeRangeText: ses.timeRangeText,
                x: x0,
                width: bandW,
                showInlineName: bandW > 64.0,
                tooltip: "\(name) \u{00B7} \(tooltipRange)"
            )
        }

        let curveUntil = lastKnownMinute(of: day, on: axis)
        let sampleMinutes = axis.sampleMinutes(until: curveUntil)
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
        let pins: [ReplayTimelineEventPin] = activeEvents.enumerated().map { index, ev in
            let rel = relativeMinute(of: ev, on: day)
            let tx = rawPositions[index]
            let tipTime: String
            if isDefaultClock {
                let hm = KeelFormat.timeOfDay(minute: ((rel % 1_440) + 1_440) % 1_440)
                tipTime = "\(hm) ET"
            } else {
                tipTime = formatReplayTime(at: ev.timestamp, inWeekend: axis.isInWeekend(rel))
            }
            return ReplayTimelineEventPin(
                event: ev,
                relativeMinuteET: rel,
                trueX: tx,
                tooltip: "\(tipTime) \u{00B7} \(ev.text)"
            )
        }

        let dayPnL: Double? = isToday && !state.isReplaying
            ? liveDayPnL
            : replayedAccount().dayPnL
        let knownDayPnL = dayPnL.flatMap { $0.isFinite ? $0 : nil }

        let evCount = activeEvents.count
        let evText = localizer.format(
            evCount == 1 ? "replay.eventsOne" : "replay.eventsMany",
            evCount
        )
        let playheadX = axis.xPosition(forRelativeMinute: m.relativeMinuteET, trackWidth: safeW)
        let futureStart = isToday ? axis.xPosition(forRelativeMinute: liveNowRelativeMinuteET, trackWidth: safeW) : nil

        let shownTimeLabel: String
        if isDefaultClock {
            shownTimeLabel = phrases.line(axis.isInWeekend(m.relativeMinuteET) ? "\(m.calendarDate.weekday.shortName) \(m.formattedTimeET)" : m.formattedTimeET)
        } else {
            shownTimeLabel = formatReplayTime(at: m.timestamp, inWeekend: axis.isInWeekend(m.relativeMinuteET))
        }
        // Always measure widest 12-hour strings for the chosen zone (with weekday whenever non-NY or weekend),
        // so switching 12h <-> 24h never moves the track (`TIME.md` §6, `CHART-BAR.md` §5).
        let longestLabels: [String]
        if isDefaultClock {
            longestLabels = (axis.weekendEndMinute == nil ? [""] : ["Fri ", "Sat ", "Sun "]).flatMap { dayPrefix in
                ["12:00 AM ET", "12:00 PM ET"].map { phrases.line(dayPrefix + $0) }
            }
        } else {
            let prefixes: [String]
            if !shownClock.isNewYork {
                prefixes = [TradeDate.Weekday.wednesday, .friday, .saturday, .sunday].map { "\(localizer.shortWeekday($0)) " }
            } else if axis.weekendEndMinute != nil {
                prefixes = [TradeDate.Weekday.friday, .saturday, .sunday].map { "\(localizer.shortWeekday($0)) " }
            } else {
                prefixes = [""]
            }
            longestLabels = prefixes.flatMap { dayPrefix in
                ["12:00 AM", "12:00 PM"].map { shownClock.withZone(dayPrefix + $0, isChinese: localizer.isChinese) }
            }
        }

        let dayNames = WorkspaceDayNames(language: localizer.language)
        let momentBlock = ChartDayBlock.of(wallTime: EasternWallTime(date: m.timestamp), schedule: schedule)
        let dateLabel = momentBlock.isWeekend
            ? dayNames.translated(m.calendarDate.label)
            : dayNames.translated(axis.dayInfo.label)
        let longestDateLabels: [String]
        if let weekend = schedule.weekend(before: day) {
            var labels = [dayNames.translated(axis.dayInfo.label)]
            var cursor = weekend.start.calendarDate
            while cursor <= weekend.end.calendarDate {
                labels.append(dayNames.translated(cursor.label))
                cursor = cursor.addingCalendarDays(1)
            }
            longestDateLabels = labels
        } else {
            longestDateLabels = []
        }
        return ReplayTimelineViewModel(
            moment: m,
            axis: axis,
            dateLabel: dateLabel,
            formattedDayPnL: KeelFormat.signed(knownDayPnL, decimals: 2),
            isPositiveDayPnL: (knownDayPnL ?? 0) >= 0,
            isZeroDayPnL: abs(knownDayPnL ?? 0) < 0.005,
            isDayPnLKnown: knownDayPnL != nil,
            eventsCountText: evText,
            timeLabelET: shownTimeLabel,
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
            interruptions: interruptions(on: day, axis: axis),
            longestTimeLabels: longestLabels,
            longestDateLabels: longestDateLabels
        )
    }

    /// The month of the replay's calendar (`timeline.js` `calVals`).
    public func calendarViewModel(localizer: Localizer = .english) -> ReplayCalendarMonthViewModel {
        let dayNames = WorkspaceDayNames(language: localizer.language)
        let calendar = calendar
        let live = ReplayCalendarMonth(of: liveTradeDate)
        let shown = state.calendarMonth ?? live
        let activeDate = shownTradeDate
        let weekdayRows = calendar.replayCalendar(year: shown.year, month: shown.month)
            .filter { $0.count >= 6 }.map { Array($0[1...5]) }
            .filter { $0.contains(where: \.isInDisplayedMonth) }
            .map { week in
                week.map { cell -> ReplayCalendarDayViewModel in
                    let isPast = cell.tradeDate <= liveTradeDate
                    let isSelectable = cell.isTradingDay && isPast
                    let trades = isSelectable ? source?.replayTradeCount(on: cell.tradeDate) ?? 0 : 0
                    let tip: String
                    if let holiday = cell.holidayName {
                        tip = localizer.format("replay.marketsClosed", holiday)
                    } else if !cell.isTradingDay {
                        tip = ""
                    } else if !isPast {
                        tip = localizer.string("replay.notTradedYet")
                    } else {
                        let day = dayNames.translated(calendar.dayInfo(for: cell.tradeDate).label)
                        let counted = trades == 0 ? nil : HistoryWords(localizer: localizer).count(trades)
                        let first = [day, counted].compactMap { $0 }.joined(separator: " \u{00B7} ")
                        tip = cell.isHalfDay ? "\(first). \(localizer.string("replay.halfDayCloses"))" : first
                    }
                    return ReplayCalendarDayViewModel(
                        cell: cell,
                        dayOffset: cell.tradeDate.calendarDays(from: liveTradeDate),
                        tradeCount: trades,
                        isToday: cell.tradeDate == liveTradeDate,
                        isCurrentReplayDay: state.isReplaying && cell.tradeDate == activeDate,
                        isSelectable: isSelectable,
                        tooltip: tip
                    )
                }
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
