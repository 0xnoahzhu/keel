import Foundation
import Synchronization

/// What the candles of a chart say about time, worked out once for all of them: moving a chart changes none of it (`PLAN.md` A119, A156).
internal struct CandleDays: Sendable {
    /// From `start` to `end` of a candle, 0 being its beginning and 1 its end.
    struct SessionPart: Sendable, Equatable {
        let session: SessionKind
        let start: Double
        let end: Double
    }

    struct PrecedentKey: Hashable, Sendable {
        let utcOffset: Int
        let minuteOfDay: Int
        let second: Int
    }

    let times: [Date]
    private let sessionNames: [String?]
    let interval: BarInterval
    let extendedHours: Bool
    private let inferredExtended: Bool
    let schedule: SessionSchedule

    let walls: [EasternWallTime]
    /// When each candle ends, computed once by the single rule (`PLAN.md` A156).
    let ends: [Date]
    /// The trade date of each candle; for days and longer the calendar day it carries.
    let days: [TradeDate]
    /// The chart day block of each candle (`A196`: separates weekend sessions from Monday while keeping `days` as trade date).
    let blocks: [ChartDayBlock]
    let hasWeekend: Bool
    let sessions: [SessionKind]
    /// Only for a candle in which the session changes: its sessions one after the other, by the share of its length at which each begins (`A214`).
    let sessionParts: [Int: [SessionPart]]
    /// Trade-date turns used to measure trading-day / week / month average widths without sparse-weekend distortion.
    let tradeDayTurns: [Int]
    let tradeWeekTurns: [Int]
    let tradeMonthTurns: [Int]
    /// The first candles of another chart day block, and for days and longer of another month or year.
    let turns: [Int]
    /// Of these the first of a week (and the first post-weekend block of a week), and the first of a month.
    let weekTurns: [Int]
    let monthTurns: [Int]
    /// The sessions the chart shows.
    let kinds: Set<SessionKind>
    let barSeconds: Int
    /// Learned duration of candles `> 1h` that had an immediate successor on the same trading stretch,
    /// keyed by `(utcOffset, minuteOfDay, second)` so DST shifts never carry an old grid across.
    let precedents: [PrecedentKey: Int]
    /// UTC offsets where `bars` demonstrably used a non-UTC grid for `> 1h` candles.
    let nonUTCGridOffsets: Set<Int>

    private init(bars: [Bar], interval: BarInterval, extendedHours: Bool?, schedule: SessionSchedule) {
        let times = bars.map(\.timestamp)
        self.times = times
        sessionNames = bars.map(\.session)
        self.interval = interval
        self.schedule = schedule
        let isIntraday = interval.isIntraday
        let seconds = isIntraday ? max(1, interval.durationSeconds ?? ChartGeometry.inferredIntradaySeconds(bars)) : 86_400
        barSeconds = seconds

        let walls = times.map { EasternWallTime(date: $0) }
        self.walls = walls
        let days = isIntraday ? walls.map { schedule.tradeDate(wallTime: $0) } : walls.map(\.calendarDate)
        self.days = days
        guard isIntraday else {
            self.blocks = days.map(ChartDayBlock.tradeDate)
            self.hasWeekend = false
            self.inferredExtended = false
            self.extendedHours = extendedHours ?? false
            sessions = []
            sessionParts = [:]
            ends = []
            tradeDayTurns = []
            tradeWeekTurns = []
            tradeMonthTurns = []
            weekTurns = []
            monthTurns = []
            kinds = []
            precedents = [:]
            nonUTCGridOffsets = []
            turns = days.indices.dropFirst().filter { Self.group(days[$0], interval) != Self.group(days[$0 - 1], interval) }
            return
        }

        let sessions = zip(sessionNames, walls).map { name, wall in name.flatMap(SessionKind.init) ?? schedule.session(wallTime: wall) }
        self.sessions = sessions
        let inferred = schedule.profile != .regularHoursOnly && (bars.isEmpty || sessions.contains { $0.isExtendedSession })
        self.inferredExtended = inferred
        let resolvedExtended = extendedHours ?? inferred
        self.extendedHours = resolvedExtended
        let activeKinds: Set<SessionKind>
        if resolvedExtended && schedule.profile != .regularHoursOnly {
            let defaults: Set<SessionKind> = schedule.profile == .extendedOptions
                ? (schedule.defaultPreMarketOpenMinute < 240 ? [.overnight, .pre, .regular, .after] : [.pre, .regular, .after])
                : [.overnight, .pre, .regular, .after]
            activeKinds = Set(sessions).union(defaults).subtracting([.closed])
        } else {
            activeKinds = [.regular]
        }
        kinds = activeKinds

        // Compute the end of every candle once in O(n), caching open trading stretches per trade date.
        var stretchesByDay: [TradeDate: [DateInterval]] = [:]
        var hoursByDay: [TradeDate: [DatedSession]] = [:]
        func hours(of tradeDate: TradeDate) -> [DatedSession] {
            if let cached = hoursByDay[tradeDate] { return cached }
            let built = Self.datedSessions(for: tradeDate, schedule: schedule)
            hoursByDay[tradeDate] = built
            return built
        }
        func stretch(for start: Date, tradeDate: TradeDate) -> DateInterval? {
            let list: [DateInterval]
            if let cached = stretchesByDay[tradeDate] {
                list = cached
            } else {
                let built = Self.openStretches(hours(of: tradeDate), kinds: activeKinds)
                stretchesByDay[tradeDate] = built
                list = built
            }
            return list.first { $0.start <= start && start < $0.end }
        }

        var parts: [Int: [SessionPart]] = [:]
        // Most candles lie in the session of the one before.
        var running: DatedSession?
        var computedEnds: [Date] = []
        computedEnds.reserveCapacity(times.count)
        var learned: [PrecedentKey: Int] = [:]
        var nonUTC: Set<Int> = []

        for index in times.indices {
            let start = times[index]
            let wall = walls[index]
            let currentStretch = stretch(for: start, tradeDate: days[index])
            let isFirstInStretch = currentStretch.map { abs(start.timeIntervalSince($0.start)) < 1.0 } ?? false
            let nextStart = index + 1 < times.count ? times[index + 1] : nil
            let offset = seconds > 3_600 ? Self.easternUTCOffset(at: start) : 0
            let key = PrecedentKey(utcOffset: offset, minuteOfDay: wall.minuteOfDay, second: wall.second)

            let end = Self.computeCandleEnd(
                start: start,
                nextStart: nextStart,
                stretch: currentStretch,
                barSeconds: seconds,
                isFirstInStretch: isFirstInStretch,
                precedent: seconds > 3_600 ? learned[key] : nil,
                usesCustomGrid: seconds > 3_600 && nonUTC.contains(offset)
            )
            computedEnds.append(end)
            if let now = running, now.time.start <= start, end <= now.time.end {
                // Whole in one session.
            } else {
                let dated = hours(of: days[index])
                running = dated.first { $0.time.start <= start && start < $0.time.end }
                // A candle that names another session than the hours do keeps its name, whole.
                if let running, end > running.time.end, running.kind == sessions[index] {
                    parts[index] = Self.parts(from: start, to: end, of: dated)
                }
            }

            // Record empirical precedent for > 1h candles only when ended by an immediate successor on the same open stretch.
            if seconds > 3_600, let next = nextStart, next > start,
               let stretchEnd = currentStretch?.end, next <= stretchEnd {
                let diff = Int(next.timeIntervalSince(start).rounded())
                if diff > 0 && diff <= seconds {
                    learned[key] = diff
                    if !Self.isOnGrid(next, step: seconds) {
                        nonUTC.insert(offset)
                    }
                }
            }
        }
        ends = computedEnds
        sessionParts = parts
        precedents = learned
        nonUTCGridOffsets = nonUTC

        // Compute chart day blocks once in O(n), caching `schedule.weekend(before:)` per trade date.
        var computedBlocks: [ChartDayBlock] = []
        computedBlocks.reserveCapacity(times.count)
        var foundWeekend = false
        if resolvedExtended && schedule.profile == .usEquities && schedule.hasEarlySession {
            var weekendsByTD: [TradeDate: HoursInterval?] = [:]
            for index in times.indices {
                let td = days[index]
                let wall = walls[index]
                if wall.calendarDate < td {
                    let weekend: HoursInterval?
                    if let cached = weekendsByTD[td] {
                        weekend = cached
                    } else {
                        let resolved = schedule.weekend(before: td)
                        weekendsByTD[td] = resolved
                        weekend = resolved
                    }
                    let blk = ChartDayBlock.of(wallTime: wall, tradeDate: td, weekend: weekend)
                    if blk.isWeekend { foundWeekend = true }
                    computedBlocks.append(blk)
                } else {
                    computedBlocks.append(.tradeDate(td))
                }
            }
        } else {
            for index in times.indices {
                computedBlocks.append(.tradeDate(days[index]))
            }
        }
        blocks = computedBlocks
        hasWeekend = foundWeekend

        let tdTurns = days.indices.dropFirst().filter { days[$0] != days[$0 - 1] }
        let tdWeekTurns = tdTurns.filter { ChartGeometry.mondayEpochDay(of: days[$0]) != ChartGeometry.mondayEpochDay(of: days[$0 - 1]) }
        let tdMonthTurns = tdTurns.filter { days[$0].month != days[$0 - 1].month || days[$0].year != days[$0 - 1].year }
        tradeDayTurns = tdTurns
        tradeWeekTurns = tdWeekTurns
        tradeMonthTurns = tdMonthTurns

        if foundWeekend {
            let blockTurns = computedBlocks.indices.dropFirst().filter { computedBlocks[$0] != computedBlocks[$0 - 1] }
            turns = blockTurns
            weekTurns = blockTurns.filter { index in
                ChartGeometry.mondayEpochDay(of: days[index]) != ChartGeometry.mondayEpochDay(of: days[index - 1])
                    || (computedBlocks[index - 1].isWeekend && !computedBlocks[index].isWeekend)
            }
            monthTurns = blockTurns.filter { index in
                computedBlocks[index].anchorDate.month != computedBlocks[index - 1].anchorDate.month
                    || computedBlocks[index].anchorDate.year != computedBlocks[index - 1].anchorDate.year
            }
        } else {
            turns = tdTurns
            weekTurns = tdWeekTurns
            monthTurns = tdMonthTurns
        }
    }

    static func defaultKinds(extendedHours: Bool, schedule: SessionSchedule) -> Set<SessionKind> {
        guard extendedHours && schedule.profile != .regularHoursOnly else { return [.regular] }
        return schedule.profile == .extendedOptions
            ? [.pre, .regular, .after]
            : [.overnight, .pre, .regular, .after]
    }

    /// Contiguous trading stretches of `tradeDate` matching `kinds`. Adjacent open sessions merge so extended-hours candles
    /// run uncut across midnight, 4:00 AM, 9:30 AM and 4:00 PM; cuts occur only where nothing trades (end of trade day,
    /// regular close when `!extendedHours`, early close on a half day, or a closed gap such as 9:25–9:30 AM for extended options).
    static func openStretches(for tradeDate: TradeDate, kinds: Set<SessionKind>, schedule: SessionSchedule) -> [DateInterval] {
        openStretches(datedSessions(for: tradeDate, schedule: schedule), kinds: kinds)
    }

    /// A session of one trade date, from when to when.
    struct DatedSession: Sendable {
        let kind: SessionKind
        let time: DateInterval
    }

    static func datedSessions(for tradeDate: TradeDate, schedule: SessionSchedule) -> [DatedSession] {
        schedule.segments(for: tradeDate).compactMap { segment in
            let start = segment.start.toDate(), end = segment.end.toDate()
            return end > start ? DatedSession(kind: segment.kind, time: DateInterval(start: start, end: end)) : nil
        }
    }

    /// The sessions that a candle runs through. Where none is named nothing trades (`.closed`).
    static func parts(from start: Date, to end: Date, of sessions: [DatedSession]) -> [SessionPart] {
        let length = end.timeIntervalSince(start)
        guard length > 0 else { return [] }
        var parts: [SessionPart] = []
        func add(_ session: SessionKind, _ from: Double, _ to: Double) {
            guard to > from else { return }
            if let last = parts.last, last.session == session {
                parts[parts.count - 1] = SessionPart(session: session, start: last.start, end: to)
            } else {
                parts.append(SessionPart(session: session, start: from, end: to))
            }
        }
        var reached = 0.0
        for session in sessions where session.time.end > start && session.time.start < end {
            let from = max(0, session.time.start.timeIntervalSince(start) / length)
            let to = min(1, session.time.end.timeIntervalSince(start) / length)
            add(.closed, reached, from)
            add(session.kind, max(reached, from), to)
            reached = max(reached, to)
        }
        add(.closed, reached, 1)
        return parts
    }

    private static func openStretches(_ sessions: [DatedSession], kinds: Set<SessionKind>) -> [DateInterval] {
        var result: [DateInterval] = []
        for seg in sessions {
            guard seg.kind != .closed, kinds.contains(seg.kind) else { continue }
            let start = seg.time.start
            let end = seg.time.end
            if let last = result.last, abs(last.end.timeIntervalSince(start)) < 1.0 {
                result[result.count - 1] = DateInterval(start: last.start, end: end)
            } else {
                result.append(DateInterval(start: start, end: end))
            }
        }
        return result
    }

    static func easternUTCOffset(at date: Date) -> Int {
        EasternOffsets.shared.offset(at: date) ?? TradeDate.easternTimeZone.secondsFromGMT(for: date)
    }

    static func isOnGrid(_ date: Date, step: Int) -> Bool {
        let remainder = date.timeIntervalSince1970.truncatingRemainder(dividingBy: Double(max(1, step)))
        let distance = min(abs(remainder), Double(max(1, step)) - abs(remainder))
        return distance < 1e-3
    }

    /// Next grid boundary strictly after `start` on a grid of `step` seconds anchored at Unix epoch (UTC).
    /// Because New York's UTC offset is always a whole number of hours (-5h or -4h), every divisor of 3,600 s (`<= 1h`)
    /// shares the exact same grid in New York time and UTC; for 2h, 3h, 4h (clue) and 8h (guess), this is the UTC grid.
    static func nextGridBoundary(after start: Date, step: Int) -> Date {
        let s = Double(max(1, step))
        return Date(timeIntervalSince1970: (floor((start.timeIntervalSince1970 + 1e-6) / s) + 1.0) * s)
    }

    /// The single rule for when an intraday candle ends (`PLAN.md` A156).
    ///
    /// - 30 minutes and less: New York grid (matches both session-open and full-hour grids); `20m` uses full length.
    /// - 1 hour (measured from IB Gateway): next full hour in New York (`9:00–10:00` extended; `9:30–10:00`, `10:00–11:00` regular).
    /// - 2, 3, 4 and 8 hours (NOT measured against a real Gateway; 2/3/4h UTC-grid fallback comes from another Gateway client's
    ///   documentation and 8h is a guess):
    ///   1. If `nextStart` begins within `barSeconds` and before `stretch.end`, `nextStart` is the authority.
    ///   2. Otherwise, reuse the duration of an earlier candle that began at the same wall-clock time on a day with the same
    ///      New York-to-UTC offset (`precedent`), so DST changes never carry an old grid across.
    ///   3. Otherwise, if this candle is not the first of its stretch (or this UTC offset uses a custom grid), use `barSeconds`.
    ///   4. Otherwise, fall back to the next UTC grid boundary.
    /// - Never longer than `barSeconds` (a gap does not stretch a candle), never later than `nextStart`, and cut where nothing trades.
    static func computeCandleEnd(
        start: Date,
        nextStart: Date?,
        stretch: DateInterval?,
        barSeconds: Int,
        isFirstInStretch: Bool,
        precedent: Int?,
        usesCustomGrid: Bool
    ) -> Date {
        let fullEnd = start.addingTimeInterval(Double(barSeconds))
        var maxEnd = stretch.map { min(fullEnd, $0.end) } ?? fullEnd
        if let nextStart, nextStart > start {
            maxEnd = min(maxEnd, nextStart)
        }
        // 1. If the next candle begins within this candle's length on the open stretch, it is the authority.
        if let nextStart, nextStart > start, nextStart <= maxEnd {
            return nextStart
        }
        // 2. For > 1h candles, reuse an earlier candle's duration at the same wall clock and NY-to-UTC offset.
        if barSeconds > 3_600, let precedent, precedent > 0 {
            return min(start.addingTimeInterval(Double(precedent)), maxEnd)
        }
        // 3. Otherwise, the first candle of a stretch aligns to the grid (NY grid for <= 1h; UTC grid for 2/3/4h clue & 8h guess)
        //    unless earlier candles at this UTC offset used a custom non-UTC grid.
        if isFirstInStretch && !usesCustomGrid {
            if barSeconds >= 3_600 || 1_800 % barSeconds == 0 {
                return min(nextGridBoundary(after: start, step: barSeconds), maxEnd)
            }
        }
        return maxEnd
    }

    /// End of a hypothetical or future candle starting at `start` using this series' learned precedents and schedule.
    func futureEnd(of start: Date, stretch: DateInterval?, isFirstInStretch: Bool) -> Date {
        guard barSeconds > 3_600 else {
            return Self.computeCandleEnd(
                start: start, nextStart: nil, stretch: stretch, barSeconds: barSeconds,
                isFirstInStretch: isFirstInStretch, precedent: nil, usesCustomGrid: false
            )
        }
        let wall = EasternWallTime(date: start)
        let offset = Self.easternUTCOffset(at: start)
        let key = PrecedentKey(utcOffset: offset, minuteOfDay: wall.minuteOfDay, second: wall.second)
        return Self.computeCandleEnd(
            start: start,
            nextStart: nil,
            stretch: stretch,
            barSeconds: barSeconds,
            isFirstInStretch: isFirstInStretch,
            precedent: precedents[key],
            usesCustomGrid: nonUTCGridOffsets.contains(offset)
        )
    }

    /// What a longer candle belongs to: its month, or its year.
    static func group(_ day: TradeDate, _ interval: BarInterval) -> Int {
        switch interval {
        case .year1: 0
        case .month1, .quarter1: day.year
        default: day.year * 12 + day.month
        }
    }

    private func isOf(_ bars: [Bar], interval: BarInterval, requestedExtended: Bool?, schedule: SessionSchedule) -> Bool {
        guard times.count == bars.count, self.interval == interval, self.schedule == schedule else { return false }
        if let requestedExtended {
            guard self.extendedHours == requestedExtended else { return false }
        } else {
            guard self.extendedHours == self.inferredExtended else { return false }
        }
        if !bars.isEmpty {
            let last = bars.count - 1
            if bars[0].timestamp != times[0] || bars[last].timestamp != times[last]
                || bars[0].session != sessionNames[0] || bars[last].session != sessionNames[last] {
                return false
            }
        }
        for index in bars.indices where bars[index].timestamp != times[index] || bars[index].session != sessionNames[index] { return false }
        return true
    }

    /// Those of the last charts, newest first.
    private static let known = Mutex<[CandleDays]>([])

    static func of(_ bars: [Bar], interval: BarInterval, extendedHours: Bool? = nil, schedule: SessionSchedule) -> CandleDays {
        let kept = known.withLock { known -> CandleDays? in
            guard let place = known.firstIndex(where: { $0.isOf(bars, interval: interval, requestedExtended: extendedHours, schedule: schedule) }) else { return nil }
            let found = known[place]
            if place > 0 {
                known.remove(at: place)
                known.insert(found, at: 0)
            }
            return found
        }
        if let kept { return kept }
        let new = CandleDays(bars: bars, interval: interval, extendedHours: extendedHours, schedule: schedule)
        known.withLock { known in
            known.insert(new, at: 0)
            if known.count > 24 { known.removeLast() }
        }
        return new
    }

    /// The sessions of the candles `from...to`, one after the other, `.regular` and `.closed` among them. The one place that says where
    /// the shading of a chart changes (`A214`).
    func sessionRuns(from: Int, to: Int) -> [ChartSessionRun] {
        var runs: [ChartSessionRun] = []
        guard from >= 0, from <= to, to < sessions.count else { return runs }
        func add(_ session: SessionKind, _ start: Double, _ end: Double) {
            if let last = runs.last, last.session == session {
                runs[runs.count - 1].end = end
            } else {
                runs.append(ChartSessionRun(session: session, start: start, end: end))
            }
        }
        for index in from...to {
            if !sessionParts.isEmpty, let parts = sessionParts[index] {
                for part in parts { add(part.session, Double(index) + part.start, Double(index) + part.end) }
            } else {
                add(sessions[index], Double(index), Double(index + 1))
            }
        }
        return runs
    }

    // MARK: - Behind the Newest Candle

    private struct FutureKey: Equatable, Sendable {
        let last: Date
        let lastEnd: Date
        let interval: BarInterval
        let extendedHours: Bool
        let kinds: Set<SessionKind>
        let schedule: SessionSchedule
        let precedents: [PrecedentKey: Int]
        let nonUTCGridOffsets: Set<Int>
    }

    private struct FutureCandle: Sendable {
        let start: Date
        let wall: EasternWallTime
        let end: Date
    }

    private static let futures = Mutex<[(key: FutureKey, candles: [FutureCandle])]>([])

    /// When the next `count` candles behind the newest one will begin.
    func startsToCome(_ count: Int) -> [EasternWallTime] {
        futureCandles(count).map(\.wall)
    }

    /// Exact instants and Eastern wall times of the next `count` candles behind the newest one (`A162`).
    func futureStarts(_ count: Int) -> [(start: Date, wall: EasternWallTime)] {
        futureCandles(count).map { ($0.start, $0.wall) }
    }

    /// Start and end of the future candle `offset` steps behind `bars.last` (`offset == 0` is the first candle to come).
    func futureCandle(at offset: Int) -> (start: Date, wall: EasternWallTime, end: Date)? {
        guard offset >= 0 else { return nil }
        let list = futureCandles(offset + 1)
        guard offset < list.count else { return nil }
        let item = list[offset]
        return (item.start, item.wall, item.end)
    }

    private func futureCandles(_ count: Int) -> [FutureCandle] {
        guard count > 0, let last = times.last, let lastWall = walls.last else { return [] }
        let lastEnd = ends.last ?? last
        let key = FutureKey(
            last: last, lastEnd: lastEnd, interval: interval, extendedHours: extendedHours, kinds: kinds,
            schedule: schedule, precedents: precedents, nonUTCGridOffsets: nonUTCGridOffsets
        )
        let known = Self.futures.withLock { $0.first { $0.key == key }?.candles } ?? []
        if known.count >= count { return Array(known.prefix(count)) }
        var candles = known
        var stretchesByDay: [TradeDate: [DateInterval]] = [:]
        func stretches(for day: TradeDate) -> [DateInterval] {
            if let cached = stretchesByDay[day] { return cached }
            let built = Self.openStretches(for: day, kinds: kinds, schedule: schedule)
            stretchesByDay[day] = built
            return built
        }
        // More than asked for, so that a chart that moves on does not ask at every point.
        while candles.count < count + 64 {
            let next: FutureCandle?
            if interval.isIntraday {
                let prevEnd = candles.last?.end ?? lastEnd
                let prevStart = candles.last?.start ?? last
                next = nextIntradayCandle(afterEnd: prevEnd, prevStart: prevStart, stretches: stretches)
            } else {
                let prevWall = candles.last?.wall ?? lastWall
                next = nextLongerCandle(after: prevWall)
            }
            guard let next else { break }
            candles.append(next)
        }
        Self.futures.withLock { all in
            all.removeAll { $0.key == key }
            all.insert((key, candles), at: 0)
            if all.count > 12 { all.removeLast() }
        }
        return Array(candles.prefix(count))
    }

    private func nextIntradayCandle(
        afterEnd candidate: Date,
        prevStart: Date,
        stretches: (TradeDate) -> [DateInterval]
    ) -> FutureCandle? {
        guard let start = nextShownStart(from: candidate) else { return nil }
        let td = schedule.tradeDate(at: start)
        let stretch = stretches(td).first { $0.start <= start && start < $0.end }
        let isFirstInStretch = stretch.map { abs(start.timeIntervalSince($0.start)) < 1.0 } ?? false
        let end = futureEnd(of: start, stretch: stretch, isFirstInStretch: isFirstInStretch)
        return FutureCandle(start: start, wall: EasternWallTime(date: start), end: end)
    }

    private func nextShownStart(from date: Date) -> Date? {
        var td = schedule.tradeDate(at: date)
        for step in 0..<20 {
            let segs = schedule.segments(for: td)
            for seg in segs where seg.kind != .closed && kinds.contains(seg.kind) {
                let segStart = seg.start.toDate()
                let segEnd = seg.end.toDate()
                if step == 0 {
                    if segEnd > date {
                        return max(date, segStart)
                    }
                } else {
                    return segStart
                }
            }
            td = schedule.nextTradingDay(after: td)
        }
        return nil
    }

    private func nextLongerCandle(after wall: EasternWallTime) -> FutureCandle {
        let day = wall.calendarDate
        let next: TradeDate
        switch interval {
        case .week1:
            next = schedule.nextTradingDay(after: TradeDate(epochDay: ChartGeometry.mondayEpochDay(of: day) + 6))
        case .month1, .quarter1, .year1:
            let months = interval == .month1 ? 1 : interval == .quarter1 ? 3 : 12
            let month = (day.year * 12 + day.month - 1) / months * months + months
            next = schedule.nextTradingDay(after: TradeDate(year: month / 12, month: month % 12 + 1, day: 1).addingCalendarDays(-1))
        default:
            next = schedule.nextTradingDay(after: day)
        }
        let nextWall = EasternWallTime(calendarDate: next, minuteOfDay: wall.minuteOfDay, second: wall.second)
        let nextDate = nextWall.toDate()
        return FutureCandle(start: nextDate, wall: nextWall, end: nextDate.addingTimeInterval(86_400))
    }
}

/// A stretch of one session on a chart of minutes or hours, counted in candles: 3.625 lies five eighths into the fourth candle.
public struct ChartSessionRun: Sendable, Hashable {
    public let session: SessionKind
    public let start: Double
    public internal(set) var end: Double

    public init(session: SessionKind, start: Double, end: Double) { (self.session, self.start, self.end) = (session, start, end) }
}

extension ChartGeometry {
    /// The sessions of the candles `from...to` of a chart of minutes or hours, cut where the session changes (`PLAN.md` A214).
    public static func sessionRuns(
        of bars: [Bar], from: Int, to: Int, interval: BarInterval, extendedHours: Bool? = nil, schedule: SessionSchedule = .usEquities
    ) -> [ChartSessionRun] {
        guard interval.isIntraday, !bars.isEmpty else { return [] }
        return CandleDays.of(bars, interval: interval, extendedHours: extendedHours, schedule: schedule)
            .sessionRuns(from: max(0, from), to: min(to, bars.count - 1))
    }

    /// A trade date narrower than this has no line of its own.
    public static let narrowestDayWithLine = 90.0

    struct TimeAxis: Sendable {
        var ticks: [TimeTick] = []
        var bands: [ChartSessionBand] = []
        var separators: [ChartDaySeparator] = []
    }

    // MARK: - Spans

    /// When candle `index` of `bars` ends (`PLAN.md` A156), following the single rule across labels, times to come,
    /// `indexAtTime`, live price, and countdown.
    public static func candleEnd(
        of bars: [Bar],
        at index: Int,
        interval: BarInterval? = nil,
        extendedHours: Bool? = nil,
        schedule: SessionSchedule = .usEquities
    ) -> Date {
        guard !bars.isEmpty, index >= 0 else { return Date(timeIntervalSince1970: 0) }
        let resolvedInterval = interval ?? bars[min(index, bars.count - 1)].interval
        let days = CandleDays.of(bars, interval: resolvedInterval, extendedHours: extendedHours, schedule: schedule)
        if index < days.ends.count {
            return days.ends[index]
        }
        if let future = days.futureCandle(at: index - bars.count) {
            return future.end
        }
        return bars[bars.count - 1].timestamp.addingTimeInterval(Double(days.barSeconds))
    }

    /// The running candle `(start, end)` containing `moment` for a series ending with `bars` (`PLAN.md` A156).
    /// Returns `nil` when `moment` lies in a closed/uncovered session (unless `allowClosed` is true).
    public static func candleSlot(
        containing moment: Date,
        after bars: [Bar],
        interval: BarInterval,
        extendedHours: Bool,
        schedule: SessionSchedule = .usEquities,
        allowClosed: Bool = false
    ) -> (start: Date, end: Date)? {
        guard interval.isIntraday, let seconds = interval.durationSeconds, seconds > 0 else { return nil }
        let allowExtended = extendedHours && schedule.profile != .regularHoursOnly
        let kind = schedule.session(at: moment)
        let td = schedule.tradeDate(at: moment)

        if !bars.isEmpty {
            let days = CandleDays.of(bars, interval: interval, extendedHours: extendedHours, schedule: schedule)
            let lastStart = bars[bars.count - 1].timestamp
            let lastEnd = days.ends[bars.count - 1]
            if moment >= lastStart && moment < lastEnd {
                return (lastStart, lastEnd)
            }
            let stretch = CandleDays.openStretches(for: td, kinds: days.kinds, schedule: schedule)
                .first { $0.start <= moment && moment < $0.end }
            guard let stretch else {
                guard allowClosed else { return nil }
                let s = Double(seconds)
                let start = max(lastEnd, Date(timeIntervalSince1970: floor((moment.timeIntervalSince1970 + 1e-6) / s) * s))
                return (start, start.addingTimeInterval(s))
            }
            if moment >= lastEnd {
                // Fast O(1) jump for <= 1h intervals on NY grid.
                if seconds == 3_600 || (seconds <= 1_800 && 1_800 % seconds == 0) {
                    let s = Double(seconds)
                    let gridStart = Date(timeIntervalSince1970: floor((moment.timeIntervalSince1970 + 1e-6) / s) * s)
                    let start = max(stretch.start, gridStart)
                    let end = min(CandleDays.nextGridBoundary(after: start, step: seconds), stretch.end)
                    return (start, end)
                }
                // Same stretch as last bar: step from `lastEnd` respecting learned precedents.
                let lastStretch = CandleDays.openStretches(for: schedule.tradeDate(at: lastStart), kinds: days.kinds, schedule: schedule)
                    .first { $0.start <= lastStart && lastStart < $0.end }
                var cursor = (lastStretch == stretch && lastEnd >= stretch.start && lastEnd <= moment) ? lastEnd : stretch.start
                var isFirst = abs(cursor.timeIntervalSince(stretch.start)) < 1.0
                for _ in 0..<512 {
                    let end = days.futureEnd(of: cursor, stretch: stretch, isFirstInStretch: isFirst)
                    if moment < end || end <= cursor {
                        return (cursor, max(end, cursor.addingTimeInterval(1)))
                    }
                    cursor = end
                    isFirst = false
                    if cursor >= stretch.end { break }
                }
            }
        }

        var fallbackKinds = CandleDays.defaultKinds(extendedHours: extendedHours, schedule: schedule)
        if allowExtended && (kind == .early || kind == .weekend) {
            fallbackKinds.insert(kind)
        }
        let stretch = CandleDays.openStretches(for: td, kinds: fallbackKinds, schedule: schedule)
            .first { $0.start <= moment && moment < $0.end }
        guard let stretch else {
            guard allowClosed else { return nil }
            let s = Double(seconds)
            let start = Date(timeIntervalSince1970: floor((moment.timeIntervalSince1970 + 1e-6) / s) * s)
            return (start, start.addingTimeInterval(s))
        }
        if seconds == 3_600 || (seconds <= 1_800 && 1_800 % seconds == 0) {
            let s = Double(seconds)
            let gridStart = Date(timeIntervalSince1970: floor((moment.timeIntervalSince1970 + 1e-6) / s) * s)
            let start = max(stretch.start, gridStart)
            let end = min(CandleDays.nextGridBoundary(after: start, step: seconds), stretch.end)
            return (start, end)
        }
        var cursor = stretch.start
        var isFirst = true
        for _ in 0..<512 {
            let end = CandleDays.computeCandleEnd(
                start: cursor, nextStart: nil, stretch: stretch, barSeconds: seconds,
                isFirstInStretch: isFirst, precedent: nil, usesCustomGrid: false
            )
            if moment < end || end <= cursor {
                return (cursor, max(end, cursor.addingTimeInterval(1)))
            }
            cursor = end
            isFirst = false
            if cursor >= stretch.end { break }
        }
        return nil
    }

    /// When a single candle beginning at `start` ends (used without a surrounding series).
    static func candleEnd(
        of start: EasternWallTime,
        barSeconds: Int,
        extendedHours: Bool = true,
        schedule: SessionSchedule = .usEquities
    ) -> EasternWallTime {
        let startDate = start.toDate()
        let td = schedule.tradeDate(wallTime: start)
        var kinds = CandleDays.defaultKinds(extendedHours: extendedHours, schedule: schedule)
        let kind = schedule.session(wallTime: start)
        if extendedHours && schedule.profile != .regularHoursOnly && (kind == .early || kind == .weekend) {
            kinds.insert(kind)
        }
        let stretch = CandleDays.openStretches(for: td, kinds: kinds, schedule: schedule)
            .first { $0.start <= startDate && startDate < $0.end }
        let isFirst = stretch.map { abs(startDate.timeIntervalSince($0.start)) < 1.0 } ?? false
        let endDate = CandleDays.computeCandleEnd(
            start: startDate,
            nextStart: nil,
            stretch: stretch,
            barSeconds: max(1, barSeconds),
            isFirstInStretch: isFirst,
            precedent: nil,
            usesCustomGrid: false
        )
        return EasternWallTime(date: endDate)
    }

    private static func formatSpan(from start: EasternWallTime, to end: EasternWallTime) -> String {
        let (from, to) = (start.timeLabel, end.timeLabel)
        // To midnight the evening is said, or the span would seem to begin in the morning.
        let sharesHalf = from.suffix(3) == to.suffix(3) && end.minuteOfDay != 0
        return "\(sharesHalf ? String(from.dropLast(3)) : from)\u{2013}\(to)"
    }

    /// `"9:00–10:00 AM"`, `"3:45–4:00 PM"`, `"11:00 PM–3:00 AM"`: from when to when candle `index` of `bars` runs.
    /// Supports both historical candles (`index < bars.count`) and future slots (`index >= bars.count`).
    public static func spanLabel(
        of bars: [Bar],
        at index: Int,
        interval: BarInterval? = nil,
        extendedHours: Bool? = nil,
        schedule: SessionSchedule = .usEquities,
        clock: ShownClock = .default
    ) -> String {
        guard !bars.isEmpty, index >= 0 else { return "" }
        let resolvedInterval = interval ?? bars[min(index, bars.count - 1)].interval
        let days = CandleDays.of(bars, interval: resolvedInterval, extendedHours: extendedHours, schedule: schedule)
        let startDate: Date
        let startWall: EasternWallTime
        let endDate: Date
        if index < bars.count {
            startDate = days.times[index]
            startWall = days.walls[index]
            endDate = days.ends.indices.contains(index) ? days.ends[index] : days.times[index]
        } else if let future = days.futureCandle(at: index - bars.count) {
            startDate = future.start
            startWall = future.wall
            endDate = future.end
        } else {
            return ""
        }
        if clock.isDefault {
            guard let seconds = resolvedInterval.durationSeconds, seconds > 60, resolvedInterval.isIntraday else {
                return clockLabel(startWall, interval: resolvedInterval)
            }
            return formatSpan(from: startWall, to: EasternWallTime(date: endDate))
        }
        guard let seconds = resolvedInterval.durationSeconds, seconds > 60, resolvedInterval.isIntraday else {
            let showSeconds = (resolvedInterval.durationSeconds ?? 60) < 60
            return clock.time(of: startDate, seconds: showSeconds)
        }
        let sLocal = clock.localDayAndTime(of: startDate)
        let eLocal = clock.localDayAndTime(of: endDate)
        return clock.span(fromMinute: sLocal.minuteOfDay, toMinute: eLocal.minuteOfDay)
    }

    /// `"3:45–4:00 PM"`, and with both halves of the day `"11:30 AM–12:30 PM"`: from when to when a single candle runs,
    /// without a surrounding series. A candle of a minute or less has one time.
    public static func spanLabel(
        _ start: EasternWallTime,
        interval: BarInterval,
        extendedHours: Bool = true,
        schedule: SessionSchedule = .usEquities,
        clock: ShownClock = .default
    ) -> String {
        if clock.isDefault {
            guard let seconds = interval.durationSeconds, seconds > 60, interval.isIntraday else { return clockLabel(start, interval: interval) }
            let end = candleEnd(of: start, barSeconds: seconds, extendedHours: extendedHours, schedule: schedule)
            return formatSpan(from: start, to: end)
        }
        let startDate = start.toDate()
        guard let seconds = interval.durationSeconds, seconds > 60, interval.isIntraday else {
            return clock.time(of: startDate, seconds: (interval.durationSeconds ?? 60) < 60)
        }
        let endDate = candleEnd(of: start, barSeconds: seconds, extendedHours: extendedHours, schedule: schedule).toDate()
        let sLocal = clock.localDayAndTime(of: startDate)
        let eLocal = clock.localDayAndTime(of: endDate)
        return clock.span(fromMinute: sLocal.minuteOfDay, toMinute: eLocal.minuteOfDay)
    }

    /// When candle `index` begins; behind the newest one, when it will. `nil` before the oldest.
    public static func candleStart(
        bars: [Bar],
        at index: Int,
        interval: BarInterval,
        extendedHours: Bool? = nil,
        schedule: SessionSchedule = .usEquities
    ) -> EasternWallTime? {
        guard index >= 0, !bars.isEmpty else { return nil }
        if index < bars.count { return EasternWallTime(date: bars[index].timestamp) }
        guard index - bars.count < 20_000 else { return nil }
        return CandleDays.of(bars, interval: interval, extendedHours: extendedHours, schedule: schedule)
            .futureCandle(at: index - bars.count)?.wall
    }

    // MARK: - The Axis

    /// The times, the lines of the days and the shaded sessions of the candles `from...to` of a chart that shows `part`.
    static func timeAxis(
        bars: [Bar], part: ChartPart, from: Int, to: Int, step: Double, plot: ChartBox, options: ChartFrameOptions
    ) -> TimeAxis {
        let interval = options.interval ?? bars[from].interval
        let days = CandleDays.of(bars, interval: interval, extendedHours: options.extendedHours, schedule: options.schedule)
        let futurePairs = options.namesTimesToCome ? days.futureStarts(max(0, min(20_000, Int(ceil(part.right)) - bars.count))) : []
        let drawing = AxisDrawing(
            bars: bars, days: days, toCome: futurePairs.map(\.wall), toComeDates: futurePairs.map(\.start),
            part: part, from: from, to: to, step: step, plot: plot, interval: interval, options: options
        )
        return interval.isIntraday ? drawing.ofTheDay() : drawing.ofLongerCandles()
    }

    private struct AxisDrawing {
        let bars: [Bar]
        let days: CandleDays
        let toCome: [EasternWallTime]
        let toComeDates: [Date]
        let part: ChartPart
        let from: Int
        let to: Int
        let step: Double
        let plot: ChartBox
        let interval: BarInterval
        let options: ChartFrameOptions

        private struct Tick {
            var index: Int
            var x: Double
            var label: String
            var isMajor: Bool
        }

        private var gap: Double { ChartGeometry.minTimeTickGap }

        /// The left edge of candle `index`.
        private func edge(_ index: Int) -> Double { plot.x + (Double(index) - part.left) * step }
        private func wall(_ index: Int) -> EasternWallTime { index < bars.count ? days.walls[index] : toCome[index - bars.count] }
        private func timestamp(_ index: Int) -> Date { index < bars.count ? days.times[index] : toComeDates[index - bars.count] }
        private func localDayAndTime(_ index: Int) -> (epochDay: Int, minuteOfDay: Int, second: Int) {
            options.clock.localDayAndTime(of: timestamp(index))
        }
        private func day(_ index: Int) -> TradeDate {
            if index < bars.count { return days.days[index] }
            return interval.isIntraday ? options.schedule.tradeDate(wallTime: toCome[index - bars.count]) : toCome[index - bars.count].calendarDate
        }

        private func dayText(_ day: TradeDate) -> String { options.customDayLabels[day.epochDay] ?? day.shortLabel }

        private func block(_ index: Int) -> ChartDayBlock {
            if index < bars.count { return days.blocks[index] }
            return interval.isIntraday
                ? ChartDayBlock.of(wallTime: toCome[index - bars.count], schedule: options.schedule)
                : .tradeDate(toCome[index - bars.count].calendarDate)
        }

        private func blockText(_ block: ChartDayBlock, short: Bool = false) -> String {
            if let custom = options.customDayLabels[block.labelKey] {
                if short, block.isWeekend {
                    return ChartDayBlock.shortenedRange(custom) ?? custom
                }
                return custom
            }
            return short ? block.shortLabel : block.label
        }

        private func requiredGap(between leftLabel: String, and rightLabel: String, measure: Bool, allowTight: Bool = false) -> Double {
            guard measure else { return gap }
            if !allowTight && leftLabel.count < 8 && rightLabel.count < 8 { return gap }
            let leftHalf = HorizontalAxisTag.estimatedWidth(for: leftLabel, horizontalPadding: 6.0) * 0.5
            let rightHalf = HorizontalAxisTag.estimatedWidth(for: rightLabel, horizontalPadding: 6.0) * 0.5
            let tight = leftHalf + rightHalf + 8.0
            return allowTight ? tight : max(gap, tight)
        }

        private func fits(_ tick: Tick) -> Bool {
            let inset = max(ChartGeometry.minTimeEdgeInset, HorizontalAxisTag.estimatedWidth(for: tick.label, horizontalPadding: 6.0) * 0.5)
            return tick.x >= plot.minX + inset && tick.x <= plot.maxX - inset
        }

        /// The turns that get a label, from the newest back: each of `first`, and of the others what has room between them. It does not
        /// depend on what is in view, so the labels stand still under a chart that moves.
        private func labelled(_ turns: [Int], first: [Int], x: (Int) -> Double) -> [Int] {
            var kept: [Int] = []
            for turn in first.reversed() where kept.last.map({ x($0) - x(turn) >= gap }) ?? true { kept.append(turn) }
            let anchors = Array(kept.reversed())
            guard anchors.count < turns.count else { return anchors }
            var all: [Int] = []
            var next = anchors.count - 1
            for turn in turns.reversed() {
                if next >= 0, turn == anchors[next] {
                    all.append(turn)
                    next -= 1
                } else if (all.last.map { x($0) - x(turn) >= gap } ?? true), next < 0 || x(turn) - x(anchors[next]) >= gap {
                    all.append(turn)
                }
                if x(turn) < plot.minX - 400 { break }
            }
            return all.reversed()
        }

        /// Weekend-aware variant of `labelled`: measures wide weekend labels, keeps the newest block when crowded,
        /// and tries the weekend's short form (`Dec 26`) before dropping it. Weekday-to-weekday checks stay pure Double math.
        private func labelledWithBlocks(_ turns: [Int], first: [Int], x: (Int) -> Double) -> (indices: [Int], shortSet: Set<Int>) {
            let hasCustom = !options.customDayLabels.isEmpty
            func fitTurn(_ turn: Int, before right: (index: Int, short: Bool)?, after left: (index: Int, short: Bool)?) -> (fitted: Bool, short: Bool) {
                let blk = days.blocks[turn]
                let needsMeasure = hasCustom || blk.isWeekend
                    || (right.map { days.blocks[$0.index].isWeekend } ?? false)
                    || (left.map { days.blocks[$0.index].isWeekend } ?? false)
                if !needsMeasure {
                    let okRight = right.map { x($0.index) - x(turn) >= gap } ?? true
                    let okLeft = left.map { x(turn) - x($0.index) >= gap } ?? true
                    return (okRight && okLeft, false)
                }
                let full = blockText(blk, short: false)
                let rightLabel = right.map { blockText(days.blocks[$0.index], short: $0.short) }
                let leftLabel = left.map { blockText(days.blocks[$0.index], short: $0.short) }
                func fitsSpace(_ candidate: String, allowTight: Bool) -> Bool {
                    let okRight = right.map { x($0.index) - x(turn) >= requiredGap(between: candidate, and: rightLabel ?? "", measure: true, allowTight: allowTight) } ?? true
                    let okLeft = left.map { x(turn) - x($0.index) >= requiredGap(between: leftLabel ?? "", and: candidate, measure: true, allowTight: allowTight) } ?? true
                    return okRight && okLeft
                }
                if fitsSpace(full, allowTight: false) { return (true, false) }
                if blk.isWeekend {
                    let short = blockText(blk, short: true)
                    if short != full, fitsSpace(short, allowTight: true) { return (true, true) }
                }
                return (false, false)
            }

            var kept: [(index: Int, short: Bool)] = []
            for turn in first.reversed() {
                let res = fitTurn(turn, before: kept.last, after: nil)
                if res.fitted { kept.append((turn, res.short)) }
            }
            let anchors = Array(kept.reversed())
            let finalPairs: [(index: Int, short: Bool)]
            if anchors.count < turns.count {
                var all: [(index: Int, short: Bool)] = []
                var next = anchors.count - 1
                for turn in turns.reversed() {
                    if next >= 0, turn == anchors[next].index {
                        all.append(anchors[next])
                        next -= 1
                    } else {
                        let res = fitTurn(turn, before: all.last, after: next >= 0 ? anchors[next] : nil)
                        if res.fitted { all.append((turn, res.short)) }
                    }
                    if x(turn) < plot.minX - 400 { break }
                }
                finalPairs = all.reversed()
            } else {
                finalPairs = anchors
            }
            var indices: [Int] = []
            indices.reserveCapacity(finalPairs.count)
            var shortSet: Set<Int> = []
            for pair in finalPairs {
                indices.append(pair.index)
                if pair.short { shortSet.insert(pair.index) }
            }
            return (indices, shortSet)
        }

        private func finished(_ ticks: [Tick]) -> [TimeTick] {
            ticks.map { TimeTick(x: ChartGeometry.round1($0.x), label: $0.label, isMajor: $0.isMajor, barIndex: $0.index) }
        }

        // MARK: Candles of Minutes and Hours

        /// The days that have a line: all of them, or the first of each week, or the first of each month, as far as they are wide enough.
        private func turnsWithLine() -> [Int] {
            func width(_ turns: [Int], otherwise: Double) -> Double {
                guard turns.count > 1, let first = turns.first, let last = turns.last else { return otherwise }
                return Double(last - first) / Double(turns.count - 1) * step
            }
            let ofDay = width(days.tradeDayTurns, otherwise: .infinity)
            if ofDay >= ChartGeometry.narrowestDayWithLine { return days.turns }
            if width(days.tradeWeekTurns, otherwise: ofDay * 5) >= ChartGeometry.narrowestDayWithLine { return days.weekTurns }
            return width(days.tradeMonthTurns, otherwise: ofDay * 21) >= ChartGeometry.narrowestDayWithLine ? days.monthTurns : []
        }

        func ofTheDay() -> TimeAxis {
            var axis = TimeAxis()
            let lines = turnsWithLine()
            let futureHasWeekend = days.extendedHours && options.namesTimesToCome && options.schedule.profile == .usEquities && options.schedule.hasEarlySession
                && toCome.contains { ChartDayBlock.of(wallTime: $0, schedule: options.schedule).isWeekend }
            let anyWeekend = days.hasWeekend || futureHasWeekend

            let named: [Int]
            let shortTurns: Set<Int>
            if anyWeekend {
                let result = labelledWithBlocks(days.turns, first: lines, x: edge)
                named = result.indices
                shortTurns = result.shortSet
            } else {
                named = labelled(days.turns, first: lines, x: edge)
                shortTurns = []
            }
            let namedOnes = Set(named)
            func namedLabel(_ barIdx: Int) -> String {
                blockText(days.blocks[barIdx], short: shortTurns.contains(barIdx))
            }

            let every = ChartGeometry.intradayTickStridesSeconds.first {
                $0 >= days.barSeconds && Double($0) * step / Double(days.barSeconds) >= ($0 < 60 ? ChartGeometry.minSecondsTickGap : gap)
            } ?? 0
            let shownClock = options.clock
            let isDefaultClock = shownClock.isDefault
            func clockLabelAt(_ index: Int) -> String {
                if isDefaultClock {
                    let w = wall(index)
                    return every < 60 ? KeelFormat.timeOfDay(minute: w.minuteOfDay, second: w.second) : ChartGeometry.shortClockLabel(minuteOfDay: w.minuteOfDay)
                }
                let local = localDayAndTime(index)
                return every < 60 ? shownClock.time(minute: local.minuteOfDay, second: local.second) : shownClock.tick(minute: local.minuteOfDay)
            }
            func slotOf(minuteOfDay: Int, second: Int) -> Int {
                Int(floor(Double(minuteOfDay * 60 + second) / Double(every))) * every
            }

            // Past candles from the right to the left: the names of the days first, the times where they have room.
            var ticks: [Tick] = []
            let end = min(bars.count - 1, to + Int(ceil(200 / step)))
            var nextNamed = named.last { $0 <= end }.flatMap { named.firstIndex(of: $0) } ?? -1
            let firstAfterEnd = named.first { $0 > end }
            var nextX = firstAfterEnd.map(edge) ?? .infinity
            var nextLabel = firstAfterEnd.map(namedLabel) ?? ""
            var nextIsWide = firstAfterEnd.map { days.blocks[$0].isWeekend && !shortTurns.contains($0) } ?? false
            var index = end
            while index >= from {
                let x = edge(index)
                if nextNamed >= 0, index == named[nextNamed] {
                    let lbl = namedLabel(index)
                    ticks.append(Tick(index: index, x: x, label: lbl, isMajor: true))
                    nextX = x
                    nextLabel = lbl
                    nextIsWide = days.blocks[index].isWeekend && !shortTurns.contains(index)
                    nextNamed -= 1
                } else if every > 0 {
                    let isTime: Bool
                    if isDefaultClock {
                        let w = days.walls[index]
                        let here = slotOf(minuteOfDay: w.minuteOfDay, second: w.second)
                        if index > 0 {
                            let prev = days.walls[index - 1]
                            isTime = !shownClock.isRepeatedFallBackHour(at: days.times[index])
                                && (here != slotOf(minuteOfDay: prev.minuteOfDay, second: prev.second)
                                    || w.calendarDate != prev.calendarDate)
                                && days.blocks[index] == days.blocks[index - 1]
                        } else {
                            isTime = here == w.minuteOfDay * 60 + w.second
                        }
                    } else {
                        let local = localDayAndTime(index)
                        let here = slotOf(minuteOfDay: local.minuteOfDay, second: local.second)
                        if index > 0 {
                            let prev = localDayAndTime(index - 1)
                            isTime = !shownClock.isRepeatedFallBackHour(at: days.times[index])
                                && (here != slotOf(minuteOfDay: prev.minuteOfDay, second: prev.second)
                                    || local.epochDay != prev.epochDay)
                                && days.blocks[index] == days.blocks[index - 1]
                        } else {
                            isTime = here == local.minuteOfDay * 60 + local.second
                        }
                    }
                    if isTime {
                        let clk = clockLabelAt(index)
                        let rightNeed = (anyWeekend && nextIsWide && nextX.isFinite) ? requiredGap(between: clk, and: nextLabel, measure: true) : gap
                        let leftNeed: Double
                        if anyWeekend && nextNamed >= 0 && days.blocks[named[nextNamed]].isWeekend && !shortTurns.contains(named[nextNamed]) {
                            leftNeed = requiredGap(between: namedLabel(named[nextNamed]), and: clk, measure: true)
                        } else {
                            leftNeed = gap
                        }
                        if nextX - x >= rightNeed, nextNamed < 0 || x - edge(named[nextNamed]) >= leftNeed {
                            ticks.append(Tick(index: index, x: x, label: clk, isMajor: false))
                            nextX = x
                            nextLabel = clk
                            nextIsWide = false
                        }
                    }
                }
                index -= 1
            }
            ticks.reverse()

            // The times to come from the left to the right; a day or weekend that begins goes before a time.
            for index in bars.count..<(bars.count + toCome.count) where index >= from {
                let x = edge(index)
                let blk = block(index)
                let isTurn = blk != block(index - 1)
                let isFutureTime: Bool
                if isTurn {
                    isFutureTime = true
                } else if every > 0, !shownClock.isRepeatedFallBackHour(at: timestamp(index)) {
                    if isDefaultClock {
                        let (w, b) = (wall(index), wall(index - 1))
                        isFutureTime = slotOf(minuteOfDay: w.minuteOfDay, second: w.second) != slotOf(minuteOfDay: b.minuteOfDay, second: b.second)
                            || w.calendarDate != b.calendarDate
                    } else {
                        let (l, b) = (localDayAndTime(index), localDayAndTime(index - 1))
                        isFutureTime = slotOf(minuteOfDay: l.minuteOfDay, second: l.second) != slotOf(minuteOfDay: b.minuteOfDay, second: b.second)
                            || l.epochDay != b.epochDay
                    }
                } else {
                    isFutureTime = false
                }
                guard isFutureTime else { continue }
                var label = isTurn ? blockText(blk) : clockLabelAt(index)
                if isTurn {
                    while let last = ticks.last, last.index >= bars.count, !last.isMajor,
                          x - last.x < requiredGap(between: last.label, and: label, measure: anyWeekend) {
                        ticks.removeLast()
                    }
                }
                if let last = ticks.last {
                    let needed = requiredGap(between: last.label, and: label, measure: anyWeekend)
                    if x - last.x < needed {
                        if isTurn && blk.isWeekend {
                            let short = blockText(blk, short: true)
                            if short != label && x - last.x >= requiredGap(between: last.label, and: short, measure: true) {
                                label = short
                            } else {
                                continue
                            }
                        } else {
                            continue
                        }
                    }
                }
                ticks.append(Tick(index: index, x: x, label: label, isMajor: isTurn))
            }

            if anyWeekend {
                ticks = ticks.compactMap { tick in
                    if fits(tick) { return tick }
                    if tick.isMajor {
                        let blk = block(tick.index)
                        if blk.isWeekend {
                            let short = blockText(blk, short: true)
                            if short != tick.label {
                                let shortened = Tick(index: tick.index, x: tick.x, label: short, isMajor: true)
                                if fits(shortened) { return shortened }
                            }
                        }
                    }
                    return nil
                }
                sayHalves(in: &ticks, every: every)
                markMidnightCrossings(in: &ticks)
                // Whoever has gone back reads the day, or the year, at the left end (`A102`), and so does whoever sees another day than today.
                if let first = ticks.first {
                    let today = options.today ?? days.days[bars.count - 1]
                    let lastBlock = days.blocks[bars.count - 1]
                    let firstBlock = block(first.index)
                    let firstDay = firstBlock.anchorDate
                    if firstBlock.isWeekend {
                        let isCurrentWeekend = (firstBlock == lastBlock && options.today == nil)
                            || (firstBlock == lastBlock && firstBlock.tradeDate == today)
                        if (!isCurrentWeekend || firstDay.year != today.year) && (!first.isMajor || firstDay.year != today.year) {
                            let full = firstDay.year == today.year ? blockText(firstBlock) : firstBlock.labelWithYear
                            let short = firstDay.year == today.year ? blockText(firstBlock, short: true) : firstBlock.shortLabelWithYear
                            let rightTick = ticks.count > 1 ? ticks[1] : nil
                            let fullTick = Tick(index: first.index, x: first.x, label: full, isMajor: true)
                            let fullFitsRight = rightTick.map { $0.x - first.x >= requiredGap(between: full, and: $0.label, measure: true) } ?? true
                            if fits(fullTick), fullFitsRight {
                                ticks[0] = fullTick
                            } else {
                                let shortTick = Tick(index: first.index, x: first.x, label: short, isMajor: true)
                                let shortFitsRight = rightTick.map { $0.x - first.x >= requiredGap(between: short, and: $0.label, measure: true, allowTight: true) } ?? true
                                if fits(shortTick), shortFitsRight {
                                    ticks[0] = shortTick
                                }
                            }
                        }
                    } else if firstDay != today, !first.isMajor || firstDay.year != today.year {
                        ticks[0].label = firstDay.year == today.year ? blockText(firstBlock) : CandleDateWords.dateAndYear(firstDay)
                        ticks[0].isMajor = true
                    }
                }
            } else {
                ticks = ticks.filter(fits)
                sayHalves(in: &ticks, every: every)
                markMidnightCrossings(in: &ticks)
                // Whoever has gone back reads the day, or the year, at the left end (`A102`), and so does whoever sees another day than today.
                if let first = ticks.first {
                    let today = options.today ?? days.days[bars.count - 1]
                    let day = day(first.index)
                    if day != today, !first.isMajor || day.year != today.year {
                        ticks[0].label = day.year == today.year ? dayText(day) : CandleDateWords.dateAndYear(day)
                        ticks[0].isMajor = true
                    }
                }
            }
            axis.ticks = finished(ticks)

            let labels = Dictionary(axis.ticks.map { ($0.barIndex, $0.label) }, uniquingKeysWith: { first, _ in first })
            axis.separators = lines.filter { $0 >= from && $0 <= to && edge($0) > plot.minX + 0.5 }.map {
                let sepLabel: String
                if namedOnes.contains($0) {
                    sepLabel = labels[$0] ?? (anyWeekend ? namedLabel($0) : "")
                } else {
                    sepLabel = ""
                }
                return ChartDaySeparator(
                    x: ChartGeometry.round1(edge($0)), label: sepLabel, tradeDate: days.days[$0]
                )
            }
            axis.bands = bands()
            return axis
        }

        /// The words for morning and evening stand on full hours. Where a session starts at another minute, no tick may fall on one: then
        /// the first time names its half of the day, and each one where another half begins. With 24-hour format, nothing is added (`A162`).
        private func sayHalves(in ticks: inout [Tick], every: Int) {
            guard every >= 60, !options.clock.is24Hour else { return }
            let times = ticks.indices.filter { !ticks[$0].isMajor }
            let isDefaultClock = options.clock.isDefault
            func minuteOf(_ barIndex: Int) -> Int {
                isDefaultClock ? wall(barIndex).minuteOfDay : localDayAndTime(barIndex).minuteOfDay
            }
            guard !times.contains(where: { minuteOf(ticks[$0].index).isMultiple(of: 60) }) else { return }
            var half: Bool?
            for index in times {
                let isMorning = minuteOf(ticks[index].index) < 720
                if half != isMorning { ticks[index].label += isMorning ? " AM" : " PM" }
                half = isMorning
            }
        }

        /// In non-New-York zones, when local midnight falls inside a trade-date block, prepends the local weekday once on the first
        /// time tick of the new local day (`"Sat 12 AM"`, `"Sat 1 AM"`, `"Sat 00:00"`, `TIME.md` §4, `A162`).
        /// Never pushes away a major day label: if the prefixed tick would crowd a major day label or plot edge, the time tick drops.
        private func markMidnightCrossings(in ticks: inout [Tick]) {
            let clock = options.clock
            guard !clock.isNewYork, !ticks.isEmpty else { return }

            func blockStartIndex(for barIndex: Int) -> Int {
                if barIndex < bars.count {
                    // Binary search `days.turns` for the largest turn <= barIndex.
                    var low = 0
                    var high = days.turns.count
                    while low < high {
                        let mid = (low + high) / 2
                        if days.turns[mid] <= barIndex { low = mid + 1 } else { high = mid }
                    }
                    return low > 0 ? days.turns[low - 1] : 0
                }
                let targetBlock = block(barIndex)
                var cursor = barIndex
                while cursor > bars.count, block(cursor - 1) == targetBlock {
                    cursor -= 1
                }
                if cursor == bars.count, block(bars.count - 1) == targetBlock {
                    return blockStartIndex(for: bars.count - 1)
                }
                return cursor
            }

            var markedDays: Set<Int> = []
            var dropIndices: Set<Int> = []

            for i in ticks.indices where !ticks[i].isMajor {
                let barIdx = ticks[i].index
                let localDay = clock.localEpochDay(of: timestamp(barIdx))
                let startIdx = blockStartIndex(for: barIdx)
                let blockStartLocalDay = clock.localEpochDay(of: timestamp(startIdx))
                guard localDay > blockStartLocalDay, !markedDays.contains(localDay) else { continue }

                let prefixed = "\(ShownClock.shortWeekdayEN(forEpochDay: localDay)) \(ticks[i].label)"
                var candidate = ticks[i]
                candidate.label = prefixed
                let leftMajorConflict: Bool = (i > 0 && ticks[i - 1].isMajor)
                    ? (candidate.x - ticks[i - 1].x < requiredGap(between: ticks[i - 1].label, and: prefixed, measure: true, allowTight: true))
                    : false
                let rightMajorConflict: Bool = (i + 1 < ticks.count && ticks[i + 1].isMajor)
                    ? (ticks[i + 1].x - candidate.x < requiredGap(between: prefixed, and: ticks[i + 1].label, measure: true, allowTight: true))
                    : false
                let leftMinorConflict: Bool = (i > 0 && !ticks[i - 1].isMajor && !dropIndices.contains(i - 1))
                    ? (candidate.x - ticks[i - 1].x < requiredGap(between: ticks[i - 1].label, and: prefixed, measure: true, allowTight: true))
                    : false
                let rightMinorConflict: Bool = (i + 1 < ticks.count && !ticks[i + 1].isMajor)
                    ? (ticks[i + 1].x - candidate.x < requiredGap(between: prefixed, and: ticks[i + 1].label, measure: true, allowTight: true))
                    : false

                if fits(candidate) && !leftMajorConflict && !rightMajorConflict && !leftMinorConflict && !rightMinorConflict {
                    ticks[i].label = prefixed
                    markedDays.insert(localDay)
                } else if leftMajorConflict || rightMajorConflict || !fits(candidate) {
                    // Never push away a major day label or clip the plot edge; drop this time tick instead.
                    dropIndices.insert(i)
                } else {
                    // Minor neighbor is closer than usual; keep the midnight weekday tick and drop the minor neighbor on the crowded side.
                    ticks[i].label = prefixed
                    markedDays.insert(localDay)
                    if rightMinorConflict { dropIndices.insert(i + 1) }
                    if leftMinorConflict { dropIndices.insert(i - 1) }
                }
            }

            if !dropIndices.isEmpty {
                ticks = ticks.enumerated().compactMap { dropIndices.contains($0.offset) ? nil : $0.element }
            }
        }

        /// Everything outside the regular session, from the minute it begins to the minute it ends, no wider than the plot.
        private func bands() -> [ChartSessionBand] {
            func x(_ place: Double) -> Double { plot.x + (place - part.left) * step }
            return days.sessionRuns(from: from, to: to).compactMap { run in
                guard run.session != .regular, run.session != .closed else { return nil }
                let left = ChartGeometry.round1(max(plot.minX, x(run.start)))
                let right = ChartGeometry.round1(min(plot.maxX, x(run.end)))
                // The part of a candle that lies in another session may be out of sight.
                guard right > left else { return nil }
                return ChartSessionBand(x: left, width: ChartGeometry.round1(right - left), session: run.session)
            }
        }

        // MARK: Candles of a Day and Longer

        private func middle(_ index: Int) -> Double { edge(index) + step / 2 }

        func ofLongerCandles() -> TimeAxis {
            var chosen: [(index: Int, isMajor: Bool)] = []
            let named = labelled(days.turns, first: [], x: middle)
            let stride = max(1, Int(ceil(gap / max(1e-9, step))))
            let end = bars.count + toCome.count

            // Between two names every so many candles, counted from the older one, so that no label wanders under a chart that moves.
            func addTimes(after start: Int, before stop: Int, stopsAtName: Bool) {
                guard start < stop else { return }
                // Not from the first one of a long run that lies far to the left.
                let skipped = max(0, (from - 2 * stride - start) / stride)
                var index = start + (skipped + 1) * stride
                while index < stop, !stopsAtName || middle(stop) - middle(index) >= gap, index <= to + max(1, toCome.count) + 1 {
                    chosen.append((index, false))
                    index += stride
                }
            }
            if let first = named.first {
                if middle(first) - middle(0) >= gap { chosen.append((0, false)) }
                addTimes(after: 0, before: first, stopsAtName: true)
                for (place, name) in named.enumerated() {
                    chosen.append((name, true))
                    addTimes(after: name, before: place + 1 < named.count ? named[place + 1] : end, stopsAtName: place + 1 < named.count)
                }
            } else {
                chosen.append((0, false))
                addTimes(after: 0, before: end, stopsAtName: false)
            }

            var ticks: [Tick] = []
            var before: Int?
            for (index, isMajor) in chosen where index < end {
                defer { before = index }
                guard middle(index) >= plot.minX - 200, middle(index) <= plot.maxX else { continue }
                ticks.append(Tick(index: index, x: middle(index), label: label(index, before: before), isMajor: isMajor))
            }
            ticks = ticks.filter(fits)
            if let first = ticks.first, interval == .day1 || interval == .week1 {
                let yearOfNow = (options.today ?? days.days[bars.count - 1]).year
                // Another label tells the year of the first one when it names the same year or the next.
                let named = ticks.first { $0.label.wholeMatch(of: #/.*\d{4}/#) != nil }.map { day($0.index).year }
                if day(first.index).year != yearOfNow, (named ?? .max) > day(first.index).year + 1 { ticks[0].label = CandleDateWords.dateAndYear(day(first.index)) }
            }
            var axis = TimeAxis()
            axis.ticks = finished(ticks)
            return axis
        }

        private func label(_ index: Int, before: Int?) -> String {
            let date = wall(index).calendarDate
            switch interval {
            case .year1: return String(date.year)
            case .month1, .quarter1: return "\(CandleDateWords.monthName(date)) \(date.year)"
            default:
                // The first label of another year carries it: the month where the year has just begun, else the day.
                guard let before, wall(before).calendarDate.year != date.year else { return date.shortLabel }
                let isFirstOfYear = index > 0 && wall(index - 1).calendarDate.year != date.year
                return isFirstOfYear ? "\(CandleDateWords.monthName(date)) \(date.year)" : CandleDateWords.dateAndYear(date)
            }
        }
    }
}
