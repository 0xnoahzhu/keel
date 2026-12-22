import Foundation
import KeelDomain
import KeelSimulate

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

    public init(
        tradeDayOffset: Int,
        relativeMinuteET: Int,
        isLive: Bool
    ) {
        self.tradeDayOffset = tradeDayOffset
        self.relativeMinuteET = relativeMinuteET
        if relativeMinuteET < 0 {
            let dayDelta = Int(floor(Double(relativeMinuteET) / 1_440.0))
            self.calendarDayOffset = tradeDayOffset + dayDelta
            self.calendarMinuteET = ((relativeMinuteET % 1_440) + 1_440) % 1_440
        } else {
            self.calendarDayOffset = tradeDayOffset + (relativeMinuteET / 1_440)
            self.calendarMinuteET = relativeMinuteET % 1_440
        }
        self.tradeDate = TradeDate(mockDayOffset: tradeDayOffset)
        self.timestamp = BarGenerator.easternTimestamp(
            dayOffset: self.calendarDayOffset,
            minuteET: self.calendarMinuteET
        )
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

    public let dayInfo: CanonicalTradeDayInfo
    public let startMinute: Int
    public let endMinute: Int
    public let closedFromMinute: Int?

    public init(dayInfo: CanonicalTradeDayInfo) {
        self.dayInfo = dayInfo
        let day = dayInfo.offset
        if let first = dayInfo.sessions.first, let last = dayInfo.sessions.last {
            let startRel = (first.startDayOffset - day) * 1_440 + first.startMinuteET
            let endRel = (last.endDayOffset - day) * 1_440 + last.endMinuteET
            self.startMinute = startRel
            self.endMinute = Self.defaultEndMinuteET
            self.closedFromMinute = endRel < Self.defaultEndMinuteET ? endRel : nil
        } else {
            self.startMinute = -240
            self.endMinute = Self.defaultEndMinuteET
            self.closedFromMinute = nil
        }
    }

    public static func axis(forTradeDayOffset dayOffset: Int) -> ReplayAxis {
        ReplayAxis(dayInfo: CanonicalMarket.dayInfo(tradeDayOffset: dayOffset))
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
    public let event: CanonicalTimelineEvent
    public let relativeMinuteET: Int
    public let trueX: Double
    public let spreadX: Double
    public let tooltip: String

    public var id: String { event.id }
}

/// Single weekday cell inside the monthly replay P&L calendar popover (`timeline.js` `calVals`, `FEATURE-SPEC.md` §3).
public struct ReplayCalendarDayViewModel: Sendable, Hashable, Codable, Identifiable {
    public let cell: CanonicalCalendarDayCell
    public let formattedShortPnL: String
    public let intensityAlpha: Double
    public let sourceBadge: String?
    public let isToday: Bool
    public let isCurrentReplayDay: Bool
    public let isSelectable: Bool
    public let tooltip: String

    public var id: Int { cell.dayOffset }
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
    public var tradeDayOffset: Int
    public var relativeMinuteET: Int
    public var isPlaying: Bool
    public var speed: ReplaySpeed
    public var isCollapsed: Bool
    public var calendarYear: Int
    public var calendarMonth: Int

    public init(
        isReplaying: Bool = false,
        tradeDayOffset: Int = CanonicalMarket.canonicalDayOffset,
        relativeMinuteET: Int = CanonicalMarket.canonicalMinuteET,
        isPlaying: Bool = false,
        speed: ReplaySpeed = .x1,
        isCollapsed: Bool = false,
        calendarYear: Int = 2_026,
        calendarMonth: Int = 12
    ) {
        self.isReplaying = isReplaying
        self.tradeDayOffset = min(0, tradeDayOffset)
        self.relativeMinuteET = relativeMinuteET
        self.isPlaying = isPlaying
        self.speed = speed
        self.isCollapsed = isCollapsed
        self.calendarYear = calendarYear
        self.calendarMonth = min(12, max(1, calendarMonth))
    }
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
    private var liveNowRelativeMinuteET: Int

    public init(
        initialState: ReplayState = ReplayState(),
        liveNowRelativeMinuteET: Int = CanonicalMarket.canonicalMinuteET
    ) {
        self.state = initialState
        self.liveNowRelativeMinuteET = liveNowRelativeMinuteET
        if !state.isReplaying {
            self.state.tradeDayOffset = 0
            self.state.relativeMinuteET = liveNowRelativeMinuteET
        }
    }

    public var isReplaying: Bool { state.isReplaying }
    public var isPlaying: Bool { state.isPlaying }
    public var speed: ReplaySpeed { state.speed }
    public var isCollapsed: Bool { state.isCollapsed }
    public var liveRelativeMinuteET: Int { liveNowRelativeMinuteET }

    public var moment: ReplayMoment {
        if state.isReplaying {
            return ReplayMoment(
                tradeDayOffset: state.tradeDayOffset,
                relativeMinuteET: state.relativeMinuteET,
                isLive: false
            )
        }
        return ReplayMoment(
            tradeDayOffset: 0,
            relativeMinuteET: liveNowRelativeMinuteET,
            isLive: true
        )
    }

    /// Updates the live reference minute on today's trade date as `KeelClock` advances.
    public func updateLiveClock(date: Date) {
        let wall = EasternWallTime(date: date)
        let td = SessionSchedule.usEquities.tradeDate(at: date)
        let relMinute = (wall.calendarDate < td) ? (wall.minuteOfDay - 1_440) : wall.minuteOfDay
        let clampedLive = min(ReplayAxis.defaultEndMinuteET, max(-360, relMinute))
        liveNowRelativeMinuteET = clampedLive
        if !state.isReplaying {
            state.relativeMinuteET = clampedLive
        }
    }

    /// Jumps to a past trading day or an earlier minute on today's trade date (`core.js` `ACT.replay`, `timeline.js` `go`).
    ///
    /// If `dayOffset == 0` and `minuteET >= liveRelativeMinuteET`, automatically returns to Live (`Back to Today`).
    @discardableResult
    public func enterReplay(dayOffset: Int? = nil, relativeMinuteET: Int? = nil) -> Bool {
        let requestedDay = dayOffset.map { min(0, $0) } ?? -1
        guard let resolvedDay = Self.resolveTradingDay(startingAt: requestedDay, direction: -1) else {
            return false
        }
        let axis = ReplayAxis.axis(forTradeDayOffset: resolvedDay)
        let defaultMinute: Int
        if resolvedDay == 0 {
            defaultMinute = 570 // 9:30 AM ET
        } else {
            defaultMinute = axis.dayInfo.closeMinuteET ?? 960
        }
        let clampedMinute = axis.clamp(relativeMinuteET ?? defaultMinute)
        if resolvedDay == 0 && clampedMinute >= liveNowRelativeMinuteET {
            return returnToLive()
        }
        if state.isReplaying && state.tradeDayOffset == resolvedDay && state.relativeMinuteET == clampedMinute {
            return false
        }
        state.isReplaying = true
        state.tradeDayOffset = resolvedDay
        state.relativeMinuteET = clampedMinute
        let td = TradeDate(mockDayOffset: resolvedDay)
        state.calendarYear = td.year
        state.calendarMonth = td.month
        return true
    }

    /// Exits Day Replay and returns to live market tracking (`Back to Today`, `core.js` `ACT.live`).
    @discardableResult
    public func returnToLive() -> Bool {
        let wasActive = state.isReplaying || state.isPlaying
        state.isPlaying = false
        state.isReplaying = false
        state.tradeDayOffset = 0
        state.relativeMinuteET = liveNowRelativeMinuteET
        let today = CanonicalMarket.canonicalTradeDate
        state.calendarYear = today.year
        state.calendarMonth = today.month
        return wasActive
    }

    /// Steps to the previous (`-1`, `⌥←`) or next (`+1`, `⌥→`) trading day, skipping weekends and market holidays (`core.js` `ACT.stepDay`).
    @discardableResult
    public func stepTradingDay(_ direction: Int) -> Bool {
        let stepDir = direction < 0 ? -1 : (direction > 0 ? 1 : 0)
        guard stepDir != 0 else { return false }
        state.isPlaying = false
        let baseDay = state.isReplaying ? state.tradeDayOffset : 0
        guard let nextDay = Self.resolveTradingDay(startingAt: baseDay + stepDir, direction: stepDir) else {
            return false
        }
        if nextDay == 0 {
            return returnToLive()
        }
        let targetMinute = state.isReplaying ? state.relativeMinuteET : nil
        return enterReplay(dayOffset: nextDay, relativeMinuteET: targetMinute)
    }

    /// Scrubs the playhead by `deltaMinutes` (`±5` min on `←/→`, `±60` min on `⇧←/⇧→`, `timeline.js` line 172).
    @discardableResult
    public func stepMinutes(_ deltaMinutes: Int) -> Bool {
        guard deltaMinutes != 0 else { return false }
        state.isPlaying = false
        let currentDay = state.isReplaying ? state.tradeDayOffset : 0
        let currentMin = state.isReplaying ? state.relativeMinuteET : liveNowRelativeMinuteET
        return enterReplay(dayOffset: currentDay, relativeMinuteET: currentMin + deltaMinutes)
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
        let day = state.isReplaying ? state.tradeDayOffset : 0
        let axis = ReplayAxis.axis(forTradeDayOffset: day)
        if !state.isReplaying {
            _ = enterReplay(dayOffset: 0, relativeMinuteET: axis.startMinute)
        } else if state.relativeMinuteET >= axis.endMinute {
            _ = enterReplay(dayOffset: day, relativeMinuteET: axis.startMinute)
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
        let day = state.tradeDayOffset
        let axis = ReplayAxis.axis(forTradeDayOffset: day)
        let nextMinute = state.relativeMinuteET + state.speed.stepMinutesPerTick

        if day == 0 && nextMinute >= liveNowRelativeMinuteET {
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
        var totalMonths = state.calendarYear * 12 + (state.calendarMonth - 1) + deltaMonths
        let maxMonths = CanonicalMarket.canonicalTradeDate.year * 12 + (CanonicalMarket.canonicalTradeDate.month - 1)
        totalMonths = min(maxMonths, max(2_024 * 12, totalMonths))
        state.calendarYear = totalMonths / 12
        state.calendarMonth = (totalMonths % 12) + 1
    }

    // MARK: - Trading Gate & Replayed Projections

    /// Returns the replay trade gate (`isAllowed == false` while replaying, with verbatim mockup wording).
    public func tradeGate(phraseBook: PhraseBook = .english) -> TradeActionGate {
        guard state.isReplaying else { return .allowed }
        let m = moment
        let dayLabel = CanonicalMarket.dayInfo(tradeDayOffset: m.tradeDayOffset).label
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

    public func replayedAccount() -> CanonicalReplayAccountPoint {
        let m = moment
        return CanonicalMarket.accountAt(dayOffset: m.calendarDayOffset, minuteET: m.calendarMinuteET)
    }

    public func replayedPositions() -> [Position] {
        let m = moment
        return CanonicalMarket.positionsAt(dayOffset: m.calendarDayOffset, minuteET: m.calendarMinuteET)
    }

    /// Reconstructs a historical `Quote` at the current replay playhead (`core.js` `pastQ`).
    public func replayedQuote(for rawSymbol: String) -> Quote? {
        guard let instrument = CanonicalMarket.instrument(for: rawSymbol) else {
            return nil
        }
        let m = moment
        guard let px = BarGenerator.price(
            symbol: instrument.symbol,
            dayOffset: m.calendarDayOffset,
            minuteET: m.calendarMinuteET
        ) else {
            return nil
        }
        let stats = BarGenerator.dayStats(symbol: instrument.symbol, dayOffset: m.tradeDayOffset)
        let prevClose = stats?.previousClose ?? px
        return Quote(
            symbol: instrument.symbol,
            last: px,
            lastSize: 0,
            bid: px,
            ask: px,
            bidSize: 0,
            askSize: 0,
            open: stats?.open ?? px,
            high: stats?.high ?? px,
            low: stats?.low ?? px,
            previousClose: prevClose,
            vwap: stats?.vwap ?? px,
            volume: stats?.volume ?? 0,
            isHalted: false,
            tickDirection: 0,
            feedKind: .live,
            lastTradeTimestamp: m.timestamp
        )
    }

    /// Returns timeline events for the active trade date, filtering future events on day `0` and omitting cancelled orders on past days (`T23`).
    public func timelineEvents() -> [CanonicalTimelineEvent] {
        let day = state.isReplaying ? state.tradeDayOffset : 0
        let axis = ReplayAxis.axis(forTradeDayOffset: day)
        return CanonicalMarket.timelineEvents(tradeDayOffset: day).filter { ev in
            if day < 0 && ev.kind == .cancel {
                return false
            }
            let rel = (ev.dayOffset - day) * 1_440 + ev.minuteET
            guard rel >= axis.startMinute && rel <= axis.endMinute else {
                return false
            }
            if day == 0 {
                return rel <= liveNowRelativeMinuteET
            }
            return true
        }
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
        let day = m.tradeDayOffset
        let axis = ReplayAxis.axis(forTradeDayOffset: day)
        let safeW = max(120.0, trackWidth)
        let safeH = max(20.0, trackHeight)

        let bands: [ReplaySessionBand] = axis.dayInfo.sessions.map { ses in
            let fromRel = (ses.startDayOffset - day) * 1_440 + ses.startMinuteET
            let toRel = (ses.endDayOffset - day) * 1_440 + ses.endMinuteET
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

        let curveUntil = day == 0 ? liveNowRelativeMinuteET : (axis.closedFromMinute ?? axis.endMinute)
        var rawSamples: [(min: Int, pnl: Double)] = []
        var sampleMin = axis.startMinute
        while sampleMin <= curveUntil {
            let calDay = sampleMin < 0 ? (day - 1) : day
            let calMin = sampleMin < 0 ? (sampleMin + 1_440) : sampleMin
            let pt = CanonicalMarket.accountAt(dayOffset: calDay, minuteET: calMin)
            rawSamples.append((sampleMin, pt.dayPnL))
            sampleMin += 15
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
            let rel = (ev.dayOffset - day) * 1_440 + ev.minuteET
            return axis.xPosition(forRelativeMinute: rel, trackWidth: safeW)
        }
        let spreadPositions = LevelSpreader.spread(
            rawPositions,
            minGap: 18.0,
            bounds: 6.0...max(6.0, safeW - 6.0)
        )
        let pins: [ReplayTimelineEventPin] = activeEvents.enumerated().map { index, ev in
            let rel = (ev.dayOffset - day) * 1_440 + ev.minuteET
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

        let dayPnL: Double
        if day == 0 && !state.isReplaying {
            dayPnL = liveDayPnL ?? axis.dayInfo.dayPnL ?? CanonicalMarket.canonicalDayPnL
        } else {
            dayPnL = replayedAccount().dayPnL
        }

        let evCount = activeEvents.count
        let evText = localizer.format(
            evCount == 1 ? "replay.eventsOne" : "replay.eventsMany",
            evCount
        )
        let playheadX = axis.xPosition(forRelativeMinute: m.relativeMinuteET, trackWidth: safeW)
        let futureStart = (day == 0) ? axis.xPosition(forRelativeMinute: liveNowRelativeMinuteET, trackWidth: safeW) : nil

        let dayNames = WorkspaceDayNames(language: localizer.language)
        var recentDays: [ReplayRecentDayItem] = []
        var probeDay = 0
        while recentDays.count < 7 && probeDay > -30 {
            let inf = CanonicalMarket.dayInfo(tradeDayOffset: probeDay)
            if inf.isTradingDay {
                let p = (probeDay == 0 && !state.isReplaying)
                    ? (liveDayPnL ?? inf.dayPnL ?? 0.0)
                    : (inf.dayPnL ?? 0.0)
                let srcTag = (probeDay == 0) ? DataSourceTag.ibGateway : inf.source
                let srcShort: String
                switch srcTag {
                case .ibGateway: srcShort = "IB"
                case .recordedByKeel: srcShort = "Keel"
                case .ibStatement: srcShort = localizer.string("replay.sourceStmtShort")
                }
                recentDays.append(
                    ReplayRecentDayItem(
                        tradeDayOffset: probeDay,
                        label: probeDay == 0 ? localizer.string("replay.live") : dayNames.translated(inf.label),
                        subtitle: probeDay == 0 ? localizer.format("replay.todayDate", dayNames.translated(inf.shortLabel)) : nil,
                        formattedPnL: KeelFormat.signed(p, decimals: 0),
                        isPositivePnL: p >= 0,
                        sourceShortMark: srcShort,
                        isCurrent: (probeDay == 0 && !state.isReplaying) || (state.isReplaying && probeDay == day)
                    )
                )
            }
            probeDay -= 1
        }

        return ReplayTimelineViewModel(
            moment: m,
            axis: axis,
            dateLabel: dayNames.translated(axis.dayInfo.label),
            formattedDayPnL: KeelFormat.signed(dayPnL, decimals: 2),
            isPositiveDayPnL: dayPnL >= 0,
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
        let rawWeeks = CanonicalMarket.replayCalendar(year: state.calendarYear, month: state.calendarMonth)
        let maxAbs = max(
            1.0,
            rawWeeks.flatMap { $0 }.compactMap { cell in
                cell.dayOffset <= 0 ? cell.dayPnL.map(abs) : nil
            }.max() ?? 1.0
        )

        let activeDay = state.isReplaying ? state.tradeDayOffset : 0
        var weekdayRows: [[ReplayCalendarDayViewModel]] = []
        for week in rawWeeks where week.count >= 6 {
            let monToFri = Array(week[1...5])
            guard monToFri.contains(where: \.isInDisplayedMonth) else { continue }
            let mapped = monToFri.map { cell -> ReplayCalendarDayViewModel in
                let hasRecord = (cell.dayPnL != nil && cell.dayOffset <= 0 && cell.isTradingDay)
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
                } else if cell.isTradingDay && cell.dayOffset <= 0 {
                    shortPnL = localizer.string("replay.noRecord")
                } else {
                    shortPnL = ""
                }

                let alpha = hasRecord ? (((0.10 + 0.45 * abs(pnlValue) / maxAbs) * 100.0).rounded() / 100.0) : 0.0
                let info = (cell.isTradingDay && cell.dayOffset <= 0)
                    ? CanonicalMarket.dayInfo(tradeDayOffset: cell.dayOffset)
                    : nil
                let srcBadge = (info?.source == .ibStatement) ? phraseBook.statement : nil

                let tip: String
                if let holiday = cell.holidayName {
                    tip = localizer.format("replay.marketsClosed", holiday)
                } else if !cell.isTradingDay {
                    tip = ""
                } else if cell.dayOffset > 0 {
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
                    if let info {
                        parts.append("\(info.source.label): \(info.source.note)")
                    }
                    tip = parts.joined(separator: ". ")
                }

                return ReplayCalendarDayViewModel(
                    cell: cell,
                    formattedShortPnL: shortPnL,
                    intensityAlpha: alpha,
                    sourceBadge: srcBadge,
                    isToday: cell.dayOffset == 0,
                    isCurrentReplayDay: state.isReplaying && cell.dayOffset == activeDay,
                    isSelectable: cell.isTradingDay && cell.dayOffset <= 0,
                    tooltip: tip
                )
            }
            weekdayRows.append(mapped)
        }

        let canonicalToday = CanonicalMarket.canonicalTradeDate
        let atEnd = (state.calendarYear == canonicalToday.year && state.calendarMonth == canonicalToday.month)
        let title = dayNames.monthAndYear(year: state.calendarYear, month: state.calendarMonth)
        return ReplayCalendarMonthViewModel(
            year: state.calendarYear,
            month: state.calendarMonth,
            title: title,
            canAdvanceToNextMonth: !atEnd,
            weekdayHeaders: ["Mon", "Tue", "Wed", "Thu", "Fri"].map(dayNames.translated),
            weeks: weekdayRows
        )
    }

    // MARK: - Trading-Day Search Helper

    private static func resolveTradingDay(startingAt dayOffset: Int, direction: Int) -> Int? {
        let step = direction < 0 ? -1 : 1
        var candidate = dayOffset
        for _ in 0..<14 {
            guard candidate <= 0, candidate >= -BarGenerator.maxHistoricalDailyBars else {
                return nil
            }
            if BarGenerator.isTradingDay(dayOffset: candidate) {
                return candidate
            }
            candidate += step
        }
        return nil
    }
}
